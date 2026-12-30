import SmoothSayCore
import SwiftUI

/// Card for recording meetings (microphone + macOS system audio via ScreenCaptureKit)
/// and automatically sending finished recordings into the transcription queue.
struct MeetingRecorderCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Запись созвона", "Meeting Recorder"))
                        .font(.headline)
                    Text(
                        localized(
                            "Пишет ваш микрофон и звук из Zoom, Meet, Telegram или YouTube, " +
                            "затем сразу расшифровывает с таймкодами.",
                            "Records your microphone plus system audio from Zoom, Meet, Telegram, " +
                            "or YouTube, then transcribes automatically."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                recordButton
            }

            if viewModel.isRecordingMeeting {
                activeRecordingRow
            } else {
                Toggle(
                    localized(
                        "Захватывать системный звук Mac (собеседников)",
                        "Capture Mac system audio (other speakers)"
                    ),
                    isOn: $viewModel.meetingIncludeSystemAudio
                )
                .font(.callout)
            }

            if let error = viewModel.meetingError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var recordButton: some View {
        Button {
            viewModel.toggleMeetingRecording()
        } label: {
            Label(
                viewModel.isRecordingMeeting
                    ? localized("Остановить и расшифровать", "Stop & Transcribe")
                    : localized("Начать запись созвона", "Record Meeting"),
                systemImage: viewModel.isRecordingMeeting ? "stop.circle.fill" : "record.circle"
            )
        }
        .buttonStyle(.borderedProminent)
        .tint(viewModel.isRecordingMeeting ? .red : .accentColor)
        .disabled(viewModel.downloadedModelIDs.isEmpty && !viewModel.isRecordingMeeting)
    }

    private var activeRecordingRow: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)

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
                Button(localized("Разрешить запись экрана…", "Grant Screen Recording…")) {
                    viewModel.openScreenRecordingSettings()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Card for configuring an automatic Watch Folder that transcribes new audio/video files
/// in the background and writes the exported transcript beside each file.
struct WatchFolderCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Авто-папка (Watch Folder)", "Watch Folder"))
                        .font(.headline)
                    Text(
                        localized(
                            "Новые аудио/видео файлы в выбранной папке автоматически расшифровываются " +
                            "в фоне и сохраняются рядом.",
                            "New audio/video files dropped into the chosen folder are automatically " +
                            "transcribed in the background and saved alongside."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.watchFolderPath != nil {
                    Toggle(localized("Включить авто-папку", "Enable Watch Folder"), isOn: $viewModel.watchFolderEnabled)
                        .labelsHidden()
                }
            }

            HStack(spacing: 10) {
                Button(localized("Выбрать папку…", "Choose Folder…")) {
                    viewModel.chooseWatchFolder()
                }
                .buttonStyle(.bordered)

                if let path = viewModel.watchFolderPath {
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Picker(localized("Формат", "Format"), selection: $viewModel.watchFolderExportFormat) {
                        Text(".txt").tag(TranscriptExportFormat.txt)
                        Text(".srt").tag(TranscriptExportFormat.srt)
                        Text(".vtt").tag(TranscriptExportFormat.vtt)
                        Text(".md").tag(TranscriptExportFormat.md)
                        Text(".pdf").tag(TranscriptExportFormat.pdf)
                    }
                    .labelsHidden()
                    .frame(width: 80)

                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(localized("Открыть папку в Finder", "Open folder in Finder"))

                    Button(localized("Сбросить", "Clear")) {
                        viewModel.clearWatchFolder()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
