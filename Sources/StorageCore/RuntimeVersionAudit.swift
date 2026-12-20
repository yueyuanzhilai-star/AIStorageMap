import Darwin
import Foundation

/// Source container for read-only AI CLI / desktop runtime version & staging audits.
public enum RuntimeVersionSource: String, Codable, CaseIterable, Sendable {
    case claudeCLI = "claude_cli"
    case claudeRemoteCLI = "claude_remote_cli"
    case codexComputerUse = "codex_computer_use"
    case codexRuntimes = "codex_runtimes"

    public var displayName: String {
        switch self {
        case .claudeCLI: return "Claude Code CLI"
        case .claudeRemoteCLI: return "Claude Desktop Remote CLI"
        case .codexComputerUse: return "Codex Computer Use Helper"
        case .codexRuntimes: return "Codex Runtime Staging"
        }
    }
}

/// Read-only lifecycle classification for each discovered version or staging artifact.
public enum RuntimeVersionStatus: String, Codable, Equatable, Sendable {
    /// Actively referenced by symlink (e.g. `~/.local/bin/claude`).
    case activeSymlink = "active_symlink"
    /// Currently executed by one or more live processes (`proc_pidpath`).
    case inUse = "in_use"
    /// Most recently modified version kept as the current/fallback copy.
    case latestVersion = "latest_version"
    /// Modified within the recent protection window (default 24h) — may be an active install or rollback copy.
    case recentStaging = "recent_staging"
    /// Older unreferenced CLI binary version left behind by auto-updates.
    case staleVersion = "stale_version"
    /// Older inactive helper/runtime staging directory (e.g. `~/.codex/computer-use/.refresh-*`).
    case stagingLeftover = "staging_leftover"

    public var isProtected: Bool {
        switch self {
        case .activeSymlink, .inUse, .latestVersion, .recentStaging:
            return true
        case .staleVersion, .stagingLeftover:
            return false
        }
    }
}

public struct RuntimeVersionItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let source: RuntimeVersionSource
    public let name: String
    public let path: String
    public let status: RuntimeVersionStatus
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let ageHours: Int
    public let activeProcessCount: Int
    public let isProtected: Bool
    /// Strictly non-destructive inspection command (`ls -ldh`), or `nil` when protected or anonymized.
    public let inspectCommand: String?

    public init(
        id: String,
        source: RuntimeVersionSource,
        name: String,
        path: String,
        status: RuntimeVersionStatus,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        ageHours: Int,
        activeProcessCount: Int,
        isProtected: Bool,
        inspectCommand: String?
    ) {
        self.id = id
        self.source = source
        self.name = name
        self.path = path
        self.status = status
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.ageHours = ageHours
        self.activeProcessCount = activeProcessCount
        self.isProtected = isProtected
        self.inspectCommand = inspectCommand
    }
}

public struct RuntimeVersionAuditReport: Codable, Equatable, Sendable {
    public static let defaultStagingGraceHours = 24
    public static let accountingContract =
        "100% read-only POSIX & Darwin libproc runtime/version audit (O_NOFOLLOW, zero subprocesses). Active symlink targets, running binaries (proc_pidpath), newest versions, and <24h staging directories are strictly protected. Never deletes files or emits rm -rf (freedBytes is always 0)."

    public let totalCount: Int
    public let totalAllocatedBytes: Int64
    public let totalLogicalBytes: Int64
    public let protectedCount: Int
    public let protectedAllocatedBytes: Int64
    public let staleVersionCount: Int
    public let staleVersionAllocatedBytes: Int64
    public let stagingLeftoverCount: Int
    public let stagingLeftoverAllocatedBytes: Int64
    public let inUseCount: Int
    public let stagingGraceHours: Int
    public let freedBytes: Int64
    public let accountingContract: String
    public let items: [RuntimeVersionItem]

    public var reviewableCount: Int {
        staleVersionCount + stagingLeftoverCount
    }

    public var reviewableAllocatedBytes: Int64 {
        let (sum, overflow) = staleVersionAllocatedBytes.addingReportingOverflow(stagingLeftoverAllocatedBytes)
        return overflow ? Int64.max : sum
    }

