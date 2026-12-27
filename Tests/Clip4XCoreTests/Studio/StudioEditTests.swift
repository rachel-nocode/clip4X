import Foundation
import Testing
@testable import Clip4XCore

func makeStudioProject(url: URL = URL(fileURLWithPath: "/tmp/One & two.mov"),
                       digest: String = String(repeating: "a", count: 64)) throws -> StudioProject {
    let source = StudioSource(url: url, sha256: digest, length: 1800, width: 1600, height: 900,
                              hasAudio: true, frameRate: "30000/1001")
    let cue = FrameCue(frame: 870, held: 96, change: 0.16, outside: 0.01, contrast: 7, global: false, returned: false)
    let segments = [TranscriptSegment(start: 18.5, end: 22.8, text: "Watch this. I'll run the checks and show which page fails.")]
    let selects = RevealDetector.rank(cues: [cue], transcript: segments, length: 1800)
    let analysis = StudioAnalysis(id: UUID(), demo: try .pin("0.075,0.10,0.575,0.80"), face: try .pin("0.70,0.20,0.25,0.40"),
                                  transcript: segments, selects: selects, peaks: [], stripStep: 30, stripCount: 60, observedCount: 1)
    return try StudioProject(source: source, title: "A & B", analysis: analysis)
}

@Suite struct StudioEditTests {
    @Test func sourceMarksWorkEvenWithoutSuggestions() throws {
        let old = try makeStudioProject()
        let empty = StudioAnalysis(id: UUID(), demo: nil, face: nil, transcript: [], selects: [], peaks: [],
                                   stripStep: 15, stripCount: 120, observedCount: 0)
        var project = try StudioProject(source: old.source, title: "Quiet screen", analysis: empty)
        #expect(project.cuts.count == 1)
        #expect(project.cuts.first?.edit.settings.canvas == .horizontal)
        let range = StudioRange(54, 372)
        let index = try project.addShort(range: range)
        let edit = project.cuts[index].edit
        #expect(edit.settings.canvas == .vertical)
        #expect(!edit.settings.captions)
        #expect(edit.timeline.clips.map(\.range) == [range])
        #expect(edit.posterFrame == 213)
        #expect(throws: Clip4XError.self) { try project.addShort(range: StudioRange(1799, 1801)) }
        #expect(project.cuts.count == 2)
    }

    @Test func splittingWithinAWordKeepsTheSameCaption() throws {
        let segments = [TranscriptSegment(start: 0, end: 3, text: "The result is here.")]
        var t = StudioTimeline([StudioClip(StudioRange(0, 100), label: "Spoken")])
        let before = StudioTranscript.srt(StudioTranscript.cards(segments, timeline: t))
        try t.apply(.split(at: 32), length: 100)
        let after = StudioTranscript.srt(StudioTranscript.cards(segments, timeline: t))
        #expect(after == before)
        #expect(after.contains("The result is here."))
    }

    @Test func captionIsContinuousAcrossEncoderBatches() {
        let cards = [CaptionCard(start: 1.5, end: 2.5, text: "Continuous phrase")]
        let left = StudioTranscript.window(cards, start: 0, count: 60)
        let right = StudioTranscript.window(cards, start: 60, count: 60)
        #expect(left == [CaptionCard(start: 1.5, end: 2, text: "Continuous phrase")])
        #expect(right == [CaptionCard(start: 0, end: 0.5, text: "Continuous phrase")])
        #expect(StudioTranscript.window(cards, start: 75, count: 30).isEmpty)
    }

