import Foundation
import Testing
import SmoothSayCore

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
