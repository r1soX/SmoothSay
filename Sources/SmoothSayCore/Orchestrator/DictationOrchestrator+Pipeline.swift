import Foundation

extension DictationOrchestrator {
    private static let previewCharacterLimit = 80

    func runTranscriptionAndPostProcessing(
        buffer: AudioBuffer,
        sttContext: STTContext,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID) else { return }

        guard let rawText = await transcribeCleanedText(
            buffer: buffer,
            context: sttContext,
            sessionID: sessionID
        ) else {
            return
        }

        switch mode {
        case .autoRaw:
            await insertAndRecordHistory(
                finalText: rawText,
                rawText: rawText,
                usedAI: false,
                into: targetContext,
                sessionID: sessionID
            )
        case .autoAI:
            await processAutoAI(
                rawText: rawText,
                targetContext: targetContext,
                sessionID: sessionID
            )
        case .askInHUD:
            await beginReviewChoice(
                rawText: rawText,
                targetContext: targetContext,
                sessionID: sessionID
            )
        }
    }

    func processAutoAI(
        rawText: String,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard let processor = postProcessor else {
            await insertAndRecordHistory(
                finalText: rawText,
                rawText: rawText,
                usedAI: false,
                into: targetContext,
                sessionID: sessionID
            )
            return
        }

        setState(.polishing)
        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(sessionID) else { return }

        let aiResult = await Self.executePostProcessor(
            processor,
            rawText: rawText,
            context: targetContext,
            dictionary: dictionary
        )
        guard isSessionActive(sessionID) else { return }

        await insertAndRecordHistory(
            finalText: aiResult ?? rawText,
            rawText: rawText,
            usedAI: aiResult != nil,
            into: targetContext,
            sessionID: sessionID
        )
    }

    func beginReviewChoice(
        rawText: String,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID) else { return }

        guard let processor = postProcessor else {
            pendingReview = PendingReview(
                sessionID: sessionID,
                rawText: rawText,
                targetContext: targetContext,
                aiPreview: nil,
                isAIPreparing: false
            )
            setState(.awaitingReview(rawText: rawText, aiPreview: nil, isAIPreparing: false))
            return
        }

        pendingReview = PendingReview(
            sessionID: sessionID,
            rawText: rawText,
            targetContext: targetContext,
            aiPreview: nil,
            isAIPreparing: true
        )
        setState(.awaitingReview(rawText: rawText, aiPreview: nil, isAIPreparing: true))

        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(sessionID),
              pendingReview?.sessionID == sessionID,
              case .awaitingReview = currentState
        else {
            return
        }

        speculativeAITask?.cancel()
        speculativeAITask = Task<String?, Never> { [weak self] in
            let aiText = await Self.executePostProcessor(
                processor,
                rawText: rawText,
                context: targetContext,
                dictionary: dictionary
            )
            await self?.finishSpeculativeAI(aiText, sessionID: sessionID)
            return aiText
        }
    }

    func finishSpeculativeAI(_ aiText: String?, sessionID: UInt64) {
        guard isSessionActive(sessionID),
              var review = pendingReview,
              review.sessionID == sessionID,
              case .awaitingReview = currentState
        else {
            return
        }

        review.aiPreview = aiText
        review.isAIPreparing = false
        pendingReview = review
        setState(.awaitingReview(rawText: review.rawText, aiPreview: aiText, isAIPreparing: false))
    }

    static func executePostProcessor(
        _ processor: any PostProcessorAdapter,
        rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async -> String? {
        do {
            let output = try await processor.process(rawText, context: context, dictionary: dictionary)
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            // Mandatory raw-STT fallback on any post-processor error or cancellation.
            return nil
        }
    }

    func resolveSTTContext() async -> STTContext {
        let base = contextProvider()
        guard base.initialPrompt == nil, let historyStore else {
            return base
        }
        let prompt = try? await historyStore.whisperInitialPrompt()
        return STTContext(languageHint: base.languageHint, initialPrompt: prompt)
    }

    func resolveDictionaryEntries() async -> [DictionaryEntry] {
        if let dictionaryProvider {
            return await dictionaryProvider()
        }
        if let historyStore {
            return (try? await historyStore.listDictionaryEntries()) ?? []
        }
        return []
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

    func insertAndRecordHistory(
        finalText: String,
        rawText: String,
        usedAI: Bool,
        into targetContext: AppContext,
        sessionID: UInt64
    ) async {
        setState(.inserting)

        do {
            try await textInjector.insert(finalText, into: targetContext)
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

        if let historyStore {
            let entry = DictationHistoryEntry(
                rawText: rawText,
                finalText: finalText,
                usedAI: usedAI,
                appName: targetContext.appName,
                appBundleIdentifier: targetContext.bundleIdentifier
            )
            try? await historyStore.appendHistoryEntry(entry)
        }

        guard isSessionActive(sessionID) else { return }
        resetStartFlags(for: sessionID)
        setState(.done(preview: Self.makePreview(from: finalText)))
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
