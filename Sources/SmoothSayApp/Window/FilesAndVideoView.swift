import AppKit
import SmoothSayCore
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated tab for batch audio and video transcription (`.m4a`, `.mp3`, `.wav`, `.ogg`,
/// `.mp4`, `.mov`), timestamped export (`.srt`, `.vtt`, `.txt`, `.md`, `.pdf`), and local AI analysis.
struct FilesAndVideoView: View {
    @Bindable var viewModel: AppViewModel
    @State private var isDropTargeted = false

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                MeetingRecorderCard(viewModel: viewModel)
                dropZoneCard
                WatchFolderCard(viewModel: viewModel)

                if !viewModel.fileQueue.isEmpty {
                    queueSection
                }

                if let selected = viewModel.selectedFileItem {
                    FileTranscriptDetailView(viewModel: viewModel, item: selected)
                }
            }
            .padding(24)
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(localized("Файлы и видео", "Files & Video"))
                    .font(.title2.bold())
                Text(
                    localized(
                        "Перетащите один или несколько аудио/видео файлов для пакетной расшифровки " +
                        "с таймкодами, экспортом субтитров и ИИ-саммари.",
                        "Drop one or multiple audio/video files for batch transcription with " +
                        "timestamps, subtitle exports, and local AI summaries."
                    )
                )
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                pickMediaFiles()
            } label: {
                Label(localized("Добавить файлы…", "Add Files…"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.downloadedModelIDs.isEmpty)
        }
    }

    private var dropZoneCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 8) {
                Image(systemName: "film.stack")
                    .font(.title)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)

                Text(
                    localized(
                        "Перетащите аудио или видео сюда (.mp4, .mov, .m4a, .mp3, .wav, .ogg)",
                        "Drop audio or video files here (.mp4, .mov, .m4a, .mp3, .wav, .ogg)"
                    )
                )
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)

                if viewModel.downloadedModelIDs.isEmpty {
                    Text(
                        localized(
                            "Сначала скачайте модель Whisper во вкладке «Модели (Whisper)».",
                            "Download a Whisper model first in the Models tab."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            Toggle(
                localized(
                    "Переводить речь на английский (встроенный режим Whisper)",
                    "Translate speech to English (built-in Whisper mode)"
                ),
                isOn: $viewModel.translateFilesToEnglish
            )
            .font(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(localized("Очередь (\(viewModel.fileQueue.count))", "Queue (\(viewModel.fileQueue.count))"))
                    .font(.headline)
                Spacer()
                Button(localized("Очистить готовые", "Clear Finished")) {
                    viewModel.clearFinishedFiles()
                }
                .buttonStyle(.borderless)
            }

            VStack(spacing: 6) {
                ForEach(viewModel.fileQueue) { item in
                    queueRow(item)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func queueRow(_ item: FileTranscriptionItem) -> some View {
        let isSelected = viewModel.selectedFileItem?.id == item.id
        return HStack(spacing: 10) {
            statusIcon(for: item.status)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(statusLabel(for: item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if case .failed = item.status {
                Button {
                    viewModel.retryFileItem(id: item.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .help(localized("Повторить расшифровку", "Retry transcription"))
            }

            Button {
                viewModel.removeFileItem(id: item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectedFileItemID = item.id
        }
    }

    @ViewBuilder
    private func statusIcon(for status: FileTranscriptionItem.Status) -> some View {
        switch status {
        case .queued:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
        case .transcribing:
            ProgressView()
                .controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private func statusLabel(for item: FileTranscriptionItem) -> String {
        switch item.status {
        case .queued:
            return localized("В очереди…", "Queued…")
        case .transcribing:
            return localized("Расшифровка…", "Transcribing…")
        case .completed:
            let durationText = TranscriptExporter.formatShortTimestamp(item.duration)
            return localized("Готово · \(durationText)", "Done · \(durationText)")
        case let .failed(reason):
            return reason
        }
    }

    private func pickMediaFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .movie, .mpeg4Audio, .mpeg4Movie, .quickTimeMovie, .mp3, .wav]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            viewModel.enqueueFiles(panel.urls)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !matching.isEmpty else { return false }

        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    url
                } else {
                    nil
                }
                guard let resolvedURL else { return }
                Task { @MainActor in
                    viewModel.enqueueFiles([resolvedURL])
                }
            }
        }
        return true
    }
}