    public var reviewableItems: [RuntimeVersionItem] {
        items.filter { !$0.isProtected }
    }

    public var protectedItems: [RuntimeVersionItem] {
        items.filter(\.isProtected)
    }

    /// Combined non-destructive inspection script (`ls -ldh`) for reviewable items, or `nil` when none exist or report is anonymized.
    public var recommendedInspectScript: String? {
        var seen = Set<String>()
        var commands: [String] = []
        for item in reviewableItems {
            guard let command = item.inspectCommand, !command.isEmpty else { continue }
            if seen.insert(command).inserted {
                commands.append(command)
            }
        }
        return commands.isEmpty ? nil : commands.joined(separator: "\n")
    }

    /// Compact, read-only Markdown summary formatted for pasting into coding agents (e.g. Claude Code, Codex, Cursor).
    public var agentMarkdownSummary: String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        func fmt(_ bytes: Int64) -> String { formatter.string(fromByteCount: bytes) }

        var lines: [String] = []
        lines.append("## AI Runtime & Auto-Updater Version Audit (Read-Only · 0 B Freed)")
        lines.append("")
        lines.append("- **Total detected**: \(totalCount) items (\(fmt(totalAllocatedBytes)) allocated)")
        lines.append("- **Reviewable leftovers**: \(reviewableCount) items (\(fmt(reviewableAllocatedBytes)) — \(stagingLeftoverCount) staging leftovers, \(staleVersionCount) stale CLI versions)")
        lines.append("- **Protected**: \(protectedCount) items (\(fmt(protectedAllocatedBytes)), \(inUseCount) in use · grace window \(stagingGraceHours)h)")
        lines.append("")
        lines.append("| Source | Name | Status | Protected | Age | Allocated | Path |")
        lines.append("| --- | --- | --- | --- | --- | ---: | --- |")
        for item in items {
            let age = item.ageHours >= 48 ? "\(item.ageHours / 24)d" : "\(item.ageHours)h"
            let safePath = item.path.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| \(item.source.displayName) | \(item.name) | \(item.status.rawValue) | \(item.isProtected ? "Yes" : "No") | \(age) | \(fmt(item.allocatedBytes)) | `\(safePath)` |")
        }
        if let script = recommendedInspectScript {
            lines.append("")
            lines.append("### Non-Destructive Inspection Commands")
            lines.append("```sh")
            lines.append(script)
            lines.append("```")
        }
        lines.append("")
        lines.append("> \(accountingContract)")
        return lines.joined(separator: "\n")
    }

    public init(
        totalCount: Int,
        totalAllocatedBytes: Int64,
        totalLogicalBytes: Int64,
        protectedCount: Int,
        protectedAllocatedBytes: Int64,
        staleVersionCount: Int,
        staleVersionAllocatedBytes: Int64,
        stagingLeftoverCount: Int,
        stagingLeftoverAllocatedBytes: Int64,
        inUseCount: Int,
        stagingGraceHours: Int = RuntimeVersionAuditReport.defaultStagingGraceHours,
        freedBytes: Int64 = 0,
        accountingContract: String = RuntimeVersionAuditReport.accountingContract,
        items: [RuntimeVersionItem]
    ) {
        self.totalCount = totalCount
        self.totalAllocatedBytes = totalAllocatedBytes
        self.totalLogicalBytes = totalLogicalBytes
        self.protectedCount = protectedCount
        self.protectedAllocatedBytes = protectedAllocatedBytes
        self.staleVersionCount = staleVersionCount
        self.staleVersionAllocatedBytes = staleVersionAllocatedBytes
        self.stagingLeftoverCount = stagingLeftoverCount
        self.stagingLeftoverAllocatedBytes = stagingLeftoverAllocatedBytes
        self.inUseCount = inUseCount
        self.stagingGraceHours = stagingGraceHours
        self.freedBytes = freedBytes
        self.accountingContract = accountingContract
        self.items = items
    }

    public func anonymized() -> RuntimeVersionAuditReport {
        let masked = items.enumerated().map { index, item in
            RuntimeVersionItem(
                id: "runtime-\(index + 1)",
                source: item.source,
                name: "version-\(index + 1)",
                path: "~/…/runtime-\(index + 1)",
                status: item.status,
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                ageHours: item.ageHours,
                activeProcessCount: item.activeProcessCount,
                isProtected: item.isProtected,
                inspectCommand: nil
            )
        }
        return RuntimeVersionAuditReport(
            totalCount: totalCount,
            totalAllocatedBytes: totalAllocatedBytes,
            totalLogicalBytes: totalLogicalBytes,
            protectedCount: protectedCount,
            protectedAllocatedBytes: protectedAllocatedBytes,
            staleVersionCount: staleVersionCount,
            staleVersionAllocatedBytes: staleVersionAllocatedBytes,
            stagingLeftoverCount: stagingLeftoverCount,
            stagingLeftoverAllocatedBytes: stagingLeftoverAllocatedBytes,
            inUseCount: inUseCount,
            stagingGraceHours: stagingGraceHours,
            freedBytes: 0,
            accountingContract: accountingContract,
            items: masked
        )
    }

    public static func demo() -> RuntimeVersionAuditReport {
        let items: [RuntimeVersionItem] = [
            RuntimeVersionItem(
                id: "codex_computer_use:.refresh-261105-01",
                source: .codexComputerUse,
                name: ".refresh-261105-01",
                path: "~/.codex/computer-use/.refresh-261105-01",
                status: .stagingLeftover,
                allocatedBytes: 1_420_000_000,
                logicalBytes: 1_432_000_000,
                ageHours: 240,
                activeProcessCount: 0,
                isProtected: false,
                inspectCommand: "ls -ldh \"$HOME/.codex/computer-use/.refresh-261105-01\""
            ),
            RuntimeVersionItem(
                id: "codex_computer_use:.refresh-261119-live",
                source: .codexComputerUse,
                name: ".refresh-261119-live",
                path: "~/.codex/computer-use/.refresh-261119-live",
                status: .recentStaging,
                allocatedBytes: 148_000_000,
                logicalBytes: 150_000_000,
                ageHours: 6,
                activeProcessCount: 0,
                isProtected: true,
                inspectCommand: nil
            ),
            RuntimeVersionItem(
                id: "claude_cli:2.1.104",
                source: .claudeCLI,
                name: "2.1.104",
                path: "~/.local/share/claude/versions/2.1.104",
                status: .staleVersion,
                allocatedBytes: 282_000_000,
                logicalBytes: 282_000_000,
                ageHours: 432,
                activeProcessCount: 0,
                isProtected: false,
                inspectCommand: "ls -ldh \"$HOME/.local/share/claude/versions/2.1.104\""
            ),
            RuntimeVersionItem(
                id: "claude_cli:2.1.108",
                source: .claudeCLI,
                name: "2.1.108",
                path: "~/.local/share/claude/versions/2.1.108",
                status: .inUse,
                allocatedBytes: 286_000_000,
                logicalBytes: 286_000_000,
                ageHours: 120,
                activeProcessCount: 1,
                isProtected: true,
                inspectCommand: nil
            ),
            RuntimeVersionItem(
                id: "claude_cli:2.1.112",
                source: .claudeCLI,
                name: "2.1.112",
                path: "~/.local/share/claude/versions/2.1.112",
                status: .activeSymlink,
                allocatedBytes: 290_000_000,
                logicalBytes: 290_000_000,
                ageHours: 12,
                activeProcessCount: 1,
                isProtected: true,
                inspectCommand: nil
            )
        ]
        let totalAllocated = items.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let totalLogical = items.reduce(Int64(0)) { $0 + $1.logicalBytes }
        let protectedItems = items.filter(\.isProtected)
        let staleItems = items.filter { $0.status == .staleVersion }
        let stagingItems = items.filter { $0.status == .stagingLeftover }
        return RuntimeVersionAuditReport(
            totalCount: items.count,
            totalAllocatedBytes: totalAllocated,
            totalLogicalBytes: totalLogical,
            protectedCount: protectedItems.count,
            protectedAllocatedBytes: protectedItems.reduce(0) { $0 + $1.allocatedBytes },
            staleVersionCount: staleItems.count,
            staleVersionAllocatedBytes: staleItems.reduce(0) { $0 + $1.allocatedBytes },
            stagingLeftoverCount: stagingItems.count,
            stagingLeftoverAllocatedBytes: stagingItems.reduce(0) { $0 + $1.allocatedBytes },
            inUseCount: items.filter { $0.activeProcessCount > 0 }.count,
            stagingGraceHours: defaultStagingGraceHours,
            freedBytes: 0,
            items: items
        )
    }
}

