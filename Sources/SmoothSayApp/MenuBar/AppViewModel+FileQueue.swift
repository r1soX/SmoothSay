import AppKit
import Foundation
import SmoothSayCore
import UniformTypeIdentifiers

/// Represents a single audio or video file in SmoothSay's batch transcription queue.
struct FileTranscriptionItem: Identifiable, Sendable {
    enum Status: Equatable, Sendable {
        case queued
        case transcribing
        case completed
        case failed(String)
    }

    let id: UUID
    let url: URL
    let autoExportFormat: TranscriptExportFormat?
    var status: Status = .queued
    var text: String = ""
    var segments: [TranscriptSegment] = []
    var duration: TimeInterval = 0
    var aiSummary: String?
    var isSummarizing = false
    var aiAnswer: String?
    var isAnswering = false
    var aiError: String?

    var fileName: String { url.lastPathComponent }

    init(id: UUID = UUID(), url: URL, autoExportFormat: TranscriptExportFormat? = nil) {
        self.id = id
        self.url = url
        self.autoExportFormat = autoExportFormat
    }
}

extension AppViewModel {
    var selectedFileItem: FileTranscriptionItem? {
        if let id = selectedFileItemID, let match = fileQueue.first(where: { $0.id == id }) {
            return match
        }
        return fileQueue.first
    }

