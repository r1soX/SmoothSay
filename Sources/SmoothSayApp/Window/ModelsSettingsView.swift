import SmoothSayCore
import SwiftUI

/// Catalog view for downloading, selecting, and deleting local `whisper.cpp` models.
struct ModelsSettingsView: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection

                if let errorMessage = viewModel.modelActionError {
                    errorBanner(message: errorMessage)
                }

                VStack(spacing: 12) {
                    ForEach(WhisperModelDescriptor.catalog) { model in
                        ModelCatalogRow(model: model, viewModel: viewModel)
                    }
                }
            }
            .padding(24)
        }
        .task {
            await viewModel.refreshDownloadedModels()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localized("Голосовые модели (Whisper)", "Whisper Models"))
                .font(.title2.bold())
            Text(
                localized(
                    "Модели работают 100% офлайн на вашем Mac (Apple Silicon) и хранятся в " +
                    "~/Library/Application Support/SmoothSay/Models (исключены из Time Machine).",
                    "Models run 100% locally on Apple Silicon and are stored in " +
                    "~/Library/Application Support/SmoothSay/Models (excluded from Time Machine backups)."
                )
            )
            .foregroundStyle(.secondary)
        }
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
            Spacer()
            Button(localized("Скрыть", "Dismiss")) {
                viewModel.modelActionError = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ModelCatalogRow: View {
    let model: WhisperModelDescriptor
    @Bindable var viewModel: AppViewModel

    private var isDownloaded: Bool {
        viewModel.isModelDownloaded(model)
    }

    private var isActive: Bool {
        isDownloaded && viewModel.activeModelDescriptor?.id == model.id
    }

    private var downloadProgress: Double? {
        viewModel.downloadProgress(for: model)
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(model.displayName)
                            .font(.headline)

                        if model.isRecommended {
                            badge(localized("Рекомендуется", "Recommended"), tint: .blue)
                        }
                        if isActive {
                            badge(localized("Активна", "Active"), tint: .green)
                        } else if isDownloaded {
                            badge(localized("Скачана", "Downloaded"), tint: .secondary)
                        }
                    }

                    Text("\(model.filename) · ~\(model.approximateSizeMB) \(localized("МБ", "MB"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                actionControls
            }

            if let progress = downloadProgress {
                HStack(spacing: 10) {
                    ProgressView(value: progress, total: 1.0)
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isActive ? Color.green.opacity(0.35) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        }
    }

    @ViewBuilder
    private var actionControls: some View {
        if downloadProgress != nil {
            Button(localized("Отмена", "Cancel"), role: .cancel) {
                viewModel.cancelDownload(for: model)
            }
        } else if isDownloaded {
            HStack(spacing: 8) {
                if !isActive {
                    Button(localized("Выбрать", "Use Model")) {
                        viewModel.selectModel(model)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Label(localized("Выбрана", "Selected"), systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.green)
                }

                Button(role: .destructive) {
                    Task {
                        await viewModel.deleteModel(model)
                    }
                } label: {
                    Label(localized("Удалить", "Delete"), systemImage: "trash")
                }
            }
        } else {
            Button {
                viewModel.downloadModel(model)
            } label: {
                Label(localized("Скачать", "Download"), systemImage: "arrow.down.circle")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
