import AppKit
import Foundation
import os
import SmoothSayCore

final class FakeAudioInputAdapter: AudioInputAdapter, @unchecked Sendable {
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

final class FakePasteboardAdapter: PasteboardAdapter, @unchecked Sendable {
    private struct State {
        var items: [PasteboardItemData]; var changeCount: Int
        var writeCalls: [String] = []; var restoreCalls: [PasteboardSnapshot] = []
        var onRestore: (@Sendable () -> Void)?
    }
    private let state: OSAllocatedUnfairLock<State>
    init(initialItems: [PasteboardItemData] = [], initialChangeCount: Int = 1) {
        self.state = OSAllocatedUnfairLock(initialState: State(items: initialItems, changeCount: initialChangeCount))
    }
    var currentItems: [PasteboardItemData] { state.withLock { $0.items } }
    var writeCalls: [String] { state.withLock { $0.writeCalls } }
    var restoreCalls: [PasteboardSnapshot] { state.withLock { $0.restoreCalls } }
    func setOnRestore(_ handler: (@Sendable () -> Void)?) { state.withLock { $0.onRestore = handler } }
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
        let hook = state.withLock {
            $0.restoreCalls.append(snapshot); $0.items = snapshot.items; $0.changeCount += 1
            return $0.onRestore
        }
        hook?()
    }
    func simulateExternalCopy(_ text: String) {
        state.withLock {
            $0.changeCount += 1
            $0.items = [PasteboardItemData(types: [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)])]
        }
    }
}

final class FakeKeyPoster: KeyPoster, @unchecked Sendable {
    typealias PostHook = @Sendable () throws -> Void
    private let state = OSAllocatedUnfairLock<(postCount: Int, onPost: PostHook?)>(initialState: (0, nil))
    var postCount: Int { state.withLock { $0.postCount } }
    func setOnPost(_ handler: PostHook?) { state.withLock { $0.onPost = handler } }
    func postCommandV() throws {
        let handler = state.withLock { $0.postCount += 1; return $0.onPost }
        try handler?()
    }
}

final class FakeDirectAXInserter: DirectAXInserter, @unchecked Sendable {
    private struct State { var shouldSucceed = false; var calls: [(String, AppContext)] = [] }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var calls: [(String, AppContext)] { state.withLock { $0.calls } }
    func setShouldSucceed(_ value: Bool) { state.withLock { $0.shouldSucceed = value } }
    func insertSelectedText(_ text: String, into context: AppContext) -> Bool {
        state.withLock { $0.calls.append((text, context)); return $0.shouldSucceed }
    }
}

final class FakeSTTAdapter: STTEngineAdapter, @unchecked Sendable {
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

final class FakeTextInjector: TextInjectorAdapter, @unchecked Sendable {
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

final class FakePostProcessor: PostProcessorAdapter, @unchecked Sendable {
    struct Call: Sendable {
        let rawText: String
        let context: AppContext
        let dictionary: [DictionaryEntry]
    }

    typealias Handler = @Sendable (String, AppContext, [DictionaryEntry]) async throws -> String

    private struct State {
        var handler: Handler?
        var calls: [Call] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var calls: [Call] { state.withLock { $0.calls } }

    func setHandler(_ handler: @escaping Handler) {
        state.withLock { $0.handler = handler }
    }

    func process(_ rawText: String, context: AppContext, dictionary: [DictionaryEntry]) async throws -> String {
        let handler = state.withLock {
            $0.calls.append(Call(rawText: rawText, context: context, dictionary: dictionary))
            return $0.handler
        }
        guard let handler else { return rawText }
        return try await handler(rawText, context, dictionary)
    }
}

final class FakeLiveCaptionAdapter: LiveCaptionAdapter, @unchecked Sendable {
    private struct State {
        var startLanguageHints: [String?] = []
        var appendedChunks: [([Float], Int)] = []
        var stopCount = 0
        var onPartialText: (@Sendable (String) -> Void)?
        var onStart: (@Sendable () -> Void)?
        var onAppend: (@Sendable () -> Void)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var startLanguageHints: [String?] { state.withLock { $0.startLanguageHints } }
    var appendedChunks: [([Float], Int)] { state.withLock { $0.appendedChunks } }
    var stopCount: Int { state.withLock { $0.stopCount } }

    func setHooks(
        onStart: (@Sendable () -> Void)? = nil,
        onAppend: (@Sendable () -> Void)? = nil
    ) {
        state.withLock {
            $0.onStart = onStart
            $0.onAppend = onAppend
        }
    }

    func start(languageHint: String?, onPartialText: @escaping @Sendable (String) -> Void) {
        let hook = state.withLock { state -> (@Sendable () -> Void)? in
            state.startLanguageHints.append(languageHint)
            state.onPartialText = onPartialText
            return state.onStart
        }
        hook?()
    }

    func appendSamples(_ samples: [Float], sampleRate: Int) {
        let hook = state.withLock { state -> (@Sendable () -> Void)? in
            state.appendedChunks.append((samples, sampleRate))
            return state.onAppend
        }
        hook?()
    }

    func stop() {
        state.withLock {
            $0.stopCount += 1
            $0.onPartialText = nil
        }
    }

    func emitPartial(_ text: String) {
        let handler = state.withLock { $0.onPartialText }
        handler?(text)
    }
}

actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func open() { isOpen = true; waiters.forEach { $0.resume() }; waiters.removeAll() }
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { cont in if isOpen { cont.resume() } else { waiters.append(cont) } }
    }
}
