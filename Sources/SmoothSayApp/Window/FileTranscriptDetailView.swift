import AppKit
import SmoothSayCore
import SwiftUI

/// Displays a completed file transcript with timestamp toggle, multi-format export feedback,
/// local AI summary/action items, and Ask AI Q&A with preserved question and copy actions.
struct FileTranscriptDetailView: View {
    @Bindable var viewModel: AppViewModel
    let item: FileTranscriptionItem

    @State private var showTimestamps = true
    @State private var copied = false
    @State private var exportedFormatName: String?
    @State private var questionInput = ""
    @State private var lastAskedQuestion: String?

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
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
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            if let exportedFormatName {
                StatusPill(
                    localized("Экспорт \(exportedFormatName)", "Exported \(exportedFormatName)"),
                    tint: SmoothSayTheme.brandEmerald,
                    systemImage: "checkmark"
                )
            }

            Button {
                let textToCopy = showTimestamps && !item.segments.isEmpty
                    ? TranscriptExporter.formatPlainText(
                        text: item.text,
                        segments: item.segments,
                        includeTimestamps: true
                    )
                    : item.text
                copyToClipboard(textToCopy)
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
                        exportedFormatName = format.rawValue.uppercased()
                        Task {
                            try? await Task.sleep(for: .seconds(2.0))
                            exportedFormatName = nil
                        }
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
                LazyVStack(alignment: .leading, spacing: 6) {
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
                .background(
                    .background,
                    in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                )
            } else {
                Text(item.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        .background,
                        in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                    )
            }
        }
    }

    private var aiToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                templateButton(.summary, title: localized("Саммари", "Summary"), icon: "sparkles", prominent: true)
                templateButton(.actionItems, title: localized("Задачи", "Action Items"), icon: "checklist")
                templateButton(.followUpEmail, title: localized("Письмо-итоги", "Follow-up Email"), icon: "envelope")

                if !viewModel.isLocalAIReady {
                    Spacer()
                    Button(localized("Установить локальный ИИ →", "Install Local AI →")) {
                        viewModel.selectedTab = .models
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
                AIOutputBox(
                    title: templateTitle(for: item.aiSummaryTemplate),
                    subtitle: nil,
                    text: summary,
                    uiLanguage: viewModel.uiLanguage,
                    onCopy: { copyToClipboard(summary) },
                    onClear: { viewModel.clearFileAIOutput(id: item.id, clearSummary: true, clearAnswer: false) }
                )
            }

            if let answer = item.aiAnswer, !answer.isEmpty {
                AIOutputBox(
                    title: localized("Ответ ИИ", "AI Answer"),
                    subtitle: lastAskedQuestion,
                    text: answer,
                    uiLanguage: viewModel.uiLanguage,
                    onCopy: { copyToClipboard(answer) },
                    onClear: { viewModel.clearFileAIOutput(id: item.id, clearSummary: false, clearAnswer: true) }
                )
            }
        }
    }

    @ViewBuilder
    private func templateButton(
        _ template: MeetingAITemplate,
        title: String,
        icon: String,
        prominent: Bool = false
    ) -> some View {
        let isBusy = item.isSummarizing && item.aiSummaryTemplate == template
        let button = Button {
            viewModel.summarizeFileItem(id: item.id, template: template)
        } label: {
            HStack(spacing: 5) {
                if isBusy {
                    ProgressView().controlSize(.mini)
                }
                Label(title, systemImage: icon)
            }
        }
        .controlSize(.small)
        .disabled(!viewModel.isLocalAIReady || item.isSummarizing || item.isAnswering)

        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private func templateTitle(for template: MeetingAITemplate) -> String {
        switch template {
        case .summary: localized("Краткое саммари", "Summary")
        case .actionItems: localized("Список задач (Action Items)", "Action Items")
        case .followUpEmail: localized("Письмо-итоги (Follow-up)", "Follow-up Email")
        }
    }

    private func submitQuestion() {
        let query = questionInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        lastAskedQuestion = query
        questionInput = ""
        viewModel.askAI(question: query, forFileItemID: item.id)
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

private struct AIOutputBox: View {
    let title: String
    let subtitle: String?
    let text: String
    let uiLanguage: AppInterfaceLanguage
    let onCopy: () -> Void
    let onClear: () -> Void

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SmoothSayTheme.brandEmerald)
                Spacer()
                Button {
                    onCopy()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(
                        copied
                            ? uiLanguage.localized("Скопировано", "Copied")
                            : uiLanguage.localized("Копировать", "Copy"),
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption2)
                }
                .buttonStyle(.borderless)

                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(uiLanguage.localized("Скрыть", "Clear"))
            }

            if let subtitle, !subtitle.isEmpty {
                Text("«\(subtitle)»")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(text)
                .font(.callout)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SmoothSayTheme.brandEmeraldSoft,
            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
        )
    }
}
