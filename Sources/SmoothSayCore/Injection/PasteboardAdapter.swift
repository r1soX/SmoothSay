import AppKit
import Foundation

/// Serializable payload of a single `NSPasteboardItem` across all of its UTI representations.
public struct PasteboardItemData: Sendable, Equatable {
    public let types: [String: Data]

    public init(types: [String: Data]) {
        self.types = types
    }
}

/// Immutable snapshot of pasteboard contents and `changeCount` taken before transient writes.
public struct PasteboardSnapshot: Sendable, Equatable {
    public let items: [PasteboardItemData]
    public let changeCount: Int

    public init(items: [PasteboardItemData], changeCount: Int) {
        self.items = items
        self.changeCount = changeCount
    }
}

/// Seam for reading, transiently writing, and restoring the macOS pasteboard.
public protocol PasteboardAdapter: Sendable {
    func snapshot() -> PasteboardSnapshot
    func currentChangeCount() -> Int
    func writeTransientString(_ text: String) -> Int
    func restore(_ snapshot: PasteboardSnapshot)
}

/// Production ``PasteboardAdapter`` backed by `NSPasteboard`.
///
/// Marks temporary text writes with `org.nspasteboard.TransientType` and
/// `org.nspasteboard.ConcealedType` so clipboard managers skip recording transient pastes,
/// while preserving every UTI payload during snapshot and restore.
public final class SystemPasteboardAdapter: PasteboardAdapter, @unchecked Sendable {
    /// Standard marker indicating a transient pasteboard entry (`nspasteboard.org`).
    public static let transientTypeIdentifier = "org.nspasteboard.TransientType"

    /// Standard marker indicating concealed/automated pasteboard content (`nspasteboard.org`).
    public static let concealedTypeIdentifier = "org.nspasteboard.ConcealedType"

    private let pasteboard: NSPasteboard
    private let lock = NSLock()

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public func snapshot() -> PasteboardSnapshot {
        lock.withLock {
            let changeCount = pasteboard.changeCount
            let rawItems = pasteboard.pasteboardItems ?? []
            return PasteboardSnapshot(
                items: Self.captureItems(from: rawItems),
                changeCount: changeCount
            )
        }
    }

    public func currentChangeCount() -> Int {
        lock.withLock {
            pasteboard.changeCount
        }
    }

    public func writeTransientString(_ text: String) -> Int {
        lock.withLock {
            pasteboard.clearContents()
            let item = Self.makeTransientItem(for: text)
            pasteboard.writeObjects([item])
            return pasteboard.changeCount
        }
    }

    public func restore(_ snapshot: PasteboardSnapshot) {
        lock.withLock {
            pasteboard.clearContents()
            let itemsToRestore = Self.makePasteboardItems(from: snapshot)
            guard !itemsToRestore.isEmpty else {
                return
            }
            pasteboard.writeObjects(itemsToRestore)
        }
    }

    /// Extracts all realized UTI payloads from a list of `NSPasteboardItem` instances.
    public static func captureItems(from pasteboardItems: [NSPasteboardItem]) -> [PasteboardItemData] {
        pasteboardItems.compactMap { item in
            var payloads: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    payloads[type.rawValue] = data
                }
            }
            return payloads.isEmpty ? nil : PasteboardItemData(types: payloads)
        }
    }

    /// Builds an `NSPasteboardItem` carrying `.string` plus `TransientType` and `ConcealedType` markers.
    public static func makeTransientItem(for text: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType(transientTypeIdentifier))
        item.setData(Data(), forType: NSPasteboard.PasteboardType(concealedTypeIdentifier))
        return item
    }

    /// Materializes `NSPasteboardItem` instances preserving every UTI payload in `snapshot`.
    public static func makePasteboardItems(from snapshot: PasteboardSnapshot) -> [NSPasteboardItem] {
        snapshot.items.map { itemData in
            let item = NSPasteboardItem()
            for (typeIdentifier, data) in itemData.types {
                item.setData(data, forType: NSPasteboard.PasteboardType(typeIdentifier))
            }
            return item
        }
    }
}
