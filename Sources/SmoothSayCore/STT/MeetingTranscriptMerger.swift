import Foundation

/// Merges dual-track meeting transcripts (local microphone vs. Mac system audio)
/// into a single chronological speaker-labeled dialogue.
public enum MeetingTranscriptMerger {
    private struct LabeledSegment {
        let speaker: String
        let startSeconds: TimeInterval
        let endSeconds: TimeInterval
        let text: String
    }

    /// Combines microphone and system-audio segments into chronological speaker-labeled segments,
    /// coalescing consecutive fragments from the same speaker separated by <= 1.5 seconds.
    public static func merge(
        micSegments: [TranscriptSegment],
        systemSegments: [TranscriptSegment],
        micLabel: String,
        systemLabel: String
    ) -> [TranscriptSegment] {
        let combined = (label(micSegments, speaker: micLabel) + label(systemSegments, speaker: systemLabel))
            .sorted { lhs, rhs in
                lhs.startSeconds != rhs.startSeconds
                    ? lhs.startSeconds < rhs.startSeconds
                    : lhs.endSeconds < rhs.endSeconds
            }

        var merged: [LabeledSegment] = []
        for item in combined {
            if let last = merged.last,
               last.speaker == item.speaker,
               item.startSeconds - last.endSeconds <= 1.5 {
                merged[merged.count - 1] = LabeledSegment(
                    speaker: last.speaker,
                    startSeconds: last.startSeconds,
                    endSeconds: max(last.endSeconds, item.endSeconds),
                    text: "\(last.text) \(item.text)"
                )
            } else {
                merged.append(item)
            }
        }

        return merged.map {
            TranscriptSegment(
                startSeconds: $0.startSeconds,
                endSeconds: $0.endSeconds,
                text: "[\($0.speaker)] \($0.text)"
            )
        }
    }

    private static func label(_ segments: [TranscriptSegment], speaker: String) -> [LabeledSegment] {
        segments.compactMap { segment in
            let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return LabeledSegment(
                speaker: speaker,
                startSeconds: segment.startSeconds,
                endSeconds: segment.endSeconds,
                text: trimmed
            )
        }
    }

    /// Joins speaker-labeled segments into a readable multi-line transcript string.
    public static func plainText(from segments: [TranscriptSegment]) -> String {
        segments.map(\.text).joined(separator: "\n")
    }
}
