import Foundation

/// High-level dictation control actions emitted by the hotkey recognizer.
public enum HotkeyAction: Sendable, Equatable {
    case holdStart
    case holdEnd
    case doubleTapToggle
    case cancel
}

/// Normalized low-level key event kinds consumed by ``HotkeyStateMachine``.
public enum RawKeyEventKind: Sendable, Equatable {
    case triggerDown
    case triggerUp
    case otherKeyDown
    case escapeDown
    case tapReset
}

/// A timestamped low-level key event produced by a ``KeyEventSourceAdapter``.
public struct RawKeyEvent: Sendable, Equatable {
    public let kind: RawKeyEventKind
    public let timestamp: TimeInterval

    public init(kind: RawKeyEventKind, timestamp: TimeInterval) {
        self.kind = kind
        self.timestamp = timestamp
    }
}

/// Deterministic state machine distinguishing hold-to-talk, double-tap toggle,
/// chord cancellation, Escape cancellation, and event-tap resets.
public struct HotkeyStateMachine: Sendable {
    private enum State: Sendable, Equatable {
        case idle
        case pendingFirstPress(downAt: TimeInterval)
        case awaitingSecondTap(releasedAt: TimeInterval)
        case pendingSecondPress(downAt: TimeInterval)
        case holding
        case toggledActive
        case pendingToggleOffPress
        case toggledActiveChordPendingRelease
        case chordCancelled
    }

    internal struct TimerDeadline: Sendable, Equatable {
        let delay: TimeInterval
        let targetTimestamp: TimeInterval
    }

    private var config: HotkeyConfig
    private var state: State = .idle

    public init(config: HotkeyConfig = .init()) {
        self.config = config
    }

    internal var pendingTimerDeadline: TimerDeadline? {
        switch state {
        case let .pendingFirstPress(downAt), let .pendingSecondPress(downAt):
            var target = downAt + config.holdThreshold
            while target.isFinite && target - downAt < config.holdThreshold {
                target = target.nextUp
            }
            return TimerDeadline(
                delay: config.holdThreshold,
                targetTimestamp: target
            )
        case let .awaitingSecondTap(releasedAt):
            let expirationOffset = config.doubleTapWindow + 0.001
            var target = releasedAt + expirationOffset
            while target.isFinite && target - releasedAt <= config.doubleTapWindow {
                target = target.nextUp
            }
            return TimerDeadline(
                delay: expirationOffset,
                targetTimestamp: target
            )
        case .idle,
             .holding,
             .toggledActive,
             .pendingToggleOffPress,
             .toggledActiveChordPendingRelease,
             .chordCancelled:
            return nil
        }
    }

    /// Processes a raw key event and returns any resulting dictation action.
    public mutating func process(_ event: RawKeyEvent) -> HotkeyAction? {
        switch state {
        case .idle:
            return handleIdle(event)
        case let .pendingFirstPress(downAt):
            return handlePendingFirstPress(event, downAt: downAt)
        case let .awaitingSecondTap(releasedAt):
            return handleAwaitingSecondTap(event, releasedAt: releasedAt)
        case let .pendingSecondPress(downAt):
            return handlePendingSecondPress(event, downAt: downAt)
        case .holding:
            return handleHolding(event)
        case .toggledActive:
            return handleToggledActive(event)
        case .pendingToggleOffPress:
            return handlePendingToggleOffPress(event)
        case .toggledActiveChordPendingRelease:
            return handleToggledActiveChordPendingRelease(event)
        case .chordCancelled:
            return handleChordCancelled(event)
        }
    }

    /// Evaluates elapsed time at `timestamp` to fire hold-threshold or tap-window transitions.
    public mutating func tick(at timestamp: TimeInterval) -> HotkeyAction? {
        switch state {
        case let .pendingFirstPress(downAt), let .pendingSecondPress(downAt):
            guard timestamp - downAt >= config.holdThreshold else {
                return nil
            }
            state = .holding
            return .holdStart
        case let .awaitingSecondTap(releasedAt):
            if timestamp - releasedAt > config.doubleTapWindow {
                state = .idle
            }
            return nil
        case .idle,
             .holding,
             .toggledActive,
             .pendingToggleOffPress,
             .toggledActiveChordPendingRelease,
             .chordCancelled:
            return nil
        }
    }

