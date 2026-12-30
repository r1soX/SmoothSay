import Foundation

/// Runs `llama.cpp` inside an isolated helper subprocess (`smoothsay-llm` or dev `llama-server`)
/// listening on an ephemeral `127.0.0.1` port and terminates it after an idle timeout to reclaim
/// 100% of unified RAM.
public actor LocalLlamaHelperAdapter: PostProcessorAdapter {
    private struct StartupAttempt {
        let generation: UInt64
        let helperURL: URL
        let modelURL: URL
        let task: Task<HelperProcessBox, Error>
    }

    private let modelURLProvider: @Sendable () async -> URL?
    private let helperURLProvider: @Sendable () -> URL?
    private let toneProvider: @Sendable () -> PostProcessingTone
    private let idleUnloadInterval: TimeInterval
    private let startupTimeout: TimeInterval
    private let requestTimeout: TimeInterval
    private let transport: any HTTPTransport

    private var processBox: HelperProcessBox?
    private var startupAttempt: StartupAttempt?
    private var startupGeneration: UInt64 = 0
    private var idleUnloadTask: Task<Void, Never>?
    private var idleUnloadGeneration: UInt64 = 0
    private var activeRequestCount: Int = 0

    public init(
        modelURLProvider: @escaping @Sendable () async -> URL?,
        helperURLProvider: @escaping @Sendable () -> URL? = { LocalLlamaHelperAdapter.defaultHelperURL() },
        toneProvider: @escaping @Sendable () -> PostProcessingTone = { .natural },
        idleUnloadInterval: TimeInterval = 300,
        startupTimeout: TimeInterval = 15,
        requestTimeout: TimeInterval = 30,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.modelURLProvider = modelURLProvider
        self.helperURLProvider = helperURLProvider
        self.toneProvider = toneProvider
        self.idleUnloadInterval = idleUnloadInterval.isFinite ? max(0, idleUnloadInterval) : 300
        self.startupTimeout = startupTimeout.isFinite ? max(0.2, startupTimeout) : 15
        self.requestTimeout = requestTimeout.isFinite ? max(1, requestTimeout) : 30
        self.transport = transport
    }

    deinit {
        idleUnloadTask?.cancel()
        startupAttempt?.task.cancel()
    }

    /// Indicates whether a helper subprocess is currently alive.
    public var isHelperRunning: Bool {
        processBox?.process.isRunning ?? false
    }

    /// Terminates the running helper subprocess immediately and reclaims unified RAM.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        startupAttempt?.task.cancel()
        startupAttempt = nil
        processBox?.terminate()
        processBox = nil
    }

    public func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try await runWithHelper(rawText: rawText) { client in
            try await client.process(rawText, context: context, dictionary: dictionary)
        }
    }

    func runWithHelper(
        rawText: String,
        operation: (OpenAICompatibleLLMAdapter) async throws -> String
    ) async throws -> String {
        try Task.checkCancellation()

        activeRequestCount += 1
        defer {
            activeRequestCount -= 1
            if activeRequestCount == 0 {
                scheduleIdleUnload()
            }
        }

        let helperURL = try resolveExecutableHelperURL()
        let modelURL = try await resolveExistingModelURL()

        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return rawText
        }

        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        let activeBox = try await ensureHelperRunning(helperURL: helperURL, modelURL: modelURL)
        let baseURL = URL(string: "http://127.0.0.1:\(activeBox.port)/v1")!
        let client = OpenAICompatibleLLMAdapter(
            baseURL: baseURL,
            model: modelURL.lastPathComponent,
            apiKeyProvider: { activeBox.apiKey },
            toneProvider: toneProvider,
            timeout: requestTimeout,
            maxTokens: 1024,
            transport: transport
        )

        do {
            let result = try await operation(client)
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw mapRequestError(error, activeBox: activeBox)
        }
    }

    private func mapRequestError(_ error: any Error, activeBox: HelperProcessBox) -> any Error {
        if !activeBox.process.isRunning {
            let status = activeBox.process.terminationStatus
            let snippet = activeBox.recentStderrSnippet()
            if processBox === activeBox {
                unload()
            }
            if let snippet {
                return DictationError.postProcessingFailed(
                    "Local LLM helper crashed (exit \(status)): \(snippet)"
                )
            }
            return DictationError.postProcessingFailed(
                "Local LLM helper exited unexpectedly (exit \(status))."
            )
        }
        if let dictationError = error as? DictationError {
            return dictationError
        }
        return DictationError.postProcessingFailed(
            "Local LLM helper request failed: \(error.localizedDescription)"
        )
    }

    func resolveExecutableHelperURL() throws -> URL {
        guard let helperURL = helperURLProvider(),
              FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            throw DictationError.postProcessingFailed(
                "Local LLM helper binary (smoothsay-llm / llama-server) is missing or not executable."
            )
        }
        return helperURL
    }

    func resolveExistingModelURL() async throws -> URL {
        guard let modelURL = await modelURLProvider() else {
            throw DictationError.postProcessingFailed("No local LLM GGUF model file is configured.")
        }

        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: modelURL.path, isDirectory: &isDirectory)
        guard exists, !isDirectory.boolValue else {
            throw DictationError.postProcessingFailed(
                "Local LLM GGUF model file not found at \(modelURL.lastPathComponent)."
            )
        }
        return modelURL
    }

    func ensureHelperRunning(helperURL: URL, modelURL: URL) async throws -> HelperProcessBox {
        try Task.checkCancellation()

        if let existing = processBox,
           existing.process.isRunning,
           existing.helperURL == helperURL,
           existing.modelURL == modelURL {
            return existing
        }

        if let inFlight = startupAttempt {
            if inFlight.helperURL == helperURL, inFlight.modelURL == modelURL {
                let box = try await inFlight.task.value
                try Task.checkCancellation()
                return box
            }
            unload()
        } else if processBox != nil {
            unload()
        }

        startupGeneration &+= 1
        let generation = startupGeneration
        let task = Task { [weak self] () throws -> HelperProcessBox in
            guard let self else {
                throw CancellationError()
            }
            return try await self.launchAndWaitUntilHealthy(
                helperURL: helperURL,
                modelURL: modelURL,
                generation: generation
            )
        }
        startupAttempt = StartupAttempt(
            generation: generation,
            helperURL: helperURL,
            modelURL: modelURL,
            task: task
        )

        let box = try await task.value
        try Task.checkCancellation()
        return box
    }

    private func launchAndWaitUntilHealthy(
        helperURL: URL,
        modelURL: URL,
        generation: UInt64
    ) async throws -> HelperProcessBox {
        defer {
            if startupAttempt?.generation == generation {
                startupAttempt = nil
            }
        }

        try Task.checkCancellation()

        let box = try spawnHelperBox(helperURL: helperURL, modelURL: modelURL)
        do {
            try await waitUntilHealthy(
                box: box,
                startupTimeout: startupTimeout,
                transport: transport
            )
            try Task.checkCancellation()
            guard startupAttempt?.generation == generation else {
                box.terminate()
                throw CancellationError()
            }
            processBox = box
            return box
        } catch {
            box.terminate()
            throw error
        }
    }

    func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadGeneration &+= 1
        guard activeRequestCount == 0, idleUnloadInterval > 0, processBox != nil else {
            idleUnloadTask = nil
            return
        }

        let generation = idleUnloadGeneration
        let interval = idleUnloadInterval
        idleUnloadTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(interval))
                await self?.unloadIfIdle(generation: generation)
            } catch {
                // Cancelled when a new request begins or adapter is unloaded.
            }
        }
    }

    func cancelIdleUnload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    func hasActiveRequests() -> Bool {
        activeRequestCount > 0
    }

    private func unloadIfIdle(generation: UInt64) {
        guard !Task.isCancelled,
              activeRequestCount == 0,
              idleUnloadGeneration == generation else {
            return
        }
        unload()
    }
}

