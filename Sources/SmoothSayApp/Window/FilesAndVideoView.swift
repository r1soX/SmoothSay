import AppKit
import SmoothSayCore
import SwiftUI
import UniformTypeIdentifiers

private enum FilesWorkspaceTab: String, CaseIterable, Identifiable {
    case queue
    case meeting
    case watchFolder

    var id: String { rawValue }
}

/// Workspace tab for batch audio/video transcription, live meeting recording, and automatic Watch Folder.
struct FilesAndVideoView: View {
    @Bindable var viewModel: AppViewModel
    @State private var selectedTab: FilesWorkspaceTab = .queue
    @State private var isDropTargeted = false

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                headerSection
                subTabBar
            }
            .padding(.horizontal, SmoothSayTheme.pagePadding)
            .padding(.top, SmoothSayTheme.pagePadding)
            .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                    switch selectedTab {
                    case .queue:
                        queueWorkspace
                    case .meeting:
                        MeetingRecorderCard(viewModel: viewModel)
                    case .watchFolder:
                        WatchFolderCard(viewModel: viewModel)
                    }
                }
                .padding(SmoothSayTheme.pagePadding)
            }
        }
        .onChange(of: viewModel.isRecordingMeeting) { _, recording in
            if recording { selectedTab = .meeting }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(localized("Файлы и встречи", "Files & Meetings"))
                    .font(.title2.bold())
                Text(
                    localized(
                        "Пакетная расшифровка аудио/видео, запись созвонов и авто-папка с локальным ИИ.",
                        "Batch audio/video transcription, meeting recorder, and automatic watch folder."
                    )
                )
                .font(.caption)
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

    private var subTabBar: some View {
        Picker(localized("Режим", "Workspace Mode"), selection: $selectedTab) {
            Text(
                viewModel.fileQueue.isEmpty
                    ? localized("Очередь и текст", "Queue & Transcripts")
                    : localized("Очередь (\(viewModel.fileQueue.count))", "Queue (\(viewModel.fileQueue.count))")
            )
            .tag(FilesWorkspaceTab.queue)

            Text(
                viewModel.isRecordingMeeting
                    ? localized("● Запись созвона", "● Recording Meeting")
                    : localized("Запись созвона", "Meeting Recorder")
            )
            .tag(FilesWorkspaceTab.meeting)

            Text(
                viewModel.watchFolderEnabled && viewModel.watchFolderPath != nil
                    ? localized("Авто-папка (Вкл)", "Watch Folder (On)")
                    : localized("Авто-папка", "Watch Folder")
            )
            .tag(FilesWorkspaceTab.watchFolder)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var queueWorkspace: some View {
        dropZoneCard

        if !viewModel.fileQueue.isEmpty {
            queueSection
        }

        if let selected = viewModel.selectedFileItem {
            FileTranscriptDetailView(viewModel: viewModel, item: selected)
                .id(selected.id)
        }
    }

    private var dropZoneCard: some View {
        let isCompact = !viewModel.fileQueue.isEmpty
        return SurfaceCard(padding: isCompact ? 12 : 16) {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    if isCompact {
                        HStack(spacing: 10) {
                            Image(systemName: "film.stack")
                                .foregroundStyle(isDropTargeted ? SmoothSayTheme.brandEmerald : .secondary)
                            Text(
                                localized(
                                    "Перетащите ещё аудио или видео (.mp4, .mov, .m4a, .mp3, .wav, .ogg)",
                                    "Drop more audio or video files (.mp4, .mov, .m4a, .mp3, .wav, .ogg)"
                                )
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "film.stack")
                                .font(.title)
                                .foregroundStyle(isDropTargeted ? SmoothSayTheme.brandEmerald : .secondary)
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
                                        "Сначала скачайте модель Whisper во вкладке «Модели и ИИ».",
                                        "Download a Whisper model first in the Models & AI tab."
                                    )
                                )
                                .font(.caption)
                                .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                        .fill(isDropTargeted ? SmoothSayTheme.brandEmeraldSoft : SmoothSayTheme.insetSurface)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? SmoothSayTheme.brandEmerald : Color.secondary.opacity(0.28),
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
        }
    }

    private var queueSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    localized("Очередь (\(viewModel.fileQueue.count))", "Queue (\(viewModel.fileQueue.count))")
                ) {
                    Button(localized("Очистить готовые", "Clear Finished")) {
                        viewModel.clearFinishedFiles()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }

                LazyVStack(spacing: 6) {
                    ForEach(viewModel.fileQueue) { item in
                        queueRow(item)
                    }
                }
            }
        }
    }
}

private extension FilesAndVideoView {
    func queueRow(_ item: FileTranscriptionItem) -> some View {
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
            .help(localized("Убрать из очереди", "Remove from queue"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                .fill(isSelected ? SmoothSayTheme.brandEmeraldSoft : SmoothSayTheme.insetSurface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                .strokeBorder(isSelected ? SmoothSayTheme.brandEmerald.opacity(0.45) : .clear, lineWidth: 1)
        }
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
                .foregroundStyle(SmoothSayTheme.brandEmerald)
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
            selectedTab = .queue
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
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
                    selectedTab = .queue
                }
            }
        }
        return true
    }
}
