import Foundation
import os
import Testing
import SmoothSayCore

func makePhase3SpeechSamples(count: Int = 8_000) -> [Float] {
    [Float](repeating: 0.35, count: count)
}

func makeTempStorePaths() -> (directory: URL, databaseURL: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("smoothsay-p3-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("smoothsay.sqlite", isDirectory: false)
    return (directory, databaseURL)
}

func collectStatesUntilTerminal(from stream: AsyncStream<DictationState>) async -> [DictationState] {
    var collected: [DictationState] = []
    for await state in stream {
        collected.append(state)
        if case .done = state { break }
        if case .error = state { break }
    }
    return collected
}

@Suite("SQLite Dictionary and History Store")
struct DictionaryAndHistoryStoreTests {
    @Test("DictionaryEntry CRUD, persistence, and whisperInitialPrompt formatting")
    func testDictionaryCRUDAndWhisperInitialPrompt() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        #expect(try await store.listDictionaryEntries().isEmpty)
        #expect(try await store.whisperInitialPrompt() == nil)

        let entry1 = try #require(DictionaryEntry(term: "SmoothSay"))
        let entry2 = try #require(DictionaryEntry(term: "виспр", replacement: "whisper.cpp"))
        let entry3 = try #require(DictionaryEntry(term: "Swift 6"))

        try await store.addDictionaryEntry(entry1)
        try await store.addDictionaryEntry(entry2)
        try await store.addDictionaryEntry(entry3)

        let listed = try await store.listDictionaryEntries()
        #expect(listed == [entry1, entry2, entry3])

        let prompt = try #require(try await store.whisperInitialPrompt())
        #expect(prompt == "SmoothSay, whisper.cpp, Swift 6")

        try await store.deleteDictionaryEntry(id: entry2.id)
        let afterDelete = try await store.listDictionaryEntries()
        #expect(afterDelete == [entry1, entry3])

        let reopened = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        let persisted = try await reopened.listDictionaryEntries()
        #expect(persisted == [entry1, entry3])
    }

    @Test("DictationHistoryEntry append, newest-first ordering, retention cap, delete, and clear")
    func testHistoryOrderingCapDeleteAndClear() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL, maxHistoryEntries: 3)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let entries = [
            DictationHistoryEntry(createdAt: baseDate, rawText: "r1", finalText: "f1", usedAI: false, appName: "Notes"),
            DictationHistoryEntry(
                createdAt: baseDate.addingTimeInterval(10),
                rawText: "r2", finalText: "f2", usedAI: true, appName: "Xcode"
            ),
            DictationHistoryEntry(
                createdAt: baseDate.addingTimeInterval(20),
                rawText: "r3", finalText: "f3", usedAI: true, appName: "Telegram"
            ),
            DictationHistoryEntry(
                createdAt: baseDate.addingTimeInterval(30),
                rawText: "r4", finalText: "f4", usedAI: false, appName: "Slack"
            )
        ]

        for entry in entries {
            try await store.appendHistoryEntry(entry)
        }

        let listed = try await store.listHistoryEntries()
        #expect(listed.map(\.id) == [entries[3].id, entries[2].id, entries[1].id])
        #expect(listed.first?.usedAI == false)
        #expect(listed.first?.appName == "Slack")

        let limited = try await store.listHistoryEntries(limit: 2)
        #expect(limited.map(\.id) == [entries[3].id, entries[2].id])

        try await store.deleteHistoryEntry(id: entries[2].id)
        let afterDelete = try await store.listHistoryEntries()
        #expect(afterDelete.map(\.id) == [entries[3].id, entries[1].id])

        try await store.clearHistory()
        #expect(try await store.listHistoryEntries().isEmpty)
    }
}

@Suite("Phase 3 DictationState, AudioCapture Snapshot, and Auto Orchestrator")
struct Phase3OrchestratorAndStorageTests {
    @Test("DictationState includes livePreview on recording and treats awaitingReview as active")
    func testDictationStateLivePreviewAndAwaitingReview() {
        let recording = DictationState.recording(level: 0.4, livePreview: "Hello world")
        #expect(recording.isActive == true)

        let review = DictationState.awaitingReview(
            rawText: "raw",
            aiPreview: "polished",
            isAIPreparing: false
        )
        #expect(review.isActive == true)
    }

