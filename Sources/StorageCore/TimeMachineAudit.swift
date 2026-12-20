import Darwin
import Foundation

public enum TimeMachineExclusionStatus: String, Codable, Equatable, Sendable {
    case excludedDirect = "excluded_direct"
    case excludedInherited = "excluded_inherited"
    case notExcluded = "not_excluded"
    case unreadable = "unreadable"

    public var isExcluded: Bool {
        self == .excludedDirect || self == .excludedInherited
    }
}

public struct TimeMachineAuditItem: Codable, Equatable, Identifiable, Sendable {
    public let appID: String
    public let appName: String
    public let path: String
    public let category: StorageCategory
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let status: TimeMachineExclusionStatus
    public let inheritedFromPath: String?
    public let recommendedCommand: String?

    public var id: String { "\(appID)::\(path)" }

    public init(
        appID: String,
        appName: String,
        path: String,
        category: StorageCategory,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        status: TimeMachineExclusionStatus,
        inheritedFromPath: String? = nil,
        recommendedCommand: String? = nil
    ) {
        self.appID = appID
        self.appName = appName
        self.path = path
        self.category = category
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.status = status
        self.inheritedFromPath = inheritedFromPath
        self.recommendedCommand = recommendedCommand
    }
}

public struct TimeMachineAuditReport: Codable, Equatable, Sendable {
    public static let excludeAttributeName = "com.apple.metadata:com_apple_backup_excludeItem"
    public static let defaultMinimumAllocatedBytes: Int64 = 10 * 1024 * 1024 // 10 MiB
    public static let defaultAccountingContract =
        "Read-only Time Machine extended-attribute audit (com.apple.metadata:com_apple_backup_excludeItem via getxattr XATTR_NOFOLLOW). Inspects re-downloadable AI model weights, caches, logs, and runtime images while keeping user sessions and app state backed up. Never runs tmutil or modifies files; freedBytes is always 0."

    public let accountingContract: String
    public let xattrName: String
    public let minimumAllocatedBytes: Int64
    public let exposedAllocatedBytes: Int64
    public let excludedAllocatedBytes: Int64
    public let exposedLocationCount: Int
    public let excludedLocationCount: Int
    public let protectedSessionLocationCount: Int
    public let freedBytes: Int64
    public let items: [TimeMachineAuditItem]

    public init(
        accountingContract: String = TimeMachineAuditReport.defaultAccountingContract,
        xattrName: String = TimeMachineAuditReport.excludeAttributeName,
        minimumAllocatedBytes: Int64 = TimeMachineAuditReport.defaultMinimumAllocatedBytes,
        exposedAllocatedBytes: Int64,
        excludedAllocatedBytes: Int64,
        exposedLocationCount: Int,
        excludedLocationCount: Int,
        protectedSessionLocationCount: Int,
        items: [TimeMachineAuditItem]
    ) {
        self.accountingContract = accountingContract
        self.xattrName = xattrName
        self.minimumAllocatedBytes = minimumAllocatedBytes
        self.exposedAllocatedBytes = exposedAllocatedBytes
        self.excludedAllocatedBytes = excludedAllocatedBytes
        self.exposedLocationCount = exposedLocationCount
        self.excludedLocationCount = excludedLocationCount
        self.protectedSessionLocationCount = protectedSessionLocationCount
        self.freedBytes = 0
        self.items = items
    }

    public var exposedItems: [TimeMachineAuditItem] {
        items.filter { $0.status == .notExcluded }
    }

    public var excludedItems: [TimeMachineAuditItem] {
        items.filter { $0.status.isExcluded }
    }

    /// Multi-line shell snippet of all recommended `tmutil addexclusion` commands for exposed locations.
    /// Returns `nil` when there are no exposed items or when the report has been anonymized.
    public var recommendedCommandsScript: String? {
        let commands = exposedItems.compactMap(\.recommendedCommand)
        guard !commands.isEmpty else { return nil }
        return commands.joined(separator: "\n")
    }

    public func anonymized() -> TimeMachineAuditReport {
        let masked = items.enumerated().map { index, item in
            TimeMachineAuditItem(
                appID: item.appID,
                appName: item.appName,
                path: "~/…/tm-\(index + 1)",
                category: item.category,
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                status: item.status,
                inheritedFromPath: item.inheritedFromPath == nil ? nil : "~/…/tm-parent-\(index + 1)",
                recommendedCommand: nil
            )
        }
        return TimeMachineAuditReport(
            accountingContract: accountingContract,
            xattrName: xattrName,
            minimumAllocatedBytes: minimumAllocatedBytes,
            exposedAllocatedBytes: exposedAllocatedBytes,
            excludedAllocatedBytes: excludedAllocatedBytes,
            exposedLocationCount: exposedLocationCount,
            excludedLocationCount: excludedLocationCount,
            protectedSessionLocationCount: protectedSessionLocationCount,
            items: masked
        )
    }

