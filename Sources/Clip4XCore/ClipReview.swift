import Foundation

/// A review is valid only for the same source revision, cut, captions and
/// render settings. Selection/export/upload status deliberately do not count.
public struct ClipReviewKey: Hashable, Sendable {
    public let sourceURL: URL
    public let sourceBytes: Int
    public let sourceModified: Date
    public let clipID: UUID
    public let start: Double
    public let end: Double
    public let title: String
    public let transcript: [TranscriptSegment]
    public let options: ExportOptions

    public init?(
        sourceURL: URL, clip: ClipCandidate, options: ExportOptions
    ) {
        let source = sourceURL.standardizedFileURL
        guard source.isFileURL,
              let values = try? source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              let modified = values.contentModificationDate else { return nil }
        self.sourceURL = source
        sourceBytes = size
        sourceModified = modified
        clipID = clip.id
        start = clip.start
        end = clip.end
        title = clip.title
        transcript = clip.transcript
        self.options = options
    }
}

public struct ClipReviewPreview: Hashable, Sendable {
    public let key: ClipReviewKey
    public let url: URL

    public init(key: ClipReviewKey, url: URL) {
        self.key = key
        self.url = url
    }
}
