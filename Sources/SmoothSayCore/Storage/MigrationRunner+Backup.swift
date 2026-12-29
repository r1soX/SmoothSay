import Foundation
import SQLite3

extension MigrationRunner {
    static func createBackupIfNeeded(
        databaseURL: URL,
        storedVersion: Int,
        maxBackups: Int,
        fileManager: FileManager
    ) throws -> URL? {
        guard fileManager.fileExists(atPath: databaseURL.path) else {
            return nil
        }

        let fileSize = databaseFileSize(at: databaseURL, fileManager: fileManager)
        guard storedVersion > 0 || fileSize > 0 else {
            return nil
        }

        try checkpointWALIfPossible(databaseURL: databaseURL)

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
            try fileManager.copyItem(at: databaseURL, to: destinationDB)
            try copyWALSidecarsIfNonEmpty(from: databaseURL, to: destinationDB, fileManager: fileManager)
            try pruneBackups(in: backupsRoot, retaining: maxBackups, fileManager: fileManager)
            return backupDir
        } catch let error as MigrationError {
            throw error
        } catch {
            throw MigrationError.backupFailed(error.localizedDescription)
        }
    }

    private static func copyWALSidecarsIfNonEmpty(
        from sourceDB: URL,
        to destinationDB: URL,
        fileManager: FileManager
    ) throws {
        let walSidecar = URL(fileURLWithPath: sourceDB.path + "-wal", isDirectory: false)
        guard fileManager.fileExists(atPath: walSidecar.path),
              databaseFileSize(at: walSidecar, fileManager: fileManager) > 0
        else {
            return
        }

        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: sourceDB.path + suffix, isDirectory: false)
            if fileManager.fileExists(atPath: sidecar.path) {
                let sidecarDest = URL(fileURLWithPath: destinationDB.path + suffix, isDirectory: false)
                try fileManager.copyItem(at: sidecar, to: sidecarDest)
            }
        }
    }

    private static func checkpointWALIfPossible(databaseURL: URL) throws {
        let handle: OpaquePointer
        do {
            handle = try openDatabase(
                at: databaseURL.path,
                flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
                version: 0
            )
        } catch {
            throw MigrationError.backupFailed(
                "Failed to open database for WAL checkpoint: \(error.localizedDescription)"
            )
        }
        defer { sqlite3_close_v2(handle) }

        do {
            try execute("PRAGMA busy_timeout=2000;", on: handle, version: 0)
            try execute("PRAGMA wal_checkpoint(TRUNCATE);", on: handle, version: 0)
        } catch {
            throw MigrationError.backupFailed("WAL checkpoint failed: \(error.localizedDescription)")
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
