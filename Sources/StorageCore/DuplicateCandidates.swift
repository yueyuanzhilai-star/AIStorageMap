import Foundation

/// A single regular file observed during scanning that shares an exact logical byte size with
/// at least one other distinct inode. Pure POSIX metadata only — file contents are never read.
public struct DuplicateCandidateFile: Codable, Equatable, Identifiable, Sendable {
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
        self.allocatedBytes = max(0, allocatedBytes)
        self.logicalBytes = max(0, logicalBytes)
    }
}

/// A read-only group of distinct regular files sharing the exact same logical byte size.
/// Matching sizes alone do not prove byte-for-byte identity; contents are never read or hashed.
public struct DuplicateCandidateGroup: Codable, Equatable, Identifiable, Sendable {
    public let logicalBytes: Int64
    public let files: [DuplicateCandidateFile]
    public let isCrossApp: Bool
    public let distinctAppNames: [String]
    public let totalAllocatedBytes: Int64
    public let potentialRedundantAllocatedBytes: Int64
    public let verificationMethod: String
    public let freedBytes: Int64

    public var id: String {
        "\(logicalBytes)-\(files.first?.path ?? "")"
    }

    public init(logicalBytes: Int64, files: [DuplicateCandidateFile]) {
        let ordered = files.sorted { lhs, rhs in
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes > rhs.allocatedBytes
            }
            if lhs.appID != rhs.appID {
                return lhs.appID < rhs.appID
            }
            return lhs.path < rhs.path
        }
        self.logicalBytes = max(0, logicalBytes)
        self.files = ordered

        var uniqueAppIDs: Set<String> = []
        var appNames: [String] = []
        for file in ordered {
            if uniqueAppIDs.insert(file.appID).inserted {
                appNames.append(file.appName)
            }
        }
        self.isCrossApp = uniqueAppIDs.count > 1
        self.distinctAppNames = appNames

        let totalAllocated = ordered.reduce(Int64(0)) { sum, file in
            let (next, overflow) = sum.addingReportingOverflow(file.allocatedBytes)
            return overflow ? Int64.max : next
        }
        let maxSingleCopy = ordered.map(\.allocatedBytes).max() ?? 0
        self.totalAllocatedBytes = totalAllocated
        self.potentialRedundantAllocatedBytes = max(0, totalAllocated - maxSingleCopy)
        self.verificationMethod = DuplicateCandidateCollector.verificationMethod
        self.freedBytes = 0
    }

    public func anonymized(
        groupIndex: Int,
        appLabelByID: [String: (id: String, name: String)]
    ) -> DuplicateCandidateGroup {
        let maskedFiles = files.enumerated().map { offset, file in
            let mapped = appLabelByID[file.appID] ?? ("app-\(offset + 1)", "App \(offset + 1)")
            return DuplicateCandidateFile(
                path: "~/…/dup-\(groupIndex)-\(offset + 1)",
                appID: mapped.id,
                appName: mapped.name,
                category: file.category,
                allocatedBytes: file.allocatedBytes,
                logicalBytes: file.logicalBytes
            )
        }
        return DuplicateCandidateGroup(logicalBytes: logicalBytes, files: maskedFiles)
    }

    public func withSanitizedPaths(_ sanitize: (String) -> String) -> DuplicateCandidateGroup {
        let sanitizedFiles = files.map { file in
            DuplicateCandidateFile(
                path: sanitize(file.path),
                appID: file.appID,
                appName: file.appName,
                category: file.category,
                allocatedBytes: file.allocatedBytes,
                logicalBytes: file.logicalBytes
            )
        }
        return DuplicateCandidateGroup(logicalBytes: logicalBytes, files: sanitizedFiles)
    }
}

/// Zero-syscall pure-metadata collector that groups distinct inodes sharing an exact logical byte size.
/// Hard links (identical device + inode) are deduplicated and never flagged as duplicate candidates.
public struct DuplicateCandidateCollector: Sendable {
    /// Minimum logical file size (10 MiB) to surface as a duplicate candidate during live scans.
    public static let defaultMinimumBytes: Int64 = 10_485_760
    public static let defaultMaxGroups: Int = 12
    public static let defaultCLILimit: Int = 10
    public static let defaultOverviewLimit: Int = 4
    public static let maxFilesPerSizeBucket: Int = 24
    public static let verificationMethod = "metadata_exact_size_only"
    public static let accountingContract =
        "Read-only exact-size metadata candidates. File contents were not read or hashed; verify before removing. freedBytes is always 0."

    private struct InodeKey: Hashable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    public let minimumBytes: Int64
    public let maxGroups: Int
    private var seenInodes: Set<InodeKey> = []
    private var buckets: [Int64: [DuplicateCandidateFile]] = [:]

    public init(
        minimumBytes: Int64 = DuplicateCandidateCollector.defaultMinimumBytes,
        maxGroups: Int = DuplicateCandidateCollector.defaultMaxGroups
    ) {
        self.minimumBytes = max(1, minimumBytes)
        self.maxGroups = max(1, maxGroups)
    }

    public mutating func consider(_ file: DuplicateCandidateFile, device: UInt64, inode: UInt64) {
        guard file.logicalBytes >= minimumBytes, file.allocatedBytes > 0 else { return }
        guard seenInodes.insert(InodeKey(device: device, inode: inode)).inserted else { return }

        var existing = buckets[file.logicalBytes] ?? []
        if existing.count < Self.maxFilesPerSizeBucket {
            existing.append(file)
            buckets[file.logicalBytes] = existing
        }
    }

    public func buildGroups(limit: Int? = nil) -> [DuplicateCandidateGroup] {
        let cap = max(1, limit ?? maxGroups)
        var groups: [DuplicateCandidateGroup] = []
        groups.reserveCapacity(min(buckets.count, cap))

        for (logicalSize, files) in buckets where files.count >= 2 {
            let group = DuplicateCandidateGroup(logicalBytes: logicalSize, files: files)
            if group.potentialRedundantAllocatedBytes > 0 {
                groups.append(group)
            }
        }

        groups.sort { lhs, rhs in
            if lhs.potentialRedundantAllocatedBytes != rhs.potentialRedundantAllocatedBytes {
                return lhs.potentialRedundantAllocatedBytes > rhs.potentialRedundantAllocatedBytes
            }
            if lhs.isCrossApp != rhs.isCrossApp {
                return lhs.isCrossApp && !rhs.isCrossApp
            }
            if lhs.logicalBytes != rhs.logicalBytes {
                return lhs.logicalBytes > rhs.logicalBytes
            }
            return lhs.id < rhs.id
        }

        if groups.count > cap {
            return Array(groups.prefix(cap))
        }
        return groups
    }

    public static func filterGroups(
        _ groups: [DuplicateCandidateGroup],
        appIDs: Set<String>
    ) -> [DuplicateCandidateGroup] {
        guard !appIDs.isEmpty else { return groups }
        return groups.filter { group in
            group.files.contains { appIDs.contains($0.appID.lowercased()) }
        }
    }
}
