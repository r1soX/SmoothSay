import Foundation

/// Errors produced across the SmoothSay dictation pipeline.
public enum DictationError: Error, Sendable, Equatable, LocalizedError {
    case microphonePermissionDenied
    case accessibilityPermissionDenied
    case audioCaptureFailed(String)
    case recordingTooShort
    case transcriptionFailed(String)
    case postProcessingFailed(String)
    case insertionFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone access is required to record dictation."
        case .accessibilityPermissionDenied:
            return "Accessibility permission is required to insert dictated text."
        case let .audioCaptureFailed(reason):
            return Self.formatFailure(prefix: "Audio capture failed", reason: reason)
        case .recordingTooShort:
            return "Recording was too short to transcribe."
        case let .transcriptionFailed(reason):
            return Self.formatFailure(prefix: "Transcription failed", reason: reason)
        case let .postProcessingFailed(reason):
            return Self.formatFailure(prefix: "Text post-processing failed", reason: reason)
        case let .insertionFailed(reason):
            return Self.formatFailure(prefix: "Text insertion failed", reason: reason)
        case .cancelled:
            return "Dictation was cancelled."
        }
    }

    private static func formatFailure(prefix: String, reason: String) -> String {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "\(prefix)."
        }
        return "\(prefix): \(trimmed)"
    }
}
