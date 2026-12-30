import Foundation
import SmoothSayCore

extension AppViewModel {
    private func boundedTranscriptForLocalAI(_ text: String, maxChars: Int = 4_800) -> String {
        guard text.count > maxChars else { return text }
        let prefix = text.prefix(maxChars)
        return "\(prefix)\n\n[… truncated to fit local AI context …]"
    }

    func summarizeFileItem(id: UUID, template: MeetingAITemplate = .summary) {
        guard let idx = fileQueue.firstIndex(where: { $0.id == id }),
              !fileQueue[idx].text.isEmpty,
              isLocalAIReady else {
            return
        }

        let transcript = boundedTranscriptForLocalAI(fileQueue[idx].text)
        let instruction = template.systemPrompt(isRussian: uiLanguage == .russian)
        let prompt = "\(instruction)\n\n\(transcript)"

        fileQueue[idx].isSummarizing = true
        fileQueue[idx].aiSummaryTemplate = template
        fileQueue[idx].aiError = nil
        let adapter = localLlamaAdapter

        fileAITask?.cancel()
        fileAITask = Task { @MainActor [weak self] in
            defer {
                if let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) {
                    self?.fileQueue[currentIdx].isSummarizing = false
                }
            }
            do {
                let summary = try await adapter.process(
                    prompt,
                    context: AppContext(bundleIdentifier: nil, appName: "SmoothSay", category: .notes),
                    dictionary: []
                )
                guard !Task.isCancelled,
                      let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) else {
                    return
                }
                self?.fileQueue[currentIdx].aiSummary = summary
            } catch is CancellationError {
                return
            } catch {
                if let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) {
                    self?.fileQueue[currentIdx].aiError = error.localizedDescription
                }
            }
        }
    }

    func askAI(question: String, forFileItemID id: UUID) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = fileQueue.firstIndex(where: { $0.id == id }),
              !fileQueue[idx].text.isEmpty,
              isLocalAIReady else {
            return
        }

        let transcript = boundedTranscriptForLocalAI(fileQueue[idx].text)
        let prompt = uiLanguage == .russian
            ? "Ответь кратко и точно на вопрос, опираясь только на расшифровку ниже.\n"
                + "Вопрос: \(trimmed)\n\nРасшифровка:\n\(transcript)"
            : "Answer the question concisely using only the transcript below.\n"
                + "Question: \(trimmed)\n\nTranscript:\n\(transcript)"

        fileQueue[idx].isAnswering = true
        fileQueue[idx].aiError = nil
        let adapter = localLlamaAdapter

        fileAITask?.cancel()
        fileAITask = Task { @MainActor [weak self] in
            defer {
                if let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) {
                    self?.fileQueue[currentIdx].isAnswering = false
                }
            }
            do {
                let answer = try await adapter.process(
                    prompt,
                    context: AppContext(bundleIdentifier: nil, appName: "SmoothSay", category: .notes),
                    dictionary: []
                )
                guard !Task.isCancelled,
                      let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) else {
                    return
                }
                self?.fileQueue[currentIdx].aiAnswer = answer
            } catch is CancellationError {
                return
            } catch {
                if let currentIdx = self?.fileQueue.firstIndex(where: { $0.id == id }) {
                    self?.fileQueue[currentIdx].aiError = error.localizedDescription
                }
            }
        }
    }
}
