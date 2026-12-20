import Darwin
import Foundation

public enum WorktreeToolSource: String, Codable, CaseIterable, Sendable {
    case codex = "codex"
    case claudeCode = "claude-code"
    case cursor = "cursor"
    case conductor = "conductor"
    case windsurf = "windsurf"
    case custom = "custom"

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .cursor: return "Cursor"
        case .conductor: return "Conductor"
        case .windsurf: return "Windsurf"
        case .custom: return "Custom"
        }
    }
}

public enum WorktreeStatus: String, Codable, Equatable, Sendable {
    case orphaned = "orphaned"
    case stale = "stale"
    case active = "active"
}

public enum WorktreePushSafety: String, Codable, Equatable, Sendable {
    case pushed = "pushed"
    case unpushed = "unpushed"
    case detachedHead = "detached_head"
    case unknown = "unknown"
}

public struct WorktreeAuditItem: Codable, Equatable, Identifiable, Sendable {
    public let tool: WorktreeToolSource
    public let name: String
    public let path: String
    public let branch: String?
    public let parentRepoName: String?
    public let status: WorktreeStatus
    public let pushSafety: WorktreePushSafety
    public let isLocked: Bool
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let inactiveDays: Int
    public let heavyArtifactDirs: [String]
    public let recommendedCommand: String?

    public var id: String { "\(tool.rawValue)::\(path)" }

    public var isProtectedFromCleanup: Bool {
        isLocked || pushSafety == .unpushed || pushSafety == .detachedHead
    }

    public init(
        tool: WorktreeToolSource,
        name: String,
        path: String,
        branch: String? = nil,
        parentRepoName: String? = nil,
        status: WorktreeStatus,
        pushSafety: WorktreePushSafety = .unknown,
        isLocked: Bool = false,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        inactiveDays: Int,
        heavyArtifactDirs: [String] = [],
        recommendedCommand: String? = nil
    ) {
        self.tool = tool
        self.name = name
        self.path = path
        self.branch = branch
        self.parentRepoName = parentRepoName
        self.status = status
        self.pushSafety = pushSafety
        self.isLocked = isLocked
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.inactiveDays = inactiveDays
        self.heavyArtifactDirs = heavyArtifactDirs
        self.recommendedCommand = recommendedCommand
    }
}

public struct WorktreeAuditReport: Codable, Equatable, Sendable {
    public static let defaultStaleThresholdDays = 30
    public static let defaultAccountingContract =
        "Read-only POSIX metadata audit of AI coding-agent linked git worktrees (~/.codex/worktrees, ~/.claude/worktrees, ~/.cursor/worktrees, ~/conductor/workspaces, ~/.windsurf/worktrees). Inspects .git gitdir pointers, HEAD, refs/remotes, packed-refs, and lock files via O_NOFOLLOW without running git or reading source files; shields unpushed branches, detached HEADs, and locked worktrees from cleanup commands, never emits destructive shell removal commands, and freedBytes is always 0."

    public let accountingContract: String
    public let staleThresholdDays: Int
    public let totalWorktreeCount: Int
    public let orphanedCount: Int
    public let staleCount: Int
    public let activeCount: Int
    public let protectedCount: Int
    public let totalAllocatedBytes: Int64
    public let orphanedAllocatedBytes: Int64
    public let staleAllocatedBytes: Int64
    public let protectedAllocatedBytes: Int64
    public let freedBytes: Int64
    public let items: [WorktreeAuditItem]

    public init(
        accountingContract: String = WorktreeAuditReport.defaultAccountingContract,
        staleThresholdDays: Int = WorktreeAuditReport.defaultStaleThresholdDays,
        totalWorktreeCount: Int,
        orphanedCount: Int,
        staleCount: Int,
        activeCount: Int,
        protectedCount: Int = 0,
        totalAllocatedBytes: Int64,
        orphanedAllocatedBytes: Int64,
        staleAllocatedBytes: Int64,
        protectedAllocatedBytes: Int64 = 0,
        items: [WorktreeAuditItem]
    ) {
        self.accountingContract = accountingContract
        self.staleThresholdDays = staleThresholdDays
        self.totalWorktreeCount = totalWorktreeCount
        self.orphanedCount = orphanedCount
        self.staleCount = staleCount
        self.activeCount = activeCount
        self.protectedCount = protectedCount
        self.totalAllocatedBytes = totalAllocatedBytes
        self.orphanedAllocatedBytes = orphanedAllocatedBytes
        self.staleAllocatedBytes = staleAllocatedBytes
        self.protectedAllocatedBytes = protectedAllocatedBytes
        self.freedBytes = 0
        self.items = items
    }

