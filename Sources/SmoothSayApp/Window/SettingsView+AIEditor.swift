import SmoothSayCore
import SwiftUI

/// Settings card for local AI editing behavior, writing style, and offline RU↔EN translation.
struct AIEditorSettingsCard: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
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
        VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
            aiEditorCard
            translationCard
        }
    }

    private var aiEditorCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(
                    localized("Локальный ИИ-редактор", "Local AI Editor"),
                    subtitle: localized(
                        "Убирает слова-паразиты, расставляет знаки препинания и работает 100% офлайн.",
                        "Removes filler words, fixes punctuation, and runs 100% offline on your Mac."
                    )
                ) {
                    if viewModel.isLocalAIReady {
                        Toggle(localized("Включить ИИ-редактор", "Enable AI Editor"), isOn: aiEnabledBinding)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }

                if viewModel.isLocalAIReady {
                    if viewModel.isAIEditorEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(localized("Режим вставки", "Insertion Behavior"))
                                .font(.subheadline.weight(.medium))
                            Picker(localized("Режим", "Behavior"), selection: aiModeBinding) {
                                Text(localized("Выбирать в HUD (1 клик)", "Choose in HUD (1-Click)"))
                                    .tag(PostProcessingMode.askInHUD)
                                Text(localized("Улучшать автоматически", "Polish Automatically"))
                                    .tag(PostProcessingMode.autoAI)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(localized("Стиль текста", "Writing Style"))
                                .font(.subheadline.weight(.medium))
                            Picker(localized("Стиль текста", "Writing Style"), selection: $viewModel.aiTone) {
                                Text(localized("Авто (по приложению)", "Auto (Per-App)"))
                                    .tag(PostProcessingTone.auto)
                                Text(localized("Естественный", "Natural"))
                                    .tag(PostProcessingTone.natural)
                                Text(localized("Деловой", "Professional"))
                                    .tag(PostProcessingTone.professional)
                                Text(localized("Краткий", "Concise"))
                                    .tag(PostProcessingTone.concise)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                        }
                    }

                    Divider()

                    HStack(spacing: 10) {
                        StatusPill(
                            viewModel.activeLLMModelDescriptor?.displayName ?? "Qwen",
                            tint: SmoothSayTheme.brandEmerald,
                            systemImage: "checkmark.circle.fill"
                        )
                        Spacer()
                        Button(localized("Управление моделями ИИ →", "Manage AI Models →")) {
                            viewModel.selectedTab = .models
                        }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                    }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.title3)
                            .foregroundStyle(SmoothSayTheme.brandEmerald)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                localized(
                                    "Локальная ИИ-модель ещё не установлена",
                                    "Local AI model is not installed yet"
                                )
                            )
                                .font(.subheadline.weight(.semibold))
                            Text(
                                localized(
                                    "Установите Qwen 1.5B или 3B в один клик во вкладке «Модели и ИИ».",
                                    "Install Qwen 1.5B or 3B in one click in the Models & AI tab."
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(localized("Установить в «Модели и ИИ»", "Install in Models & AI")) {
                            viewModel.selectedTab = .models
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private var translationCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(
                    localized("Автоперевод диктовки (RU ↔ EN)", "Auto-Translate Dictation (RU ↔ EN)"),
                    subtitle: localized(
                        "Перевод на английский работает через встроенный Whisper. " +
                        "Перевод на русский использует локальный ИИ.",
                        "Translating to English works natively via Whisper. " +
                        "Translating to Russian uses Local AI."
                    )
                )

                Picker(localized("Автоперевод", "Auto-Translate"), selection: $viewModel.translationMode) {
                    Text(localized("Выкл", "Off")).tag(TranslationMode.off)
                    Text(localized("→ Английский (RU→EN)", "→ English (RU→EN)")).tag(TranslationMode.toEnglish)
                    if viewModel.isLocalAIReady {
                        Text(localized("→ Русский (EN→RU)", "→ Russian (EN→RU)")).tag(TranslationMode.toRussian)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
        }
    }
}