    @Test func outlineUsesOnlyCompleteSegmentsAndVisibleNotes() throws {
        var p = try makeStudioProject()
        try p.addNote(StudioNote(sourceFrame: 888, text: "A visible result"))
        try p.addNote(StudioNote(sourceFrame: 1200, text: "Outside this edit"))
        let first = StudioOutline(project: p, edit: p.cuts[0].edit)
        #expect(first.quoteSource == 555)
        #expect(first.social.contains("“Watch this. I'll run the checks and show which page fails.”"))
        #expect(first.social.contains("A visible result"))
        #expect(!first.social.contains("Outside this edit"))
        #expect(!first.social.contains("http"))
        #expect(first.evidence?.cue == 870)
        let blade = try #require(p.cuts[0].edit.timeline.offsets(forSource: 870).first)
        try p.apply(.split(at: blade), to: 0)
        let split = StudioOutline(project: p, edit: p.cuts[0].edit)
        #expect(split.evidence?.cue == 870)
        #expect(split.evidence?.before == first.evidence?.before)
        #expect(split.evidence?.after == first.evidence?.after)
        try p.apply(.trim(index: 0, range: StudioRange(563, 688)), to: 0)
        try p.setDetails(title: "QA", confirmedURL: "https://example.org/a?q=b%20c", confirmedMaker: "Test maker")
        let partial = StudioOutline(project: p, edit: p.cuts[0].edit)
        #expect(partial.quoteSource == nil)
        #expect(!partial.social.contains("Watch this"))
        #expect(partial.social.hasSuffix("By Test maker\nhttps://example.org/a?q=b%20c"))
    }

    @Test func everySplitKeepsTheSourceMapping() throws {
        let original = StudioTimeline([StudioClip(StudioRange(15, 185), label: "Intro")])
        for blade in 6...164 {
            var t = original
            try t.apply(.split(at: blade), length: 190)
            #expect(t.count == original.count)
            #expect(t.position(at: blade)?.index == 1)
            #expect(t.position(at: blade - 1)?.index == 0)
            #expect(t.clips[0].range.end == t.clips[1].range.start)
            let mapped = (0..<t.count).map { t.position(at: $0)?.source ?? -1 }
            #expect(mapped == Array(15..<185))
        }
    }

    @Test func trimReorderDeleteAndRepeatedSource() throws {
        var t = StudioTimeline([StudioClip(StudioRange(15, 40), label: "One"), StudioClip(StudioRange(70, 120), label: "Two")])
        try t.apply(.trim(index: 1, range: StudioRange(69, 86)), length: 125)
        try t.apply(.move(from: 1, to: 0), length: 125)
        try t.apply(.append([StudioClip(StudioRange(68, 85), label: "Replay")]), length: 125)
        #expect(t.count == 59)
        #expect(t.offset(of: 1) == 17)
        #expect(t.position(at: 17)?.source == 15)
        #expect(t.offsets(forSource: 70) == [1, 44])
        #expect(t.position(at: 59) == nil)
        #expect(t.position(at: -1) == nil)
        try t.apply(.remove(index: 1), length: 125)
        #expect(t.count == 34)
        #expect(t.offsets(forSource: 70) == [1, 19])
    }

    @Test func fractionalSpliceUndoRestoresCueAndCaptionMapping() throws {
        // Same native source picture numbers as Scripts/studio_fractional.py.
        func seconds(_ number: Int) -> Double { Double(number) * 1001 / 30000 }
        func tick(_ number: Int) throws -> Int { try StudioTime.frame(seconds(number)) }
        var project = try makeStudioProject()
        let a = try StudioClip(StudioRange(tick(67), tick(139)), label: "A")
        let b = try StudioClip(StudioRange(tick(570), tick(635)), label: "B")
        let speech = [
            TranscriptSegment(start: seconds(310), end: seconds(322), text: "FORBIDDEN GAP"),
            TranscriptSegment(start: seconds(588), end: seconds(600), text: "CUE TWO")
        ]
        let cue = try tick(588)
        let gap = try tick(310)
        func check(_ edit: StudioEdit, source: [Int], offset: Int, times: String) {
            let t = edit.timeline
            let frames = (0..<t.count).compactMap { t.position(at: $0)?.source }
            #expect(frames == source)
            #expect(t.offsets(forSource: cue) == [offset])
            #expect(t.offsets(forSource: gap).isEmpty)
            let srt = StudioTranscript.srt(StudioTranscript.cards(speech, timeline: t))
            #expect(srt.split(separator: "\n").map(String.init) == ["1", times, "CUE TWO"])
        }
        try project.apply(.replace([a, b]), to: 0)
        var history = StudioHistory()
        let ab = project.cuts[0].edit
        history.record(ab)
        try project.apply(.move(from: 1, to: 0), to: 0)
        let ba = project.cuts[0].edit
        check(ba, source: Array(571..<636) + Array(67..<139), offset: 18, times: "00:00:00,586 --> 00:00:01,067")
        let undo = history.undo(ba)
        let restored = try #require(undo)
        try project.change(0) { $0 = restored }
        #expect(project.cuts[0].edit == ab)
        check(restored, source: Array(67..<139) + Array(571..<636), offset: 90, times: "00:00:02,986 --> 00:00:03,467")
        let redo = history.redo(restored)
        #expect(redo == ba)
    }

