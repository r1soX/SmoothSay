import AppKit
import SmoothSayCore
import SwiftUI

/// Entry point for the SmoothSay macOS menu-bar and settings application.
@main
struct SmoothSayApp: App {
    @State private var viewModel = AppViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra("SmoothSay", systemImage: viewModel.menuBarIconName) {
            MenuBarContentView(viewModel: viewModel)
        }
        .onChange(of: viewModel.shouldAutoOpenMainWindow, initial: true) { _, shouldOpen in
            guard shouldOpen else { return }
            viewModel.consumeAutoOpenRequest()
            viewModel.openMainWindow(using: openWindow)
        }

        Window("SmoothSay", id: AppViewModel.mainWindowID) {
            MainWindowView(viewModel: viewModel)
        }
        .defaultSize(width: 820, height: 580)
    }
}

private struct MenuBarContentView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        Text(viewModel.statusText)
            .foregroundStyle(.secondary)

        Divider()

        Button(localized("Открыть SmoothSay…", "Open SmoothSay…")) {
            viewModel.openMainWindow(using: openWindow)
        }
        .keyboardShortcut(",")

        if let lastText = viewModel.lastDictatedText, !lastText.isEmpty {
            let snippet = lastText.count > 28 ? "\(lastText.prefix(28))…" : lastText
            Button(localized("Скопировать: «\(snippet)»", "Copy: \"\(snippet)\"")) {
                viewModel.copyLastDictationToClipboard()
            }
            if viewModel.isLocalAIReady {
                Button(localized("✨ Улучшить последнюю диктовку (в буфер)", "✨ Polish Last Dictation (to Clipboard)")) {
                    Task { await viewModel.transformLastDictation(translate: false) }
                }
                Button(
                    localized(
                        "🌐 Перевести последнюю диктовку (RU↔EN)",
                        "🌐 Translate Last Dictation (RU↔EN)"
                    )
                ) {
                    Task { await viewModel.transformLastDictation(translate: true) }
                }
            }
        }

        Button(
            viewModel.isRecordingMeeting
                ? localized("Остановить запись созвона", "Stop Meeting Recording")
                : localized("Записать созвон…", "Record Meeting…")
        ) {
            viewModel.toggleMeetingRecording()
        }
        .disabled(viewModel.downloadedModelIDs.isEmpty && !viewModel.isRecordingMeeting)

        if !viewModel.permissions.microphoneAuthorized {
            Button(localized("Разрешить доступ к микрофону…", "Grant Microphone Access…")) {
                Task {
                    await viewModel.resolveMicrophonePermission()
                }
            }
        }

        if !viewModel.permissions.accessibilityTrusted {
            Button(localized("Настроить Универсальный доступ…", "Open Accessibility Settings…")) {
                viewModel.permissions.openAccessibilitySettings()
            }
        }

        if viewModel.downloadedModelIDs.isEmpty {
            Button(localized("Скачать модель Whisper…", "Download Whisper Model…")) {
                viewModel.openMainWindow(tab: .models, using: openWindow)
            }
        }

        if !viewModel.permissions.allRequiredGranted {
            Button(localized("Обновить статус разрешений", "Refresh Permissions")) {
                viewModel.refreshPermissionsAndSyncMonitor()
            }
        }

        Divider()

        Picker(localized("Язык речи", "Speech Language"), selection: $viewModel.selectedLanguage) {
            Text(localized("Авто (RU + EN)", "Auto (RU + EN)")).tag(DictationLanguage.auto)
            Text(localized("Русский", "Russian")).tag(DictationLanguage.russian)
            Text(localized("Английский", "English")).tag(DictationLanguage.english)
        }

        if viewModel.isLocalAIReady {
            Picker(localized("Стиль ИИ", "AI Style"), selection: $viewModel.aiTone) {
                Text(localized("Авто (по приложению)", "Auto (Per-App)")).tag(PostProcessingTone.auto)
                Text(localized("Естественный", "Natural")).tag(PostProcessingTone.natural)
                Text(localized("Деловой", "Professional")).tag(PostProcessingTone.professional)
                Text(localized("Краткий", "Concise")).tag(PostProcessingTone.concise)
            }
        }

        Picker(localized("Автоперевод", "Auto-Translate"), selection: $viewModel.translationMode) {
            Text(localized("Выкл", "Off")).tag(TranslationMode.off)
            Text(localized("→ Английский (RU→EN)", "→ English (RU→EN)")).tag(TranslationMode.toEnglish)
            if viewModel.isLocalAIReady {
                Text(localized("→ Русский (EN→RU)", "→ Russian (EN→RU)")).tag(TranslationMode.toRussian)
            }
        }

        Text(localized("Клавиша: \(viewModel.hotkeyDisplayName)", "Hotkey: \(viewModel.hotkeyDisplayName)"))
            .foregroundStyle(.secondary)

        Toggle(localized("Включено", "Enabled"), isOn: $viewModel.isEnabled)

        Divider()

        Button(localized("Проверить обновления…", "Check for Updates…")) {
            viewModel.sparkleUpdater.checkForUpdates()
        }
        .disabled(!viewModel.sparkleUpdater.isUpdateCheckAvailable)

        Button(localized("Что нового…", "What's New…")) {
            viewModel.openMainWindow(tab: .updatesAndChangelog, using: openWindow)
        }

        Text(versionText)
            .foregroundStyle(.secondary)

        Divider()

        Button(localized("Выйти из SmoothSay", "Quit SmoothSay")) {
            viewModel.shutdown()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let buildVersion = info?["CFBundleVersion"] as? String ?? "?"
        return localized("Версия \(shortVersion) (\(buildVersion))", "Version \(shortVersion) (\(buildVersion))")
    }
}
