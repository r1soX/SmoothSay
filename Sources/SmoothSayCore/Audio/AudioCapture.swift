import Foundation
import os

/// Coordinates an ``AudioInputAdapter`` to stream live normalized RMS levels and return
/// trimmed `16 kHz mono Float32` audio validated against a minimum duration threshold.
public actor AudioCapture {
    private struct CaptureState: Sendable {
        var isCapturing = false
        var generation: UInt64 = 0
        var samples: [Float] = []
        var continuation: AsyncStream<Float>.Continuation?
        var onSamples: (@Sendable ([Float], Int) -> Void)?
    }

    private struct StopSnapshot: Sendable {
        let wasCapturing: Bool
        let samples: [Float]
        let continuation: AsyncStream<Float>.Continuation?
    }

    private let adapter: any AudioInputAdapter
    private let minimumDuration: TimeInterval
    private let sampleRate = 16_000
    private let state = OSAllocatedUnfairLock(initialState: CaptureState())

    public init(
        adapter: any AudioInputAdapter = AVAudioEngineAdapter(),
        minimumDuration: TimeInterval = 0.3
    ) {
        self.adapter = adapter
        self.minimumDuration = minimumDuration.isFinite ? max(0, minimumDuration) : 0.3
    }

    deinit {
        let snapshot = state.withLock { state -> StopSnapshot in
            let wasCapturing = state.isCapturing
            state.isCapturing = false
            state.generation &+= 1
            state.samples.removeAll(keepingCapacity: false)
            let continuation = state.continuation
            state.continuation = nil
            state.onSamples = nil
            return StopSnapshot(wasCapturing: wasCapturing, samples: [], continuation: continuation)
        }
        if snapshot.wasCapturing {
            adapter.stop()
        }
        snapshot.continuation?.finish()
    }

    /// Starts audio capture and returns a live stream of normalized RMS values in `0.0...1.0`.
    public func startCapture(
        onSamples: (@Sendable ([Float], Int) -> Void)? = nil
    ) throws -> AsyncStream<Float> {
        let pair = AsyncStream.makeStream(of: Float.self)
        let generation = state.withLock { state -> UInt64? in
            guard !state.isCapturing else {
                return nil
            }
            state.isCapturing = true
            state.generation &+= 1
            state.samples.removeAll(keepingCapacity: true)
            state.continuation = pair.continuation
            state.onSamples = onSamples
            return state.generation
        }

        guard let generation else {
            pair.continuation.finish()
            throw DictationError.audioCaptureFailed("Audio capture is already in progress.")
        }

        do {
            try adapter.start { [weak self] chunk in
                self?.ingestSamples(chunk, expectedGeneration: generation)
            }
        } catch {
            let continuation = state.withLock { state -> AsyncStream<Float>.Continuation? in
                guard state.generation == generation else {
                    return nil
                }
                state.isCapturing = false
                state.generation &+= 1
                state.samples.removeAll(keepingCapacity: false)
                let continuation = state.continuation
                state.continuation = nil
                state.onSamples = nil
                return continuation
            }
            continuation?.finish()
            if let dictationError = error as? DictationError {
                throw dictationError
            }
            throw DictationError.audioCaptureFailed(error.localizedDescription)
        }

        return pair.stream
    }

    /// Stops audio capture, finishes the level stream, trims silence, and validates duration.
    public func stopCapture() throws -> AudioBuffer {
        let snapshot = state.withLock { state -> StopSnapshot in
            guard state.isCapturing else {
                return StopSnapshot(wasCapturing: false, samples: [], continuation: nil)
            }
            state.isCapturing = false
            state.generation &+= 1
            let collected = state.samples
            state.samples.removeAll(keepingCapacity: false)
            let continuation = state.continuation
            state.continuation = nil
            state.onSamples = nil
            return StopSnapshot(wasCapturing: true, samples: collected, continuation: continuation)
        }

        guard snapshot.wasCapturing else {
            throw DictationError.audioCaptureFailed("Audio capture is not active.")
        }

        adapter.stop()
        snapshot.continuation?.finish()

        let trimmed = AudioProcessor.trimSilence(snapshot.samples, sampleRate: sampleRate)
        let buffer = AudioBuffer(samples: trimmed, sampleRate: sampleRate)
        try AudioProcessor.validateDuration(buffer, minimumDuration: minimumDuration)
        return buffer
    }

    /// Stops audio capture, discards buffered samples, and finishes the current level stream.
    public func cancelCapture() {
        let snapshot = state.withLock { state -> StopSnapshot in
            let wasCapturing = state.isCapturing
            state.isCapturing = false
            state.generation &+= 1
            state.samples.removeAll(keepingCapacity: false)
            let continuation = state.continuation
            state.continuation = nil
            state.onSamples = nil
            return StopSnapshot(wasCapturing: wasCapturing, samples: [], continuation: continuation)
        }

        if snapshot.wasCapturing {
            adapter.stop()
        }
        snapshot.continuation?.finish()
    }

    /// Returns a non-destructive copy of samples accumulated during the current recording session.
    ///
    /// Returns an empty array when audio capture is not active.
    public func snapshotSamples() -> [Float] {
        state.withLock { state in
            guard state.isCapturing else {
                return []
            }
            return state.samples
        }
    }

    private nonisolated func ingestSamples(_ chunk: [Float], expectedGeneration: UInt64) {
        guard !chunk.isEmpty else {
            return
        }

        let rms = AudioProcessor.normalizedRMS(of: chunk)
        let delivery = state.withLock { state -> (
            continuation: AsyncStream<Float>.Continuation?,
            onSamples: (@Sendable ([Float], Int) -> Void)?
        ) in
            guard state.isCapturing, state.generation == expectedGeneration else {
                return (nil, nil)
            }
            state.samples.append(contentsOf: chunk)
            return (state.continuation, state.onSamples)
        }
        delivery.continuation?.yield(rms)
        delivery.onSamples?(chunk, sampleRate)
    }
}
