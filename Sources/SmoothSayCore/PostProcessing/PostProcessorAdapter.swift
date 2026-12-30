import Foundation

/// Seam for AI or pass-through post-processing of raw speech-to-text transcripts.
public protocol PostProcessorAdapter: Sendable {
    func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String

    /// Translates `rawText` into the target language (`toEnglish` / `toRussian`).
    func translate(
        _ rawText: String,
        target: TranslationMode,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String

    /// Applies a spoken editing instruction to currently selected text (Voice Command Mode).
    func editSelectedText(
        _ selectedText: String,
        instruction: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String

    /// Optional best-effort warmup hook called before processing begins (e.g. while recording).
    func prewarm() async
}

public extension PostProcessorAdapter {
    func translate(
        _ rawText: String,
        target: TranslationMode,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try Task.checkCancellation()
        return rawText
    }

    func editSelectedText(
        _ selectedText: String,
        instruction: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try Task.checkCancellation()
        return selectedText
    }

    func prewarm() async {}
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
