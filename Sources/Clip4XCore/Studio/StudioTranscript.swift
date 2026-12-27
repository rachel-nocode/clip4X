import Foundation

public enum StudioTranscript {
    private struct Document: Decodable { var segments: [Segment] }
    // Whisper's segment IDs are numeric, while a saved Clip4X transcript uses UUIDs.
    private struct Segment: Decodable {
        let start: Double
        let end: Double
        let text: String
        let words: [TranscriptWord]?
    }

    public static func load(_ file: URL, length: Int) throws -> [TranscriptSegment] {
        guard file.isFileURL else { throw Clip4XError.invalidMedia("Choose a local JSON transcript.") }
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        let raw: [Segment]
        if let doc = try? decoder.decode(Document.self, from: data) {
            raw = doc.segments
        } else {
            raw = try decoder.decode([Segment].self, from: data)
        }
        let segments = raw.map {
            TranscriptSegment(start: $0.start, end: $0.end, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines),
                              words: $0.words ?? [])
        }.filter { !$0.text.isEmpty }.sorted { $0.start < $1.start }
        try validate(segments, length: length)
        return segments
    }

    static func validate(_ segments: [TranscriptSegment], length: Int) throws {
        let end = StudioTime.secondsFor(length) + 0.05
        func valid(_ a: Double, _ b: Double) -> Bool {
            a >= 0 && a < b && b <= end && a.isFinite && b.isFinite
        }
        for segment in segments {
            guard valid(segment.start, segment.end), !segment.text.isEmpty,
                  segment.words.allSatisfy({ valid($0.start, $0.end) && $0.start >= segment.start - 0.1 &&
                      $0.end <= segment.end + 0.1 }) else {
                throw Clip4XError.invalidMedia("Transcript times fall outside the recording or segment.")
            }
        }
    }

    /// Use word timings when available. With segment-only input divide the supplied
    /// interval approximately, never invent a new sentence or bridge a quiet gap.
    public static func cards(_ transcript: [TranscriptSegment], timeline: StudioTimeline) -> [CaptionCard] {
        var result = [CaptionCard]()
        var offset = 0.0
        // A blade edit that keeps adjacent source frames must not split a
        // phrase, duplicate a word or shift an otherwise unchanged caption.
        for range in timeline.contiguousRanges {
            let a = StudioTime.secondsFor(range.start)
            let b = StudioTime.secondsFor(range.end)
            for segment in transcript where segment.end > a && segment.start < b {
                var words = segment.words
                if words.isEmpty {
                    let tokens = segment.text.split(whereSeparator: \.isWhitespace)
                    let step = (segment.end - segment.start) / Double(max(1, tokens.count))
                    words = tokens.enumerated().map { i, token in
                        TranscriptWord(word: String(token), start: segment.start + Double(i) * step,
                                       end: segment.start + Double(i + 1) * step)
                    }
                }
                let local = phrases(words, from: a, to: b)
                for card in local {
                    let start = card.start + offset
                    if !result.isEmpty { result[result.count - 1].end = min(result[result.count - 1].end, start) }
                    result.append(CaptionCard(start: start, end: min(card.end + offset, offset + b - a),
                                              text: card.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")))
                }
            }
            offset += b - a
        }
        return result.filter { $0.end - $0.start >= 0.03 && !$0.text.isEmpty }
    }

    /// Batch boundaries are an encoder detail. A phrase crossing one should
    /// remain on screen with the exact same text on either side.
    static func window(_ cards: [CaptionCard], start: Int, count: Int) -> [CaptionCard] {
        let a = StudioTime.secondsFor(start)
        let b = StudioTime.secondsFor(start + count)
        return cards.compactMap { card in
            guard card.end > a, card.start < b else { return nil }
            return CaptionCard(start: max(0, card.start - a), end: min(card.end, b) - a, text: card.text)
        }
    }

    // Break at sentence boundaries, then balance a one-word tail with its
    // predecessor. Never move a word across an actual pause or source edit.
    private static func phrases(_ words: [TranscriptWord], from a: Double, to b: Double) -> [CaptionCard] {
        let selected = words.filter { $0.end > a && $0.start < b }.sorted { $0.start < $1.start }
        var runs = [[TranscriptWord]]()
        for word in selected {
            if let previous = runs.last?.last, word.start - previous.end < 0.55,
               !previous.word.trimmingCharacters(in: .whitespaces).hasSuffix("."),
               !previous.word.hasSuffix("?"), !previous.word.hasSuffix("!") {
                runs[runs.count - 1].append(word)
            } else {
                runs.append([word])
            }
        }
        var cards = [CaptionCard]()
        for run in runs {
            var pending = run[...]
            while !pending.isEmpty {
                var count = min(5, pending.count)
                func line(_ n: Int) -> String {
                    pending.prefix(n).map { $0.word.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                }
                while count > 1 && line(count).count > 26 { count -= 1 }
                if pending.count == count + 1 && count >= 3 { count -= 1 }
                let first = pending[pending.startIndex]
                let last = pending[pending.startIndex + count - 1]
                cards.append(CaptionCard(start: max(0, first.start - a), end: min(b, last.end + 0.08) - a, text: line(count)))
                pending = pending.dropFirst(count)
            }
        }
        return cards
    }

    public static func srt(_ cards: [CaptionCard]) -> String {
        func stamp(_ time: Double) -> String {
            let ms = Int((time * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return cards.enumerated().map { i, card in
            "\(i + 1)\n\(stamp(card.start)) --> \(stamp(card.end))\n\(card.text)\n"
        }.joined(separator: "\n")
    }

    static func ass(_ cards: [CaptionCard], canvas: StudioCanvas) -> String {
        func stamp(_ time: Double) -> String {
            let cs = Int((time * 100).rounded())
            return String(format: "%d:%02d:%02d.%02d", cs / 360_000, cs / 6000 % 60, cs / 100 % 60, cs % 100)
        }
        let vertical = canvas == .vertical
        let x = vertical ? 502 : 960
        let y = vertical ? 1534 : 982
        let size = vertical ? 67 : 68
        var result = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: \(canvas.width)
        PlayResY: \(canvas.height)
        WrapStyle: 0
        ScaledBorderAndShadow: yes
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Clean,Arial,\(size),&H00F6F5F2,&H00F6F5F2,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,0,0,5,80,154,0,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """
        for card in cards {
            // Transcript text never becomes filter syntax or an ASS override.
            let text = card.text.replacingOccurrences(of: "\\", with: "＼")
                .replacingOccurrences(of: "{", with: "｛").replacingOccurrences(of: "}", with: "｝")
                .components(separatedBy: .controlCharacters).joined(separator: " ")
            result += "Dialogue: 0,\(stamp(card.start)),\(stamp(card.end)),Clean,,0,0,0,,{\\pos(\(x),\(y))}\(text)\n"
        }
        return result
    }
}
