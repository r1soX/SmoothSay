import AppKit
import SmoothSayCore
import SwiftUI

/// Entry point for the SmoothSay macOS menu-bar application.
@main
struct SmoothSayApp: App {
    @State private var state: DictationState = .idle

    var body: some Scene {
        MenuBarExtra("SmoothSay", systemImage: "waveform") {
            Text(statusText)
                .foregroundStyle(.secondary)

            Text(versionText)
                .foregroundStyle(.secondary)

            Divider()

            Button("Quit SmoothSay") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    private var statusText: String {
        switch state {
        case .idle:
            return "Status: Idle"
        case .recording:
            return "Status: Recording…"
        case .transcribing:
            return "Status: Transcribing…"
        case .polishing:
            return "Status: Polishing…"
        case .inserting:
            return "Status: Inserting…"
        case .done:
            return "Status: Done"
        case .error(let error):
            return "Status: Error (\(error.localizedDescription))"
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "0.0.0-dev"
        let buildVersion = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(shortVersion) (\(buildVersion))"
    }
}
