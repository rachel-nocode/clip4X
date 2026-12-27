import Foundation

public struct FrameCue: Codable, Equatable, Sendable {
    public let frame: Int
    public let held: Int
    public let change: Double
    public let outside: Double
    public let contrast: Double
    public let global: Bool
    public let returned: Bool
    public var newText: [String] = []
    public var briefRoundTrip: Bool?
    public var followsActivity: Bool?

    public var before: Int { max(0, frame - 12) }
    public var after: Int { frame + min(18, max(0, held - 6)) }
    public var stable: Bool { held >= 48 && !returned && !global }

    /// A heuristic for ordering the comparison queue, never a confidence level.
    var priority: Int {
        let strength = min(14, Int((contrast * 2.5).rounded()))
        let settled = min(24, held * 24 / 90)
        return 22 + strength + settled + (stable ? 17 : 0) + (followsActivity == true && stable ? 6 : 0)
            - (global ? 25 : 0) - (returned ? 30 : 0) - (held < 30 ? 15 : 0)
    }
}

public struct StudioSelect: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let cue: FrameCue?
    public let quote: String?
    public let quoteFrame: Int?
    public let ranges: [StudioRange]
    public let priority: Int
    public var ambiguous: Bool

    public var title: String {
        guard let cue else { return "Speech only" }
        if cue.returned { return "Earlier screen returns" }
        if cue.global { return "Scene switch" }
        if !cue.stable { return "Brief change" }
        return quote == nil ? "Held screen change" : "Promise + screen change"
    }

    public var evidence: String {
        guard let cue else { return "Transcript excerpt. No frame cue linked." }
        let pct = Int((cue.change * 100).rounded())
        let time = String(format: "%.1f", StudioTime.secondsFor(cue.held))
        let span = cue.held >= 120 ? "at least \(time)s" : "\(time)s"
        let detail = cue.newText.isEmpty ? "" : " New OCR text · " + cue.newText.joined(separator: " · ") + "."
        let activity = cue.followsActivity == true && cue.stable ? "A second change settled. " : ""
        return "\(activity)\(pct)% changed and held for \(span).\(detail) Check the result in the recording."
    }

    public var clips: [StudioClip] {
        ranges.enumerated().map { index, range in
            let label = ranges.count == 1 ? title : (index == 0 ? "Promise" : "Screen change")
            return StudioClip(range, label: label)
        }
    }

    public var focus: Int { cue?.after ?? ranges.first?.start ?? 0 }
}

/// Analyze the spatial pattern before considering speech. The index is monochrome,
/// 96 × 54 at five observations per second (six project frames apart). A memory
/// mapped file keeps long recordings out of the Swift heap.
public enum RevealDetector {
    public static let width = 96
    public static let height = 54
    public static let rate = 5
    static let step = StudioTime.fps / rate

