import Foundation
import os
import whisper

/// Thread-safe cancellation flag bridged into `whisper_full`'s C `abort_callback`.
private final class WhisperAbortFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var isAborted: Bool { state.withLock { $0 } }
    func cancel() { state.withLock { $0 = true } }
}

private let whisperAbortCallback: @convention(c) (UnsafeMutableRawPointer?) -> Bool = { userData in
    guard let userData else { return false }
    return Unmanaged<WhisperAbortFlag>.fromOpaque(userData).takeUnretainedValue().isAborted
}

private struct ExtractedTranscript: Sendable {
    let text: String
    let language: String?
    let segments: [TranscriptSegment]
}

private struct WhisperRunConfiguration: Sendable {
    let audioDuration: TimeInterval
    let language: String?
    let initialPrompt: String?
    let includeTimestamps: Bool
    let translateToEnglish: Bool
}

/// Owns a `whisper_context` pointer and guarantees deterministic C-heap deallocation.
private final class WhisperContextBox: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { whisper_free(pointer) }
}

/// Local Apple Silicon Metal + Accelerate STT engine backed by `whisper.cpp` (`v1.9.2`).
///
/// Serializes context loading and inference inside an actor and schedules automatic
/// memory unloading after ``idleUnloadInterval`` seconds of inactivity.
public actor WhisperCppAdapter: STTEngineAdapter {
    private let modelURLProvider: @Sendable () async -> URL?
    private let idleUnloadInterval: TimeInterval
    private let contextLock = NSLock()
    private let contextStorage = OSAllocatedUnfairLock<(box: WhisperContextBox?, url: URL?)>(
        initialState: (nil, nil)
    )

    private var idleUnloadTask: Task<Void, Never>?
    private var idleUnloadGeneration: UInt64 = 0

    public init(
        modelURLProvider: @escaping @Sendable () async -> URL?,
        idleUnloadInterval: TimeInterval = 300
    ) {
        self.modelURLProvider = modelURLProvider
        self.idleUnloadInterval = idleUnloadInterval.isFinite ? max(0, idleUnloadInterval) : 300
    }

    deinit {
        idleUnloadTask?.cancel()
        unloadImmediately()
    }

    /// Synchronously frees the active `whisper_context` before process exit so
    /// `ggml_metal`'s C++ static destructors never abort on live Metal resource sets.
    public nonisolated func unloadImmediately() {
        contextLock.lock()
        defer { contextLock.unlock() }
        contextStorage.withLock { state in
            state.box = nil
            state.url = nil
        }
    }

    /// Unloads the active `whisper_context` from Metal/system memory immediately.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        unloadImmediately()
    }

    /// Pre-loads the active Whisper model and initializes Metal shaders in the background
    /// so the first dictation does not pay cold-start latency.
    public func prewarm() async {
        guard let modelURL = await modelURLProvider(),
              FileManager.default.fileExists(atPath: modelURL.path) else {
            return
        }
        _ = try? loadContextIfNeeded(from: modelURL)
        scheduleIdleUnload()
    }

    /// Transcribes `audio` using the resolved local GGML Whisper model.
    public func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        try Task.checkCancellation()

        let pcm16k = try Self.validateAndPrepareSamples(from: audio)
        guard let modelURL = await modelURLProvider(),
              FileManager.default.fileExists(atPath: modelURL.path) else {
            throw DictationError.transcriptionFailed("No local Whisper model file is available.")
        }

        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        let activeContext = try loadContextIfNeeded(from: modelURL)
        defer { scheduleIdleUnload() }
        try Task.checkCancellation()

        let normalizedLanguage = Self.normalizeLanguageHint(context.languageHint)
        let configuration = WhisperRunConfiguration(
            audioDuration: audio.duration, language: normalizedLanguage,
            initialPrompt: Self.normalizePrompt(context.initialPrompt),
            includeTimestamps: context.includeTimestamps, translateToEnglish: context.translateToEnglish
        )
        let abortFlag = WhisperAbortFlag()
        let lock = contextLock
        let status = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Self.inferenceQueue.async {
                    let result = Self.runWhisperFullSerialized(
                        lock: lock, on: activeContext, samples: pcm16k,
                        configuration: configuration, abortFlag: abortFlag
                    )
                    continuation.resume(returning: result)
                }
            }
        } onCancel: { abortFlag.cancel() }

        if abortFlag.isAborted || status != 0 { unload() }
        try Task.checkCancellation()
        guard status == 0 else {
            throw DictationError.transcriptionFailed("whisper_full failed with status code \(status).")
        }

        let extracted = Self.extractResultsSerialized(
            lock: contextLock, from: activeContext,
            fallbackLanguage: normalizedLanguage, includeTimestamps: context.includeTimestamps
        )
        return TranscriptResult(
            text: extracted.text, language: extracted.language,
            duration: audio.duration, engineName: "whisper.cpp", segments: extracted.segments
        )
    }

    private func loadContextIfNeeded(from modelURL: URL) throws -> WhisperContextBox {
        contextLock.lock()
        defer { contextLock.unlock() }

        let existing = contextStorage.withLock { $0 }
        if let contextBox = existing.box, existing.url == modelURL {
            return contextBox
        }

        contextStorage.withLock { state in
            state.box = nil
            state.url = nil
        }

        var contextParams = whisper_context_default_params()
        contextParams.use_gpu = true
        contextParams.flash_attn = true

        var rawPointer = modelURL.path.withCString { whisper_init_from_file_with_params($0, contextParams) }
        if rawPointer == nil {
            contextParams.flash_attn = false
            rawPointer = modelURL.path.withCString { whisper_init_from_file_with_params($0, contextParams) }
        }
        guard let rawPointer else {
            throw DictationError.transcriptionFailed(
                "Failed to initialize whisper.cpp context from \(modelURL.lastPathComponent)."
            )
        }

        let box = WhisperContextBox(rawPointer)
        contextStorage.withLock { state in
            state.box = box
            state.url = modelURL
        }
        return box
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadGeneration &+= 1
        guard idleUnloadInterval > 0 else {
            idleUnloadTask = nil
            return
        }

        let generation = idleUnloadGeneration
        let interval = idleUnloadInterval
        idleUnloadTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(interval))
                await self?.unloadIfIdle(generation: generation)
            } catch {
                // Cancelled when a new transcription begins or adapter is unloaded.
            }
        }
    }

    private func unloadIfIdle(generation: UInt64) {
        guard !Task.isCancelled, idleUnloadGeneration == generation else {
            return
        }
        unload()
    }
}