    public var actionableItems: [WorktreeAuditItem] {
        items.filter { $0.recommendedCommand != nil }
    }

    public var recommendedCommandsScript: String? {
        let commands = items.compactMap(\.recommendedCommand)
        return commands.isEmpty ? nil : commands.joined(separator: "\n")
    }

    public func anonymized() -> WorktreeAuditReport {
        let masked = items.enumerated().map { index, item in
            WorktreeAuditItem(
                tool: item.tool,
                name: "worktree-\(index + 1)",
                path: "~/…/worktree-\(index + 1)",
                branch: item.branch == nil ? nil : "branch-\(index + 1)",
                parentRepoName: item.parentRepoName == nil ? nil : "repo-\(index + 1)",
                status: item.status,
                pushSafety: item.pushSafety,
                isLocked: item.isLocked,
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                inactiveDays: item.inactiveDays,
                heavyArtifactDirs: item.heavyArtifactDirs,
                recommendedCommand: nil
            )
        }
        return WorktreeAuditReport(
            accountingContract: accountingContract,
            staleThresholdDays: staleThresholdDays,
            totalWorktreeCount: totalWorktreeCount,
            orphanedCount: orphanedCount,
            staleCount: staleCount,
            activeCount: activeCount,
            protectedCount: protectedCount,
            totalAllocatedBytes: totalAllocatedBytes,
            orphanedAllocatedBytes: orphanedAllocatedBytes,
            staleAllocatedBytes: staleAllocatedBytes,
            protectedAllocatedBytes: protectedAllocatedBytes,
            items: masked
        )
    }

    /// Deterministic sanitized fixture with zero disk I/O for CI, docs, and agent pipeline tests.
    public static func demo() -> WorktreeAuditReport {
        let mib: Int64 = 1024 * 1024
        let gib: Int64 = 1024 * mib

        let items: [WorktreeAuditItem] = [
            WorktreeAuditItem(
                tool: .codex,
                name: "feat-billing-v2",
                path: "~/.codex/worktrees/feat-billing-v2",
                branch: "codex/feat-billing-v2",
                parentRepoName: "demo-web-app",
                status: .orphaned,
                pushSafety: .unknown,
                isLocked: false,
                allocatedBytes: 3 * gib + 420 * mib,
                logicalBytes: 3 * gib + 450 * mib,
                inactiveDays: 47,
                heavyArtifactDirs: ["node_modules", ".next"],
                recommendedCommand: #"git worktree prune --dry-run && ls -la "$HOME/.codex/worktrees/feat-billing-v2""#
            ),
            WorktreeAuditItem(
                tool: .claudeCode,
                name: "refactor-auth-middleware",
                path: "~/.claude/worktrees/refactor-auth-middleware",
                branch: "claude/refactor-auth-middleware",
                parentRepoName: "demo-api-service",
                status: .stale,
                pushSafety: .pushed,
                isLocked: false,
                allocatedBytes: 2 * gib + 640 * mib,
                logicalBytes: 2 * gib + 680 * mib,
                inactiveDays: 38,
                heavyArtifactDirs: ["node_modules", ".venv"],
                recommendedCommand: #"git worktree remove "$HOME/.claude/worktrees/refactor-auth-middleware""#
            ),
            WorktreeAuditItem(
                tool: .cursor,
                name: "swift-treemap-experiment",
                path: "~/.cursor/worktrees/swift-treemap-experiment",
                branch: "cursor/swift-treemap-experiment",
                parentRepoName: "demo-desktop-app",
                status: .stale,
                pushSafety: .unpushed,
                isLocked: false,
                allocatedBytes: 1 * gib + 890 * mib,
                logicalBytes: 1 * gib + 920 * mib,
                inactiveDays: 34,
                heavyArtifactDirs: [".build"],
                recommendedCommand: nil
            ),
            WorktreeAuditItem(
                tool: .conductor,
                name: "docs-localization-sync",
                path: "~/conductor/workspaces/docs-localization-sync",
                branch: "conductor/docs-localization-sync",
                parentRepoName: "demo-web-app",
                status: .active,
                pushSafety: .pushed,
                isLocked: false,
                allocatedBytes: 1 * gib + 120 * mib,
                logicalBytes: 1 * gib + 140 * mib,
                inactiveDays: 2,
                heavyArtifactDirs: ["node_modules"],
                recommendedCommand: nil
            )
        ]

        return buildSummary(items: items, staleThresholdDays: defaultStaleThresholdDays)
    }

