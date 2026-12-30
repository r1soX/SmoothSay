import SmoothSayCore
import SwiftUI

/// Unified application settings screen for UI language, microphone, sounds, launch at login,
/// dictation hotkey, speech recognition language, 1-click local AI editor, and global toggle.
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

    private var microphoneSelection: Binding<String> {
        Binding(
            get: { viewModel.selectedMicrophoneUID ?? "" },
            set: { newValue in
                viewModel.selectedMicrophoneUID = newValue.isEmpty ? nil : newValue
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { viewModel.launchAtLoginEnabled },
            set: { viewModel.setLaunchAtLogin($0) }
        )
    }

    func localized(_ ru: String, _ en: String) -> String {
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
                            "Язык, микрофон, клавиша диктовки, локальный ИИ-редактор и поведение приложения.",
                            "Language, microphone, dictation hotkey, local AI editor, and app behavior."
                        )
                    )
                    .foregroundStyle(.secondary)
                }

                interfaceLanguageSection
                HUDCustomizationSettingsCard(viewModel: viewModel)
                microphoneSection
                behaviorSection
                hotkeySection
                speechLanguageSection
                AIEditorSettingsCard(viewModel: viewModel)
                activationSection
            }
            .padding(24)
        }
        .onAppear {
            viewModel.refreshAvailableMicrophones()
            viewModel.launchAtLoginEnabled = LaunchAtLoginController.isEnabled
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
                    "Язык меню, HUD и всех разделов окна. Применяется мгновенно без перезапуска.",
                    "Language for menus, HUD, and all app screens. Updates live without restarting."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var microphoneSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("Микрофон", "Microphone"))
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.refreshAvailableMicrophones()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(localized("Обновить список микрофонов", "Refresh microphone list"))
            }

            Picker(localized("Микрофон", "Microphone"), selection: microphoneSelection) {
                Text(localized("Системный по умолчанию", "System Default")).tag("")
                ForEach(viewModel.availableMicrophones) { device in
                    Text(device.name).tag(device.uid)
                }
            }
            .labelsHidden()

            Text(
                localized(
                    "Если выбранный микрофон отключён (например, AirPods в кейсе), " +
                    "SmoothSay автоматически переключится на системный микрофон.",
                    "If the selected microphone is disconnected (e.g. AirPods in case), " +
                    "SmoothSay automatically falls back to the system default."
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var behaviorSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localized("Поведение", "Behavior"))
                .font(.headline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Запускать при входе в систему", "Launch at Login"))
                        .font(.subheadline.weight(.medium))
                    Text(
                        localized(
                            "Автоматически открывать SmoothSay в меню-баре после перезагрузки Mac.",
                            "Automatically start SmoothSay in the menu bar when you log in."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(localized("Запускать при входе в систему", "Launch at Login"), isOn: launchAtLoginBinding)
                    .labelsHidden()
            }

            if let error = viewModel.launchAtLoginError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Звуки начала и конца записи", "Recording Start/Stop Sounds"))
                        .font(.subheadline.weight(.medium))
                    Text(
                        localized(
                            "Тихий звуковой сигнал при старте и завершении диктовки.",
                            "Play a subtle sound cue when recording starts and stops."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    localized("Звуки начала и конца записи", "Recording Start/Stop Sounds"),
                    isOn: $viewModel.recordingSoundsEnabled
                )
                .labelsHidden()
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized("Приглушать звук во время диктовки", "Duck Audio While Dictating"))
                        .font(.subheadline.weight(.medium))
                    Text(
                        localized(
                            "Снижает громкость музыки и видео на время записи и возвращает обратно после.",
                            "Lowers system volume while recording and restores it automatically afterwards."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    localized("Приглушать звук во время диктовки", "Duck Audio While Dictating"),
                    isOn: $viewModel.duckAudioWhileDictating
                )
                .labelsHidden()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private extension SettingsView {
    var hotkeySection: some View {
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

            HotkeyRecorderButton(
                uiLanguage: viewModel.uiLanguage,
                currentTrigger: viewModel.hotkeyConfig.trigger
            ) { newTrigger in
                var updated = viewModel.hotkeyConfig
                updated.trigger = newTrigger
                viewModel.hotkeyConfig = updated
            }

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
