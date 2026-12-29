import Foundation

/// Coordinates audio capture, primary/fallback speech-to-text, and text injection
/// across the lifecycle of each dictation session, emitting state updates over ``stateStream``.
public actor DictationOrchestrator {
    private static let previewCharacterLimit = 80

    /// Live stream of ``DictationState`` transitions produced by the orchestrator.
    public nonisolated let stateStream: AsyncStream<DictationState>

    /// Most recently emitted dictation state.
    public private(set) var currentState: DictationState = .idle

    private let audioCapture: AudioCapture
    private let primarySTT: any STTEngineAdapter
    private let fallbackSTT: (any STTEngineAdapter)?
    private let textInjector: any TextInjectorAdapter
    private var contextProvider: @Sendable () -> STTContext

    private let stateContinuation: AsyncStream<DictationState>.Continuation
    private var activeSessionID: UInt64 = 0
    private var isStartingRecording = false
    private var pendingStopAfterStart = false
    private var isStoppingRecording = false
    private var pendingCaptureTask: Task<Void, Never>?
    private var rmsTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var activeTargetContext: AppContext?

    public init(
        audioCapture: AudioCapture,
        primarySTT: any STTEngineAdapter,
        fallbackSTT: (any STTEngineAdapter)? = nil,
        textInjector: any TextInjectorAdapter,
        contextProvider: @escaping @Sendable () -> STTContext = { STTContext() }
    ) {
        self.audioCapture = audioCapture
        self.primarySTT = primarySTT
        self.fallbackSTT = fallbackSTT
        self.textInjector = textInjector
        self.contextProvider = contextProvider

        let pair = AsyncStream.makeStream(of: DictationState.self)
        self.stateStream = pair.stream
        self.stateContinuation = pair.continuation
    }

    deinit {
        rmsTask?.cancel()
        processingTask?.cancel()
        stateContinuation.finish()
    }

    /// Updates the closure supplying ``STTContext`` (language hint, dictionary prompt) per run.
    public func updateContextProvider(_ provider: @escaping @Sendable () -> STTContext) {
        contextProvider = provider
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

    /// Cancels any active recording, transcription, or insertion and resets to `.idle`.
    public func cancel() async {
        activeSessionID &+= 1
        let cancelSessionID = activeSessionID
        isStartingRecording = false
        pendingStopAfterStart = false
        isStoppingRecording = false
        activeTargetContext = nil

        rmsTask?.cancel()
        rmsTask = nil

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

    private func setState(_ newState: DictationState) {
        currentState = newState
        stateContinuation.yield(newState)
    }

    private func isSessionActive(_ sessionID: UInt64) -> Bool {
        !Task.isCancelled && activeSessionID == sessionID
    }

    private func resetStartFlags(for sessionID: UInt64) {
        guard activeSessionID == sessionID else { return }
        isStartingRecording = false
        pendingStopAfterStart = false
    }

    private func clearPendingCaptureTask(for sessionID: UInt64) {
        guard activeSessionID == sessionID else { return }
        pendingCaptureTask = nil
    }
}

private extension DictationOrchestrator {
    func beginRecording() async {
        guard !Task.isCancelled, !currentState.isActive, !isStartingRecording else { return }

        activeSessionID &+= 1
        let sessionID = activeSessionID
        isStartingRecording = true
        pendingStopAfterStart = false

        await pendingCaptureTask?.value
        guard !Task.isCancelled, !currentState.isActive, activeSessionID == sessionID else {
            resetStartFlags(for: sessionID)
            return
        }

        let targetContext = textInjector.captureActiveAppContext()
        let startTask = Task<AsyncStream<Float>, any Error> { [audioCapture] in
            try await audioCapture.startCapture()
        }
        pendingCaptureTask = Task {
            _ = try? await startTask.value
        }

        do {
            let levelStream = try await startTask.value
            clearPendingCaptureTask(for: sessionID)
            await completeRecordingStart(
                levelStream: levelStream,
                targetContext: targetContext,
                sessionID: sessionID
            )
        } catch is CancellationError {
            clearPendingCaptureTask(for: sessionID)
            resetStartFlags(for: sessionID)
        } catch {
            clearPendingCaptureTask(for: sessionID)
            resetStartFlags(for: sessionID)
            guard !Task.isCancelled, activeSessionID == sessionID else { return }
            activeTargetContext = nil
            setState(.error(Self.mapError(error) { .audioCaptureFailed($0) }))
        }
    }

    func completeRecordingStart(
        levelStream: AsyncStream<Float>,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard !Task.isCancelled, activeSessionID == sessionID else {
            resetStartFlags(for: sessionID)
            return
        }

        let shouldStopImmediately = pendingStopAfterStart
        resetStartFlags(for: sessionID)
        activeTargetContext = targetContext
        setState(.recording(level: 0))

        if shouldStopImmediately {
            await finishRecordingAndProcess()
        } else {
            startRMSStream(levelStream, sessionID: sessionID, targetContext: targetContext)
        }
    }

    func startRMSStream(
        _ levelStream: AsyncStream<Float>,
        sessionID: UInt64,
        targetContext: AppContext
    ) {
        activeTargetContext = targetContext
        rmsTask?.cancel()
        rmsTask = Task { [weak self] in
            for await level in levelStream {
                guard !Task.isCancelled, let self else { break }
                await self.handleAudioLevel(level, sessionID: sessionID)
            }
        }
    }

    func handleAudioLevel(_ level: Float, sessionID: UInt64) {
        guard activeSessionID == sessionID,
              !isStoppingRecording,
              case .recording = currentState
        else {
            return
        }
        setState(.recording(level: level))
    }

    func finishRecordingAndProcess() async {
        let sessionID = activeSessionID
        resetStartFlags(for: sessionID)
        isStoppingRecording = true
        rmsTask?.cancel()
        rmsTask = nil

        let targetContext = activeTargetContext ?? textInjector.captureActiveAppContext()
        activeTargetContext = nil

        let stopTask = Task<AudioBuffer, any Error> { [audioCapture] in
            try await audioCapture.stopCapture()
        }
        pendingCaptureTask = Task {
            _ = try? await stopTask.value
        }

        let buffer: AudioBuffer
        do {
            buffer = try await stopTask.value
            clearPendingCaptureTask(for: sessionID)
        } catch is CancellationError {
            clearPendingCaptureTask(for: sessionID)
            if activeSessionID == sessionID { isStoppingRecording = false }
            resetStartFlags(for: sessionID)
            return
        } catch {
            clearPendingCaptureTask(for: sessionID)
            if activeSessionID == sessionID { isStoppingRecording = false }
            resetStartFlags(for: sessionID)
            guard !Task.isCancelled, activeSessionID == sessionID else { return }
            setState(.error(Self.mapError(error) { .audioCaptureFailed($0) }))
            return
        }

        if activeSessionID == sessionID { isStoppingRecording = false }
        guard !Task.isCancelled, activeSessionID == sessionID else { return }

        let sttContext = contextProvider()
        setState(.transcribing)

        processingTask?.cancel()
        processingTask = Task { [weak self] in
            await self?.runTranscriptionAndInsertion(
                buffer: buffer,
                sttContext: sttContext,
                targetContext: targetContext,
                sessionID: sessionID
            )
        }
    }

    func runTranscriptionAndInsertion(
        buffer: AudioBuffer,
        sttContext: STTContext,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID) else { return }

        guard let cleanedText = await transcribeCleanedText(
            buffer: buffer,
            context: sttContext,
            sessionID: sessionID
        ) else {
            return
        }

        await insertValidatedText(cleanedText, into: targetContext, sessionID: sessionID)
    }

    func transcribeCleanedText(
        buffer: AudioBuffer,
        context: STTContext,
        sessionID: UInt64
    ) async -> String? {
        let transcript: TranscriptResult
        do {
            transcript = try await transcribeWithFallback(audio: buffer, context: context)
        } catch is CancellationError {
            return nil
        } catch DictationError.cancelled {
            return nil
        } catch {
            guard isSessionActive(sessionID) else { return nil }
            resetStartFlags(for: sessionID)
            setState(.error(Self.mapError(error) { .transcriptionFailed($0) }))
            return nil
        }

        guard isSessionActive(sessionID) else { return nil }

        let cleanedText = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else {
            resetStartFlags(for: sessionID)
            setState(.error(.transcriptionFailed("Transcription returned empty text.")))
            return nil
        }
        return cleanedText
    }

    func insertValidatedText(
        _ cleanedText: String,
        into targetContext: AppContext,
        sessionID: UInt64
    ) async {
        setState(.inserting)

        do {
            try await textInjector.insert(cleanedText, into: targetContext)
        } catch is CancellationError {
            return
        } catch DictationError.cancelled {
            return
        } catch {
            guard isSessionActive(sessionID) else { return }
            resetStartFlags(for: sessionID)
            setState(.error(Self.mapError(error) { .insertionFailed($0) }))
            return
        }

        guard isSessionActive(sessionID) else { return }
        resetStartFlags(for: sessionID)
        setState(.done(preview: Self.makePreview(from: cleanedText)))
    }

    func transcribeWithFallback(
        audio: AudioBuffer,
        context: STTContext
    ) async throws -> TranscriptResult {
        do {
            return try await primarySTT.transcribe(audio, context: context)
        } catch is CancellationError {
            throw CancellationError()
        } catch DictationError.cancelled {
            throw DictationError.cancelled
        } catch let primaryError {
            guard !Task.isCancelled else {
                throw CancellationError()
            }
            guard let fallbackSTT else {
                throw primaryError
            }
            return try await fallbackSTT.transcribe(audio, context: context)
        }
    }

    static func makePreview(from text: String) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > previewCharacterLimit else {
            return singleLine
        }
        return String(singleLine.prefix(previewCharacterLimit - 1)) + "…"
    }

    static func mapError(
        _ error: any Error,
        defaultCase: (String) -> DictationError
    ) -> DictationError {
        if let dictationError = error as? DictationError {
            return dictationError
        }
        return defaultCase(error.localizedDescription)
    }
}