    static func buildSummary(items: [WorktreeAuditItem], staleThresholdDays: Int) -> WorktreeAuditReport {
        var orphanedCount = 0
        var staleCount = 0
        var activeCount = 0
        var protectedCount = 0
        var totalAllocated: Int64 = 0
        var orphanedAllocated: Int64 = 0
        var staleAllocated: Int64 = 0
        var protectedAllocated: Int64 = 0

        for item in items {
            totalAllocated = safeAdd(totalAllocated, item.allocatedBytes)
            if item.isProtectedFromCleanup {
                protectedCount += 1
                protectedAllocated = safeAdd(protectedAllocated, item.allocatedBytes)
            }
            switch item.status {
            case .orphaned:
                orphanedCount += 1
                orphanedAllocated = safeAdd(orphanedAllocated, item.allocatedBytes)
            case .stale:
                staleCount += 1
                staleAllocated = safeAdd(staleAllocated, item.allocatedBytes)
            case .active:
                activeCount += 1
            }
        }

        return WorktreeAuditReport(
            staleThresholdDays: staleThresholdDays,
            totalWorktreeCount: items.count,
            orphanedCount: orphanedCount,
            staleCount: staleCount,
            activeCount: activeCount,
            protectedCount: protectedCount,
            totalAllocatedBytes: totalAllocated,
            orphanedAllocatedBytes: orphanedAllocated,
            staleAllocatedBytes: staleAllocated,
            protectedAllocatedBytes: protectedAllocated,
            items: items
        )
    }

    static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

/// Zero-dependency, 100% read-only POSIX auditor for AI coding-agent linked git worktrees.
/// Never executes `git`, never follows symlinks (`O_NOFOLLOW` / `AT_SYMLINK_NOFOLLOW`),
/// never reads source code or credential files, never emits `rm -rf`, shields unpushed branches,
/// detached HEADs, and locked worktrees from cleanup commands, and never modifies disk state.
public struct WorktreeAuditor: Sendable {
    public struct SearchRoot: Sendable {
        public let tool: WorktreeToolSource
        public let relativePath: String

        public init(tool: WorktreeToolSource, relativePath: String) {
            self.tool = tool
            self.relativePath = relativePath
        }
    }

    public static let defaultRoots: [SearchRoot] = [
        SearchRoot(tool: .codex, relativePath: ".codex/worktrees"),
        SearchRoot(tool: .claudeCode, relativePath: ".claude/worktrees"),
        SearchRoot(tool: .cursor, relativePath: ".cursor/worktrees"),
        SearchRoot(tool: .conductor, relativePath: "conductor/workspaces"),
        SearchRoot(tool: .windsurf, relativePath: ".windsurf/worktrees")
    ]

    private static let heavyArtifactNames: Set<String> = [
        "node_modules", ".build", "target", ".venv", "venv", ".next", "DerivedData", "Pods"
    ]
    private static let maxPointerFileBytes = 4_096
    private static let maxHeadFileBytes = 256
    private static let maxPackedRefsBytes = 2 * 1024 * 1024
    private static let maxScanDepth = 48
    private static let maxRefWalkDepth = 8
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    public init() {}

    public func audit(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        roots: [SearchRoot] = WorktreeAuditor.defaultRoots,
        staleThresholdDays: Int = WorktreeAuditReport.defaultStaleThresholdDays,
        now: Date = Date()
    ) -> WorktreeAuditReport {
        let homePath = normalizedPath(homeDirectory.path)
        let nowSeconds = Int64(now.timeIntervalSince1970)
        var items: [WorktreeAuditItem] = []
        var seenWorktreePaths: Set<String> = []
        var remoteSHACache: [String: Set<String>] = [:]
        var packedRefsCache: [String: [String: String]] = [:]

        for searchRoot in roots {
            let rootURL = homeDirectory.appendingPathComponent(searchRoot.relativePath, isDirectory: true)
            let rootPath = normalizedPath(rootURL.path)
            guard isRealDirectory(at: rootPath) else { continue }

            // Inspect up to 2 levels under each agent worktree container
            // (handles both `<root>/<worktree>` and `<root>/<repo>/<worktree>` layouts).
            discoverWorktrees(
                in: rootPath,
                tool: searchRoot.tool,
                homePath: homePath,
                depthRemaining: 2,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                seenPaths: &seenWorktreePaths,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache,
                into: &items
            )
        }

        items.sort { lhs, rhs in
            let lhsRank = statusRank(lhs.status)
            let rhsRank = statusRank(rhs.status)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
            return lhs.path < rhs.path
        }

        return WorktreeAuditReport.buildSummary(items: items, staleThresholdDays: staleThresholdDays)
    }

