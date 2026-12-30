import Foundation

extension DictationOrchestrator {
    /// Translates the already-inserted raw STT text (auto-detecting RU <-> EN) and replaces it in place.
    public func chooseTranslate() async {
        guard case .awaitingReview = currentState,
              let review = pendingReview,
              review.sessionID == activeSessionID
        else {
            return
        }

        pendingReview = nil
        speculativeAITask?.cancel()
        speculativeAITask = nil

        guard let processor = postProcessor else {
            let outcome = DictationOutcome(
                finalText: review.rawText, rawText: review.rawText, usedAI: false, aiFallbackUsed: true
            )
            await recordHistoryAndFinish(outcome, into: review.targetContext, sessionID: review.sessionID)
            return
        }

        setState(.polishing)
        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(review.sessionID) else { return }

        let expandedRaw = SnippetReplacer.apply(to: review.rawText, entries: dictionary)
        let target = TranslationMode.suggestedTarget(for: expandedRaw)
        let translated = await Self.executeTranslator(
            processor, rawText: expandedRaw, target: target, context: review.targetContext, dictionary: dictionary
        )
        guard isSessionActive(review.sessionID) else { return }

        if let translated, translated != review.rawText {
            let outcome = DictationOutcome(finalText: translated, rawText: review.rawText, usedAI: true)
            await insertAndRecordHistory(
                outcome, into: review.targetContext, sessionID: review.sessionID, replaceExisting: true
            )
        } else {
            let outcome = DictationOutcome(
                finalText: review.rawText, rawText: review.rawText, usedAI: false, aiFallbackUsed: translated == nil
            )
            await recordHistoryAndFinish(outcome, into: review.targetContext, sessionID: review.sessionID)
        }
    }

    func processAutoTranslation(
        rawText: String,
        target: TranslationMode,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard let processor = postProcessor else {
            let dictionary = await resolveDictionaryEntries()
            guard isSessionActive(sessionID) else { return }
            let expandedRaw = SnippetReplacer.apply(to: rawText, entries: dictionary)
            await insertAndRecordHistory(
                DictationOutcome(finalText: expandedRaw, rawText: rawText, usedAI: false),
                into: targetContext,
                sessionID: sessionID
            )
            return
        }

        setState(.polishing)
        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(sessionID) else { return }
        let expandedRaw = SnippetReplacer.apply(to: rawText, entries: dictionary)

        let translated = await Self.executeTranslator(
            processor,
            rawText: expandedRaw,
            target: target,
            context: targetContext,
            dictionary: dictionary
        )
        guard isSessionActive(sessionID) else { return }

        await insertAndRecordHistory(
            DictationOutcome(
                finalText: translated ?? expandedRaw,
                rawText: rawText,
                usedAI: translated != nil,
                aiFallbackUsed: translated == nil
            ),
            into: targetContext,
            sessionID: sessionID
        )
    }

    static func executeTranslator(
        _ processor: any PostProcessorAdapter,
        rawText: String,
        target: TranslationMode,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async -> String? {
        do {
            let output = try await processor.translate(
                rawText,
                target: target,
                context: context,
                dictionary: dictionary
            )
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        } catch {
            return nil
        }
    }
}