    /// Deterministic sanitized fixture with zero disk I/O for CI, screenshots, and agent pipeline tests.
    public static func demo() -> TimeMachineAuditReport {
        let mib: Int64 = 1024 * 1024
        let gib: Int64 = 1024 * mib

        let items: [TimeMachineAuditItem] = [
            TimeMachineAuditItem(
                appID: "ollama",
                appName: "Ollama",
                path: "~/.ollama/models",
                category: .models,
                allocatedBytes: 24 * gib + 312 * mib,
                logicalBytes: 24 * gib + 320 * mib,
                status: .notExcluded,
                recommendedCommand: #"tmutil addexclusion "$HOME/.ollama/models""#
            ),
            TimeMachineAuditItem(
                appID: "huggingface-cache",
                appName: "Hugging Face Cache",
                path: "~/.cache/huggingface/hub",
                category: .models,
                allocatedBytes: 14 * gib + 192 * mib,
                logicalBytes: 14 * gib + 200 * mib,
                status: .notExcluded,
                recommendedCommand: #"tmutil addexclusion "$HOME/.cache/huggingface/hub""#
            ),
            TimeMachineAuditItem(
                appID: "lm-studio",
                appName: "LM Studio",
                path: "~/.lmstudio/models",
                category: .models,
                allocatedBytes: 11 * gib + 640 * mib,
                logicalBytes: 11 * gib + 640 * mib,
                status: .notExcluded,
                recommendedCommand: #"tmutil addexclusion "$HOME/.lmstudio/models""#
            ),
            TimeMachineAuditItem(
                appID: "claude-desktop",
                appName: "Claude",
                path: "~/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img",
                category: .environment,
                allocatedBytes: 4 * gib + 512 * mib,
                logicalBytes: 12 * gib,
                status: .notExcluded,
                recommendedCommand: #"tmutil addexclusion "$HOME/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img""#
            ),
            TimeMachineAuditItem(
                appID: "playwright-mcp",
                appName: "Playwright / Browser MCP",
                path: "~/Library/Caches/ms-playwright",
                category: .cache,
                allocatedBytes: 2 * gib + 180 * mib,
                logicalBytes: 2 * gib + 190 * mib,
                status: .notExcluded,
                recommendedCommand: #"tmutil addexclusion "$HOME/Library/Caches/ms-playwright""#
            ),
            TimeMachineAuditItem(
                appID: "uv-cache",
                appName: "uv Cache",
                path: "~/Library/Caches/uv",
                category: .cache,
                allocatedBytes: 3 * gib + 420 * mib,
                logicalBytes: 3 * gib + 440 * mib,
                status: .excludedDirect,
                recommendedCommand: nil
            )
        ]

        let exposed = items.filter { $0.status == .notExcluded }
        let excluded = items.filter { $0.status.isExcluded }
        return TimeMachineAuditReport(
            exposedAllocatedBytes: exposed.reduce(0) { safeAdd($0, $1.allocatedBytes) },
            excludedAllocatedBytes: excluded.reduce(0) { safeAdd($0, $1.allocatedBytes) },
            exposedLocationCount: exposed.count,
            excludedLocationCount: excluded.count,
            protectedSessionLocationCount: 6,
            items: items
        )
    }

    static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

/// Zero-dependency, 100% read-only Darwin POSIX auditor for macOS Time Machine backup exclusions.
/// Uses `getxattr(..., XATTR_NOFOLLOW)` to inspect `com.apple.metadata:com_apple_backup_excludeItem`
/// on re-downloadable AI storage locations without ever following symlinks, running `tmutil`, or mutating disk state.
public struct TimeMachineAuditor: Sendable {
    private static let maxAncestorDepth = 64
    private static let eligibleCategories: Set<StorageCategory> = [
        .models, .cache, .environment, .logs
    ]

    public init() {}

