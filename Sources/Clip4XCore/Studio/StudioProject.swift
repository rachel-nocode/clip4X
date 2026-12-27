import Foundation

public struct StudioSource: Codable, Equatable, Sendable {
    public let url: URL
    public let sha256: String
    public let length: Int
    public let width: Int
    public let height: Int
    public let hasAudio: Bool
    public let frameRate: String
    public internal(set) var audioSpan: StudioRange?
    public var size: VideoSize { VideoSize(width: width, height: height) }
}

public struct StudioNote: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceFrame: Int
    public let text: String

    public init(sourceFrame: Int, text: String) {
        id = UUID()
        self.sourceFrame = sourceFrame
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct StudioAnalysis: Codable, Equatable, Sendable {
    public let id: UUID
    public let demo: NormalizedRect?
    public let face: NormalizedRect?
    public let transcript: [TranscriptSegment]
    public let selects: [StudioSelect]
    public let peaks: [UInt8]
    public let stripStep: Int
    public let stripCount: Int
    public let observedCount: Int
    public internal(set) var omittedSwitches: [StudioRange]?
    public internal(set) var screenTextEnabled: Bool?
    var sampleID: UUID?
    var sampleSHA256: String?

    func samples(in root: URL) -> URL? {
        sampleID.map { root.appendingPathComponent("index-\($0.uuidString)/screen.gray") }
    }

    public func directory(in root: URL) -> URL { root.appendingPathComponent("index-\(id.uuidString)") }

    public func still(in root: URL, sourceFrame: Int) -> URL {
        let i = min(stripCount - 1, max(0, sourceFrame / stripStep))
        return directory(in: root).appendingPathComponent("tile-\(i).jpg")
    }

    public func evidence(in root: URL, at frame: Int) -> URL {
        directory(in: root).appendingPathComponent("frame-\(frame).jpg")
    }
}

public struct StudioReview: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let inputsSHA256: String
    public let videoSHA256: String
    public let length: Int
    public let hasAudio: Bool
    public internal(set) var approved: Bool

    public func video(in root: URL) -> URL {
        root.appendingPathComponent("review-\(id.uuidString).mp4")
    }
}

public struct StudioEdit: Codable, Equatable, Sendable {
    public var name: String
    public var settings: StudioSettings
    public var timeline: StudioTimeline
    public var poster: Int?

    public init(name: String, settings: StudioSettings, timeline: StudioTimeline, poster: Int? = nil) {
        self.name = name
        self.settings = settings
        self.timeline = timeline
        self.poster = poster
    }

    public var posterFrame: Int {
        if let poster, !timeline.offsets(forSource: poster).isEmpty { return poster }
        return timeline.position(at: timeline.count / 2)?.source ?? 0
    }
}

public struct StudioCut: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public internal(set) var edit: StudioEdit
    public internal(set) var review: StudioReview?
    public var approved: Bool { review?.approved == true }

    init(edit: StudioEdit) {
        id = UUID()
        self.edit = edit
    }
}

/// Local project state. View-only choices (selection, zoom, playhead) are separate
/// from edit decisions. Every content change goes through a validating mutation.
public struct StudioProject: Codable, Equatable, Sendable {
    public let schema: Int
    public let id: UUID
    public internal(set) var revision: UUID?
    public let source: StudioSource
    public private(set) var title: String
    public private(set) var confirmedURL: String?
    public private(set) var confirmedMaker: String?
    public private(set) var notes: [StudioNote]
    public private(set) var analysis: StudioAnalysis
    public internal(set) var cuts: [StudioCut]

    init(source: StudioSource, title: String, analysis: StudioAnalysis) throws {
        self.schema = 1
        self.id = UUID()
        self.source = source
        self.title = title
        self.notes = []
        self.analysis = analysis
        let full = StudioTimeline.episode(length: source.length, omitting: analysis.omittedSwitches ?? [])
        let episode = StudioEdit(
            name: "Episode", settings: StudioSettings(canvas: .horizontal, layout: .source, captions: false),
            timeline: full, poster: analysis.selects.first.map(\.focus).flatMap { full.offsets(forSource: $0).isEmpty ? nil : $0 }
        )
        self.cuts = [StudioCut(edit: episode)]
        if let suggestion = analysis.selects.first {
            cuts.insert(StudioCut(edit: short(suggestion.clips, poster: suggestion.focus, number: 1)), at: 0)
        }
        try validate()
    }