/// Zero-dependency, 100% read-only POSIX & Darwin `libproc` auditor for accumulated AI CLI
/// auto-updater binaries (`~/.local/share/claude/versions`, `~/.claude/remote/ccd-cli`) and
/// Codex helper/runtime staging leftovers (`~/.codex/computer-use/.refresh-*`, `~/.cache/codex-runtimes`).
public struct RuntimeVersionAuditor: Sendable {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let maxTraversalDepth = 32
    private static let maxEntriesPerRoot = 512

    public init() {}

    public func audit(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date(),
        stagingGraceHours: Int = RuntimeVersionAuditReport.defaultStagingGraceHours,
        environment: [String: String]? = nil,
        activeProcessExecutablePaths: [String]? = nil
    ) -> RuntimeVersionAuditReport {
        let resolvedHome = canonicalPath(homeDirectory.path)
        let homeURL = URL(fileURLWithPath: resolvedHome, isDirectory: true)
        let currentHome = canonicalPath(FileManager.default.homeDirectoryForCurrentUser.path)
        let effectiveEnv = environment ?? (resolvedHome == currentHome ? ProcessInfo.processInfo.environment : [:])
        let envResolver = EnvironmentPathResolver(environment: effectiveEnv, home: homeURL)

        let rawProcessPaths = activeProcessExecutablePaths ?? Self.collectLiveProcessExecutablePaths()
        let normalizedProcessPaths = rawProcessPaths.map(canonicalPath)
        let nowSeconds = Int64(now.timeIntervalSince1970)
        let graceSeconds = Int64(max(1, stagingGraceHours)) * 3600

        var items: [RuntimeVersionItem] = []

        // 1. Claude Code CLI auto-updater versions (~/.local/share/claude/versions/*)
        let activeClaudeBinary = resolveClaudeActiveBinaryPath(homeURL: homeURL)
        let claudeVersionsDir = homeURL.appendingPathComponent(".local/share/claude/versions", isDirectory: true)
        items.append(contentsOf: auditVersionDirectory(
            directory: claudeVersionsDir,
            source: .claudeCLI,
            activeSymlinkPath: activeClaudeBinary,
            homePath: resolvedHome,
            nowSeconds: nowSeconds,
            processPaths: normalizedProcessPaths
        ))

        // 2. Claude Desktop SSH/remote managed CLI versions (~/.claude/remote/ccd-cli/*)
        let claudeRemoteDir = homeURL.appendingPathComponent(".claude/remote/ccd-cli", isDirectory: true)
        items.append(contentsOf: auditVersionDirectory(
            directory: claudeRemoteDir,
            source: .claudeRemoteCLI,
            activeSymlinkPath: nil,
            homePath: resolvedHome,
            nowSeconds: nowSeconds,
            processPaths: normalizedProcessPaths
        ))

        // 3. Codex Computer Use helper staging (~/.codex/computer-use/.refresh-* + $CODEX_HOME)
        var computerUseDirs: [URL] = [homeURL.appendingPathComponent(".codex/computer-use", isDirectory: true)]
        if let codexHome = envResolver.codexHomeURL() {
            let customCU = codexHome.appendingPathComponent("computer-use", isDirectory: true)
            if canonicalPath(customCU.path) != canonicalPath(computerUseDirs[0].path) {
                computerUseDirs.append(customCU)
            }
        }
        for cuDir in computerUseDirs {
            items.append(contentsOf: auditStagingDirectory(
                directory: cuDir,
                source: .codexComputerUse,
                requiredPrefix: ".refresh-",
                homePath: resolvedHome,
                nowSeconds: nowSeconds,
                graceSeconds: graceSeconds,
                processPaths: normalizedProcessPaths
            ))
        }

        // 4. Codex primary-runtime installer staging (~/.cache/codex-runtimes/*)
        let codexRuntimesDir = homeURL.appendingPathComponent(".cache/codex-runtimes", isDirectory: true)
        items.append(contentsOf: auditStagingDirectory(
            directory: codexRuntimesDir,
            source: .codexRuntimes,
            requiredPrefix: nil,
            homePath: resolvedHome,
            nowSeconds: nowSeconds,
            graceSeconds: graceSeconds,
            processPaths: normalizedProcessPaths
        ))

        items.sort { lhs, rhs in
            if lhs.isProtected != rhs.isProtected { return !lhs.isProtected }
            if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
            return lhs.id < rhs.id
        }

        var totalAllocated: Int64 = 0
        var totalLogical: Int64 = 0
        var protectedCount = 0
        var protectedAllocated: Int64 = 0
        var staleCount = 0
        var staleAllocated: Int64 = 0
        var stagingCount = 0
        var stagingAllocated: Int64 = 0
        var inUseCount = 0

        for item in items {
            totalAllocated = safeAdd(totalAllocated, item.allocatedBytes)
            totalLogical = safeAdd(totalLogical, item.logicalBytes)
            if item.isProtected {
                protectedCount += 1
                protectedAllocated = safeAdd(protectedAllocated, item.allocatedBytes)
            }
            if item.status == .staleVersion {
                staleCount += 1
                staleAllocated = safeAdd(staleAllocated, item.allocatedBytes)
            } else if item.status == .stagingLeftover {
                stagingCount += 1
                stagingAllocated = safeAdd(stagingAllocated, item.allocatedBytes)
            }
            if item.activeProcessCount > 0 {
                inUseCount += 1
            }
        }

        return RuntimeVersionAuditReport(
            totalCount: items.count,
            totalAllocatedBytes: totalAllocated,
            totalLogicalBytes: totalLogical,
            protectedCount: protectedCount,
            protectedAllocatedBytes: protectedAllocated,
            staleVersionCount: staleCount,
            staleVersionAllocatedBytes: staleAllocated,
            stagingLeftoverCount: stagingCount,
            stagingLeftoverAllocatedBytes: stagingAllocated,
            inUseCount: inUseCount,
            stagingGraceHours: max(1, stagingGraceHours),
            freedBytes: 0,
            items: items
        )
    }

