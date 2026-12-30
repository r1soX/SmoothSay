import AppKit
@preconcurrency import ApplicationServices
import AVFoundation
import Observation

/// Monitors macOS Microphone and Accessibility permissions required for global
/// dictation and provides helpers to request access or open System Settings.
@MainActor
@Observable
final class PermissionsMonitor {
    private(set) var microphoneAuthorized = false
    private(set) var accessibilityTrusted = false
    private(set) var screenRecordingAuthorized = false

    var allRequiredGranted: Bool {
        microphoneAuthorized && accessibilityTrusted
    }

    var canPromptMicrophoneDirectly: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    init() {
        refresh()
    }

    /// Refreshes Microphone, Accessibility, and optional Screen Recording authorization states.
    func refresh() {
        microphoneAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityTrusted = AXIsProcessTrusted()
        screenRecordingAuthorized = CGPreflightScreenCaptureAccess()
    }

    /// Requests Microphone access from macOS and updates the cached permission state.
    @discardableResult
    func requestMicrophoneAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
        return granted
    }

    /// Prompts macOS to display the Accessibility permission dialog and register
    /// SmoothSay in Privacy & Security > Accessibility, then opens the pane if still untrusted.
    @discardableResult
    func requestAccessibilityPrompt() -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        refresh()
        if !trusted {
            openAccessibilitySettings()
        }
        return trusted
    }

    /// Clears stale ad-hoc Accessibility TCC entries for SmoothSay and re-prompts macOS.
    func resetAndRequestAccessibilityPrompt() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.smoothsay.app"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", bundleID]
        try? process.run()
        process.waitUntilExit()
        _ = requestAccessibilityPrompt()
    }

    /// Reveals the running SmoothSay application bundle in Finder for easy drag-and-drop.
    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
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

    /// Opens System Settings directly to Privacy & Security > Screen & System Audio Recording.
    func openScreenRecordingSettings() {
        openSystemSettings(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )
    }

    private func openSystemSettings(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
