import Foundation
import SQLite3

/// A versioned schema migration applied atomically to a SQLite database.
public struct DatabaseMigration: Sendable, Equatable {
    public let version: Int
    public let name: String
    public let statements: [String]

    public init(version: Int, name: String, statements: [String]) {
        self.version = version
        self.name = name
        self.statements = statements
    }
}

/// Errors thrown by ``MigrationRunner`` and read-only downgrade guards.
public enum MigrationError: Error, Sendable, Equatable, LocalizedError {
    case downgradeDetected(stored: Int, supported: Int)
    case migrationFailed(version: Int, reason: String)
    case backupFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .downgradeDetected(stored, supported):
            return "Database schema version \(stored) is newer than supported version \(supported)."
        case let .migrationFailed(version, reason):
            return "Migration to version \(version) failed: \(reason)"
        case let .backupFailed(reason):
            return "Pre-migration database backup failed: \(reason)"
        }
    }
}

/// Summary of a ``MigrationRunner/migrate(databaseURL:migrations:maxBackups:allowReadOnlyDowngrade:)`` run.
public struct MigrationOutcome: Sendable, Equatable {
    public let previousVersion: Int
    public let currentVersion: Int
    public let appliedVersions: [Int]
    public let backupURL: URL?
    public let isReadOnlyDowngrade: Bool

    public init(
        previousVersion: Int,
        currentVersion: Int,
        appliedVersions: [Int],
        backupURL: URL?,
        isReadOnlyDowngrade: Bool
    ) {
        self.previousVersion = previousVersion
        self.currentVersion = currentVersion
        self.appliedVersions = appliedVersions
        self.backupURL = backupURL
        self.isReadOnlyDowngrade = isReadOnlyDowngrade
    }
}

/// Transactional SQLite schema migration runner with pre-migration backups and downgrade protection.
public enum MigrationRunner {
    /// Reads `PRAGMA user_version` from `databaseURL`, returning `0` if the database file does not exist or is empty.
    public static func readUserVersion(at databaseURL: URL) throws -> Int {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: databaseURL.path),
              databaseFileSize(at: databaseURL, fileManager: fileManager) > 0
        else {
            return 0
        }

