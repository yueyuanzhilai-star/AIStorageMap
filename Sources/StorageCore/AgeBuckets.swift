import Foundation

/// Read-only file modification age buckets (`mtime`) for identifying cold models and stale caches.
/// Purely informational: stale age never overrides safety/protection tiers (`freedBytes` remains 0).
public enum StorageAgeBucket: String, Codable, CaseIterable, Sendable {
    /// Modified within the last 7 days (active / hot working set).
    case recent
    /// Modified 7 to 30 days ago.
    case warm
    /// Modified 30 to 90 days ago (stale candidate for manual review).
    case cool
    /// Untouched for more than 90 days (cold / dormant data).
    case cold
}

public struct StorageAgeBreakdown: Codable, Equatable, Sendable {
    public static let sevenDaysSeconds: Int64 = 7 * 86_400
    public static let thirtyDaysSeconds: Int64 = 30 * 86_400
    public static let ninetyDaysSeconds: Int64 = 90 * 86_400
    public static let ageSignalDescription = "max(mtime, atime)"

    public let recentBytes: Int64
    public let warmBytes: Int64
    public let coolBytes: Int64
    public let coldBytes: Int64

    public static let empty = StorageAgeBreakdown(recentBytes: 0, warmBytes: 0, coolBytes: 0, coldBytes: 0)

    public init(recentBytes: Int64 = 0, warmBytes: Int64 = 0, coolBytes: Int64 = 0, coldBytes: Int64 = 0) {
        self.recentBytes = max(0, recentBytes)
        self.warmBytes = max(0, warmBytes)
        self.coolBytes = max(0, coolBytes)
        self.coldBytes = max(0, coldBytes)
    }

    public var totalBytes: Int64 {
        Self.safeAdd(Self.safeAdd(recentBytes, warmBytes), Self.safeAdd(coolBytes, coldBytes))
    }

    /// Bytes with no recorded modification or access for 30 days or longer (`30–90d` + `>90d`).
    public var staleBytes: Int64 {
        Self.safeAdd(coolBytes, coldBytes)
    }

    public var isEmpty: Bool {
        totalBytes == 0
    }

    public var staleSharePercent: Double {
        guard totalBytes > 0, staleBytes > 0 else { return 0 }
        return ((Double(staleBytes) / Double(totalBytes)) * 1000.0).rounded() / 10.0
    }

    public func bytes(for bucket: StorageAgeBucket) -> Int64 {
        switch bucket {
        case .recent: recentBytes
        case .warm: warmBytes
        case .cool: coolBytes
        case .cold: coldBytes
        }
    }

    public func share(for bucket: StorageAgeBucket) -> Double {
        guard totalBytes > 0 else { return 0 }
        return Double(bytes(for: bucket)) / Double(totalBytes)
    }

    public static func classify(mtimeSeconds: Int64, nowSeconds: Int64) -> StorageAgeBucket {
        let age = max(0, nowSeconds - mtimeSeconds)
        if age < sevenDaysSeconds { return .recent }
        if age < thirtyDaysSeconds { return .warm }
        if age < ninetyDaysSeconds { return .cool }
        return .cold
    }

    /// Classifies a file by its latest observed activity timestamp `max(mtimeSeconds, atimeSeconds)`.
    /// Immutable model weights are write-once, so factoring in `atime` from the existing `fstatat` call
    /// avoids labeling recently loaded models as cold whenever APFS updates `atime`.
    public static func classify(mtimeSeconds: Int64, atimeSeconds: Int64, nowSeconds: Int64) -> StorageAgeBucket {
        classify(mtimeSeconds: max(mtimeSeconds, atimeSeconds), nowSeconds: nowSeconds)
    }

    public func adding(_ bytes: Int64, bucket: StorageAgeBucket) -> StorageAgeBreakdown {
        let amount = max(0, bytes)
        guard amount > 0 else { return self }
        switch bucket {
        case .recent:
            return StorageAgeBreakdown(
                recentBytes: Self.safeAdd(recentBytes, amount),
                warmBytes: warmBytes,
                coolBytes: coolBytes,
                coldBytes: coldBytes
            )
        case .warm:
            return StorageAgeBreakdown(
                recentBytes: recentBytes,
                warmBytes: Self.safeAdd(warmBytes, amount),
                coolBytes: coolBytes,
                coldBytes: coldBytes
            )
        case .cool:
            return StorageAgeBreakdown(
                recentBytes: recentBytes,
                warmBytes: warmBytes,
                coolBytes: Self.safeAdd(coolBytes, amount),
                coldBytes: coldBytes
            )
        case .cold:
            return StorageAgeBreakdown(
                recentBytes: recentBytes,
                warmBytes: warmBytes,
                coolBytes: coolBytes,
                coldBytes: Self.safeAdd(coldBytes, amount)
            )
        }
    }

    public static func + (lhs: StorageAgeBreakdown, rhs: StorageAgeBreakdown) -> StorageAgeBreakdown {
        StorageAgeBreakdown(
            recentBytes: safeAdd(lhs.recentBytes, rhs.recentBytes),
            warmBytes: safeAdd(lhs.warmBytes, rhs.warmBytes),
            coolBytes: safeAdd(lhs.coolBytes, rhs.coolBytes),
            coldBytes: safeAdd(lhs.coldBytes, rhs.coldBytes)
        )
    }

    private static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
