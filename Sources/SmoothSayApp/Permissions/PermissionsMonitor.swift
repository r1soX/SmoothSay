import AppKit
import ApplicationServices
import AVFoundation
import Observation

/// Monitors macOS Microphone and Accessibility permissions required for global
/// dictation and provides helpers to request access or open System Settings.
@MainActor
@Observable
final class PermissionsMonitor {
    private(set) var microphoneAuthorized = false
    private(set) var accessibilityTrusted = false

    var allRequiredGranted: Bool {
        microphoneAuthorized && accessibilityTrusted
    }

    var canPromptMicrophoneDirectly: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    init() {
        refresh()
    }

    /// Refreshes both Microphone and Accessibility authorization states.
    func refresh() {
        microphoneAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityTrusted = AXIsProcessTrusted()
    }

    /// Requests Microphone access from macOS and updates the cached permission state.
    @discardableResult
    func requestMicrophoneAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
        return granted
    }

    /// Opens System Settings directly to Privacy & Security > Accessibility.
    func openAccessibilitySettings() {
        openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
    }

    /// Opens System Settings directly to Privacy & Security > Microphone.
    func openMicrophoneSettings() {
        openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        )
    }

    private func openSystemSettings(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
