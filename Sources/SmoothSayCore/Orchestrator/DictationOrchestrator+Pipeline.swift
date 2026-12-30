import Foundation

extension DictationOrchestrator {
    struct DictationOutcome: Sendable {
        let finalText: String
        let rawText: String
        let usedAI: Bool
        let aiFallbackUsed: Bool

        init(finalText: String, rawText: String, usedAI: Bool, aiFallbackUsed: Bool = false) {
            self.finalText = finalText
            self.rawText = rawText
            self.usedAI = usedAI
            self.aiFallbackUsed = aiFallbackUsed
        }
    }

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
            activeSelectedText = nil
            return
        }

        if let selectedText = activeSelectedText {
            activeSelectedText = nil
            if postProcessor != nil {
                await processVoiceCommand(
                    selectedText: selectedText, command: rawText, targetContext: targetContext, sessionID: sessionID
                )
                return
            }
        }

        if translationMode != .off {
            await processAutoTranslation(
                rawText: rawText, target: translationMode, targetContext: targetContext, sessionID: sessionID
            )
            return
        }

        switch mode {
        case .autoRaw:
            let dictionary = await resolveDictionaryEntries()
            guard isSessionActive(sessionID) else { return }
            let expandedText = SnippetReplacer.apply(to: rawText, entries: dictionary)
            await insertAndRecordHistory(
                DictationOutcome(finalText: expandedText, rawText: rawText, usedAI: false),
                into: targetContext, sessionID: sessionID
            )
        case .autoAI:
            await processAutoAI(rawText: rawText, targetContext: targetContext, sessionID: sessionID)
        case .askInHUD:
            await beginReviewChoice(rawText: rawText, targetContext: targetContext, sessionID: sessionID)
        }
    }

    func processAutoAI(
        rawText: String,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard let processor = postProcessor else {
            await insertAndRecordHistory(
                DictationOutcome(finalText: rawText, rawText: rawText, usedAI: false),
                into: targetContext,
                sessionID: sessionID
            )
            return
        }

        setState(.polishing)
        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(sessionID) else { return }
        let expandedRaw = SnippetReplacer.apply(to: rawText, entries: dictionary)

        let aiResult = await Self.executePostProcessor(
            processor,
            rawText: expandedRaw,
            context: targetContext,
            dictionary: dictionary
        )
        guard isSessionActive(sessionID) else { return }

        await insertAndRecordHistory(
            DictationOutcome(
                finalText: aiResult ?? expandedRaw,
                rawText: rawText,
                usedAI: aiResult != nil,
                aiFallbackUsed: aiResult == nil
            ),
            into: targetContext,
            sessionID: sessionID
        )
    }

    private func insertRawTextBeforeReview(
        _ rawText: String,
        into targetContext: AppContext,
        sessionID: UInt64
    ) async -> Bool {
        setState(.inserting)
        do {
            try await textInjector.insert(rawText, into: targetContext)
            return isSessionActive(sessionID)
        } catch is CancellationError {
            return false
        } catch DictationError.cancelled {
            return false
        } catch {
            guard isSessionActive(sessionID) else { return false }
            resetStartFlags(for: sessionID)
            setState(.error(Self.mapError(error) { .insertionFailed($0) }))
            return false
        }
    }

    func beginReviewChoice(
        rawText: String,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID) else { return }

        // Insert raw text immediately so the user sees it right away before deciding
        // whether to keep it as-is or replace it with an AI-improved version.
        guard await insertRawTextBeforeReview(rawText, into: targetContext, sessionID: sessionID) else {
            return
        }

        guard let processor = postProcessor else {
            pendingReview = PendingReview(
                sessionID: sessionID,
                rawText: rawText,
                targetContext: targetContext,
                aiPreview: nil,
                isAIPreparing: false
            )
            setState(
                .awaitingReview(
                    rawText: rawText,
                    aiPreview: nil,
                    isAIPreparing: false,
                    aiUnavailableReason: "AI is disabled"
                )
            )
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

        speculativeAITask?.cancel()
        speculativeAITask = Task<String?, Never> { [weak self] in
            guard let self else { return nil }
            let dictionary = await self.resolveDictionaryEntries()
            guard !Task.isCancelled, await self.isSessionActive(sessionID) else {
                return nil
            }
            let expandedRaw = SnippetReplacer.apply(to: rawText, entries: dictionary)
            let aiText = await Self.executePostProcessor(
                processor,
                rawText: expandedRaw,
                context: targetContext,
                dictionary: dictionary
            )
            await self.finishSpeculativeAI(aiText, sessionID: sessionID)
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
        setState(
            .awaitingReview(
                rawText: review.rawText,
                aiPreview: aiText,
                isAIPreparing: false,
                aiUnavailableReason: aiText == nil ? "AI unavailable" : nil
            )
        )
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
        let shouldWhisperTranslate = base.translateToEnglish || (translationMode == .toEnglish && postProcessor == nil)
        guard base.initialPrompt == nil, let historyStore else {
            return STTContext(
                languageHint: base.languageHint,
                initialPrompt: base.initialPrompt,
                includeTimestamps: base.includeTimestamps,
                translateToEnglish: shouldWhisperTranslate
            )
        }
        let prompt = try? await historyStore.whisperInitialPrompt()
        return STTContext(
            languageHint: base.languageHint,
            initialPrompt: prompt,
            includeTimestamps: base.includeTimestamps,
            translateToEnglish: shouldWhisperTranslate
        )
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
        _ outcome: DictationOutcome,
        into targetContext: AppContext,
        sessionID: UInt64,
        replaceExisting: Bool = false
    ) async {
        setState(.inserting)

        do {
            if replaceExisting {
                try await textInjector.replaceLastInsertion(with: outcome.finalText, into: targetContext)
            } else {
                try await textInjector.insert(outcome.finalText, into: targetContext)
            }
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

        await recordHistoryAndFinish(outcome, into: targetContext, sessionID: sessionID)
    }

    func recordHistoryAndFinish(
        _ outcome: DictationOutcome,
        into targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID) else { return }

        if let historyStore {
            let entry = DictationHistoryEntry(
                rawText: outcome.rawText,
                finalText: outcome.finalText,
                usedAI: outcome.usedAI,
                appName: targetContext.appName,
                appBundleIdentifier: targetContext.bundleIdentifier
            )
            try? await historyStore.appendHistoryEntry(entry)
        }

        guard isSessionActive(sessionID) else { return }
        resetStartFlags(for: sessionID)
        setState(
            .done(
                preview: Self.makePreview(from: outcome.finalText),
                aiFallbackUsed: outcome.aiFallbackUsed
            )
        )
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
