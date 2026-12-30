import Foundation

/// Metadata describing a downloadable `whisper.cpp` GGML model binary.
public struct WhisperModelDescriptor: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let displayName: String
    public let filename: String
    public let downloadURL: URL
    public let approximateSizeMB: Int
    public let expectedSHA256: String?
    public let isRecommended: Bool

    public init(
        id: String,
        displayName: String,
        filename: String,
        downloadURL: URL,
        approximateSizeMB: Int,
        expectedSHA256: String? = nil,
        isRecommended: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.filename = filename
        self.downloadURL = downloadURL
        self.approximateSizeMB = approximateSizeMB
        self.expectedSHA256 = expectedSHA256
        self.isRecommended = isRecommended
    }

    /// Default recommended model for RU+EN code-switching on Apple Silicon.
    public static let defaultModel = WhisperModelDescriptor(
        id: "large-v3-turbo-q5_0",
        displayName: "Large v3 Turbo (Q5_0, Recommended)",
        filename: "ggml-large-v3-turbo-q5_0.bin",
        downloadURL: URL(
            string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"
        )!,
        approximateSizeMB: 574,
        expectedSHA256: nil,
        isRecommended: true
    )

    /// Built-in catalog of supported `whisper.cpp` GGML models.
    public static let catalog: [WhisperModelDescriptor] = [
        defaultModel,
        WhisperModelDescriptor(
            id: "medium-q5_0",
            displayName: "Medium (Q5_0)",
            filename: "ggml-medium-q5_0.bin",
            downloadURL: URL(
                string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium-q5_0.bin"
            )!,
            approximateSizeMB: 539,
            expectedSHA256: nil,
            isRecommended: false
        ),
        WhisperModelDescriptor(
            id: "small-q5_1",
            displayName: "Small (Q5_1, Fast)",
            filename: "ggml-small-q5_1.bin",
            downloadURL: URL(
                string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin"
            )!,
            approximateSizeMB: 190,
            expectedSHA256: nil,
            isRecommended: false
        ),
        WhisperModelDescriptor(
            id: "base",
            displayName: "Base (Lightweight)",
            filename: "ggml-base.bin",
            downloadURL: URL(
                string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin"
            )!,
            approximateSizeMB: 142,
            expectedSHA256: nil,
            isRecommended: false
        ),
    ]
}

/// Optional recognition context passed to an ``STTEngineAdapter``.
public struct STTContext: Sendable, Equatable {
    public let languageHint: String?
    public let initialPrompt: String?
    public let includeTimestamps: Bool
    public let translateToEnglish: Bool

    public init(
        languageHint: String? = nil,
        initialPrompt: String? = nil,
        includeTimestamps: Bool = false,
        translateToEnglish: Bool = false
    ) {
        self.languageHint = languageHint
        self.initialPrompt = initialPrompt
        self.includeTimestamps = includeTimestamps
        self.translateToEnglish = translateToEnglish
    }
}

/// A single timestamped segment produced during file or long-form transcription.
public struct TranscriptSegment: Sendable, Equatable, Identifiable, Codable {
    public let id: UUID
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval
    public let text: String

    public init(
        id: UUID = UUID(),
        startSeconds: TimeInterval,
        endSeconds: TimeInterval,
        text: String
    ) {
        self.id = id
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds, endSeconds)
        self.text = text
    }
}

/// Result returned by an ``STTEngineAdapter`` after transcribing an ``AudioBuffer``.
public struct TranscriptResult: Sendable, Equatable {
    public let text: String
    public let language: String?
    public let duration: TimeInterval
    public let engineName: String
    public let segments: [TranscriptSegment]

    public init(
        text: String,
        language: String? = nil,
        duration: TimeInterval,
        engineName: String,
        segments: [TranscriptSegment] = []
    ) {
        self.text = text
        self.language = language
        self.duration = duration
        self.engineName = engineName
        self.segments = segments
    }
}
