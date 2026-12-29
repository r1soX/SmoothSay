import Foundation

/// Pure deterministic DSP utilities for metering, silence trimming, validation, and resampling.
public enum AudioProcessor {
    /// Computes normalized root-mean-square amplitude clamped to `0.0...1.0`.
    ///
    /// Ignores non-finite samples so `NaN` or infinite inputs never propagate.
    public static func normalizedRMS(of samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }

        var sumSquares: Double = 0
        var finiteCount = 0

        for sample in samples where sample.isFinite {
            let value = Double(sample)
            sumSquares += value * value
            finiteCount += 1
        }

        guard finiteCount > 0 else {
            return 0
        }

        let rms = (sumSquares / Double(finiteCount)).squareRoot()
        guard rms.isFinite else {
            return 1
        }

        return Float(min(max(rms, 0.0), 1.0))
    }

    /// Trims leading and trailing silence while preserving `paddingMs` around detected speech.
    ///
    /// Returns an empty array when the input is empty or contains only silence below `threshold`.
    public static func trimSilence(
        _ samples: [Float],
        sampleRate: Int = 16_000,
        threshold: Float = 0.01,
        paddingMs: Int = 120
    ) -> [Float] {
        guard !samples.isEmpty else {
            return []
        }

        let safeThreshold = threshold.isFinite ? max(0, threshold) : 0.01
        let isSpeech: (Float) -> Bool = { sample in
            guard sample.isFinite else {
                return false
            }
            let magnitude = abs(sample)
            return safeThreshold > 0 ? magnitude >= safeThreshold : magnitude > 0
        }

        guard
            let firstSpeechIndex = samples.firstIndex(where: isSpeech),
            let lastSpeechIndex = samples.lastIndex(where: isSpeech)
        else {
            return []
        }

        let safeSampleRate = max(0, sampleRate)
        let safePaddingMs = max(0, paddingMs)
        let paddingSamples = min(
            samples.count,
            Int((Double(safeSampleRate) * Double(safePaddingMs) / 1_000.0).rounded(.down))
        )

        let startIndex = max(0, firstSpeechIndex - paddingSamples)
        let endIndex = min(samples.count - 1, lastSpeechIndex + paddingSamples)
        return Array(samples[startIndex...endIndex])
    }

    /// Validates that a captured audio buffer meets the minimum duration required for transcription.
    public static func validateDuration(
        _ buffer: AudioBuffer,
        minimumDuration: TimeInterval = 0.3
    ) throws {
        let safeMinimum = minimumDuration.isFinite ? max(0, minimumDuration) : 0.3
        guard !buffer.isEmpty, buffer.duration >= safeMinimum else {
            throw DictationError.recordingTooShort
        }
    }

    /// Resamples mono Float32 PCM samples from `inputRate` to `outputRate` using linear interpolation.
    public static func resampleLinear(
        _ samples: [Float],
        from inputRate: Double,
        to outputRate: Double = 16_000
    ) -> [Float] {
        guard
            !samples.isEmpty,
            inputRate.isFinite,
            outputRate.isFinite,
            inputRate > 0,
            outputRate > 0
        else {
            return []
        }

        if inputRate == outputRate {
            return samples.map { $0.isFinite ? $0 : 0 }
        }

        let ratio = outputRate / inputRate
        let outputCount = max(1, Int((Double(samples.count) * ratio).rounded()))
        let step = inputRate / outputRate
        let maxIndex = samples.count - 1

        var output = [Float](repeating: 0, count: outputCount)
        for index in 0..<outputCount {
            let sourcePosition = Double(index) * step
            let lowerIndex = min(Int(sourcePosition), maxIndex)
            let upperIndex = min(lowerIndex + 1, maxIndex)
            let fraction = Float(max(0, sourcePosition - Double(lowerIndex)))

            let lowerSample = samples[lowerIndex].isFinite ? samples[lowerIndex] : 0
            let upperSample = samples[upperIndex].isFinite ? samples[upperIndex] : 0
            output[index] = lowerSample + fraction * (upperSample - lowerSample)
        }
        return output
    }
}