    public func audit(
        report: ScanReport,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        minimumAllocatedBytes: Int64 = TimeMachineAuditReport.defaultMinimumAllocatedBytes,
        stopAtAncestor: String? = nil
    ) -> TimeMachineAuditReport {
        let homePath = normalizedPath(homeDirectory.path)
        var items: [TimeMachineAuditItem] = []
        var exposedBytes: Int64 = 0
        var excludedBytes: Int64 = 0
        var exposedCount = 0
        var excludedCount = 0
        var protectedSessionCount = 0
        var seenPaths: Set<String> = []

        for app in report.apps {
            guard let locations = app.locations else { continue }
            for location in locations {
                if location.category == .sessions || location.category == .appData {
                    if location.allocatedBytes > 0 {
                        protectedSessionCount += 1
                    }
                    continue
                }
                guard Self.eligibleCategories.contains(location.category),
                      location.status != .notScanned,
                      !location.hasCountedElsewhere,
                      location.allocatedBytes >= minimumAllocatedBytes else {
                    continue
                }
                let normalized = normalizedPath(location.path)
                guard seenPaths.insert(normalized).inserted else { continue }

                let (status, inheritedAncestor) = inspectExclusion(at: normalized, stopAtAncestor: stopAtAncestor)
                let displayPath = abbreviate(normalized, homePath: homePath)
                let inheritedDisplay = inheritedAncestor.map { abbreviate($0, homePath: homePath) }
                let command: String? = (status == .notExcluded)
                    ? Self.recommendedCommand(for: normalized, homePath: homePath)
                    : nil

                let item = TimeMachineAuditItem(
                    appID: app.id,
                    appName: app.name,
                    path: displayPath,
                    category: location.category,
                    allocatedBytes: location.allocatedBytes,
                    logicalBytes: location.bytes,
                    status: status,
                    inheritedFromPath: inheritedDisplay,
                    recommendedCommand: command
                )
                items.append(item)

                if status == .notExcluded {
                    exposedCount += 1
                    exposedBytes = TimeMachineAuditReport.safeAdd(exposedBytes, location.allocatedBytes)
                } else if status.isExcluded {
                    excludedCount += 1
                    excludedBytes = TimeMachineAuditReport.safeAdd(excludedBytes, location.allocatedBytes)
                }
            }
        }

        items.sort { lhs, rhs in
            let lhsRank = sortRank(lhs.status)
            let rhsRank = sortRank(rhs.status)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
            return lhs.path < rhs.path
        }

        return TimeMachineAuditReport(
            minimumAllocatedBytes: minimumAllocatedBytes,
            exposedAllocatedBytes: exposedBytes,
            excludedAllocatedBytes: excludedBytes,
            exposedLocationCount: exposedCount,
            excludedLocationCount: excludedCount,
            protectedSessionLocationCount: protectedSessionCount,
            items: items
        )
    }

    public func inspectExclusion(
        at rawPath: String,
        stopAtAncestor: String? = nil
    ) -> (status: TimeMachineExclusionStatus, inheritedFrom: String?) {
        let path = normalizedPath(rawPath)
        guard path.hasPrefix("/") else { return (.unreadable, nil) }

        // Strict lstat check: symlinks are never followed.
        var info = stat()
        guard lstat(path, &info) == 0 else { return (.unreadable, nil) }
        let fileType = info.st_mode & S_IFMT
        guard fileType == S_IFDIR || fileType == S_IFREG else {
            return (.unreadable, nil)
        }

        if hasExcludeXattr(at: path) {
            return (.excludedDirect, nil)
        }

        let normalizedStopAncestor = stopAtAncestor.map(normalizedPath)
        if let stop = normalizedStopAncestor, path == stop {
            return (.notExcluded, nil)
        }

        var current = parentDirectory(of: path)
        var depth = 0
        while let ancestor = current, depth < Self.maxAncestorDepth {
            if let stop = normalizedStopAncestor,
               ancestor != stop,
               !ancestor.hasPrefix(stop + "/") {
                break
            }
            if hasExcludeXattr(at: ancestor) {
                return (.excludedInherited, ancestor)
            }
            if ancestor == "/" { break }
            if let stop = normalizedStopAncestor, ancestor == stop { break }
            current = parentDirectory(of: ancestor)
            depth += 1
        }

        return (.notExcluded, nil)
    }

    public static func recommendedCommand(for path: String, homePath: String) -> String {
        let normalizedHome = homePath.hasSuffix("/") && homePath.count > 1
            ? String(homePath.dropLast())
            : homePath
        if path.hasPrefix(normalizedHome + "/") {
            let relative = String(path.dropFirst(normalizedHome.count + 1))
            let escaped = escapeDoubleQuoted(relative)
            return "tmutil addexclusion \"$HOME/\(escaped)\""
        }
        let singleEscaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "tmutil addexclusion '\(singleEscaped)'"
    }

    private func hasExcludeXattr(at path: String) -> Bool {
        let size = getxattr(path, TimeMachineAuditReport.excludeAttributeName, nil, 0, 0, XATTR_NOFOLLOW)
        return size >= 0
    }

    private func parentDirectory(of path: String) -> String? {
        guard path != "/", path.hasPrefix("/") else { return nil }
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
        let normalized = normalizedPath(parent)
        return normalized == path ? nil : normalized
    }

    private func normalizedPath(_ raw: String) -> String {
        var result = URL(fileURLWithPath: raw).standardizedFileURL.path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private func abbreviate(_ path: String, homePath: String) -> String {
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") {
            return "~/" + String(path.dropFirst(homePath.count + 1))
        }
        return DemoStorageReport.abbreviatePath(path)
    }

    private static func escapeDoubleQuoted(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "`", with: "\\`")
    }

    private func sortRank(_ status: TimeMachineExclusionStatus) -> Int {
        switch status {
        case .notExcluded: return 0
        case .excludedDirect: return 1
        case .excludedInherited: return 2
        case .unreadable: return 3
        }
    }
}
