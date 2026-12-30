import Foundation

extension DictationOrchestrator {
    private static let livePreviewMinimumDuration: TimeInterval = 0.3
    private static let livePreviewMaxSamples = 15 * 16_000

    private static func makeSampleForwarder(
        for adapter: (any LiveCaptionAdapter)?
    ) -> (@Sendable ([Float], Int) -> Void)? {
        guard let adapter else { return nil }
        return { samples, sampleRate in adapter.appendSamples(samples, sampleRate: sampleRate) }
    }

    func beginRecording() async {
        guard !Task.isCancelled, !currentState.isActive, !isStartingRecording else { return }

        activeSessionID &+= 1
        let sessionID = activeSessionID
        isStartingRecording = true
        pendingStopAfterStart = false
        pendingReview = nil
        currentAudioLevel = 0
        currentLivePreview = ""

        await pendingCaptureTask?.value
        guard !Task.isCancelled, !currentState.isActive, activeSessionID == sessionID else {
            resetStartFlags(for: sessionID)
            return
        }

        let targetContext = textInjector.captureActiveAppContext()
        let selectedText = postProcessor != nil ? textInjector.captureSelectedText() : nil
        activeSelectedText = selectedText
        let sampleForwarder = Self.makeSampleForwarder(for: liveCaptionAdapter)
        let startTask = Task<AsyncStream<Float>, any Error> { [audioCapture] in
            try await audioCapture.startCapture(onSamples: sampleForwarder)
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
            liveCaptionAdapter?.stop()
            clearPendingCaptureTask(for: sessionID)
            resetStartFlags(for: sessionID)
        } catch {
            liveCaptionAdapter?.stop()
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
        currentAudioLevel = 0
        currentLivePreview = activeSelectedText != nil ? "⚡ Voice Edit" : ""
        setState(.recording(level: 0, livePreview: currentLivePreview))

        let shouldPrewarm = mode != .autoRaw || translationMode != .off || activeSelectedText != nil
        if shouldPrewarm, let processor = postProcessor {
            Task(priority: .utility) {
                await processor.prewarm()
            }
        }

        if shouldStopImmediately {
            liveCaptionAdapter?.stop()
            await finishRecordingAndProcess()
        } else {
            startRMSStream(levelStream, sessionID: sessionID, targetContext: targetContext)
            startLiveCaptions(sessionID: sessionID)
            startLivePreviewLoop(sessionID: sessionID)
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

    func startLivePreviewLoop(sessionID: UInt64) {
        livePreviewTask?.cancel()
        livePreviewTask = nil

        guard let interval = livePreviewInterval, interval.isFinite, interval > 0 else {
            return
        }

        livePreviewTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { break }
                let shouldContinue = await self.runLivePreviewTick(sessionID: sessionID)
                if !shouldContinue {
                    break
                }
            }
        }
    }

    func startLiveCaptions(sessionID: UInt64) {
        guard let liveCaptionAdapter else {
            return
        }
        let languageHint = contextProvider().languageHint
        liveCaptionAdapter.start(languageHint: languageHint) { [weak self] text in
            Task { [weak self] in
                await self?.updateLivePreview(text, for: sessionID)
            }
        }
    }

    func runLivePreviewTick(sessionID: UInt64) async -> Bool {
        guard isSessionActive(sessionID), !isStoppingRecording, case .recording = currentState else {
            return false
        }

        let samples = await audioCapture.snapshotSamples()
        let recentSamples = samples.count > Self.livePreviewMaxSamples
            ? Array(samples.suffix(Self.livePreviewMaxSamples))
            : samples
        let trimmed = AudioProcessor.trimSilence(recentSamples, sampleRate: 16_000)
        let buffer = AudioBuffer(samples: trimmed, sampleRate: 16_000)
        guard !buffer.isEmpty, buffer.duration >= Self.livePreviewMinimumDuration else {
            return true
        }

        let sttContext = await resolveSTTContext()
        guard let result = try? await primarySTT.transcribe(buffer, context: sttContext) else {
            return true
        }

        guard isSessionActive(sessionID), !isStoppingRecording, case .recording = currentState else {
            return false
        }

        updateLivePreview(result.text, for: sessionID)
        return true
    }

    func updateLivePreview(_ text: String, for sessionID: UInt64) {
        guard isSessionActive(sessionID), !isStoppingRecording, case .recording = currentState else {
            return
        }

        let previewText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !previewText.isEmpty, previewText != currentLivePreview else {
            return
        }
        currentLivePreview = previewText
        setState(.recording(level: currentAudioLevel, livePreview: previewText))
    }

    func handleAudioLevel(_ level: Float, sessionID: UInt64) {
        guard activeSessionID == sessionID,
              !isStoppingRecording,
              case .recording = currentState
        else {
            return
        }
        currentAudioLevel = level
        setState(.recording(level: level, livePreview: currentLivePreview))
    }

    func finishRecordingAndProcess() async {
        let sessionID = activeSessionID
        resetStartFlags(for: sessionID)
        isStoppingRecording = true

        liveCaptionAdapter?.stop()
        rmsTask?.cancel()
        rmsTask = nil
        livePreviewTask?.cancel()
        livePreviewTask = nil
        currentAudioLevel = 0
        currentLivePreview = ""

        let targetContext = activeTargetContext ?? textInjector.captureActiveAppContext()
        activeTargetContext = nil

        guard let buffer = await stopCapturedAudio(for: sessionID) else { return }

        guard !Task.isCancelled, activeSessionID == sessionID else {
            if activeSessionID == sessionID { isStoppingRecording = false }
            return
        }

        isStoppingRecording = false
        setState(.transcribing)

        let sttContext = await resolveSTTContext()
        guard isSessionActive(sessionID) else { return }

        processingTask?.cancel()
        processingTask = Task { [weak self] in
            await self?.runTranscriptionAndPostProcessing(
                buffer: buffer,
                sttContext: sttContext,
                targetContext: targetContext,
                sessionID: sessionID
            )
        }
    }

    private func stopCapturedAudio(for sessionID: UInt64) async -> AudioBuffer? {
        let stopTask = Task<AudioBuffer, any Error> { [audioCapture] in
            try await audioCapture.stopCapture()
        }
        pendingCaptureTask = Task {
            _ = try? await stopTask.value
        }

        do {
            let buffer = try await stopTask.value
            clearPendingCaptureTask(for: sessionID)
            return buffer
        } catch is CancellationError {
            clearPendingCaptureTask(for: sessionID)
            if activeSessionID == sessionID { isStoppingRecording = false }
            resetStartFlags(for: sessionID)
            return nil
        } catch {
            clearPendingCaptureTask(for: sessionID)
            if activeSessionID == sessionID { isStoppingRecording = false }
            resetStartFlags(for: sessionID)
            guard !Task.isCancelled, activeSessionID == sessionID else { return nil }
            setState(.error(Self.mapError(error) { .audioCaptureFailed($0) }))
            return nil
        }
    }
}
