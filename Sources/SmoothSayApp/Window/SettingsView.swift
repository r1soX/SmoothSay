import SmoothSayCore
import SwiftUI

/// Unified application settings screen for UI language, dictation hotkey,
/// speech recognition language, and global dictation toggle.
struct SettingsView: View {
    @Bindable var viewModel: AppViewModel

    private var triggerSelection: Binding<HotkeyTrigger> {
        Binding(
            get: { viewModel.hotkeyConfig.trigger },
            set: { newTrigger in
                var updated = viewModel.hotkeyConfig
                updated.trigger = newTrigger
                viewModel.hotkeyConfig = updated
            }
        )
    }

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(localized("Настройки", "Settings"))
                        .font(.title2.bold())
                    Text(
                        localized(
                            "Выберите язык интерфейса, клавишу диктовки и язык распознавания речи.",
                            "Choose the app language, global dictation trigger, and speech recognition language."
                        )
                    )
                    .foregroundStyle(.secondary)
                }

                interfaceLanguageSection
                hotkeySection
                speechLanguageSection
                liveCaptionsSection
                activationSection
            }
            .padding(24)
        }
    }

    private var interfaceLanguageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Язык приложения", "App Interface Language"))
                .font(.headline)

            Picker(
                localized("Язык приложения", "App Interface Language"),
                selection: $viewModel.uiLanguage
            ) {
                ForEach(AppInterfaceLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(
                localized(
                    "Язык меню и всех разделов окна. Применяется мгновенно без перезапуска.",
                    "Language for menus and all app screens. Updates live without restarting."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var hotkeySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Клавиша диктовки", "Dictation Hotkey"))
                .font(.headline)

            Picker(localized("Клавиша", "Trigger"), selection: triggerSelection) {
                Text(localized("Правый Option (⌥) — по умолчанию", "Right Option (⌥) — Default"))
                    .tag(HotkeyTrigger.rightOption)
                Text(localized("Левый Option (⌥)", "Left Option (⌥)"))
                    .tag(HotkeyTrigger.leftOption)
                Text(localized("Fn / Глобус (🌐)", "Fn / Globe (🌐)"))
                    .tag(HotkeyTrigger.fn)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                Text(
                    localized(
                        "Совет для Fn / 🌐: если на Mac с Apple Silicon нажатие 🌐 открывает Эмодзи, " +
                        "выберите «Не выполнять действий» в Системных настройках → Клавиатура.",
                        "Fn / 🌐 tip: On Apple Silicon Macs, if pressing 🌐 opens Emoji or Apple Dictation, " +
                        "set \"Press 🌐 key to\" → \"Do Nothing\" in System Settings → Keyboard."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var speechLanguageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Язык распознавания речи", "Speech Recognition Language"))
                .font(.headline)

            Picker(
                localized("Язык распознавания", "Language"),
                selection: $viewModel.selectedLanguage
            ) {
                ForEach(DictationLanguage.allCases) { language in
                    Text(language.displayName(in: viewModel.uiLanguage)).tag(language)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(
                localized(
                    "Режим «Авто (RU + EN)» распознаёт смешанную русскую и английскую речь. " +
                    "Выбор одного языка повышает точность, если вы диктуете только на нём.",
                    "\"Auto (RU + EN)\" handles mixed Russian and English speech seamlessly. " +
                    "Selecting a single language focuses Whisper when dictating only in that language."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var liveCaptionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Живые субтитры в HUD", "Live HUD Captions"))
                .font(.headline)

            Picker(
                localized("Живые субтитры", "Live Captions"),
                selection: $viewModel.liveCaptionMode
            ) {
                ForEach(LiveCaptionMode.allCases) { mode in
                    Text(mode.displayName(in: viewModel.uiLanguage)).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(
                localized(
                    "Язык быстрого пословного предпросмотра во время записи " +
                    "(не влияет на финальное распознавание Whisper).",
                    "Language for instant word-by-word preview while speaking " +
                    "(does not affect final Whisper transcription)."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var activationSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(localized("Включить диктовку", "Enable Global Dictation"))
                    .font(.headline)
                Text(
                    localized(
                        "Приостановите или возобновите отслеживание клавиши, не выходя из SmoothSay.",
                        "Pause or resume the background hotkey listener without quitting SmoothSay."
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(localized("Включить диктовку", "Enable Global Dictation"), isOn: $viewModel.isEnabled)
                .labelsHidden()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
