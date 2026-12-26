import AppKit
import Clip4XCore
import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published var sourceURL: URL?
    @Published var outputDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop")
        .appendingPathComponent("Clip4X Exports")
    @Published var selectedRatio: ExportRatio = .vertical
    @Published var selectedLayout: ExportLayout = .auto
    @Published var selectedPresentation: PresentationStyle = .editorial
    @Published private var approvals: [ClipReviewKey: URL] = [:]
    private var renderedPreviews: [ClipReviewKey: URL] = [:]
    @Published var rankerPreference: MomentRankerPreference = .auto
    @Published var clips: [ClipCandidate] = []
    @Published var isWorking = false
    /// 0...1 progress for batch work (export/upload). `nil` = indeterminate.
    @Published var progress: Double?
    @Published var status = "Drop a video to start."
    @Published var log: [String] = []
    @Published var transcriptCount = 0

    let youtubeAuth = YouTubeAuthManager()

    private let fileManager = FileManager.default
    private var cancellables = Set<AnyCancellable>()

    init() {
        youtubeAuth.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            loadVideo(url)
        }
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
        }
    }

    func loadVideo(_ url: URL) {
        approvals.removeAll()
        renderedPreviews.removeAll()
        sourceURL = url
        clips = []
        transcriptCount = 0
        status = "Ready: \(url.lastPathComponent)"
        log = ["Loaded \(url.path)"]
    }

    func analyze() {
        guard sourceURL != nil, !isWorking else { return }
        isWorking = true
        progress = nil
        approvals.removeAll()
        renderedPreviews.removeAll()
        clips = []
        transcriptCount = 0

        Task {
            do {
                try await runAnalysis()
            } catch {
                status = error.localizedDescription
                appendLog(error.localizedDescription)
            }
            isWorking = false
        }
    }

    /// Paste a YouTube URL, verify it belongs to the connected channel, download,
    /// then run Find Clips.
    func importYouTubeVideo(_ urlString: String) {
        guard !isWorking else { return }
        guard youtubeAuth.isConnected else {
            status = "Connect YouTube first."
            return
        }
        guard youtubeAuth.canImportOwnVideos else {
            status = YouTubeImportError.reconnectRequired.localizedDescription
            youtubeAuth.markError("Reconnect YouTube — import needs an extra permission.")
            return
        }

        isWorking = true
        progress = nil
        Task {
            do {
                guard let videoID = YouTubeVideoID.parse(urlString) else {
                    throw YouTubeImportError.invalidURL
                }

                status = "Checking ownership…"
                appendLog("Checking ownership for \(videoID)")
                let token = try await youtubeAuth.validToken()
                let video = try await YouTubeLibrary().verifyOwnership(videoID: videoID, accessToken: token)

                guard let ytdlp = await ToolLocator.find("yt-dlp") else {
                    throw Clip4XError.missingTool("yt-dlp")
                }
                status = "Downloading \(video.title)…"
                appendLog("Downloading \(video.title)")
                let fileURL = try await YouTubeDownloader().download(videoID: videoID, ytDlpPath: ytdlp)

                loadVideo(fileURL)
                appendLog("Imported YouTube video \(videoID)")
                try await runAnalysis()
            } catch {
                status = error.localizedDescription
                appendLog(error.localizedDescription)
                if case YouTubeImportError.reconnectRequired = error {
                    youtubeAuth.markError("Reconnect YouTube — import needs an extra permission.")
                }
            }
            isWorking = false
        }
    }

    private func runAnalysis() async throws {
        guard let sourceURL else { return }

        let pipeline = try await ClipPipeline.make(rankerPreference: rankerPreference)
        let workDirectory = try makeWorkDirectory()
        status = "Analyzing"
        appendLog("Checking local tools")
        let result = try await pipeline.analyze(videoURL: sourceURL, workDirectory: workDirectory)
        transcriptCount = result.segments.count
        clips = result.clips
        if let rankerName = result.rankerName {
            appendLog("\(rankerName)-ranked clips: \(clips.count)")
        } else {
            appendLog("Used local heuristic for clip ranking")
        }
        status = clips.isEmpty ? "No clips found" : "Found \(clips.count) clip candidates"
        appendLog("Transcript segments: \(result.segments.count)")
        appendLog("Clip candidates: \(clips.count)")
    }

    var exportOptions: ExportOptions {
        ExportOptions(ratio: selectedRatio, layout: selectedLayout, style: .preset(selectedPresentation))
    }

    private func reviewKey(for clip: ClipCandidate) -> ClipReviewKey? {
        guard let sourceURL else { return nil }
        return ClipReviewKey(sourceURL: sourceURL, clip: clip, options: exportOptions)
    }

    private func approvedPreview(for clip: ClipCandidate) -> URL? {
        guard let key = reviewKey(for: clip),
              let url = approvals[key],
              fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func isApproved(_ clip: ClipCandidate) -> Bool {
        approvedPreview(for: clip) != nil
    }

    var canExportSelected: Bool {
        let selected = clips.filter(\.isSelected)
        return !isWorking && !selected.isEmpty && selected.allSatisfy { isApproved($0) }
    }

    func approvePreview(_ preview: ClipReviewPreview) -> Bool {
        guard let clip = clips.first(where: { $0.id == preview.key.clipID }),
              reviewKey(for: clip) == preview.key,
              renderedPreviews[preview.key] == preview.url,
              fileManager.fileExists(atPath: preview.url.path) else {
            status = "The cut or framing changed. Review the new preview first."
            return false
        }
        approvals[preview.key] = preview.url
        status = "Approved: \(clip.title)"
        return true
    }

    func exportSelected() {
        guard let sourceURL, !isWorking else { return }
        guard canExportSelected else {
            status = "Preview and approve every selected cut before export."
            return
        }
        let selectedClips = clips.filter(\.isSelected)
        guard !selectedClips.isEmpty else {
            status = "Select at least one clip."
            return
        }

        isWorking = true
        progress = 0
        Task {
            do {
                let exportRoot = exportRoot(for: sourceURL)
                try fileManager.createDirectory(at: exportRoot, withIntermediateDirectories: true)

                for (index, clip) in selectedClips.enumerated() {
                    status = "Exporting \(clip.title) (\(index + 1) of \(selectedClips.count))"
                    let outputURL = try await exportClip(
                        clip,
                        exportRoot: exportRoot
                    )
                    progress = Double(index + 1) / Double(selectedClips.count)
                    appendLog("Exported \(outputURL.path)")
                }

                status = "Exported \(selectedClips.count) clip\(selectedClips.count == 1 ? "" : "s")"
                NSWorkspace.shared.open(exportRoot)
            } catch {
                status = error.localizedDescription
                appendLog(error.localizedDescription)
            }
            isWorking = false
            progress = nil
        }
    }

    /// Copy the exact reviewed bytes rather than render again with settings that
    /// may differ. Use a unique destination and never overwrite another cut.
    private func exportClip(
        _ clip: ClipCandidate,
        exportRoot: URL
    ) async throws -> URL {
        guard let approved = approvedPreview(for: clip) else {
            throw Clip4XError.exportFailed("Review and approve this cut first.")
        }
        let baseName = ClipFileName.clipFile(title: clip.title, start: clip.start)
        let outputURL = exportRoot
            .appendingPathComponent(baseName + "-" + String(UUID().uuidString.prefix(8)))
            .appendingPathExtension("mp4")
        try fileManager.copyItem(at: approved, to: outputURL)
        markExported(clipID: clip.id, url: outputURL)
        return outputURL
    }

    /// A preview is the actual full-quality export, not a mock or source video.
    /// Each source/clip/settings combination gets its own unique cache file.
    func composedPreview(for clip: ClipCandidate) async -> ClipReviewPreview? {
        guard !isWorking, let sourceURL, let key = reviewKey(for: clip) else { return nil }
        if let cached = renderedPreviews[key], fileManager.fileExists(atPath: cached.path) {
            return ClipReviewPreview(key: key, url: cached)
        }
        do {
            let pipeline = try await ClipPipeline.make(requireWhisper: false)
            let sourceSize = try await pipeline.mediaTools.probeVideoSize(videoURL: sourceURL)
            let workDirectory = try makeWorkDirectory()
            let outputURL = workDirectory.appendingPathComponent("review.mp4")
            try await pipeline.exportClip(
                videoURL: sourceURL,
                clip: clip,
                sourceSize: sourceSize,
                options: key.options,
                destinationURL: outputURL,
                workDirectory: workDirectory
            )
            let inspection = try await pipeline.mediaTools.inspectMedia(videoURL: outputURL)
            let expected = key.options.ratio.outputSize
            guard inspection.width == expected.width,
                  inspection.height == expected.height,
                  inspection.videoCodec?.lowercased() == "h264",
                  inspection.audioCodec?.lowercased() == "aac",
                  abs(inspection.duration - clip.duration) < 0.75 else {
                throw Clip4XError.exportFailed("Preview failed resolution, H.264/AAC codec, or duration checks.")
            }
            guard !Task.isCancelled, reviewKey(for: clip) == key,
                  clips.contains(where: { $0.id == clip.id }) else { return nil }
            renderedPreviews[key] = outputURL
            return ClipReviewPreview(key: key, url: outputURL)
        } catch {
            appendLog("Preview render failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - YouTube

    func connectYouTube() {
        Task {
            await youtubeAuth.connect()
            if let error = youtubeAuth.lastError {
                appendLog("YouTube: \(error)")
            } else if youtubeAuth.isConnected {
                appendLog("Connected to YouTube")
            }
        }
    }

    func disconnectYouTube() {
        youtubeAuth.disconnect()
        appendLog("Disconnected from YouTube")
    }

    /// Copies and uploads the exact approved previews as Shorts.
    /// When `schedule` is set, the videos publish privately at that time.
    func uploadSelected(schedule: Date? = nil) {
        guard let sourceURL, !isWorking else { return }
        guard canExportSelected else {
            status = "Preview and approve every selected cut before upload."
            return
        }
        guard youtubeAuth.isConnected else {
            status = "Connect YouTube first."
            return
        }
        let selectedClips = clips.filter(\.isSelected)
        guard !selectedClips.isEmpty else {
            status = "Select at least one clip."
            return
        }

        isWorking = true
        progress = 0
        Task {
            do {
                let exportRoot = exportRoot(for: sourceURL)
                try fileManager.createDirectory(at: exportRoot, withIntermediateDirectories: true)
                let uploader = YouTubeUploader()
                let total = Double(selectedClips.count)

                for (index, clip) in selectedClips.enumerated() {
                    status = "Preparing \(clip.title) (\(index + 1) of \(selectedClips.count))"
                    let fileURL = try await exportClip(
                        clip,
                        exportRoot: exportRoot
                    )

                    let token = try await youtubeAuth.validToken()
                    status = "Uploading \(clip.title) (\(index + 1) of \(selectedClips.count))"
                    setUploadState(clipID: clip.id, .uploading(progress: 0))

                    let request = uploadRequest(for: clip, schedule: schedule)
                    let clipID = clip.id
                    let videoID = try await uploader.upload(
                        fileURL: fileURL,
                        request: request,
                        accessToken: token
                    ) { fraction in
                        Task { @MainActor [weak self] in
                            self?.setUploadState(clipID: clipID, .uploading(progress: fraction))
                            self?.progress = (Double(index) + fraction) / total
                        }
                    }

                    markUploaded(clipID: clip.id, videoID: videoID, schedule: schedule)
                    progress = Double(index + 1) / total
                    appendLog("Uploaded \(clip.title) → https://youtu.be/\(videoID)")
                }

                status = schedule == nil
                    ? "Uploaded \(selectedClips.count) clip\(selectedClips.count == 1 ? "" : "s")"
                    : "Scheduled \(selectedClips.count) clip\(selectedClips.count == 1 ? "" : "s")"
            } catch {
                status = error.localizedDescription
                appendLog(error.localizedDescription)
            }
            isWorking = false
            progress = nil
        }
    }

    private func uploadRequest(for clip: ClipCandidate, schedule: Date?) -> YouTubeUploadRequest {
        let title = String(clip.title.prefix(90))
        let description = "\(clip.reason)\n\n#Shorts"
        return YouTubeUploadRequest(
            title: "\(title) #Shorts",
            description: description,
            tags: ["Shorts", clip.theme],
            privacy: schedule == nil ? .public : .private,
            publishAt: schedule
        )
    }

    private func setUploadState(clipID: UUID, _ state: UploadState) {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return }
        clips[index].uploadState = state
    }

    private func markUploaded(clipID: UUID, videoID: String, schedule: Date?) {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return }
        clips[index].youtubeVideoID = videoID
        clips[index].uploadState = schedule.map(UploadState.scheduled) ?? .published
    }

    func toggleSelection(for clip: ClipCandidate) {
        guard let index = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        clips[index].isSelected.toggle()
    }

    func openExport(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    private func appendLog(_ message: String) {
        log.append(message)
    }

    private func exportRoot(for sourceURL: URL) -> URL {
        outputDirectory
            .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent)
            .appendingPathComponent(ClipFileName.layoutFolder(ratio: selectedRatio, layout: selectedLayout))
            .appendingPathComponent(selectedPresentation.rawValue)
    }

    private func markExported(clipID: UUID, url: URL) {
        guard let index = clips.firstIndex(where: { $0.id == clipID }) else { return }
        clips[index].exportURL = url
    }

    private func makeWorkDirectory() throws -> URL {
        let url = fileManager.temporaryDirectory.appendingPathComponent("clip4x-\(UUID().uuidString)")
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

}