        let handle = try openReadOnlyHandle(at: databaseURL)
        defer { sqlite3_close_v2(handle) }
        return try queryUserVersion(on: handle)
    }

    /// Migrates the SQLite database at `databaseURL` through `migrations`, creating pre-migration backups on upgrades.
    public static func migrate(
        databaseURL: URL,
        migrations: [DatabaseMigration],
        maxBackups: Int = 3,
        allowReadOnlyDowngrade: Bool = true
    ) throws -> MigrationOutcome {
        let sortedMigrations = try validateAndSort(migrations)
        let supportedVersion = sortedMigrations.last?.version ?? 0
        let storedVersion = try readUserVersion(at: databaseURL)

        if storedVersion > supportedVersion {
            guard allowReadOnlyDowngrade else {
                throw MigrationError.downgradeDetected(stored: storedVersion, supported: supportedVersion)
            }
            return MigrationOutcome(
                previousVersion: storedVersion,
                currentVersion: storedVersion,
                appliedVersions: [],
                backupURL: nil,
                isReadOnlyDowngrade: true
            )
        }

        let pending = sortedMigrations.filter { $0.version > storedVersion }
        guard !pending.isEmpty else {
            return MigrationOutcome(
                previousVersion: storedVersion,
                currentVersion: storedVersion,
                appliedVersions: [],
                backupURL: nil,
                isReadOnlyDowngrade: false
            )
        }

        let fileManager = FileManager.default
        let backupURL = try createBackupIfNeeded(
            databaseURL: databaseURL,
            storedVersion: storedVersion,
            maxBackups: max(0, maxBackups),
            fileManager: fileManager
        )

        return try applyPendingMigrations(
            pending,
            databaseURL: databaseURL,
            storedVersion: storedVersion,
            backupURL: backupURL,
            fileManager: fileManager
        )
    }

    /// Opens a read-only SQLite connection, falling back to `immutable=1` for closed WAL databases without `-shm`.
    static func openReadOnlyHandle(at databaseURL: URL) throws -> OpaquePointer {
        let normalFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        let handle = try openDatabase(at: databaseURL.path, flags: normalFlags, version: 0)
        do {
            try execute("PRAGMA busy_timeout=2000;", on: handle, version: 0)
            _ = try querySingleInt("PRAGMA schema_version;", on: handle)
            return handle
        } catch let error as MigrationError {
            sqlite3_close_v2(handle)
            guard shouldRetryImmutableReadOnly(after: error, databaseURL: databaseURL),
                  let uri = immutableFileURI(for: databaseURL)
            else {
                throw error
            }
            let uriFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX
            let immutableHandle = try openDatabase(at: uri, flags: uriFlags, version: 0)
            do {
                try execute("PRAGMA busy_timeout=2000;", on: immutableHandle, version: 0)
                _ = try querySingleInt("PRAGMA schema_version;", on: immutableHandle)
                return immutableHandle
            } catch {
                sqlite3_close_v2(immutableHandle)
                throw error
            }
        } catch {
            sqlite3_close_v2(handle)
            throw error
        }
    }

    static func openDatabase(at pathOrURI: String, flags: Int32, version: Int = 0) throws -> OpaquePointer {
        var rawPointer: OpaquePointer?
        let result = sqlite3_open_v2(pathOrURI, &rawPointer, flags, nil)
        guard result == SQLITE_OK, let opened = rawPointer else {
            let message = rawPointer.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let rawPointer {
                sqlite3_close_v2(rawPointer)
            }
            throw MigrationError.migrationFailed(version: version, reason: message)
        }
        return opened
    }

    static func execute(_ sql: String, on handle: OpaquePointer, version: Int) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(errorMessage)
            throw MigrationError.migrationFailed(version: version, reason: message)
        }
    }

    // MARK: - Private Helpers

    private static func applyPendingMigrations(
        _ pending: [DatabaseMigration],
        databaseURL: URL,
        storedVersion: Int,
        backupURL: URL?,
        fileManager: FileManager
    ) throws -> MigrationOutcome {
        let parentDirectory = databaseURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
        } catch {
            throw MigrationError.migrationFailed(
                version: pending[0].version,
                reason: "Failed to create database directory: \(error.localizedDescription)"
            )
        }

        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let handle = try openDatabase(at: databaseURL.path, flags: flags, version: pending[0].version)
        defer { sqlite3_close_v2(handle) }

        try execute("PRAGMA busy_timeout=2000;", on: handle, version: pending[0].version)

        var appliedVersions: [Int] = []
        var currentVersion = storedVersion
        for migration in pending {
            try applyMigration(migration, on: handle)
            appliedVersions.append(migration.version)
            currentVersion = migration.version
        }

        return MigrationOutcome(
            previousVersion: storedVersion,
            currentVersion: currentVersion,
            appliedVersions: appliedVersions,
            backupURL: backupURL,
            isReadOnlyDowngrade: false
        )
    }

    private static func validateAndSort(_ migrations: [DatabaseMigration]) throws -> [DatabaseMigration] {
        var seenVersions: Set<Int> = []
        for migration in migrations {
            guard migration.version > 0 else {
                throw MigrationError.migrationFailed(
                    version: migration.version,
                    reason: "Migration version must be greater than zero."
                )
            }
            guard seenVersions.insert(migration.version).inserted else {
                throw MigrationError.migrationFailed(
                    version: migration.version,
                    reason: "Duplicate migration version \(migration.version)."
                )
            }
        }
        return migrations.sorted { $0.version < $1.version }
    }

    private static func applyMigration(_ migration: DatabaseMigration, on handle: OpaquePointer) throws {
        try execute("BEGIN IMMEDIATE;", on: handle, version: migration.version)
        do {
            for statement in migration.statements {
                let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                try execute(trimmed, on: handle, version: migration.version)
            }
            try execute("PRAGMA user_version = \(migration.version);", on: handle, version: migration.version)
            try execute("COMMIT;", on: handle, version: migration.version)
        } catch {
            try? execute("ROLLBACK;", on: handle, version: migration.version)
            throw error
        }
    }

    private static func shouldRetryImmutableReadOnly(after error: MigrationError, databaseURL: URL) -> Bool {
        guard case .migrationFailed = error else { return false }
        let fileManager = FileManager.default
        let walSize = databaseFileSize(at: URL(fileURLWithPath: databaseURL.path + "-wal"), fileManager: fileManager)
        return walSize == 0
    }

    private static func immutableFileURI(for databaseURL: URL) -> String? {
        var components = URLComponents()
        components.scheme = "file"
        components.path = databaseURL.path
        components.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        return components.string
    }

    private static func queryUserVersion(on handle: OpaquePointer) throws -> Int {
        try querySingleInt("PRAGMA user_version;", on: handle)
    }

    private static func querySingleInt(_ sql: String, on handle: OpaquePointer) throws -> Int {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw MigrationError.migrationFailed(
                version: 0,
                reason: String(cString: sqlite3_errmsg(handle))
            )
        }
        defer { sqlite3_finalize(statement) }

        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_ROW else {
            throw MigrationError.migrationFailed(
                version: 0,
                reason: String(cString: sqlite3_errmsg(handle))
            )
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}
