import Foundation

struct StudioProbe: Decodable {
    struct Format: Decodable { let duration: String? }
    struct Stream: Decodable {
        struct SideData: Decodable { let rotation: Int? }
        let codec_name: String
        let codec_type: String
        let width: Int?
        let height: Int?
        let start_time: String?
        let duration: String?
        let avg_frame_rate: String?
        let nb_frames: String?
        let side_data_list: [SideData]?
        let sample_aspect_ratio: String?
    }

    let format: Format
    let streams: [Stream]
    var video: Stream? { streams.first { $0.codec_type == "video" } }
    var audio: Stream? { streams.first { $0.codec_type == "audio" } }

    func source(url: URL, sha256: String) throws -> StudioSource {
        guard let v = video, let w = v.width, let h = v.height,
              w >= 2, h >= 2, w <= 65_536, h <= 65_536,
              let seconds = Double(v.duration ?? format.duration ?? ""), seconds.isFinite,
              seconds >= 0.2, seconds <= StudioTime.secondsFor(StudioTime.maxFrames) else {
            throw Clip4XError.invalidMedia("Use a local video between 0.2 seconds and 24 hours.")
        }
        guard v.sample_aspect_ratio == nil || ["1:1", "0:1"].contains(v.sample_aspect_ratio ?? "") else {
            throw Clip4XError.invalidMedia("Convert anamorphic footage to square pixels before pinning a demo.")
        }
        let angle = v.side_data_list?.compactMap(\.rotation).first ?? 0
        let rotated = angle % 180 != 0
        let length = Int(floor(seconds * Double(StudioTime.fps) + 0.0001))
        var audioSpan: StudioRange?
        if let track = audio, let start = Double(track.start_time ?? ""), let duration = Double(track.duration ?? ""),
           let videoStart = Double(v.start_time ?? ""), start.isFinite, duration.isFinite, videoStart.isFinite, duration > 0 {
            // A missing tail or a leading gap is not evidence of silence. Keep
            // only whole frames inside the measured audio and video overlap.
            let first = ceil(max(0, start - videoStart) * Double(StudioTime.fps))
            let end = floor(min(seconds, start - videoStart + duration) * Double(StudioTime.fps))
            if end - first >= Double(StudioTime.minFrames) {
                audioSpan = StudioRange(Int(first), min(length, Int(end)))
            }
        }
        return StudioSource(url: url, sha256: sha256, length: length, width: rotated ? h : w, height: rotated ? w : h,
                            hasAudio: audio != nil, frameRate: v.avg_frame_rate ?? "0/0", audioSpan: audioSpan)
    }

    func validateRender(edit: StudioEdit, hasAudio: Bool) throws {
        let expected = StudioTime.secondsFor(edit.timeline.count)
        let canvas = edit.settings.canvas
        func validStream(_ stream: Stream?) -> Bool {
            guard let s = stream, let start = Double(s.start_time ?? ""), let duration = Double(s.duration ?? "") else {
                return false
            }
            return abs(start) <= 0.04 && abs(duration - expected) <= 0.05
        }
        guard let v = video, v.codec_name == "h264", v.width == canvas.width, v.height == canvas.height,
              v.avg_frame_rate == "30/1", Int(v.nb_frames ?? "") == edit.timeline.count,
              let seconds = Double(format.duration ?? ""), abs(seconds - expected) <= 0.05, validStream(video),
              hasAudio ? audio?.codec_name == "aac" && validStream(audio) : audio == nil else {
            throw Clip4XError.exportFailed("Review failed the frame count, dimensions, stream timing or codec check.")
        }
    }
}

extension MediaTools {
    static func studio() async throws -> MediaTools {
        #if os(macOS)
        // The full Homebrew formula is keg-only. Prefer its matched tools
        // for libass without changing the user's PATH or Quick Clips.
        for directory in ["/opt/homebrew/opt/ffmpeg-full/bin", "/usr/local/opt/ffmpeg-full/bin"] {
            let ffmpeg = directory + "/ffmpeg"
            let ffprobe = directory + "/ffprobe"
            if FileManager.default.isExecutableFile(atPath: ffmpeg),
               FileManager.default.isExecutableFile(atPath: ffprobe) {
                return MediaTools(ffmpegPath: ffmpeg, ffprobePath: ffprobe)
            }
        }
        #endif
        guard let ffmpeg = await ToolLocator.find("ffmpeg") else { throw Clip4XError.missingTool("ffmpeg") }
        guard let ffprobe = await ToolLocator.find("ffprobe") else { throw Clip4XError.missingTool("ffprobe") }
        return MediaTools(ffmpegPath: ffmpeg, ffprobePath: ffprobe)
    }

    static let localInput = ["-protocol_whitelist", "file", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpegts,mpeg,flv"]

    func probeStudio(_ url: URL) async throws -> StudioProbe {
        let args = ["-v", "error"] + Self.localInput + [
            "-show_entries", "format=duration:stream=codec_type,codec_name,width,height,start_time,duration,nb_frames,avg_frame_rate,sample_aspect_ratio:stream_side_data=rotation",
            "-of", "json", url.path
        ]
        let result = try await ProcessRunner.run(ffprobePath, args)
        return try JSONDecoder().decode(StudioProbe.self, from: Data(result.stdout.utf8))
    }

    func studioFFmpeg(_ args: [String], in directory: URL? = nil) async throws {
        try Task.checkCancellation()
        _ = try await ProcessRunner.run(ffmpegPath, ["-nostdin", "-loglevel", "error", "-n"] + args, currentDirectory: directory)
        try Task.checkCancellation()
    }

    func studioFrame(_ source: StudioSource, at frame: Int, to url: URL, filter: String) async throws {
        guard (0..<source.length).contains(frame) else { throw Clip4XError.invalidMedia("Frame is outside the recording.") }
        try await studioFFmpeg(Self.localInput + [
            "-ss", StudioTime.seconds(frame), "-i", source.url.path, "-map", "0:v:0",
            "-vf", filter, "-frames:v", "1", "-q:v", "2", "-update", "1", url.path
        ])
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Clip4XError.exportFailed("No source frame at \(StudioTime.code(frame)).")
        }
    }
}
