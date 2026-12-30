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
    /// filtering MacBook speaker-to-mic acoustic bleed and coalescing consecutive same-speaker fragments.
    public static func merge(
        micSegments: [TranscriptSegment],
        systemSegments: [TranscriptSegment],
        micLabel: String,
        systemLabel: String
    ) -> [TranscriptSegment] {
        let labeledSystem = label(systemSegments, speaker: systemLabel)
        let labeledMic = label(micSegments, speaker: micLabel).filter { micItem in
            !isAcousticBleed(micItem, matchingAny: labeledSystem)
        }

        let combined = (labeledMic + labeledSystem)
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

    private static func isAcousticBleed(_ mic: LabeledSegment, matchingAny system: [LabeledSegment]) -> Bool {
        let micNorm = normalizeForBleedCheck(mic.text)
        guard !micNorm.isEmpty else { return false }
        return system.contains { sys in
            let timeClose = abs(mic.startSeconds - sys.startSeconds) <= 2.0
                || (mic.startSeconds <= sys.endSeconds + 1.0 && mic.endSeconds >= sys.startSeconds - 1.0)
            guard timeClose else { return false }
            let sysNorm = normalizeForBleedCheck(sys.text)
            return sysNorm == micNorm || sysNorm.contains(micNorm) || micNorm.contains(sysNorm)
        }
    }

    private static func normalizeForBleedCheck(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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