    // MARK: - Directory Auditors

    private struct MeasuredChild {
        let name: String
        let fullPath: String
        let allocatedBytes: Int64
        let logicalBytes: Int64
        let newestMtime: Int64
        let activeProcessCount: Int
    }

    private func auditVersionDirectory(
        directory: URL,
        source: RuntimeVersionSource,
        activeSymlinkPath: String?,
        homePath: String,
        nowSeconds: Int64,
        processPaths: [String]
    ) -> [RuntimeVersionItem] {
        let children = enumerateChildren(in: directory, requiredPrefix: nil, processPaths: processPaths)
        guard !children.isEmpty else { return [] }

        let newestMtime = children.map(\.newestMtime).max() ?? 0
        let newestName = children.max { lhs, rhs in
            if lhs.newestMtime != rhs.newestMtime { return lhs.newestMtime < rhs.newestMtime }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }?.name

        return children.map { child in
            let isSymlinkActive = activeSymlinkPath.map { canonicalPath($0) == child.fullPath } ?? false
            let isInUse = child.activeProcessCount > 0
            let isNewest = (child.name == newestName && child.newestMtime == newestMtime)

            let status: RuntimeVersionStatus
            if isSymlinkActive {
                status = .activeSymlink
            } else if isInUse {
                status = .inUse
            } else if isNewest {
                status = .latestVersion
            } else {
                status = .staleVersion
            }

            let ageHours = max(0, Int((nowSeconds - child.newestMtime) / 3600))
            let displayPath = abbreviatePath(child.fullPath, homePath: homePath)
            let inspectCmd = status.isProtected ? nil : safeInspectCommand(for: child.fullPath, homePath: homePath)

            return RuntimeVersionItem(
                id: "\(source.rawValue):\(child.name)",
                source: source,
                name: child.name,
                path: displayPath,
                status: status,
                allocatedBytes: child.allocatedBytes,
                logicalBytes: child.logicalBytes,
                ageHours: ageHours,
                activeProcessCount: child.activeProcessCount,
                isProtected: status.isProtected,
                inspectCommand: inspectCmd
            )
        }
    }