    /// Updates recognition thresholds and resets pending state if the trigger binding changed.
    public mutating func updateConfig(_ config: HotkeyConfig) {
        let triggerChanged = self.config.trigger != config.trigger
        self.config = config
        if triggerChanged {
            state = .idle
        }
    }

    private mutating func handleIdle(_ event: RawKeyEvent) -> HotkeyAction? {
        if event.kind == .triggerDown {
            state = .pendingFirstPress(downAt: event.timestamp)
        }
        return nil
    }

    private mutating func handlePendingFirstPress(
        _ event: RawKeyEvent,
        downAt: TimeInterval
    ) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp:
            if event.timestamp - downAt < config.holdThreshold {
                state = .awaitingSecondTap(releasedAt: event.timestamp)
            } else {
                state = .idle
            }
            return nil
        case .otherKeyDown, .escapeDown:
            state = .chordCancelled
            return nil
        case .tapReset:
            state = .idle
            return nil
        case .triggerDown:
            return nil
        }
    }

    private mutating func handleAwaitingSecondTap(
        _ event: RawKeyEvent,
        releasedAt: TimeInterval
    ) -> HotkeyAction? {
        switch event.kind {
        case .triggerDown:
            if event.timestamp - releasedAt <= config.doubleTapWindow {
                state = .pendingSecondPress(downAt: event.timestamp)
            } else {
                state = .pendingFirstPress(downAt: event.timestamp)
            }
            return nil
        case .otherKeyDown, .escapeDown, .tapReset:
            state = .idle
            return nil
        case .triggerUp:
            return nil
        }
    }

    private mutating func handlePendingSecondPress(
        _ event: RawKeyEvent,
        downAt: TimeInterval
    ) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp:
            if event.timestamp - downAt < config.holdThreshold {
                state = .toggledActive
                return .doubleTapToggle
            }
            state = .idle
            return nil
        case .otherKeyDown, .escapeDown:
            state = .chordCancelled
            return nil
        case .tapReset:
            state = .idle
            return nil
        case .triggerDown:
            return nil
        }
    }

    private mutating func handleHolding(_ event: RawKeyEvent) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp:
            state = .idle
            return .holdEnd
        case .escapeDown:
            state = .chordCancelled
            return .cancel
        case .tapReset:
            state = .idle
            return .cancel
        case .triggerDown, .otherKeyDown:
            return nil
        }
    }

    private mutating func handleToggledActive(_ event: RawKeyEvent) -> HotkeyAction? {
        switch event.kind {
        case .triggerDown:
            state = .pendingToggleOffPress
            return nil
        case .escapeDown, .tapReset:
            state = .idle
            return .cancel
        case .triggerUp, .otherKeyDown:
            return nil
        }
    }

    private mutating func handlePendingToggleOffPress(_ event: RawKeyEvent) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp:
            state = .idle
            return .doubleTapToggle
        case .otherKeyDown:
            state = .toggledActiveChordPendingRelease
            return nil
        case .escapeDown:
            state = .chordCancelled
            return .cancel
        case .tapReset:
            state = .idle
            return .cancel
        case .triggerDown:
            return nil
        }
    }

    private mutating func handleToggledActiveChordPendingRelease(
        _ event: RawKeyEvent
    ) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp:
            state = .toggledActive
            return nil
        case .escapeDown:
            state = .chordCancelled
            return .cancel
        case .tapReset:
            state = .idle
            return .cancel
        case .triggerDown, .otherKeyDown:
            return nil
        }
    }

    private mutating func handleChordCancelled(_ event: RawKeyEvent) -> HotkeyAction? {
        switch event.kind {
        case .triggerUp, .tapReset:
            state = .idle
        case .triggerDown, .otherKeyDown, .escapeDown:
            break
        }
        return nil
    }
}