    private func short(_ clips: [StudioClip], poster: Int, number: Int) -> StudioEdit {
        let layout: StudioLayout = analysis.demo == nil ? .source : (analysis.face == nil ? .demo : .pair)
        return StudioEdit(
            name: "Short \(number)",
            settings: StudioSettings(canvas: .vertical, layout: layout, captions: !analysis.transcript.isEmpty),
            timeline: StudioTimeline(clips), poster: poster
        )
    }

    @discardableResult
    public mutating func addShort(range: StudioRange) throws -> Int {
        try range.validate(length: source.length)
        let draft = short([StudioClip(range, label: "Marked range")],
                          poster: range.start + range.count / 2, number: cuts.count)
        guard cuts.count < 64 else { throw Clip4XError.invalidMedia("A project holds up to 64 cuts.") }
        try validate(draft)
        cuts.append(StudioCut(edit: draft))
        return cuts.count - 1
    }

    public func cut(_ index: Int) throws -> StudioCut {
        guard cuts.indices.contains(index) else {
            throw Clip4XError.invalidMedia("Select an existing cut.")
        }
        return cuts[index]
    }

    @discardableResult
    public mutating func addShort(from select: StudioSelect) throws -> Int {
        guard analysis.selects.contains(select), cuts.count < 64 else {
            throw Clip4XError.invalidMedia("Choose a current select. A project holds up to 64 cuts.")
        }
        let draft = short(select.clips, poster: select.focus, number: cuts.count)
        try validate(draft)
        cuts.append(StudioCut(edit: draft))
        return cuts.count - 1
    }

    public mutating func change(_ index: Int, _ update: (inout StudioEdit) throws -> Void) throws {
        var edit = try cut(index).edit
        try update(&edit)
        if let poster = edit.poster, !edit.timeline.clips.contains(where: { $0.range.contains(poster) }) {
            edit.poster = nil
        }
        try validate(edit)
        guard edit != cuts[index].edit else { return }
        cuts[index].edit = edit
        cuts[index].review = nil
    }

    public mutating func apply(_ edit: StudioTimeline.Edit, to index: Int) throws {
        let length = source.length
        try change(index) { try $0.timeline.apply(edit, length: length) }
    }

    public mutating func addNote(_ note: StudioNote) throws {
        guard (0..<source.length).contains(note.sourceFrame), !note.text.isEmpty,
              note.text.count <= 1000, !notes.contains(where: { $0.id == note.id }) else {
            throw Clip4XError.invalidMedia("Enter a note of 1–1,000 characters inside the source.")
        }
        notes.append(note)
        notes.sort { $0.sourceFrame < $1.sourceFrame }
        invalidateAll()
    }

    public mutating func removeNote(_ id: UUID) {
        guard notes.contains(where: { $0.id == id }) else { return }
        notes.removeAll { $0.id == id }
        invalidateAll()
    }

    public mutating func setDetails(title: String, confirmedURL: String?, confirmedMaker: String?) throws {
        try Self.validateDetails(title, confirmedURL, confirmedMaker)
        guard self.title != title || self.confirmedURL != confirmedURL || self.confirmedMaker != confirmedMaker else { return }
        self.title = title
        self.confirmedURL = confirmedURL
        self.confirmedMaker = confirmedMaker
        invalidateAll()
    }

