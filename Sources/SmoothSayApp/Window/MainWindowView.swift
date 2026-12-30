import SmoothSayCore
import SwiftUI

/// Main macOS configuration window hosting grouped Workspace and System sections.
struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel

    private func localized(_ ru: String, _ en: String) -> String {
        viewModel.uiLanguage.localized(ru, en)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $viewModel.selectedTab) {
                Section(localized("Работа", "Workspace")) {
                    ForEach(MainWindowTab.workspaceCases) { tab in
                        sidebarRow(for: tab)
                    }
                }
                Section(localized("Система", "System")) {
                    ForEach(MainWindowTab.systemCases) { tab in
                        sidebarRow(for: tab)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 260)
        } detail: {
            VStack(spacing: 0) {
                PostUpdateRecoveryBanner(viewModel: viewModel)
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .sheet(isPresented: $viewModel.isShowingPermissionsSheet) {
            PermissionsWizardView(viewModel: viewModel)
                .frame(minWidth: 580, idealWidth: 620, minHeight: 520, idealHeight: 560)
        }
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

    private func sidebarRow(for tab: MainWindowTab) -> some View {
        HStack {
            Label(tab.title(in: viewModel.uiLanguage), systemImage: tab.systemImage)
            Spacer()
            if let indicator = sidebarIndicator(for: tab) {
                Circle()
                    .fill(indicator.color)
                    .frame(width: 7, height: 7)
                    .help(indicator.tooltip)
                    .accessibilityLabel(indicator.tooltip)
            }
        }
        .tag(tab)
    }

    private func sidebarIndicator(for tab: MainWindowTab) -> (color: Color, tooltip: String)? {
        switch tab {
        case .overview:
            if !viewModel.permissions.allRequiredGranted {
                return (.orange, localized("Требуются разрешения macOS", "macOS permissions required"))
            }
            return nil
        case .filesAndVideo:
            if viewModel.isRecordingMeeting {
                return (.red, localized("Идёт запись созвона", "Recording meeting"))
            }
            if viewModel.fileQueueTask != nil {
                return (SmoothSayTheme.brandEmerald, localized("Идёт расшифровка файлов", "Transcribing files"))
            }
            return nil
        case .models:
            if viewModel.downloadedModelIDs.isEmpty {
                return (.orange, localized("Нужно скачать модель Whisper", "Whisper model required"))
            }
            return nil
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
        case .models:
            ModelsSettingsView(viewModel: viewModel)
        case .settings:
            SettingsView(viewModel: viewModel)
        case .dictionaryAndHistory:
            DictionaryAndHistoryView(viewModel: viewModel)
        case .updatesAndChangelog:
            UpdatesAndChangelogView(viewModel: viewModel)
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
                actionTitle: localized("Настроить", "Fix Permissions")
            ) {
                viewModel.openPermissionsSheet()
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
                actionTitle: localized("Настроить", "Fix Permissions")
            ) {
                viewModel.openPermissionsSheet()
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
