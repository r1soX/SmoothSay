import AppKit
import SmoothSayCore
import SwiftUI

/// Unified catalog for managing local `whisper.cpp` speech models and local Qwen AI models.
struct ModelsSettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var pendingWhisperDelete: WhisperModelDescriptor?
    @State private var pendingLLMDelete: LLMModelDescriptor?

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    private var totalStorageSummary: String {
        let whisperMB = WhisperModelDescriptor.catalog
            .filter { viewModel.isModelDownloaded($0) }
            .reduce(0) { $0 + $1.approximateSizeMB }
        let llmMB = LLMModelDescriptor.catalog
            .filter { viewModel.isLLMModelDownloaded($0) }
            .reduce(0) { $0 + $1.approximateSizeMB }
        let totalMB = whisperMB + llmMB
        if totalMB >= 1000 {
            let gigabytes = Double(totalMB) / 1000.0
            return String(format: "%.1f %@", gigabytes, localized("ГБ", "GB"))
        }
        return "\(totalMB) \(localized("МБ", "MB"))"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                headerSection

                if let errorMessage = viewModel.modelActionError ?? viewModel.llmActionError {
                    errorBanner(message: errorMessage)
                }

                whisperSection
                localLLMSection
            }
            .padding(SmoothSayTheme.pagePadding)
        }
        .task {
            await viewModel.refreshDownloadedModels()
            await viewModel.refreshDownloadedLLMModels()
        }
        .confirmationDialog(
            localized("Удалить речевую модель?", "Delete Speech Model?"),
            isPresented: Binding(
                get: { pendingWhisperDelete != nil },
                set: { if !$0 { pendingWhisperDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localized("Удалить", "Delete"), role: .destructive) {
                if let model = pendingWhisperDelete {
                    pendingWhisperDelete = nil
                    Task { await viewModel.deleteModel(model) }
                }
            }
            Button(localized("Отмена", "Cancel"), role: .cancel) {
                pendingWhisperDelete = nil
            }
        } message: {
            if let model = pendingWhisperDelete {
                Text(
                    localized(
                        "Файл \(model.displayName) (~\(model.approximateSizeMB) МБ) будет удалён с диска.",
                        "\(model.displayName) (~\(model.approximateSizeMB) MB) will be removed from disk."
                    )
                )
            }
        }
        .confirmationDialog(
            localized("Удалить ИИ-модель?", "Delete Local AI Model?"),
            isPresented: Binding(
                get: { pendingLLMDelete != nil },
                set: { if !$0 { pendingLLMDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localized("Удалить", "Delete"), role: .destructive) {
                if let model = pendingLLMDelete {
                    pendingLLMDelete = nil
                    Task { await viewModel.deleteLLMModel(model) }
                }
            }
            Button(localized("Отмена", "Cancel"), role: .cancel) {
                pendingLLMDelete = nil
            }
        } message: {
            if let model = pendingLLMDelete {
                Text(
                    localized(
                        "Файл \(model.displayName) (~\(model.approximateSizeMB) МБ) будет удалён с диска.",
                        "\(model.displayName) (~\(model.approximateSizeMB) MB) will be removed from disk."
                    )
                )
            }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(localized("Модели и ИИ", "Models & AI"))
                    .font(.title2.bold())
                Text(
                    localized(
                        "100% локально на Apple Silicon · На диске: \(totalStorageSummary) (без Time Machine)",
                        "100% local on Apple Silicon · On disk: \(totalStorageSummary) (excluded from Time Machine)"
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                revealModelsFolder()
            } label: {
                Label(localized("Показать в Finder", "Reveal in Finder"), systemImage: "folder")
            }
        }
    }

    private var whisperSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                localized("Распознавание речи (STT)", "Speech Recognition (STT)"),
                subtitle: localized(
                    "Выберите баланс между скоростью и точностью русской/английской речи.",
                    "Choose your balance between speed and multilingual accuracy."
                )
            )

            VStack(spacing: 10) {
                ForEach(WhisperModelDescriptor.catalog) { model in
                    WhisperModelRow(
                        model: model,
                        viewModel: viewModel,
                        onRequestDelete: { pendingWhisperDelete = model }
                    )
                }
            }
        }
    }

    private var localLLMSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                localized("Локальный ИИ-редактор и перевод (Qwen)", "Local AI Editor & Translation (Qwen)"),
                subtitle: localized(
                    "Для пунктуации, правки стиля, саммари встреч и перевода RU↔EN офлайн.",
                    "Powers punctuation cleanup, writing styles, meeting summaries, and offline RU↔EN translation."
                )
            )

            if let progress = viewModel.oneClickAISetupProgress {
                SurfaceCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(localized("Установка ИИ-движка и модели…", "Installing Local AI runtime & model…"))
                                .font(.callout.weight(.medium))
                            Spacer()
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button(localized("Отмена", "Cancel"), role: .cancel) {
                                viewModel.cancelOneClickAISetup()
                            }
                            .controlSize(.small)
                        }
                        ProgressView(value: progress, total: 1.0)
                    }
                }
            }

            VStack(spacing: 10) {
                ForEach(LLMModelDescriptor.catalog) { model in
                    LLMModelRow(
                        model: model,
                        viewModel: viewModel,
                        onRequestDelete: { pendingLLMDelete = model }
                    )
                }
            }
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
                viewModel.llmActionError = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(
            Color.red.opacity(0.10),
            in: RoundedRectangle(cornerRadius: SmoothSayTheme.innerRadius, style: .continuous)
        )
    }

    private func revealModelsFolder() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("SmoothSay/Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

private struct WhisperModelRow: View {
    let model: WhisperModelDescriptor
    @Bindable var viewModel: AppViewModel
    let onRequestDelete: () -> Void

    private var isDownloaded: Bool { viewModel.isModelDownloaded(model) }
    private var isActive: Bool { isDownloaded && viewModel.activeModelDescriptor?.id == model.id }
    private var downloadProgress: Double? { viewModel.downloadProgress(for: model) }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    private var guidanceHint: String {
        switch model.engineKind {
        case .tinyASR:
            return localized("Молниеносная на CPU (60× RT) · EN/RU/UK", "Blazing fast CPU (60× RT) · EN/RU/UK")
        case .parakeet:
            return localized("Точность NVIDIA · пунктуация · 25 языков", "NVIDIA accuracy · punctuation · 25 langs")
        case .whisper:
            if model.approximateSizeMB < 300 {
                return localized("Молниеносная · для простых фраз", "Ultra-fast · best for short notes")
            }
            if model.approximateSizeMB < 700 {
                return localized("Оптимальный баланс скорости и точности", "Best speed & accuracy balance for RU/EN")
            }
            return localized("Максимальная точность · больше памяти", "Highest accuracy · uses more RAM")
        }
    }

    var body: some View {
        SurfaceCard(padding: 14, borderTint: isActive ? SmoothSayTheme.brandEmerald.opacity(0.45) : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(model.displayName)
                                .font(.headline)
                            if model.engineKind == .tinyASR {
                                StatusPill("TinyASR · CPU", tint: .purple)
                            } else if model.engineKind == .parakeet {
                                StatusPill("NVIDIA · ONNX", tint: .green)
                            }
                            if model.isRecommended {
                                StatusPill(localized("Рекомендуется", "Recommended"), tint: .blue)
                            }
                            if isActive {
                                StatusPill(
                                    localized("Активна", "Active"),
                                    tint: SmoothSayTheme.brandEmerald,
                                    systemImage: "checkmark.circle.fill"
                                )
                            } else if isDownloaded {
                                StatusPill(localized("Скачана", "Downloaded"), tint: .secondary)
                            }
                        }
                        Text("\(guidanceHint) · ~\(model.approximateSizeMB) \(localized("МБ", "MB"))")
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
                }
                Button(role: .destructive, action: onRequestDelete) {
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
}

private struct LLMModelRow: View {
    let model: LLMModelDescriptor
    @Bindable var viewModel: AppViewModel
    let onRequestDelete: () -> Void

    private var isDownloaded: Bool { viewModel.isLLMModelDownloaded(model) }
    private var isActive: Bool {
        isDownloaded && viewModel.activeLLMModelDescriptor?.id == model.id && viewModel.helperExecutablePath != nil
    }
    private var isBusy: Bool { viewModel.oneClickAISetupProgress != nil }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    private var qualityHint: String {
        if model.approximateSizeMB < 1300 {
            return localized("Быстрая · отлично подходит для Mac 8 ГБ", "Fast · ideal for 8 GB Macs")
        }
        return localized(
            "Выше качество текста и перевода · для 16+ ГБ",
            "Higher writing & translation quality · 16+ GB"
        )
    }

    var body: some View {
        SurfaceCard(padding: 14, borderTint: isActive ? SmoothSayTheme.brandEmerald.opacity(0.45) : nil) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.displayName)
                            .font(.headline)
                        if isActive {
                            StatusPill(
                                localized("Активна", "Active"),
                                tint: SmoothSayTheme.brandEmerald,
                                systemImage: "checkmark.circle.fill"
                            )
                        } else if isDownloaded {
                            StatusPill(localized("Скачана", "Downloaded"), tint: .secondary)
                        }
                    }
                    Text("\(qualityHint) · ~\(model.approximateSizeMB) \(localized("МБ", "MB"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isDownloaded && viewModel.helperExecutablePath != nil {
                    HStack(spacing: 8) {
                        if !isActive {
                            Button(localized("Выбрать", "Use Model")) {
                                viewModel.selectLLMModel(model)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button(role: .destructive, action: onRequestDelete) {
                            Label(localized("Удалить", "Delete"), systemImage: "trash")
                        }
                    }
                } else {
                    Button {
                        viewModel.setupOneClickLocalAI(model: model)
                    } label: {
                        Label(localized("Установить", "Install"), systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                }
            }
        }
    }
}
