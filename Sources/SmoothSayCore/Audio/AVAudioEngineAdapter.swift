@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import os

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

/// Captures microphone audio via `AVAudioEngine`, resamples to `16 kHz mono Float32` using
/// `AVAudioConverter`, and recovers across audio route configuration changes.
public final class AVAudioEngineAdapter: AudioInputAdapter, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.smoothsay.audio-engine")
    private let targetFormat: AVAudioFormat
    private let inputDeviceUIDProvider: @Sendable () -> String?

    private var engine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private var tapActiveFlag: OSAllocatedUnfairLock<Bool>?
    private var onSamples: (@Sendable ([Float]) -> Void)?
    private var isRunning = false
    private var generation: UInt64 = 0

    public init(inputDeviceUIDProvider: @escaping @Sendable () -> String? = { nil }) {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            preconditionFailure("Failed to construct 16 kHz mono Float32 AVAudioFormat.")
        }
        self.targetFormat = format
        self.inputDeviceUIDProvider = inputDeviceUIDProvider
    }

    deinit {
        stop()
    }

    public func start(onSamples: @escaping @Sendable ([Float]) -> Void) throws {
        try queue.sync {
            guard !isRunning else {
                throw DictationError.audioCaptureFailed("Audio engine is already running.")
            }

            let attempts: [(usePreferredDevice: Bool, delayBeforeRetry: TimeInterval)] = [
                (true, 0.12),
                (true, 0.15),
                (false, 0),
            ]
            var lastError: (any Error)?

            for (index, attempt) in attempts.enumerated() {
                do {
                    try startSingleAttemptLocked(
                        onSamples: onSamples,
                        usePreferredDevice: attempt.usePreferredDevice
                    )
                    return
                } catch {
                    lastError = error
                    tearDownLocked()
                    if index < attempts.count - 1, attempt.delayBeforeRetry > 0 {
                        Thread.sleep(forTimeInterval: attempt.delayBeforeRetry)
                    }
                }
            }

            if let dictationError = lastError as? DictationError {
                throw dictationError
            }
            throw DictationError.audioCaptureFailed(
                lastError?.localizedDescription ?? "Failed to start audio engine."
            )
        }
    }

    private func startSingleAttemptLocked(
        onSamples: @escaping @Sendable ([Float]) -> Void,
        usePreferredDevice: Bool
    ) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        self.onSamples = onSamples
        self.generation &+= 1
        let currentGeneration = self.generation

        self.configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            guard let self else {
                return
            }
            self.queue.async { [weak self] in
                self?.handleConfigurationChange(expectedGeneration: currentGeneration)
            }
        }

        try configureAndStart(
            engine: engine,
            onSamples: onSamples,
            usePreferredDevice: usePreferredDevice
        )
        self.isRunning = true
    }

    public func stop() {
        queue.sync {
            guard isRunning || engine != nil || configObserver != nil else {
                return
            }
            tearDownLocked()
        }
    }

    private func configureAndStart(
        engine: AVAudioEngine,
        onSamples: @escaping @Sendable ([Float]) -> Void,
        usePreferredDevice: Bool = true
    ) throws {
        let inputNode = engine.inputNode
        if usePreferredDevice {
            applyPreferredInputDevice(to: inputNode)
        }
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw DictationError.audioCaptureFailed("No audio input device is available.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw DictationError.audioCaptureFailed(
                "Unable to create audio format converter for \(inputFormat.sampleRate) Hz."
            )
        }

        let activeFlag = OSAllocatedUnfairLock(initialState: true)
        self.tapActiveFlag = activeFlag

        let converterBox = UncheckedSendableBox(value: converter)
        let targetFormatBox = UncheckedSendableBox(value: targetFormat)
        let inputSampleRate = inputFormat.sampleRate
        let bufferSize: AVAudioFrameCount = 1_024

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: inputFormat) { inputBuffer, _ in
            guard activeFlag.withLock({ $0 }), inputBuffer.frameLength > 0 else {
                return
            }

            let samples = Self.convertBuffer(
                inputBuffer,
                inputSampleRate: inputSampleRate,
                converter: converterBox.value,
                targetFormat: targetFormatBox.value
            )
            if !samples.isEmpty, activeFlag.withLock({ $0 }) {
                onSamples(samples)
            }
        }

        engine.prepare()
        try engine.start()
    }

    private func applyPreferredInputDevice(to inputNode: AVAudioInputNode) {
        guard let preferredUID = inputDeviceUIDProvider(),
              var deviceID = AudioInputDeviceDiscovery.deviceID(forUID: preferredUID),
              let audioUnit = inputNode.audioUnit else {
            return
        }
        _ = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }

    private func handleConfigurationChange(expectedGeneration: UInt64) {
        guard isRunning, generation == expectedGeneration, let engine, let onSamples else {
            return
        }

        tapActiveFlag?.withLock { $0 = false }
        tapActiveFlag = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()

        do {
            try configureAndStart(engine: engine, onSamples: onSamples, usePreferredDevice: true)
        } catch {
            // Preferred device may have disconnected (e.g. AirPods); fall back to system default input.
            tapActiveFlag?.withLock { $0 = false }
            tapActiveFlag = nil
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
            do {
                try configureAndStart(engine: engine, onSamples: onSamples, usePreferredDevice: false)
            } catch {
                tapActiveFlag?.withLock { $0 = false }
                tapActiveFlag = nil
            }
        }
    }

    private func tearDownLocked() {
        isRunning = false
        generation &+= 1
        tapActiveFlag?.withLock { $0 = false }
        tapActiveFlag = nil

        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }

        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
            self.engine = nil
        }

        onSamples = nil
    }

    private static func convertBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        inputSampleRate: Double,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> [Float] {
        let ratio = targetFormat.sampleRate / max(1, inputSampleRate)
        let estimatedFrames = AVAudioFrameCount((Double(inputBuffer.frameLength) * ratio).rounded(.up)) + 16
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: max(1, estimatedFrames)
        ) else {
            return []
        }

        var hasProvidedInput = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if hasProvidedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            hasProvidedInput = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        guard
            status != .error,
            conversionError == nil,
            outputBuffer.frameLength > 0,
            let channelData = outputBuffer.floatChannelData?[0]
        else {
            return []
        }

        return Array(UnsafeBufferPointer(start: channelData, count: Int(outputBuffer.frameLength)))
    }
}
