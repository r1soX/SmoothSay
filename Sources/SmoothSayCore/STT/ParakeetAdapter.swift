import Foundation
import os
import sherpa_onnx

/// On-disk file paths required to load an NVIDIA Parakeet TDT 0.6B v3 INT8 ONNX bundle.
public struct ParakeetBundlePaths: Sendable, Equatable {
    public let encoderURL: URL
    public let decoderURL: URL
    public let joinerURL: URL
    public let tokensURL: URL

    public init(encoderURL: URL, decoderURL: URL, joinerURL: URL, tokensURL: URL) {
        self.encoderURL = encoderURL
        self.decoderURL = decoderURL
        self.joinerURL = joinerURL
        self.tokensURL = tokensURL
    }

    /// Resolves standard sherpa-onnx Parakeet TDT v3 INT8 filenames inside `bundleDirectory`.
    public static func tdtV3Int8(in bundleDirectory: URL) -> ParakeetBundlePaths {
        ParakeetBundlePaths(
            encoderURL: bundleDirectory.appendingPathComponent("encoder.int8.onnx", isDirectory: false),
            decoderURL: bundleDirectory.appendingPathComponent("decoder.int8.onnx", isDirectory: false),
            joinerURL: bundleDirectory.appendingPathComponent("joiner.int8.onnx", isDirectory: false),
            tokensURL: bundleDirectory.appendingPathComponent("tokens.txt", isDirectory: false)
        )
    }

    var allFilesExist: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: encoderURL.path)
            && fm.fileExists(atPath: decoderURL.path)
            && fm.fileExists(atPath: joinerURL.path)
            && fm.fileExists(atPath: tokensURL.path)
    }
}

private final class ParakeetRecognizerBox: @unchecked Sendable {
    let recognizer: OpaquePointer

    init(recognizer: OpaquePointer) {
        self.recognizer = recognizer
    }

    deinit {
        SherpaOnnxDestroyOfflineRecognizer(recognizer)
    }
}

private struct DecodedParakeetResult: Sendable {
    let text: String
    let segments: [TranscriptSegment]
}

