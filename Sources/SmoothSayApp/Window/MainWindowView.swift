import SmoothSayCore
import SwiftUI

/// Main macOS configuration window hosting Overview, Permissions, Whisper Models,
/// Settings, Dictionary & History, Updates & Changelog, and About.
struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            List(MainWindowTab.allCases, selection: $viewModel.selectedTab) { tab in
                HStack {
                    Label(tab.title(in: viewModel.uiLanguage), systemImage: tab.systemImage)
                    Spacer()
                    if let dotColor = sidebarIndicatorColor(for: tab) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                    }
                }
                .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
        } detail: {
            VStack(spacing: 0) {
                PostUpdateRecoveryBanner(viewModel: viewModel)
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .onAppear {
            viewModel.refreshPermissionsAndSyncMonitor()
            viewModel.refreshHelperStatus()
            Task {
                await viewModel.refreshDownloadedModels()
                await viewModel.refreshDownloadedLLMModels()
                await viewModel.refreshDictionaryAndHistory()
            }
        }
    }

    private func sidebarIndicatorColor(for tab: MainWindowTab) -> Color? {
        switch tab {
        case .filesAndVideo:
            return viewModel.isRecordingMeeting ? .red : (viewModel.fileQueueTask != nil ? .blue : nil)
        case .permissions:
            return viewModel.permissions.allRequiredGranted ? nil : .orange
        case .models:
            return viewModel.downloadedModelIDs.isEmpty ? .orange : nil
        default:
            return nil
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.selectedTab {
        case .overview:
            OverviewSettingsView(viewModel: viewModel)
        case .filesAndVideo:
            FilesAndVideoView(viewModel: viewModel)
        case .permissions:
            PermissionsWizardView(viewModel: viewModel)
        case .models:
            ModelsSettingsView(viewModel: viewModel)
        case .settings:
            SettingsView(viewModel: viewModel)
        case .dictionaryAndHistory:
            DictionaryAndHistoryView(viewModel: viewModel)
        case .updatesAndChangelog:
            UpdatesAndChangelogView(viewModel: viewModel)
        case .about:
            AboutView(uiLanguage: viewModel.uiLanguage)
        }
    }
}

private struct OverviewSettingsView: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                OverviewStatsCard(
                    historyEntries: viewModel.historyEntries,
                    uiLanguage: viewModel.uiLanguage
                )
                FileTranscriptionCard(viewModel: viewModel)
                readinessSection
                controlsSummarySection
            }
            .padding(24)
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: viewModel.menuBarIconName)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(viewModel.isReadyForDictation ? .green : .orange)
                .frame(width: 48, height: 48)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                Text("SmoothSay")
                    .font(.title2.bold())
                Text(viewModel.statusText)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle(localized("Диктовка включена", "Dictation Enabled"), isOn: $viewModel.isEnabled)
                .toggleStyle(.switch)
        }
    }

    private var readinessSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("Чек-лист готовности", "Setup Checklist"))
                .font(.headline)

            ChecklistRow(
                title: localized("Доступ к микрофону", "Microphone Permission"),
                subtitle: viewModel.permissions.microphoneAuthorized
                    ? localized("Разрешён для локальной записи голоса", "Authorized for local voice capture")
                    : localized("Нужен для записи вашего голоса", "Required to record your voice"),
                isComplete: viewModel.permissions.microphoneAuthorized,
                actionTitle: localized("Настроить", "Fix in Permissions")
            ) {
                viewModel.selectedTab = .permissions
            }

            ChecklistRow(
                title: localized("Универсальный доступ", "Accessibility Permission"),
                subtitle: viewModel.permissions.accessibilityTrusted
                    ? localized(
                        "Разрешён для клавиши диктовки и вставки текста",
                        "Trusted for global hotkeys and pasting"
                    )
                    : localized(
                        "Нужен для отслеживания клавиши и вставки текста",
                        "Required for hotkey monitoring and pasting"
                    ),
                isComplete: viewModel.permissions.accessibilityTrusted,
                actionTitle: localized("Настроить", "Fix in Permissions")
            ) {
                viewModel.selectedTab = .permissions
            }

            ChecklistRow(
                title: localized("Локальная модель Whisper", "Local Whisper Model"),
                subtitle: viewModel.activeModelSummary,
                isComplete: !viewModel.downloadedModelIDs.isEmpty,
                actionTitle: localized("Скачать модель", "Download Model")
            ) {
                viewModel.selectedTab = .models
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var controlsSummarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(localized("Как пользоваться диктовкой", "How to Dictate"))
                    .font(.headline)
                Spacer()
                Button(localized("Открыть настройки", "Open Settings")) {
                    viewModel.selectedTab = .settings
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(localized("Клавиша", "Trigger Key"))
                        .foregroundStyle(.secondary)
                    Text(viewModel.hotkeyDisplayName)
                        .fontWeight(.medium)
                }
                GridRow {
                    Text(localized("Удержание", "Hold to Talk"))
                        .foregroundStyle(.secondary)
                    Text(
                        localized(
                            "Зажмите \(viewModel.hotkeyDisplayName) и отпустите, чтобы вставить текст",
                            "Press and hold \(viewModel.hotkeyDisplayName), release to transcribe & paste"
                        )
                    )
                }
                GridRow {
                    Text(localized("Без рук", "Hands-Free"))
                        .foregroundStyle(.secondary)
                    Text(
                        localized(
                            "Дважды нажмите \(viewModel.hotkeyDisplayName) для старта, ещё раз для завершения",
                            "Double-tap \(viewModel.hotkeyDisplayName) to start, tap again to finish"
                        )
                    )
                }
                GridRow {
                    Text(localized("Отмена", "Cancel"))
                        .foregroundStyle(.secondary)
                    Text(
                        localized(
                            "Нажмите Esc в любой момент во время записи или распознавания",
                            "Press Esc anytime during recording or transcription"
                        )
                    )
                }
                GridRow {
                    Text(localized("Язык речи", "Language"))
                        .foregroundStyle(.secondary)
                    Text(viewModel.selectedLanguage.displayName(in: viewModel.uiLanguage))
                        .fontWeight(.medium)
                }
            }
            .font(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ChecklistRow: View {
    let title: String
    let subtitle: String
    let isComplete: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(isComplete ? .green : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !isComplete {
                Button(actionTitle, action: action)
            }
        }
    }
}
