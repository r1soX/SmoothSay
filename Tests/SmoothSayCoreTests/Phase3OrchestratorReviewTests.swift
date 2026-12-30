import Foundation
import Testing
import SmoothSayCore

private struct ReviewHarness {
    let audio = FakeAudioInputAdapter()
    let primary = FakeSTTAdapter()
    let injector = FakeTextInjector()
    let postProcessor = FakePostProcessor()
    let sut: DictationOrchestrator

    init(historyStore: DictionaryAndHistoryStore? = nil) {
        self.sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary,
            textInjector: injector,
            postProcessor: postProcessor,
            mode: .askInHUD,
            historyStore: historyStore
        )
    }

    func startDictation(rawText: String = "raw spoken text") async {
        primary.setHandler { buf, _ in
            TranscriptResult(text: rawText, language: "en", duration: buf.duration, engineName: "p")
        }
        await sut.handle(.holdStart)
        audio.emit(makePhase3SpeechSamples())
        await sut.handle(.holdEnd)
    }
}

private func watchStates(
    from stream: AsyncStream<DictationState>,
    onState: @escaping @Sendable ([DictationState], DictationState) async -> Bool
) -> Task<[DictationState], Never> {
    Task {
        var seen: [DictationState] = []
        for await state in stream {
            seen.append(state)
            if await onState(seen, state) {
                break
            }
        }
        return seen
    }
}

@Suite("Phase 3 Orchestrator askInHUD Review Choice")
struct Phase3OrchestratorReviewTests {
    @Test("askInHUD mode enters awaitingReview, prepares AI preview, and chooseAI inserts polished text")
    func testAskInHUDChooseAI() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        let env = ReviewHarness(historyStore: store)

        let aiStarted = AsyncGate()
        let releaseAI = AsyncGate()
        env.postProcessor.setHandler { _, _, _ in
            await aiStarted.open()
            await releaseAI.wait()
            return "Polished AI text."
        }

        let awaitingGate = AsyncGate()
        let aiReadyGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { _, state in
            if case .awaitingReview(_, aiPreview: nil, isAIPreparing: true, aiUnavailableReason: nil) = state {
                await awaitingGate.open()
            }
            if case .awaitingReview(_, aiPreview: "Polished AI text.", isAIPreparing: false, _) = state {
                await aiReadyGate.open()
            }
            if case .done = state { return true }
            return false
        }

        await env.startDictation()
        await awaitingGate.wait()
        await aiStarted.wait()
        #expect(env.injector.insertedEntries.map(\.text) == ["raw spoken text"])

        await releaseAI.open()
        await aiReadyGate.wait()
        await env.sut.chooseAI()

        let states = await collector.value
        #expect(states.last == .done(preview: "Polished AI text."))
        #expect(env.injector.insertedEntries.map(\.text) == ["raw spoken text", "Polished AI text."])

