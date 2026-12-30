import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Seam for synthesizing the `Cmd+V` paste and `Cmd+Z` undo keystrokes into the frontmost app.
public protocol KeyPoster: Sendable {
    func postCommandV() throws
    func postCommandZ() throws
}

public extension KeyPoster {
    func postCommandZ() throws {}
}

/// Seam for inserting text directly via Accessibility (`kAXSelectedTextAttribute`).
public protocol DirectAXInserter: Sendable {
    func insertSelectedText(_ text: String, into context: AppContext) -> Bool
}

/// Seam for capturing the active app context, reading selected text, and inserting or replacing text.
public protocol TextInjectorAdapter: Sendable {
    func captureActiveAppContext() -> AppContext
    func captureSelectedText() -> String?
    func insert(_ text: String, into context: AppContext) async throws
    func replaceLastInsertion(with text: String, into context: AppContext) async throws
}

public extension TextInjectorAdapter {
    func captureSelectedText() -> String? { nil }

    func replaceLastInsertion(with text: String, into context: AppContext) async throws {
        try await insert(text, into: context)
    }
}

/// Production ``KeyPoster`` synthesizing `Cmd+V` and `Cmd+Z` through `CGEvent`.
public struct SystemKeyPoster: KeyPoster {
    private static let virtualKeyZ: CGKeyCode = 6
    private static let virtualKeyV: CGKeyCode = 9

    public init() {}

    public func postCommandV() throws {
        try postCommandKey(Self.virtualKeyV, label: "Cmd+V")
    }

    public func postCommandZ() throws {
        try postCommandKey(Self.virtualKeyZ, label: "Cmd+Z")
    }

    private func postCommandKey(_ keyCode: CGKeyCode, label: String) throws {
        guard AXIsProcessTrusted() else {
            throw DictationError.accessibilityPermissionDenied
        }

        let eventSource = CGEventSource(stateID: .hidSystemState)
        guard
            let keyDown = CGEvent(
                keyboardEventSource: eventSource,
                virtualKey: keyCode,
                keyDown: true
            ),
            let keyUp = CGEvent(
                keyboardEventSource: eventSource,
                virtualKey: keyCode,
                keyDown: false
            )
        else {
            throw DictationError.insertionFailed("Failed to create \(label) keyboard events.")
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

/// Production ``DirectAXInserter`` writing `kAXSelectedTextAttribute` on the focused AX element.
public struct SystemDirectAXInserter: DirectAXInserter {
    public init() {}

    public func insertSelectedText(_ text: String, into context: AppContext) -> Bool {
        guard AXIsProcessTrusted() else {
            return false
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let copyResult = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard copyResult == .success, let focusedRef else {
            return false
        }

        guard CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return false
        }
        // swiftlint:disable:next force_cast
        let focusedElement = focusedRef as! AXUIElement

        var isSettable: DarwinBoolean = false
        let settableResult = AXUIElementIsAttributeSettable(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &isSettable
        )
        guard settableResult == .success, isSettable.boolValue else {
            return false
        }

        let setResult = AXUIElementSetAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            text as CFTypeRef
        )
        return setResult == .success
    }

    /// Reads the currently selected text from the focused macOS Accessibility element, if any.
    public static func readSelectedText() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return nil
        }
        // swiftlint:disable:next force_cast
        let focusedElement = focusedRef as! AXUIElement
        var selectedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        ) == .success, let selected = selectedRef as? String else {
            return nil
        }
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 12_000 else { return nil }
        return trimmed
    }
}

/// Inserts text into the active macOS application via direct Accessibility on native apps,
/// falling back to transient multi-UTI pasteboard + `Cmd+V` with guarded clipboard restoration.
public final class SystemTextInjector: TextInjectorAdapter {
    private static let electronAndBrowserBundleIDs: Set<String> = [
        // Browsers
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "company.thebrowser.browser",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "com.operasoftware.opera",
        "com.vivaldi.vivaldi",
        "com.kagi.kagimacos",
        "app.zen-browser.zen",

        // Electron / Chromium apps
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.vscodium",
        "com.todesktop.230313mzl4w4u92",
        "com.tinyspeck.slackmacgap",
        "com.hnc.discord",
        "notion.id",
        "md.obsidian",
        "org.whispersystems.signal-desktop",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "com.superhuman.electron",
        "co.zeit.hyper",
        "com.logseq.logseq",
        "com.github.atom",
        "com.linear",
        "com.figma.desktop"
    ]

