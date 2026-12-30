import SmoothSayCore
import SwiftUI

/// Card for recording meetings (microphone + macOS system audio via ScreenCaptureKit)
/// with pre-flight Screen Recording status and live recording pulse.
struct MeetingRecorderCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        SurfaceCard(borderTint: viewModel.isRecordingMeeting ? Color.red.opacity(0.45) : nil) {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(
                    localized("Запись созвона", "Meeting Recorder"),
                    subtitle: localized(
                        "Пишет ваш микрофон и системный звук (Zoom, Meet, Telegram, YouTube) и сразу расшифровывает.",
                        "Records your mic plus system audio (Zoom, Meet, Telegram, YouTube), then transcribes."
                    )
                ) {
                    recordButton
                }

                if viewModel.isRecordingMeeting {
                    activeRecordingRow
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(
                            localized(
                                "Захватывать системный звук Mac (собеседников)",
                                "Capture Mac system audio (other speakers)"
                            ),
                            isOn: $viewModel.meetingIncludeSystemAudio
                        )
                        .font(.callout)

                        if viewModel.meetingIncludeSystemAudio {
                            HStack(spacing: 8) {
                                StatusPill(
                                    viewModel.permissions.screenRecordingAuthorized
                                        ? localized("Запись экрана разрешена", "Screen Recording Granted")
                                        : localized("Нужна Запись экрана", "Screen Recording Needed"),
                                    tint: viewModel.permissions.screenRecordingAuthorized
                                        ? SmoothSayTheme.brandEmerald
                                        : .orange,
                                    systemImage: viewModel.permissions.screenRecordingAuthorized
                                        ? "checkmark.circle.fill"
                                        : "exclamationmark.circle.fill"
                                )

                                if !viewModel.permissions.screenRecordingAuthorized {
                                    Button(localized("Открыть настройки…", "Open Settings…")) {
                                        viewModel.openScreenRecordingSettings()
                                    }
                                    .buttonStyle(.link)
                                    .font(.caption)
                                }
                            }
                        }
                    }
                }

                if let error = viewModel.meetingError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var recordButton: some View {
        Button {
            viewModel.toggleMeetingRecording()
        } label: {
            Label(
                viewModel.isRecordingMeeting
                    ? localized("Остановить и расшифровать", "Stop & Transcribe")
                    : localized("Начать запись", "Record Meeting"),
                systemImage: viewModel.isRecordingMeeting ? "stop.circle.fill" : "record.circle"
            )
        }
        .buttonStyle(.borderedProminent)
        .tint(viewModel.isRecordingMeeting ? .red : .accentColor)
        .disabled(viewModel.downloadedModelIDs.isEmpty && !viewModel.isRecordingMeeting)
    }

    private var activeRecordingRow: some View {
        HStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 0.7)) { context in
                let isBright = Int(context.date.timeIntervalSinceReferenceDate / 0.7).isMultiple(of: 2)
                Circle()
                    .fill(Color.red.opacity(isBright ? 1.0 : 0.35))
                    .frame(width: 9, height: 9)
            }

            if let startedAt = viewModel.meetingStartedAt {
                TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
                    let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                        .font(.callout.weight(.semibold).monospacedDigit())
                }
            }

            Text(
                viewModel.meetingCapturedSystemAudio
                    ? localized("Микрофон + системный звук", "Microphone + System Audio")
                    : localized(
                        "Только микрофон (нет доступа к записи экрана)",
                        "Mic only (Screen Recording not granted)"
                    )
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer()

            if viewModel.meetingIncludeSystemAudio && !viewModel.meetingCapturedSystemAudio {
                Button(localized("Разрешить…", "Grant…")) {
                    viewModel.openScreenRecordingSettings()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            Color.red.opacity(0.09),
            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
        )
    }
}

/// Card for configuring an automatic Watch Folder with a spacious 2-row layout.
struct WatchFolderCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(
                    localized("Авто-папка (Watch Folder)", "Watch Folder"),
                    subtitle: localized(
                        "Новые аудио/видео файлы в папке автоматически расшифровываются и сохраняются рядом.",
                        "New audio/video files dropped into this folder are transcribed and saved alongside."
                    )
                ) {
                    if viewModel.watchFolderPath != nil {
                        Toggle(
                            localized("Включить авто-папку", "Enable Watch Folder"),
                            isOn: $viewModel.watchFolderEnabled
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }

                if let path = viewModel.watchFolderPath {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(
                                viewModel.watchFolderEnabled ? SmoothSayTheme.brandEmerald : .secondary
                            )
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .font(.callout.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: path))
                        } label: {
                            Label(localized("В Finder", "Finder"), systemImage: "arrow.up.forward.square")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        SmoothSayTheme.insetSurface,
                        in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
                    )
                }

                HStack(spacing: 10) {
                    Button(localized("Выбрать папку…", "Choose Folder…")) {
                        viewModel.chooseWatchFolder()
                    }
                    .buttonStyle(.bordered)

                    if viewModel.watchFolderPath != nil {
                        Picker(
                            localized("Формат экспорта", "Export Format"),
                            selection: $viewModel.watchFolderExportFormat
                        ) {
                            Text(".txt").tag(TranscriptExportFormat.txt)
                            Text(".srt").tag(TranscriptExportFormat.srt)
                            Text(".vtt").tag(TranscriptExportFormat.vtt)
                            Text(".md").tag(TranscriptExportFormat.md)
                            Text(".pdf").tag(TranscriptExportFormat.pdf)
                        }
                        .frame(width: 180)

                        if viewModel.watchFolderEnabled {
                            StatusPill(localized("Активна", "Watching"), tint: SmoothSayTheme.brandEmerald)
                        }

                        Spacer()

                        Button(localized("Сбросить", "Clear"), role: .destructive) {
                            viewModel.clearWatchFolder()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
        }
    }
}
