import CoreGraphics
import CoreText
import Foundation

/// Supported file export formats for transcribed audio and video files.
public enum TranscriptExportFormat: String, CaseIterable, Identifiable, Sendable {
    case txt
    case md
    case srt
    case vtt
    case pdf

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .txt: return "Plain Text (.txt)"
        case .md: return "Markdown (.md)"
        case .srt: return "SubRip Subtitles (.srt)"
        case .vtt: return "WebVTT Subtitles (.vtt)"
        case .pdf: return "PDF Document (.pdf)"
        }
    }
}

/// Formats and renders transcribed text and timestamped segments into `.srt`, `.vtt`,
/// `.txt`, `.md`, and multi-page `.pdf` documents.
public enum TranscriptExporter {
    public static func formatSRT(segments: [TranscriptSegment], fallbackText: String) -> String {
        let effective = effectiveSegments(segments: segments, fallbackText: fallbackText)
        return effective.enumerated().map { index, segment in
            let start = formatTimestamp(segment.startSeconds, separator: ",")
            let end = formatTimestamp(segment.endSeconds, separator: ",")
            return "\(index + 1)\n\(start) --> \(end)\n\(segment.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func formatVTT(segments: [TranscriptSegment], fallbackText: String) -> String {
        let effective = effectiveSegments(segments: segments, fallbackText: fallbackText)
        let cues = effective.map { segment in
            let start = formatTimestamp(segment.startSeconds, separator: ".")
            let end = formatTimestamp(segment.endSeconds, separator: ".")
            return "\(start) --> \(end)\n\(segment.text)"
        }.joined(separator: "\n\n")
        return "WEBVTT\n\n\(cues)\n"
    }

    public static func formatPlainText(
        text: String,
        segments: [TranscriptSegment],
        includeTimestamps: Bool
    ) -> String {
        guard includeTimestamps, !segments.isEmpty else {
            return text + "\n"
        }
        return segments.map { segment in
            "[\(formatShortTimestamp(segment.startSeconds))] \(segment.text)"
        }.joined(separator: "\n") + "\n"
    }

    public static func formatMarkdown(
        title: String,
        text: String,
        segments: [TranscriptSegment],
        summary: String? = nil
    ) -> String {
        var blocks: [String] = ["# \(title)"]
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            blocks.append("## Summary\n\n\(summary)")
        }
        if !segments.isEmpty {
            let lines = segments.map { segment in
                "- **\(formatShortTimestamp(segment.startSeconds))** \(segment.text)"
            }.joined(separator: "\n")
            blocks.append("## Transcript\n\n\(lines)")
        } else {
            blocks.append("## Transcript\n\n\(text)")
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    public static func renderPDFData(
        title: String,
        text: String,
        segments: [TranscriptSegment],
        summary: String? = nil
    ) -> Data {
        let body = buildPDFBodyText(title: title, text: text, segments: segments, summary: summary)
        let font = CTFontCreateWithName("Helvetica" as CFString, 11.5, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]
        let attributed = NSAttributedString(string: body, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)

        let pageData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842) // A4
        let contentRect = mediaBox.insetBy(dx: 48, dy: 54)

        guard let consumer = CGDataConsumer(data: pageData as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        var currentIndex = 0
        let totalLength = attributed.length
        while currentIndex < totalLength {
            context.beginPDFPage(nil)
            let path = CGMutablePath()
            path.addRect(contentRect)
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentIndex, length: 0),
                path,
                nil
            )
            CTFrameDraw(frame, context)
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visibleRange.length <= 0 {
                break
            }
            currentIndex += visibleRange.length
        }

        context.closePDF()
        return pageData as Data
    }

    public static func formatShortTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private static func formatTimestamp(_ seconds: TimeInterval, separator: String) -> String {
        let totalMillis = max(0, Int((seconds * 1_000).rounded()))
        let hours = totalMillis / 3_600_000
        let minutes = (totalMillis % 3_600_000) / 60_000
        let secs = (totalMillis % 60_000) / 1_000
        let millis = totalMillis % 1_000
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, separator, millis)
    }

    private static func effectiveSegments(
        segments: [TranscriptSegment],
        fallbackText: String
    ) -> [TranscriptSegment] {
        if !segments.isEmpty {
            return segments
        }
        let trimmed = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return [TranscriptSegment(startSeconds: 0, endSeconds: 5, text: trimmed)]
    }

    private static func buildPDFBodyText(
        title: String,
        text: String,
        segments: [TranscriptSegment],
        summary: String?
    ) -> String {
        var parts: [String] = [title]
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            parts.append("Summary:\n\(summary)")
        }
        if !segments.isEmpty {
            let lines = segments.map { "[\(formatShortTimestamp($0.startSeconds))] \($0.text)" }
            parts.append(lines.joined(separator: "\n"))
        } else {
            parts.append(text)
        }
        return parts.joined(separator: "\n\n")
    }
}
