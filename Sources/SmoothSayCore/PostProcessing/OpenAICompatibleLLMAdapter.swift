import Foundation

private struct ChatCompletionMessage: Codable {
    let role: String
    let content: String
}

private struct ChatCompletionRequestBody: Encodable {
    let model: String
    let messages: [ChatCompletionMessage]
    let temperature: Double
    let stream: Bool
    let maxTokens: Int?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case stream
        case maxTokens = "max_tokens"
    }
}

private struct ChatCompletionChoice: Decodable {
    let message: ChatCompletionMessage?
}

private struct ChatCompletionResponseBody: Decodable {
    let choices: [ChatCompletionChoice]
}

private struct OpenAIErrorDetail: Decodable {
    let message: String?
}

private struct OpenAIErrorPayload: Decodable {
    let error: OpenAIErrorDetail?
}

/// OpenAI-compatible `/v1/chat/completions` post-processor supporting both localhost (`Ollama`/`LM Studio`)
/// and cloud endpoints (Groq, OpenAI, OpenRouter). Unconditionally enforces ``SecretRedactor``
/// before any non-localhost network request and restores secrets locally afterwards.
public struct OpenAICompatibleLLMAdapter: PostProcessorAdapter {
    private let baseURL: URL
    private let model: String
    private let apiKeyProvider: @Sendable () -> String?
    private let toneProvider: @Sendable () -> PostProcessingTone
    private let timeout: TimeInterval
    private let temperature: Double
    private let maxTokens: Int?
    private let transport: any HTTPTransport

    public init(
        baseURL: URL,
        model: String,
        apiKeyProvider: @escaping @Sendable () -> String? = { nil },
        toneProvider: @escaping @Sendable () -> PostProcessingTone = { .natural },
        timeout: TimeInterval = 15,
        temperature: Double = 0.1,
        maxTokens: Int? = nil,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.baseURL = baseURL
        self.model = model
        self.apiKeyProvider = apiKeyProvider
        self.toneProvider = toneProvider
        self.timeout = timeout.isFinite ? max(1, timeout) : 15
        self.temperature = temperature.isFinite ? min(max(temperature, 0), 2) : 0.1
        self.maxTokens = maxTokens
        self.transport = transport
    }

    public func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try await sendCompletion(
            rawText: rawText,
            systemPrompt: PromptProfiles.systemPrompt(
                for: context.category,
                dictionary: dictionary,
                tone: toneProvider()
            )
        )
    }

    public func translate(
        _ rawText: String,
        target: TranslationMode,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        guard target != .off else {
            return try await process(rawText, context: context, dictionary: dictionary)
        }
        return try await sendCompletion(
            rawText: rawText,
            systemPrompt: PromptProfiles.translationSystemPrompt(
                target: target,
                category: context.category,
                dictionary: dictionary,
                tone: toneProvider()
            )
        )
    }

    public func editSelectedText(
        _ selectedText: String,
        instruction: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try Task.checkCancellation()
        guard !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return selectedText
        }

        let isLocalhost = Self.isLocalhostURL(baseURL)
        let redaction = isLocalhost ? nil : SecretRedactor.redact(selectedText)
        let safeSelected = redaction?.sanitizedText ?? selectedText

        let request = try buildRequest(
            systemPrompt: PromptProfiles.voiceCommandSystemPrompt(
                for: context.category,
                dictionary: dictionary,
                tone: toneProvider()
            ),
            userPrompt: PromptProfiles.voiceCommandUserPrompt(
                selectedText: safeSelected,
                instruction: instruction
            )
        )

        let response = try await executeRequest(request)
        try Task.checkCancellation()

        let rawContent = try parseResponseContent(response)
        let sanitized = PromptProfiles.sanitizeLLMOutput(rawContent, rawFallback: safeSelected)

        if let vault = redaction?.vault {
            return SecretRedactor.restore(sanitized, using: vault)
        }
        return sanitized
    }

    private func sendCompletion(rawText: String, systemPrompt: String) async throws -> String {
        try Task.checkCancellation()

        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return rawText
        }

        let isLocalhost = Self.isLocalhostURL(baseURL)
        let redaction = isLocalhost ? nil : SecretRedactor.redact(rawText)
        let promptInput = redaction?.sanitizedText ?? rawText

        let request = try buildRequest(
            systemPrompt: systemPrompt,
            userPrompt: PromptProfiles.userPrompt(for: promptInput)
        )

        let response = try await executeRequest(request)
        try Task.checkCancellation()

        let rawContent = try parseResponseContent(response)
        let sanitized = PromptProfiles.sanitizeLLMOutput(rawContent, rawFallback: promptInput)

        if let vault = redaction?.vault {
            return SecretRedactor.restore(sanitized, using: vault)
        }
        return sanitized
    }

    /// Returns `true` only when `url` explicitly targets loopback (`127.0.0.1`, `localhost`, or `::1`).
    public static func isLocalhostURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    private func buildRequest(systemPrompt: String, userPrompt: String) throws -> URLRequest {
        if !Self.isLocalhostURL(baseURL), baseURL.scheme?.lowercased() != "https" {
            throw DictationError.postProcessingFailed(
                "Refusing to send API key over insecure HTTP to non-localhost endpoint."
            )
        }

        let endpointURL = Self.completionsURL(from: baseURL)
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
           !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body = ChatCompletionRequestBody(
            model: model,
            messages: [
                ChatCompletionMessage(role: "system", content: systemPrompt),
                ChatCompletionMessage(role: "user", content: userPrompt),
            ],
            temperature: temperature,
            stream: false,
            maxTokens: maxTokens
        )

        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            throw DictationError.postProcessingFailed(
                "Failed to encode LLM request payload: \(error.localizedDescription)"
            )
        }

        return request
    }

    private func executeRequest(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DictationError {
            throw error
        } catch {
            throw DictationError.postProcessingFailed("LLM request failed: \(error.localizedDescription)")
        }
    }

    private func parseResponseContent(_ response: HTTPResponse) throws -> String {
        guard (200...299).contains(response.statusCode) else {
            let apiMessage = try? JSONDecoder()
                .decode(OpenAIErrorPayload.self, from: response.data)
                .error?.message?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let apiMessage, !apiMessage.isEmpty {
                throw DictationError.postProcessingFailed(
                    "LLM HTTP \(response.statusCode): \(apiMessage)"
                )
            }
            throw DictationError.postProcessingFailed("LLM HTTP \(response.statusCode).")
        }

        let payload: ChatCompletionResponseBody
        do {
            payload = try JSONDecoder().decode(ChatCompletionResponseBody.self, from: response.data)
        } catch {
            throw DictationError.postProcessingFailed("Failed to decode LLM chat completion response.")
        }

        guard let content = payload.choices.first?.message?.content else {
            throw DictationError.postProcessingFailed("LLM response contained no message choices.")
        }

        return content
    }

    private static func completionsURL(from baseURL: URL) -> URL {
        let normalizedPath = baseURL.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.hasSuffix("chat/completions") {
            return baseURL
        }
        return baseURL.appendingPathComponent("chat/completions", isDirectory: false)
    }
}
