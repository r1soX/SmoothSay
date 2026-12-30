import Foundation

/// A single timestamped word emitted by TinyASR's JSON output.
public struct TinyASRWord: Sendable, Equatable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Parses TinyASR's word-level JSON arrays and groups them into readable ``TranscriptSegment`` values.
public enum TinyASRTranscriptParser {
    private struct RawWord: Decodable {
        let text: String
        let start: Double?
        let end: Double?
    }

    private static let sentenceEndings: Set<Character> = [".", "!", "?", "…"]

    /// Decodes a TinyASR piece JSON array (`[{"text","start","end"}, ...]`), subtracting `timestampOffset`
    /// (for leading VAD silence padding) and clamping timestamps to `>= 0`.
    public static func parseWords(from json: String, timestampOffset: TimeInterval) -> [TinyASRWord] {
        guard let data = json.data(using: .utf8),
              !data.isEmpty,
              let rawWords = try? JSONDecoder().decode([RawWord].self, from: data) else {
            return []
        }

        return rawWords.compactMap { raw in
            let trimmed = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let start = max(0, (raw.start ?? 0) - timestampOffset)
            let end = max(start, (raw.end ?? start) - timestampOffset)
            return TinyASRWord(text: trimmed, start: start, end: end)
        }
    }

    /// Joins parsed words into clean display text.
    public static func joinText(from words: [TinyASRWord]) -> String {
        words.map(\.text).joined(separator: " ")
    }

    /// Groups words into sentence-like segments, breaking on terminal punctuation or pauses `> maxPauseGap`.
    public static func buildSegments(
        from words: [TinyASRWord],
        maxPauseGap: TimeInterval = 0.8
    ) -> [TranscriptSegment] {
        guard !words.isEmpty else { return [] }

        var segments: [TranscriptSegment] = []
        var bucket: [TinyASRWord] = []

        func flushBucket() {
            guard let first = bucket.first, let last = bucket.last else { return }
            segments.append(
                TranscriptSegment(
                    startSeconds: first.start,
                    endSeconds: last.end,
                    text: joinText(from: bucket)
                )
            )
            bucket.removeAll(keepingCapacity: true)
        }

        for word in words {
            if let previous = bucket.last, word.start - previous.end > maxPauseGap {
                flushBucket()
            }
            bucket.append(word)
            if let lastChar = word.text.last, sentenceEndings.contains(lastChar) {
                flushBucket()
            }
        }
        flushBucket()
        return segments
    }
}
