import AppKit
import SmoothSayCore
import SwiftUI

/// Displays a completed file transcript with timestamp toggle, multi-format export
/// (`.txt`, `.md`, `.srt`, `.vtt`, `.pdf`), local AI summary/action items, and Ask AI Q&A.
struct FileTranscriptDetailView: View {
    @Bindable var viewModel: AppViewModel
    let item: FileTranscriptionItem

    @State private var showTimestamps = true
    @State private var copied = false
    @State private var questionInput = ""

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(item.fileName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if item.status == .completed {
                    actionButtons
                }
            }

            switch item.status {
            case .queued:
                Text(localized("Файл ожидает своей очереди…", "Waiting in queue…"))
                    .foregroundStyle(.secondary)
            case .transcribing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(localized("Идёт локальная расшифровка Whisper…", "Transcribing locally with Whisper…"))
                        .foregroundStyle(.secondary)
                }
            case let .failed(reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case .completed:
                completedContent
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Button {
                let textToCopy = showTimestamps && !item.segments.isEmpty
                    ? TranscriptExporter.formatPlainText(
                        text: item.text,
                        segments: item.segments,
                        includeTimestamps: true
                    )
                    : item.text
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(textToCopy, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Label(
                    copied ? localized("Скопировано", "Copied") : localized("Копировать", "Copy"),
                    systemImage: copied ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Menu {
                ForEach(TranscriptExportFormat.allCases) { format in
                    Button(format.displayName) {
                        viewModel.exportFileItem(item, format: format)
                    }
                }
            } label: {
                Label(localized("Экспорт", "Export"), systemImage: "square.and.arrow.up")
            }
            .controlSize(.small)
        }
    }

    private var completedContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            aiToolsSection

            if !item.segments.isEmpty {
                Toggle(localized("Показывать таймкоды", "Show Timestamps"), isOn: $showTimestamps)
                    .font(.caption)
            }

            if showTimestamps && !item.segments.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(item.segments) { segment in
                        HStack(alignment: .top, spacing: 10) {
                            Text(TranscriptExporter.formatShortTimestamp(segment.startSeconds))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .trailing)
                            Text(segment.text)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(item.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var aiToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    viewModel.summarizeFileItem(id: item.id)
                } label: {
                    HStack(spacing: 6) {
                        if item.isSummarizing {
                            ProgressView().controlSize(.mini)
                        }
                        Label(
                            localized("✨ Саммари и задачи", "✨ Summary & Action Items"),
                            systemImage: "sparkles"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!viewModel.isLocalAIReady || item.isSummarizing || item.isAnswering)

                if !viewModel.isLocalAIReady {
                    Button(localized("Установить локальный ИИ →", "Install Local AI →")) {
                        viewModel.selectedTab = .settings
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if viewModel.isLocalAIReady {
                HStack(spacing: 8) {
                    TextField(
                        localized("Спросить ИИ по этому тексту…", "Ask AI about this transcript…"),
                        text: $questionInput
                    )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submitQuestion() }

                    Button(localized("Спросить", "Ask")) {
                        submitQuestion()
                    }
                    .buttonStyle(.bordered)
                    .disabled(
                        questionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || item.isAnswering
                            || item.isSummarizing
                    )
                }
            }

            if let error = item.aiError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let summary = item.aiSummary, !summary.isEmpty {
                aiResultBox(
                    title: localized("Саммари и задачи", "Summary & Action Items"),
                    body: summary
                )
            }

            if let answer = item.aiAnswer, !answer.isEmpty {
                aiResultBox(
                    title: localized("Ответ ИИ", "AI Answer"),
                    body: answer
                )
            }
        }
    }

    private func aiResultBox(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)
            Text(body)
                .font(.callout)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func submitQuestion() {
        let query = questionInput
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        questionInput = ""
        viewModel.askAI(question: query, forFileItemID: item.id)
    }
}
