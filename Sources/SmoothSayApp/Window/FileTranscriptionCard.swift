import AppKit
import SmoothSayCore
import SwiftUI
import UniformTypeIdentifiers

/// Drag-and-drop card on the Overview screen for transcribing local audio files
/// (voice notes, `.m4a`, `.mp3`, `.wav`, `.ogg`) using the downloaded Whisper model.
struct FileTranscriptionCard: View {
    @Bindable var viewModel: AppViewModel
    @State private var isDropTargeted = false
    @State private var copiedResult = false

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("Расшифровка аудиофайлов", "Audio File Transcription"))
                    .font(.headline)
                Spacer()
                Button(localized("Выбрать файл…", "Choose File…")) {
                    pickAudioFile()
                }
                .disabled(viewModel.isTranscribingFile || viewModel.downloadedModelIDs.isEmpty)
            }

            dropZone

            if let error = viewModel.fileTranscriptionError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let result = viewModel.fileTranscriptionResult, !result.isEmpty {
                resultSection(result)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            if viewModel.isTranscribingFile {
                ProgressView()
                    .controlSize(.small)
                Text(
                    localized(
                        "Расшифровка \(viewModel.transcribingFileName ?? "файла")…",
                        "Transcribing \(viewModel.transcribingFileName ?? "audio file")…"
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                Image(systemName: "waveform.badge.plus")
                    .font(.title2)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                Text(
                    localized(
                        "Перетащите аудиофайл сюда (.m4a, .mp3, .wav, .ogg)",
                        "Drop an audio file here (.m4a, .mp3, .wav, .ogg)"
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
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
    }

    private func resultSection(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.body)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(text, forType: .string)
                    copiedResult = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copiedResult = false
                    }
                } label: {
                    Label(
                        copiedResult
                            ? localized("Скопировано", "Copied")
                            : localized("Скопировать текст", "Copy Text"),
                        systemImage: copiedResult ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(localized("Очистить", "Clear")) {
                    viewModel.fileTranscriptionResult = nil
                    viewModel.fileTranscriptionError = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func pickAudioFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio, .mpeg4Audio, .mp3, .wav]
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.transcribeAudioFile(at: url)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else {
            return false
        }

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
                viewModel.transcribeAudioFile(at: resolvedURL)
            }
        }
        return true
    }
}
