import Foundation
import SQLite3

extension MigrationRunner {
    static func createBackupIfNeeded(
        databaseURL: URL,
        storedVersion: Int,
        maxBackups: Int,
        fileManager: FileManager
    ) throws -> URL? {
        guard maxBackups > 0 else {
            return nil
        }
        guard fileManager.fileExists(atPath: databaseURL.path) else {
            return nil
        }

        let fileSize = databaseFileSize(at: databaseURL, fileManager: fileManager)
        guard storedVersion > 0 || fileSize > 0 else {
            return nil
        }

        let backupsRoot = databaseURL.deletingLastPathComponent()
            .appendingPathComponent("backups", isDirectory: true)

        do {
            try fileManager.createDirectory(at: backupsRoot, withIntermediateDirectories: true)
            let backupDir = uniqueBackupDirectory(
                in: backupsRoot,
                storedVersion: storedVersion,
                fileManager: fileManager
            )
            try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)

            let destinationDB = backupDir.appendingPathComponent(databaseURL.lastPathComponent, isDirectory: false)
            do {
                try performOnlineBackup(from: databaseURL, to: destinationDB, fileManager: fileManager)
            } catch {
                try? fileManager.removeItem(at: backupDir)
                throw error
            }
            try pruneBackups(in: backupsRoot, retaining: maxBackups, fileManager: fileManager)
            return backupDir
        } catch let error as MigrationError {
            throw error
        } catch {
            throw MigrationError.backupFailed(error.localizedDescription)
        }
    }

    /// Creates a single self-contained, transactionally consistent SQLite backup using SQLite's online backup API.
    private static func performOnlineBackup(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager: FileManager
    ) throws {
        do {
            try runOnlineBackupCopy(from: sourceURL, to: destinationURL)
            try normalizeStandaloneJournalMode(at: destinationURL, fileManager: fileManager)
        } catch let error as MigrationError {
            if case .backupFailed = error {
                throw error
            }
            throw MigrationError.backupFailed(error.localizedDescription)
        } catch {
            throw MigrationError.backupFailed(error.localizedDescription)
        }
    }

    private static func normalizeStandaloneJournalMode(at destinationURL: URL, fileManager: FileManager) throws {
        do {
            let normalizeHandle = try openDatabase(
                at: destinationURL.path,
                flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
                version: 0
            )
            defer { sqlite3_close_v2(normalizeHandle) }
            // A backup of a WAL-mode source inherits WAL header flags (page 1 bytes 18-19);
            // switching the backup connection to DELETE ensures plain read-only opens work standalone.
            try execute("PRAGMA journal_mode=DELETE;", on: normalizeHandle, version: 0)
        }
        // Apple's SQLite can leave an empty -shm file behind when transitioning a copied WAL header
        // without an accompanying -wal file; clean up any leftover sidecar after closing the handle.
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: destinationURL.path + suffix, isDirectory: false)
            if fileManager.fileExists(atPath: sidecar.path) {
                try fileManager.removeItem(at: sidecar)
            }
        }
    }

    private static func runOnlineBackupCopy(from sourceURL: URL, to destinationURL: URL) throws {
        let sourceHandle: OpaquePointer
        do {
            sourceHandle = try openReadOnlyHandle(at: sourceURL)
        } catch {
            throw MigrationError.backupFailed(
                "Failed to open source database for backup: \(error.localizedDescription)"
            )
        }
        defer { sqlite3_close_v2(sourceHandle) }

        let destinationHandle: OpaquePointer
        do {
            destinationHandle = try openDatabase(
                at: destinationURL.path,
                flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                version: 0
            )
        } catch {
            throw MigrationError.backupFailed(
                "Failed to create backup database file: \(error.localizedDescription)"
            )
        }
        defer { sqlite3_close_v2(destinationHandle) }

        guard let backup = sqlite3_backup_init(destinationHandle, "main", sourceHandle, "main") else {
            throw MigrationError.backupFailed(
                "sqlite3_backup_init failed: \(String(cString: sqlite3_errmsg(destinationHandle)))"
            )
        }

        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)

        guard stepResult == SQLITE_DONE else {
            let reason = String(cString: sqlite3_errmsg(destinationHandle))
            throw MigrationError.backupFailed("sqlite3_backup_step failed (\(stepResult)): \(reason)")
        }
        guard finishResult == SQLITE_OK else {
            let reason = String(cString: sqlite3_errmsg(destinationHandle))
            throw MigrationError.backupFailed("sqlite3_backup_finish failed (\(finishResult)): \(reason)")
        }
    }

    private static func uniqueBackupDirectory(
        in backupsRoot: URL,
        storedVersion: Int,
        fileManager: FileManager
    ) -> URL {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"

        let baseName = "v\(storedVersion)-\(formatter.string(from: Date()))"
        var candidate = backupsRoot.appendingPathComponent(baseName, isDirectory: true)
        var suffix = 1
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = backupsRoot.appendingPathComponent("\(baseName)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private static func pruneBackups(in backupsRoot: URL, retaining maxBackups: Int, fileManager: FileManager) throws {
        let entries = try fileManager.contentsOfDirectory(
            at: backupsRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        let directories = entries.filter { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            return values?.isDirectory == true
        }

        guard directories.count > maxBackups else { return }

        let sortedOldestFirst = directories.sorted { lhs, rhs in
            let lhsDate = backupSortDate(for: lhs)
            let rhsDate = backupSortDate(for: rhs)
            if lhsDate != rhsDate {
                return lhsDate < rhsDate
            }
            return timestampSuffix(of: lhs.lastPathComponent) < timestampSuffix(of: rhs.lastPathComponent)
        }

        let deleteCount = sortedOldestFirst.count - maxBackups
        for directory in sortedOldestFirst.prefix(deleteCount) {
            try fileManager.removeItem(at: directory)
        }
    }

    private static func backupSortDate(for url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? .distantPast
    }

    private static func timestampSuffix(of folderName: String) -> String {
        guard let dashIndex = folderName.firstIndex(of: "-") else {
            return folderName
        }
        return String(folderName[folderName.index(after: dashIndex)...])
    }

    static func databaseFileSize(at url: URL, fileManager: FileManager) -> UInt64 {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber
        else {
            return 0
        }
        return size.uint64Value
    }
}
