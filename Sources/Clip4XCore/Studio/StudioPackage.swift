import Foundation

public struct StudioDraft: Identifiable, Sendable {
    public var id: String { role }
    public let role: String
    public let text: String
}

extension StudioProject {
    /// Plain local briefs. No credentials, coding CLI or outbound transport.
    public func briefs(for index: Int) -> [StudioDraft] {
        guard cuts.indices.contains(index) else { return [] }
        let edit = cuts[index].edit
        let ranges = edit.timeline.clips.map(\.range.label).joined(separator: ", ")
        let cue = analysis.selects.compactMap(\.cue).first { !edit.timeline.offsets(forSource: $0.frame).isEmpty }
        let check = cue.map { "Compare source \(StudioTime.code($0.before)) with \(StudioTime.code($0.after))." }
            ?? "No linked frame comparison. Check the original recording."
        return [
            StudioDraft(role: "Editor", text: "Review \(edit.name) against \(source.url.lastPathComponent). \(check) Keep the voice intact. Use source ranges \(ranges)."),
            StudioDraft(role: "QA", text: "Check \(edit.settings.canvas.label) at phone width, both sides of each cut, quiet sections and the last caption. Expect \(edit.timeline.count) frames at 30 fps. Verify the exported file against its review digest."),
            StudioDraft(role: "Packaging", text: "Use the approved frame at source \(StudioTime.code(edit.posterFrame)) for \(title). Verify the title, chapters and any supplied credits before sharing. Leave unconfirmed claims and links out.")
        ]
    }
}

struct EpisodeManifest: Codable {
    let title: String
    let source: String
    let sourceSHA256: String
    let editFPS: Int
    let confirmedURL: String?
    let confirmedMaker: String?
    let cuts: [EpisodeCut]
}

struct EpisodeCut: Codable {
    let name: String
    let folder: String
    let frames: Int
    let width: Int
    let height: Int
    let audio: Bool
    let captions: Bool
    let srt: Bool
    let layout: StudioLayout
    let sha256: String
    let reviewID: UUID
    let posterSource: Int
    let poster: Int
    let ranges: [StudioOutline.RangeRow]
    let chapters: [StudioOutline.Chapter]
    let evidence: StudioOutline.Evidence?
    let titles: [String]
    let social: String
    let quoteSource: Int?
    let peaks: [UInt8]
    let tiles: Int

    init(
        project p: StudioProject, cut: StudioCut, review: StudioReview, folder: String,
        cards: [CaptionCard], peaks: [UInt8], tiles: Int
    ) {
        let edit = cut.edit
        let t = edit.timeline
        name = edit.name
        self.folder = folder
        frames = t.count
        width = edit.settings.canvas.width
        height = edit.settings.canvas.height
        layout = edit.settings.layout
        audio = review.hasAudio
        captions = edit.settings.captions && !cards.isEmpty
        srt = !cards.isEmpty
        sha256 = review.videoSHA256
        reviewID = review.id
        posterSource = edit.posterFrame
        poster = t.offsets(forSource: edit.posterFrame).first ?? 0
        let outline = StudioOutline(project: p, edit: edit)
        ranges = outline.ranges
        chapters = outline.chapters
        evidence = outline.evidence
        titles = outline.titles
        social = outline.social
        quoteSource = outline.quoteSource
        self.peaks = peaks
        self.tiles = tiles
    }
}

