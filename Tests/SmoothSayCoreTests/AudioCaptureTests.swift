import Foundation
import os
import Testing
import SmoothSayCore

private final class FixtureAudioAdapter: AudioInputAdapter, @unchecked Sendable {
    private struct State {
        var onSamples: (@Sendable ([Float]) -> Void)?
        var startCount = 0
        var stopCount = 0
        var startError: (any Error)?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var startCount: Int {
        state.withLock { $0.startCount }
    }

    var stopCount: Int {
        state.withLock { $0.stopCount }
    }

    func setStartError(_ error: (any Error)?) {
        state.withLock { $0.startError = error }
    }

    func start(onSamples: @escaping @Sendable ([Float]) -> Void) throws {
        let errorToThrow = state.withLock { state -> (any Error)? in
            state.startCount += 1
            if let error = state.startError {
                return error
            }
            state.onSamples = onSamples
            return nil
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }

    func stop() {
        state.withLock {
            $0.onSamples = nil
            $0.stopCount += 1
        }
    }

    func emit(_ samples: [Float]) {
        let handler = state.withLock { $0.onSamples }
        handler?(samples)
    }
}

private func makeSineWave(
    sampleCount: Int,
    frequency: Double = 440,
    sampleRate: Double = 16_000,
    amplitude: Float = 0.5
) -> [Float] {
    (0..<sampleCount).map { index in
        let phase = 2.0 * Double.pi * frequency * Double(index) / sampleRate
        return amplitude * Float(sin(phase))
    }
}

@Suite("Audio Processor & AudioCapture")
struct AudioCaptureTests {
    @Test("normalizedRMS stays finite and within 0.0...1.0 across edge cases")
    func testNormalizedRMSBoundsAndSafety() {
        #expect(AudioProcessor.normalizedRMS(of: []) == 0)
        #expect(AudioProcessor.normalizedRMS(of: [0, 0, 0, 0]) == 0)

        let sine = makeSineWave(sampleCount: 1_600, amplitude: 0.5)
        let sineRMS = AudioProcessor.normalizedRMS(of: sine)
        #expect(sineRMS > 0)
        #expect(sineRMS <= 1)

        #expect(AudioProcessor.normalizedRMS(of: [5.0, -5.0]) == 1.0)

        let nonFiniteOnly = AudioProcessor.normalizedRMS(of: [.nan, .infinity, -.infinity])
        #expect(nonFiniteOnly.isFinite)
        #expect((0.0...1.0).contains(nonFiniteOnly))

        let mixedNonFinite = AudioProcessor.normalizedRMS(of: [0.5, .nan, .infinity, -0.5])
        #expect(mixedNonFinite.isFinite)
        #expect((0.0...1.0).contains(mixedNonFinite))

        let hugeFinite = AudioProcessor.normalizedRMS(of: [.greatestFiniteMagnitude, -.greatestFiniteMagnitude])
        #expect(hugeFinite.isFinite)
        #expect(hugeFinite == 1.0)
    }

    @Test("trimSilence removes leading and trailing silence while preserving paddingMs")
    func testTrimSilenceRemovesLeadingAndTrailingWithPadding() {
        let sampleRate = 16_000
        let leadingSilence = [Float](repeating: 0, count: 8_000)
        let speech = [Float](repeating: 0.25, count: 4_000)
        let trailingSilence = [Float](repeating: 0, count: 8_000)
        let combined = leadingSilence + speech + trailingSilence

        let trimmed = AudioProcessor.trimSilence(
            combined,
            sampleRate: sampleRate,
            threshold: 0.01,
            paddingMs: 120
        )

        let expectedPadding = (sampleRate * 120) / 1_000
        let expectedCount = speech.count + (expectedPadding * 2)
        #expect(trimmed.count == expectedCount)
        #expect(trimmed.prefix(expectedPadding).allSatisfy { $0 == 0 })
        #expect(trimmed.suffix(expectedPadding).allSatisfy { $0 == 0 })
        #expect(trimmed[expectedPadding..<(expectedPadding + speech.count)].allSatisfy { $0 == 0.25 })

        let pureSilence = [Float](repeating: 0.002, count: 8_000)
        #expect(AudioProcessor.trimSilence(pureSilence, sampleRate: sampleRate, threshold: 0.01).isEmpty)
        #expect(AudioProcessor.trimSilence([], sampleRate: sampleRate).isEmpty)
    }

    @Test("validateDuration rejects clips shorter than minimumDuration with recordingTooShort")
    func testValidateDurationRejectsShortClips() throws {
        let shortBuffer = AudioBuffer(samples: [Float](repeating: 0.2, count: 3_200), sampleRate: 16_000)
        #expect(abs(shortBuffer.duration - 0.2) < 0.0001)
        #expect(throws: DictationError.recordingTooShort) {
            try AudioProcessor.validateDuration(shortBuffer, minimumDuration: 0.3)
        }

        let validBuffer = AudioBuffer(samples: [Float](repeating: 0.2, count: 8_000), sampleRate: 16_000)
        #expect(abs(validBuffer.duration - 0.5) < 0.0001)
        try AudioProcessor.validateDuration(validBuffer, minimumDuration: 0.3)
    }

