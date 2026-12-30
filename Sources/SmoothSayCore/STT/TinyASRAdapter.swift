import Dispatch
import Foundation
import os
import tinyasr

/// On-disk file paths required to load a TinyASR model bundle (`en-ru-uk.tzf`, `silero_vad.onnx`, `tinylid.bin`).
public struct TinyASRBundlePaths: Sendable, Equatable {
    public let asrURL: URL
    public let vadURL: URL
    public let lidURL: URL

    public init(asrURL: URL, vadURL: URL, lidURL: URL) {
        self.asrURL = asrURL
        self.vadURL = vadURL
        self.lidURL = lidURL
    }

    /// Resolves standard TinyASR EN/RU/UK filenames inside `bundleDirectory`.
    public static func enRuUk(in bundleDirectory: URL) -> TinyASRBundlePaths {
        TinyASRBundlePaths(
            asrURL: bundleDirectory.appendingPathComponent("en-ru-uk.tzf", isDirectory: false),
            vadURL: bundleDirectory.appendingPathComponent("silero_vad.onnx", isDirectory: false),
            lidURL: bundleDirectory.appendingPathComponent("tinylid.bin", isDirectory: false)
        )
    }

    var allFilesExist: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: asrURL.path)
            && fm.fileExists(atPath: vadURL.path)
            && fm.fileExists(atPath: lidURL.path)
    }
}

private struct SendableRawPointer: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer?
}

private let tinyASRGCDParallelFor: @convention(c) (
    UnsafeMutableRawPointer?,
    Int,
    tinyasr_task?,
    UnsafeMutableRawPointer?
) -> Void = { _, count, task, ctx in
    guard let task, count > 0 else { return }
    let boxed = SendableRawPointer(pointer: ctx)
    DispatchQueue.concurrentPerform(iterations: count) { index in
        task(boxed.pointer, index)
    }
}

private struct DecodedTinyASRResult: Sendable {
    let text: String
    let lang: String
    let segments: [TranscriptSegment]
}

private final class TinyASRContextBox: @unchecked Sendable {
    let asrModels: OpaquePointer
    let lidModel: OpaquePointer?
    let supportedLanguages: [String]

    init(asrModels: OpaquePointer, lidModel: OpaquePointer?, supportedLanguages: [String]) {
        self.asrModels = asrModels
        self.lidModel = lidModel
        self.supportedLanguages = supportedLanguages
    }

    deinit {
        if let lidModel { tinylid_free(lidModel) }
        tinyasr_free(asrModels)
    }
}