    public static func observe(_ samples: Data, demo: NormalizedRect?, length: Int) throws -> [FrameCue] {
        let size = width * height
        guard samples.count % size == 0, (StudioTime.minFrames...StudioTime.maxFrames).contains(length) else {
            throw Clip4XError.invalidMedia("Invalid frame index or duration.")
        }
        try demo?.validatePin()
        let n = min(samples.count / size, (length + step - 1) / step)
        guard n > 1 else { return [] }
        let rect = demo ?? .full
        let xs = Int(rect.x * Double(width))..<Int(ceil(rect.maxX * Double(width)))
        let ys = Int(rect.y * Double(height))..<Int(ceil(rect.maxY * Double(height)))
        let area = xs.count * ys.count

        return try samples.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [FrameCue] in
            let bytes = raw.bindMemory(to: UInt8.self)
            // Count changed pixels rather than treating a single bright cursor as a scene.
            func delta(_ a: Int, _ b: Int, whole: Bool = false) -> (count: Int, contrast: Int) {
                var changed = 0
                var magnitude = 0
                let columns = whole ? 0..<width : xs
                for y in (whole ? 0..<height : ys) {
                    let ai = a * size + y * width
                    let bi = b * size + y * width
                    for x in columns {
                        let d = abs(Int(bytes[ai + x]) - Int(bytes[bi + x]))
                        if d > 16 {
                            changed += 1
                            magnitude += d
                        }
                    }
                }
                return (changed, magnitude)
            }

            var cues = [FrameCue]()
            for i in 1..<n {
                if i.isMultiple(of: 100) { try Task.checkCancellation() }
                let d = delta(i - 1, i)
                let change = Double(d.count) / Double(area)
                guard change >= 0.012, d.count >= 5 else { continue }
                let outside = area == size ? 0 : Double(delta(i - 1, i, whole: true).count - d.count) / Double(size - area)
                let global = outside > 0.34 || (change > 0.52 && (outside > 0.12 || area == size))
                let tolerance = max(2, Int(Double(area) * max(0.008, min(0.05, change * 0.38))))
                var next = i + 1
                while next < min(n, i + 4 * rate), delta(i, next).count <= tolerance { next += 1 }
                // Filter one-sample noise. Keep longer distractions for human comparison.
                guard next - i >= 2 else { continue }
                let returned = stride(from: i - 2, through: max(0, i - 8 * rate), by: -2).contains {
                    delta(i, $0).count <= tolerance
                }
                let frame = i * step
                let held = min(length - frame, (next - i) * step)
                guard held >= step else { continue }
                var cue = FrameCue(frame: frame, held: held, change: change, outside: outside,
                                   contrast: Double(d.contrast) / Double(area), global: global, returned: returned)
                if let prior = cues.last, !prior.global, !prior.returned, prior.held < 48,
                   prior.frame + prior.held == frame {
                    // A short in-region transition followed by a hold is useful
                    // even with neither OCR nor audio. Keep lone notes as options.
                    cue.followsActivity = true
                }
                if global, !returned, held <= 36, i >= rate, next + rate < n,
                   delta(i - 1, next, whole: true).count * 50 < size,
                   delta(i - rate, next + rate, whole: true).count * 40 < size {
                    cue.briefRoundTrip = true
                }
                cues.append(cue)
            }
            return cues
        }
    }

    public static func rank(cues: [FrameCue], transcript: [TranscriptSegment], length: Int, limit: Int = 12) -> [StudioSelect] {
        guard limit > 0, (StudioTime.minFrames...StudioTime.maxFrames).contains(length) else { return [] }
        let segments = transcript.filter {
            $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start
                && $0.start < StudioTime.secondsFor(length) && !$0.text.isEmpty
        }.sorted { $0.start < $1.start }
        let promises = segments.filter { isPromise($0.text) }
        var results = [StudioSelect]()
        for cue in cues where cue.frame >= 0 && cue.frame < length && cue.after < length {
            let time = StudioTime.secondsFor(cue.frame)
            let promise = promises.last { $0.start <= time && time - $0.end <= 12 && time - $0.start <= 25 }
            let ranges = suggestedRanges(cue: cue, promise: promise, segments: segments, length: length)
            let matched = promise.map { sharesWords($0.text, cue.newText) } ?? false
            let bonus = (promise != nil ? (cue.stable ? 22 : 5) : 0) + (matched && cue.stable ? 4 : 0)
            results.append(StudioSelect(
                id: UUID(), cue: cue, quote: promise?.text,
                quoteFrame: promise.flatMap { try? StudioTime.frame($0.start) },
                ranges: ranges, priority: cue.priority + bonus, ambiguous: !cue.stable || promise == nil
            ))
        }
        // Speech can add a fallback but can never gate, replace or label visual evidence.
        let spoken = ClipMomentDetector(maxClips: 3).detect(in: segments, sourceDuration: StudioTime.secondsFor(length))
        for clip in spoken {
            guard let a = try? StudioTime.frame(clip.start), let b = try? StudioTime.frame(clip.end),
                  b - a >= StudioTime.minFrames else { continue }
            results.append(StudioSelect(
                id: UUID(), cue: nil, quote: clip.transcript.first?.text, quoteFrame: a,
                ranges: [StudioRange(a, min(b, length))], priority: 18 + clip.score / 5, ambiguous: true
            ))
        }
        results.sort {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.focus < $1.focus
        }
        var picked = [StudioSelect]()
        for item in results {
            if let cue = item.cue, picked.contains(where: {
                guard let other = $0.cue else { return false }
                return abs(other.frame - cue.frame) < 30 && other.global == cue.global && other.returned == cue.returned
            }) { continue }
            picked.append(item)
            if picked.count == limit { break }
        }
        if picked.count >= 2, picked[0].priority - picked[1].priority <= 6 {
            picked[0].ambiguous = true
            picked[1].ambiguous = true
        }
        return picked
    }

    private static func isPromise(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return ["watch this", "watch what", "let me show", "i'll show", "i'm going to", "let's see",
                "here's how", "what happens", "if i click", "when i run", "you'll see", "i'll run",
                "let's run", "let's try"].contains { lower.contains($0) }
    }

    private static func sharesWords(_ text: String, _ ocr: [String]) -> Bool {
        func tokens(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter }.filter { $0.count >= 5 }.map(String.init))
        }
        return !tokens(text).isDisjoint(with: tokens(ocr.joined(separator: " ")))
    }

    private static func suggestedRanges(
        cue: FrameCue, promise: TranscriptSegment?, segments: [TranscriptSegment], length: Int
    ) -> [StudioRange] {
        let start = max(0, cue.frame - 60)
        var end = min(length, cue.frame + max(60, min(cue.held, 111)))
        // Prefer a complete sentence if a spoken explanation crosses either cut.
        if let trailing = segments.first(where: {
            $0.start < StudioTime.secondsFor(end) && $0.end > StudioTime.secondsFor(end)
        }), let frame = try? StudioTime.frame(trailing.end), frame - end <= 180 {
            end = min(length, frame + 6)
        }
        let leading = segments.last { $0.start <= StudioTime.secondsFor(start) && $0.end > StudioTime.secondsFor(start) }
        let context = leading.flatMap { try? StudioTime.frame($0.start) } ?? start
        let revealStart = max(0, min(start, max(start - 180, context - 6)))
        guard let promise, let a = try? StudioTime.frame(promise.start), let b = try? StudioTime.frame(promise.end) else {
            return [StudioRange(revealStart, end)]
        }
        let promiseStart = max(0, a - 9)
        let promiseEnd = min(length, b + 9)
        // Only close a long pause if it contains no transcript. The two original
        // source ranges remain inspectable, independently trimmable and reversible.
        let hasSpeech = segments.contains {
            $0.start < StudioTime.secondsFor(revealStart) && $0.end > StudioTime.secondsFor(promiseEnd)
        }
        if revealStart - promiseEnd >= 90, !hasSpeech {
            return [StudioRange(promiseStart, promiseEnd), StudioRange(revealStart, end)]
        }
        return [StudioRange(min(promiseStart, revealStart), min(length, max(end, promiseEnd)))]
    }
}
