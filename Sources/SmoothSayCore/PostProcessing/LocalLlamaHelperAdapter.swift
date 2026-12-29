import Darwin
import Foundation
import os

/// Owns the spawned `smoothsay-llm` / `llama-server` subprocess and guarantees termination on deinit.
private final class HelperProcessBox: @unchecked Sendable {
    let process: Process
    let port: UInt16
    let helperURL: URL
    let modelURL: URL
    private let stderrPipe: Pipe
    private let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())

    init(process: Process, port: UInt16, helperURL: URL, modelURL: URL, stderrPipe: Pipe) {
        self.process = process
        self.port = port
        self.helperURL = helperURL
        self.modelURL = modelURL
        self.stderrPipe = stderrPipe

        let buffer = stderrBuffer
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            buffer.withLock { existing in
                existing.append(chunk)
                if existing.count > 2048 {
                    existing = Data(existing.suffix(2048))
                }
            }
        }
    }

    deinit {
        terminate()
    }

    func terminate() {
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
        }
    }

    func recentStderrSnippet() -> String? {
        let data = stderrBuffer.withLock { $0 }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else {
            return nil
        }
        return text
    }
}

/// Runs `llama.cpp` inside an isolated helper subprocess (`smoothsay-llm` or dev `llama-server`)
/// listening on an ephemeral `127.0.0.1` port and terminates it after an idle timeout to reclaim
/// 100% of unified RAM.
public actor LocalLlamaHelperAdapter: PostProcessorAdapter {
    private let modelURLProvider: @Sendable () async -> URL?
    private let helperURLProvider: @Sendable () -> URL?
    private let idleUnloadInterval: TimeInterval
    private let startupTimeout: TimeInterval
    private let requestTimeout: TimeInterval
    private let transport: any HTTPTransport

    private var processBox: HelperProcessBox?
    private var idleUnloadTask: Task<Void, Never>?
    private var idleUnloadGeneration: UInt64 = 0

    public init(
        modelURLProvider: @escaping @Sendable () async -> URL?,
        helperURLProvider: @escaping @Sendable () -> URL? = { LocalLlamaHelperAdapter.defaultHelperURL() },
        idleUnloadInterval: TimeInterval = 300,
        startupTimeout: TimeInterval = 15,
        requestTimeout: TimeInterval = 30,
        transport: any HTTPTransport = URLSessionHTTPTransport()
    ) {
        self.modelURLProvider = modelURLProvider
        self.helperURLProvider = helperURLProvider
        self.idleUnloadInterval = idleUnloadInterval.isFinite ? max(0, idleUnloadInterval) : 300
        self.startupTimeout = startupTimeout.isFinite ? max(0.2, startupTimeout) : 15
        self.requestTimeout = requestTimeout.isFinite ? max(1, requestTimeout) : 30
        self.transport = transport
    }

    deinit {
        idleUnloadTask?.cancel()
    }

    /// Indicates whether a helper subprocess is currently alive.
    public var isHelperRunning: Bool {
        processBox?.process.isRunning ?? false
    }

    /// Locates the bundled `Contents/Helpers/smoothsay-llm` executable or dev `llama-server`.
    public static func defaultHelperURL() -> URL? {
        let candidates: [URL?] = [
            Bundle.main.url(forAuxiliaryExecutable: "smoothsay-llm"),
            Bundle.main.bundleURL
                .appendingPathComponent("Contents/Helpers/smoothsay-llm", isDirectory: false),
            URL(fileURLWithPath: "/opt/homebrew/bin/llama-server", isDirectory: false),
            URL(fileURLWithPath: "/usr/local/bin/llama-server", isDirectory: false),
        ]

        return candidates.compactMap { $0 }.first { candidate in
            FileManager.default.isExecutableFile(atPath: candidate.path)
        }
    }

    /// Terminates the running helper subprocess immediately and reclaims unified RAM.
    public func unload() {
        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        processBox?.terminate()
        processBox = nil
    }

    public func process(
        _ rawText: String,
        context: AppContext,
        dictionary: [DictionaryEntry]
    ) async throws -> String {
        try Task.checkCancellation()

        let helperURL = try resolveExecutableHelperURL()
        let modelURL = try await resolveExistingModelURL()

        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return rawText
        }

        idleUnloadGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        let activeBox = try await ensureHelperRunning(helperURL: helperURL, modelURL: modelURL)
        defer { scheduleIdleUnload() }

        let baseURL = URL(string: "http://127.0.0.1:\(activeBox.port)/v1")!
        let client = OpenAICompatibleLLMAdapter(
            baseURL: baseURL,
            model: modelURL.lastPathComponent,
            timeout: requestTimeout,
            transport: transport
        )

        do {
            let result = try await client.process(rawText, context: context, dictionary: dictionary)
            try Task.checkCancellation()
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if !activeBox.process.isRunning {
                let status = activeBox.process.terminationStatus
                let snippet = activeBox.recentStderrSnippet()
                unload()
                if let snippet {
                    throw DictationError.postProcessingFailed(
                        "Local LLM helper crashed (exit \(status)): \(snippet)"
                    )
                }
                throw DictationError.postProcessingFailed(
                    "Local LLM helper exited unexpectedly (exit \(status))."
                )
            }
            if let dictationError = error as? DictationError {
                throw dictationError
            }
            throw DictationError.postProcessingFailed(
                "Local LLM helper request failed: \(error.localizedDescription)"
            )
        }
    }

    private func resolveExecutableHelperURL() throws -> URL {
        guard let helperURL = helperURLProvider(),
              FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            throw DictationError.postProcessingFailed(
                "Local LLM helper binary (smoothsay-llm / llama-server) is missing or not executable."
            )
        }
        return helperURL
    }

    private func resolveExistingModelURL() async throws -> URL {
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

    private func ensureHelperRunning(helperURL: URL, modelURL: URL) async throws -> HelperProcessBox {
        if let existing = processBox,
           existing.process.isRunning,
           existing.helperURL == helperURL,
           existing.modelURL == modelURL {
            return existing
        }

        unload()

        let port = try allocateEphemeralLoopbackPort()
        let process = Process()
        let stderrPipe = Pipe()
        process.executableURL = helperURL
        process.arguments = [
            "--model", modelURL.path,
            "--host", "127.0.0.1",
            "--port", String(port),
            "--ctx-size", "2048",
            "--n-gpu-layers", "99",
            "--log-disable",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        let box = HelperProcessBox(
            process: process,
            port: port,
            helperURL: helperURL,
            modelURL: modelURL,
            stderrPipe: stderrPipe
        )

        do {
            try process.run()
        } catch {
            box.terminate()
            throw DictationError.postProcessingFailed(
                "Failed to launch local LLM helper: \(error.localizedDescription)"
            )
        }

        processBox = box
        do {
            try await waitUntilHealthy(box: box)
            return box
        } catch {
            unload()
            throw error
        }
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        idleUnloadGeneration &+= 1
        guard idleUnloadInterval > 0 else {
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

    private func unloadIfIdle(generation: UInt64) {
        guard !Task.isCancelled, idleUnloadGeneration == generation else {
            return
        }
        unload()
    }
}

private extension LocalLlamaHelperAdapter {
    func waitUntilHealthy(box: HelperProcessBox) async throws {
        let healthURL = URL(string: "http://127.0.0.1:\(box.port)/health")!
        let deadline = ContinuousClock.now + .seconds(startupTimeout)

        while ContinuousClock.now < deadline {
            try Task.checkCancellation()

            if !box.process.isRunning {
                let status = box.process.terminationStatus
                if let snippet = box.recentStderrSnippet() {
                    throw DictationError.postProcessingFailed(
                        "Local LLM helper exited during startup (exit \(status)): \(snippet)"
                    )
                }
                throw DictationError.postProcessingFailed(
                    "Local LLM helper exited during startup (exit \(status))."
                )
            }

            var request = URLRequest(url: healthURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 1.0

            if let response = try? await transport.send(request),
               (200...299).contains(response.statusCode) {
                return
            }

            try await Task.sleep(for: .milliseconds(50))
        }

        throw DictationError.postProcessingFailed(
            "Local LLM helper timed out waiting to become ready on 127.0.0.1:\(box.port)."
        )
    }

    func allocateEphemeralLoopbackPort() throws -> UInt16 {
        let fileDescriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fileDescriptor >= 0 else {
            throw DictationError.postProcessingFailed("Unable to allocate local socket for LLM helper.")
        }
        defer { _ = Darwin.close(fileDescriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(
                    fileDescriptor,
                    sockaddrPointer,
                    socklen_t(MemoryLayout<sockaddr_in>.size)
                )
            }
        }
        guard bindResult == 0 else {
            throw DictationError.postProcessingFailed("Unable to bind ephemeral port on 127.0.0.1.")
        }

        var boundAddress = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.getsockname(fileDescriptor, sockaddrPointer, &addressLength)
            }
        }
        guard nameResult == 0 else {
            throw DictationError.postProcessingFailed("Unable to resolve ephemeral port on 127.0.0.1.")
        }

        return UInt16(bigEndian: boundAddress.sin_port)
    }
}
