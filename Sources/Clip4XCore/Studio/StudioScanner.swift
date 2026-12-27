import Foundation
#if canImport(Vision)
import Vision
#endif

public enum StudioSpeech: Sendable {
    case none
    case json(URL)
    case localWhisperModel(URL)
    case existing([TranscriptSegment])
}

public typealias StudioStatus = @Sendable (String) -> Void

extension StudioStore {
    public func create(
        source url: URL, title: String? = nil, demo: NormalizedRect? = nil, face: NormalizedRect? = nil,
        speech: StudioSpeech = .none, readScreenText: Bool = true, status: StudioStatus = { _ in }
    ) async throws -> StudioProject {
        let fm = FileManager.default
        guard root.isFileURL, url.isFileURL, url.host?.isEmpty != false, !fm.fileExists(atPath: document.path) else {
            throw Clip4XError.invalidMedia("Choose a local recording and a new project folder.")
        }
        let media = try await MediaTools.studio()
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        status("Checking recording")
        let digest = try await StudioDigest.file(path)
        let source = try await media.probeStudio(path).source(url: path, sha256: digest)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let analysis = try await scan(media, source: source, demo: demo, face: face, speech: speech,
                                      readScreenText: readScreenText, status: status)
        let project = try StudioProject(source: source, title: title ?? url.deletingPathExtension().lastPathComponent,
                                        analysis: analysis)
        try await verifySource(project)
        return try save(project)
    }

    /// Re-indexing preserves the owner's cuts. Applying a new suggestion is explicit.
    public func rescan(
        _ project: StudioProject, demo: NormalizedRect?, face: NormalizedRect?,
        speech: StudioSpeech? = nil, readScreenText: Bool? = nil, status: StudioStatus = { _ in }
    ) async throws -> StudioProject {
        try await verifySource(project)
        let media = try await MediaTools.studio()
        let analysis = try await scan(media, source: project.source, demo: demo, face: face,
                                      speech: speech ?? .existing(project.analysis.transcript),
                                      readScreenText: readScreenText ?? project.analysis.screenTextEnabled ?? true,
                                      previous: project.analysis, status: status)
        var next = project
        try next.replaceAnalysis(analysis)
        try await verifySource(next)
        return try save(next)
    }

    private func scan(
        _ media: MediaTools, source: StudioSource, demo: NormalizedRect?, face: NormalizedRect?,
        speech: StudioSpeech, readScreenText: Bool, previous: StudioAnalysis? = nil, status: StudioStatus
    ) async throws -> StudioAnalysis {
        try demo?.validatePin()
        try face?.validatePin()
        if let demo, let face, demo.overlapRatio(with: face) > 0.2 {
            throw Clip4XError.invalidMedia("Choose distinct demo and face regions.")
        }
        let id = UUID()
        let fm = FileManager.default
        let directory = root.appendingPathComponent("index-\(id.uuidString)")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let cache = directory.appendingPathComponent("samples")
        try fm.createDirectory(at: cache, withIntermediateDirectories: false)
        var complete = false
        defer { try? fm.removeItem(at: complete ? cache : directory) }

        let step = max(15, (source.length + 149) / 150)
        let index: URL
        let indexID: UUID
        let indexHash: String
        let peaks: [UInt8]
        if let old = previous, let oldID = old.sampleID, let file = old.samples(in: root),
           old.stripStep == step, old.peaks.count == (source.hasAudio ? min(36_000, source.length * 4) : 0),
           let hash = old.sampleSHA256, (try? await StudioDigest.file(file)) == hash,
           (0..<old.stripCount).allSatisfy({ fm.isReadableFile(atPath: old.directory(in: root).appendingPathComponent("tile-\($0).jpg").path) }) {
            // One small index per recording. It is safe to remove the file.
            // A missing or modified index triggers a fresh decode next time.
            try Task.checkCancellation()
            status("Reusing verified screen samples")
            index = file
            indexID = oldID
            indexHash = hash
            peaks = old.peaks
            for i in 0..<old.stripCount {
                let tile = "tile-\(i).jpg"
                try fm.copyItem(at: old.directory(in: root).appendingPathComponent(tile), to: directory.appendingPathComponent(tile))
            }
        } else {
            status("Sampling the screen and audio")
            let sampleFilter = "fps=\(RevealDetector.rate):start_time=0:round=up,scale=\(RevealDetector.width):\(RevealDetector.height):flags=area,format=gray"
            var args = MediaTools.localInput + [
                "-threads", "3", "-filter_threads", "2", "-i", source.url.path,
                "-map", "0:v:0", "-vf", sampleFilter, "-f", "rawvideo", "screen.gray",
                "-map", "0:v:0", "-vf", "fps=30/\(step):start_time=0:round=up,scale=240:-2",
                "-q:v", "4", "-start_number", "0", "tile-%d.jpg"
            ]
            if source.hasAudio {
                args += ["-map", "0:a:0", "-af", "aresample=8000:async=1:first_pts=0", "-ac", "1",
                         "-t", StudioTime.seconds(source.length), "-f", "s16le", "samples/audio.pcm"]
            }
            try await media.studioFFmpeg(args, in: directory)
            index = directory.appendingPathComponent("screen.gray")
            indexID = id
            indexHash = try await StudioDigest.file(index)
            peaks = source.hasAudio ? try waveform(cache.appendingPathComponent("audio.pcm"), length: source.length) : []
        }
        let stripCount = try fm.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("tile-") }.count
        guard stripCount > 0 else { throw Clip4XError.invalidMedia("This recording produced no preview frames.") }

