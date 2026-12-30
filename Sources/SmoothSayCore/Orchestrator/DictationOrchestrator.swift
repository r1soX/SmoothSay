import Foundation

/// Coordinates audio capture, primary/fallback speech-to-text, optional AI post-processing,
/// interactive HUD review, history persistence, and text injection across each dictation session.
public actor DictationOrchestrator {
    struct PendingReview: Sendable {
        let sessionID: UInt64
        let rawText: String
        let targetContext: AppContext
        var aiPreview: String?
        var isAIPreparing: Bool
    }

    /// Live stream of ``DictationState`` transitions produced by the orchestrator.
    public nonisolated let stateStream: AsyncStream<DictationState>

    /// Most recently emitted dictation state.
    public private(set) var currentState: DictationState = .idle

    let audioCapture: AudioCapture
    let primarySTT: any STTEngineAdapter
    let fallbackSTT: (any STTEngineAdapter)?
    let textInjector: any TextInjectorAdapter
    var contextProvider: @Sendable () -> STTContext
    var postProcessor: (any PostProcessorAdapter)?
    var mode: PostProcessingMode
    var translationMode: TranslationMode
    let dictionaryProvider: (@Sendable () async -> [DictionaryEntry])?
    let historyStore: DictionaryAndHistoryStore?
    let livePreviewInterval: TimeInterval?
    let liveCaptionAdapter: (any LiveCaptionAdapter)?

    private let stateContinuation: AsyncStream<DictationState>.Continuation
    var activeSessionID: UInt64 = 0
    var isStartingRecording = false
    var pendingStopAfterStart = false
    var isStoppingRecording = false
    var pendingCaptureTask: Task<Void, Never>?
    var rmsTask: Task<Void, Never>?
    var livePreviewTask: Task<Void, Never>?
    var processingTask: Task<Void, Never>?
    var speculativeAITask: Task<String?, Never>?
    var activeTargetContext: AppContext?
    var activeSelectedText: String?
    var pendingReview: PendingReview?
    var currentAudioLevel: Float = 0
    var currentLivePreview: String = ""

    public init(
        audioCapture: AudioCapture,
        primarySTT: any STTEngineAdapter,
        fallbackSTT: (any STTEngineAdapter)? = nil,
        textInjector: any TextInjectorAdapter,
        contextProvider: @escaping @Sendable () -> STTContext = { STTContext() },
        postProcessor: (any PostProcessorAdapter)? = nil,
        mode: PostProcessingMode = .autoRaw,
        translationMode: TranslationMode = .off,
        dictionaryProvider: (@Sendable () async -> [DictionaryEntry])? = nil,
        historyStore: DictionaryAndHistoryStore? = nil,
        livePreviewInterval: TimeInterval? = nil,
        liveCaptionAdapter: (any LiveCaptionAdapter)? = nil
    ) {
        self.audioCapture = audioCapture
        self.primarySTT = primarySTT
        self.fallbackSTT = fallbackSTT
        self.textInjector = textInjector
        self.contextProvider = contextProvider
        self.postProcessor = postProcessor
        self.mode = mode
        self.translationMode = translationMode
        self.dictionaryProvider = dictionaryProvider
        self.historyStore = historyStore
        self.livePreviewInterval = livePreviewInterval
        self.liveCaptionAdapter = liveCaptionAdapter

        let pair = AsyncStream.makeStream(of: DictationState.self)
        self.stateStream = pair.stream
        self.stateContinuation = pair.continuation
    }

    deinit {
        liveCaptionAdapter?.stop()
        rmsTask?.cancel()
        livePreviewTask?.cancel()
        processingTask?.cancel()
        speculativeAITask?.cancel()
        stateContinuation.finish()
    }

    /// Updates the closure supplying ``STTContext`` (language hint, dictionary prompt) per run.
    public func updateContextProvider(_ provider: @escaping @Sendable () -> STTContext) {
        contextProvider = provider
    }

    /// Replaces the post-processor adapter used for subsequent dictation runs.
    public func updatePostProcessor(_ postProcessor: (any PostProcessorAdapter)?) {
        self.postProcessor = postProcessor
    }

    /// Updates the post-processing mode used for subsequent dictation runs.
    public func updateMode(_ mode: PostProcessingMode) {
        self.mode = mode
    }

    /// Updates the automatic RU<->EN translation mode used for subsequent dictation runs.
    public func updateTranslationMode(_ translationMode: TranslationMode) {
        self.translationMode = translationMode
    }

    /// Dispatches a recognized ``HotkeyAction`` into the dictation pipeline.
    public func handle(_ action: HotkeyAction) async {
        switch action {
        case .holdStart:
            guard !currentState.isActive, !isStartingRecording else { return }
            await beginRecording()
        case .holdEnd:
            if isStartingRecording {
                pendingStopAfterStart = true
                return
            }
            guard case .recording = currentState, !isStoppingRecording else { return }
            await finishRecordingAndProcess()
        case .doubleTapToggle:
            if isStartingRecording {
                pendingStopAfterStart = true
            } else if case .recording = currentState, !isStoppingRecording {
                await finishRecordingAndProcess()
            } else if !currentState.isActive {
                await beginRecording()
            }
        case .cancel:
            await cancel()
        }
    }

    /// Keeps the already-inserted raw STT transcript while awaiting review in `.askInHUD` mode.
    public func chooseRaw() async {
        guard case .awaitingReview = currentState,
              let review = pendingReview,
              review.sessionID == activeSessionID
        else {
            return
        }

        pendingReview = nil
        speculativeAITask?.cancel()
        speculativeAITask = nil

        await recordHistoryAndFinish(
            DictationOutcome(finalText: review.rawText, rawText: review.rawText, usedAI: false),
            into: review.targetContext,
            sessionID: review.sessionID
        )
    }

    /// Replaces the already-inserted raw STT text with AI-polished text in `.askInHUD` mode,
    /// awaiting an in-flight speculative run if needed and keeping raw text on AI failure.
    public func chooseAI() async {
        guard case .awaitingReview = currentState,
              let review = pendingReview,
              review.sessionID == activeSessionID
        else {
            return
        }

        pendingReview = nil
        let inFlightTask = speculativeAITask

        let aiText: String?
        if review.isAIPreparing, let inFlightTask {
            setState(.polishing)
            aiText = await inFlightTask.value
        } else {
            aiText = review.aiPreview
        }

        if activeSessionID == review.sessionID {
            speculativeAITask = nil
        }

        guard isSessionActive(review.sessionID) else { return }

        if let aiText, aiText != review.rawText {
            await insertAndRecordHistory(
                DictationOutcome(finalText: aiText, rawText: review.rawText, usedAI: true),
                into: review.targetContext,
                sessionID: review.sessionID,
                replaceExisting: true
            )
        } else {
            await recordHistoryAndFinish(
                DictationOutcome(
                    finalText: review.rawText,
                    rawText: review.rawText,
                    usedAI: aiText != nil,
                    aiFallbackUsed: aiText == nil
                ),
                into: review.targetContext,
                sessionID: review.sessionID
            )
        }
    }

    /// Cancels any active recording, transcription, review, or insertion and resets to `.idle`.
    public func cancel() async {
        activeSessionID &+= 1
        let cancelSessionID = activeSessionID
        isStartingRecording = false
        pendingStopAfterStart = false
        isStoppingRecording = false
        activeTargetContext = nil
        activeSelectedText = nil
        pendingReview = nil
        currentAudioLevel = 0
        currentLivePreview = ""

        liveCaptionAdapter?.stop()
        rmsTask?.cancel()
        rmsTask = nil
        livePreviewTask?.cancel()
        livePreviewTask = nil
        speculativeAITask?.cancel()
        speculativeAITask = nil
        processingTask?.cancel()
        processingTask = nil

        let previousCaptureTask = pendingCaptureTask
        let cancelTask = Task { [audioCapture] in
            await previousCaptureTask?.value
            await audioCapture.cancelCapture()
        }
        pendingCaptureTask = cancelTask
        await cancelTask.value

        guard activeSessionID == cancelSessionID else { return }
        pendingCaptureTask = nil

        if currentState != .idle {
            setState(.idle)
        }
    }

    func setState(_ newState: DictationState) {
        currentState = newState
        stateContinuation.yield(newState)
    }

    func isSessionActive(_ sessionID: UInt64) -> Bool {
        !Task.isCancelled && activeSessionID == sessionID
    }

    func resetStartFlags(for sessionID: UInt64) {
        guard activeSessionID == sessionID else { return }
        isStartingRecording = false
        pendingStopAfterStart = false
    }

    func clearPendingCaptureTask(for sessionID: UInt64) {
        guard activeSessionID == sessionID else { return }
        pendingCaptureTask = nil
    }
}
