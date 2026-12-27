import Foundation

public enum ClipFileName {
    public static func safe(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let cleaned = String(scalars).replacingOccurrences(of: "  ", with: " ")
        return String(cleaned.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func timecode(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d%02d", total / 60, total % 60)
    }

    public static func clipFile(title: String, start: Double) -> String {
        safe("\(timecode(start))-\(title)")
    }

    public static func layoutFolder(ratio: ExportRatio, layout: ExportLayout) -> String {
        "\(ratio.label)-\(layout.rawValue)"
    }

    public static func matchesLayoutFolder(_ url: URL, ratio: ExportRatio, layout: ExportLayout) -> Bool {
        url.deletingLastPathComponent().lastPathComponent == layoutFolder(ratio: ratio, layout: layout)
    }
}
