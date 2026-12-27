import Foundation
import Testing
@testable import Clip4XCore

@Suite struct RevealTests {
    private let pin = NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)

    /// A raw frame fixture separate from the encoded QA recording. Its reveal,
    /// window switch and promise have different times to catch fixture-specific logic.
    private func fixture(_ second: Int = 12, duplicate: Bool = false) -> Data {
        let w = RevealDetector.width
        let h = RevealDetector.height
        var stream = Data()
        for i in 0..<150 {
            var pixels = [UInt8](repeating: (35..<39).contains(i) ? 243 : 36, count: w * h)
            if (second * 5..<(second * 5 + 15)).contains(i) || (duplicate && (105..<120).contains(i)) {
                for y in 22..<30 {
                    for x in 30..<66 { pixels[y * w + x] = i >= 105 && duplicate ? 214 : 186 }
                }
            }
            pixels[w * 18 + (i % 44) + 25] = 192 // moving cursor
            stream.append(contentsOf: pixels)
        }
        return stream
    }

    @Test func silentRevealBeatsFlashAndItsReturn() throws {
        for demo in [pin, nil] {
            let cues = try RevealDetector.observe(fixture(), demo: demo, length: 900)
            let selected = RevealDetector.rank(cues: cues, transcript: [], length: 900)
            let first = try #require(selected.first)
            #expect(first.cue?.frame == 360)
            #expect(first.cue?.held == 90)
            #expect(first.cue?.before == 348)
            #expect(first.cue?.after == 378)
            #expect(first.quote == nil)
            #expect(first.ambiguous)
            #expect(cues.contains { $0.global && $0.held == 24 })
            #expect(cues.contains { $0.returned && $0.frame == 450 })
            #expect(selected.allSatisfy { $0.cue != nil })
        }
    }

    @Test func aBriefTransitionCanBreakATieWithoutText() throws {
        let w = RevealDetector.width
        let h = RevealDetector.height
        var stream = Data()
        for i in 0..<130 {
            var pixels = [UInt8](repeating: 40, count: w * h)
            let value: UInt8 = i < 25 ? 40 : (i < 30 ? 80 : (i < 65 ? 162 : 243))
            for y in 24..<31 {
                for x in 32..<61 { pixels[y * w + x] = value }
            }
            stream.append(contentsOf: pixels)
        }
        let cues = try RevealDetector.observe(stream, demo: pin, length: 780)
        let ranked = RevealDetector.rank(cues: cues, transcript: [], length: 780)
        #expect(ranked.first?.cue?.frame == 180)
        #expect(ranked.first?.cue?.followsActivity == true)
        #expect(ranked.first?.ambiguous == true)
        #expect(ranked.allSatisfy { $0.cue?.newText.isEmpty == true })
    }

    @Test func episodeOnlyTrimsAConfirmedSilentRoundTrip() throws {
        let cues = try RevealDetector.observe(fixture(), demo: pin, length: 900)
        let silence = [UInt8](repeating: 0, count: 900)
        func proposed(_ peaks: [UInt8], speech: [TranscriptSegment] = [], audio: StudioRange? = StudioRange(0, 900)) -> [StudioRange] {
            StudioTimeline.quietSwitches(cues: cues, peaks: peaks, speech: speech, length: 900, audioSpan: audio)
        }
        let gaps = proposed(silence)
        #expect(gaps == [StudioRange(204, 240)])
        let draft = StudioTimeline.episode(length: 900, omitting: gaps)
        #expect(draft.count == 864)
        #expect(draft.position(at: 203)?.source == 203)
        #expect(draft.position(at: 204)?.source == 240)
        #expect(draft.offsets(forSource: 360) == [324])
        var voice = silence
        voice[215] = 1
        #expect(proposed(voice).isEmpty)
        #expect(proposed([]).isEmpty)
        #expect(proposed(silence, audio: nil).isEmpty)
        #expect(proposed(silence, audio: StudioRange(0, 180)).isEmpty)
        #expect(proposed(silence, audio: StudioRange(206, 900)).isEmpty)
        #expect(proposed(silence, speech: [TranscriptSegment(start: 6.65, end: 7.1, text: "Here.")]).isEmpty)
        #expect(StudioTimeline.episode(length: 900, omitting: []).clips.map(\.range) == [StudioRange(0, 900)])
    }

    @Test func promiseCanBridgeAnUnspokenPauseWithoutIncludingFlash() throws {
        let cues = try RevealDetector.observe(fixture(), demo: pin, length: 900)
        let talk = [TranscriptSegment(start: 2, end: 4, text: "Watch this. I'll run a test.")]
        let items = RevealDetector.rank(cues: cues, transcript: talk, length: 900)
        let top = try #require(items.first)
        #expect(top.quote == talk.first?.text)
        #expect(top.cue?.frame == 360)
        #expect(top.ranges.count == 2)
        #expect(top.ranges.contains { $0.contains(83) })
        #expect(top.ranges.contains { $0.contains(449) })
        #expect(!top.ranges.contains { $0.contains(210) })
        let more = talk + [TranscriptSegment(start: 6, end: 8, text: "Please keep this explanation.")]
        let joined = RevealDetector.rank(cues: cues, transcript: more, length: 900)
        #expect(joined.first?.ranges.count == 1)
        #expect(joined.first?.ranges.first?.contains(210) == true)
    }

    @Test func comparableEvidenceStaysAmbiguous() throws {
        let cues = try RevealDetector.observe(fixture(12, duplicate: true), demo: pin, length: 900)
        let speech = [TranscriptSegment(start: 9, end: 10, text: "Watch this.")]
        let items = RevealDetector.rank(cues: cues, transcript: speech, length: 900)
        #expect(items.prefix(2).map(\.cue?.frame) == [360, 630])
        #expect(items.prefix(2).allSatisfy { $0.ambiguous })
        #expect(items.first?.evidence.contains("Check the result") == true)
    }

    @Test func noChangesNoFabricatedResult() throws {
        let plain = Data(repeating: 64, count: 250 * RevealDetector.width * RevealDetector.height)
        let cues = try RevealDetector.observe(plain, demo: .full, length: 1500)
        #expect(cues.isEmpty)
        #expect(RevealDetector.rank(cues: [], transcript: [], length: 1500).isEmpty)
        let suggestion = RevealDetector.rank(
            cues: [], transcript: [TranscriptSegment(start: 3, end: 14, text: "A speech-only passage.")], length: 1500
        )
        #expect(suggestion.first?.title == "Speech only")
        #expect(suggestion.first?.cue == nil)
        #expect(suggestion.first?.ambiguous == true)
    }

    @Test func pinnedMotionOutsideIsIgnored() throws {
        let ignored = NormalizedRect(x: 0.03, y: 0.02, width: 0.14, height: 0.19)
        let cues = try RevealDetector.observe(fixture(), demo: ignored, length: 900)
        #expect(!cues.contains { $0.frame == 360 })
        #expect(throws: Clip4XError.self) { try RevealDetector.observe(Data([3]), demo: pin, length: 900) }
        for raw in ["0,0,0,1", "-0.01,0,0.5,0.5", "0,0,nan,0.5", "0.8,0,0.21,0.3", "0,0,0.5,"] {
            #expect(throws: Clip4XError.self) { try NormalizedRect.pin(raw) }
        }
    }

    @Test func firstAndLastCuesStayInBounds() throws {
        for second in [1, 28, 29] {
            let cues = try RevealDetector.observe(fixture(second), demo: pin, length: 900)
            for item in RevealDetector.rank(cues: cues, transcript: [], length: 900) {
                let cue = try #require(item.cue)
                #expect(cue.before >= 0)
                #expect(cue.after < 900)
                try StudioTimeline(item.clips).validate(length: 900)
            }
        }
    }
}
