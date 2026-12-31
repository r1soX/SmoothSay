import Foundation

/// Identifies which local STT backend executes a given model descriptor.
public enum STTEngineKind: String, Sendable, Equatable, Codable {
    case whisper
    case tinyASR
    case parakeet
}

/// A single downloadable file inside a multi-file model bundle (e.g., TinyASR `.tzf` + VAD + TinyLID).
public struct ModelBundleAsset: Sendable, Equatable, Codable {
    public let filename: String
    public let downloadURL: URL
    public let isGzipped: Bool
    public let approximateSizeMB: Int
    public let expectedSHA256: String?

    public init(
        filename: String,
        downloadURL: URL,
        isGzipped: Bool = false,
        approximateSizeMB: Int,
        expectedSHA256: String? = nil
    ) {
        self.filename = filename
        self.downloadURL = downloadURL
        self.isGzipped = isGzipped
        self.approximateSizeMB = approximateSizeMB
        self.expectedSHA256 = expectedSHA256
    }
}

/// Metadata describing a downloadable local speech-recognition model (`whisper.cpp` GGML or TinyASR bundle).
public struct WhisperModelDescriptor: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let displayName: String
    public let filename: String
    public let downloadURL: URL
    public let approximateSizeMB: Int
    public let expectedSHA256: String?
    public let isRecommended: Bool
    public let engineKind: STTEngineKind
    public let bundleAssets: [ModelBundleAsset]

    /// `true` when this descriptor stores multiple files inside a subdirectory named ``filename``.
    public var isBundle: Bool { !bundleAssets.isEmpty }

    public init(
        id: String,
        displayName: String,
        filename: String,
        downloadURL: URL,
        approximateSizeMB: Int,
        expectedSHA256: String? = nil,
        isRecommended: Bool = false,
        engineKind: STTEngineKind = .whisper,
        bundleAssets: [ModelBundleAsset] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.filename = filename
        self.downloadURL = downloadURL
        self.approximateSizeMB = approximateSizeMB
        self.expectedSHA256 = expectedSHA256
        self.isRecommended = isRecommended
        self.engineKind = engineKind
        self.bundleAssets = bundleAssets
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, filename, downloadURL, approximateSizeMB
        case expectedSHA256, isRecommended, engineKind, bundleAssets
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        filename = try container.decode(String.self, forKey: .filename)
        downloadURL = try container.decode(URL.self, forKey: .downloadURL)
        approximateSizeMB = try container.decode(Int.self, forKey: .approximateSizeMB)
        expectedSHA256 = try container.decodeIfPresent(String.self, forKey: .expectedSHA256)
        isRecommended = try container.decode(Bool.self, forKey: .isRecommended)
        engineKind = try container.decodeIfPresent(STTEngineKind.self, forKey: .engineKind) ?? .whisper
        bundleAssets = try container.decodeIfPresent([ModelBundleAsset].self, forKey: .bundleAssets) ?? []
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

    /// Telegram TinyASR INT4 Zipformer bundle for English, Russian, and Ukrainian (~38 MB download, CPU-only).
    public static let tinyASREnRuUk = WhisperModelDescriptor(
        id: "tinyasr-en-ru-uk",
        displayName: "TinyASR Ultra-Fast (EN / RU / UK)",
        filename: "tinyasr-en-ru-uk",
        downloadURL: URL(
            string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz"
        )!,
        approximateSizeMB: 38,
        expectedSHA256: nil,
        isRecommended: false,
        engineKind: .tinyASR,
        bundleAssets: [
            ModelBundleAsset(
                filename: "en-ru-uk.tzf",
                downloadURL: URL(
                    string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/en-ru-uk.tzf.gz"
                )!,
                isGzipped: true,
                approximateSizeMB: 32
            ),
            ModelBundleAsset(
                filename: "silero_vad.onnx",
                downloadURL: URL(
                    string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/silero_vad.onnx.gz"
                )!,
                isGzipped: true,
                approximateSizeMB: 2
            ),
            ModelBundleAsset(
                filename: "tinylid.bin",
                downloadURL: URL(
                    string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/tinylid.bin.gz"
                )!,
                isGzipped: true,
                approximateSizeMB: 4
            ),
        ]
    )

    private static let parakeetBaseURL =
        "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/main/"

    /// NVIDIA Parakeet TDT 0.6B v3 INT8 multilingual ONNX bundle (RU / EN + 23 European languages, ~640 MB).
    public static let parakeetTDTv3Int8 = WhisperModelDescriptor(
        id: "parakeet-tdt-0.6b-v3-int8",
        displayName: "NVIDIA Parakeet TDT 0.6B v3 (RU / EN + 23)",
        filename: "parakeet-tdt-0.6b-v3-int8",
        downloadURL: URL(string: "\(parakeetBaseURL)encoder.int8.onnx")!,
        approximateSizeMB: 640,
        expectedSHA256: nil,
        isRecommended: false,
        engineKind: .parakeet,
        bundleAssets: [
            ModelBundleAsset(
                filename: "encoder.int8.onnx",
                downloadURL: URL(string: "\(parakeetBaseURL)encoder.int8.onnx")!,
                isGzipped: false,
                approximateSizeMB: 623
            ),
            ModelBundleAsset(
                filename: "decoder.int8.onnx",
                downloadURL: URL(string: "\(parakeetBaseURL)decoder.int8.onnx")!,
                isGzipped: false,
                approximateSizeMB: 11
            ),
            ModelBundleAsset(
                filename: "joiner.int8.onnx",
                downloadURL: URL(string: "\(parakeetBaseURL)joiner.int8.onnx")!,
                isGzipped: false,
                approximateSizeMB: 6
            ),
            ModelBundleAsset(
                filename: "tokens.txt",
                downloadURL: URL(string: "\(parakeetBaseURL)tokens.txt")!,
                isGzipped: false,
                approximateSizeMB: 1
            ),
        ]
    )

    /// Built-in catalog of supported local STT models (`whisper.cpp`, TinyASR, and NVIDIA Parakeet bundles).
    public static let catalog: [WhisperModelDescriptor] = [
        defaultModel,
        tinyASREnRuUk,
        parakeetTDTv3Int8,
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
