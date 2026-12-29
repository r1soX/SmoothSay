/// Represents the lifecycle state of a single dictation pipeline run.
public enum DictationState: Sendable, Equatable {
    case idle
    case recording(level: Float, livePreview: String = "")
    case transcribing
    case polishing
    case awaitingReview(rawText: String, aiPreview: String?, isAIPreparing: Bool)
    case inserting
    case done(preview: String)
    case error(DictationError)

    /// Indicates whether a dictation pipeline is currently in progress.
    ///
    /// Used by the UI and updater (for example, to defer Sparkle relaunches
    /// until the active dictation finishes or settles).
    public var isActive: Bool {
        switch self {
        case .recording, .transcribing, .polishing, .awaitingReview, .inserting:
            return true
        case .idle, .done, .error:
            return false
        }
    }
}
