import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Errors thrown by ``DictionaryAndHistoryStore``.
public enum DictionaryAndHistoryStoreError: Error, Sendable, Equatable, LocalizedError {
    case failedToOpenDatabase(String)
    case sqliteError(code: Int32, message: String)
    case invalidEntry(String)

    public var errorDescription: String? {
        switch self {
        case let .failedToOpenDatabase(reason):
            return "Failed to open SQLite database: \(reason)"
        case let .sqliteError(code, message):
            return "SQLite error (\(code)): \(message)"
        case let .invalidEntry(reason):
            return "Invalid storage entry: \(reason)"
        }
    }
}

/// Persisted record of a completed dictation run for user history browsing.
public struct DictationHistoryEntry: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public let rawText: String
    public let finalText: String
    public let usedAI: Bool
    public let appName: String?
    public let appBundleIdentifier: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        rawText: String,
        finalText: String,
        usedAI: Bool,
        appName: String? = nil,
        appBundleIdentifier: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rawText = rawText
        self.finalText = finalText
        self.usedAI = usedAI
        self.appName = appName
        self.appBundleIdentifier = appBundleIdentifier
    }
}

private final class SQLiteHandle: @unchecked Sendable {
    let pointer: OpaquePointer

    init(databaseURL: URL) throws {
        let parentDir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var rawPointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let openResult = sqlite3_open_v2(databaseURL.path, &rawPointer, flags, nil)
        guard openResult == SQLITE_OK, let opened = rawPointer else {
            let message = rawPointer.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
            if let rawPointer {
                sqlite3_close_v2(rawPointer)
            }
            throw DictionaryAndHistoryStoreError.failedToOpenDatabase(message)
        }
        self.pointer = opened
        try configureAndMigrate()
    }

    deinit {
        sqlite3_close_v2(pointer)
    }

    func execute(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(pointer, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(pointer))
            sqlite3_free(errorMessage)
            throw DictionaryAndHistoryStoreError.sqliteError(code: result, message: message)
        }
    }

    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(pointer, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw makeError(code: result)
        }
        return statement
    }

    func stepDone(_ statement: OpaquePointer) throws {
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE else {
            throw makeError(code: result)
        }
    }

    func bindText(_ value: String, at index: Int32, in statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
    }

    func bindOptionalText(_ value: String?, at index: Int32, in statement: OpaquePointer) {
        if let value {
            bindText(value, at: index, in: statement)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    func columnText(at index: Int32, in statement: OpaquePointer) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(statement, index)
        else {
            return nil
        }
        return String(cString: cString)
    }

    func makeError(code: Int32) -> DictionaryAndHistoryStoreError {
        .sqliteError(code: code, message: String(cString: sqlite3_errmsg(pointer)))
    }

    private func configureAndMigrate() throws {
        try execute("PRAGMA busy_timeout=2000;")
        try execute("PRAGMA journal_mode=WAL;")
        try execute("""
            CREATE TABLE IF NOT EXISTS dictionary_entries (
                id TEXT PRIMARY KEY,
                term TEXT NOT NULL,
                replacement TEXT,
                created_at REAL NOT NULL
            );
            """)
        try execute("""
            CREATE TABLE IF NOT EXISTS dictation_history (
                id TEXT PRIMARY KEY,
                created_at REAL NOT NULL,
                raw_text TEXT NOT NULL,
                final_text TEXT NOT NULL,
                used_ai INTEGER NOT NULL,
                app_name TEXT,
                app_bundle_id TEXT
            );
            """)
        try execute("""
            CREATE INDEX IF NOT EXISTS idx_dictation_history_created_at
            ON dictation_history(created_at DESC);
            """)
    }
}