    @Test("AudioCapture.snapshotSamples returns non-destructive copy only while capturing")
    func testAudioCaptureSnapshotSamples() async throws {
        let audio = FakeAudioInputAdapter()
        let capture = AudioCapture(adapter: audio, minimumDuration: 0.3)

        #expect(await capture.snapshotSamples().isEmpty)

        _ = try await capture.startCapture()
        let chunk1: [Float] = [0.25, -0.25, 0.5, -0.5]
        let chunk2: [Float] = [Float](repeating: 0.3, count: 6_000)
        audio.emit(chunk1)
        audio.emit(chunk2)

        let snapshot = await capture.snapshotSamples()
        #expect(snapshot == chunk1 + chunk2)

        let buffer = try await capture.stopCapture()
        #expect(buffer.samples.count == chunk1.count + chunk2.count)
        #expect(await capture.snapshotSamples().isEmpty)
    }

    @Test("Orchestrator in autoAI mode polishes text, inserts result, and saves history")
    func testAutoAIModePolishesInsertsAndSavesHistory() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        let dictEntry = try #require(DictionaryEntry(term: "SmoothSay"))
        try await store.addDictionaryEntry(dictEntry)

        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, ctx in
            #expect(ctx.initialPrompt == "SmoothSay")
            return TranscriptResult(
                text: "ну привет smooth say",
                language: "ru",
                duration: buf.duration,
                engineName: "p"
            )
        }
        let injector = FakeTextInjector()
        let postProcessor = FakePostProcessor()
        postProcessor.setHandler { raw, ctx, dict in
            #expect(raw == "ну привет smooth say")
            #expect(ctx.category == .notes)
            #expect(dict == [dictEntry])
            return "Привет, SmoothSay!"
        }

        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: injector,
            postProcessor: postProcessor, mode: .autoAI, historyStore: store
        )

        let collector = Task { await collectStatesUntilTerminal(from: sut.stateStream) }
        await sut.handle(.holdStart); audio.emit(makePhase3SpeechSamples()); await sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.contains(.polishing))
        #expect(states.contains(.inserting))
        #expect(states.last == .done(preview: "Привет, SmoothSay!"))
        #expect(injector.insertedEntries.map(\.text) == ["Привет, SmoothSay!"])

        let history = try await store.listHistoryEntries()
        #expect(history.count == 1)
        #expect(history.first?.rawText == "ну привет smooth say")
        #expect(history.first?.finalText == "Привет, SmoothSay!")
        #expect(history.first?.usedAI == true)
    }

    @Test("Orchestrator in autoAI mode falls back to raw STT text when PostProcessor throws")
    func testAutoAIModeFallsBackToRawOnPostProcessorError() async throws {
        let paths = makeTempStorePaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }
        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)

        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, _ in
            TranscriptResult(text: "Raw transcript preserved", language: "en", duration: buf.duration, engineName: "p")
        }
        let injector = FakeTextInjector()
        let postProcessor = FakePostProcessor()
        postProcessor.setHandler { _, _, _ in
            throw DictationError.postProcessingFailed("llama helper crashed")
        }

        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: injector,
            postProcessor: postProcessor, mode: .autoAI, historyStore: store
        )

        let collector = Task { await collectStatesUntilTerminal(from: sut.stateStream) }
        await sut.handle(.holdStart); audio.emit(makePhase3SpeechSamples()); await sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.contains(.polishing))
        #expect(states.last == .done(preview: "Raw transcript preserved", aiFallbackUsed: true))
        #expect(injector.insertedEntries.map(\.text) == ["Raw transcript preserved"])

        let history = try await store.listHistoryEntries()
        #expect(history.count == 1)
        #expect(history.first?.usedAI == false)
    }

    @Test("Orchestrator emits livePreview updates during recording when livePreviewInterval is enabled")
    func testPeriodicLivePreviewDuringRecording() async {
        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        let previewGate = AsyncGate()
        primary.setHandler { buf, _ in
            await previewGate.open()
            return TranscriptResult(text: "Live partial", language: "en", duration: buf.duration, engineName: "p")
        }
        let injector = FakeTextInjector()
        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: injector, mode: .autoRaw, livePreviewInterval: 0.03
        )

        let sawLivePreview = AsyncGate()
        let collector = Task { () -> [DictationState] in
            var seen: [DictationState] = []
            for await state in sut.stateStream {
                seen.append(state)
                if case let .recording(_, livePreview) = state, !livePreview.isEmpty {
                    await sawLivePreview.open()
                }
                if case .done = state { break }
                if case .error = state { break }
            }
            return seen
        }

        await sut.handle(.holdStart)
        audio.emit(makePhase3SpeechSamples())
        await previewGate.wait()
        await sawLivePreview.wait()
        await sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.contains { state in
            if case let .recording(_, livePreview) = state {
                return livePreview == "Live partial"
            }
            return false
        })
        #expect(states.last == .done(preview: "Live partial"))
    }

    @Test("Orchestrator updateMode and updatePostProcessor take effect for subsequent runs")
    func testUpdateModeAndPostProcessor() async {
        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, _ in
            TranscriptResult(text: "raw input", language: "en", duration: buf.duration, engineName: "p")
        }
        let injector = FakeTextInjector()
        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: injector, mode: .autoRaw
        )

        let customProcessor = FakePostProcessor()
        customProcessor.setHandler { _, _, _ in "Updated AI output" }
        await sut.updatePostProcessor(customProcessor)
        await sut.updateMode(.autoAI)

        let collector = Task { await collectStatesUntilTerminal(from: sut.stateStream) }
        await sut.handle(.holdStart); audio.emit(makePhase3SpeechSamples()); await sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.last == .done(preview: "Updated AI output"))
        #expect(injector.insertedEntries.map(\.text) == ["Updated AI output"])
    }

    @Test("Orchestrator streams LiveCaptionAdapter partials, forwards samples, and stops on holdEnd and cancel")
    func testLiveCaptionAdapterStreamingAndLifecycle() async {
        let audio = FakeAudioInputAdapter()
        let primary = FakeSTTAdapter()
        primary.setHandler { buf, _ in
            TranscriptResult(text: "Final whisper text", language: "en", duration: buf.duration, engineName: "p")
        }
        let liveCaptions = FakeLiveCaptionAdapter()
        let sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, textInjector: FakeTextInjector(),
            contextProvider: { STTContext(languageHint: "en") },
            mode: .autoRaw, liveCaptionAdapter: liveCaptions
        )

        let startedRun1 = AsyncGate(), appendedRun1 = AsyncGate(), sawSecondPartial = AsyncGate()
        liveCaptions.setHooks(
            onStart: { Task { await startedRun1.open() } },
            onAppend: { Task { await appendedRun1.open() } }
        )
        let run1Collector = Task { () -> [DictationState] in
            var seen: [DictationState] = []
            for await state in sut.stateStream {
                seen.append(state)
                if case let .recording(_, preview) = state, preview == "Hello world" { await sawSecondPartial.open() }
                if case .done = state { break }
            }
            return seen
        }

        await sut.handle(.holdStart); await startedRun1.wait()
        let samples = makePhase3SpeechSamples()
        audio.emit(samples); await appendedRun1.wait()
        liveCaptions.emitPartial("Hello"); liveCaptions.emitPartial("Hello world")
        await sawSecondPartial.wait()
        await sut.handle(.holdEnd)

        let run1States = await run1Collector.value
        #expect(liveCaptions.startLanguageHints == ["en"])
        #expect(liveCaptions.appendedChunks.count == 1 && liveCaptions.appendedChunks.first?.0 == samples)
        #expect(liveCaptions.appendedChunks.first?.1 == 16_000 && liveCaptions.stopCount == 1)
        #expect(run1States.contains {
            if case let .recording(_, txt) = $0 { return txt == "Hello world" }
            return false
        })
        #expect(run1States.last == .done(preview: "Final whisper text"))

        let startedRun2 = AsyncGate()
        liveCaptions.setHooks(onStart: { Task { await startedRun2.open() } })
        await sut.handle(.holdStart); await startedRun2.wait()
        await sut.handle(.cancel)
        #expect(liveCaptions.stopCount == 2)
    }
}