    private func discoverWorktrees(
        in directoryPath: String,
        tool: WorktreeToolSource,
        homePath: String,
        depthRemaining: Int,
        staleThresholdDays: Int,
        nowSeconds: Int64,
        seenPaths: inout Set<String>,
        remoteSHACache: inout [String: Set<String>],
        packedRefsCache: inout [String: [String: String]],
        into items: inout [WorktreeAuditItem]
    ) {
        guard depthRemaining > 0 else { return }
        for childName in directSubdirectoryNames(in: directoryPath) {
            let childPath = directoryPath + "/" + childName
            guard seenPaths.insert(childPath).inserted else { continue }

            if let item = inspectWorktreeDirectory(
                at: childPath,
                name: childName,
                tool: tool,
                homePath: homePath,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache
            ) {
                items.append(item)
            } else if depthRemaining > 1 {
                discoverWorktrees(
                    in: childPath,
                    tool: tool,
                    homePath: homePath,
                    depthRemaining: depthRemaining - 1,
                    staleThresholdDays: staleThresholdDays,
                    nowSeconds: nowSeconds,
                    seenPaths: &seenPaths,
                    remoteSHACache: &remoteSHACache,
                    packedRefsCache: &packedRefsCache,
                    into: &items
                )
            }
        }
    }

    private func inspectWorktreeDirectory(
        at worktreePath: String,
        name: String,
        tool: WorktreeToolSource,
        homePath: String,
        staleThresholdDays: Int,
        nowSeconds: Int64,
        remoteSHACache: inout [String: Set<String>],
        packedRefsCache: inout [String: [String: String]]
    ) -> WorktreeAuditItem? {
        let dotGitPath = worktreePath + "/.git"
        var dotGitStat = stat()
        guard lstat(dotGitPath, &dotGitStat) == 0,
              (dotGitStat.st_mode & S_IFMT) == S_IFREG else {
            // Only linked git worktrees have a regular `.git` pointer file (`gitdir: ...`).
            return nil
        }

        guard let pointerText = readSmallRegularFile(at: dotGitPath, maxBytes: Self.maxPointerFileBytes),
              let gitDirRaw = parseGitDirPointer(pointerText) else {
            return nil
        }

        let resolvedGitDir: String
        if gitDirRaw.hasPrefix("/") {
            resolvedGitDir = normalizedPath(gitDirRaw)
        } else {
            let combined = URL(fileURLWithPath: worktreePath, isDirectory: true)
                .appendingPathComponent(gitDirRaw)
                .standardized.path
            resolvedGitDir = normalizedPath(combined)
        }

        let gitDirExists = isRealDirectory(at: resolvedGitDir)
        let isLocked = gitDirExists && isRegularFile(at: resolvedGitDir + "/locked")
        let headInfo = gitDirExists ? readHeadInfo(gitDirPath: resolvedGitDir) : nil
        let branch = headInfo?.displayBranch
        let parentRepoName = inferParentRepoName(fromGitDir: resolvedGitDir)

        let pushSafety: WorktreePushSafety
        if gitDirExists, let headInfo, let commonGitDir = resolveCommonGitDir(fromGitDir: resolvedGitDir) {
            let packedRefs = loadPackedRefs(commonGitDir: commonGitDir, cache: &packedRefsCache)
            let remoteSHAs = loadRemoteSHAs(commonGitDir: commonGitDir, packedRefs: packedRefs, cache: &remoteSHACache)
            if let commitSHA = resolveCommitSHA(headInfo: headInfo, commonGitDir: commonGitDir, packedRefs: packedRefs) {
                if remoteSHAs.contains(commitSHA) {
                    pushSafety = .pushed
                } else if headInfo.isDetached {
                    pushSafety = .detachedHead
                } else {
                    pushSafety = .unpushed
                }
            } else {
                pushSafety = headInfo.isDetached ? .detachedHead : .unknown
            }
        } else {
            pushSafety = .unknown
        }

        var seenInodes: Set<WorktreeInode> = []
        var heavyArtifacts: Set<String> = []
        let stats = measureDirectory(
            at: worktreePath,
            depth: 0,
            seenInodes: &seenInodes,
            heavyArtifacts: &heavyArtifacts
        )

        let lastActivitySec = max(stats.latestActivitySeconds, Int64(dotGitStat.st_mtimespec.tv_sec))
        let inactiveDays = max(0, Int((nowSeconds - lastActivitySec) / 86_400))

        let status: WorktreeStatus
        if !gitDirExists {
            status = .orphaned
        } else if inactiveDays >= staleThresholdDays {
            status = .stale
        } else {
            status = .active
        }

        let displayPath = abbreviate(worktreePath, homePath: homePath)
        let command = Self.recommendedCommand(
            for: worktreePath,
            homePath: homePath,
            status: status,
            pushSafety: pushSafety,
            isLocked: isLocked
        )

        return WorktreeAuditItem(
            tool: tool,
            name: name,
            path: displayPath,
            branch: branch,
            parentRepoName: parentRepoName,
            status: status,
            pushSafety: pushSafety,
            isLocked: isLocked,
            allocatedBytes: stats.allocatedBytes,
            logicalBytes: stats.logicalBytes,
            inactiveDays: inactiveDays,
            heavyArtifactDirs: heavyArtifacts.sorted(),
            recommendedCommand: command
        )
    }