/// Ultra-fast local Apple Silicon CPU STT engine backed by Telegram's Apache-2.0 `tinyasr` INT4 Zipformer.
public actor TinyASRAdapter: STTEngineAdapter {
    public static let leadingSilenceDuration: TimeInterval = 0.15

    private let bundlePathsProvider: @Sendable () async -> TinyASRBundlePaths?
    private let idleUnloadInterval: TimeInterval
    private let contextLock = NSLock()
    private let contextStorage = OSAllocatedUnfairLock<(box: TinyASRContextBox?, paths: TinyASRBundlePaths?)>(
        initialState: (nil, nil)
    )

    private var idleUnloadTask: Task<Void, Never>?
    private var idleUnloadGeneration: UInt64 = 0

    public init(
        bundlePathsProvider: @escaping @Sendable () async -> TinyASRBundlePaths?,
        idleUnloadInterval: TimeInterval = 300
    ) {
        self.bundlePathsProvider = bundlePathsProvider
        self.idleUnloadInterval = idleUnloadInterval.isFinite ? max(0, idleUnloadInterval) : 300
    }

    deinit {
        idleUnloadTask?.cancel()
        unloadImmediately()
    }

    /// Synchronously frees native TinyASR and TinyLID C contexts before process exit.
    public nonisolated func unloadImmediately() {
        contextLock.lock()
        defer { contextLock.unlock() }
        contextStorage.withLock { state in
            state.box = nil
            state.paths = nil
        }
    }

    /// Unloads loaded TinyASR models from system RAM immediately.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        unloadImmediately()
    }

    /// Pre-loads the TinyASR bundle on a background thread so the first dictation has near-zero cold latency.
    public func prewarm() async {
        guard let paths = await bundlePathsProvider(), paths.allFilesExist else {
            return
        }
        cancelIdleUnloadTimer()
        do {
            _ = try await runLocked { try self.ensureContextLocked(for: paths) }
            scheduleIdleUnloadTimer()
        } catch {
            // Prewarm is best-effort; transcribe will surface real errors.
        }
    }

    public func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        try Task.checkCancellation()
        guard !audio.samples.isEmpty else {
            return TranscriptResult(text: "", language: context.languageHint, duration: 0, engineName: "tinyasr")
        }

        guard let paths = await bundlePathsProvider(), paths.allFilesExist else {
            throw DictationError.transcriptionFailed(
                "TinyASR model bundle is missing. Download it in Models & AI first."
            )
        }

        cancelIdleUnloadTimer()
        let pcm = Self.prependLeadingSilence(to: audio.samples, sampleRate: Double(audio.sampleRate))
        let prompt = context.initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = context.languageHint
        let includeTimestamps = context.includeTimestamps

        let extracted = try await runLocked { () -> DecodedTinyASRResult in
            try Task.checkCancellation()
            let box = try self.ensureContextLocked(for: paths)
            let lang = Self.pickLanguage(hint: hint, box: box, pcm: pcm)
            return try Self.decodeFile(
                box: box,
                pcm: pcm,
                language: lang,
                contextPrompt: (prompt?.isEmpty == false) ? prompt : nil,
                includeTimestamps: includeTimestamps
            )
        }

        scheduleIdleUnloadTimer()
        return TranscriptResult(
            text: extracted.text,
            language: extracted.lang,
            duration: audio.duration,
            engineName: "tinyasr",
            segments: extracted.segments
        )
    }

    /// Matches an explicit user language hint (e.g. `"ru"`, `"EN"`, `"ru-RU"`) against the model's supported list.
    public static func resolveExplicitLanguage(hint: String?, supported: [String]) -> String? {
        guard let raw = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if let exact = supported.first(where: { $0.lowercased() == lower }) {
            return exact
        }
        let base = lower.split(separator: "-").first.map(String.init) ?? lower
        return supported.first(where: { $0.lowercased() == base })
    }

    /// Prepends 150 ms of silence so Silero VAD does not clip sharp-onset first words.
    public static func prependLeadingSilence(to samples: [Float], sampleRate: Double) -> [Float] {
        let padCount = max(0, Int((sampleRate * leadingSilenceDuration).rounded()))
        guard padCount > 0 else { return samples }
        var padded = [Float](repeating: 0, count: padCount + samples.count)
        padded.replaceSubrange(padCount..<padded.count, with: samples)
        return padded
    }
}

