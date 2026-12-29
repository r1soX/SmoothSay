import Foundation
import SQLite3
import Testing
import SmoothSayCore

private func makeMigrationTestPaths() -> (directory: URL, databaseURL: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("smoothsay-migration-tests-\(UUID().uuidString)", isDirectory: true)
    let databaseURL = directory.appendingPathComponent("smoothsay.sqlite", isDirectory: false)
    return (directory, databaseURL)
}

private func executeSQLite(_ sql: String, at databaseURL: URL) throws {
    try FileManager.default.createDirectory(
        at: databaseURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    var db: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
    guard sqlite3_open_v2(databaseURL.path, &db, flags, nil) == SQLITE_OK, let handle = db else {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
        if let db { sqlite3_close_v2(db) }
        throw NSError(domain: "MigrationTestSQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    defer { sqlite3_close_v2(handle) }

    var errorMessage: UnsafeMutablePointer<CChar>?
    let result = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
    if result != SQLITE_OK {
        let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
        sqlite3_free(errorMessage)
        throw NSError(domain: "MigrationTestSQLite", code: Int(result), userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private func querySingleInt(_ sql: String, at databaseURL: URL) throws -> Int {
    let shmExists = FileManager.default.fileExists(atPath: databaseURL.path + "-shm")
    let openTarget: String
    let flags: Int32
    if shmExists {
        openTarget = databaseURL.path
        flags = SQLITE_OPEN_READONLY
    } else {
        var components = URLComponents()
        components.scheme = "file"
        components.path = databaseURL.path
        components.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        openTarget = components.string ?? databaseURL.path
        flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
    }

    var db: OpaquePointer?
    guard sqlite3_open_v2(openTarget, &db, flags, nil) == SQLITE_OK, let handle = db else {
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
        if let db { sqlite3_close_v2(db) }
        throw NSError(domain: "MigrationTestSQLite", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }
    defer { sqlite3_close_v2(handle) }

    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
        throw NSError(
            domain: "MigrationTestSQLite",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle))]
        )
    }
    defer { sqlite3_finalize(stmt) }

    guard sqlite3_step(stmt) == SQLITE_ROW else {
        return 0
    }
    return Int(sqlite3_column_int64(stmt, 0))
}

@Suite("SQLite MigrationRunner and Downgrade Guard")
struct MigrationRunnerTests {
    @Test("Fresh database runs v1 to v2 without creating unnecessary backup")
    func testFreshDatabaseMigrationWithoutBackup() throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let migrations = [
            DatabaseMigration(
                version: 1,
                name: "create_items",
                statements: ["CREATE TABLE items (id TEXT PRIMARY KEY, name TEXT NOT NULL);"]
            ),
            DatabaseMigration(
                version: 2,
                name: "add_notes_column",
                statements: ["ALTER TABLE items ADD COLUMN notes TEXT;"]
            )
        ]

        let outcome = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: migrations)
        #expect(outcome.previousVersion == 0)
        #expect(outcome.currentVersion == 2)
        #expect(outcome.appliedVersions == [1, 2])
        #expect(outcome.backupURL == nil)
        #expect(outcome.isReadOnlyDowngrade == false)
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 2)

        let backupsDir = paths.directory.appendingPathComponent("backups", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: backupsDir.path))
    }

    @Test("Existing v1 database creates timestamped backup before v2 upgrade and preserves rows")
    func testExistingDatabaseUpgradeCreatesBackupAndPreservesRows() throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let v1 = DatabaseMigration(
            version: 1,
            name: "create_items",
            statements: ["CREATE TABLE items (id TEXT PRIMARY KEY, name TEXT NOT NULL);"]
        )
        let v2 = DatabaseMigration(
            version: 2,
            name: "add_notes_and_extra_table",
            statements: [
                "ALTER TABLE items ADD COLUMN notes TEXT;",
                "CREATE TABLE extra_meta (key TEXT PRIMARY KEY, value TEXT);"
            ]
        )

        _ = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: [v1])
        try executeSQLite(
            """
            PRAGMA journal_mode=WAL;
            INSERT INTO items (id, name) VALUES ('1', 'SmoothSay');
            """,
            at: paths.databaseURL
        )

        let outcome = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: [v1, v2])
        #expect(outcome.previousVersion == 1)
        #expect(outcome.currentVersion == 2)
        #expect(outcome.appliedVersions == [2])
        #expect(outcome.isReadOnlyDowngrade == false)

        let backupDir = try #require(outcome.backupURL)
        #expect(backupDir.lastPathComponent.hasPrefix("v1-"))
        #expect(backupDir.deletingLastPathComponent().lastPathComponent == "backups")

        let backedUpDB = backupDir.appendingPathComponent(paths.databaseURL.lastPathComponent, isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: backedUpDB.path))
        #expect(try MigrationRunner.readUserVersion(at: backedUpDB) == 1)
        #expect(try querySingleInt("SELECT COUNT(*) FROM items WHERE name = 'SmoothSay';", at: backedUpDB) == 1)

        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 2)
        #expect(try querySingleInt("SELECT COUNT(*) FROM items WHERE name = 'SmoothSay';", at: paths.databaseURL) == 1)
    }

    @Test("Backup rotation retains at most maxBackups newest backups")
    func testBackupRotationRetainsAtMostMaxBackups() throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let migrations = (1...5).map { version in
            DatabaseMigration(
                version: version,
                name: "step_\(version)",
                statements: ["CREATE TABLE step_\(version) (id INTEGER PRIMARY KEY);"]
            )
        }

        _ = try MigrationRunner.migrate(
            databaseURL: paths.databaseURL,
            migrations: Array(migrations.prefix(1)),
            maxBackups: 3
        )
        for upperBound in 2...5 {
            _ = try MigrationRunner.migrate(
                databaseURL: paths.databaseURL,
                migrations: Array(migrations.prefix(upperBound)),
                maxBackups: 3
            )
        }

        let backupsDir = paths.directory.appendingPathComponent("backups", isDirectory: true)
        let contents = try FileManager.default.contentsOfDirectory(
            at: backupsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let names = contents.map(\.lastPathComponent).sorted()
        #expect(names.count == 3)
        #expect(names.contains { $0.hasPrefix("v2-") })
        #expect(names.contains { $0.hasPrefix("v3-") })
        #expect(names.contains { $0.hasPrefix("v4-") })
        #expect(!names.contains { $0.hasPrefix("v1-") })
    }

    @Test("Failed migration rolls back cleanly, keeps v1 data intact, and preserves backup")
    func testFailedMigrationRollsBackAndPreservesBackup() throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let v1 = DatabaseMigration(
            version: 1,
            name: "create_items",
            statements: ["CREATE TABLE items (id TEXT PRIMARY KEY, name TEXT NOT NULL);"]
        )
        let failingV2 = DatabaseMigration(
            version: 2,
            name: "broken_migration",
            statements: [
                "CREATE TABLE partial_table (id TEXT PRIMARY KEY);",
                "THIS IS NOT VALID SQL;"
            ]
        )

        _ = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: [v1])
        try executeSQLite("INSERT INTO items (id, name) VALUES ('1', 'KeepMe');", at: paths.databaseURL)

        var caughtError: MigrationError?
        do {
            _ = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: [v1, failingV2])
        } catch let error as MigrationError {
            caughtError = error
        }

        guard case let .migrationFailed(version, _) = caughtError else {
            Issue.record("Expected MigrationError.migrationFailed, got \(String(describing: caughtError))")
            return
        }
        #expect(version == 2)
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 1)
        #expect(try querySingleInt("SELECT COUNT(*) FROM items WHERE name = 'KeepMe';", at: paths.databaseURL) == 1)
        let partialExists = try querySingleInt(
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'partial_table';",
            at: paths.databaseURL
        )
        #expect(partialExists == 0)

        let backupsDir = paths.directory.appendingPathComponent("backups", isDirectory: true)
        let backups = try FileManager.default.contentsOfDirectory(
            at: backupsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        #expect(backups.count == 1)
        #expect(backups[0].lastPathComponent.hasPrefix("v1-"))
    }

    @Test("Downgrade detection returns read-only outcome or throws when disallowed")
    func testDowngradeDetection() throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let v1 = DatabaseMigration(version: 1, name: "v1", statements: ["CREATE TABLE t1 (id INTEGER PRIMARY KEY);"])
        let v2 = DatabaseMigration(version: 2, name: "v2", statements: ["CREATE TABLE t2 (id INTEGER PRIMARY KEY);"])
        let v3 = DatabaseMigration(version: 3, name: "v3", statements: ["CREATE TABLE t3 (id INTEGER PRIMARY KEY);"])

        _ = try MigrationRunner.migrate(databaseURL: paths.databaseURL, migrations: [v1, v2, v3])

        let readOnlyOutcome = try MigrationRunner.migrate(
            databaseURL: paths.databaseURL,
            migrations: [v1, v2],
            allowReadOnlyDowngrade: true
        )
        #expect(readOnlyOutcome.previousVersion == 3)
        #expect(readOnlyOutcome.currentVersion == 3)
        #expect(readOnlyOutcome.appliedVersions.isEmpty)
        #expect(readOnlyOutcome.backupURL == nil)
        #expect(readOnlyOutcome.isReadOnlyDowngrade == true)
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 3)

        #expect(throws: MigrationError.downgradeDetected(stored: 3, supported: 2)) {
            try MigrationRunner.migrate(
                databaseURL: paths.databaseURL,
                migrations: [v1, v2],
                allowReadOnlyDowngrade: false
            )
        }
    }
}

