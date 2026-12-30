@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

/// Seam for streaming live word-by-word captions from real-time microphone audio.
public protocol LiveCaptionAdapter: Sendable {
    func start(languageHint: String?, onPartialText: @escaping @Sendable (String) -> Void)
    func appendSamples(_ samples: [Float], sampleRate: Int)
    func stop()
}

/// Streams on-device partial speech recognition captions using macOS `SFSpeechRecognizer`.
public final class AppleLiveCaptionAdapter: LiveCaptionAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private let localeOverrideProvider: (@Sendable () -> Locale?)?
    private let isEnabledProvider: (@Sendable () -> Bool)?
    private var isActive = false
    private var generation: UInt64 = 0
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var cachedFormat: AVAudioFormat?
    private var cachedSampleRate = 0

    public init(
        localeOverrideProvider: (@Sendable () -> Locale?)? = nil,
        isEnabledProvider: (@Sendable () -> Bool)? = nil
    ) {
        self.localeOverrideProvider = localeOverrideProvider
        self.isEnabledProvider = isEnabledProvider
    }

    deinit {
        stop()
    }

    public func start(languageHint: String?, onPartialText: @escaping @Sendable (String) -> Void) {
        if let isEnabledProvider, !isEnabledProvider() {
            stop()
            return
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return
        }
        let overrideLocale = localeOverrideProvider?()
        guard let speechRecognizer = Self.makeRecognizer(
            languageHint: languageHint,
            overrideLocale: overrideLocale
        ) else {
            return
        }

        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = speechRecognizer.supportsOnDeviceRecognition

        let (previousRequest, previousTask, activeGeneration) = withLock {
            let prevRequest = request
            let prevTask = task
            isActive = true
            generation &+= 1
            recognizer = speechRecognizer
            request = recognitionRequest
            task = nil
            return (prevRequest, prevTask, generation)
        }
        previousRequest?.endAudio()
        previousTask?.cancel()

        installRecognitionTask(
            recognizer: speechRecognizer,
            request: recognitionRequest,
            generation: activeGeneration,
            onPartialText: onPartialText
        )
    }

    private func installRecognitionTask(
        recognizer speechRecognizer: SFSpeechRecognizer,
        request recognitionRequest: SFSpeechAudioBufferRecognitionRequest,
        generation activeGeneration: UInt64,
        onPartialText: @escaping @Sendable (String) -> Void
    ) {
        let recognitionTask = speechRecognizer.recognitionTask(
            with: recognitionRequest
        ) { [weak self] result, _ in
            guard let self, let result else {
                return
            }
            let stillActive = self.withLock {
                self.isActive && self.generation == activeGeneration
            }
            guard stillActive else {
                return
            }
            let text = result.bestTranscription.formattedString
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            onPartialText(text)
        }

        let shouldCancelTask = withLock {
            guard isActive, generation == activeGeneration else {
                return true
            }
            task = recognitionTask
            return false
        }
        if shouldCancelTask {
            recognitionTask.cancel()
        }
    }

    public func appendSamples(_ samples: [Float], sampleRate: Int) {
        guard !samples.isEmpty, sampleRate > 0 else {
            return
        }

        lock.lock()
        defer { lock.unlock() }

        guard isActive, let activeRequest = request else {
            return
        }
        guard let format = audioFormatLocked(sampleRate: sampleRate),
              let buffer = Self.makePCMBuffer(from: samples, format: format)
        else {
            return
        }
        activeRequest.append(buffer)
    }

    public func stop() {
        let (activeRequest, activeTask) = withLock {
            isActive = false
            generation &+= 1
            let currentRequest = request
            let currentTask = task
            request = nil
            task = nil
            recognizer = nil
            return (currentRequest, currentTask)
        }
        activeRequest?.endAudio()
        activeTask?.cancel()
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func audioFormatLocked(sampleRate: Int) -> AVAudioFormat? {
        if let cachedFormat, cachedSampleRate == sampleRate {
            return cachedFormat
        }
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        )
        cachedFormat = format
        cachedSampleRate = sampleRate
        return format
    }

    private static func makeRecognizer(
        languageHint: String?,
        overrideLocale: Locale?
    ) -> SFSpeechRecognizer? {
        let preferredLocale: Locale
        if let overrideLocale {
            preferredLocale = overrideLocale
        } else {
            let normalizedHint = languageHint?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch normalizedHint {
            case "ru":
                preferredLocale = Locale(identifier: "ru-RU")
            case "en":
                preferredLocale = Locale(identifier: "en-US")
            default:
                preferredLocale = Locale.current
            }
        }

        if let recognizer = SFSpeechRecognizer(locale: preferredLocale) {
            if recognizer.isAvailable || preferredLocale.identifier == "ru-RU" {
                return recognizer
            }
            if let fallback = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")),
               fallback.isAvailable {
                return fallback
            }
            return recognizer
        }
        return SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    }

    private static func makePCMBuffer(
        from samples: [Float],
        format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData?[0]
        else {
            return nil
        }
        buffer.frameLength = frameCount
        samples.withUnsafeBufferPointer { source in
            guard let baseAddress = source.baseAddress else {
                return
            }
            channelData.update(from: baseAddress, count: samples.count)
        }
        return buffer
    }
}
