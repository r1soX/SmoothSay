import AppKit
import SmoothSayCore
import SwiftUI

/// Non-activating floating HUD panel that displays live dictation state without
/// ever becoming key or stealing window focus from the active target application.
@MainActor
final class FloatingHUDPanel: NSPanel {
    private enum StateKind: Equatable {
        case idle
        case recording
        case transcribing
        case polishing
        case awaitingReview
        case inserting
        case done
        case error

        init(_ state: DictationState) {
            switch state {
            case .idle: self = .idle
            case .recording: self = .recording
            case .transcribing: self = .transcribing
            case .polishing: self = .polishing
            case .awaitingReview: self = .awaitingReview
            case .inserting: self = .inserting
            case .done: self = .done
            case .error: self = .error
            }
        }
    }

    var uiLanguage: AppInterfaceLanguage = .systemDefault {
        didSet {
            guard uiLanguage != oldValue, currentState != .idle else { return }
            hostingController.rootView = makeHUDView(for: currentState)
        }
    }

    var animationStyle: HUDAnimationStyle = .classicBars {
        didSet {
            guard animationStyle != oldValue, currentState != .idle else { return }
            hostingController.rootView = makeHUDView(for: currentState)
        }
    }

    var hudPosition: HUDPosition = .bottomCenter {
        didSet {
            guard isVisible else { return }
            if let origin = targetOrigin(for: frame.size) {
                setFrameOrigin(origin)
            }
        }
    }
    var showRecordingTimer: Bool = true {
        didSet {
            if isVisible {
                hostingController.rootView = makeHUDView(for: currentState)
            }
        }
    }
    var recordingStartedAt: Date?

    var onChooseRaw: (@MainActor () -> Void)?
    var onChooseAI: (@MainActor () -> Void)?
    var onChooseTranslate: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?

    private var currentState: DictationState = .idle
    private var lastLevelRenderUptime: TimeInterval = 0
    private var reviewKeyMonitor: Any?
    private let hostingController: NSHostingController<FloatingHUDView>

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        let hostingController = NSHostingController(rootView: FloatingHUDView(state: .idle))
        hostingController.sizingOptions = []
        hostingController.view.autoresizingMask = [.width, .height]
        self.hostingController = hostingController

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 180, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = hostingController.view
    }

    /// Updates the HUD state and displays the panel bottom-center above the Dock
    /// on the screen containing the mouse cursor without stealing focus.
    func show(with state: DictationState) {
        if case .idle = state {
            hide()
            return
        }

        let previousKind = StateKind(currentState)
        let newKind = StateKind(state)
        let textChanged = Self.displayKey(for: currentState) != Self.displayKey(for: state)
        let needsLayout = !isVisible || previousKind != newKind || textChanged

        // Coalesce high-frequency (~47 Hz) audio-level ticks to ~20 Hz to save CPU/GPU on MacBook Air.
        if !needsLayout, newKind == .recording {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastLevelRenderUptime < 0.05 {
                currentState = state
                return
            }
            lastLevelRenderUptime = now
        }

        currentState = state
        ignoresMouseEvents = newKind != .awaitingReview
        if newKind == .awaitingReview {
            installReviewKeyMonitorIfNeeded()
        } else {
            removeReviewKeyMonitor()
        }
        hostingController.rootView = makeHUDView(for: state)

        if needsLayout {
            let measured = hostingController.sizeThatFits(in: CGSize(width: 420, height: 240))
            let size = NSSize(
                width: min(420, max(120, ceil(measured.width))),
                height: max(38, ceil(measured.height))
            )
            if let origin = targetOrigin(for: size) {
                setFrame(NSRect(origin: origin, size: size), display: true)
            } else {
                setContentSize(size)
            }
        }

        if !isVisible || needsLayout {
            orderFrontRegardless()
        }
    }

    /// Hides the floating HUD panel without affecting application focus.
    func hide() {
        removeReviewKeyMonitor()
        ignoresMouseEvents = true
        currentState = .idle
        hostingController.rootView = makeHUDView(for: .idle)
        orderOut(nil)
    }

    private func installReviewKeyMonitorIfNeeded() {
        guard reviewKeyMonitor == nil else { return }
        reviewKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, case .awaitingReview = self.currentState else { return }
                switch event.keyCode {
                case 18: self.onChooseRaw?()       // 1
                case 19: self.onChooseAI?()        // 2
                case 20: self.onChooseTranslate?() // 3
                case 53: self.onCancel?()          // Esc
                default: break
                }
            }
        }
    }

    private func removeReviewKeyMonitor() {
        if let monitor = reviewKeyMonitor {
            NSEvent.removeMonitor(monitor)
            reviewKeyMonitor = nil
        }
    }

    private func makeHUDView(for state: DictationState) -> FloatingHUDView {
        FloatingHUDView(
            state: state,
            uiLanguage: uiLanguage,
            animationStyle: animationStyle,
            showRecordingTimer: showRecordingTimer,
            recordingStartedAt: recordingStartedAt,
            onChooseRaw: { [weak self] in self?.onChooseRaw?() },
            onChooseAI: { [weak self] in self?.onChooseAI?() },
            onChooseTranslate: { [weak self] in self?.onChooseTranslate?() },
            onCancel: { [weak self] in self?.onCancel?() }
        )
    }

    private func targetOrigin(for size: NSSize) -> NSPoint? {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else {
            return nil
        }
        let visible = screen.visibleFrame
        let posX = visible.midX - (size.width / 2)
        let posY: CGFloat = switch hudPosition {
        case .bottomCenter:
            visible.minY + 18
        case .topCenter:
            visible.maxY - size.height - 14
        }
        return NSPoint(x: posX.rounded(), y: posY.rounded())
    }

    private static func displayKey(for state: DictationState) -> String? {
        switch state {
        case .idle, .transcribing, .polishing, .inserting:
            return nil
        case let .recording(_, livePreview):
            let trimmed = livePreview.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let .awaitingReview(rawText, aiPreview, isAIPreparing, aiUnavailableReason):
            return "\(rawText)|\(aiPreview ?? "")|\(isAIPreparing)|\(aiUnavailableReason ?? "")"
        case let .done(preview, aiFallbackUsed):
            return "\(preview)|\(aiFallbackUsed)"
        case let .error(error):
            return error.localizedDescription
        }
    }
}
