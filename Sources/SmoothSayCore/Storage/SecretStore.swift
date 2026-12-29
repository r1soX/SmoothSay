import Foundation
import Security

/// Errors raised by ``SecretStoreAdapter`` implementations.
public enum SecretStoreError: Error, Sendable, Equatable, LocalizedError {
    case invalidKey
    case invalidData
    case keychainFailure(status: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidKey:
            return "Secret store key must not be empty."
        case .invalidData:
            return "Stored secret data could not be decoded as UTF-8."
        case let .keychainFailure(status, message):
            return "Keychain operation failed (\(status)): \(message)"
        }
    }
}

/// Seam for persisting sensitive credentials (e.g. cloud LLM API keys) outside `UserDefaults` and JSON.
public protocol SecretStoreAdapter: Sendable {
    func save(key: String, value: String) throws
    func load(key: String) throws -> String?
    func delete(key: String) throws
}

/// Production ``SecretStoreAdapter`` backed by the macOS Keychain (`SecItem*`).
public final class KeychainSecretStore: SecretStoreAdapter, @unchecked Sendable {
    public let service: String
    private let lock = NSLock()

    public init(service: String = "com.smoothsay.app") {
        self.service = service
    }

    public func save(key: String, value: String) throws {
        let normalizedKey = try validateKey(key)
        guard let encodedValue = value.data(using: .utf8) else {
            throw SecretStoreError.invalidData
        }

        try lock.withLock {
            let query = baseQuery(for: normalizedKey)
            let updateAttributes: [String: Any] = [
                kSecValueData as String: encodedValue,
            ]

            let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
            if updateStatus == errSecSuccess {
                return
            }
            if updateStatus != errSecItemNotFound {
                throw makeKeychainError(status: updateStatus)
            }

            var addQuery = query
            addQuery[kSecValueData as String] = encodedValue
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw makeKeychainError(status: addStatus)
            }
        }
    }

    public func load(key: String) throws -> String? {
        let normalizedKey = try validateKey(key)

        return try lock.withLock {
            var query = baseQuery(for: normalizedKey)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)

            if status == errSecItemNotFound {
                return nil
            }
            guard status == errSecSuccess else {
                throw makeKeychainError(status: status)
            }
            guard let data = result as? Data,
                  let decoded = String(data: data, encoding: .utf8) else {
                throw SecretStoreError.invalidData
            }
            return decoded
        }
    }

    public func delete(key: String) throws {
        let normalizedKey = try validateKey(key)

        try lock.withLock {
            let query = baseQuery(for: normalizedKey)
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw makeKeychainError(status: status)
            }
        }
    }

    private func validateKey(_ key: String) throws -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SecretStoreError.invalidKey
        }
        return trimmed
    }

    private func baseQuery(for account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func makeKeychainError(status: OSStatus) -> SecretStoreError {
        let message = (SecCopyErrorMessageString(status, nil) as String?) ?? "Unknown OSStatus error"
        return .keychainFailure(status: status, message: message)
    }
}

/// Thread-safe in-memory ``SecretStoreAdapter`` for unit tests and ephemeral contexts.
public final class InMemorySecretStore: SecretStoreAdapter, @unchecked Sendable {
    private var storage: [String: String]
    private let lock = NSLock()

    public init(initialValues: [String: String] = [:]) {
        self.storage = initialValues
    }

    public func save(key: String, value: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SecretStoreError.invalidKey
        }
        lock.withLock {
            storage[trimmed] = value
        }
    }

    public func load(key: String) throws -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SecretStoreError.invalidKey
        }
        return lock.withLock {
            storage[trimmed]
        }
    }

    public func delete(key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SecretStoreError.invalidKey
        }
        _ = lock.withLock {
            storage.removeValue(forKey: trimmed)
        }
    }
}
