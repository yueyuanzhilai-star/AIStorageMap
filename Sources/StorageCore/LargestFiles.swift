import Foundation

/// A single large regular file observed during the existing read-only `fstatat` scan pass.
/// Never reads file contents, never follows symbolic links, and never deletes or modifies files.
public struct LargestFileEntry: Codable, Equatable, Identifiable, Sendable {
    public let path: String
    public let appID: String
    public let appName: String
    public let category: StorageCategory
    public let allocatedBytes: Int64
    public let logicalBytes: Int64

    public var id: String { path }

    public var fileName: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    /// Unallocated logical space (e.g., sparse VM disk images or APFS compression).
    public var sparseSavingsBytes: Int64 {
        max(0, logicalBytes - allocatedBytes)
    }

    /// True when logical size significantly exceeds allocated disk blocks (>= 1 MiB and >= 10%).
    public var hasSignificantSparseSavings: Bool {
        guard logicalBytes > 0 else { return false }
        return sparseSavingsBytes >= 1_048_576 && Double(sparseSavingsBytes) / Double(logicalBytes) >= 0.10
    }

    public init(
        path: String,
        appID: String,
        appName: String,
        category: StorageCategory,
        allocatedBytes: Int64,
        logicalBytes: Int64
    ) {
        self.path = path
        self.appID = appID
        self.appName = appName
        self.category = category
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
    }

    /// Returns a zero-PII copy with synthetic path and anonymized app identity.
    public func anonymized(index: Int, appID anonymizedAppID: String, appLabel: String) -> LargestFileEntry {
        LargestFileEntry(
            path: "~/…/file-\(index)",
            appID: anonymizedAppID,
            appName: appLabel,
            category: category,
            allocatedBytes: allocatedBytes,
            logicalBytes: logicalBytes
        )
    }
}

/// Bounded Top-K collector for largest individual files during a single metadata scan pass.
/// Keeps memory usage O(K) with zero extra filesystem syscalls.
public struct LargestFilesCollector: Sendable {
    public static let defaultPerAppLimit = 8
    public static let defaultOverviewLimit = 5
    public static let defaultCLILimit = 10
    public static let defaultMinimumBytes: Int64 = 1_048_576 // 1 MiB

    public let limit: Int
    public let minimumBytes: Int64
    private var entries: [LargestFileEntry] = []

    public init(limit: Int = defaultPerAppLimit, minimumBytes: Int64 = defaultMinimumBytes) {
        self.limit = max(0, limit)
        self.minimumBytes = max(1, minimumBytes)
    }

    public var isEmpty: Bool { entries.isEmpty }

    public var sortedEntries: [LargestFileEntry] { entries }

    public mutating func consider(_ entry: LargestFileEntry) {
        guard limit > 0, entry.allocatedBytes >= minimumBytes else { return }
        if entries.count == limit, let smallest = entries.last,
           !Self.isOrderedBefore(entry, smallest) {
            return
        }
        if let existingIndex = entries.firstIndex(where: { $0.path == entry.path }) {
            if Self.isOrderedBefore(entry, entries[existingIndex]) {
                entries[existingIndex] = entry
                entries.sort(by: Self.isOrderedBefore)
            }
            return
        }
        entries.append(entry)
        entries.sort(by: Self.isOrderedBefore)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
    }

    public mutating func merge(_ other: LargestFilesCollector) {
        for entry in other.entries {
            consider(entry)
        }
    }

    public static func merge(_ lists: [[LargestFileEntry]], limit: Int = defaultCLILimit) -> [LargestFileEntry] {
        guard limit > 0 else { return [] }
        var seenPaths: Set<String> = []
        var combined: [LargestFileEntry] = []
        for list in lists {
            for entry in list where seenPaths.insert(entry.path).inserted {
                combined.append(entry)
            }
        }
        combined.sort(by: isOrderedBefore)
        if combined.count > limit {
            return Array(combined.prefix(limit))
        }
        return combined
    }

    public static func isOrderedBefore(_ lhs: LargestFileEntry, _ rhs: LargestFileEntry) -> Bool {
        if lhs.allocatedBytes != rhs.allocatedBytes {
            return lhs.allocatedBytes > rhs.allocatedBytes
        }
        if lhs.logicalBytes != rhs.logicalBytes {
            return lhs.logicalBytes > rhs.logicalBytes
        }
        return lhs.path < rhs.path
    }
}
