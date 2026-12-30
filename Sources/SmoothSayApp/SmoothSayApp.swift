import AppKit
import SmoothSayCore
import SwiftUI

/// Ensures macOS System Settings "Quit & Reopen" (after granting Microphone, Screen Recording,
/// or Accessibility permissions) is never blocked by an open SwiftUI modal sheet or dialog.
@MainActor
final class SmoothSayAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for window in sender.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet, returnCode: .cancel)
                sheet.orderOut(nil)
            }
        }
        if sender.modalWindow != nil {
            sender.abortModal()
        }
        return .terminateNow
    }
}

/// Entry point for the SmoothSay macOS menu-bar and settings application.
@main
struct SmoothSayApp: App {
    @NSApplicationDelegateAdaptor(SmoothSayAppDelegate.self) private var appDelegate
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
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(viewModel.uiLanguage.localized("Настройки…", "Settings…")) {
                    viewModel.openMainWindow(tab: .settings, using: openWindow)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

private struct MenuBarContentView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        Text("\(viewModel.statusText) · \(viewModel.hotkeyDisplayName)")
            .foregroundStyle(.secondary)

        Divider()

        Button {
            viewModel.openMainWindow(using: openWindow)
        } label: {
            Label(localized("Открыть SmoothSay…", "Open SmoothSay…"), systemImage: "macwindow")
        }

        Button {
            viewModel.openMainWindow(tab: .settings, using: openWindow)
        } label: {
            Label(localized("Настройки…", "Settings…"), systemImage: "gearshape")
        }
        .keyboardShortcut(",")

        if let lastText = viewModel.lastDictatedText, !lastText.isEmpty {
            let snippet = lastText.count > 26 ? "\(lastText.prefix(26))…" : lastText
            Menu {
                Button {
                    viewModel.copyLastDictationToClipboard()
                } label: {
                    Label(localized("Копировать: «\(snippet)»", "Copy: \"\(snippet)\""), systemImage: "doc.on.doc")
                }

                if viewModel.isLocalAIReady {
                    Button {
                        Task { await viewModel.transformLastDictation(translate: false) }
                    } label: {
                        Label(
                            localized("Улучшить ИИ (в буфер)", "Polish with AI (to Clipboard)"),
                            systemImage: "sparkles"
                        )
                    }
                    Button {
                        Task { await viewModel.transformLastDictation(translate: true) }
                    } label: {
                        Label(
                            localized("Перевести (RU↔EN, в буфер)", "Translate (RU↔EN, to Clipboard)"),
                            systemImage: "globe"
                        )
                    }
                }
            } label: {
                Label(localized("Последняя диктовка", "Last Dictation"), systemImage: "text.quote")
            }
        }

        Button {
            viewModel.toggleMeetingRecording()
        } label: {
            Label(
                viewModel.isRecordingMeeting
                    ? localized("Остановить запись созвона", "Stop Meeting Recording")
                    : localized("Записать созвон…", "Record Meeting…"),
                systemImage: viewModel.isRecordingMeeting ? "stop.circle.fill" : "record.circle"
            )
        }
        .disabled(viewModel.downloadedModelIDs.isEmpty && !viewModel.isRecordingMeeting)

        if !viewModel.permissions.allRequiredGranted {
            Button {
                viewModel.openMainWindow(tab: .overview, using: openWindow)
                viewModel.openPermissionsSheet()
            } label: {
                Label(localized("Настроить разрешения…", "Set Up Permissions…"), systemImage: "lock.shield")
            }
        }

        if viewModel.downloadedModelIDs.isEmpty {
            Button {
                viewModel.openMainWindow(tab: .models, using: openWindow)
            } label: {
                Label(localized("Скачать модель Whisper…", "Download Whisper Model…"), systemImage: "arrow.down.circle")
            }
        }

        Divider()

        Picker(localized("Язык речи", "Speech Language"), selection: $viewModel.selectedLanguage) {
            Text(localized("Авто (RU + EN)", "Auto (RU + EN)")).tag(DictationLanguage.auto)
            Text(localized("Русский", "Russian")).tag(DictationLanguage.russian)
            Text(localized("Английский", "English")).tag(DictationLanguage.english)
        }

        if viewModel.isLocalAIReady {
            Toggle(
                localized("ИИ-редактор", "AI Editor"),
                isOn: Binding(
                    get: { viewModel.isAIEditorEnabled },
                    set: { viewModel.setAIEditorEnabled($0) }
                )
            )

            if viewModel.isAIEditorEnabled {
                Picker(localized("Стиль ИИ", "AI Style"), selection: $viewModel.aiTone) {
                    Text(localized("Авто (по приложению)", "Auto (Per-App)")).tag(PostProcessingTone.auto)
                    Text(localized("Естественный", "Natural")).tag(PostProcessingTone.natural)
                    Text(localized("Деловой", "Professional")).tag(PostProcessingTone.professional)
                    Text(localized("Краткий", "Concise")).tag(PostProcessingTone.concise)
                }
            }
        }

        Picker(localized("Автоперевод", "Auto-Translate"), selection: $viewModel.translationMode) {
            Text(localized("Выкл", "Off")).tag(TranslationMode.off)
            Text(localized("→ Английский (RU→EN)", "→ English (RU→EN)")).tag(TranslationMode.toEnglish)
            if viewModel.isLocalAIReady {
                Text(localized("→ Русский (EN→RU)", "→ Russian (EN→RU)")).tag(TranslationMode.toRussian)
            }
        }

        Toggle(localized("Диктовка включена", "Dictation Enabled"), isOn: $viewModel.isEnabled)

        Divider()

        Button {
            viewModel.sparkleUpdater.checkForUpdates()
        } label: {
            Label(localized("Проверить обновления…", "Check for Updates…"), systemImage: "arrow.triangle.2.circlepath")
        }
        .disabled(!viewModel.sparkleUpdater.isUpdateCheckAvailable)

        Button {
            viewModel.openMainWindow(tab: .updatesAndChangelog, using: openWindow)
        } label: {
            Label(localized("Что нового…", "What's New…"), systemImage: "sparkles.rectangle.stack")
        }

        Divider()

        Button(localized("Выйти из SmoothSay", "Quit SmoothSay")) {
            viewModel.shutdown()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