        let history = try await store.listHistoryEntries()
        #expect(history.count == 1)
        #expect(history.first?.usedAI == true)
    }

    @Test("askInHUD mode chooseRaw inserts raw STT text immediately and records usedAI=false")
    func testAskInHUDChooseRaw() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        let env = ReviewHarness(historyStore: store)

        let slowAIStarted = AsyncGate()
        let slowAIRelease = AsyncGate()
        env.postProcessor.setHandler { _, _, _ in
            await slowAIStarted.open()
            await slowAIRelease.wait()
            return "Unused AI text"
        }

        let awaitingGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { _, state in
            if case .awaitingReview(_, aiPreview: nil, isAIPreparing: true, aiUnavailableReason: nil) = state {
                await awaitingGate.open()
            }
            if case .done = state { return true }
            return false
        }

        await env.startDictation()
        await awaitingGate.wait()
        await slowAIStarted.wait()

        await env.sut.chooseRaw()
        await slowAIRelease.open()

        let states = await collector.value
        #expect(states.last == .done(preview: "raw spoken text"))
        #expect(env.injector.insertedEntries.map(\.text) == ["raw spoken text"])

        let history = try await store.listHistoryEntries()
        #expect(history.count == 1)
        #expect(history.first?.usedAI == false)
    }

    @Test("askInHUD mode chooseAI while AI is still preparing awaits polish and inserts result")
    func testAskInHUDChooseAIWhilePreparing() async {
        let env = ReviewHarness()
        let aiStarted = AsyncGate()
        let releaseAI = AsyncGate()
        env.postProcessor.setHandler { _, _, _ in
            await aiStarted.open()
            await releaseAI.wait()
            return "Finished after click"
        }

        let awaitingGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { _, state in
            if case .awaitingReview = state {
                await awaitingGate.open()
            }
            if case .done = state { return true }
            return false
        }

        await env.startDictation()
        await awaitingGate.wait()
        await aiStarted.wait()

        let chooseTask = Task { await env.sut.chooseAI() }
        try? await Task.sleep(for: .milliseconds(20))
        await releaseAI.open()
        await chooseTask.value

        let states = await collector.value
        #expect(states.contains(.polishing))
        #expect(states.last == .done(preview: "Finished after click"))
        #expect(env.injector.insertedEntries.map(\.text) == ["raw spoken text", "Finished after click"])
    }

    @Test("askInHUD mode falls back to raw text on chooseAI when speculative AI failed")
    func testAskInHUDChooseAIFallsBackOnAIError() async {
        let env = ReviewHarness()
        env.postProcessor.setHandler { _, _, _ in
            throw DictationError.postProcessingFailed("timeout")
        }

        let readyGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { _, state in
            if case .awaitingReview("Raw fallback text", nil, false, "AI unavailable") = state {
                await readyGate.open()
            }
            if case .done = state { return true }
            return false
        }

        await env.startDictation(rawText: "Raw fallback text")
        await readyGate.wait()
        await env.sut.chooseAI()

        let states = await collector.value
        #expect(states.last == .done(preview: "Raw fallback text", aiFallbackUsed: true))
        #expect(env.injector.insertedEntries.map(\.text) == ["Raw fallback text"])
    }

    @Test("askInHUD mode marks AI disabled when postProcessor is nil")
    func testAskInHUDMarksAIDisabledWhenPostProcessorIsNil() async {
        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, _ in
            TranscriptResult(text: "Raw without AI", language: "en", duration: buf.duration, engineName: "p")
        }
        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: FakeTextInjector(), postProcessor: nil, mode: .askInHUD
        )

        let readyGate = AsyncGate()
        let collector = watchStates(from: sut.stateStream) { _, state in
            if case .awaitingReview("Raw without AI", nil, false, "AI is disabled") = state {
                await readyGate.open()
            }
            if case .done = state { return true }
            return false
        }

        await sut.handle(.holdStart); audio.emit(makePhase3SpeechSamples()); await sut.handle(.holdEnd)
        await readyGate.wait(); await sut.chooseRaw()

        let states = await collector.value
        #expect(states.last == .done(preview: "Raw without AI", aiFallbackUsed: false))
    }

    @Test("Cancelling during awaitingReview resets to idle without inserting or saving history")
    func testCancelDuringAwaitingReview() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        let env = ReviewHarness(historyStore: store)

        let aiRelease = AsyncGate()
        env.postProcessor.setHandler { _, _, _ in
            await aiRelease.wait()
            return "Should also be discarded"
        }

        let awaitingGate = AsyncGate()
        let idleGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { seen, state in
            if case .awaitingReview = state {
                await awaitingGate.open()
            }
            let sawReview = seen.contains { if case .awaitingReview = $0 { return true }; return false }
            if sawReview && state == .idle {
                await idleGate.open()
                return true
            }
            return false
        }

        await env.startDictation(rawText: "Should be discarded")
        await awaitingGate.wait()
        await env.sut.handle(.cancel)
        await idleGate.wait()
        await aiRelease.open()

        let states = await collector.value
        #expect(states.last == .idle)
        #expect(await env.sut.currentState == .idle)
        #expect(env.injector.insertedEntries.map(\.text) == ["Should be discarded"])
        #expect(try await store.listHistoryEntries().isEmpty)
    }
}

