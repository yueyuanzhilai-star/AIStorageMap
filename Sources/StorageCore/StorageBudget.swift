import Foundation

public enum StorageBudgetStatus: String, Codable, Equatable, Sendable {
    case withinBudget = "within_budget"
    case approaching = "approaching"
    case exceeded = "exceeded"
}

public struct StorageBudgetPolicy: Codable, Equatable, Sendable {
    public static let bytesPerGiB: Int64 = 1_073_741_824
    public static let defaultWarningThresholdRatio: Double = 0.80
    public static let presetGigabytes: [Int] = [50, 100, 200]

    public let maxTotalBytes: Int64?
    public let maxPreviewableBytes: Int64?
    public let warningThresholdRatio: Double

    public init(
        maxTotalBytes: Int64? = nil,
        maxPreviewableBytes: Int64? = nil,
        warningThresholdRatio: Double = StorageBudgetPolicy.defaultWarningThresholdRatio
    ) {
        self.maxTotalBytes = maxTotalBytes.flatMap { $0 > 0 ? $0 : nil }
        self.maxPreviewableBytes = maxPreviewableBytes.flatMap { $0 > 0 ? $0 : nil }
        let clamped = min(max(warningThresholdRatio, 0.50), 0.99)
        self.warningThresholdRatio = clamped.isFinite ? clamped : Self.defaultWarningThresholdRatio
    }

    public var isEnabled: Bool {
        maxTotalBytes != nil || maxPreviewableBytes != nil
    }

    public static func gigabytes(_ gb: Double) -> Int64 {
        guard gb.isFinite, gb > 0 else { return 0 }
        let raw = (gb * Double(bytesPerGiB)).rounded()
        if raw >= Double(Int64.max) { return Int64.max }
        return max(1, Int64(raw))
    }
}

public struct StorageBudgetEvaluation: Codable, Equatable, Sendable {
    public static let accountingContract =
        "Read-only budget evaluation. Exceeded thresholds never delete files or claim freed disk space (freedBytes is always 0)."

    public let status: StorageBudgetStatus
    public let exceeded: Bool
    public let warningThresholdPercent: Double
    public let totalUsedBytes: Int64
    public let totalLimitBytes: Int64?
    public let totalUtilizationPercent: Double?
    public let totalOverageBytes: Int64
    public let totalHeadroomBytes: Int64?
    public let totalExceeded: Bool
    public let previewableUsedBytes: Int64
    public let previewableLimitBytes: Int64?
    public let previewableUtilizationPercent: Double?
    public let previewableOverageBytes: Int64
    public let previewableHeadroomBytes: Int64?
    public let previewableExceeded: Bool
    public let freedBytes: Int64
    public let accountingContract: String

    public init(
        status: StorageBudgetStatus,
        exceeded: Bool,
        warningThresholdPercent: Double,
        totalUsedBytes: Int64,
        totalLimitBytes: Int64?,
        totalUtilizationPercent: Double?,
        totalOverageBytes: Int64,
        totalHeadroomBytes: Int64?,
        totalExceeded: Bool,
        previewableUsedBytes: Int64,
        previewableLimitBytes: Int64?,
        previewableUtilizationPercent: Double?,
        previewableOverageBytes: Int64,
        previewableHeadroomBytes: Int64?,
        previewableExceeded: Bool,
        freedBytes: Int64 = 0,
        accountingContract: String = StorageBudgetEvaluation.accountingContract
    ) {
        self.status = status
        self.exceeded = exceeded
        self.warningThresholdPercent = warningThresholdPercent
        self.totalUsedBytes = max(0, totalUsedBytes)
        self.totalLimitBytes = totalLimitBytes
        self.totalUtilizationPercent = totalUtilizationPercent
        self.totalOverageBytes = max(0, totalOverageBytes)
        self.totalHeadroomBytes = totalHeadroomBytes.map { max(0, $0) }
        self.totalExceeded = totalExceeded
        self.previewableUsedBytes = max(0, previewableUsedBytes)
        self.previewableLimitBytes = previewableLimitBytes
        self.previewableUtilizationPercent = previewableUtilizationPercent
        self.previewableOverageBytes = max(0, previewableOverageBytes)
        self.previewableHeadroomBytes = previewableHeadroomBytes.map { max(0, $0) }
        self.previewableExceeded = previewableExceeded
        self.freedBytes = 0
        self.accountingContract = accountingContract
    }
}

public enum StorageBudgetEvaluator {
    /// Non-zero CLI exit code returned when a read-only storage budget threshold is exceeded.
    /// Distinct from `0` (pass), `1` (runtime/encoding error), and `2` (invalid CLI arguments).
    public static let exceededExitCode: Int32 = 3

    public static func evaluate(
        totalAllocatedBytes: Int64,
        previewableAllocatedBytes: Int64,
        policy: StorageBudgetPolicy
    ) -> StorageBudgetEvaluation? {
        guard policy.isEnabled else { return nil }

        let safeTotal = max(0, totalAllocatedBytes)
        let safePreviewable = max(0, previewableAllocatedBytes)

        let totalLimit = policy.maxTotalBytes
        let totalExceeded = totalLimit.map { safeTotal > $0 } ?? false
        let totalOverage = totalLimit.map { max(0, safeTotal - $0) } ?? 0
        let totalHeadroom = totalLimit.map { max(0, $0 - safeTotal) }
        let totalRatio = totalLimit.map { Double(safeTotal) / Double($0) }
        let totalPercent = totalRatio.map { roundPercent($0 * 100.0) }

        let previewLimit = policy.maxPreviewableBytes
        let previewExceeded = previewLimit.map { safePreviewable > $0 } ?? false
        let previewOverage = previewLimit.map { max(0, safePreviewable - $0) } ?? 0
        let previewHeadroom = previewLimit.map { max(0, $0 - safePreviewable) }
        let previewRatio = previewLimit.map { Double(safePreviewable) / Double($0) }
        let previewPercent = previewRatio.map { roundPercent($0 * 100.0) }

        let exceeded = totalExceeded || previewExceeded
        let approaching = !exceeded && (
            (totalRatio ?? 0) >= policy.warningThresholdRatio ||
            (previewRatio ?? 0) >= policy.warningThresholdRatio
        )

        let status: StorageBudgetStatus
        if exceeded {
            status = .exceeded
        } else if approaching {
            status = .approaching
        } else {
            status = .withinBudget
        }

        return StorageBudgetEvaluation(
            status: status,
            exceeded: exceeded,
            warningThresholdPercent: roundPercent(policy.warningThresholdRatio * 100.0),
            totalUsedBytes: safeTotal,
            totalLimitBytes: totalLimit,
            totalUtilizationPercent: totalPercent,
            totalOverageBytes: totalOverage,
            totalHeadroomBytes: totalHeadroom,
            totalExceeded: totalExceeded,
            previewableUsedBytes: safePreviewable,
            previewableLimitBytes: previewLimit,
            previewableUtilizationPercent: previewPercent,
            previewableOverageBytes: previewOverage,
            previewableHeadroomBytes: previewHeadroom,
            previewableExceeded: previewExceeded,
            freedBytes: 0
        )
    }

    private static func roundPercent(_ raw: Double) -> Double {
        guard raw.isFinite, raw >= 0 else { return 0 }
        return (raw * 10.0).rounded() / 10.0
    }
}
