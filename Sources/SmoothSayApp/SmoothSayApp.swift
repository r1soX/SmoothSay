import AppKit
import SmoothSayCore
import SwiftUI

/// Entry point for the SmoothSay macOS menu-bar application.
@main
struct SmoothSayApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        MenuBarExtra("SmoothSay", systemImage: viewModel.menuBarIconName) {
            Text(viewModel.statusText)
                .foregroundStyle(.secondary)

            if !viewModel.permissions.allRequiredGranted {
                Divider()

                if !viewModel.permissions.microphoneAuthorized {
                    Button("Grant Microphone Access…") {
                        Task {
                            await viewModel.resolveMicrophonePermission()
                        }
                    }
                }

                if !viewModel.permissions.accessibilityTrusted {
                    Button("Grant Accessibility Access…") {
                        viewModel.permissions.openAccessibilitySettings()
                    }
                }

                Button("Refresh Permissions") {
                    viewModel.refreshPermissionsAndSyncMonitor()
                }
            }

            Divider()

            Text("Hotkey: \(viewModel.hotkeyDisplayName)")
                .foregroundStyle(.secondary)

            Toggle("Enabled", isOn: $viewModel.isEnabled)

            Divider()

            Text(versionText)
                .foregroundStyle(.secondary)

            Divider()

            Button("Quit SmoothSay") {
                viewModel.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let buildVersion = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(shortVersion) (\(buildVersion))"
    }
}
