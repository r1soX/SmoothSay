import Foundation
import os
import whisper

/// Thread-safe cancellation flag bridged into `whisper_full`'s C `abort_callback`.
private final class WhisperAbortFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)

    var isAborted: Bool {
        state.withLock { $0 }
    }

    func cancel() {
        state.withLock { $0 = true }
    }
}

private let whisperAbortCallback: @convention(c) (UnsafeMutableRawPointer?) -> Bool = { userData in
    guard let userData else { return false }
    let flag = Unmanaged<WhisperAbortFlag>.fromOpaque(userData).takeUnretainedValue()
    return flag.isAborted
}

private struct WhisperRunConfiguration: Sendable {
    let audioDuration: TimeInterval
    let language: String?
    let initialPrompt: String?
}

/// Owns a `whisper_context` pointer and guarantees deterministic C-heap deallocation.
private final class WhisperContextBox: @unchecked Sendable {
    let pointer: OpaquePointer

    init(_ pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        whisper_free(pointer)
    }
}

/// Local Apple Silicon Metal + Accelerate STT engine backed by `whisper.cpp` (`v1.9.2`).
///
/// Serializes context loading and inference inside an actor and schedules automatic
/// memory unloading after ``idleUnloadInterval`` seconds of inactivity.
public actor WhisperCppAdapter: STTEngineAdapter {
    private let modelURLProvider: @Sendable () async -> URL?
    private let idleUnloadInterval: TimeInterval

    private var contextBox: WhisperContextBox?
    private var loadedModelURL: URL?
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
    }

    /// Unloads the active `whisper_context` from Metal/system memory immediately.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        contextBox = nil
        loadedModelURL = nil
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

        guard !audio.isEmpty, audio.sampleRate > 0 else {
            throw DictationError.transcriptionFailed("Audio buffer is empty or has an invalid sample rate.")
        }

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

        let pcm16k = Self.prepare16kSamples(from: audio)
        guard !pcm16k.isEmpty else {
            throw DictationError.transcriptionFailed("Resampled audio buffer is empty.")
        }

        let normalizedLanguage = Self.normalizeLanguageHint(context.languageHint)
        let normalizedPrompt = Self.normalizePrompt(context.initialPrompt)
        let configuration = WhisperRunConfiguration(
            audioDuration: audio.duration,
            language: normalizedLanguage,
            initialPrompt: normalizedPrompt
        )
        let abortFlag = WhisperAbortFlag()

        let status = await withTaskCancellationHandler {
            Self.runWhisperFull(
                on: activeContext,
                samples: pcm16k,
                configuration: configuration,
                abortFlag: abortFlag
            )
        } onCancel: {
            abortFlag.cancel()
        }

        try Task.checkCancellation()

        guard status == 0 else {
            throw DictationError.transcriptionFailed("whisper_full failed with status code \(status).")
        }

        let transcriptText = Self.extractTranscriptText(from: activeContext.pointer)
        let detectedLanguage = Self.extractDetectedLanguage(from: activeContext.pointer) ?? normalizedLanguage

        return TranscriptResult(
            text: transcriptText,
            language: detectedLanguage,
            duration: audio.duration,
            engineName: "whisper.cpp"
        )
    }

    private static func runWhisperFull(
        on contextBox: WhisperContextBox,
        samples: [Float],
        configuration: WhisperRunConfiguration,
        abortFlag: WhisperAbortFlag
    ) -> Int32 {
        let baseParams = makeFullParams(audioDuration: configuration.audioDuration)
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

    private static func prepare16kSamples(from audio: AudioBuffer) -> [Float] {
        if audio.sampleRate == 16_000 {
            return audio.samples.map { $0.isFinite ? $0 : 0 }
        }
        return AudioProcessor.resampleLinear(audio.samples, from: Double(audio.sampleRate), to: 16_000)
    }

    private static func extractTranscriptText(from context: OpaquePointer) -> String {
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

    private func loadContextIfNeeded(from modelURL: URL) throws -> WhisperContextBox {
        if let contextBox, loadedModelURL == modelURL {
            return contextBox
        }

        unload()

        var contextParams = whisper_context_default_params()
        contextParams.use_gpu = true
        contextParams.flash_attn = true

        guard let rawPointer = modelURL.path.withCString({ pathPointer in
            whisper_init_from_file_with_params(pathPointer, contextParams)
        }) else {
            throw DictationError.transcriptionFailed(
                "Failed to initialize whisper.cpp context from \(modelURL.lastPathComponent)."
            )
        }

        let box = WhisperContextBox(rawPointer)
        contextBox = box
        loadedModelURL = modelURL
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

    private static func makeFullParams(audioDuration: TimeInterval) -> whisper_full_params {
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        let activeCores = ProcessInfo.processInfo.activeProcessorCount
        // Keep helper threads on Performance cores alongside Metal GPU.
        params.n_threads = Int32(min(max(activeCores / 2, 2), 4))
        params.greedy.best_of = 1
        params.temperature = 0.0
        params.temperature_inc = 0.0
        params.single_segment = audioDuration < 25.0
        params.translate = false
        params.no_context = true
        params.no_timestamps = true
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.detect_language = false
        return params
    }

    private static func normalizeLanguageHint(_ hint: String?) -> String? {
        guard let trimmed = hint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return "auto"
        }
        return trimmed
    }

    private static func normalizePrompt(_ prompt: String?) -> String? {
        guard let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func extractDetectedLanguage(from context: OpaquePointer) -> String? {
        let langId = whisper_full_lang_id(context)
        guard langId >= 0, let langPtr = whisper_lang_str(langId) else {
            return nil
        }
        return String(cString: langPtr)
    }

    private static func withOptionalCString<Result>(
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
