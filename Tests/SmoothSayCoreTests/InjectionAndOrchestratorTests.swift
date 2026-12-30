import AppKit
import Foundation
import os
import Testing
import SmoothSayCore

private func makeSpeechSamples() -> [Float] { [Float](repeating: 0.35, count: 8_000) }
private func collectUntilTerminal(from stream: AsyncStream<DictationState>) async -> [DictationState] {
    var collected: [DictationState] = []
    for await state in stream {
        collected.append(state)
        if case .done = state { break }
        if case .error = state { break }
    }
    return collected
}

@Suite("Pasteboard & TextInjector")
struct TextInjectorTests {
    @Test("SystemTextInjector snapshots and restores multi-UTI pasteboard items verbatim")
    func testMultiUTISnapshotAndRestore() async throws {
        let initialItems = [
            PasteboardItemData(types: [
                NSPasteboard.PasteboardType.png.rawValue: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
                NSPasteboard.PasteboardType.rtf.rawValue: Data("{\\rtf1\\ansi Hello}".utf8),
                NSPasteboard.PasteboardType.string.rawValue: Data("Original clipboard".utf8)
            ]),
            PasteboardItemData(types: [NSPasteboard.PasteboardType.fileURL.rawValue: Data("file:///tmp/a.txt".utf8)])
        ]
        let pasteboard = FakePasteboardAdapter(initialItems: initialItems, initialChangeCount: 42)
        let keyPoster = FakeKeyPoster()
        let axInserter = FakeDirectAXInserter()
        let injector = SystemTextInjector(
            pasteboard: pasteboard, keyPoster: keyPoster, axInserter: axInserter, restoreDelay: .milliseconds(5)
        )
        try await injector.insert(
            "Dictated phrase", into: AppContext(bundleIdentifier: "com.microsoft.vscode", appName: "VS Code")
        )
        #expect(axInserter.calls.isEmpty); #expect(pasteboard.writeCalls == ["Dictated phrase"])
        #expect(keyPoster.postCount == 1); #expect(pasteboard.restoreCalls.count == 1)
        #expect(pasteboard.currentItems == initialItems)
    }