    @Test func invalidEditsAreAtomic() throws {
        let original = StudioTimeline([StudioClip(StudioRange(0, 45), label: "One")])
        let invalid: [StudioTimeline.Edit] = [
            .split(at: 0), .split(at: 5), .split(at: 40), .split(at: -1),
            .trim(index: 0, range: StudioRange(-1, 15)), .trim(index: 0, range: StudioRange(3, 2)),
            .trim(index: 0, range: StudioRange(1, 46)), .trim(index: -1, range: StudioRange(0, 10)),
            .trim(index: 0, range: StudioRange(Int.min, Int.max)), .append(original.clips),
            .move(from: 0, to: 1), .remove(index: 0), .remove(index: 1), .replace([])
        ]
        for op in invalid {
            var t = original
            #expect(throws: Clip4XError.self) { try t.apply(op, length: 45) }
            #expect(t == original)
        }
        for seconds in [-0.1, .infinity, .nan, 86401] {
            #expect(throws: Clip4XError.self) { try StudioTime.frame(seconds) }
        }
        #expect(StudioTime.code(109831) == "01:01:01:01")
    }

    @Test func historyNeverRestoresApproval() throws {
        var p = try makeStudioProject()
        var history = StudioHistory()
        let old = p.cuts[0].edit
        let receipt = StudioReview(id: UUID(), inputsSHA256: "unused", videoSHA256: "unused", length: old.timeline.count,
                                   hasAudio: true, approved: true)
        p.cuts[0].review = receipt
        p.cuts[1].review = receipt
        history.record(old)
        try p.change(0) { $0.settings.canvas = .horizontal }
        #expect(p.cuts[0].review == nil)
        #expect(p.cuts[1].approved)
        let undone = history.undo(p.cuts[0].edit)
        let undo = try #require(undone)
        try p.change(0) { $0 = undo }
        #expect(p.cuts[0].edit == old)
        #expect(p.cuts[0].review == nil)
        let redone = history.redo(p.cuts[0].edit)
        let redo = try #require(redone)
        #expect(redo.settings.canvas == .horizontal)
        try p.addNote(StudioNote(sourceFrame: 1, text: "A source note"))
        #expect(p.cuts.allSatisfy { !$0.approved })
        #expect(throws: Clip4XError.self) { try p.addNote(StudioNote(sourceFrame: 1800, text: "Past the end")) }
    }

