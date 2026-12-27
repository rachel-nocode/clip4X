import Foundation
import Testing
@testable import Clip4XCore

@Suite struct StudioStoreTests {
    private func fixture() async throws -> (StudioStore, StudioProject, StudioReview) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Clip4X fixture \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let store = StudioStore(root: root)
        let source = root.appendingPathComponent("recording.mov")
        try Data("fixture source".utf8).write(to: source)
        var p = try await makeStudioProject(url: source, digest: StudioDigest.file(source))
        let id = UUID()
        let file = root.appendingPathComponent("review-\(id.uuidString).mp4")
        try Data("reviewed bytes".utf8).write(to: file)
        let review = try await StudioReview(id: id, inputsSHA256: StudioDigest.inputs(project: p, cut: p.cuts[0]),
                                            videoSHA256: StudioDigest.file(file), length: p.cuts[0].edit.timeline.count,
                                            hasAudio: true, approved: false)
        p.cuts[0].review = review
        return (store, try store.save(p), review)
    }

    @Test func approvalBindsIDSettingsAndFile() async throws {
        let (store, p, review) = try await fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: Clip4XError.self) { try await store.approve(p, index: 0, reviewID: UUID()) }
        await #expect(throws: Clip4XError.self) { try await store.approve(p, index: 1, reviewID: review.id) }
        let approved = try await store.approve(p, index: 0, reviewID: review.id)
        let reopened = try await store.reopen()
        #expect(reopened == approved)
        #expect(reopened.cuts[0].approved)
        #expect(!reopened.cuts[1].approved)
        #expect(throws: Clip4XError.self) { try store.save(p) }
        var mutated = approved
        mutated.cuts[0].edit.settings.layout = .source // simulate an externally modified project
        await #expect(throws: Clip4XError.self) {
            try await store.verifyReview(mutated, index: 0, id: review.id, approved: true)
        }
        try Data("replaced bytes".utf8).write(to: review.video(in: store.root))
        await #expect(throws: Clip4XError.self) {
            try await store.verifyReview(approved, index: 0, id: review.id, approved: true)
        }
        let cleaned = try await store.reopen()
        #expect(cleaned.cuts[0].review == nil)
    }

    @Test func sameLengthSourceReplacementFailsEvenWhenTimestampRestored() async throws {
        let (store, p, review) = try await fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let source = p.source.url
        let before = try FileManager.default.attributesOfItem(atPath: source.path)
        try Data("changed source".utf8).write(to: source)
        let date = try #require(before[.modificationDate] as? Date)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        await #expect(throws: Clip4XError.self) { try await store.verifySource(p) }
        await #expect(throws: Clip4XError.self) { try await store.approve(p, index: 0, reviewID: review.id) }
    }

    @Test func allEditableInputsInvalidateReview() async throws {
        let (store, project, review) = try await fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let approved = try await store.approve(project, index: 0, reviewID: review.id)
        let operations: [(inout StudioEdit) -> Void] = [
            { $0.settings.captions.toggle() }, { $0.settings.canvas = .horizontal },
            { $0.settings.layout = .demo }, { $0.name = "Renamed" }, { $0.poster = 870 }
        ]
        for op in operations {
            var p = approved
            try p.change(0, op)
            #expect(p.cuts[0].review == nil)
        }
        var p = approved
        try p.apply(.move(from: 0, to: 1), to: 0)
        try p.apply(.move(from: 1, to: 0), to: 0)
        #expect(p.cuts[0].edit == approved.cuts[0].edit)
        #expect(!p.cuts[0].approved)
        p = approved
        try p.setDetails(title: p.title, confirmedURL: nil, confirmedMaker: "Test maker")
        #expect(!p.cuts[0].approved)
    }

    @Test func invalidJSONRangesFailBeforeUse() async throws {
        let (store, _, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var json = try String(contentsOf: store.document, encoding: .utf8)
        json = json.replacingOccurrences(of: "\"end\" : 1800", with: "\"end\" : 2400")
        try Data(json.utf8).write(to: store.document)
        #expect(throws: Clip4XError.self) { try store.load() }
    }

    @Test func streamChecksIncludeAudioLengthAndStart() throws {
        let project = try makeStudioProject()
        let edit = project.cuts[1].edit
        func probe(_ start: String, _ audioDuration: String, _ frames: Int = 1800) throws -> StudioProbe {
            let json = """
            {"streams":[
              {"codec_name":"h264","codec_type":"video","width":1920,"height":1080,"avg_frame_rate":"30/1",
               "start_time":"0","duration":"60","nb_frames":"\(frames)"},
              {"codec_name":"aac","codec_type":"audio","start_time":"\(start)","duration":"\(audioDuration)"}
            ],"format":{"duration":"60"}}
            """
            return try JSONDecoder().decode(StudioProbe.self, from: Data(json.utf8))
        }
        try probe("0", "60").validateRender(edit: edit, hasAudio: true)
        #expect(throws: Clip4XError.self) { try probe("0", "0.019").validateRender(edit: edit, hasAudio: true) }
        #expect(throws: Clip4XError.self) { try probe("45", "60").validateRender(edit: edit, hasAudio: true) }
        #expect(throws: Clip4XError.self) { try probe("0", "60", 1799).validateRender(edit: edit, hasAudio: true) }
        #expect(throws: Clip4XError.self) { try probe("0", "60").validateRender(edit: edit, hasAudio: false) }
    }

    @Test func audioCoverageUsesTheOverlapWithPicture() throws {
        func overlap(start: Double, duration: Double) throws -> StudioRange? {
            let json = """
            {"streams":[
                {"codec_name":"h264","codec_type":"video","width":800,"height":600,"start_time":"2","duration":"10"},
                {"codec_name":"aac","codec_type":"audio","start_time":"\(start)","duration":"\(duration)"}
            ],"format":{"duration":"12"}}
            """
            let input = try JSONDecoder().decode(StudioProbe.self, from: Data(json.utf8))
            return try input.source(url: URL(fileURLWithPath: "/tmp/fixture.mov"), sha256: "").audioSpan
        }
        #expect(try overlap(start: 3, duration: 4) == StudioRange(30, 150))
        #expect(try overlap(start: 0, duration: 20) == StudioRange(0, 300))
        #expect(try overlap(start: 0, duration: 1) == nil)
        #expect(try overlap(start: 20, duration: 2) == nil)
    }

    @Test func largePipesDrainConcurrently() async throws {
        let text = String(repeating: "clip4x\n", count: 80_000)
        let result = try await ProcessRunner.run("/usr/bin/tee", ["/dev/stderr"], standardInput: text)
        #expect(result.stdout.utf8.count == text.utf8.count)
        #expect(result.stderr.utf8.count == text.utf8.count)
    }
}