    @Test("SystemTextInjector skips pasteboard restore when external changeCount changes during delay")
    func testExternalChangeCountBumpSkipsRestore() async throws {
        let originalItems = [PasteboardItemData(types: [
            NSPasteboard.PasteboardType.png.rawValue: Data([1, 2, 3, 4]),
            NSPasteboard.PasteboardType.string.rawValue: Data("Before".utf8)
        ])]
        let pasteboard = FakePasteboardAdapter(initialItems: originalItems, initialChangeCount: 10)
        let keyPoster = FakeKeyPoster(); let postGate = AsyncGate()
        keyPoster.setOnPost { Task { await postGate.open() } }
        let injector = SystemTextInjector(
            pasteboard: pasteboard, keyPoster: keyPoster,
            axInserter: FakeDirectAXInserter(), restoreDelay: .milliseconds(40)
        )
        let insertTask = Task {
            try await injector.insert(
                "Dictated phrase", into: AppContext(bundleIdentifier: "com.apple.terminal", appName: "Terminal")
            )
        }
        await postGate.wait(); pasteboard.simulateExternalCopy("Copied by another app"); try await insertTask.value
        #expect(keyPoster.postCount == 1); #expect(pasteboard.restoreCalls.isEmpty)
        #expect(pasteboard.currentItems == [
            PasteboardItemData(types: [NSPasteboard.PasteboardType.string.rawValue: Data("Copied by another app".utf8)])
        ])
    }

    @Test("SystemPasteboardAdapter builds transient/concealed items and round-trips multi-UTI items")
    func testSystemPasteboardAdapterMultiUTIAndTransientMarkers() {
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02]); let rtfData = Data("{\\rtf1\\ansi Rich}".utf8)
        let textData = Data("Plain".utf8); let fileData = Data("file:///tmp/notes.md".utf8)
        let item1 = NSPasteboardItem()
        item1.setData(pngData, forType: .png); item1.setData(rtfData, forType: .rtf)
        item1.setData(textData, forType: .string)
        let item2 = NSPasteboardItem(); item2.setData(fileData, forType: .fileURL)

        let captured = SystemPasteboardAdapter.captureItems(from: [item1, item2])
        #expect(captured.count == 2)
        #expect(captured[0].types[NSPasteboard.PasteboardType.png.rawValue] == pngData)
        #expect(captured[0].types[NSPasteboard.PasteboardType.rtf.rawValue] == rtfData)
        #expect(captured[0].types[NSPasteboard.PasteboardType.string.rawValue] == textData)
        #expect(captured[1].types[NSPasteboard.PasteboardType.fileURL.rawValue] == fileData)

        let transientItem = SystemPasteboardAdapter.makeTransientItem(for: "Transient Secret")
        let transientTypes = Set(transientItem.types.map(\.rawValue))
        #expect(transientTypes.contains(NSPasteboard.PasteboardType.string.rawValue))
        #expect(transientTypes.contains(SystemPasteboardAdapter.transientTypeIdentifier))
        #expect(transientTypes.contains(SystemPasteboardAdapter.concealedTypeIdentifier))
        #expect(transientItem.string(forType: .string) == "Transient Secret")

        let materialized = SystemPasteboardAdapter.makePasteboardItems(
            from: PasteboardSnapshot(items: captured, changeCount: 99)
        )
        #expect(SystemPasteboardAdapter.captureItems(from: materialized) == captured)
    }

    @Test("SystemTextInjector uses direct AX on native apps, adaptive delay, and restores on KeyPoster error")
    func testDirectAXAdaptiveDelayAndErrorRollback() async throws {
        let pasteboard = FakePasteboardAdapter(initialItems: [
            PasteboardItemData(types: [NSPasteboard.PasteboardType.string.rawValue: Data("Keep".utf8)])
        ])
        let keyPoster = FakeKeyPoster(); let axInserter = FakeDirectAXInserter()
        axInserter.setShouldSucceed(true)
        let injector = SystemTextInjector(
            pasteboard: pasteboard, keyPoster: keyPoster, axInserter: axInserter, restoreDelay: .milliseconds(5)
        )
        let notes = AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes")
        try await injector.insert("Native AX text", into: notes)
        #expect(axInserter.calls.count == 1); #expect(pasteboard.writeCalls.isEmpty)

        let chrome = AppContext(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome")
        try await injector.insert("Browser text", into: chrome)
        #expect(axInserter.calls.count == 1); #expect(pasteboard.writeCalls == ["Browser text"])
        #expect(keyPoster.postCount == 1)
        #expect(SystemTextInjector.adaptiveRestoreDelay(for: notes) == .milliseconds(100))
        #expect(SystemTextInjector.adaptiveRestoreDelay(for: chrome) == .milliseconds(200))

        axInserter.setShouldSucceed(false); keyPoster.setOnPost { throw DictationError.accessibilityPermissionDenied }
        await #expect(throws: DictationError.accessibilityPermissionDenied) {
            try await injector.insert("Should rollback", into: notes)
        }
        #expect(pasteboard.restoreCalls.count == 2)
    }

    @Test("Cancelling during paste delay defers restore until after delay elapses")
    func testCancelDuringPasteDelayDefersRestore() async {
        let initialItems = [PasteboardItemData(types: [
            NSPasteboard.PasteboardType.string.rawValue: Data("Original".utf8)
        ])]
        let pasteboard = FakePasteboardAdapter(initialItems: initialItems, initialChangeCount: 5)
        let keyPoster = FakeKeyPoster(); let postGate = AsyncGate(); let restoreGate = AsyncGate()
        keyPoster.setOnPost { Task { await postGate.open() } }
        pasteboard.setOnRestore { Task { await restoreGate.open() } }
        let injector = SystemTextInjector(
            pasteboard: pasteboard, keyPoster: keyPoster,
            axInserter: FakeDirectAXInserter(), restoreDelay: .milliseconds(350)
        )
        let insertTask = Task {
            try await injector.insert(
                "Transient", into: AppContext(bundleIdentifier: "com.google.Chrome", appName: "Chrome")
            )
        }
        await postGate.wait(); insertTask.cancel()
        do {
            try await insertTask.value; Issue.record("Expected CancellationError")
        } catch is CancellationError {} catch { Issue.record("Unexpected error: \(error)") }

        #expect(pasteboard.restoreCalls.isEmpty); #expect(pasteboard.currentItems != initialItems)
        await restoreGate.wait()
        #expect(pasteboard.restoreCalls.count == 1); #expect(pasteboard.currentItems == initialItems)
    }
}

private struct OrchestratorHarness {
    let audio = FakeAudioInputAdapter(); let primary = FakeSTTAdapter(); let injector = FakeTextInjector()
    let sut: DictationOrchestrator
    init(fallback: FakeSTTAdapter? = nil) {
        self.sut = DictationOrchestrator(
            audioCapture: AudioCapture(adapter: audio, minimumDuration: 0.3),
            primarySTT: primary, fallbackSTT: fallback, textInjector: injector
        )
    }
}

