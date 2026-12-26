import Foundation
import Testing
@testable import Clip4XCore

@Test func exportPipelineCreatesCaptionedVerticalClip() async throws {
    guard let ffmpeg = await ToolLocator.find("ffmpeg"),
          let ffprobe = await ToolLocator.find("ffprobe") else {
        return
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip4x-export-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let sourceURL = root.appendingPathComponent("source.mp4")
    let overlaysURL = root.appendingPathComponent("overlays")
    let outputURL = root.appendingPathComponent("output.mp4")

    _ = try await ProcessRunner.run(ffmpeg, [
        "-y",
        "-f", "lavfi",
        "-i", "testsrc2=size=1280x720:rate=30",
        "-f", "lavfi",
        "-i", "sine=frequency=440:sample_rate=44100",
        "-t", "2.5",
        "-c:v", "libx264",
        "-pix_fmt", "yuv420p",
        "-c:a", "aac",
        sourceURL.path
    ])

    let clip = ClipCandidate(
        title: "Clean clip export",
        theme: "export",
        reason: "smoke test",
        start: 0,
        end: 2.2,
        score: 90,
        transcript: [
            TranscriptSegment(start: 0, end: 2.2, text: "This caption should render on the exported vertical clip.")
        ]
    )

    let mediaTools = MediaTools(ffmpegPath: ffmpeg, ffprobePath: ffprobe)
    let overlays = try CaptionOverlayRenderer().writeOverlays(
        clip: clip,
        ratio: .vertical,
        destinationDirectory: overlaysURL
    )
    try await mediaTools.exportComposedClip(
        videoURL: sourceURL,
        clip: clip,
        ratio: .vertical,
        overlays: overlays,
        destinationURL: outputURL
    )

    #expect(FileManager.default.fileExists(atPath: outputURL.path))
    let outputSize = try await mediaTools.probeVideoSize(videoURL: outputURL)
    #expect(outputSize == VideoSize(width: 1080, height: 1920))
}

@Test func exportPipelineStacksPinnedFaceAndDemo() async throws {
    guard let ffmpeg = await ToolLocator.find("ffmpeg"),
          let ffprobe = await ToolLocator.find("ffprobe") else {
        return
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip4x-stack-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let sourceURL = root.appendingPathComponent("source.mp4")
    let outputURL = root.appendingPathComponent("stack.mp4")

    _ = try await ProcessRunner.run(ffmpeg, [
        "-y",
        "-f", "lavfi",
        "-i", "testsrc2=size=1920x1080:rate=24",
        "-f", "lavfi",
        "-i", "sine=frequency=330:sample_rate=44100",
        "-t", "1.2",
        "-c:v", "libx264",
        "-pix_fmt", "yuv420p",
        "-c:a", "aac",
        sourceURL.path
    ])

    let clip = ClipCandidate(
        title: "Stack export",
        theme: "stack",
        reason: "smoke test",
        start: 0,
        end: 1.0,
        score: 80,
        transcript: []
    )
    let mediaTools = MediaTools(ffmpegPath: ffmpeg, ffprobePath: ffprobe)
    let scene = ScenePlan(
        face: NormalizedRect(x: 0.28, y: 0.42, width: 0.44, height: 0.52),
        demo: NormalizedRect(x: 0.18, y: 0.04, width: 0.64, height: 0.34),
        demoDetected: true,
        sourceSize: VideoSize(width: 1920, height: 1080)
    )
    try await mediaTools.exportComposedClip(
        videoURL: sourceURL,
        clip: clip,
        ratio: .vertical,
        overlays: [],
        destinationURL: outputURL,
        layout: scene.resolve(layout: .stack, ratio: .vertical, style: .talkingHead)
    )

    #expect(FileManager.default.fileExists(atPath: outputURL.path))
    let outputSize = try await mediaTools.probeVideoSize(videoURL: outputURL)
    #expect(outputSize == VideoSize(width: 1080, height: 1920))
}

@Test func editorialEndToEndExportIncludesCleanCaptionAndKeepsPanelRegions() async throws {
    guard let ffmpeg = await ToolLocator.find("ffmpeg"),
          let ffprobe = await ToolLocator.find("ffprobe") else { return }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("clip4x-editorial-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.mp4")
    let output = root.appendingPathComponent("editorial.mp4")
    _ = try await ProcessRunner.run(ffmpeg, [
        "-y", "-f", "lavfi", "-i", "testsrc2=size=1440x900:rate=24",
        "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo",
        "-t", "1.2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", source.path
    ])
    let clip = ClipCandidate(
        title: "Original sample", theme: "", reason: "", start: 0, end: 1.0, score: 90,
        transcript: [TranscriptSegment(start: 0.1, end: 0.8, text: "This is the result.")]
    )
    let layout = ResolvedLayout.stack(
        face: CropPlan(x: 720, y: 450, width: 720, height: 450),
        demo: CropPlan(x: 0, y: 0, width: 1440, height: 440),
        style: .editorial
    )
    let overlays = try CaptionOverlayRenderer().writeOverlays(
        clip: clip, ratio: .vertical, destinationDirectory: root.appendingPathComponent("pngs"),
        layout: layout, style: .editorial
    )
    let media = MediaTools(ffmpegPath: ffmpeg, ffprobePath: ffprobe)
    try await media.exportComposedClip(
        videoURL: source, clip: clip, ratio: .vertical, overlays: overlays,
        destinationURL: output, layout: layout, style: .editorial
    )
    let inspection = try await media.inspectMedia(videoURL: output)
    #expect(WorkflowQC.validate(inspection, expectedDuration: clip.duration).passed)
}
