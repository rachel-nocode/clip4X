import AppKit
@preconcurrency import AVFoundation
import Clip4XCore
import Combine

/// Keep frame ticks local to transport, viewer and timeline. Large project lists
/// and the inspector don't need to rebuild for every playback sample.
@MainActor
final class StudioDeck: ObservableObject {
    enum Mode: String { case source = "Source", assembly = "Assembly", review = "Review" }

    let player = AVPlayer()
    @Published private(set) var mode: Mode = .source
    @Published private(set) var frame = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var muted = false
    @Published private(set) var played: UUID?
    @Published private(set) var still: NSImage?
    @Published private(set) var issue: String?
    @Published private(set) var loading = false
    private(set) var reviewID: UUID?
    private var length = 0
    private var observer: Any?
    private var preparation: Task<Void, Never>?
    private var pendingSeek = false
    private var generation = UUID()
    private var seekID = UUID()
    private var lastTick: Int?
    private var playedFrames = 0

    func startObserving() {
        guard observer == nil else { return }
        observer = player.addPeriodicTimeObserver(forInterval: Self.time(1), queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    func close() {
        pause()
        preparation?.cancel()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    static func time(_ frame: Int) -> CMTime { CMTime(value: Int64(frame), timescale: 30) }

    func sourceFrame(_ timeline: StudioTimeline) -> Int {
        mode == .source ? frame : (timeline.position(at: frame)?.source ?? 0)
    }

    func timelineFrame(_ timeline: StudioTimeline) -> Int? {
        mode == .source ? timeline.offsets(forSource: frame).first : frame
    }

    func source(_ source: StudioSource, at frame: Int) {
        reset(.source, length: source.length)
        install(AVPlayerItem(url: source.url), at: frame)
    }

    func review(_ receipt: StudioReview, root: URL, at frame: Int = 0) {
        reset(.review, length: receipt.length)
        reviewID = receipt.id
        install(AVPlayerItem(url: receipt.video(in: root)), at: frame)
    }

    /// Fast, original-framing playback of the actual ordered source ranges.
    /// Composed stills and the final review use the FFmpeg output geometry.
    func assembly(_ timeline: StudioTimeline, source: StudioSource, at frame: Int) {
        reset(.assembly, length: timeline.count)
        self.frame = clamp(frame)
        let token = generation
        loading = true
        preparation = Task { [weak self] in
            do {
                let asset = AVURLAsset(url: source.url)
                let composition = AVMutableComposition()
                guard let video = try await asset.loadTracks(withMediaType: .video).first,
                      let picture = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw Clip4XError.invalidMedia("AVFoundation cannot play this recording. Render a review with FFmpeg.")
                }
                picture.preferredTransform = try await video.load(.preferredTransform)
                let audio = try await asset.loadTracks(withMediaType: .audio).first
                let sound = audio == nil ? nil : composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                let audioRange = try await audio?.load(.timeRange)
                var offset = 0
                for clip in timeline.clips {
                    try Task.checkCancellation()
                    let range = CMTimeRange(start: Self.time(clip.range.start), duration: Self.time(clip.range.count))
                    let at = Self.time(offset)
                    try picture.insertTimeRange(range, of: video, at: at)
                    if let audio, let sound, let audioRange {
                        let common = range.intersection(audioRange)
                        if common.duration.seconds > 0 {
                            try sound.insertTimeRange(common, of: audio, at: at + (common.start - range.start))
                        }
                    }
                    offset += clip.range.count
                }
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.install(AVPlayerItem(asset: composition), at: self.frame)
            } catch {
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.loading = false
                self.issue = "Assembly unavailable. Use Render review. \(error.localizedDescription)"
            }
        }
    }

    func show(_ image: NSImage) {
        pause()
        still = image
    }

    func hideStill() { still = nil }

    func toggleMute() {
        player.isMuted.toggle()
        muted = player.isMuted
    }

    func pause() {
        player.pause()
        isPlaying = false
        lastTick = nil
    }

    func toggle() {
        if isPlaying || player.rate != 0 {
            pause()
            return
        }
        guard !loading, player.currentItem != nil else { return }
        still = nil
        if frame >= length - 1 { seek(0) }
        player.play()
        isPlaying = true
    }

    func seek(_ value: Int) {
        pause()
        still = nil
        frame = clamp(value)
        guard player.currentItem != nil else { return }
        let id = UUID()
        seekID = id
        pendingSeek = true
        player.seek(to: Self.time(frame), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekID == id else { return }
                self.pendingSeek = false
                self.tick()
            }
        }
    }

    private func clamp(_ x: Int) -> Int { min(max(0, length - 1), max(0, x)) }

    private func reset(_ mode: Mode, length: Int) {
        preparation?.cancel()
        generation = UUID()
        seekID = UUID()
        pause()
        player.replaceCurrentItem(with: nil)
        pendingSeek = false
        reviewID = nil
        played = nil
        playedFrames = 0
        issue = nil
        loading = false
        still = nil
        self.mode = mode
        self.length = length
        startObserving()
    }

    private func install(_ item: AVPlayerItem, at frame: Int) {
        loading = false
        player.replaceCurrentItem(with: item)
        seek(frame)
    }

    private func tick() {
        guard let item = player.currentItem, !pendingSeek else { return }
        if item.status == .failed {
            if issue == nil { issue = item.error?.localizedDescription ?? "This file could not be played." }
            if isPlaying { pause() }
            return
        }
        let seconds = player.currentTime().seconds
        guard item.status == .readyToPlay, seconds.isFinite, seconds >= 0,
              seconds < StudioTime.secondsFor(StudioTime.maxFrames) + 1 else { return }
        let now = clamp(Int((seconds * 30 + 0.001).rounded(.down)))
        if now != frame { frame = now }
        let moving = player.rate != 0
        if isPlaying != moving { isPlaying = moving }
        if moving, mode == .review, let id = reviewID, let lastTick, now > lastTick, now - lastTick < 15 {
            playedFrames += now - lastTick
            if playedFrames >= min(6, max(1, length / 3)), played != id { played = id }
        }
        lastTick = moving ? now : nil
    }
}