@Suite("DictationOrchestrator Pipeline")
struct DictationOrchestratorTests {
    @Test("Happy path flows through recording, transcribing, inserting, done and inserts exact text")
    func testHappyPathPipeline() async {
        let env = OrchestratorHarness()
        env.primary.setHandler { buf, ctx in
            #expect(ctx.languageHint == "ru")
            #expect(ctx.initialPrompt == "SmoothSay, Swift")
            return TranscriptResult(text: "Hello SmoothSay", language: "en", duration: buf.duration, engineName: "p")
        }
        let expectedApp = AppContext(bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode")
        env.injector.setActiveContext(expectedApp)
        await env.sut.updateContextProvider { STTContext(languageHint: "ru", initialPrompt: "SmoothSay, Swift") }

        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        await env.sut.handle(.holdStart); env.audio.emit(makeSpeechSamples()); await env.sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.contains(.recording(level: 0))); #expect(states.contains(.transcribing))
        #expect(states.contains(.inserting)); #expect(states.last == .done(preview: "Hello SmoothSay"))
        #expect(env.injector.insertedEntries.first?.text == "Hello SmoothSay")
        #expect(env.injector.insertedEntries.first?.context == expectedApp)
    }

    @Test("Fallback STT succeeds and inserts text when primary STT fails")
    func testFallbackSTTOnPrimaryFailure() async {
        let fallback = FakeSTTAdapter()
        fallback.setHandler { buf, _ in
            TranscriptResult(text: "Recovered via Groq", language: "en", duration: buf.duration, engineName: "fb")
        }
        let env = OrchestratorHarness(fallback: fallback)
        env.primary.setHandler { _, _ in throw DictationError.transcriptionFailed("Local whisper failed") }

        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        await env.sut.handle(.holdStart); env.audio.emit(makeSpeechSamples()); await env.sut.handle(.holdEnd)

        let states = await collector.value
        #expect(states.last == .done(preview: "Recovered via Groq"))
        #expect(env.primary.calls.count == 1); #expect(fallback.calls.count == 1)
        #expect(env.injector.insertedEntries.map(\.text) == ["Recovered via Groq"])
    }

    @Test("Cancelling during recording discards audio and allows clean subsequent recording")
    func testCancelDuringRecording() async {
        let env = OrchestratorHarness()
        env.primary.setHandler { buf, _ in
            TranscriptResult(text: "Second attempt", language: "en", duration: buf.duration, engineName: "fake")
        }
        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        await env.sut.handle(.holdStart); env.audio.emit(makeSpeechSamples()); await env.sut.handle(.cancel)
        #expect(env.audio.stopCount == 1); #expect(env.primary.calls.isEmpty)

        await env.sut.handle(.doubleTapToggle); env.audio.emit(makeSpeechSamples())
        await env.sut.handle(.doubleTapToggle)
        let states = await collector.value
        #expect(states.contains(.idle)); #expect(states.last == .done(preview: "Second attempt"))
        #expect(env.injector.insertedEntries.map(\.text) == ["Second attempt"])
    }

    @Test("Cancelling during transcribing stops pipeline and never inserts stale text")
    func testCancelDuringTranscribingNeverInsertsStaleText() async {
        let sttStarted = AsyncGate(); let releaseSTT = AsyncGate(); let fallback = FakeSTTAdapter()
        let env = OrchestratorHarness(fallback: fallback)
        env.primary.setHandler { buf, _ in
            await sttStarted.open(); await releaseSTT.wait()
            return TranscriptResult(text: "Stale text", language: "en", duration: buf.duration, engineName: "slow")
        }
        let transcribingReached = AsyncGate(); let idleAfterCancel = AsyncGate()
        let streamTask = Task { () -> [DictationState] in
            var seen: [DictationState] = []
            for await state in env.sut.stateStream {
                seen.append(state)
                if state == .transcribing { await transcribingReached.open() }
                if seen.contains(.transcribing) && state == .idle { await idleAfterCancel.open(); break }
            }
            return seen
        }
        await env.sut.handle(.holdStart); env.audio.emit(makeSpeechSamples()); await env.sut.handle(.holdEnd)
        await sttStarted.wait(); await transcribingReached.wait(); await env.sut.handle(.cancel)
        await idleAfterCancel.wait(); await releaseSTT.open()
        try? await Task.sleep(for: .milliseconds(20))

        let states = await streamTask.value
        #expect(states.contains(.transcribing)); #expect(states.last == .idle)
        #expect(fallback.calls.isEmpty); #expect(env.injector.insertedEntries.isEmpty)
    }

