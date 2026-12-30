@preconcurrency import AVFoundation
import Foundation

/// Decodes common audio files (`.m4a`, `.mp3`, `.wav`, `.aac`, `.aiff`, `.caf`, `.flac`, `.ogg`)
/// into a `16 kHz mono Float32` ``AudioBuffer`` ready for local Whisper transcription.
public enum AudioFileDecoder {
    public static func decodeTo16kHzMono(url: URL) throws -> AudioBuffer {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw DictationError.audioCaptureFailed(
                "Could not open audio file \(url.lastPathComponent): \(error.localizedDescription)"
            )
        }

        let inputFormat = audioFile.processingFormat
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw DictationError.audioCaptureFailed("Failed to construct target 16 kHz format.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw DictationError.audioCaptureFailed(
                "Unsupported audio format in \(url.lastPathComponent)."
            )
        }

        var outputSamples: [Float] = []
        let chunkFrames: AVAudioFrameCount = 8_192
        let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)

        while let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: chunkFrames) {
            try audioFile.read(into: inputBuffer, frameCount: chunkFrames)
            if inputBuffer.frameLength == 0 {
                break
            }
            let chunk = try convertChunk(
                inputBuffer,
                ratio: ratio,
                converter: converter,
                targetFormat: targetFormat
            )
            outputSamples.append(contentsOf: chunk)
        }

        guard !outputSamples.isEmpty else {
            throw DictationError.audioCaptureFailed("Audio file contained no decodable audio frames.")
        }

        return AudioBuffer(samples: outputSamples, sampleRate: 16_000)
    }

    private static func convertChunk(
        _ inputBuffer: AVAudioPCMBuffer,
        ratio: Double,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) throws -> [Float] {
        let estimated = Double(inputBuffer.frameLength) * ratio
        let outCapacity = max(1, AVAudioFrameCount(estimated.rounded(.up)) + 32)
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return []
        }

        var provided = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if status == .error, let conversionError {
            throw DictationError.audioCaptureFailed(conversionError.localizedDescription)
        }

        guard outputBuffer.frameLength > 0,
              let channelData = outputBuffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }
}