private extension WhisperCppAdapter {
    static func validateAndPrepareSamples(from audio: AudioBuffer) throws -> [Float] {
        guard !audio.isEmpty, audio.sampleRate > 0 else {
            throw DictationError.transcriptionFailed("Audio buffer is empty or has an invalid sample rate.")
        }
        let pcm16k = prepare16kSamples(from: audio)
        guard !pcm16k.isEmpty else {
            throw DictationError.transcriptionFailed("Resampled audio buffer is empty.")
        }
        return pcm16k
    }

    static func runWhisperFullSerialized(
        lock: NSLock,
        on contextBox: WhisperContextBox,
        samples: [Float],
        configuration: WhisperRunConfiguration,
        abortFlag: WhisperAbortFlag
    ) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return runWhisperFull(
            on: contextBox,
            samples: samples,
            configuration: configuration,
            abortFlag: abortFlag
        )
    }

    static func extractResultsSerialized(
        lock: NSLock,
        from contextBox: WhisperContextBox,
        fallbackLanguage: String?,
        includeTimestamps: Bool
    ) -> ExtractedTranscript {
        lock.lock()
        defer { lock.unlock() }
        let segments = includeTimestamps ? extractTranscriptSegments(from: contextBox.pointer) : []
        let text = includeTimestamps
            ? segments.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            : extractTranscriptText(from: contextBox.pointer)
        let language = extractDetectedLanguage(from: contextBox.pointer) ?? fallbackLanguage
        return ExtractedTranscript(text: text, language: language, segments: segments)
    }

    static func runWhisperFull(
        on contextBox: WhisperContextBox,
        samples: [Float],
        configuration: WhisperRunConfiguration,
        abortFlag: WhisperAbortFlag
    ) -> Int32 {
        let baseParams = makeFullParams(configuration: configuration)
        return withOptionalCString(configuration.language) { languagePointer in
            withOptionalCString(configuration.initialPrompt) { promptPointer in
                withExtendedLifetime(abortFlag) {
                    var params = baseParams
                    params.language = languagePointer
                    params.initial_prompt = promptPointer
                    params.abort_callback = whisperAbortCallback
                    params.abort_callback_user_data = Unmanaged.passUnretained(abortFlag).toOpaque()

                    return samples.withUnsafeBufferPointer { samplesBuffer in
                        whisper_full(
                            contextBox.pointer,
                            params,
                            samplesBuffer.baseAddress,
                            Int32(samplesBuffer.count)
                        )
                    }
                }
            }
        }
    }

    private static let inferenceQueue = DispatchQueue(
        label: "com.smoothsay.whisper-inference",
        qos: .userInitiated
    )

    static func prepare16kSamples(from audio: AudioBuffer) -> [Float] {
        if audio.sampleRate == 16_000 {
            if audio.samples.allSatisfy(\.isFinite) {
                return audio.samples
            }
            return audio.samples.map { $0.isFinite ? $0 : 0 }
        }
        return AudioProcessor.resampleLinear(audio.samples, from: Double(audio.sampleRate), to: 16_000)
    }

    static func extractTranscriptText(from context: OpaquePointer) -> String {
        let segmentCount = whisper_full_n_segments(context)
        var segments: [String] = []
        segments.reserveCapacity(Int(max(0, segmentCount)))

        for index in 0..<segmentCount {
            if let textPointer = whisper_full_get_segment_text(context, index) {
                segments.append(String(cString: textPointer))
            }
        }

        return segments
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractTranscriptSegments(from context: OpaquePointer) -> [TranscriptSegment] {
        let segmentCount = whisper_full_n_segments(context)
        var result: [TranscriptSegment] = []
        result.reserveCapacity(Int(max(0, segmentCount)))

        for index in 0..<segmentCount {
            guard let textPointer = whisper_full_get_segment_text(context, index) else {
                continue
            }
            let text = String(cString: textPointer).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = TimeInterval(whisper_full_get_segment_t0(context, index)) / 100.0
            let end = TimeInterval(whisper_full_get_segment_t1(context, index)) / 100.0
            result.append(TranscriptSegment(startSeconds: start, endSeconds: end, text: text))
        }
        return result
    }

    static func makeFullParams(configuration: WhisperRunConfiguration) -> whisper_full_params {
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        let activeCores = ProcessInfo.processInfo.activeProcessorCount
        // Keep helper threads on Performance cores alongside Metal GPU.
        params.n_threads = Int32(min(max(activeCores / 2, 2), 4))
        params.greedy.best_of = 1
        params.temperature = 0.0
        params.temperature_inc = 0.0
        params.single_segment = !configuration.includeTimestamps && configuration.audioDuration < 25.0
        if !configuration.includeTimestamps && configuration.audioDuration < 25.0 {
            let rawFrames = Int32(ceil(configuration.audioDuration * 50.0)) + 64
            let aligned = ((rawFrames + 63) / 64) * 64
            params.audio_ctx = min(1500, max(256, aligned))
        }
        params.translate = configuration.translateToEnglish
        params.no_context = !configuration.includeTimestamps
        params.no_timestamps = !configuration.includeTimestamps
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.detect_language = false
        return params
    }

    static func normalizeLanguageHint(_ hint: String?) -> String? {
        guard let trimmed = hint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return "auto"
        }
        return trimmed
    }

    static func normalizePrompt(_ prompt: String?) -> String? {
        guard let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func extractDetectedLanguage(from context: OpaquePointer) -> String? {
        let langId = whisper_full_lang_id(context)
        guard langId >= 0, let langPtr = whisper_lang_str(langId) else {
            return nil
        }
        return String(cString: langPtr)
    }

    static func withOptionalCString<Result>(
        _ value: String?,
        body: (UnsafePointer<CChar>?) throws -> Result
    ) rethrows -> Result {
        guard let value else {
            return try body(nil)
        }
        return try value.withCString { pointer in
            try body(pointer)
        }
    }
}
