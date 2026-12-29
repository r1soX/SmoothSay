import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class SQLiteHandle: @unchecked Sendable {
    let pointer: OpaquePointer

    init(databaseURL: URL, readOnly: Bool) throws {
        if readOnly {
            self.pointer = try MigrationRunner.openReadOnlyHandle(at: databaseURL)
            return
        }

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
        try execute("PRAGMA busy_timeout=2000;")
        try execute("PRAGMA journal_mode=WAL;")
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
}