extension LocalLlamaHelperAdapter {
    /// Default directory where SmoothSay stores its managed `llama-server` runtime.
    public static func managedRuntimeDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SmoothSay", isDirectory: true)
            .appendingPathComponent("Runtime", isDirectory: true)
    }

    /// Default path to SmoothSay's managed `llama-server` binary.
    public static func managedHelperURL() -> URL {
        managedRuntimeDirectoryURL().appendingPathComponent("llama-server", isDirectory: false)
    }

    /// Locates the bundled `Contents/Helpers/smoothsay-llm`, managed `Runtime/llama-server`,
    /// or dev `llama-server` executable.
    public static func defaultHelperURL() -> URL? {
        let candidates: [URL?] = [
            Bundle.main.url(forAuxiliaryExecutable: "smoothsay-llm"),
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Helpers/smoothsay-llm", isDirectory: false),
            managedHelperURL(),
            URL(fileURLWithPath: "/opt/homebrew/bin/llama-server", isDirectory: false),
        ]

        return candidates.compactMap { $0 }.first { candidate in
            FileManager.default.isExecutableFile(atPath: candidate.path)
        }
    }
}

public extension LocalLlamaHelperAdapter {
    func editSelectedText(
        _ selectedText: String,
        instruction: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try await runWithHelper(rawText: selectedText) { client in
            try await client.editSelectedText(
                selectedText,
                instruction: instruction,
                context: context,
                dictionary: dictionary
            )
        }
    }
}
