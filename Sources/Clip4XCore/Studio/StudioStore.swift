import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

enum StudioDigest {
    static func file(_ url: URL) async throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard url.isFileURL, attrs[.type] as? FileAttributeType == .typeRegular else {
            throw Clip4XError.invalidMedia("Choose a regular local file.")
        }
        #if canImport(CryptoKit)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
        #else
        return try await checksum(["-z", "--", url.path], input: nil)
        #endif
    }

    static func inputs(project: StudioProject, cut: StudioCut) async throws -> String {
        // Bind review to every edit input, not UI state or unrelated cuts.
        struct Inputs: Encodable {
            let version: Int
            let source: StudioSource
            let demo: NormalizedRect?
            let face: NormalizedRect?
            let speech: [TranscriptSegment]
            let selects: [StudioSelect]
            let title: String
            let url: String?
            let maker: String?
            let notes: [StudioNote]
            let cutID: UUID
            let edit: StudioEdit
        }
        let inputs = Inputs(version: 2, source: project.source, demo: project.analysis.demo, face: project.analysis.face,
                            speech: project.analysis.transcript, selects: project.analysis.selects, title: project.title, url: project.confirmedURL,
                            maker: project.confirmedMaker, notes: project.notes, cutID: cut.id, edit: cut.edit)
        let data = try StudioStore.encode(inputs)
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        return try await checksum([], input: String(decoding: data, as: UTF8.self))
        #endif
    }

    #if !canImport(CryptoKit)
    private static func checksum(_ arguments: [String], input: String?) async throws -> String {
        let result = try await ProcessRunner.run("/usr/bin/sha256sum", arguments, standardInput: input)
        let digest = String(result.stdout.prefix(64))
        guard digest.count == 64, digest.allSatisfy(\.isHexDigit) else {
            throw Clip4XError.invalidMedia("Unable to verify file identity.")
        }
        return digest
    }
    #endif
}

public struct StudioStore: Sendable {
    public let root: URL
    public var document: URL { root.appendingPathComponent("studio.json") }

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    public func load() throws -> StudioProject {
        guard root.isFileURL else { throw Clip4XError.invalidMedia("Choose a local project folder.") }
        let project = try JSONDecoder().decode(StudioProject.self, from: Data(contentsOf: document))
        try project.validate()
        return project
    }

    /// A second window (or terminal edit) must not silently clobber newer decisions.
    @discardableResult
    public func save(_ project: StudioProject) throws -> StudioProject {
        try project.validate()
        return try locked {
            if FileManager.default.fileExists(atPath: document.path) {
                let current = try load()
                guard project.revision != nil, project.revision == current.revision, project.id == current.id else {
                    throw Clip4XError.invalidMedia("This project changed elsewhere. Reopen it to load the latest edit.")
                }
            } else if project.revision != nil {
                throw Clip4XError.invalidMedia("The project file was moved or removed. Reopen its folder.")
            }
            var saved = project
            saved.revision = UUID()
            try Self.encode(saved).write(to: document, options: .atomic)
            return saved
        }
    }

    func locked<T>(_ work: () throws -> T) throws -> T {
        let fd = open(root.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw Clip4XError.invalidMedia("Cannot open the project folder.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw Clip4XError.invalidMedia("Cannot lock this project.") }
        defer { flock(fd, LOCK_UN) }
        return try work()
    }

    public func verifySource(_ project: StudioProject) async throws {
        guard try await StudioDigest.file(project.source.url) == project.source.sha256 else {
            throw Clip4XError.invalidMedia("The source changed. Import the new recording as another episode.")
        }
    }

    func verifyReview(_ project: StudioProject, index: Int, id: UUID, approved: Bool) async throws -> StudioReview {
        let cut = try project.cut(index)
        guard let review = cut.review, review.id == id, !approved || review.approved,
              review.length == cut.edit.timeline.count,
              review.hasAudio == project.source.hasAudio,
              try await StudioDigest.inputs(project: project, cut: cut) == review.inputsSHA256,
              try await StudioDigest.file(review.video(in: root)) == review.videoSHA256 else {
            throw Clip4XError.exportFailed("This review is missing, changed or unapproved. Render and review this cut again.")
        }
        return review
    }

    /// Do not display a green approval when the file was changed or removed
    /// between launches. Other cuts stay available.
    public func reopen() async throws -> StudioProject {
        var project = try load()
        try await verifySource(project)
        var changed = false
        for i in project.cuts.indices {
            guard let review = project.cuts[i].review else { continue }
            do {
                _ = try await verifyReview(project, index: i, id: review.id, approved: false)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                project.cuts[i].review = nil
                changed = true
            }
        }
        return changed ? try save(project) : project
    }

    public func approve(_ project: StudioProject, index: Int, reviewID: UUID) async throws -> StudioProject {
        try await verifySource(project)
        var receipt = try await verifyReview(project, index: index, id: reviewID, approved: false)
        receipt.approved = true
        var updated = project
        updated.cuts[index].review = receipt
        return try save(updated)
    }
}
