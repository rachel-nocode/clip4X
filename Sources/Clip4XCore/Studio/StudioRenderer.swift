import Foundation

/// Renderable, aspect-preserving placements on the output canvas. The same
/// geometry drives the inspector still and every frame of the review file.
public struct StudioGeometry: Equatable, Sendable {
    public struct Panel: Equatable, Sendable {
        public let crop: CropPlan
        public let placement: CropPlan
    }
    public let main: Panel
    public let face: Panel?

    public init(project: StudioProject, settings: StudioSettings) throws {
        let size = project.source.size
        let vertical = settings.canvas == .vertical
        guard settings.layout == .source || project.analysis.demo != nil,
              settings.layout != .pair || project.analysis.face != nil else {
            throw Clip4XError.invalidMedia("Pin the necessary regions in the source first.")
        }
        let region = settings.layout == .source ? .full : (project.analysis.demo ?? .full)
        let crop = region.cropPlan(in: size)
        let height = vertical ? (settings.captions ? 1290 : 1480) : (settings.captions ? 880 : 1080)
        let width = vertical ? 908 : 1920
        let left = vertical ? 48 : 0
        let top = vertical ? 130 : 0
        func fit(_ crop: CropPlan, _ w: Int, _ h: Int) -> (Int, Int) {
            let ratio = min(Double(w) / Double(crop.width), Double(h) / Double(crop.height))
            return (max(2, PixelMath.even(Int((Double(crop.width) * ratio).rounded()))),
                    max(2, PixelMath.even(Int((Double(crop.height) * ratio).rounded()))))
        }
        func panel(_ crop: CropPlan, _ size: (Int, Int), _ midX: Int, _ midY: Int) -> Panel {
            Panel(crop: crop, placement: CropPlan(x: PixelMath.even(midX - size.0 / 2), y: PixelMath.even(midY - size.1 / 2),
                                                 width: size.0, height: size.1))
        }
        if settings.layout == .pair, let face = project.analysis.face {
            let portrait = face.cropPlan(in: size)
            let gap = 28
            if vertical {
                let m = fit(crop, width, PixelMath.even(height * 64 / 100))
                let f = fit(portrait, width, min(546, height - m.1 - gap))
                let y = top + (height - m.1 - f.1 - gap) / 2
                self.main = panel(crop, m, left + width / 2, y + m.1 / 2)
                self.face = panel(portrait, f, left + width / 2, y + m.1 + gap + f.1 / 2)
            } else {
                let m = fit(crop, 1320, height - 48)
                let f = fit(portrait, min(640, width - m.0 - gap - 48), height - 48)
                let x = (width - m.0 - gap - f.0) / 2
                self.main = panel(crop, m, x + m.0 / 2, height / 2)
                self.face = panel(portrait, f, x + m.0 + gap + f.0 / 2, height / 2)
            }
        } else {
            self.main = panel(crop, fit(crop, width, height), left + width / 2, top + height / 2)
            self.face = nil
        }
    }

    func graph(canvas: StudioCanvas, captions: Bool) -> [String] {
        func chain(_ panel: Panel) -> String {
            let box = panel.placement
            return "\(panel.crop.ffmpegFilter),scale=\(box.width):\(box.height):flags=lanczos,setsar=1,format=yuv420p"
        }
        let box = main.placement
        let base = chain(main) + ",pad=\(canvas.width):\(canvas.height):\(box.x):\(box.y):color=0x101418"
        var filters = [String]()
        if let face {
            filters += [
                "[source]split[primary][camera]",
                "[primary]\(base)[matte]",
                "[camera]\(chain(face))[speaker]",
                "[matte][speaker]overlay=\(face.placement.x):\(face.placement.y):shortest=1[framed]"
            ]
        } else {
            filters.append("[source]\(base)[framed]")
        }
        filters.append("[framed]" + (captions ? "ass=filename=cards.ass," : "") + "format=yuv420p,setsar=1[out]")
        return filters
    }
}

