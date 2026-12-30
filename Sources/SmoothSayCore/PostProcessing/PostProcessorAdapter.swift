import Foundation

/// Seam for AI or pass-through post-processing of raw speech-to-text transcripts.
public protocol PostProcessorAdapter: Sendable {
    func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String
}

/// No-op post-processor that returns raw STT output unchanged.
public struct PassThroughPostProcessor: PostProcessorAdapter {
    public init() {}

    public func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try Task.checkCancellation()
        return rawText
    }
}