@Suite("DictionaryAndHistoryStore Migration & Downgrade Guard")
struct DictionaryAndHistoryStoreMigrationTests {
    @Test("DictionaryAndHistoryStore upgrades legacy DB and blocks writes in read-only downgrade mode")
    func testDictionaryAndHistoryStoreMigrationAndReadOnlyDowngrade() async throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        // 1. Seed a normal v1 store and populate data
        let v1Store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        #expect(v1Store.isReadOnlyDowngrade == false)
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 1)

        let term = try #require(DictionaryEntry(term: "SmoothSay"))
        try await v1Store.addDictionaryEntry(term)
        let historyItem = DictationHistoryEntry(rawText: "raw", finalText: "final", usedAI: false)
        try await v1Store.appendHistoryEntry(historyItem)

        // 2. Simulate a future app version upgrading the schema to user_version = 99
        try executeSQLite("PRAGMA user_version = 99;", at: paths.databaseURL)

        // 3. Reopen with current app (supports v1): enters read-only downgrade mode
        let downgradedStore = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        #expect(downgradedStore.isReadOnlyDowngrade == true)

        // Reads continue to work
        let entries = try await downgradedStore.listDictionaryEntries()
        #expect(entries == [term])
        let history = try await downgradedStore.listHistoryEntries()
        #expect(history.map(\.id) == [historyItem.id])

        // Writes are rejected with MigrationError.downgradeDetected
        let expectedError = MigrationError.downgradeDetected(stored: 99, supported: 1)
        await #expect(throws: expectedError) {
            try await downgradedStore.addDictionaryEntry(term: "Blocked")
        }
        await #expect(throws: expectedError) {
            try await downgradedStore.deleteDictionaryEntry(id: term.id)
        }
        await #expect(throws: expectedError) {
            try await downgradedStore.clearDictionary()
        }
        await #expect(throws: expectedError) {
            try await downgradedStore.appendHistoryEntry(
                DictationHistoryEntry(rawText: "x", finalText: "y", usedAI: false)
            )
        }
        await #expect(throws: expectedError) {
            try await downgradedStore.deleteHistoryEntry(id: historyItem.id)
        }
        await #expect(throws: expectedError) {
            try await downgradedStore.clearHistory()
        }

        // Database remains untouched at user_version 99 with original rows intact
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 99)
        #expect(try await downgradedStore.listDictionaryEntries() == [term])
        #expect(try await downgradedStore.listHistoryEntries().map(\.id) == [historyItem.id])
    }

    @Test("DictionaryAndHistoryStore upgrades legacy v0 database with pre-migration backup")
    func testDictionaryAndHistoryStoreUpgradesLegacyV0Database() async throws {
        let paths = makeMigrationTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.directory) }

        let entryID = UUID()
        let historyID = UUID()
        try executeSQLite(
            """
            CREATE TABLE dictionary_entries (
                id TEXT PRIMARY KEY,
                term TEXT NOT NULL,
                replacement TEXT,
                created_at REAL NOT NULL
            );
            CREATE TABLE dictation_history (
                id TEXT PRIMARY KEY,
                created_at REAL NOT NULL,
                raw_text TEXT NOT NULL,
                final_text TEXT NOT NULL,
                used_ai INTEGER NOT NULL,
                app_name TEXT,
                app_bundle_id TEXT
            );
            INSERT INTO dictionary_entries (id, term, replacement, created_at)
            VALUES ('\(entryID.uuidString)', 'LegacyTerm', 'LegacyReplacement', 1700000000);
            INSERT INTO dictation_history (id, created_at, raw_text, final_text, used_ai, app_name, app_bundle_id)
            VALUES ('\(historyID.uuidString)', 1700000000, 'legacy raw', 'legacy final', 0, 'Notes', NULL);
            """,
            at: paths.databaseURL
        )
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 0)

        let store = try DictionaryAndHistoryStore(databaseURL: paths.databaseURL)
        #expect(store.isReadOnlyDowngrade == false)
        #expect(try MigrationRunner.readUserVersion(at: paths.databaseURL) == 1)

        let entries = try await store.listDictionaryEntries()
        #expect(entries.map(\.id) == [entryID])
        #expect(entries.first?.term == "LegacyTerm")
        #expect(entries.first?.replacement == "LegacyReplacement")

        let history = try await store.listHistoryEntries()
        #expect(history.map(\.id) == [historyID])

        let backupsDir = paths.directory.appendingPathComponent("backups", isDirectory: true)
        let backups = try FileManager.default.contentsOfDirectory(
            at: backupsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        #expect(backups.count == 1)
        #expect(backups[0].lastPathComponent.hasPrefix("v0-"))
    }
}