extension StudioStore {
    /// Generate a disposable framing proof. Only renderReview can mint a review.
    public func previewStill(_ project: StudioProject, index: Int, at frame: Int) async throws -> Data {
        try project.validate()
        let edit = try project.cut(index).edit
        guard let pos = edit.timeline.position(at: frame) else { throw Clip4XError.invalidMedia("Choose a timeline frame.") }
        try await verifySource(project)
        let media = try await MediaTools.studio()
        let dir = root.appendingPathComponent("still-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let geometry = try StudioGeometry(project: project, settings: edit.settings)
        let time = StudioTime.secondsFor(frame)
        let cards = StudioTranscript.cards(project.analysis.transcript, timeline: edit.timeline)
            .filter { $0.start <= time && time < $0.end }.map { CaptionCard(start: 0, end: 1, text: $0.text) }
        let burn = try await media.prepareCaptions(cards, settings: edit.settings, in: dir)
        let graph = ["[0:v:0]setpts=PTS-STARTPTS[source]"] + geometry.graph(canvas: edit.settings.canvas, captions: burn)
        try await media.studioFFmpeg(MediaTools.localInput + [
            "-ss", StudioTime.seconds(pos.source), "-i", project.source.url.path,
            "-filter_complex_threads", "2", "-filter_complex", graph.joined(separator: ";"),
            "-map", "[out]", "-frames:v", "1", "-update", "1", "preview.png"
        ], in: dir)
        return try Data(contentsOf: dir.appendingPathComponent("preview.png"))
    }

    public func renderReview(
        _ project: StudioProject, index: Int, status: StudioStatus = { _ in }
    ) async throws -> StudioProject {
        try project.validate()
        let cut = try project.cut(index)
        status("Verifying original recording")
        try await verifySource(project)
        let media = try await MediaTools.studio()
        let id = UUID()
        let dir = root.appendingPathComponent("render-\(id.uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("proof.mp4")
        status("Rendering \(cut.edit.name)")
        try await media.render(project: project, edit: cut.edit, directory: dir, output: file, status: status)
        status("Checking video frames, audio and edit length")
        let result = try await media.probeStudio(file)
        try result.validateRender(edit: cut.edit, hasAudio: project.source.hasAudio)
        try await verifySource(project)
        let receipt = try await StudioReview(id: id, inputsSHA256: StudioDigest.inputs(project: project, cut: cut),
                                             videoSHA256: StudioDigest.file(file), length: cut.edit.timeline.count,
                                             hasAudio: project.source.hasAudio, approved: false)
        var updated = project
        updated.cuts[index].review = receipt
        let final = receipt.video(in: root)
        try fm.moveItem(at: file, to: final)
        do {
            return try save(updated)
        } catch {
            try? fm.removeItem(at: final)
            throw error
        }
    }
}

private extension MediaTools {
    func prepareCaptions(_ cards: [CaptionCard], settings: StudioSettings, in dir: URL) async throws -> Bool {
        guard settings.captions, !cards.isEmpty else { return false }
        let filters = try await ProcessRunner.run(ffmpegPath, ["-hide_banner", "-filters"])
        guard filters.stdout.contains(" ass ") else {
            throw Clip4XError.exportFailed("Burned captions need FFmpeg with libass. On Mac use brew install ffmpeg-full, or turn captions off for an SRT sidecar.")
        }
        try StudioTranscript.ass(cards, canvas: settings.canvas)
            .write(to: dir.appendingPathComponent("cards.ass"), atomically: true, encoding: .utf8)
        return true
    }

    func render(
        project: StudioProject, edit: StudioEdit, directory dir: URL, output: URL, status: StudioStatus
    ) async throws {
        // Bound simultaneous decoders on large edits. Intermediate movies retain
        // PCM so adding an edit does not add AAC priming delays at the joins.
        let groupSize = 8
        let clips = edit.timeline.clips
        let many = clips.count > groupSize
        var parts = [String]()
        let geometry = try StudioGeometry(project: project, settings: edit.settings)
        let allCards = edit.settings.captions
            ? StudioTranscript.cards(project.analysis.transcript, timeline: edit.timeline) : []
        for i in stride(from: 0, to: clips.count, by: groupSize) {
            let group = Array(clips[i..<min(i + groupSize, clips.count)])
            let part = "part-\(i).mov"
            parts.append("file '\(part)'")
            if many { status("Rendering clips \(i + 1)–\(i + group.count) of \(clips.count)") }
            let cards = StudioTranscript.window(allCards, start: edit.timeline.offset(of: i), count: StudioTimeline(group).count)
            let burn = try await prepareCaptions(cards, settings: edit.settings, in: dir)
            var args = ["-filter_complex_threads", "3"]
            var filters = [String]()
            var inputs = ""
            for (j, clip) in group.enumerated() {
                let range = clip.range
                args += Self.localInput + ["-threads", "2", "-ss", StudioTime.seconds(range.start),
                                          "-t", StudioTime.seconds(range.count + 3), "-i", project.source.url.path]
                // Normalize VFR sources to the editing grid. Only pad a rounding
                // gap at EOF. A larger shortfall must fail the frame-count gate.
                filters.append("[\(j):v:0]fps=30:start_time=0,tpad=stop_mode=clone:stop_duration=0.067,trim=end_frame=\(range.count),setpts=N/(30*TB)[v\(j)]")
                inputs += "[v\(j)]"
                if project.source.hasAudio {
                    let samples = range.count * 1600
                    filters.append("[\(j):a:0]aresample=48000:async=1:first_pts=0,apad=whole_len=\(samples),atrim=end_sample=\(samples),asetpts=N/SR/TB[a\(j)]")
                    inputs += "[a\(j)]"
                }
            }
            let audio = project.source.hasAudio
            filters.append(inputs + "concat=n=\(group.count):v=1:a=\(audio ? 1 : 0)[source]" + (audio ? "[voice]" : ""))
            filters += geometry.graph(canvas: edit.settings.canvas, captions: burn)
            args += ["-filter_complex", filters.joined(separator: ";"), "-map", "[out]"]
            if audio {
                args += ["-map", "[voice]"]
                args += many ? ["-c:a", "pcm_s16le"] : ["-c:a", "aac", "-b:a", "192k"]
            }
            args += ["-map_metadata", "-1", "-map_chapters", "-1", "-c:v", "libx264", "-preset", "fast",
                     "-crf", "17", "-threads", "4", "-pix_fmt", "yuv420p", "-r", "30",
                     "-video_track_timescale", "30000", "-movflags", "+faststart", many ? part : output.path]
            try await studioFFmpeg(args, in: dir)
        }
        if many {
            try (parts.joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent("parts.txt"), atomically: true, encoding: .utf8)
            var args = ["-f", "concat", "-safe", "1", "-protocol_whitelist", "file", "-i", "parts.txt", "-c:v", "copy"]
            if project.source.hasAudio { args += ["-c:a", "aac", "-b:a", "192k"] }
            try await studioFFmpeg(args + ["-movflags", "+faststart", output.path], in: dir)
        }
    }
}