    @Test("Empty or whitespace-only transcript emits error and never pastes blank spaces")
    func testEmptyOrWhitespaceTranscriptRejectedWithoutInsert() async {
        let env = OrchestratorHarness()
        env.primary.setHandler { buf, _ in
            TranscriptResult(text: "   \n\t  ", language: "en", duration: buf.duration, engineName: "fake-primary")
        }

        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        await env.sut.handle(.holdStart); env.audio.emit(makeSpeechSamples()); await env.sut.handle(.holdEnd)

        let states = await collector.value
        #expect(!states.contains(.inserting))
        guard case .error(.transcriptionFailed)? = states.last else {
            Issue.record("Expected DictationError.transcriptionFailed, got \(String(describing: states.last))")
            return
        }
        #expect(env.injector.insertedEntries.isEmpty)
    }

    private func runSuspendedStart(
        startAction: HotkeyAction, stopAction: HotkeyAction, emitSamples: Bool
    ) async -> (states: [DictationState], env: OrchestratorHarness) {
        let startEntered = AsyncGate()
        let releaseStart = DispatchSemaphore(value: 0)
        let env = OrchestratorHarness()
        env.audio.setOnStart { onSamples in
            Task { await startEntered.open() }
            releaseStart.wait()
            if emitSamples { onSamples(makeSpeechSamples()) }
        }
        env.primary.setHandler { buf, _ in
            TranscriptResult(text: "Quick tap text", language: "en", duration: buf.duration, engineName: "fake")
        }
        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        let startTask = Task { await env.sut.handle(startAction) }
        await startEntered.wait()
        #expect(await env.sut.currentState == .idle)
        await env.sut.handle(stopAction)
        releaseStart.signal()
        await startTask.value
        return (await collector.value, env)
    }

    @Test("holdEnd and doubleTapToggle arriving while startCapture is suspended finish cleanly")
    func testStopDuringStartCaptureReentrancyWindow() async {
        let holdRun = await runSuspendedStart(startAction: .holdStart, stopAction: .holdEnd, emitSamples: true)
        #expect(holdRun.states.contains(.recording(level: 0)))
        #expect(holdRun.states.contains(.transcribing))
        #expect(holdRun.states.last == .done(preview: "Quick tap text"))
        #expect(holdRun.env.audio.stopCount == 1)
        #expect(holdRun.env.injector.insertedEntries.map(\.text) == ["Quick tap text"])
        #expect(await holdRun.env.sut.currentState == .done(preview: "Quick tap text"))

        let toggleRun = await runSuspendedStart(
            startAction: .doubleTapToggle, stopAction: .doubleTapToggle, emitSamples: false
        )
        #expect(toggleRun.states.contains(.recording(level: 0)))
        #expect(toggleRun.states.last == .error(.recordingTooShort))
        #expect(toggleRun.env.audio.stopCount == 1)
        #expect(await toggleRun.env.sut.currentState == .error(.recordingTooShort))
        #expect(await toggleRun.env.sut.currentState.isActive == false)
    }

    @Test("cancel followed immediately by holdStart while startCapture is suspended preserves new session")
    func testCancelFollowedImmediatelyByHoldStartWhileSuspended() async {
        let firstStartEntered = AsyncGate(); let releaseFirstStart = DispatchSemaphore(value: 0)
        let startCount = OSAllocatedUnfairLock(initialState: 0)
        let env = OrchestratorHarness()
        env.audio.setOnStart { _ in
            let count = startCount.withLock { $0 += 1; return $0 }
            if count == 1 {
                Task { await firstStartEntered.open() }
                releaseFirstStart.wait()
            }
        }
        env.primary.setHandler { buf, _ in
            TranscriptResult(text: "Recovered session", language: "en", duration: buf.duration, engineName: "fake")
        }
        let collector = Task { await collectUntilTerminal(from: env.sut.stateStream) }
        let firstStartTask = Task { await env.sut.handle(.holdStart) }
        await firstStartEntered.wait()

        let cancelTask = Task { await env.sut.handle(.cancel) }
        try? await Task.sleep(for: .milliseconds(20))
        let secondStartTask = Task { await env.sut.handle(.holdStart) }
        try? await Task.sleep(for: .milliseconds(20))
        releaseFirstStart.signal()

        await firstStartTask.value; await cancelTask.value; await secondStartTask.value
        #expect(await env.sut.currentState == .recording(level: 0))
        #expect(env.audio.stopCount == 1)

        env.audio.emit(makeSpeechSamples()); await env.sut.handle(.holdEnd)
        let states = await collector.value
        #expect(states.last == .done(preview: "Recovered session"))
        #expect(env.injector.insertedEntries.map(\.text) == ["Recovered session"])
    }
}