/// SQLite3-backed persistence for user dictionary terms and dictation history.
public actor DictionaryAndHistoryStore {
    public static let defaultMaxHistoryEntries = 200

    public let databaseURL: URL
    private let maxHistoryEntries: Int
    private let db: SQLiteHandle

    /// Resolves the default Application Support SQLite database location.
    public static func defaultDatabaseURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SmoothSay", isDirectory: true)
            .appendingPathComponent("smoothsay.sqlite", isDirectory: false)
    }

    public init(
        databaseURL: URL? = nil,
        maxHistoryEntries: Int = defaultMaxHistoryEntries
    ) throws {
        let resolvedURL = databaseURL ?? Self.defaultDatabaseURL()
        self.databaseURL = resolvedURL
        self.maxHistoryEntries = max(1, maxHistoryEntries)
        self.db = try SQLiteHandle(databaseURL: resolvedURL)
    }

    // MARK: - Dictionary CRUD

    /// Adds or updates a validated ``DictionaryEntry``.
    public func addDictionaryEntry(_ entry: DictionaryEntry) throws {
        let sql = """
            INSERT OR REPLACE INTO dictionary_entries (id, term, replacement, created_at)
            VALUES (?, ?, ?, ?);
            """
        let statement = try db.prepare(sql)
        defer { sqlite3_finalize(statement) }

        db.bindText(entry.id.uuidString, at: 1, in: statement)
        db.bindText(entry.term, at: 2, in: statement)
        db.bindOptionalText(entry.replacement, at: 3, in: statement)
        sqlite3_bind_double(statement, 4, Date().timeIntervalSince1970)
        try db.stepDone(statement)
    }

    /// Validates and persists a dictionary term and optional canonical replacement.
    @discardableResult
    public func addDictionaryEntry(term: String, replacement: String? = nil) throws -> DictionaryEntry {
        guard let entry = DictionaryEntry(term: term, replacement: replacement) else {
            throw DictionaryAndHistoryStoreError.invalidEntry("Dictionary term must not be empty.")
        }
        try addDictionaryEntry(entry)
        return entry
    }

    /// Lists all persisted dictionary entries in insertion order.
    public func listDictionaryEntries() throws -> [DictionaryEntry] {
        let sql = """
            SELECT id, term, replacement
            FROM dictionary_entries
            ORDER BY created_at ASC, rowid ASC;
            """
        let statement = try db.prepare(sql)
        defer { sqlite3_finalize(statement) }

        var entries: [DictionaryEntry] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                guard let idString = db.columnText(at: 0, in: statement),
                      let id = UUID(uuidString: idString),
                      let term = db.columnText(at: 1, in: statement),
                      let entry = DictionaryEntry(
                          id: id,
                          term: term,
                          replacement: db.columnText(at: 2, in: statement)
                      )
                else {
                    continue
                }
                entries.append(entry)
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                throw db.makeError(code: stepResult)
            }
        }
        return entries
    }

    /// Deletes a dictionary entry by identifier.
    public func deleteDictionaryEntry(id: UUID) throws {
        let statement = try db.prepare("DELETE FROM dictionary_entries WHERE id = ?;")
        defer { sqlite3_finalize(statement) }

        db.bindText(id.uuidString, at: 1, in: statement)
        try db.stepDone(statement)
    }

    /// Removes all dictionary entries.
    public func clearDictionary() throws {
        try db.execute("DELETE FROM dictionary_entries;")
    }

    /// Builds a Whisper `initial_prompt` string from stored dictionary entries, or `nil` when empty.
    public func whisperInitialPrompt() throws -> String? {
        let entries = try listDictionaryEntries()
        var seen: Set<String> = []
        var terms: [String] = []

        for entry in entries {
            let candidate = (entry.replacement ?? entry.term)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty else { continue }
            if seen.insert(candidate.lowercased()).inserted {
                terms.append(candidate)
            }
        }

        return terms.isEmpty ? nil : terms.joined(separator: ", ")
    }

    // MARK: - History CRUD

    /// Appends a dictation history entry and enforces the configured retention cap.
    public func appendHistoryEntry(_ entry: DictationHistoryEntry) throws {
        try db.execute("BEGIN IMMEDIATE;")
        do {
            let insertSQL = """
                INSERT OR REPLACE INTO dictation_history
                    (id, created_at, raw_text, final_text, used_ai, app_name, app_bundle_id)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """
            let insertStmt = try db.prepare(insertSQL)
            defer { sqlite3_finalize(insertStmt) }

            db.bindText(entry.id.uuidString, at: 1, in: insertStmt)
            sqlite3_bind_double(insertStmt, 2, entry.createdAt.timeIntervalSince1970)
            db.bindText(entry.rawText, at: 3, in: insertStmt)
            db.bindText(entry.finalText, at: 4, in: insertStmt)
            sqlite3_bind_int(insertStmt, 5, entry.usedAI ? 1 : 0)
            db.bindOptionalText(entry.appName, at: 6, in: insertStmt)
            db.bindOptionalText(entry.appBundleIdentifier, at: 7, in: insertStmt)
            try db.stepDone(insertStmt)

            let pruneSQL = """
                DELETE FROM dictation_history
                WHERE id NOT IN (
                    SELECT id FROM dictation_history
                    ORDER BY created_at DESC, rowid DESC
                    LIMIT ?
                );
                """
            let pruneStmt = try db.prepare(pruneSQL)
            defer { sqlite3_finalize(pruneStmt) }

            sqlite3_bind_int(pruneStmt, 1, Int32(clamping: maxHistoryEntries))
            try db.stepDone(pruneStmt)

            try db.execute("COMMIT;")
        } catch {
            try? db.execute("ROLLBACK;")
            throw error
        }
    }

    /// Returns stored history entries ordered newest-first.
    public func listHistoryEntries(limit: Int? = nil) throws -> [DictationHistoryEntry] {
        let baseSQL = """
            SELECT id, created_at, raw_text, final_text, used_ai, app_name, app_bundle_id
            FROM dictation_history
            ORDER BY created_at DESC, rowid DESC
            """
        let sql = limit == nil ? "\(baseSQL);" : "\(baseSQL) LIMIT ?;"
        let statement = try db.prepare(sql)
        defer { sqlite3_finalize(statement) }

        if let limit {
            sqlite3_bind_int(statement, 1, Int32(clamping: max(0, limit)))
        }

        var entries: [DictationHistoryEntry] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                guard let idString = db.columnText(at: 0, in: statement),
                      let id = UUID(uuidString: idString),
                      let rawText = db.columnText(at: 2, in: statement),
                      let finalText = db.columnText(at: 3, in: statement)
                else {
                    continue
                }
                entries.append(DictationHistoryEntry(
                    id: id,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                    rawText: rawText,
                    finalText: finalText,
                    usedAI: sqlite3_column_int(statement, 4) != 0,
                    appName: db.columnText(at: 5, in: statement),
                    appBundleIdentifier: db.columnText(at: 6, in: statement)
                ))
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                throw db.makeError(code: stepResult)
            }
        }
        return entries
    }

    /// Deletes a history entry by identifier.
    public func deleteHistoryEntry(id: UUID) throws {
        let statement = try db.prepare("DELETE FROM dictation_history WHERE id = ?;")
        defer { sqlite3_finalize(statement) }

        db.bindText(id.uuidString, at: 1, in: statement)
        try db.stepDone(statement)
    }

    /// Removes all history entries.
    public func clearHistory() throws {
        try db.execute("DELETE FROM dictation_history;")
    }
}
