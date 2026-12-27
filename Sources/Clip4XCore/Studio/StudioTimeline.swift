import Foundation

/// All source positions and edits are integer frames on the same 30 fps grid.
/// Ranges are half open, so a blade edit neither repeats nor drops a frame.
public enum StudioTime {
    public static let fps = 30
    public static let maxFrames = 24 * 60 * 60 * fps
    public static let minFrames = 6

    public static func frame(_ seconds: Double) throws -> Int {
        guard seconds.isFinite, seconds >= 0, seconds <= secondsFor(maxFrames) else {
            throw Clip4XError.invalidMedia("Use a source time between zero and 24 hours.")
        }
        return Int((seconds * Double(fps)).rounded())
    }

    public static func secondsFor(_ frame: Int) -> Double { Double(frame) / Double(fps) }

    public static func seconds(_ frame: Int) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), secondsFor(frame))
    }

    public static func code(_ frame: Int) -> String {
        let t = max(0, frame)
        let sec = t / fps
        return String(format: "%02d:%02d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60, t % fps)
    }

    public static func clock(_ frame: Int) -> String {
        let sec = max(0, frame) / fps
        if sec >= 3600 { return String(format: "%02d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60) }
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }
}

public struct StudioRange: Codable, Equatable, Hashable, Sendable {
    public let start: Int
    public let end: Int

    public init(_ start: Int, _ end: Int) {
        self.start = start
        self.end = end
    }

    public var count: Int { end - start }
    public var label: String { "\(StudioTime.code(start)) – \(StudioTime.code(end))" }
    public func contains(_ frame: Int) -> Bool { frame >= start && frame < end }

    func validate(length: Int) throws {
        guard start >= 0, start < end, end <= length, count >= StudioTime.minFrames else {
            throw Clip4XError.invalidMedia("Keep at least six frames inside the source range.")
        }
    }
}

public struct StudioClip: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var range: StudioRange
    public let label: String

    public init(_ range: StudioRange, label: String) {
        self.id = UUID()
        self.range = range
        self.label = label
    }
}

public struct StudioPosition: Equatable, Sendable {
    public let index: Int
    public let offset: Int
    public let source: Int
}

public struct StudioTimeline: Codable, Equatable, Sendable {
    public private(set) var clips: [StudioClip]
    public var count: Int { clips.reduce(0) { $0 + $1.range.count } }

    public init(_ clips: [StudioClip]) { self.clips = clips }

    public func validate(length: Int) throws {
        guard (StudioTime.minFrames...StudioTime.maxFrames).contains(length),
              (1...256).contains(clips.count), Set(clips.map(\.id)).count == clips.count else {
            throw Clip4XError.invalidMedia("Use 1 to 256 unique clips from a valid recording.")
        }
        for clip in clips { try clip.range.validate(length: length) }
        guard count <= StudioTime.maxFrames else {
            throw Clip4XError.invalidMedia("Keep each timeline under 24 hours.")
        }
    }

    public func offset(of index: Int) -> Int { clips.prefix(max(0, index)).reduce(0) { $0 + $1.range.count } }

    /// A blade without a gap is still continuous source material. Keep the
    /// user's individual edits for the UI and XML, coalesce only for analysis.
    var contiguousRanges: [StudioRange] {
        var ranges = [StudioRange]()
        for clip in clips {
            if let previous = ranges.last, previous.end == clip.range.start {
                ranges[ranges.count - 1] = StudioRange(previous.start, clip.range.end)
            } else { ranges.append(clip.range) }
        }
        return ranges
    }

    public func position(at frame: Int) -> StudioPosition? {
        guard frame >= 0 else { return nil }
        var offset = 0
        for (index, clip) in clips.enumerated() {
            if frame < offset + clip.range.count {
                return StudioPosition(index: index, offset: offset, source: clip.range.start + frame - offset)
            }
            offset += clip.range.count
        }
        return nil
    }

    /// A repeated source range can have more than one location on the timeline.
    public func offsets(forSource frame: Int) -> [Int] {
        var offset = 0
        var result = [Int]()
        for clip in clips {
            if clip.range.contains(frame) { result.append(offset + frame - clip.range.start) }
            offset += clip.range.count
        }
        return result
    }

    public enum Edit: Sendable {
        case replace([StudioClip])
        case append([StudioClip])
        case trim(index: Int, range: StudioRange)
        case split(at: Int)
        case move(from: Int, to: Int)
        case remove(index: Int)
    }

    /// Validate on a copy so a bad trim or delete leaves the timeline untouched.
    public mutating func apply(_ edit: Edit, length: Int) throws {
        var next = clips
        let invalid = Clip4XError.invalidMedia("Select an existing timeline clip.")
        switch edit {
        case .replace(let items):
            next = items
        case .append(let items):
            next += items
        case .trim(let i, let range):
            guard next.indices.contains(i) else { throw invalid }
            next[i].range = range
        case .split(let frame):
            guard let pos = position(at: frame) else { throw invalid }
            let original = clips[pos.index]
            next[pos.index].range = StudioRange(original.range.start, pos.source)
            next.insert(StudioClip(StudioRange(pos.source, original.range.end), label: original.label), at: pos.index + 1)
        case .move(let from, let to):
            guard next.indices.contains(from), next.indices.contains(to) else { throw invalid }
            let moving = next.remove(at: from)
            next.insert(moving, at: to)
        case .remove(let i):
            guard next.indices.contains(i) else { throw invalid }
            next.remove(at: i)
        }
        let changed = StudioTimeline(next)
        try changed.validate(length: length)
        self = changed
    }
}

public enum StudioCanvas: String, CaseIterable, Codable, Sendable {
    case vertical, horizontal
    public var width: Int { self == .vertical ? 1080 : 1920 }
    public var height: Int { self == .vertical ? 1920 : 1080 }
    public var label: String { self == .vertical ? "9:16" : "16:9" }
}

public enum StudioLayout: String, CaseIterable, Codable, Sendable {
    case source, demo, pair
    public var label: String {
        switch self {
        case .source: "Full source"
        case .demo: "Demo"
        case .pair: "Demo + face"
        }
    }
}

public struct StudioSettings: Codable, Equatable, Sendable {
    public var canvas: StudioCanvas
    public var layout: StudioLayout
    public var captions: Bool

    public init(canvas: StudioCanvas, layout: StudioLayout, captions: Bool) {
        self.canvas = canvas
        self.layout = layout
        self.captions = captions
    }
}

extension NormalizedRect {
    public static func pin(_ raw: String) throws -> NormalizedRect {
        let values = raw.split(separator: ",", omittingEmptySubsequences: false)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard values.count == 4, let x = values[0], let y = values[1],
              let w = values[2], let h = values[3] else {
            throw Clip4XError.invalidMedia("Use x,y,width,height in normalized source coordinates.")
        }
        let pin = NormalizedRect(x: x, y: y, width: w, height: h)
        try pin.validatePin()
        return pin
    }

    func validatePin() throws {
        guard [x, y, width, height].allSatisfy(\.isFinite),
              x >= 0, y >= 0, width >= 0.05, height >= 0.05, maxX <= 1, maxY <= 1 else {
            throw Clip4XError.invalidMedia("Draw a region inside the frame, at least 5% wide and tall.")
        }
    }
}

extension StudioTimeline {
    /// Propose removing only short, silent trips to another window that return
    /// to the previous image. Keep a handle on both sides for sampling error.
    static func quietSwitches(
        cues: [FrameCue], peaks: [UInt8], speech: [TranscriptSegment], length: Int, audioSpan: StudioRange?
    ) -> [StudioRange] {
        guard let audioSpan, !peaks.isEmpty, length > 0 else { return [] }
        var gaps = [StudioRange]()
        for cue in cues where cue.briefRoundTrip == true {
            let gap = StudioRange(cue.frame - 6, cue.frame + cue.held + 6)
            guard gap.start >= (gaps.last?.end ?? 0) + 30, gap.end <= length - 30,
                  gap.start - 6 >= audioSpan.start, gap.end + 6 <= audioSpan.end,
                  !speech.contains(where: {
                      $0.start < StudioTime.secondsFor(gap.end + 6) && $0.end > StudioTime.secondsFor(gap.start - 6)
                  }) else { continue }
            let a = (gap.start - 6) * peaks.count / length
            let b = min(peaks.count, (gap.end + 6) * peaks.count / length + 1)
            if a < b && peaks[a..<b].allSatisfy({ $0 == 0 }) { gaps.append(gap) }
            if gaps.count == 32 { break }
        }
        return gaps
    }

    static func episode(length: Int, omitting gaps: [StudioRange]) -> StudioTimeline {
        var start = 0
        var clips = [StudioClip]()
        for gap in gaps {
            clips.append(StudioClip(StudioRange(start, gap.start), label: "Original recording"))
            start = gap.end
        }
        clips.append(StudioClip(StudioRange(start, length), label: "Original recording"))
        return StudioTimeline(clips)
    }
}
