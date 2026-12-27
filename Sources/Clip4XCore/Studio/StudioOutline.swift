import Foundation

/// The same unapproved copy, chapter marks and comparison used by the inspector,
/// terminal and exported episode. The outline stays local.
public struct StudioOutline: Codable, Sendable {
    public struct Chapter: Codable, Sendable {
        public let frame: Int
        public let source: Int
        public let title: String
    }
    public struct Evidence: Codable, Sendable {
        public let before: Int
        public let after: Int
        public let sourceBefore: Int
        public let sourceAfter: Int
        public let cue: Int
        public let held: Int
    }
    public struct RangeRow: Codable, Sendable {
        public let label: String
        public let start: Int
        public let end: Int
        public let offset: Int
    }
    public let ranges: [RangeRow]
    public let chapters: [Chapter]
    public let evidence: Evidence?
    public let titles: [String]
    public let social: String
    public let quoteSource: Int?

    public init(project p: StudioProject, edit: StudioEdit) {
        let t = edit.timeline
        ranges = t.clips.enumerated().map { i, clip in
            RangeRow(label: clip.label, start: clip.range.start, end: clip.range.end, offset: t.offset(of: i))
        }
        var chapters = [Chapter]()
        for note in p.notes {
            for frame in t.offsets(forSource: note.sourceFrame) {
                chapters.append(Chapter(frame: frame, source: note.sourceFrame, title: note.text))
            }
        }
        let linked = p.analysis.selects.compactMap(\.cue).filter { $0.stable }
        let spans = t.contiguousRanges
        var comparison: Evidence?
        for cue in linked {
            guard let i = spans.firstIndex(where: { $0.contains(cue.before) && $0.contains(cue.after) }) else { continue }
            let shift = spans.prefix(i).reduce(0) { $0 + $1.count } - spans[i].start
            let choice = Evidence(before: shift + cue.before, after: shift + cue.after,
                                  sourceBefore: cue.before, sourceAfter: cue.after, cue: cue.frame,
                                  held: min(cue.held, spans[i].end - cue.frame))
            if comparison == nil || (cue.frame..<(cue.frame + cue.held)).contains(edit.posterFrame) { comparison = choice }
        }
        evidence = comparison
        if let comparison, !chapters.contains(where: { abs($0.source - comparison.cue) < 45 }) {
            chapters.append(Chapter(frame: comparison.after - comparison.sourceAfter + comparison.cue,
                                    source: comparison.cue, title: "Screen change"))
        }
        for r in ranges where !chapters.contains(where: { abs($0.frame - r.offset) < 30 }) {
            chapters.append(Chapter(frame: r.offset, source: r.start, title: r.label))
        }
        if !chapters.contains(where: { $0.frame == 0 }), let first = ranges.first {
            chapters.append(Chapter(frame: 0, source: first.start, title: edit.name))
        }
        self.chapters = chapters.sorted { $0.frame < $1.frame }
        // Quoting caption cards can splice unrelated sentences across cuts.
        // Use only one whole supplied segment, and link it to source time.
        let included = p.analysis.transcript.filter { segment in
            segment.text.count <= 200 && spans.contains {
                segment.start >= StudioTime.secondsFor($0.start) && segment.end <= StudioTime.secondsFor($0.end)
            }
        }
        let promise = p.analysis.selects.first { $0.cue?.frame == comparison?.cue && $0.quoteFrame != nil }
        let excerpt = included.first { (try? StudioTime.frame($0.start)) == promise?.quoteFrame }
            ?? included.min { lhs, rhs in
                let a = (try? StudioTime.frame(lhs.start)) ?? 0
                let b = (try? StudioTime.frame(rhs.start)) ?? 0
                return (t.offsets(forSource: a).first ?? Int.max) < (t.offsets(forSource: b).first ?? Int.max)
            }
        quoteSource = excerpt.flatMap { try? StudioTime.frame($0.start) }
        let subject = p.notes.first {
            abs($0.sourceFrame - edit.posterFrame) < 30 && !t.offsets(forSource: $0.sourceFrame).isEmpty
        }?.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var options = [String]()
        for suggestion in [p.title, subject ?? edit.name, "\(edit.name) | \(p.title)", "A closer look at \(p.title)"] {
            let text = String(suggestion.prefix(100))
            if !options.contains(text) { options.append(text) }
        }
        titles = Array(options.prefix(3))
        var lines = [p.title]
        if let excerpt { lines.append("“\(excerpt.text)”") }
        if let subject, subject != p.title { lines.append(subject) }
        if let maker = p.confirmedMaker { lines.append("By \(maker)") }
        if let url = p.confirmedURL { lines.append(url) }
        social = lines.joined(separator: "\n")
    }
}
