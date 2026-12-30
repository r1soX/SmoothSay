import Foundation

/// Immutable HTTP response value returned by ``HTTPTransport``.
public struct HTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let data: Data
    public let headers: [String: String]

    public init(statusCode: Int, data: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.data = data
        self.headers = headers
    }

    /// Performs a case-insensitive lookup for an HTTP response header value.
    public func headerValue(for name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// Seam for executing HTTP requests cleanly in production and unit tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// Production ``HTTPTransport`` backed by `URLSession`.
public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DictationError.transcriptionFailed("Received a non-HTTP response.")
        }
        var headers: [String: String] = [:]
        for (key, value) in httpResponse.allHeaderFields {
            if let keyString = key as? String, let valueString = value as? String {
                headers[keyString] = valueString
            }
        }
        return HTTPResponse(statusCode: httpResponse.statusCode, data: data, headers: headers)
    }
}

private struct GroqSuccessPayload: Decodable {
    let text: String
    let language: String?
}

private struct GroqErrorDetail: Decodable {
    let message: String?
}

private struct GroqErrorPayload: Decodable {
    let error: GroqErrorDetail?
}

/// Cloud Whisper transcription fallback backed by Groq's OpenAI-compatible audio transcriptions endpoint.
public struct GroqWhisperAdapter: STTEngineAdapter {
    private static let transcriptionsURL = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!

    private let apiKeyProvider: @Sendable () -> String?
    private let model: String
    private let timeout: TimeInterval
    private let transport: any HTTPTransport

    public init(
        apiKeyProvider: @escaping @Sendable () -> String?,
        model: String = "whisper-large-v3-turbo",
        timeout: TimeInterval = 30,
        transport: HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.apiKeyProvider = apiKeyProvider
        self.model = model
        self.timeout = timeout.isFinite ? max(1, timeout) : 30
        self.transport = transport
    }

    public func transcribe(_ audio: AudioBuffer, context: STTContext) async throws -> TranscriptResult {
        try Task.checkCancellation()

        guard !audio.isEmpty, audio.sampleRate > 0 else {
            throw DictationError.transcriptionFailed("Audio buffer is empty or has an invalid sample rate.")
        }

        guard let apiKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw DictationError.transcriptionFailed("Groq API key is not configured.")
        }

        let wavData = WAVEncoder.encode16BitMonoPCM(samples: audio.samples, sampleRate: audio.sampleRate)
        let request = makeRequest(wavData: wavData, context: context, apiKey: apiKey)

        let response = try await executeRequest(request)
        try Task.checkCancellation()

        return try parseResponse(response, audioDuration: audio.duration, context: context)
    }

    private func executeRequest(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DictationError {
            throw error
        } catch {
            throw DictationError.transcriptionFailed("Groq Whisper request failed: \(error.localizedDescription)")
        }
    }

    private func parseResponse(
        _ response: HTTPResponse,
        audioDuration: TimeInterval,
        context: STTContext
    ) throws -> TranscriptResult {
        guard (200...299).contains(response.statusCode) else {
            let apiMessage = try? JSONDecoder().decode(GroqErrorPayload.self, from: response.data).error?.message
            let detail = apiMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let detail, !detail.isEmpty {
                throw DictationError.transcriptionFailed("Groq Whisper HTTP \(response.statusCode): \(detail)")
            }
            throw DictationError.transcriptionFailed("Groq Whisper HTTP \(response.statusCode).")
        }

        let payload: GroqSuccessPayload
        do {
            payload = try JSONDecoder().decode(GroqSuccessPayload.self, from: response.data)
        } catch {
            throw DictationError.transcriptionFailed("Failed to decode Groq Whisper response.")
        }

        let normalizedText = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = payload.language ?? normalizedLanguageHint(context.languageHint)

        return TranscriptResult(
            text: normalizedText,
            language: language,
            duration: audioDuration,
            engineName: "groq-whisper"
        )
    }

    private func makeRequest(wavData: Data, context: STTContext, apiKey: String) -> URLRequest {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: Self.transcriptionsURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = buildMultipartBody(boundary: boundary, wavData: wavData, context: context)
        return request
    }

    private func buildMultipartBody(
        boundary: String,
        wavData: Data,
        context: STTContext
    ) -> Data {
        var body = Data()
        appendAudioPart(wavData: wavData, boundary: boundary, to: &body)
        appendTextField(name: "model", value: model, boundary: boundary, to: &body)
        appendTextField(name: "response_format", value: "json", boundary: boundary, to: &body)

        if let language = normalizedLanguageHint(context.languageHint) {
            appendTextField(name: "language", value: language, boundary: boundary, to: &body)
        }

        if let prompt = context.initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prompt.isEmpty {
            appendTextField(name: "prompt", value: prompt, boundary: boundary, to: &body)
        }

        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    private func appendAudioPart(wavData: Data, boundary: String, to body: inout Data) {
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(wavData)
        body.append(Data("\r\n".utf8))
    }

    private func appendTextField(
        name: String,
        value: String,
        boundary: String,
        to body: inout Data
    ) {
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        body.append(Data("\(value)\r\n".utf8))
    }

    private func normalizedLanguageHint(_ hint: String?) -> String? {
        guard let trimmed = hint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "auto" else {
            return nil
        }
        return trimmed
    }
}
