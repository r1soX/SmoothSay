import AppKit
import Foundation
import SmoothSayCore

extension AppViewModel {
    func refreshDictionaryAndHistory() async {
        await refreshDictionaryEntries()
        await refreshHistoryEntries()
    }

    func refreshDictionaryEntries() async {
        guard let historyStore else { return }
        do {
            dictionaryEntries = try await historyStore.listDictionaryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func refreshHistoryEntries() async {
        guard let historyStore else { return }
        do {
            historyEntries = try await historyStore.listHistoryEntries()
            if let latest = historyEntries.first?.finalText, !latest.isEmpty {
                lastDictatedText = latest
            }
        } catch {
            storageError = error.localizedDescription
        }
    }

    func addDictionaryEntry(term: String, replacement: String?) async {
        guard let historyStore else { return }
        storageError = nil
        do {
            _ = try await historyStore.addDictionaryEntry(term: term, replacement: replacement)
            await refreshDictionaryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func updateDictionaryEntry(_ entry: DictionaryEntry, term: String, replacement: String?) async {
        guard let historyStore else { return }
        guard let updated = DictionaryEntry(id: entry.id, term: term, replacement: replacement) else {
            storageError = "Dictionary term must not be empty."
            return
        }
        storageError = nil
        do {
            try await historyStore.addDictionaryEntry(updated)
            await refreshDictionaryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func deleteDictionaryEntry(id: UUID) async {
        guard let historyStore else { return }
        storageError = nil
        do {
            try await historyStore.deleteDictionaryEntry(id: id)
            await refreshDictionaryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func clearDictionary() async {
        guard let historyStore else { return }
        storageError = nil
        do {
            try await historyStore.clearDictionary()
            await refreshDictionaryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func deleteHistoryEntry(id: UUID) async {
        guard let historyStore else { return }
        storageError = nil
        do {
            try await historyStore.deleteHistoryEntry(id: id)
            await refreshHistoryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func clearHistory() async {
        guard let historyStore else { return }
        storageError = nil
        do {
            try await historyStore.clearHistory()
            await refreshHistoryEntries()
        } catch {
            storageError = error.localizedDescription
        }
    }

    func copyHistoryText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