private extension TinyASRAdapter {
    func cancelIdleUnloadTimer() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    func scheduleIdleUnloadTimer() {
        guard idleUnloadInterval > 0 else { return }
        idleUnloadGeneration &+= 1
        let expectedGen = idleUnloadGeneration
        let delay = idleUnloadInterval
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            await self.unloadIfIdleGenerationMatches(expectedGen)
        }
    }

    func unloadIfIdleGenerationMatches(_ generation: UInt64) {
        guard generation == idleUnloadGeneration else { return }
        idleUnloadTask = nil
        unloadImmediately()
    }

    nonisolated func runLocked<T: Sendable>(
        _ body: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.contextLock.lock()
                defer { self.contextLock.unlock() }
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    nonisolated func ensureContextLocked(for paths: TinyASRBundlePaths) throws -> TinyASRContextBox {
        if let existing = contextStorage.withLock({ state in state.paths == paths ? state.box : nil }) {
            return existing
        }

        let threads = Self.performanceCoreCount()
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let asrPtr = tinyasr_load_file(paths.asrURL.path, paths.vadURL.path, &errBuf, errBuf.count) else {
            let reason = Self.cBufferToString(errBuf)
            throw DictationError.transcriptionFailed("TinyASR failed to load model: \(reason)")
        }
        tinyasr_set_parallel_for(asrPtr, tinyASRGCDParallelFor, nil, threads)

        let langCount = tinyasr_lang_count(asrPtr)
        let langs: [String] = (0..<langCount).compactMap { index in
            tinyasr_lang(asrPtr, index).map { String(cString: $0) }
        }

        let lidPtr = Self.loadTinyLID(lidURL: paths.lidURL, vadURL: paths.vadURL, threads: threads)
        let box = TinyASRContextBox(asrModels: asrPtr, lidModel: lidPtr, supportedLanguages: langs)
        contextStorage.withLock { state in
            state.box = box
            state.paths = paths
        }
        return box
    }

    static func loadTinyLID(lidURL: URL, vadURL: URL, threads: UInt32) -> OpaquePointer? {
        guard let lidData = try? Data(contentsOf: lidURL),
              let vadData = try? Data(contentsOf: vadURL) else {
            return nil
        }
        let lidPtr: OpaquePointer? = lidData.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, lidData.count)
        }
        guard let lidPtr else { return nil }
        vadData.withUnsafeBytes { raw in
            if let base = raw.bindMemory(to: UInt8.self).baseAddress {
                _ = tinylid_set_vad(lidPtr, base, vadData.count)
            }
        }
        tinylid_set_parallel_for(lidPtr, tinyASRGCDParallelFor, nil, threads)
        return lidPtr
    }

    static func pickLanguage(hint: String?, box: TinyASRContextBox, pcm: [Float]) -> String {
        if let explicit = resolveExplicitLanguage(hint: hint, supported: box.supportedLanguages) {
            return explicit
        }
        let candidates = box.supportedLanguages.joined(separator: ",")
        if let lid = box.lidModel, !candidates.isEmpty {
            var langBuf = [CChar](repeating: 0, count: 32)
            var prob: Float = 0
            let status = pcm.withUnsafeBufferPointer { buf in
                tinylid_detect(lid, buf.baseAddress, buf.count, candidates, &langBuf, langBuf.count, &prob)
            }
            if status == 1 {
                let detected = Self.cBufferToString(langBuf)
                if !detected.isEmpty { return detected }
            }
        }
        return box.supportedLanguages.first ?? "en"
    }

    static func decodeFile(
        box: TinyASRContextBox,
        pcm: [Float],
        language: String,
        contextPrompt: String?,
        includeTimestamps: Bool
    ) throws -> DecodedTinyASRResult {
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let fileHandle = tinyasr_file_new(box.asrModels, language, 0, &errBuf, errBuf.count) else {
            let reason = Self.cBufferToString(errBuf)
            throw DictationError.transcriptionFailed("TinyASR session creation failed: \(reason)")
        }
        defer { tinyasr_file_free(fileHandle) }

        if let contextPrompt {
            tinyasr_file_set_context(fileHandle, contextPrompt, nil, nil, 1.5)
        }

        pcm.withUnsafeBufferPointer { buf in
            tinyasr_file_push(fileHandle, buf.baseAddress, buf.count)
        }
        tinyasr_file_finish(fileHandle)

        var allWords: [TinyASRWord] = []
        while let piecePtr = tinyasr_file_next(fileHandle) {
            let json = String(cString: piecePtr)
            allWords.append(contentsOf: TinyASRTranscriptParser.parseWords(
                from: json,
                timestampOffset: leadingSilenceDuration
            ))
        }

        let text = TinyASRTranscriptParser.joinText(from: allWords)
        let segments = includeTimestamps ? TinyASRTranscriptParser.buildSegments(from: allWords) : []
        return DecodedTinyASRResult(text: text, lang: language, segments: segments)
    }

    static func cBufferToString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    static func performanceCoreCount() -> UInt32 {
        var cores: Int32 = 4
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 {
            return UInt32(cores)
        }
        return 4
    }
}
