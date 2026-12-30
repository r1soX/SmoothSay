import AppKit
import SmoothSayCore
import SwiftUI

private enum SettingsSubTab: String, CaseIterable, Identifiable {
    case dictation
    case aiAndTranslation
    case hud
    case general

    var id: String { rawValue }

    func title(in uiLanguage: AppInterfaceLanguage) -> String {
        switch self {
        case .dictation:
            return uiLanguage.localized("Диктовка", "Dictation")
        case .aiAndTranslation:
            return uiLanguage.localized("ИИ и перевод", "AI & Translation")
        case .hud:
            return "HUD"
        case .general:
            return uiLanguage.localized("Основные", "General")
        }
    }
}

/// Tabbed application settings organized into 4 focused sub-tabs so every view fits cleanly without scroll walls.
struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var selectedSubTab: SettingsSubTab = .dictation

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
            set: { viewModel.selectedMicrophoneUID = $0.isEmpty ? nil : $0 }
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
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(localized("Настройки", "Settings"))
                    .font(.title2.bold())

                Picker(localized("Раздел настроек", "Settings Section"), selection: $selectedSubTab) {
                    ForEach(SettingsSubTab.allCases) { tab in
                        Text(tab.title(in: viewModel.uiLanguage)).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, SmoothSayTheme.pagePadding)
            .padding(.top, SmoothSayTheme.pagePadding)
            .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: SmoothSayTheme.sectionSpacing) {
                    switch selectedSubTab {
                    case .dictation:
                        hotkeySection
                        speechLanguageSection
                        microphoneSection
                    case .aiAndTranslation:
                        AIEditorSettingsCard(viewModel: viewModel)
                    case .hud:
                        HUDCustomizationSettingsCard(viewModel: viewModel)
                    case .general:
                        interfaceLanguageSection
                        generalBehaviorSection
                    }
                }
                .padding(SmoothSayTheme.pagePadding)
            }
        }
        .onAppear {
            viewModel.refreshAvailableMicrophones()
            viewModel.launchAtLoginEnabled = LaunchAtLoginController.isEnabled
        }
    }

    private var hotkeySection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(localized("Клавиша диктовки", "Dictation Hotkey")) {
                    KeycapBadge(viewModel.hotkeyDisplayName)
                }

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
                            "Совет для Fn / 🌐: если нажатие 🌐 открывает Эмодзи, выберите «Не выполнять действий» " +
                            "в Системных настройках → Клавиатура.",
                            "Fn / 🌐 tip: If pressing 🌐 opens Emoji, set \"Press 🌐 key to\" → \"Do Nothing\" " +
                            "in System Settings → Keyboard."
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var speechLanguageSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(
                    localized("Язык распознавания речи", "Speech Recognition Language"),
                    subtitle: localized(
                        "«Авто (RU + EN)» понимает смешанную речь. Выбор одного языка ускоряет точность.",
                        "\"Auto (RU + EN)\" handles mixed speech. Picking one language focuses Whisper."
                    )
                )

                Picker(localized("Язык распознавания", "Language"), selection: $viewModel.selectedLanguage) {
                    ForEach(DictationLanguage.allCases) { language in
                        Text(language.displayName(in: viewModel.uiLanguage)).tag(language)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
        }
    }

    private var microphoneSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(localized("Микрофон и звук", "Microphone & Audio")) {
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

                Divider()

                settingsToggleRow(
                    title: localized("Приглушать звук во время диктовки", "Duck Audio While Dictating"),
                    subtitle: localized(
                        "Снижает громкость музыки и видео на время записи и возвращает обратно после.",
                        "Lowers system volume while recording and restores it automatically afterwards."
                    ),
                    isOn: $viewModel.duckAudioWhileDictating
                )
            }
        }
    }

    private var interfaceLanguageSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(
                    localized("Язык интерфейса", "App Interface Language"),
                    subtitle: localized(
                        "Язык меню, HUD и всех экранов. Применяется мгновенно без перезапуска.",
                        "Language for menus, HUD, and all screens. Updates live without restarting."
                    )
                )

                Picker(localized("Язык приложения", "App Interface Language"), selection: $viewModel.uiLanguage) {
                    ForEach(AppInterfaceLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
        }
    }

    private var generalBehaviorSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(localized("Система и поведение", "System & Behavior"))

                settingsToggleRow(
                    title: localized("Запускать при входе в систему", "Launch at Login"),
                    subtitle: localized(
                        "Автоматически открывать SmoothSay в меню-баре после перезагрузки Mac.",
                        "Automatically start SmoothSay in the menu bar when you log in."
                    ),
                    isOn: launchAtLoginBinding
                )

                if let error = viewModel.launchAtLoginError {
                    HStack(spacing: 10) {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(localized("Открыть объекты входа", "Open Login Items")) {
                            let urlStr = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
                            if let url = URL(string: urlStr) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                settingsToggleRow(
                    title: localized("Звуки начала и конца записи", "Recording Start/Stop Sounds"),
                    subtitle: localized(
                        "Тихий звуковой сигнал при старте и завершении диктовки.",
                        "Play a subtle sound cue when recording starts and stops."
                    ),
                    isOn: $viewModel.recordingSoundsEnabled
                )

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized("Разрешения macOS", "macOS Permissions"))
                            .font(.subheadline.weight(.medium))
                        Text(
                            localized(
                                "Микрофон, Универсальный доступ и Запись экрана для созвонов.",
                                "Microphone, Accessibility, and optional Screen Recording for meetings."
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(localized("Проверить разрешения…", "Review Permissions…")) {
                        viewModel.openPermissionsSheet()
                    }
                }
            }
        }
    }

    private func settingsToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }
}
