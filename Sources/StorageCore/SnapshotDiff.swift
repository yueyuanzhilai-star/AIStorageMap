import Foundation

public enum SnapshotDiffStatus: String, Codable, Equatable, Sendable {
    case grown
    case shrunk
    case added
    case removed
    case unchanged
}

public struct SnapshotAppDiff: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let baselineBytes: Int64
    public let currentBytes: Int64
    public let deltaBytes: Int64
    public let changePercent: Double?
    public let status: SnapshotDiffStatus

    public init(
        id: String,
        name: String,
        baselineBytes: Int64,
        currentBytes: Int64,
        deltaBytes: Int64,
        changePercent: Double?,
        status: SnapshotDiffStatus
    ) {
        self.id = id
        self.name = name
        self.baselineBytes = baselineBytes
        self.currentBytes = currentBytes
        self.deltaBytes = deltaBytes
        self.changePercent = changePercent
        self.status = status
    }
}

/// Read-only comparison between two local storage snapshots (inspired by `ncdu-compare` / `gdu` diffs).
/// Strictly reports metadata deltas and never counts any reduction as app-freed space (`freedBytes == 0`).
public struct StorageSnapshotDiff: Codable, Equatable, Sendable {
    public let baselineDate: Date
    public let currentDate: Date
    public let elapsedDays: Int
    public let baselineTotalBytes: Int64
    public let currentTotalBytes: Int64
    public let totalDeltaBytes: Int64
    public let totalGrowthBytes: Int64
    public let totalReductionBytes: Int64
    public let averageDailyDeltaBytes: Int64?
    public let biggestGrower: SnapshotAppDiff?
    public let biggestReducer: SnapshotAppDiff?
    public let addedAppCount: Int
    public let removedAppCount: Int
    public let apps: [SnapshotAppDiff]
    public let freedBytes: Int64

    public init(
        baselineDate: Date,
        currentDate: Date,
        elapsedDays: Int,
        baselineTotalBytes: Int64,
        currentTotalBytes: Int64,
        totalDeltaBytes: Int64,
        totalGrowthBytes: Int64,
        totalReductionBytes: Int64,
        averageDailyDeltaBytes: Int64?,
        biggestGrower: SnapshotAppDiff?,
        biggestReducer: SnapshotAppDiff?,
        addedAppCount: Int,
        removedAppCount: Int,
        apps: [SnapshotAppDiff],
        freedBytes: Int64 = 0
    ) {
        self.baselineDate = baselineDate
        self.currentDate = currentDate
        self.elapsedDays = elapsedDays
        self.baselineTotalBytes = baselineTotalBytes
        self.currentTotalBytes = currentTotalBytes
        self.totalDeltaBytes = totalDeltaBytes
        self.totalGrowthBytes = totalGrowthBytes
        self.totalReductionBytes = totalReductionBytes
        self.averageDailyDeltaBytes = averageDailyDeltaBytes
        self.biggestGrower = biggestGrower
        self.biggestReducer = biggestReducer
        self.addedAppCount = addedAppCount
        self.removedAppCount = removedAppCount
        self.apps = apps
        self.freedBytes = freedBytes
    }

    public static func compare(
        baseline: StorageHistoryEntry,
        current: StorageHistoryEntry
    ) -> StorageSnapshotDiff {
        var baselineMap: [String: Int64] = [:]
        for app in baseline.apps {
            baselineMap[app.id] = max(0, app.allocatedBytes)
        }
        var currentMap: [String: Int64] = [:]
        for app in current.apps {
            currentMap[app.id] = max(0, app.allocatedBytes)
        }

        let allIDs = Set(baselineMap.keys).union(currentMap.keys)
        var items: [SnapshotAppDiff] = []
        var totalGrowth: Int64 = 0
        var totalReduction: Int64 = 0
        var addedCount = 0
        var removedCount = 0

        for id in allIDs {
            let before = baselineMap[id]
            let after = currentMap[id]
            let beforeBytes = before ?? 0
            let afterBytes = after ?? 0
            let delta = afterBytes - beforeBytes

            let status: SnapshotDiffStatus
            if before == nil {
                status = .added
                addedCount += 1
            } else if after == nil {
                status = .removed
                removedCount += 1
            } else if delta > 0 {
                status = .grown
            } else if delta < 0 {
                status = .shrunk
            } else {
                status = .unchanged
            }

            if delta > 0 {
                totalGrowth = safeAdd(totalGrowth, delta)
            } else if delta < 0 {
                totalReduction = safeAdd(totalReduction, -delta)
            }

            let percent: Double?
            if beforeBytes > 0 {
                percent = ((Double(delta) / Double(beforeBytes)) * 1000.0).rounded() / 10.0
            } else {
                percent = nil
            }

            items.append(
                SnapshotAppDiff(
                    id: id,
                    name: AppDiscovery.displayName(for: id),
                    baselineBytes: beforeBytes,
                    currentBytes: afterBytes,
                    deltaBytes: delta,
                    changePercent: percent,
                    status: status
                )
            )
        }

        items.sort { lhs, rhs in
            if lhs.deltaBytes != rhs.deltaBytes { return lhs.deltaBytes > rhs.deltaBytes }
            if lhs.currentBytes != rhs.currentBytes { return lhs.currentBytes > rhs.currentBytes }
            return lhs.id < rhs.id
        }

        let biggestGrower = items.first { $0.deltaBytes > 0 }
        let biggestReducer = items
            .filter { $0.deltaBytes < 0 }
            .min { lhs, rhs in
                if lhs.deltaBytes != rhs.deltaBytes { return lhs.deltaBytes < rhs.deltaBytes }
                return lhs.id < rhs.id
            }

        let rawDays = current.recordedAt.timeIntervalSince(baseline.recordedAt) / 86_400.0
        let elapsedDays = rawDays > 0 ? max(1, Int(rawDays.rounded())) : 0
        let baselineTotal = baseline.totalAllocatedBytes
        let currentTotal = current.totalAllocatedBytes
        let totalDelta = currentTotal - baselineTotal
        let averageDaily = elapsedDays > 0 ? (totalDelta / Int64(elapsedDays)) : nil

        return StorageSnapshotDiff(
            baselineDate: baseline.recordedAt,
            currentDate: current.recordedAt,
            elapsedDays: elapsedDays,
            baselineTotalBytes: baselineTotal,
            currentTotalBytes: currentTotal,
            totalDeltaBytes: totalDelta,
            totalGrowthBytes: totalGrowth,
            totalReductionBytes: totalReduction,
            averageDailyDeltaBytes: averageDaily,
            biggestGrower: biggestGrower,
            biggestReducer: biggestReducer,
            addedAppCount: addedCount,
            removedAppCount: removedCount,
            apps: items,
            freedBytes: 0
        )
    }

