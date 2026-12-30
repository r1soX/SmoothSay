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
    let micTrackURL: URL?
    let systemTrackURL: URL?
    let autoExportFormat: TranscriptExportFormat?
    var status: Status = .queued
    var text: String = ""
    var segments: [TranscriptSegment] = []
    var duration: TimeInterval = 0
    var aiSummary: String?
    var aiSummaryTemplate: MeetingAITemplate = .summary
    var isSummarizing = false
    var aiAnswer: String?
    var isAnswering = false
    var aiError: String?

    var fileName: String { url.lastPathComponent }

    init(
        id: UUID = UUID(),
        url: URL,
        micTrackURL: URL? = nil,
        systemTrackURL: URL? = nil,
        autoExportFormat: TranscriptExportFormat? = nil
    ) {
        self.id = id
        self.url = url
        self.micTrackURL = micTrackURL
        self.systemTrackURL = systemTrackURL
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

    func enqueueMeetingRecording(_ result: MeetingRecordingResult) {
        let item = FileTranscriptionItem(
            url: result.mixedURL,
            micTrackURL: result.micTrackURL,
            systemTrackURL: result.systemTrackURL
        )
        fileQueue.append(item)
        selectedFileItemID = item.id
        startFileQueueIfNeeded()
    }

    func clearFileAIOutput(id: UUID, clearSummary: Bool, clearAnswer: Bool) {
        guard let idx = fileQueue.firstIndex(where: { $0.id == id }) else { return }
        if clearSummary { fileQueue[idx].aiSummary = nil }
        if clearAnswer { fileQueue[idx].aiAnswer = nil }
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
        let store = historyStore
        let item = fileQueue.first(where: { $0.id == id })

        do {
            let prompt = try? await store?.whisperInitialPrompt()
            let sttContext = STTContext(
                languageHint: selectedLanguage.sttLanguageHint,
                initialPrompt: prompt,
                includeTimestamps: true,
                translateToEnglish: translateFilesToEnglish
            )
            let transcript: TranscriptResult
            if let micURL = item?.micTrackURL, let sysURL = item?.systemTrackURL,
               FileManager.default.fileExists(atPath: micURL.path),
               FileManager.default.fileExists(atPath: sysURL.path) {
                transcript = try await transcribeDualTrackMeeting(micURL: micURL, sysURL: sysURL, context: sttContext)
            } else {
                let buffer = try await Task.detached(priority: .userInitiated) {
                    try await AudioFileDecoder.decodeTo16kHzMono(url: url)
                }.value
                try Task.checkCancellation()
                transcript = try await localSTTAdapter.transcribe(buffer, context: sttContext)
                try Task.checkCancellation()
            }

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

    private func transcribeDualTrackMeeting(
        micURL: URL,
        sysURL: URL,
        context: STTContext
    ) async throws -> TranscriptResult {
        defer {
            try? FileManager.default.removeItem(at: micURL)
            try? FileManager.default.removeItem(at: sysURL)
        }
        let micBuffer = try await Task.detached(priority: .userInitiated) {
            try await AudioFileDecoder.decodeTo16kHzMono(url: micURL)
        }.value
        let sysBuffer = try await Task.detached(priority: .userInitiated) {
            try await AudioFileDecoder.decodeTo16kHzMono(url: sysURL)
        }.value
        try Task.checkCancellation()

        let micResult = try await localSTTAdapter.transcribe(micBuffer, context: context)
        try Task.checkCancellation()
        let sysResult = try await localSTTAdapter.transcribe(sysBuffer, context: context)
        try Task.checkCancellation()

        let merged = MeetingTranscriptMerger.merge(
            micSegments: micResult.segments,
            systemSegments: sysResult.segments,
            micLabel: uiLanguage.localized("Вы", "You"),
            systemLabel: uiLanguage.localized("Собеседник", "Other")
        )
        return TranscriptResult(
            text: MeetingTranscriptMerger.plainText(from: merged),
            duration: max(micResult.duration, sysResult.duration),
            engineName: micResult.engineName,
            segments: merged
        )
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
}