    @Test func geometryKeepsBothPanelsAndCaptionLaneVisible() throws {
        let p = try makeStudioProject()
        for canvas in StudioCanvas.allCases {
            for layout in StudioLayout.allCases {
                let settings = StudioSettings(canvas: canvas, layout: layout, captions: true)
                let geometry = try StudioGeometry(project: p, settings: settings)
                for panel in [geometry.main, geometry.face].compactMap({ $0 }) {
                    let r = panel.placement
                    #expect(r.width % 2 == 0 && r.height % 2 == 0 && r.x % 2 == 0 && r.y % 2 == 0)
                    #expect(r.x >= 0 && r.y >= 0)
                    #expect(r.x + r.width <= canvas.width)
                    #expect(r.y + r.height <= (canvas == .vertical ? 1420 : 880))
                    let sourceAspect = Double(panel.crop.width) / Double(panel.crop.height)
                    #expect(abs(sourceAspect - Double(r.width) / Double(r.height)) < 0.01)
                }
                if let face = geometry.face {
                    let m = geometry.main.placement
                    #expect(m.y + m.height < face.placement.y || m.x + m.width < face.placement.x)
                }
                if canvas == .vertical { #expect(geometry.main.placement.width >= 900) }
            }
        }
    }

    @Test func captionsFollowEditsAndAvoidSilentPayoff() throws {
        var project = try makeStudioProject()
        let speech = project.analysis.transcript
        let cards = StudioTranscript.cards(speech, timeline: project.cuts[0].edit.timeline)
        #expect(cards.first?.text == "Watch this.")
        #expect(cards.last?.text.hasSuffix("page fails.") == true)
        #expect(cards.allSatisfy { $0.end - $0.start > 0.45 })
        #expect(cards.allSatisfy { $0.end <= 5 })
        try project.apply(.move(from: 1, to: 0), to: 0)
        let t = project.cuts[0].edit.timeline
        let moved = StudioTranscript.cards(speech, timeline: t)
        #expect((moved.first?.start ?? 0) >= StudioTime.secondsFor(t.clips[0].range.count))
        #expect(moved.last?.text == cards.last?.text)
        let special = StudioTranscript.ass([CaptionCard(start: 0, end: 1, text: "{\\pos(0,0)}\nDialogue: test")], canvas: .vertical)
        #expect(!special.contains("{\\pos(0,0)}"))
        #expect(!special.contains("\nDialogue: test"))
    }

    @Test func acceptsRealWhisperShapeAndRejectsOutOfRangeSpeech() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: f) }
        let json = #"{"segments":[{"id":0,"start":0.3,"end":1.0,"text":" Hello","words":[{"word":" Hello","start":0.3,"end":1.0}]}]}"#
        try Data(json.utf8).write(to: f)
        let segments = try StudioTranscript.load(f, length: 100)
        #expect(segments.count == 1)
        #expect(segments.first?.text == "Hello")
        #expect(segments.first?.words.count == 1)
        #expect(throws: Clip4XError.self) { try StudioTranscript.load(f, length: 22) }
    }

    @Test func exactConfirmedMetadataAndEditableOriginalMediaReferences() throws {
        var p = try makeStudioProject()
        let url = "https://example.com/a%20b?q=red%26mint&x=1"
        #expect(p.confirmedURL == nil && p.confirmedMaker == nil)
        try p.setDetails(title: "A&B <\"demo\">", confirmedURL: url, confirmedMaker: "Creator & Co.")
        #expect(p.confirmedURL == url)
        #expect(p.confirmedMaker == "Creator & Co.")
        for bad in ["http://example.com", "https://name:pass@example.com", "not a url", "https://example.com/a b"] {
            #expect(throws: Clip4XError.self) { try p.setDetails(title: "X", confirmedURL: bad, confirmedMaker: nil) }
        }
        try p.addNote(StudioNote(sourceFrame: 870, text: "A < B & C"))
        let xml = try StudioXML.document(p, indices: [0, 1])
        #expect(xml.contains("A&amp;B &lt;&quot;demo&quot;&gt;"))
        #expect(xml.contains("file:///tmp/One%20&amp;%20two.mov"))
        #expect(xml.contains("frameDuration=\"1001/30000s\""))
        #expect(xml.contains("start=\"870/30s\" duration=\"1/30s\" value=\"A &lt; B &amp; C\""))
        #expect(xml.components(separatedBy: "<project ").count == 3)
        #expect(!xml.contains("https://"))
        #expect(!xml.contains("review-"))
    }
}
