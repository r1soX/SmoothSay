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
            OverviewView(viewModel: viewModel)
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
        case .about:
            AboutView(uiLanguage: viewModel.uiLanguage)
        }
    }
}