    private func auditStagingDirectory(
        directory: URL,
        source: RuntimeVersionSource,
        requiredPrefix: String?,
        homePath: String,
        nowSeconds: Int64,
        graceSeconds: Int64,
        processPaths: [String]
    ) -> [RuntimeVersionItem] {
        let children = enumerateChildren(in: directory, requiredPrefix: requiredPrefix, processPaths: processPaths)
        guard !children.isEmpty else { return [] }

        return children.map { child in
            let isInUse = child.activeProcessCount > 0
            let ageSeconds = max(0, nowSeconds - child.newestMtime)
            let isRecent = ageSeconds < graceSeconds

            let status: RuntimeVersionStatus
            if isInUse {
                status = .inUse
            } else if isRecent {
                status = .recentStaging
            } else {
                status = .stagingLeftover
            }

            let ageHours = max(0, Int(ageSeconds / 3600))
            let displayPath = abbreviatePath(child.fullPath, homePath: homePath)
            let inspectCmd = status.isProtected ? nil : safeInspectCommand(for: child.fullPath, homePath: homePath)

            return RuntimeVersionItem(
                id: "\(source.rawValue):\(child.name)",
                source: source,
                name: child.name,
                path: displayPath,
                status: status,
                allocatedBytes: child.allocatedBytes,
                logicalBytes: child.logicalBytes,
                ageHours: ageHours,
                activeProcessCount: child.activeProcessCount,
                isProtected: status.isProtected,
                inspectCommand: inspectCmd
            )
        }
    }

