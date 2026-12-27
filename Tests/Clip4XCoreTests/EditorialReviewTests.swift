import Foundation
import Testing
@testable import Clip4XCore

@Suite struct EditorialReviewTests {
    @Test(arguments: ExportRatio.allCases)
    func editorialLanesAreEvenAndDoNotOverlap(ratio: ExportRatio) {
        let geometry = EditorialGeometry(ratio: ratio)
        for region in [geometry.content, geometry.demo, geometry.face, geometry.captions] {
            #expect(region.width % 2 == 0)
            #expect(region.height % 2 == 0)
            #expect(region.x % 2 == 0)
            #expect(region.y % 2 == 0)
            #expect(region.x >= 0)
            #expect(region.y >= 0)
            #expect(region.x + region.width <= ratio.outputSize.width - 148)
            #expect(region.y + region.height <= ratio.outputSize.height)
        }
        #expect(geometry.demo.height > geometry.face.height)
        #expect(geometry.demo.y + geometry.demo.height < geometry.face.y)
        #expect(geometry.face.y + geometry.face.height < geometry.captions.y)
        #expect(geometry.captions.y + geometry.captions.height < ratio.outputSize.height)
    }

    @Test func uncertainSceneKeepsFullFrame() {
        let face = NormalizedRect(x: 0.32, y: 0.48, width: 0.20, height: 0.22)
        let size = VideoSize(width: 1920, height: 1080)
        let noDemo = ScenePlan(face: face, sourceSize: size)
        #expect(noDemo.resolve(layout: .auto, ratio: .vertical, style: .editorial) == .fit)
        let overlappingDemo = ScenePlan(face: face, demo: .full, demoDetected: true, sourceSize: size)
        #expect(overlappingDemo.resolve(layout: .auto, ratio: .vertical, style: .editorial) == .fit)
        let distinctDemo = ScenePlan(
            face: face, demo: NormalizedRect(x: 0.08, y: 0.04, width: 0.84, height: 0.32),
            demoDetected: true, sourceSize: size
        )
        let result = distinctDemo.resolve(layout: .auto, ratio: .vertical, style: .editorial)
        #expect(result.usesStackPlacement)
        #expect(!noDemo.resolve(layout: .face, ratio: .vertical, style: .editorial).usesStackPlacement)
    }

    @Test func cleanCompositionDoesNotZoomNeitherPanelOrUseBlur() {
        let face = CropPlan(x: 100, y: 600, width: 600, height: 440)
        let demo = CropPlan(x: 0, y: 0, width: 1920, height: 540)
        let layout: ResolvedLayout = .stack(face: face, demo: demo, style: .editorial)
        let graph = CompositionFilter.baseGraph(ratio: .vertical, layout: layout).joined(separator: ";")
        #expect(graph.contains("crop=600:440:100:600"))
        #expect(graph.contains("crop=1920:540:0:0"))
        #expect(graph.contains("force_original_aspect_ratio=decrease"))
        #expect(!graph.contains("force_original_aspect_ratio=increase"))
        #expect(!graph.contains("gblur"))
        #expect(!graph.contains("geq"))
        let geometry = EditorialGeometry(ratio: .vertical)
        let packed = geometry.packedStack(faceCrop: face, demoCrop: demo)
        #expect(packed.face.y - (packed.demo.y + packed.demo.height) == 24)
        #expect(packed.face.y + packed.face.height < geometry.captions.y)
        #expect(packed.demo.width >= 800)
        #expect(graph.contains("overlay=\(packed.face.x):\(packed.face.y)"))
        #expect(graph.contains("pad=1080:1920"))
    }

    @Test func editorRejectsNonfiniteCLIOverridesAndKeepsClassicDefault() throws {
        let old = try ClipCommand.parse(["frame", "talk.mov"])
        #expect(old.exportOptions.style.presentation == .classic)
        let new = try ClipCommand.parse(["workflow", "talk.mov", "--style", "editorial", "--face-band", "0.48"])
        #expect(new.exportOptions.style.presentation == .editorial)
        #expect(new.exportOptions.style.faceBand == 0.48)
        #expect(throws: Clip4XError.self) {
            _ = try ClipCommand.parse(["frame", "talk.mov", "--style", "fake"])
        }
        #expect(throws: Clip4XError.self) {
            _ = try ClipCommand.parse(["frame", "talk.mov", "--face-band", "nan"])
        }
        #expect(throws: Clip4XError.self) {
            _ = try NormalizedRect.parse("nan,0.2,0.5,0.5")
        }
    }

    @Test func reviewKeyChangesWithSourceCutAndSettingsButNotSelection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mov")
        let anotherSource = root.appendingPathComponent("second.mov")
        try Data([1, 2]).write(to: source)
        try Data([1, 2]).write(to: anotherSource)
        var clip = ClipCandidate(title: "A useful demo", theme: "", reason: "", start: 3, end: 12, score: 90, transcript: [])
        let options = ExportOptions(style: .editorial)
        let original = try #require(ClipReviewKey(sourceURL: source, clip: clip, options: options))
        clip.isSelected.toggle()
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: options) == original)
        #expect(ClipReviewKey(sourceURL: anotherSource, clip: clip, options: options) != original)
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: ExportOptions()) != original)
        var reframed = options
        reframed.ratio = .square
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: reframed) != original)
        clip.end += 1
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: options) != original)
        clip.end -= 1
        clip.transcript.append(TranscriptSegment(start: 4, end: 7, text: "A changed caption."))
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: options) != original)
        clip.transcript = []
        try Data([1, 2, 3]).write(to: source)
        #expect(ClipReviewKey(sourceURL: source, clip: clip, options: options) != original)
    }

    @Test func cleanCaptionsDoNotSpanSilenceOrOverlap() {
        let words = [
            TranscriptWord(word: "First", start: 0.1, end: 0.4),
            TranscriptWord(word: "idea.", start: 0.4, end: 0.7),
            TranscriptWord(word: "After", start: 2.0, end: 2.5),
            TranscriptWord(word: "pause.", start: 2.5, end: 3.3)
        ]
        let cards = CaptionTimeline.cards(words: words, clipStart: 0, clipEnd: 3)
        #expect(cards.count == 2)
        #expect(cards[0].text == "First idea.")
        #expect(cards[0].end < cards[1].start)
        #expect(cards[1].end <= 3)
    }

    #if canImport(AppKit)
    @Test func noStickyHookInEditorial() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clip = ClipCandidate(
            title: "Never pin this title", theme: "", reason: "", start: 0, end: 4, score: 80,
            transcript: [TranscriptSegment(start: 0.5, end: 3, text: "A clear tutorial.")]
        )
        let overlays = try CaptionOverlayRenderer().writeOverlays(
            clip: clip, ratio: .vertical, destinationDirectory: root, style: .editorial
        )
        #expect(overlays.count == 1)
        #expect(overlays.allSatisfy { $0.url.lastPathComponent.hasPrefix("caption-") })
        #expect(overlays.first?.start == 0.5)
    }
    #endif
}