    private let pasteboard: any PasteboardAdapter
    private let keyPoster: any KeyPoster
    private let axInserter: any DirectAXInserter
    private let activeAppProvider: @Sendable () -> AppContext
    private let restoreDelayOverride: Duration?

    public init(
        pasteboard: any PasteboardAdapter = SystemPasteboardAdapter(),
        keyPoster: any KeyPoster = SystemKeyPoster(),
        axInserter: any DirectAXInserter = SystemDirectAXInserter(),
        activeAppProvider: @escaping @Sendable () -> AppContext = SystemTextInjector.frontmostAppContext,
        restoreDelay: Duration? = nil
    ) {
        self.pasteboard = pasteboard
        self.keyPoster = keyPoster
        self.axInserter = axInserter
        self.activeAppProvider = activeAppProvider
        self.restoreDelayOverride = restoreDelay
    }

    /// Reads the current frontmost application from `NSWorkspace`.
    public static func frontmostAppContext() -> AppContext {
        let app = NSWorkspace.shared.frontmostApplication
        return AppContext(
            bundleIdentifier: app?.bundleIdentifier,
            appName: app?.localizedName ?? "Unknown"
        )
    }

    /// Returns `true` for Chromium/Electron apps and web browsers that require pasteboard fallback.
    public static func isElectronOrBrowser(_ context: AppContext) -> Bool {
        guard let rawIdentifier = context.bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !rawIdentifier.isEmpty
        else {
            return false
        }

        if electronAndBrowserBundleIDs.contains(rawIdentifier) {
            return true
        }
        return rawIdentifier.hasPrefix("com.todesktop.") || rawIdentifier.contains(".electron")
    }

    /// Computes the pasteboard restoration delay tailored to the target application type.
    public static func adaptiveRestoreDelay(for context: AppContext) -> Duration {
        isElectronOrBrowser(context) ? .milliseconds(200) : .milliseconds(100)
    }

    public func captureActiveAppContext() -> AppContext {
        activeAppProvider()
    }

    public func captureSelectedText() -> String? {
        SystemDirectAXInserter.readSelectedText()
    }

    public func insert(_ text: String, into context: AppContext) async throws {
        try Task.checkCancellation()
        guard !text.isEmpty else {
            return
        }

        if !Self.isElectronOrBrowser(context),
           axInserter.insertSelectedText(text, into: context) {
            return
        }

        let snapshot = pasteboard.snapshot()
        let expectedChangeCount = pasteboard.writeTransientString(text)

        do {
            try keyPoster.postCommandV()
        } catch {
            restoreIfUnchanged(snapshot, expectedChangeCount: expectedChangeCount)
            throw error
        }

        let delay = restoreDelayOverride ?? Self.adaptiveRestoreDelay(for: context)
        if delay > .zero {
            do {
                try await Task.sleep(for: delay)
            } catch {
                // Cmd+V was already posted; keep transient clipboard intact until delay elapses.
                Task.detached { [self] in
                    try? await Task.sleep(for: delay)
                    self.restoreIfUnchanged(snapshot, expectedChangeCount: expectedChangeCount)
                }
                throw error
            }
        }

        restoreIfUnchanged(snapshot, expectedChangeCount: expectedChangeCount)
    }

    public func replaceLastInsertion(with text: String, into context: AppContext) async throws {
        try Task.checkCancellation()
        guard !text.isEmpty else { return }

        // Guard against sending Cmd+Z to a different app if the user switched focus while AI was running.
        if let expectedBundleID = context.bundleIdentifier,
           let currentBundleID = activeAppProvider().bundleIdentifier,
           expectedBundleID.caseInsensitiveCompare(currentBundleID) != .orderedSame {
            throw DictationError.insertionFailed(
                "Active application changed before replacement; skipped Undo to protect your data."
            )
        }

        try keyPoster.postCommandZ()
        try await Task.sleep(for: .milliseconds(70))
        try await insert(text, into: context)
    }

    private func restoreIfUnchanged(_ snapshot: PasteboardSnapshot, expectedChangeCount: Int) {
        if pasteboard.currentChangeCount() == expectedChangeCount {
            pasteboard.restore(snapshot)
        }
    }
}