    private func enumerateChildren(
        in directory: URL,
        requiredPrefix: String?,
        processPaths: [String]
    ) -> [MeasuredChild] {
        let dirPath = canonicalPath(directory.path)
        var rootStat = stat()
        guard lstat(dirPath, &rootStat) == 0,
              (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            return []
        }

        let fd = open(dirPath, Self.directoryFlags)
        guard fd >= 0 else { return [] }
        guard let dir = fdopendir(fd) else {
            _ = close(fd)
            return []
        }
        defer { _ = closedir(dir) }

        var results: [MeasuredChild] = []
        var seenInodes = Set<InodeKey>()

        while results.count < Self.maxEntriesPerRoot, let entry = readdir(dir) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }
            if let requiredPrefix {
                guard name.hasPrefix(requiredPrefix) else { continue }
            } else if name == ".DS_Store" {
                continue
            }

            var childStat = stat()
            guard fstatat(fd, name, &childStat, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let fileType = childStat.st_mode & S_IFMT
            guard fileType == S_IFREG || fileType == S_IFDIR else { continue }

            let childPath = dirPath + "/" + name
            var allocated: Int64 = 0
            var logical: Int64 = 0
            var newestMtime = Int64(childStat.st_mtimespec.tv_sec)

            if fileType == S_IFREG {
                let key = InodeKey(device: childStat.st_dev, inode: childStat.st_ino)
                if seenInodes.insert(key).inserted {
                    allocated = max(0, Int64(childStat.st_blocks) * 512)
                    logical = max(0, Int64(childStat.st_size))
                }
            } else {
                var childSeen = Set<InodeKey>()
                let measured = measureDirectory(path: childPath, depth: 0, seen: &childSeen)
                allocated = measured.allocated
                logical = measured.logical
                newestMtime = max(newestMtime, measured.newestMtime)
            }

            let activeProcs = countActiveProcesses(matching: childPath, processPaths: processPaths)
            results.append(MeasuredChild(
                name: name,
                fullPath: childPath,
                allocatedBytes: allocated,
                logicalBytes: logical,
                newestMtime: newestMtime,
                activeProcessCount: activeProcs
            ))
        }