/// Native in-process NVIDIA Parakeet TDT 0.6B v3 (INT8) engine backed by `sherpa-onnx`.
public actor ParakeetAdapter: STTEngineAdapter {
    private let bundlePathsProvider: @Sendable () async -> ParakeetBundlePaths?
    private let idleUnloadInterval: TimeInterval
    private let contextLock = NSLock()
    private let contextStorage = OSAllocatedUnfairLock<(box: ParakeetRecognizerBox?, paths: ParakeetBundlePaths?)>(
        initialState: (nil, nil)
    )

    private var idleUnloadTask: Task<Void, Never>?
    private var idleUnloadGeneration: UInt64 = 0

    public init(
        bundlePathsProvider: @escaping @Sendable () async -> ParakeetBundlePaths?,
        idleUnloadInterval: TimeInterval = 300
    ) {
        self.bundlePathsProvider = bundlePathsProvider
        self.idleUnloadInterval = idleUnloadInterval.isFinite ? max(0, idleUnloadInterval) : 300
    }

    deinit {
        idleUnloadTask?.cancel()
        unloadImmediately()
    }

    /// Synchronously frees native sherpa-onnx recognizer memory before process exit.
    public nonisolated func unloadImmediately() {
        contextLock.lock()
        defer { contextLock.unlock() }
        contextStorage.withLock { state in
            state.box = nil
            state.paths = nil
        }
    }

    /// Unloads the loaded Parakeet recognizer from RAM immediately.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        unloadImmediately()
    }

    /// Pre-loads the Parakeet ONNX bundle on a background thread so the first dictation is fast.
    public func prewarm() async {
        guard let paths = await bundlePathsProvider(), paths.allFilesExist else {
            return
        }
        cancelIdleUnloadTimer()
        do {
            _ = try await runLocked { try self.ensureRecognizerLocked(for: paths) }
            scheduleIdleUnloadTimer()
        } catch {
            // Prewarm is best-effort; transcribe will surface real errors.
        }
    }

    public func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        try Task.checkCancellation()
        guard !audio.samples.isEmpty else {
            return TranscriptResult(
                text: "",
                language: context.languageHint,
                duration: 0,
                engineName: "parakeet-tdt-v3"
            )
        }

        guard let paths = await bundlePathsProvider(), paths.allFilesExist else {
            throw DictationError.transcriptionFailed(
                "NVIDIA Parakeet model files are missing. Download Parakeet TDT 0.6B v3 in Models & AI."
            )
        }

        cancelIdleUnloadTimer()
        let samples = audio.samples
        let sampleRate = Int32(audio.sampleRate)
        let decoded = try await runLocked {
            let box = try self.ensureRecognizerLocked(for: paths)
            return try Self.decodeLocked(box: box, samples: samples, sampleRate: sampleRate)
        }
        scheduleIdleUnloadTimer()

        return TranscriptResult(
            text: decoded.text,
            language: context.languageHint,
            duration: audio.duration,
            engineName: "parakeet-tdt-v3",
            segments: decoded.segments
        )
    }

    private func runLocked<T: Sendable>(
        _ body: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let lock = contextLock
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                lock.lock()
                defer { lock.unlock() }
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated func ensureRecognizerLocked(for paths: ParakeetBundlePaths) throws -> ParakeetRecognizerBox {
        if let existing = contextStorage.withLock({ state -> ParakeetRecognizerBox? in
            state.paths == paths ? state.box : nil
        }) {
            return existing
        }

        // Release any previous recognizer before loading a new one.
        contextStorage.withLock { state in
            state.box = nil
            state.paths = nil
        }

        let encoderCStr = strdup(paths.encoderURL.path)
        let decoderCStr = strdup(paths.decoderURL.path)
        let joinerCStr = strdup(paths.joinerURL.path)
        let tokensCStr = strdup(paths.tokensURL.path)
        let providerCStr = strdup("cpu")
        let modelTypeCStr = strdup("nemo_transducer")
        let decodingCStr = strdup("greedy_search")
        let cStrings: [UnsafeMutablePointer<CChar>?] = [
            encoderCStr, decoderCStr, joinerCStr, tokensCStr, providerCStr, modelTypeCStr, decodingCStr,
        ]
        defer { cStrings.forEach { free($0) } }

        let threads = Int32(min(max(2, ProcessInfo.processInfo.activeProcessorCount / 2), 4))

        var config = SherpaOnnxOfflineRecognizerConfig()
        config.feat_config.sample_rate = 16_000
        config.feat_config.feature_dim = 128
        config.model_config.transducer.encoder = UnsafePointer(encoderCStr)
        config.model_config.transducer.decoder = UnsafePointer(decoderCStr)
        config.model_config.transducer.joiner = UnsafePointer(joinerCStr)
        config.model_config.tokens = UnsafePointer(tokensCStr)
        config.model_config.num_threads = threads
        config.model_config.debug = 0
        config.model_config.provider = UnsafePointer(providerCStr)
        config.model_config.model_type = UnsafePointer(modelTypeCStr)
        config.decoding_method = UnsafePointer(decodingCStr)
        config.max_active_paths = 4

        guard let rawRec = SherpaOnnxCreateOfflineRecognizer(&config) else {
            throw DictationError.transcriptionFailed(
                "Failed to initialize NVIDIA Parakeet TDT v3 ONNX recognizer."
            )
        }

        let box = ParakeetRecognizerBox(recognizer: rawRec)
        contextStorage.withLock { state in
            state.box = box
            state.paths = paths
        }
        return box
    }

    private nonisolated static func decodeLocked(
        box: ParakeetRecognizerBox,
        samples: [Float],
        sampleRate: Int32
    ) throws -> DecodedParakeetResult {
        guard let stream = SherpaOnnxCreateOfflineStream(box.recognizer) else {
            throw DictationError.transcriptionFailed(
                "Failed to create sherpa-onnx stream for Parakeet."
            )
        }
        defer { SherpaOnnxDestroyOfflineStream(stream) }

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            SherpaOnnxAcceptWaveformOffline(stream, sampleRate, base, Int32(buf.count))
        }
        SherpaOnnxDecodeOfflineStream(box.recognizer, stream)

        guard let resultPtr = SherpaOnnxGetOfflineStreamResult(stream) else {
            return DecodedParakeetResult(text: "", segments: [])
        }
        defer { SherpaOnnxDestroyOfflineRecognizerResult(resultPtr) }

        let rawText = resultPtr.pointee.text.map { String(cString: $0) } ?? ""
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

        let segments = buildSegments(
            result: resultPtr.pointee,
            fallbackText: trimmed,
            audioDuration: Double(samples.count) / Double(max(1, sampleRate))
        )
        return DecodedParakeetResult(text: trimmed, segments: segments)
    }

    private nonisolated static func buildSegments(
        result: SherpaOnnxOfflineRecognizerResult,
        fallbackText: String,
        audioDuration: TimeInterval
    ) -> [TranscriptSegment] {
        guard !fallbackText.isEmpty else { return [] }
        let count = Int(result.count)
        guard count > 0, let timestamps = result.timestamps, let tokensArr = result.tokens_arr else {
            return [TranscriptSegment(startSeconds: 0, endSeconds: max(0.01, audioDuration), text: fallbackText)]
        }

        // Group subword tokens into clean sentence/phrase segments (~8s or sentence-ending punctuation).
        var segments: [TranscriptSegment] = []
        var curText = ""
        var curStart: TimeInterval = Double(timestamps[0])
        var lastEnd: TimeInterval = curStart

        for idx in 0..<count {
            let tok = tokensArr[idx].map { String(cString: $0) } ?? ""
            let ts = Double(timestamps[idx])
            let dur = result.durations.map { Double($0[idx]) } ?? 0.08
            let tokEnd = max(ts + max(0.02, dur), ts)

            if curText.isEmpty {
                curStart = ts
            }
            curText += tok
            lastEnd = tokEnd

            let trimmed = curText.trimmingCharacters(in: .whitespacesAndNewlines)
            let endsSentence = trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?")
            if (endsSentence && trimmed.count >= 16) || (lastEnd - curStart >= 8.0 && tok.hasPrefix(" ")) {
                if !trimmed.isEmpty {
                    segments.append(
                        TranscriptSegment(
                            startSeconds: curStart,
                            endSeconds: max(curStart + 0.05, lastEnd),
                            text: trimmed
                        )
                    )
                }
                curText = ""
            }
        }
        let remainder = curText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty {
            segments.append(
                TranscriptSegment(
                    startSeconds: curStart,
                    endSeconds: max(curStart + 0.05, lastEnd),
                    text: remainder
                )
            )
        }
        return segments.isEmpty
            ? [TranscriptSegment(startSeconds: 0, endSeconds: max(0.01, audioDuration), text: fallbackText)]
            : segments
    }

    private func cancelIdleUnloadTimer() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    private func scheduleIdleUnloadTimer() {
        guard idleUnloadInterval > 0 else { return }
        idleUnloadGeneration &+= 1
        let expectedGen = idleUnloadGeneration
        let delay = idleUnloadInterval
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdleGenerationMatches(expectedGen)
        }
    }

    private func unloadIfIdleGenerationMatches(_ generation: UInt64) {
        guard idleUnloadGeneration == generation else { return }
        unloadImmediately()
    }
}