        status("Comparing changes across the recording")
        // This pass has no dependency on audio, transcripts, Vision or any ranker.
        let samples = try Data(contentsOf: index, options: .alwaysMapped)
        let frames = samples.count / (RevealDetector.width * RevealDetector.height)
        guard abs(frames * 6 - source.length) <= 12 else {
            throw Clip4XError.invalidMedia("Decoded video length differs from the source index.")
        }
        var cues = try RevealDetector.observe(samples, demo: demo, length: source.length)

        let segments: [TranscriptSegment]
        switch speech {
        case .none: segments = []
        case .existing(let existing): segments = existing
        case .json(let file):
            status("Linking transcript timestamps")
            segments = try StudioTranscript.load(file, length: source.length)
        case .localWhisperModel(let model):
            guard source.hasAudio, model.isFileURL, model.pathExtension == "pt", model.path.hasPrefix("/"),
                  fm.isReadableFile(atPath: model.path) else {
                throw Clip4XError.invalidMedia("Choose a trusted, installed Whisper .pt file and a recording with audio.")
            }
            guard let whisper = await ToolLocator.find("whisper") else { throw Clip4XError.missingTool("whisper") }
            status("Transcribing with the selected local model")
            let audio = cache.appendingPathComponent("voice.wav")
            try await media.studioFFmpeg(MediaTools.localInput + [
                "-i", source.url.path, "-map", "0:a:0", "-ac", "1", "-ar", "16000", audio.path
            ])
            do {
                segments = try await WhisperTranscriber(whisperPath: whisper, model: model.path)
                    .transcribe(audioURL: audio, outputDirectory: cache, ffmpegPath: media.ffmpegPath)
            } catch Clip4XError.noTranscript {
                segments = []
            }
        }
        try StudioTranscript.validate(segments, length: source.length)

        if readScreenText {
            status("Checking held text on selected frames")
            let shortlist = RevealDetector.rank(cues: cues, transcript: segments, length: source.length)
            for cue in shortlist.compactMap(\.cue).filter(\.stable).prefix(5) {
                try Task.checkCancellation()
                guard let index = cues.firstIndex(where: { $0.frame == cue.frame }) else { continue }
                if let previous, previous.demo == demo, previous.screenTextEnabled == true,
                   let old = previous.selects.compactMap(\.cue).first(where: { $0.frame == cue.frame }),
                   old.held == cue.held, !old.newText.isEmpty {
                    cues[index].newText = old.newText
                    continue
                }
                // OCR is optional corroboration. Only show new lines seen twice.
                cues[index].newText = (try? await readChange(cue, source: source, demo: demo, media: media, cache: cache)) ?? []
            }
        }
        let selects = RevealDetector.rank(cues: cues, transcript: segments, length: source.length)
        var analysis = StudioAnalysis(id: id, demo: demo, face: face, transcript: segments, selects: selects, peaks: peaks,
                                      stripStep: step, stripCount: stripCount, observedCount: cues.count)
        analysis.sampleID = indexID
        analysis.sampleSHA256 = indexHash
        analysis.screenTextEnabled = readScreenText
        analysis.omittedSwitches = StudioTimeline.quietSwitches(cues: cues, peaks: peaks, speech: segments,
                                                                length: source.length, audioSpan: source.audioSpan)
        status("Saving comparison frames")
        for cue in selects.compactMap(\.cue) {
            for frame in [cue.before, cue.after] {
                let url = analysis.evidence(in: root, at: frame)
                guard !fm.fileExists(atPath: url.path) else { continue }
                try await media.studioFrame(source, at: frame, to: url, filter: "scale='min(iw,960)':-2")
            }
        }
        complete = true
        return analysis
    }

    /// Peak envelopes of actual mono samples. At most 36,000 values per project.
    func waveform(_ url: URL, length: Int) throws -> [UInt8] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let count = min(36_000, length * 4)
        let samples = Int(ceil(StudioTime.secondsFor(length) * 8000))
        return data.withUnsafeBytes { raw in
            let pcm = raw.bindMemory(to: Int16.self)
            return (0..<count).map { i in
                var peak = 0
                let start = min(pcm.count, i * samples / count)
                let end = min(pcm.count, (i + 1) * samples / count)
                for j in start..<end { peak = max(peak, abs(Int(Int16(littleEndian: pcm[j])))) }
                return UInt8(min(255, peak / 128))
            }
        }
    }

    private func readChange(
        _ cue: FrameCue, source: StudioSource, demo: NormalizedRect?, media: MediaTools, cache: URL
    ) async throws -> [String] {
        var sets = [[String]]()
        let region = (demo ?? .full).cropPlan(in: source.size)
        for frame in [cue.before, cue.after, cue.frame + min(42, cue.held - 6)] {
            let file = cache.appendingPathComponent("\(UUID().uuidString).png")
            try await media.studioFrame(source, at: frame, to: file, filter: "\(region.ffmpegFilter),scale='min(iw,1280)':-2")
            #if canImport(Vision)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(url: file, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { observation -> String? in
                guard let best = observation.topCandidates(1).first, best.confidence >= 0.65 else { return nil }
                return best.string
            }
            #else
            guard let path = await ToolLocator.find("tesseract") else { return [] }
            let result = try await ProcessRunner.run(path, [file.path, "stdout", "--psm", "6"],
                                                     environment: ["OMP_THREAD_LIMIT": "1"])
            let lines = result.stdout.components(separatedBy: .newlines)
            #endif
            let trim = CharacterSet.alphanumerics.inverted
            sets.append(lines.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: trim) }
                .filter { (4...72).contains($0.count) && $0.filter(\.isLetter).count >= 3
                    && !$0.contains(where: { "{}[]<>©@".contains($0) }) })
        }
        let new = Set(sets[1]).intersection(sets[2]).subtracting(sets[0])
        return Array(new.sorted().prefix(3))
    }
}
