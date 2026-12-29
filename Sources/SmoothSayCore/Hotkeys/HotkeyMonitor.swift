import Foundation
import os

/// Coordinates a ``KeyEventSourceAdapter`` and ``HotkeyStateMachine`` to stream
/// high-level ``HotkeyAction`` events, driving hold-threshold timers internally.
public final class HotkeyMonitor: Sendable {
    private struct MonitorState {
        var config: HotkeyConfig
        var stateMachine: HotkeyStateMachine
        var isRunning = false
        var timerGeneration: UInt64 = 0
        var timerTask: Task<Void, Never>?
        var stream: AsyncStream<HotkeyAction>
        var continuation: AsyncStream<HotkeyAction>.Continuation
        var isStreamFinished = false
    }

    private struct StopCleanup {
        let wasRunning: Bool
        let timerTask: Task<Void, Never>?
        let continuation: AsyncStream<HotkeyAction>.Continuation?
    }

    private struct RawEventTransition {
        let action: HotkeyAction?
        let continuation: AsyncStream<HotkeyAction>.Continuation?
        let deadline: HotkeyStateMachine.TimerDeadline?
        let generation: UInt64
        let previousTask: Task<Void, Never>?
    }

    private let adapter: any KeyEventSourceAdapter
    private let state: OSAllocatedUnfairLock<MonitorState>

    /// Stream of recognized hotkey actions produced while the monitor is active.
    public var events: AsyncStream<HotkeyAction> {
        state.withLock { $0.stream }
    }

    public init(
        adapter: any KeyEventSourceAdapter = CGEventTapAdapter(),
        config: HotkeyConfig = .init()
    ) {
        self.adapter = adapter
        let pair = AsyncStream.makeStream(of: HotkeyAction.self)
        self.state = OSAllocatedUnfairLock(
            initialState: MonitorState(
                config: config,
                stateMachine: HotkeyStateMachine(config: config),
                stream: pair.stream,
                continuation: pair.continuation
            )
        )
    }

    deinit {
        let cleanup = state.withLock { state -> StopCleanup in
            let wasRunning = state.isRunning
            state.isRunning = false
            state.timerGeneration &+= 1
            let task = state.timerTask
            state.timerTask = nil
            let continuation = state.isStreamFinished ? nil : state.continuation
            state.isStreamFinished = true
            return StopCleanup(wasRunning: wasRunning, timerTask: task, continuation: continuation)
        }
        cleanup.timerTask?.cancel()
        if cleanup.wasRunning {
            adapter.stop()
        }
        cleanup.continuation?.finish()
    }

    /// Starts listening for global key events using the configured adapter.
    public func start() throws {
        let startConfig = state.withLock { state -> HotkeyConfig? in
            guard !state.isRunning else {
                return nil
            }
            if state.isStreamFinished {
                let pair = AsyncStream.makeStream(of: HotkeyAction.self)
                state.stream = pair.stream
                state.continuation = pair.continuation
                state.isStreamFinished = false
            }
            state.stateMachine = HotkeyStateMachine(config: state.config)
            state.isRunning = true
            return state.config
        }

        guard let startConfig else {
            return
        }

        do {
            try adapter.start(config: startConfig) { [weak self] event in
                self?.handleRawEvent(event)
            }
        } catch {
            state.withLock { state in
                state.isRunning = false
                state.timerGeneration &+= 1
                state.timerTask?.cancel()
                state.timerTask = nil
            }
            throw error
        }
    }

    /// Stops listening for global key events and finishes the current event stream.
    public func stop() {
        let cleanup = state.withLock { state -> StopCleanup in
            guard state.isRunning else {
                return StopCleanup(wasRunning: false, timerTask: nil, continuation: nil)
            }
            state.isRunning = false
            state.timerGeneration &+= 1
            let task = state.timerTask
            state.timerTask = nil
            state.stateMachine = HotkeyStateMachine(config: state.config)
            let continuation = state.isStreamFinished ? nil : state.continuation
            state.isStreamFinished = true
            return StopCleanup(wasRunning: true, timerTask: task, continuation: continuation)
        }

        cleanup.timerTask?.cancel()
        if cleanup.wasRunning {
            adapter.stop()
        }
        cleanup.continuation?.finish()
    }

    /// Updates the hotkey trigger and timing configuration on the fly.
    public func updateBinding(_ config: HotkeyConfig) {
        let cancelledTask = state.withLock { state -> Task<Void, Never>? in
            state.config = config
            state.stateMachine.updateConfig(config)
            state.timerGeneration &+= 1
            let task = state.timerTask
            state.timerTask = nil
            return task
        }

        cancelledTask?.cancel()
        adapter.updateConfig(config)
    }

    private func handleRawEvent(_ event: RawKeyEvent) {
        let transition = state.withLock { state -> RawEventTransition in
            guard state.isRunning else {
                return RawEventTransition(
                    action: nil,
                    continuation: nil,
                    deadline: nil,
                    generation: 0,
                    previousTask: nil
                )
            }

            let previousTask = state.timerTask
            state.timerTask = nil
            state.timerGeneration &+= 1

            let action = state.stateMachine.process(event)
            let deadline = state.stateMachine.pendingTimerDeadline
            let continuation = state.isStreamFinished ? nil : state.continuation
            return RawEventTransition(
                action: action,
                continuation: continuation,
                deadline: deadline,
                generation: state.timerGeneration,
                previousTask: previousTask
            )
        }

        transition.previousTask?.cancel()
        if let action = transition.action {
            transition.continuation?.yield(action)
        }
        if let deadline = transition.deadline {
            scheduleTimer(deadline: deadline, generation: transition.generation)
        }
    }

    private func scheduleTimer(
        deadline: HotkeyStateMachine.TimerDeadline,
        generation: UInt64
    ) {
        let task = Task { [weak self] in
            if deadline.delay > 0 {
                let nanoseconds = UInt64((deadline.delay * 1_000_000_000).rounded(.up))
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
            guard !Task.isCancelled else {
                return
            }
            self?.handleTimerFired(
                targetTimestamp: deadline.targetTimestamp,
                expectedGeneration: generation
            )
        }

        let shouldCancelImmediately = state.withLock { state -> Bool in
            guard state.isRunning, state.timerGeneration == generation else {
                return true
            }
            state.timerTask = task
            return false
        }

        if shouldCancelImmediately {
            task.cancel()
        }
    }

    private func handleTimerFired(
        targetTimestamp: TimeInterval,
        expectedGeneration: UInt64
    ) {
        let result = state.withLock { state -> (
            action: HotkeyAction?,
            continuation: AsyncStream<HotkeyAction>.Continuation?
        ) in
            guard state.isRunning, state.timerGeneration == expectedGeneration else {
                return (nil, nil)
            }
            state.timerTask = nil
            let action = state.stateMachine.tick(at: targetTimestamp)
            let continuation = state.isStreamFinished ? nil : state.continuation
            return (action, continuation)
        }

        if let action = result.action {
            result.continuation?.yield(action)
        }
    }
}