    func enqueueFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let newItems = urls.map { FileTranscriptionItem(url: $0) }
        fileQueue.append(contentsOf: newItems)
        if selectedFileItemID == nil {
            selectedFileItemID = newItems.first?.id
        }
        startFileQueueIfNeeded()
    }

    func removeFileItem(id: UUID) {
        fileQueue.removeAll { $0.id == id }
        if selectedFileItemID == id {
            selectedFileItemID = fileQueue.first?.id
        }
    }

    func retryFileItem(id: UUID) {
        guard let idx = fileQueue.firstIndex(where: { $0.id == id }) else { return }
        fileQueue[idx].status = .queued
        fileQueue[idx].aiError = nil
        startFileQueueIfNeeded()
    }

    func clearFinishedFiles() {
        fileQueue.removeAll { item in
            if case .completed = item.status { return true }
            if case .failed = item.status { return true }
            return false
        }
        if let id = selectedFileItemID, !fileQueue.contains(where: { $0.id == id }) {
            selectedFileItemID = fileQueue.first?.id
        }
    }

    func startFileQueueIfNeeded() {
        guard fileQueueTask == nil else { return }
        fileQueueTask = Task { @MainActor [weak self] in
            defer { self?.fileQueueTask = nil }
            await self?.runFileQueueLoop()
        }
    }

    private func runFileQueueLoop() async {
        while !Task.isCancelled {
            guard let nextIndex = fileQueue.firstIndex(where: { $0.status == .queued }) else {
                break
            }
            let itemID = fileQueue[nextIndex].id
            let fileURL = fileQueue[nextIndex].url
            fileQueue[nextIndex].status = .transcribing
            if selectedFileItemID == nil {
                selectedFileItemID = itemID
            }

            await transcribeQueuedItem(id: itemID, url: fileURL)
        }
    }

    private func transcribeQueuedItem(id: UUID, url: URL) async {
        let languageHint = selectedLanguage.sttLanguageHint
        let translate = translateFilesToEnglish
        let adapter = whisperAdapter
        let store = historyStore

        do {
            let buffer = try await Task.detached(priority: .userInitiated) {
                try await AudioFileDecoder.decodeTo16kHzMono(url: url)
            }.value
            try Task.checkCancellation()

            let prompt = try? await store?.whisperInitialPrompt()
            let transcript = try await adapter.transcribe(
                buffer,
                context: STTContext(
                    languageHint: languageHint,
                    initialPrompt: prompt,
                    includeTimestamps: true,
                    translateToEnglish: translate
                )
            )
            try Task.checkCancellation()

            let entries = (try? await store?.listDictionaryEntries()) ?? []
            applyCompletedTranscript(transcript, entries: entries, toItemID: id)
        } catch is CancellationError {
            return
        } catch {
            if let idx = fileQueue.firstIndex(where: { $0.id == id }) {
                fileQueue[idx].status = .failed(error.localizedDescription)
            }
        }
    }

    private func applyCompletedTranscript(
        _ transcript: TranscriptResult,
        entries: [DictionaryEntry],
        toItemID id: UUID
    ) {
        let expandedSegments = transcript.segments.map { segment in
            TranscriptSegment(
                id: segment.id,
                startSeconds: segment.startSeconds,
                endSeconds: segment.endSeconds,
                text: SnippetReplacer.apply(to: segment.text, entries: entries)
            )
        }
        let rawJoined = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let expandedText = SnippetReplacer.apply(to: rawJoined, entries: entries)

        guard let idx = fileQueue.firstIndex(where: { $0.id == id }) else { return }
        if expandedText.isEmpty {
            fileQueue[idx].status = .failed(
                uiLanguage.localized("В файле не удалось распознать речь.", "No speech detected in the file.")
            )
        } else {
            fileQueue[idx].text = expandedText
            fileQueue[idx].segments = expandedSegments
            fileQueue[idx].duration = transcript.duration
            fileQueue[idx].status = .completed

            if let autoFormat = fileQueue[idx].autoExportFormat {
                let targetURL = siblingExportURL(for: fileQueue[idx], format: autoFormat)
                writeExportData(for: fileQueue[idx], format: autoFormat, to: targetURL)
            }
        }
    }

    private func siblingExportURL(for item: FileTranscriptionItem, format: TranscriptExportFormat) -> URL {
        item.url.deletingPathExtension().appendingPathExtension(format.fileExtension)
    }

    private func writeExportData(for item: FileTranscriptionItem, format: TranscriptExportFormat, to destination: URL) {
        let stem = item.url.deletingPathExtension().lastPathComponent
        let data: Data
        switch format {
        case .txt:
            let content = TranscriptExporter.formatPlainText(
                text: item.text, segments: item.segments, includeTimestamps: true
            )
            data = Data(content.utf8)
        case .md:
            let content = TranscriptExporter.formatMarkdown(
                title: stem, text: item.text, segments: item.segments, summary: item.aiSummary
            )
            data = Data(content.utf8)
        case .srt:
            data = Data(TranscriptExporter.formatSRT(segments: item.segments, fallbackText: item.text).utf8)
        case .vtt:
            data = Data(TranscriptExporter.formatVTT(segments: item.segments, fallbackText: item.text).utf8)
        case .pdf:
            data = TranscriptExporter.renderPDFData(
                title: stem, text: item.text, segments: item.segments, summary: item.aiSummary
            )
        }
        try? data.write(to: destination, options: .atomic)
    }

    func exportFileItem(_ item: FileTranscriptionItem, format: TranscriptExportFormat) {
        let panel = NSSavePanel()
        let stem = item.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(stem).\(format.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let data: Data
        switch format {
        case .txt:
            let content = TranscriptExporter.formatPlainText(
                text: item.text,
                segments: item.segments,
                includeTimestamps: true
            )
            data = Data(content.utf8)
        case .md:
            let content = TranscriptExporter.formatMarkdown(
                title: stem,
                text: item.text,
                segments: item.segments,
                summary: item.aiSummary
            )
            data = Data(content.utf8)
        case .srt:
            let content = TranscriptExporter.formatSRT(segments: item.segments, fallbackText: item.text)
            data = Data(content.utf8)
        case .vtt:
            let content = TranscriptExporter.formatVTT(segments: item.segments, fallbackText: item.text)
            data = Data(content.utf8)
        case .pdf:
            data = TranscriptExporter.renderPDFData(
                title: stem,
                text: item.text,
                segments: item.segments,
                summary: item.aiSummary
            )
        }

        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            if let idx = fileQueue.firstIndex(where: { $0.id == item.id }) {
                fileQueue[idx].aiError = error.localizedDescription
            }
        }
    }

    private func boundedTranscriptForLocalAI(_ text: String, maxChars: Int = 4_800) -> String {
        guard text.count > maxChars else { return text }
        let prefix = text.prefix(maxChars)
        return "\(prefix)\n\n[… truncated to fit local AI context …]"
    }

    func summarizeFileItem(id: UUID) {
        guard let idx = fileQueue.firstIndex(where: { $0.id == id }),
              !fileQueue[idx].text.isEmpty,
              isLocalAIReady else {
            return
        }

        let transcript = boundedTranscriptForLocalAI(fileQueue[idx].text)
        let prompt = uiLanguage == .russian
            ? "Сделай краткую структурированную выжимку (3–5 пунктов) и список задач (Action Items) "
                + "по следующей расшифровке. Отвечай на языке текста:\n\n\(transcript)"
            : "Write a concise executive summary (3–5 bullet points) and list of Action Items "
                + "for the following transcript. Respond in the same language:\n\n\(transcript)"

        fileQueue[idx].isSummarizing = true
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