    @Test("resampleLinear converts 48 kHz samples to 16 kHz accurately")
    func testResampleLinear48kTo16k() {
        let input = (0..<4_800).map { Float($0) / 4_800.0 }
        let resampled = AudioProcessor.resampleLinear(input, from: 48_000, to: 16_000)

        #expect(resampled.count == 1_600)
        #expect(abs(resampled[0] - 0.0) < 0.0001)
        #expect(abs(resampled[800] - 0.5) < 0.001)
        #expect(resampled.allSatisfy { $0.isFinite })
    }

    @Test("AudioCapture streams RMS levels, trims silence, and rejects short speech")
    func testAudioCaptureStreamsLevelsAndReturnsTrimmedBuffer() async throws {
        let adapter = FixtureAudioAdapter()
        let capture = AudioCapture(adapter: adapter, minimumDuration: 0.3)

        let levelStream = try await capture.startCapture()
        #expect(adapter.startCount == 1)

        let leadingSilence = [Float](repeating: 0, count: 8_000)
        let speech = makeSineWave(sampleCount: 8_000, amplitude: 0.4)
        let trailingSilence = [Float](repeating: 0, count: 8_000)

        adapter.emit(leadingSilence)
        adapter.emit(speech)
        adapter.emit(trailingSilence)

        let buffer = try await capture.stopCapture()
        #expect(adapter.stopCount == 1)
        #expect(buffer.sampleRate == 16_000)
        #expect(buffer.duration >= 0.5)
        #expect(buffer.samples.count < leadingSilence.count + speech.count + trailingSilence.count)

        var collectedLevels: [Float] = []
        for await level in levelStream {
            collectedLevels.append(level)
        }
        #expect(collectedLevels.count == 3)
        #expect(collectedLevels[0] == 0)
        #expect(collectedLevels[1] > 0 && collectedLevels[1] <= 1)
        #expect(collectedLevels[2] == 0)

        // Short speech (< 300 ms even with padding) surrounded by silence should throw recordingTooShort.
        let shortStream = try await capture.startCapture()
        adapter.emit([Float](repeating: 0, count: 8_000))
        adapter.emit([Float](repeating: 0.3, count: 400))
        adapter.emit([Float](repeating: 0, count: 8_000))

        await #expect(throws: DictationError.recordingTooShort) {
            _ = try await capture.stopCapture()
        }
        for await _ in shortStream {}
    }

    @Test("AudioCapture.cancelCapture discards buffered audio and resets state for next capture")
    func testAudioCaptureCancelDiscardsBuffer() async throws {
        let adapter = FixtureAudioAdapter()
        let capture = AudioCapture(adapter: adapter, minimumDuration: 0.3)

        let cancelledStream = try await capture.startCapture()
        adapter.emit([Float](repeating: 0.4, count: 8_000))
        await capture.cancelCapture()

        #expect(adapter.stopCount == 1)
        var cancelledLevels: [Float] = []
        for await level in cancelledStream {
            cancelledLevels.append(level)
        }
        #expect(cancelledLevels.count == 1)

        // Next capture starts cleanly without retaining samples from the cancelled capture.
        let nextStream = try await capture.startCapture()
        adapter.emit([Float](repeating: 0.2, count: 6_400))
        let nextBuffer = try await capture.stopCapture()
        #expect(nextBuffer.samples.count == 6_400)
        for await _ in nextStream {}
    }

    @Test("AudioBuffer and AudioCapture handle boundary and error states cleanly")
    func testBoundaryAndErrorHandling() async throws {
        let emptyBuffer = AudioBuffer(samples: [])
        #expect(emptyBuffer.isEmpty)
        #expect(emptyBuffer.duration == 0)

        let invalidRateBuffer = AudioBuffer(samples: [0.1, 0.2], sampleRate: 0)
        #expect(!invalidRateBuffer.isEmpty)
        #expect(invalidRateBuffer.duration == 0)

        // Padding near array edges must clamp without out-of-bounds access.
        let edgeSpeech = [Float](repeating: 0, count: 100)
            + [Float](repeating: 0.5, count: 500)
            + [Float](repeating: 0, count: 100)
        let trimmedEdge = AudioProcessor.trimSilence(edgeSpeech, sampleRate: 16_000, paddingMs: 120)
        #expect(trimmedEdge.count == edgeSpeech.count)

        let adapter = FixtureAudioAdapter()
        let capture = AudioCapture(adapter: adapter, minimumDuration: 0.3)

        await #expect(throws: DictationError.audioCaptureFailed("Audio capture is not active.")) {
            _ = try await capture.stopCapture()
        }

        adapter.setStartError(DictationError.audioCaptureFailed("Mic unavailable"))
        await #expect(throws: DictationError.audioCaptureFailed("Mic unavailable")) {
            _ = try await capture.startCapture()
        }

        adapter.setStartError(nil)
        let stream = try await capture.startCapture()
        await #expect(throws: DictationError.audioCaptureFailed("Audio capture is already in progress.")) {
            _ = try await capture.startCapture()
        }
        await capture.cancelCapture()
        for await _ in stream {}
    }
}