    public static func recommendedCommand(
        for path: String,
        homePath: String,
        status: WorktreeStatus,
        pushSafety: WorktreePushSafety = .pushed,
        isLocked: Bool = false
    ) -> String? {
        guard status != .active else { return nil }
        // Never emit removal commands for locked worktrees, unpushed branches, or unpushed detached HEADs.
        guard !isLocked, pushSafety != .unpushed, pushSafety != .detachedHead else { return nil }

        let quoted = shellSafeQuotedPath(path, homePath: homePath)
        switch status {
        case .orphaned:
            // Strictly non-destructive inspection command — never emit `rm -rf`.
            return "git worktree prune --dry-run && ls -la \(quoted)"
        case .stale:
            guard pushSafety == .pushed else { return nil }
            // Strictly omit `--force` so Git itself blocks uncommitted or untracked changes.
            return "git worktree remove \(quoted)"
        case .active:
            return nil
        }
    }

    private struct HeadInfo {
        let displayBranch: String
        let refName: String?
        let directSHA: String?
        let isDetached: Bool
    }

    private func readHeadInfo(gitDirPath: String) -> HeadInfo? {
        let headPath = gitDirPath + "/HEAD"
        guard let raw = readSmallRegularFile(at: headPath, maxBytes: Self.maxHeadFileBytes) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let headsPrefix = "ref: refs/heads/"
        if trimmed.hasPrefix(headsPrefix) {
            let branchName = String(trimmed.dropFirst(headsPrefix.count))
            return HeadInfo(
                displayBranch: branchName,
                refName: "refs/heads/" + branchName,
                directSHA: nil,
                isDetached: false
            )
        }
        let genericRefPrefix = "ref: "
        if trimmed.hasPrefix(genericRefPrefix) {
            let refName = String(trimmed.dropFirst(genericRefPrefix.count))
            return HeadInfo(
                displayBranch: refName,
                refName: refName,
                directSHA: nil,
                isDetached: false
            )
        }
        if isHexSHA(trimmed) {
            return HeadInfo(
                displayBranch: "detached@" + String(trimmed.prefix(7)),
                refName: nil,
                directSHA: trimmed.lowercased(),
                isDetached: true
            )
        }
        return HeadInfo(displayBranch: trimmed, refName: nil, directSHA: nil, isDetached: true)
    }

