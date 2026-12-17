import Foundation

public struct CleanupHistoryEntry: Codable, Identifiable, Sendable {
    public enum Action: String, Codable, Sendable {
        case moveToRecovery, restore, release
    }

    public let id: UUID
    public let action: Action
    public let date: Date
    public let estimatedBytes: Int64?
    fileprivate let cacheTarget: LiveCleanupTarget?

    public var completed: Bool { estimatedBytes != nil }
    public var cacheName: String { (cacheTarget ?? .javaScript).displayName }
    public var appName: String { (cacheTarget ?? .javaScript).appName }
}

public struct CleanupHistorySnapshot: Sendable {
    public let entries: [CleanupHistoryEntry]
    public let mightBeIncomplete: Bool
}

/// A bounded local ledger. It contains no paths, original names, or raw errors.
struct CleanupHistoryLedger: Codable {
    static let fileName = "cleanup-history-v1.json"
    static let retentionLimit = 50
    private static let maxFileSize = 32_768

    private var latest: [CleanupHistoryEntry] = []
    private var pending: CleanupHistoryEntry?

    var entries: [CleanupHistoryEntry] {
        if let pending { return [pending] + Array(latest.prefix(Self.retentionLimit - 1)) }
        return latest
    }

    static func read(in directory: LiveDirectory) throws -> Self {
        guard let data = try directory.readHistoryFile(fileName, maxSize: maxFileSize) else { return Self() }
        let ledger = try JSONDecoder().decode(Self.self, from: data)
        guard ledger.latest.count <= retentionLimit,
              ledger.pending?.completed != true,
              ledger.latest.allSatisfy({ ($0.estimatedBytes ?? 0) >= 0 }),
              Set(ledger.latest.map(\.id)).count == ledger.latest.count,
              !ledger.latest.contains(where: { $0.id == ledger.pending?.id }) else {
            throw CleanupHistoryError.unavailable
        }
        return ledger
    }

    mutating func begin(_ action: CleanupHistoryEntry.Action, target: LiveCleanupTarget = .javaScript, in directory: LiveDirectory) throws {
        // An intent left behind a crash is displayed as an unverified result.
        if let pending { insert(pending) }
        pending = CleanupHistoryEntry(
            id: UUID(), action: action, date: Date(), estimatedBytes: nil,
            cacheTarget: target == .javaScript ? nil : target
        )
        try write(in: directory)
    }

    mutating func finish(estimatedBytes: Int64?, in directory: LiveDirectory) throws {
        guard let pending else { throw CleanupHistoryError.unavailable }
        insert(CleanupHistoryEntry(
            id: pending.id, action: pending.action, date: pending.date, estimatedBytes: estimatedBytes,
            cacheTarget: pending.cacheTarget
        ))
        self.pending = nil
        try write(in: directory)
    }

    private mutating func insert(_ entry: CleanupHistoryEntry) {
        latest.insert(entry, at: 0)
        if latest.count > Self.retentionLimit { latest.removeLast() }
    }

    private func write(in directory: LiveDirectory) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxFileSize else { throw CleanupHistoryError.unavailable }
        try directory.replaceHistoryFile(Self.fileName, with: data)
    }
}

enum CleanupHistoryError: Error {
    case unavailable
}
