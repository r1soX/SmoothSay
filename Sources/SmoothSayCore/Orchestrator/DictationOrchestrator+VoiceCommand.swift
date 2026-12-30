import Foundation

extension DictationOrchestrator {
    /// Applies a spoken editing instruction to currently selected text via the configured AI post-processor
    /// and replaces the selection in-place without clobbering it on error.
    func processVoiceCommand(
        selectedText: String,
        command: String,
        targetContext: AppContext,
        sessionID: UInt64
    ) async {
        guard isSessionActive(sessionID), let processor = postProcessor else { return }

        setState(.polishing)
        let dictionary = await resolveDictionaryEntries()
        guard isSessionActive(sessionID) else { return }

        do {
            let edited = try await processor.editSelectedText(
                selectedText,
                instruction: command,
                context: targetContext,
                dictionary: dictionary
            )
            guard isSessionActive(sessionID) else { return }
            let cleaned = edited.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                resetStartFlags(for: sessionID)
                setState(.error(.postProcessingFailed("AI returned empty replacement text.")))
                return
            }
            await insertAndRecordHistory(
                DictationOutcome(finalText: cleaned, rawText: "\(command) → \(selectedText)", usedAI: true),
                into: targetContext,
                sessionID: sessionID
            )
        } catch is CancellationError {
            return
        } catch {
            guard isSessionActive(sessionID) else { return }
            resetStartFlags(for: sessionID)
            setState(.error(.postProcessingFailed(error.localizedDescription)))
        }
    }
}
