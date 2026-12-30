import Foundation

/// Encodes mono Float32 PCM samples into standard 16-bit signed linear PCM WAV containers.
public enum WAVEncoder {
    private static let headerSize = 44

    /// Encodes `samples` into a RIFF/WAVE container (`16-bit` signed little-endian, mono).
    ///
    /// Non-finite samples (`NaN`, `±infinity`) are encoded as `0`, and finite samples are clamped to `-1.0...1.0`.
    public static func encode16BitMonoPCM(samples: [Float], sampleRate: Int = 16_000) -> Data {
        let safeSampleRate = UInt32(max(1, sampleRate))
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = safeSampleRate * UInt32(blockAlign)
        let dataByteCount = UInt32(samples.count * Int(blockAlign))
        let riffChunkSize = UInt32(36) &+ dataByteCount

        var data = Data()
        data.reserveCapacity(headerSize + Int(dataByteCount))

        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLittleEndian(riffChunkSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"

        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLittleEndian(UInt32(16), to: &data) // PCM subchunk size
        appendLittleEndian(UInt16(1), to: &data) // AudioFormat = 1 (Linear PCM)
        appendLittleEndian(channels, to: &data)
        appendLittleEndian(safeSampleRate, to: &data)
        appendLittleEndian(byteRate, to: &data)
        appendLittleEndian(blockAlign, to: &data)
        appendLittleEndian(bitsPerSample, to: &data)

        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLittleEndian(dataByteCount, to: &data)

        for sample in samples {
            let pcmSample = quantizeToInt16(sample)
            appendLittleEndian(UInt16(bitPattern: pcmSample), to: &data)
        }

        return data
    }

    private static func quantizeToInt16(_ sample: Float) -> Int16 {
        guard sample.isFinite else {
            return 0
        }
        let clamped = min(max(sample, -1.0), 1.0)
        if clamped < 0 {
            return Int16((clamped * 32_768.0).rounded())
        }
        return Int16((clamped * 32_767.0).rounded())
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { bytes in
            data.append(contentsOf: bytes)
        }
    }
}
