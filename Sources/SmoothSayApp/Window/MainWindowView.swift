import SmoothSayCore
import SwiftUI

/// Main macOS configuration window hosting Overview, Permissions Wizard,
/// Whisper Models Downloader, Hotkeys & Language, AI & Privacy, Dictionary & History, and About.
struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            List(MainWindowTab.allCases, selection: $viewModel.selectedTab) { tab in
                Label(tab.title, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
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

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.selectedTab {
        case .overview:
            OverviewSettingsView(viewModel: viewModel)
        case .permissions:
            PermissionsWizardView(viewModel: viewModel)
        case .models:
            ModelsSettingsView(viewModel: viewModel)
        case .hotkeysAndLanguage:
            HotkeysAndLanguageView(viewModel: viewModel)
        case .aiAndPrivacy:
            AISettingsView(viewModel: viewModel)
        case .dictionaryAndHistory:
            DictionaryAndHistoryView(viewModel: viewModel)
        case .updatesAndChangelog:
            UpdatesAndChangelogView(viewModel: viewModel)
        case .about:
            AboutView()
        }
    }
}

private struct OverviewSettingsView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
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

            Toggle("Dictation Enabled", isOn: $viewModel.isEnabled)
                .toggleStyle(.switch)
        }
    }

    private var readinessSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Setup Checklist")
                .font(.headline)

            ChecklistRow(
                title: "Microphone Permission",
                subtitle: viewModel.permissions.microphoneAuthorized
                    ? "Authorized for local voice capture"
                    : "Required to record your voice",
                isComplete: viewModel.permissions.microphoneAuthorized,
                actionTitle: "Fix in Permissions"
            ) {
                viewModel.selectedTab = .permissions
            }

            ChecklistRow(
                title: "Accessibility Permission",
                subtitle: viewModel.permissions.accessibilityTrusted
                    ? "Trusted for global hotkeys and text pasting"
                    : "Required for hotkey monitoring and pasting",
                isComplete: viewModel.permissions.accessibilityTrusted,
                actionTitle: "Fix in Permissions"
            ) {
                viewModel.selectedTab = .permissions
            }

            ChecklistRow(
                title: "Local Whisper Model",
                subtitle: viewModel.activeModelSummary,
                isComplete: !viewModel.downloadedModelIDs.isEmpty,
                actionTitle: "Download Model"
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
                Text("How to Dictate")
                    .font(.headline)
                Spacer()
                Button("Configure Hotkey & Language") {
                    viewModel.selectedTab = .hotkeysAndLanguage
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text("Trigger Key")
                        .foregroundStyle(.secondary)
                    Text(viewModel.hotkeyDisplayName)
                        .fontWeight(.medium)
                }
                GridRow {
                    Text("Hold to Talk")
                        .foregroundStyle(.secondary)
                    Text("Press and hold \(viewModel.hotkeyDisplayName), release to transcribe & paste")
                }
                GridRow {
                    Text("Hands-Free")
                        .foregroundStyle(.secondary)
                    Text("Double-tap \(viewModel.hotkeyDisplayName) to start, tap again to finish")
                }
                GridRow {
                    Text("Cancel")
                        .foregroundStyle(.secondary)
                    Text("Press Esc anytime during recording or transcription")
                }
                GridRow {
                    Text("Language")
                        .foregroundStyle(.secondary)
                    Text(viewModel.selectedLanguage.displayName)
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

private struct HotkeysAndLanguageView: View {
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hotkeys & Language")
                        .font(.title2.bold())
                    Text("Choose your global dictation trigger and preferred speech recognition language.")
                        .foregroundStyle(.secondary)
                }

                hotkeySection
                languageSection
                activationSection
            }
            .padding(24)
        }
    }

    private var hotkeySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dictation Hotkey")
                .font(.headline)

            Picker("Trigger", selection: triggerSelection) {
                Text("Right Option (⌥) — Default").tag(HotkeyTrigger.rightOption)
                Text("Left Option (⌥)").tag(HotkeyTrigger.leftOption)
                Text("Fn / Globe (🌐)").tag(HotkeyTrigger.fn)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                Text(
                    "Fn / 🌐 tip: On Apple Silicon Macs, if pressing 🌐 opens Emoji or Apple Dictation, " +
                    "set \"Press 🌐 key to\" → \"Do Nothing\" in System Settings → Keyboard."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .help("Configure System Settings → Keyboard → \"Press 🌐 key to\" if macOS intercepts Fn.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recognition Language Hint")
                .font(.headline)

            Picker("Language", selection: $viewModel.selectedLanguage) {
                ForEach(DictationLanguage.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .pickerStyle(.segmented)

            Text(
                "\"Auto (RU + EN)\" handles mixed Russian and English speech seamlessly. " +
                "Selecting Russian or English focuses Whisper when dictating strictly in one language."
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
                Text("Enable Global Dictation")
                    .font(.headline)
                Text("Pause or resume the background hotkey listener without quitting SmoothSay.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Enable Global Dictation", isOn: $viewModel.isEnabled)
                .labelsHidden()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
