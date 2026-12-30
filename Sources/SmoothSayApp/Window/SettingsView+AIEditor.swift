import SmoothSayCore
import SwiftUI

/// One-click local AI text editor card inside SettingsView:
/// downloads the local runtime and compact Qwen2.5 model automatically with zero server setup.
struct AIEditorSettingsCard: View {
    @Bindable var viewModel: AppViewModel
    @State private var selectedPresetID: String = LLMModelDescriptor.catalog.last?.id
        ?? LLMModelDescriptor.defaultModel.id

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    private var selectedPreset: LLMModelDescriptor {
        LLMModelDescriptor.catalog.first(where: { $0.id == selectedPresetID })
            ?? LLMModelDescriptor.defaultModel
    }

    private var aiEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isAIEditorEnabled },
            set: { viewModel.setAIEditorEnabled($0) }
        )
    }

    private var aiModeBinding: Binding<PostProcessingMode> {
        Binding(
            get: { viewModel.aiSettings.mode == .autoAI ? .autoAI : .askInHUD },
            set: { viewModel.setAIEditorMode($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Локальный ИИ-редактор", "Local AI Editor"))
                        .font(.headline)
                    Text(
                        localized(
                            "Убирает слова-паразиты, расставляет знаки препинания и работает полностью офлайн на Mac.",
                            "Removes filler words, fixes punctuation, and runs 100% offline on your Mac."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if viewModel.isLocalAIReady {
                    Toggle(localized("Включить ИИ-редактор", "Enable AI Editor"), isOn: aiEnabledBinding)
                        .labelsHidden()
                }
            }

            if let progress = viewModel.oneClickAISetupProgress {
                downloadingContent(progress: progress)
            } else if viewModel.isLocalAIReady {
                readyContent
            } else {
                setupContent
            }

            if let error = viewModel.llmActionError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .onAppear {
            if let active = viewModel.activeLLMModelDescriptor {
                selectedPresetID = active.id
            }
        }
    }

    private var setupContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(localized("Модель", "Model"), selection: $selectedPresetID) {
                ForEach(LLMModelDescriptor.catalog) { model in
                    Text(presetLabel(for: model)).tag(model.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Button {
                viewModel.setupOneClickLocalAI(model: selectedPreset)
            } label: {
                Label(
                    localized(
                        "Скачать и включить ИИ-редактор (~\(selectedPreset.approximateSizeMB) МБ)",
                        "Download & Enable AI Editor (~\(selectedPreset.approximateSizeMB) MB)"
                    ),
                    systemImage: "sparkles"
                )
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func downloadingContent(progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: progress)
            HStack {
                Text(
                    localized(
                        "Установка локального ИИ-редактора… \(Int((progress * 100).rounded()))%",
                        "Installing local AI editor… \(Int((progress * 100).rounded()))%"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer()

                Button(localized("Отмена", "Cancel")) {
                    viewModel.cancelOneClickAISetup()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var readyContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.isAIEditorEnabled {
                Picker(localized("Режим работы", "Behavior"), selection: aiModeBinding) {
                    Text(localized("Вставить и спросить в HUD", "Insert & Ask in HUD"))
                        .tag(PostProcessingMode.askInHUD)
                    Text(localized("Улучшать автоматически", "Improve Automatically"))
                        .tag(PostProcessingMode.autoAI)
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Picker(localized("Стиль текста", "Writing Style"), selection: $viewModel.aiTone) {
                    Text(localized("Авто", "Auto")).tag(PostProcessingTone.auto)
                    Text(localized("Естественный", "Natural")).tag(PostProcessingTone.natural)
                    Text(localized("Деловой", "Professional")).tag(PostProcessingTone.professional)
                    Text(localized("Краткий", "Concise")).tag(PostProcessingTone.concise)
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("Автоперевод диктовки (RU ↔ EN)", "Auto-Translate Dictation (RU ↔ EN)"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker(localized("Автоперевод", "Auto-Translate"), selection: $viewModel.translationMode) {
                        Text(localized("Выкл (кнопка в HUD)", "Off (HUD button)")).tag(TranslationMode.off)
                        Text(localized("→ English", "→ English")).tag(TranslationMode.toEnglish)
                        Text(localized("→ Русский", "→ Russian")).tag(TranslationMode.toRussian)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }
            }

            HStack {
                if let active = viewModel.activeLLMModelDescriptor {
                    Label(
                        localized(
                            "Установлена модель: \(presetLabel(for: active))",
                            "Installed model: \(presetLabel(for: active))"
                        ),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.green)

                    Spacer()

                    Button(role: .destructive) {
                        Task {
                            viewModel.setAIEditorEnabled(false)
                            await viewModel.deleteLLMModel(active)
                        }
                    } label: {
                        Text(localized("Удалить модель", "Delete Model"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func presetLabel(for model: LLMModelDescriptor) -> String {
        if model.id.contains("1.5b") {
            return localized("Быстрая (1.5B · ~1 ГБ)", "Fast (1.5B · ~1 GB)")
        }
        return localized("Точная (3B · ~1.9 ГБ)", "Accurate (3B · ~1.9 GB)")
    }
}