@Suite("Phase 3 Orchestrator Reentrancy Regression Tests")
struct Phase3OrchestratorReentrancyTests {
    @Test("chooseAI during suspended dictionary resolution still awaits speculative AI")
    func testChooseAIDuringDictionarySuspension() async {
        let dictEntered = AsyncGate()
        let dictRelease = AsyncGate()
        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, _ in
            TranscriptResult(text: "raw text", language: "en", duration: buf.duration, engineName: "p")
        }
        let injector = FakeTextInjector()
        let postProcessor = FakePostProcessor()
        postProcessor.setHandler { _, _, dict in
            #expect(dict.map(\.term) == ["SmoothSay"])
            return "Polished with dictionary"
        }

        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary,
            textInjector: injector,
            postProcessor: postProcessor,
            mode: .askInHUD,
            dictionaryProvider: {
                await dictEntered.open()
                await dictRelease.wait()
                return DictionaryEntry(term: "SmoothSay").map { [$0] } ?? []
            }
        )

        let awaitingGate = AsyncGate()
        let collector = watchStates(from: sut.stateStream) { _, state in
            if case .awaitingReview = state { await awaitingGate.open() }
            if case .done = state { return true }
            return false
        }

        await sut.handle(.holdStart); audio.emit(makePhase3SpeechSamples()); await sut.handle(.holdEnd)
        await awaitingGate.wait()
        await dictEntered.wait()

        let chooseTask = Task { await sut.chooseAI() }
        try? await Task.sleep(for: .milliseconds(20))
        await dictRelease.open()
        await chooseTask.value

        let states = await collector.value
        #expect(states.last == .done(preview: "Polished with dictionary"))
        #expect(injector.insertedEntries.map(\.text) == ["raw text", "Polished with dictionary"])
    }

    @Test("cancel during chooseAI cancels in-flight speculative AI task immediately")
    func testCancelDuringChooseAICancelsSpeculativeTask() async {
        let env = ReviewHarness()
        let aiStarted = AsyncGate()
        let aiCancelled = AsyncGate()
        env.postProcessor.setHandler { _, _, _ in
            await aiStarted.open()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
            }
            await aiCancelled.open()
            throw CancellationError()
        }

        let awaitingGate = AsyncGate()
        let polishingGate = AsyncGate()
        let collector = watchStates(from: env.sut.stateStream) { _, state in
            if case .awaitingReview = state { await awaitingGate.open() }
            if case .polishing = state { await polishingGate.open() }
            if case .idle = state { return true }
            return false
        }

        await env.startDictation()
        await awaitingGate.wait()
        await aiStarted.wait()

        let chooseTask = Task { await env.sut.chooseAI() }
        await polishingGate.wait()
        await env.sut.handle(.cancel)
        await aiCancelled.wait()
        await chooseTask.value

        _ = await collector.value
        #expect(await env.sut.currentState == .idle)
        #expect(env.injector.insertedEntries.map(\.text) == ["raw spoken text"])
    }

    @Test("duplicate holdEnd during stopCapture and STT context resolution stops audio only once")
    func testDuplicateHoldEndStopsAudioOnlyOnce() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        try await store.addDictionaryEntry(term: "SmoothSay")

        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        let injector = FakeTextInjector()
        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary,
            textInjector: injector,
            mode: .autoRaw,
            historyStore: store
        )

        let collector = Task { await collectStatesUntilTerminal(from: sut.stateStream) }
        await sut.handle(.holdStart)
        audio.emit(makePhase3SpeechSamples())

        async let firstStop: Void = sut.handle(.holdEnd)
        async let secondStop: Void = sut.handle(.holdEnd)
        _ = await (firstStop, secondStop)

        let states = await collector.value
        #expect(audio.stopCount == 1)
        #expect(states.last == .done(preview: "Default"))
    }
}