extension StudioStore {
    /// Stage, verify and expose a new package. The approved MP4 is only copied.
    /// All stills and filmstrip tiles are extracted from that copy, never from
    /// an unreviewed camera region that the edit may have intentionally hidden.
    public func package(
        _ project: StudioProject, indices: [Int], into destination: URL, status: StudioStatus = { _ in }
    ) async throws -> URL {
        guard destination.isFileURL, !indices.isEmpty, Set(indices).count == indices.count else {
            throw Clip4XError.exportFailed("Choose a local folder and distinct approved timelines.")
        }
        try project.validate()
        try await verifySource(project)
        let media = try await MediaTools.studio()
        var reviews = [StudioReview]()
        for i in indices {
            guard let review = try project.cut(i).review, review.approved else {
                throw Clip4XError.exportFailed("Review and approve each requested cut before packaging.")
            }
            reviews.append(try await verifyReview(project, index: i, id: review.id, approved: true))
        }

        let fm = FileManager.default
        let token = UUID().uuidString
        let staging = destination.appendingPathComponent(".clip4x-\(token)")
        let name = String(ClipFileName.safe(project.title).prefix(44))
        let final = destination.appendingPathComponent("\(name) - \(token.prefix(8))")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var outputs = [EpisodeCut]()
        for (order, i) in indices.enumerated() {
            let review = reviews[order]
            let cut = project.cuts[i]
            let folder = String(format: "cut-%02d", i + 1)
            status("Packaging \(cut.edit.name)")
            let directory = staging.appendingPathComponent(folder)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            let video = directory.appendingPathComponent("approved.mp4")
            try fm.copyItem(at: review.video(in: root), to: video)
            guard try await StudioDigest.file(video) == review.videoSHA256 else {
                throw Clip4XError.exportFailed("The exported file no longer matches the review.")
            }
            let probe = try await media.probeStudio(video)
            try probe.validateRender(edit: cut.edit, hasAudio: project.source.hasAudio)
            let copy = try probe.source(url: video, sha256: review.videoSHA256)
            let cards = StudioTranscript.cards(project.analysis.transcript, timeline: cut.edit.timeline)
            if !cards.isEmpty { try write(StudioTranscript.srt(cards), "captions.srt", directory) }
            let step = max(1, (review.length + 23) / 24)
            var args = MediaTools.localInput + [
                "-i", video.path, "-map", "0:v:0", "-vf", "fps=30/\(step):start_time=0:round=up,scale=180:-2",
                "-q:v", "3", "-start_number", "0", "tile-%d.jpg"
            ]
            let pcm = directory.appendingPathComponent("audio.pcm")
            if copy.hasAudio { args += ["-map", "0:a:0", "-ac", "1", "-ar", "8000", "-f", "s16le", pcm.path] }
            try await media.studioFFmpeg(args, in: directory)
            let peaks = copy.hasAudio ? try waveform(pcm, length: copy.length) : []
            if copy.hasAudio { try fm.removeItem(at: pcm) }
            let tiles = try fm.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("tile-") }.count
            let result = EpisodeCut(project: project, cut: cut, review: review, folder: folder, cards: cards, peaks: peaks, tiles: tiles)
            try await media.studioFrame(copy, at: result.poster, to: directory.appendingPathComponent("thumbnail.png"), filter: "null")
            if let cue = result.evidence {
                for (frame, file) in [(cue.before, "before.jpg"), (cue.after, "after.jpg")] {
                    try await media.studioFrame(copy, at: frame, to: directory.appendingPathComponent(file), filter: "scale=720:-2")
                }
            }
            outputs.append(result)
        }
        let manifest = EpisodeManifest(title: project.title, source: project.source.url.lastPathComponent,
                                       sourceSHA256: project.source.sha256, editFPS: StudioTime.fps,
                                       confirmedURL: project.confirmedURL, confirmedMaker: project.confirmedMaker, cuts: outputs)
        let json = try Self.encode(manifest)
        try json.write(to: staging.appendingPathComponent("episode.json"))
        try write(StudioXML.document(project, indices: indices), "timeline.fcpxml", staging)
        try write(notes(manifest), "episode.md", staging)
        try write(ReviewPage.html(json: json), "review.html", staging)
        try await verifySource(project)
        try Task.checkCancellation()
        return try locked {
            guard try load() == project else {
                throw Clip4XError.exportFailed("The project changed while packaging. Reopen it and check approvals.")
            }
            try fm.moveItem(at: staging, to: final)
            return final
        }
    }

    private func write(_ content: String, _ name: String, _ directory: URL) throws {
        try content.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func notes(_ manifest: EpisodeManifest) -> String {
        func literal(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "[", with: "\\[")
                .replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "\n", with: " ")
        }
        var lines = [
            "# \(literal(manifest.title))", "", "Open [offline review](review.html) to play the approved files.",
            "The [editable timeline](timeline.fcpxml) points to the original local recording. Relink it if moved.",
            "It carries cuts and source markers. The MP4s carry the reviewed framing and burned captions.",
            "", "Original recording · \(literal(manifest.source)) · 30 fps timecodes · exclusive out points."
        ]
        for cut in manifest.cuts {
            let video = "\(cut.folder)/approved.mp4"
            lines += ["", "## \(literal(cut.name))", "",
                      "[Approved video](\(video)) · \(cut.width)×\(cut.height) · \(StudioTime.code(cut.frames))",
                      "[Thumbnail](\(cut.folder)/thumbnail.png) · source \(StudioTime.code(cut.posterSource))"]
            if cut.srt { lines.append("[Caption sidecar](\(cut.folder)/captions.srt)") }
            lines += ["", "### Title options", ""] + cut.titles.map { "- \(literal($0))" }
            lines += ["", "### Suggested social copy", ""] + cut.social.components(separatedBy: .newlines).map { "    \($0)" }
            if let frame = cut.quoteSource {
                lines += ["", "Quoted from the supplied transcript at source \(StudioTime.code(frame)). Verify against the recording."]
            }
            lines += ["", "### Chapters and notes", ""]
            for chapter in cut.chapters {
                let link = "\(video)#t=\(StudioTime.seconds(chapter.frame))"
                lines.append("- [\(StudioTime.code(chapter.frame))](\(link))  \(literal(chapter.title)) · source \(StudioTime.code(chapter.source))")
            }
            lines += ["", "### Source edit list", ""]
            for range in cut.ranges {
                lines.append("- \(StudioTime.code(range.offset)) · \(literal(range.label)) · \(StudioRange(range.start, range.end).label)")
            }
            if let cue = cut.evidence {
                lines += ["", "Compare [before](\(cut.folder)/before.jpg) and [after](\(cut.folder)/after.jpg) · observed source change \(StudioTime.code(cue.cue))."]
            }
            lines += ["", "SHA-256 · \(cut.sha256)"]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