    /// Selects a default baseline entry for comparison (preferring ~`preferredLookbackDays` before `target`).
    public static func defaultBaseline(
        in entries: [StorageHistoryEntry],
        for target: StorageHistoryEntry,
        preferredLookbackDays: Int = 7
    ) -> StorageHistoryEntry? {
        let earlier = entries
            .filter { $0.recordedAt < target.recordedAt }
            .sorted { $0.recordedAt < $1.recordedAt }
        guard !earlier.isEmpty else { return nil }
        let targetDate = target.recordedAt.addingTimeInterval(-Double(max(1, preferredLookbackDays)) * 86_400.0)
        return earlier.min { lhs, rhs in
            abs(lhs.recordedAt.timeIntervalSince(targetDate)) < abs(rhs.recordedAt.timeIntervalSince(targetDate))
        }
    }

    public func anonymized() -> StorageSnapshotDiff {
        var idMap: [String: (id: String, name: String)] = [:]
        let maskedApps = apps.enumerated().map { index, item -> SnapshotAppDiff in
            let maskedID = "app-\(index + 1)"
            let maskedName = "App \(index + 1)"
            idMap[item.id] = (maskedID, maskedName)
            return SnapshotAppDiff(
                id: maskedID,
                name: maskedName,
                baselineBytes: item.baselineBytes,
                currentBytes: item.currentBytes,
                deltaBytes: item.deltaBytes,
                changePercent: item.changePercent,
                status: item.status
            )
        }
        func mask(_ item: SnapshotAppDiff?) -> SnapshotAppDiff? {
            guard let item, let mapped = idMap[item.id] else { return nil }
            return SnapshotAppDiff(
                id: mapped.id,
                name: mapped.name,
                baselineBytes: item.baselineBytes,
                currentBytes: item.currentBytes,
                deltaBytes: item.deltaBytes,
                changePercent: item.changePercent,
                status: item.status
            )
        }
        return StorageSnapshotDiff(
            baselineDate: baselineDate,
            currentDate: currentDate,
            elapsedDays: elapsedDays,
            baselineTotalBytes: baselineTotalBytes,
            currentTotalBytes: currentTotalBytes,
            totalDeltaBytes: totalDeltaBytes,
            totalGrowthBytes: totalGrowthBytes,
            totalReductionBytes: totalReductionBytes,
            averageDailyDeltaBytes: averageDailyDeltaBytes,
            biggestGrower: mask(biggestGrower),
            biggestReducer: mask(biggestReducer),
            addedAppCount: addedAppCount,
            removedAppCount: removedAppCount,
            apps: maskedApps,
            freedBytes: 0
        )
    }

    /// Deterministic 7-day synthetic snapshot diff aligned with `DemoStorageReport.make()`.
    public static func demo(relativeTo referenceDate: Date = Date(timeIntervalSince1970: 1_766_102_400)) -> StorageSnapshotDiff {
        let currentReport = DemoStorageReport.make()
        let currentEntry = StorageHistoryEntry(
            recordedAt: referenceDate,
            apps: currentReport.apps
                .map { StorageHistoryApp(id: $0.id, allocatedBytes: $0.allocatedBytes) }
                .sorted { $0.id < $1.id }
        )

        let deltas: [String: Int64] = [
            "ollama": 6_871_947_674,            // +6.4 GiB
            "huggingface-cache": 3_328_599_654, // +3.1 GiB
            "claude-desktop": 1_503_238_554,    // +1.4 GiB
            "openai-codex": 858_993_459,        // +0.8 GiB
            "cursor": -644_245_094,             // -0.6 GiB
            "antigravity-ide": 214_748_365      // +0.2 GiB
        ]

        var baselineApps: [StorageHistoryApp] = []
        for app in currentEntry.apps {
            // Simulate `cline` being newly installed since the 7-day baseline.
            if app.id == "cline" { continue }
            let delta = deltas[app.id] ?? 0
            let before = max(0, app.allocatedBytes - delta)
            baselineApps.append(StorageHistoryApp(id: app.id, allocatedBytes: before))
        }
        let baselineEntry = StorageHistoryEntry(
            recordedAt: referenceDate.addingTimeInterval(-7 * 86_400),
            apps: baselineApps.sorted { $0.id < $1.id }
        )
        return compare(baseline: baselineEntry, current: currentEntry)
    }

    private static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