    private func resolveCommonGitDir(fromGitDir gitDirPath: String) -> String? {
        if let commondirRaw = readSmallRegularFile(at: gitDirPath + "/commondir", maxBytes: Self.maxPointerFileBytes) {
            let trimmed = commondirRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let candidate = trimmed.hasPrefix("/")
                    ? normalizedPath(trimmed)
                    : normalizedPath(URL(fileURLWithPath: gitDirPath, isDirectory: true).appendingPathComponent(trimmed).standardized.path)
                if isRealDirectory(at: candidate) {
                    return candidate
                }
            }
        }
        // Fallback: /path/to/<repo>/.git/worktrees/<name> -> /path/to/<repo>/.git
        if let range = gitDirPath.range(of: "/.git/worktrees/") {
            let common = String(gitDirPath[..<range.lowerBound]) + "/.git"
            if isRealDirectory(at: common) {
                return common
            }
        }
        return nil
    }

    private func resolveCommitSHA(
        headInfo: HeadInfo,
        commonGitDir: String,
        packedRefs: [String: String]
    ) -> String? {
        if let direct = headInfo.directSHA {
            return direct
        }
        guard let refName = headInfo.refName, !refName.contains("..") else { return nil }
        let loosePath = commonGitDir + "/" + refName
        if let raw = readSmallRegularFile(at: loosePath, maxBytes: Self.maxHeadFileBytes) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if isHexSHA(trimmed) {
                return trimmed
            }
        }
        return packedRefs[refName]
    }

    private func loadPackedRefs(
        commonGitDir: String,
        cache: inout [String: [String: String]]
    ) -> [String: String] {
        if let cached = cache[commonGitDir] {
            return cached
        }
        var refs: [String: String] = [:]
        if let content = readSmallRegularFile(at: commonGitDir + "/packed-refs", maxBytes: Self.maxPackedRefsBytes) {
            for line in content.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("^") { continue }
                let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                if parts.count == 2 {
                    let sha = String(parts[0]).lowercased()
                    let refName = String(parts[1])
                    if isHexSHA(sha) {
                        refs[refName] = sha
                    }
                }
            }
        }
        cache[commonGitDir] = refs
        return refs
    }

    private func loadRemoteSHAs(
        commonGitDir: String,
        packedRefs: [String: String],
        cache: inout [String: Set<String>]
    ) -> Set<String> {
        if let cached = cache[commonGitDir] {
            return cached
        }
        var shas: Set<String> = []
        for (refName, sha) in packedRefs where refName.hasPrefix("refs/remotes/") {
            shas.insert(sha)
        }
        let remotesDir = commonGitDir + "/refs/remotes"
        if isRealDirectory(at: remotesDir) {
            collectLooseRefSHAs(in: remotesDir, depth: 0, into: &shas)
        }
        cache[commonGitDir] = shas
        return shas
    }

    private func collectLooseRefSHAs(in directoryPath: String, depth: Int, into shas: inout Set<String>) {
        guard depth <= Self.maxRefWalkDepth else { return }
        let fd = Darwin.open(directoryPath, Self.directoryFlags)
        guard fd >= 0 else { return }
        guard let dir = fdopendir(fd) else {
            _ = Darwin.close(fd)
            return
        }
        defer { _ = closedir(dir) }

        while let entry = readdir(dir) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let kind = info.st_mode & S_IFMT
            let childPath = directoryPath + "/" + name
            if kind == S_IFREG {
                if let raw = readSmallRegularFile(at: childPath, maxBytes: Self.maxHeadFileBytes) {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if isHexSHA(trimmed) {
                        shas.insert(trimmed)
                    }
                }
            } else if kind == S_IFDIR {
                collectLooseRefSHAs(in: childPath, depth: depth + 1, into: &shas)
            }
        }
    }

    private func isHexSHA(_ value: String) -> Bool {
        guard value.count == 40 || value.count == 64 else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 48 && b <= 57) || (b >= 97 && b <= 102) || (b >= 65 && b <= 70)
        }
    }

    private func parseGitDirPointer(_ content: String) -> String? {
        for line in content.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("gitdir:") {
                let value = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private func inferParentRepoName(fromGitDir gitDirPath: String) -> String? {
        // Standard linked worktree gitdir layout: /path/to/<repo>/.git/worktrees/<name>
        let components = gitDirPath.split(separator: "/").map(String.init)
        if let gitIndex = components.lastIndex(of: ".git"), gitIndex > 0 {
            return components[gitIndex - 1]
        }
        return nil
    }

    private struct WorktreeInode: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private struct DirectoryMeasurement {
        var allocatedBytes: Int64 = 0
        var logicalBytes: Int64 = 0
        var latestActivitySeconds: Int64 = 0
    }

    private func measureDirectory(
        at path: String,
        depth: Int,
        seenInodes: inout Set<WorktreeInode>,
        heavyArtifacts: inout Set<String>
    ) -> DirectoryMeasurement {
        guard depth <= Self.maxScanDepth else { return DirectoryMeasurement() }
        let fd = Darwin.open(path, Self.directoryFlags)
        guard fd >= 0 else { return DirectoryMeasurement() }
        guard let dir = fdopendir(fd) else {
            _ = Darwin.close(fd)
            return DirectoryMeasurement()
        }
        defer { _ = closedir(dir) }

        var total = DirectoryMeasurement()
        while let entry = readdir(dir) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }

            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let kind = info.st_mode & S_IFMT

            if kind == S_IFREG {
                let id = WorktreeInode(device: info.st_dev, inode: info.st_ino)
                guard seenInodes.insert(id).inserted else { continue }
                let (blocksBytes, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
                let allocated = overflow ? Int64.max : blocksBytes
                total.allocatedBytes = WorktreeAuditReport.safeAdd(total.allocatedBytes, allocated)
                total.logicalBytes = WorktreeAuditReport.safeAdd(total.logicalBytes, max(0, info.st_size))
                let activity = max(Int64(info.st_mtimespec.tv_sec), Int64(info.st_atimespec.tv_sec))
                if activity > total.latestActivitySeconds {
                    total.latestActivitySeconds = activity
                }
            } else if kind == S_IFDIR {
                if depth <= 2, Self.heavyArtifactNames.contains(name) {
                    heavyArtifacts.insert(name)
                }
                let child = measureDirectory(
                    at: path + "/" + name,
                    depth: depth + 1,
                    seenInodes: &seenInodes,
                    heavyArtifacts: &heavyArtifacts
                )
                total.allocatedBytes = WorktreeAuditReport.safeAdd(total.allocatedBytes, child.allocatedBytes)
                total.logicalBytes = WorktreeAuditReport.safeAdd(total.logicalBytes, child.logicalBytes)
                if child.latestActivitySeconds > total.latestActivitySeconds {
                    total.latestActivitySeconds = child.latestActivitySeconds
                }
            }
        }
        return total
    }

    private func directSubdirectoryNames(in path: String) -> [String] {
        let fd = Darwin.open(path, Self.directoryFlags)
        guard fd >= 0 else { return [] }
        guard let dir = fdopendir(fd) else {
            _ = Darwin.close(fd)
            return []
        }
        defer { _ = closedir(dir) }

        var result: [String] = []
        while let entry = readdir(dir) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != "..", !name.hasPrefix(".") else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  (info.st_mode & S_IFMT) == S_IFDIR else { continue }
            result.append(name)
        }
        return result.sorted()
    }

    private func readSmallRegularFile(at path: String, maxBytes: Int) -> String? {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0,
              info.st_size <= maxBytes else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: Int(info.st_size))
        let bytesRead = buffer.withUnsafeMutableBytes { ptr in
            Darwin.read(fd, ptr.baseAddress, ptr.count)
        }
        guard bytesRead > 0 else { return nil }
        return String(decoding: buffer.prefix(bytesRead), as: UTF8.self)
    }

    private func isRealDirectory(at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR
    }

    private func isRegularFile(at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG
    }

    private func normalizedPath(_ raw: String) -> String {
        var result = URL(fileURLWithPath: raw).standardized.path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        if result.hasPrefix("/var/") {
            return "/private" + result
        }
        if result.hasPrefix("/tmp/") {
            return "/private" + result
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

    private static func shellSafeQuotedPath(_ path: String, homePath: String) -> String {
        let normalizedHome = homePath.hasSuffix("/") && homePath.count > 1
            ? String(homePath.dropLast())
            : homePath
        if path.hasPrefix(normalizedHome + "/") {
            let relative = String(path.dropFirst(normalizedHome.count + 1))
            let escaped = relative
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "`", with: "\\`")
            return "\"$HOME/\(escaped)\""
        }
        let singleEscaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(singleEscaped)'"
    }

    private func statusRank(_ status: WorktreeStatus) -> Int {
        switch status {
        case .orphaned: return 0
        case .stale: return 1
        case .active: return 2
        }
    }
}
