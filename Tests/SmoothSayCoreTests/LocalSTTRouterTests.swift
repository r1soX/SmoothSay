import Foundation
import os
import SmoothSayCore
import Testing

private final class MockManagedSTTEngine: LocalManagedSTTEngine, @unchecked Sendable {
    struct Stats: Sendable {
        var transcribeCount = 0
        var prewarmCount = 0
        var unloadCount = 0
        var unloadImmediatelyCount = 0
    }

    let name: String
    private let state = OSAllocatedUnfairLock(initialState: Stats())

    init(name: String) {
        self.name = name
    }

    var stats: Stats { state.withLock { $0 } }

    func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        state.withLock { $0.transcribeCount += 1 }
        return TranscriptResult(
            text: "from-\(name)",
            language: context.languageHint,
            duration: audio.duration,
            engineName: name
        )
    }

    func prewarm() async {
        state.withLock { $0.prewarmCount += 1 }
    }

    func unload() async {
        state.withLock { $0.unloadCount += 1 }
    }

    nonisolated func unloadImmediately() {
        state.withLock { $0.unloadImmediatelyCount += 1 }
    }
}

@Suite("LocalSTTRouter")
struct LocalSTTRouterTests {
    @Test("Routes transcribe and prewarm to the active engine and unloads inactive engine on switch")
    func testRoutesAndUnloadsInactiveEngineOnSwitch() async throws {
        let whisper = MockManagedSTTEngine(name: "whisper")
        let tinyASR = MockManagedSTTEngine(name: "tinyasr")
        let activeKind = OSAllocatedUnfairLock(initialState: STTEngineKind.whisper)

        let router = LocalSTTRouter(
            whisper: whisper,
            tinyASR: tinyASR,
            activeEngineProvider: { activeKind.withLock { $0 } }
        )

        let audio = AudioBuffer(samples: [0.1, 0.2], sampleRate: 16_000)

        let first = try await router.transcribe(audio, context: STTContext())
        #expect(first.engineName == "whisper")
        #expect(whisper.stats.transcribeCount == 1)
        #expect(tinyASR.stats.transcribeCount == 0)

        activeKind.withLock { $0 = .tinyASR }
        let second = try await router.transcribe(audio, context: STTContext())
        #expect(second.engineName == "tinyasr")
        #expect(tinyASR.stats.transcribeCount == 1)
        #expect(whisper.stats.unloadCount == 1)

        await router.prewarm()
        #expect(tinyASR.stats.prewarmCount == 1)
        #expect(whisper.stats.prewarmCount == 0)
    }

    @Test("unload and unloadImmediately release both underlying engines")
    func testUnloadReleasesBothEngines() async {
        let whisper = MockManagedSTTEngine(name: "whisper")
        let tinyASR = MockManagedSTTEngine(name: "tinyasr")
        let router = LocalSTTRouter(
            whisper: whisper,
            tinyASR: tinyASR,
            activeEngineProvider: { .whisper }
        )

        await router.unload()
        #expect(whisper.stats.unloadCount == 1)
        #expect(tinyASR.stats.unloadCount == 1)

        router.unloadImmediately()
        #expect(whisper.stats.unloadImmediatelyCount == 1)
        #expect(tinyASR.stats.unloadImmediatelyCount == 1)
    }
}