        return results
    }

    private struct InodeKey: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private func measureDirectory(
        path: String,
        depth: Int,
        seen: inout Set<InodeKey>
    ) -> (allocated: Int64, logical: Int64, newestMtime: Int64) {
        guard depth <= Self.maxTraversalDepth else { return (0, 0, 0) }
        let fd = open(path, Self.directoryFlags)
        guard fd >= 0 else { return (0, 0, 0) }
        guard let dir = fdopendir(fd) else {
            _ = close(fd)
            return (0, 0, 0)
        }
        defer { _ = closedir(dir) }

        var allocated: Int64 = 0
        var logical: Int64 = 0
        var newestMtime: Int64 = 0

        while let entry = readdir(dir) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let mtime = Int64(info.st_mtimespec.tv_sec)
            if mtime > newestMtime { newestMtime = mtime }

            let kind = info.st_mode & S_IFMT
            if kind == S_IFREG {
                let key = InodeKey(device: info.st_dev, inode: info.st_ino)
                if seen.insert(key).inserted {
                    allocated = safeAdd(allocated, max(0, Int64(info.st_blocks) * 512))
                    logical = safeAdd(logical, max(0, Int64(info.st_size)))
                }
            } else if kind == S_IFDIR {
                let sub = measureDirectory(path: path + "/" + name, depth: depth + 1, seen: &seen)
                allocated = safeAdd(allocated, sub.allocated)
                logical = safeAdd(logical, sub.logical)
                if sub.newestMtime > newestMtime { newestMtime = sub.newestMtime }
            }
        }

        return (allocated, logical, newestMtime)
    }

    // MARK: - Symlink & Live Process Helpers

    private func resolveClaudeActiveBinaryPath(homeURL: URL) -> String? {
        let linkURL = homeURL.appendingPathComponent(".local/bin/claude", isDirectory: false)
        var info = stat()
        guard lstat(linkURL.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFLNK else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let count = readlink(linkURL.path, &buffer, buffer.count - 1)
        guard count > 0 else { return nil }
        buffer[count] = 0
        let rawTarget = String(cString: buffer)
        if rawTarget.hasPrefix("/") {
            return canonicalPath(rawTarget)
        }
        let parent = linkURL.deletingLastPathComponent()
        let resolved = parent.appendingPathComponent(rawTarget).standardized.path
        return canonicalPath(resolved)
    }

    private func countActiveProcesses(matching targetPath: String, processPaths: [String]) -> Int {
        let prefix = targetPath.hasSuffix("/") ? targetPath : targetPath + "/"
        var count = 0
        for procPath in processPaths {
            if procPath == targetPath || procPath.hasPrefix(prefix) {
                count += 1
            }
        }
        return count
    }

    /// Pure-Darwin `libproc` executable path collector (`proc_listallpids` + `proc_pidpath`).
    /// Zero subprocesses, 100% read-only.
    public static func collectLiveProcessExecutablePaths() -> [String] {
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimatedCount) + 64)
        let bytesWritten = pids.withUnsafeMutableBytes { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        guard bytesWritten > 0 else { return [] }
        let pidCount = Int(bytesWritten) / MemoryLayout<pid_t>.stride

        var paths: [String] = []
        paths.reserveCapacity(min(pidCount, 512))
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))

        for index in 0..<min(pidCount, pids.count) {
            let pid = pids[index]
            guard pid > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            if len > 0 {
                paths.append(String(cString: pathBuffer))
            }
        }
        return paths
    }

    // MARK: - Path & Shell Helpers

    private func canonicalPath(_ path: String) -> String {
        var result = URL(fileURLWithPath: path).standardized.path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        if result.hasPrefix("/var/") { return "/private" + result }
        if result.hasPrefix("/tmp/") { return "/private" + result }
        return result
    }

    private func abbreviatePath(_ fullPath: String, homePath: String) -> String {
        if fullPath == homePath { return "~" }
        let homePrefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if fullPath.hasPrefix(homePrefix) {
            return "~/" + String(fullPath.dropFirst(homePrefix.count))
        }
        return DemoStorageReport.abbreviatePath(fullPath)
    }

    private func safeInspectCommand(for fullPath: String, homePath: String) -> String {
        let homePrefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if fullPath.hasPrefix(homePrefix) {
            let rel = String(fullPath.dropFirst(homePrefix.count))
            let escaped = rel.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "`", with: "\\`")
            return "ls -ldh \"$HOME/\(escaped)\""
        }
        let escaped = fullPath.replacingOccurrences(of: "'", with: "'\\''")
        return "ls -ldh '\(escaped)'"
    }

    private func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
