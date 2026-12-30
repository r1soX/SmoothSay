import Foundation

/// Controls whether and how dictated text is processed by an LLM before insertion.
public enum PostProcessingMode: String, Sendable, Equatable, Codable, CaseIterable {
    case askInHUD
    case autoAI
    case autoRaw
}

/// Writing tone applied by the AI post-processor.
public enum PostProcessingTone: String, Sendable, Equatable, Codable, CaseIterable, Identifiable {
    case auto
    case natural
    case professional
    case concise

    public var id: String { rawValue }
}

/// Optional automatic translation mode for dictated text (RU <-> EN).
public enum TranslationMode: String, Sendable, Equatable, Codable, CaseIterable, Identifiable {
    case off
    case toEnglish
    case toRussian

    public var id: String { rawValue }

    /// Detects the best one-click translation target for `text` based on Cyrillic vs Latin letter counts.
    public static func suggestedTarget(for text: String) -> TranslationMode {
        var cyrillicCount = 0
        var latinCount = 0

        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0x0400...0x04FF).contains(value) || (0x0500...0x052F).contains(value) {
                cyrillicCount += 1
            } else if (0x0041...0x005A).contains(value) || (0x0061...0x007A).contains(value) {
                latinCount += 1
            }
        }

        return (cyrillicCount > 0 && cyrillicCount >= latinCount) ? .toEnglish : .toRussian
    }
}

/// Supported LLM backends for dictation post-processing.
public enum LLMProviderKind: String, Sendable, Equatable, Codable, CaseIterable {
    case localLlama
    case ollama
    case openAICompatible
    case disabled
}

/// Metadata describing a downloadable GGUF instruction model for ``LocalLlamaHelperAdapter``.
public struct LLMModelDescriptor: Sendable, Equatable, Identifiable, Codable {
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

    /// Default recommended quantized Qwen2.5 3B model for Apple Silicon Macs.
    public static let defaultModel = LLMModelDescriptor(
        id: "qwen2.5-3b-instruct-q4_k_m",
        displayName: "Qwen2.5 3B Instruct (Q4_K_M, Recommended)",
        filename: "qwen2.5-3b-instruct-q4_k_m.gguf",
        downloadURL: URL(
            string: "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf"
        )!,
        approximateSizeMB: 1930,
        expectedSHA256: nil,
        isRecommended: true
    )

    /// Built-in catalog of supported local GGUF LLM models.
    public static let catalog: [LLMModelDescriptor] = [
        defaultModel,
        LLMModelDescriptor(
            id: "qwen2.5-1.5b-instruct-q4_k_m",
            displayName: "Qwen2.5 1.5B Instruct (Q4_K_M, Light 8GB Macs)",
            filename: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
            downloadURL: URL(
                string:
                    "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/"
                    + "qwen2.5-1.5b-instruct-q4_k_m.gguf"
            )!,
            approximateSizeMB: 986,
            expectedSHA256: nil,
            isRecommended: false
        ),
    ]
}
