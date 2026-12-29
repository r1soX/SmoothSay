import AppKit
import Foundation
import os
import Testing
import SmoothSayCore

private final class FakeAudioInputAdapter: AudioInputAdapter, @unchecked Sendable {
    typealias SampleHandler = @Sendable ([Float]) -> Void
    typealias StartHook = @Sendable (@escaping SampleHandler) throws -> Void
    private struct State { var onSamples: SampleHandler?; var stopCount = 0; var onStart: StartHook? }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var stopCount: Int { state.withLock { $0.stopCount } }
    func setOnStart(_ hook: StartHook?) { state.withLock { $0.onStart = hook } }
    func start(onSamples: @escaping SampleHandler) throws {
        let hook = state.withLock { $0.onSamples = onSamples; return $0.onStart }
        try hook?(onSamples)
    }
    func stop() { state.withLock { $0.stopCount += 1; $0.onSamples = nil } }
    func emit(_ samples: [Float]) { state.withLock { $0.onSamples }?(samples) }
}

private final class FakePasteboardAdapter: PasteboardAdapter, @unchecked Sendable {
    private struct State {
        var items: [PasteboardItemData]; var changeCount: Int
        var writeCalls: [String] = []; var restoreCalls: [PasteboardSnapshot] = []
    }
    private let state: OSAllocatedUnfairLock<State>
    init(initialItems: [PasteboardItemData] = [], initialChangeCount: Int = 1) {
        self.state = OSAllocatedUnfairLock(initialState: State(items: initialItems, changeCount: initialChangeCount))
    }
    var currentItems: [PasteboardItemData] { state.withLock { $0.items } }
    var writeCalls: [String] { state.withLock { $0.writeCalls } }
    var restoreCalls: [PasteboardSnapshot] { state.withLock { $0.restoreCalls } }
    func snapshot() -> PasteboardSnapshot { state.withLock { .init(items: $0.items, changeCount: $0.changeCount) } }
    func currentChangeCount() -> Int { state.withLock { $0.changeCount } }
    func writeTransientString(_ text: String) -> Int {
        state.withLock { st in
            st.writeCalls.append(text); st.changeCount += 1
            st.items = [PasteboardItemData(types: [
                NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8),
                SystemPasteboardAdapter.transientTypeIdentifier: Data(),
                SystemPasteboardAdapter.concealedTypeIdentifier: Data()
            ])]
            return st.changeCount
        }
    }
    func restore(_ snapshot: PasteboardSnapshot) {
        state.withLock { $0.restoreCalls.append(snapshot); $0.items = snapshot.items; $0.changeCount += 1 }
    }
    func simulateExternalCopy(_ text: String) {
        state.withLock {
            $0.changeCount += 1
            $0.items = [PasteboardItemData(types: [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)])]
        }
    }
}

private final class FakeKeyPoster: KeyPoster, @unchecked Sendable {
    typealias PostHook = @Sendable () throws -> Void
    private let state = OSAllocatedUnfairLock<(postCount: Int, onPost: PostHook?)>(initialState: (0, nil))
    var postCount: Int { state.withLock { $0.postCount } }
    func setOnPost(_ handler: PostHook?) { state.withLock { $0.onPost = handler } }
    func postCommandV() throws {
        let handler = state.withLock { $0.postCount += 1; return $0.onPost }
        try handler?()
    }
}

private final class FakeDirectAXInserter: DirectAXInserter, @unchecked Sendable {
    private struct State { var shouldSucceed = false; var calls: [(String, AppContext)] = [] }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var calls: [(String, AppContext)] { state.withLock { $0.calls } }
    func setShouldSucceed(_ value: Bool) { state.withLock { $0.shouldSucceed = value } }
    func insertSelectedText(_ text: String, into context: AppContext) -> Bool {
        state.withLock { $0.calls.append((text, context)); return $0.shouldSucceed }
    }
}

private final class FakeSTTAdapter: STTEngineAdapter, @unchecked Sendable {
    typealias Handler = @Sendable (AudioBuffer, STTContext) async throws -> TranscriptResult
    private struct State { var handler: Handler?; var calls: [(AudioBuffer, STTContext)] = [] }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var calls: [(AudioBuffer, STTContext)] { state.withLock { $0.calls } }
    func setHandler(_ handler: @escaping Handler) { state.withLock { $0.handler = handler } }
    func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        let handler = state.withLock { $0.calls.append((audio, context)); return $0.handler }
        guard let handler else {
            return TranscriptResult(text: "Default", language: "en", duration: audio.duration, engineName: "fake")
        }
        return try await handler(audio, context)
    }
}

private final class FakeTextInjector: TextInjectorAdapter, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock<(context: AppContext, inserted: [(text: String, context: AppContext)])>(
        initialState: (AppContext(bundleIdentifier: "com.apple.notes", appName: "Notes"), [])
    )
    var insertedEntries: [(text: String, context: AppContext)] { state.withLock { $0.inserted } }
    func setActiveContext(_ context: AppContext) { state.withLock { $0.context = context } }
    func captureActiveAppContext() -> AppContext { state.withLock { $0.context } }
    func insert(_ text: String, into context: AppContext) async throws {
        state.withLock { $0.inserted.append((text: text, context: context)) }
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters.removeAll() }
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { cont in if isOpen { cont.resume() } else { waiters.append(cont) } }
    }
}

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
}
