import Foundation

/// Lifecycle-managed local STT engine supporting prewarming and deterministic memory unloading.
public protocol LocalManagedSTTEngine: STTEngineAdapter {
    func prewarm() async
    func unload() async
    nonisolated func unloadImmediately()
}

extension WhisperCppAdapter: LocalManagedSTTEngine {}
extension TinyASRAdapter: LocalManagedSTTEngine {}
extension ParakeetAdapter: LocalManagedSTTEngine {}

/// Routes local transcription and lifecycle calls between ``WhisperCppAdapter``, ``TinyASRAdapter``,
/// and ``ParakeetAdapter``, automatically unloading the inactive engine whenever the user switches models
/// so multiple large models never share RAM.
public actor LocalSTTRouter: LocalManagedSTTEngine {
    private let whisper: any LocalManagedSTTEngine
    private let tinyASR: any LocalManagedSTTEngine
    private let parakeet: (any LocalManagedSTTEngine)?
    private let activeEngineProvider: @Sendable () async -> STTEngineKind
    private var lastActiveKind: STTEngineKind?

    public init(
        whisper: any LocalManagedSTTEngine,
        tinyASR: any LocalManagedSTTEngine,
        parakeet: (any LocalManagedSTTEngine)? = nil,
        activeEngineProvider: @escaping @Sendable () async -> STTEngineKind
    ) {
        self.whisper = whisper
        self.tinyASR = tinyASR
        self.parakeet = parakeet
        self.activeEngineProvider = activeEngineProvider
    }

    public func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        let kind = await resolveAndSwitchActiveEngine()
        return try await engine(for: kind).transcribe(audio, context: context)
    }

    public func prewarm() async {
        let kind = await resolveAndSwitchActiveEngine()
        await engine(for: kind).prewarm()
    }

    public func unload() async {
        lastActiveKind = nil
        await whisper.unload()
        await tinyASR.unload()
        await parakeet?.unload()
    }

    public nonisolated func unloadImmediately() {
        whisper.unloadImmediately()
        tinyASR.unloadImmediately()
        parakeet?.unloadImmediately()
    }

    private func resolveAndSwitchActiveEngine() async -> STTEngineKind {
        let nextKind = await activeEngineProvider()
        if let previous = lastActiveKind, previous != nextKind {
            await engine(for: previous).unload()
        }
        lastActiveKind = nextKind
        return nextKind
    }

    private func engine(for kind: STTEngineKind) -> any LocalManagedSTTEngine {
        switch kind {
        case .whisper:
            return whisper
        case .tinyASR:
            return tinyASR
        case .parakeet:
            return parakeet ?? whisper
        }
    }
}
