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

    var body: some View {
        Text(viewModel.statusText)
            .foregroundStyle(.secondary)

        Divider()

        Button("Open SmoothSay…") {
            viewModel.openMainWindow(using: openWindow)
        }
        .keyboardShortcut(",")

        if !viewModel.permissions.microphoneAuthorized {
            Button("Grant Microphone Access…") {
                Task {
                    await viewModel.resolveMicrophonePermission()
                }
            }
        }

        if !viewModel.permissions.accessibilityTrusted {
            Button("Grant Accessibility Access…") {
                viewModel.requestAccessibilityAccess()
            }
        }

        if viewModel.downloadedModelIDs.isEmpty {
            Button("Download Whisper Model…") {
                viewModel.openMainWindow(tab: .models, using: openWindow)
            }
        }

        Button("Refresh Permissions") {
            viewModel.refreshPermissionsAndSyncMonitor()
        }

        Divider()

        Text("Hotkey: \(viewModel.hotkeyDisplayName)")
            .foregroundStyle(.secondary)

        Text("Model: \(viewModel.activeModelSummary)")
            .foregroundStyle(.secondary)

        Text("AI: \(viewModel.aiSummaryText)")
            .foregroundStyle(.secondary)

        Toggle("Enabled", isOn: $viewModel.isEnabled)

        Divider()

        Button("Check for Updates…") {
            viewModel.sparkleUpdater.checkForUpdates()
        }
        .disabled(!viewModel.sparkleUpdater.isUpdateCheckAvailable)

        Button("What's New…") {
            viewModel.openMainWindow(tab: .updatesAndChangelog, using: openWindow)
        }

        Text(versionText)
            .foregroundStyle(.secondary)

        Divider()

        Button("Quit SmoothSay") {
            viewModel.shutdown()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let buildVersion = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(shortVersion) (\(buildVersion))"
    }
}