    private static func validateDetails(_ title: String, _ link: String?, _ maker: String?) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 200,
              !title.contains(where: \.isNewline),
              maker.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 200 && !$0.contains(where: \.isNewline) }) ?? true else {
            throw Clip4XError.invalidMedia("Use a short episode title and a single line for credit.")
        }
        if let link {
            guard let url = URL(string: link), url.scheme == "https", url.host?.isEmpty == false,
                  url.user == nil, url.password == nil, url.absoluteString == link, link.count <= 2048,
                  !link.contains(where: \.isWhitespace) else {
                throw Clip4XError.invalidMedia("Use the exact confirmed HTTPS link without login details or spaces.")
            }
        }
    }

    mutating func replaceAnalysis(_ next: StudioAnalysis) throws {
        var updated = self
        updated.analysis = next
        for i in updated.cuts.indices {
            if next.demo == nil { updated.cuts[i].edit.settings.layout = .source }
            if next.face == nil && updated.cuts[i].edit.settings.layout == .pair {
                updated.cuts[i].edit.settings.layout = .demo
            }
            if next.transcript.isEmpty { updated.cuts[i].edit.settings.captions = false }
        }
        updated.invalidateAll()
        try updated.validate()
        self = updated
    }

    public mutating func invalidateAll() {
        for i in cuts.indices { cuts[i].review = nil }
    }

    private func validate(_ edit: StudioEdit) throws {
        try edit.timeline.validate(length: source.length)
        guard !edit.name.isEmpty, edit.name.count <= 160, !edit.name.contains(where: \.isNewline),
              edit.settings.layout == .source || analysis.demo != nil,
              edit.settings.layout != .pair || analysis.face != nil,
              !edit.settings.captions || !analysis.transcript.isEmpty,
              edit.poster.map({ !edit.timeline.offsets(forSource: $0).isEmpty }) ?? true else {
            throw Clip4XError.invalidMedia("Check the name, pinned regions, caption transcript and poster frame.")
        }
    }

    public func validate() throws {
        guard schema == 1, source.url.isFileURL, source.url.host?.isEmpty != false,
              (StudioTime.minFrames...StudioTime.maxFrames).contains(source.length),
              (2...65_536).contains(source.width), (2...65_536).contains(source.height),
              source.sha256.count == 64, source.sha256.allSatisfy(\.isHexDigit),
              (1...64).contains(cuts.count), Set(cuts.map(\.id)).count == cuts.count,
              (1...240).contains(analysis.stripCount), (1...StudioTime.maxFrames).contains(analysis.stripStep),
              analysis.peaks.count <= 36_000,
              analysis.selects.count <= 64, Set(analysis.selects.map(\.id)).count == analysis.selects.count,
              Set(notes.map(\.id)).count == notes.count,
              notes.allSatisfy({ (0..<source.length).contains($0.sourceFrame) && !$0.text.isEmpty && $0.text.count <= 1000 }) else {
            throw Clip4XError.invalidMedia("This project has an invalid source, timeline or frame index.")
        }
        try Self.validateDetails(title, confirmedURL, confirmedMaker)
        if let span = source.audioSpan {
            guard source.hasAudio else { throw Clip4XError.invalidMedia("Unexpected audio range.") }
            try span.validate(length: source.length)
        }
        try analysis.demo?.validatePin()
        try analysis.face?.validatePin()
        if let demo = analysis.demo, let face = analysis.face, demo.overlapRatio(with: face) > 0.2 {
            throw Clip4XError.invalidMedia("Pin separate face and demo regions.")
        }
        try StudioTranscript.validate(analysis.transcript, length: source.length)
        for range in analysis.omittedSwitches ?? [] { try range.validate(length: source.length) }
        for select in analysis.selects {
            guard !select.ranges.isEmpty, select.ranges.count <= 2 else {
                throw Clip4XError.invalidMedia("Invalid suggested edit.")
            }
            for range in select.ranges { try range.validate(length: source.length) }
            if let cue = select.cue {
                guard (0..<source.length).contains(cue.frame), (6...120).contains(cue.held),
                      cue.frame + cue.held <= source.length, (0...1).contains(cue.change),
                      (0...1).contains(cue.outside), (0...255).contains(cue.contrast) else {
                    throw Clip4XError.invalidMedia("Invalid frame cue.")
                }
            }
        }
        for cut in cuts { try validate(cut.edit) }
    }
}

/// Undo never restores a historic approval, even when a cut returns to an old shape.
public struct StudioHistory: Sendable {
    private var past = [StudioEdit]()
    private var future = [StudioEdit]()
    public init() {}
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func record(_ edit: StudioEdit) {
        if past.count >= 80 { past.removeFirst() }
        past.append(edit)
        future.removeAll()
    }

    public mutating func undo(_ current: StudioEdit) -> StudioEdit? {
        guard let edit = past.popLast() else { return nil }
        future.append(current)
        return edit
    }

    public mutating func redo(_ current: StudioEdit) -> StudioEdit? {
        guard let edit = future.popLast() else { return nil }
        past.append(current)
        return edit
    }
}
