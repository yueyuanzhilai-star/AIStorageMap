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
        case .custom: return "Git Worktree"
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

public enum WorktreeWorkingTreeSafety: String, Codable, Equatable, Sendable {
    case clean = "clean"
    case uncommittedChanges = "uncommitted_changes"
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
    public let workingTreeSafety: WorktreeWorkingTreeSafety
    public let uncommittedChangeCount: Int
    public let hasLocalSecrets: Bool
    public let localSecretFiles: [String]
    public let isInUseByProcess: Bool
    public let activeProcessCount: Int
    public let isRecentlyActiveOrphan: Bool
    public let isLocked: Bool
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let heavyArtifactAllocatedBytes: Int64
    public let inactiveDays: Int
    public let heavyArtifactDirs: [String]
    public let recommendedCommand: String?

    public var id: String { "\(tool.rawValue)::\(path)" }

    public var isProtectedFromCleanup: Bool {
        isLocked
            || isInUseByProcess
            || workingTreeSafety == .uncommittedChanges
            || hasLocalSecrets
            || pushSafety == .unpushed
            || pushSafety == .detachedHead
            || isRecentlyActiveOrphan
    }

    public var checkoutAllocatedBytes: Int64 {
        max(0, allocatedBytes - heavyArtifactAllocatedBytes)
    }

    public init(
        tool: WorktreeToolSource,
        name: String,
        path: String,
        branch: String? = nil,
        parentRepoName: String? = nil,
        status: WorktreeStatus,
        pushSafety: WorktreePushSafety = .unknown,
        workingTreeSafety: WorktreeWorkingTreeSafety = .unknown,
        uncommittedChangeCount: Int = 0,
        hasLocalSecrets: Bool = false,
        localSecretFiles: [String] = [],
        isInUseByProcess: Bool = false,
        activeProcessCount: Int = 0,
        isRecentlyActiveOrphan: Bool = false,
        isLocked: Bool = false,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        heavyArtifactAllocatedBytes: Int64 = 0,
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
        self.workingTreeSafety = workingTreeSafety
        self.uncommittedChangeCount = max(0, uncommittedChangeCount)
        self.hasLocalSecrets = hasLocalSecrets || !localSecretFiles.isEmpty
        self.localSecretFiles = localSecretFiles
        self.isInUseByProcess = isInUseByProcess || activeProcessCount > 0
        self.activeProcessCount = max(0, activeProcessCount)
        self.isRecentlyActiveOrphan = isRecentlyActiveOrphan
        self.isLocked = isLocked
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.heavyArtifactAllocatedBytes = min(max(0, heavyArtifactAllocatedBytes), max(0, allocatedBytes))
        self.inactiveDays = inactiveDays
        self.heavyArtifactDirs = heavyArtifactDirs
        self.recommendedCommand = recommendedCommand
    }
}

public struct WorktreeRepoSummary: Codable, Equatable, Identifiable, Sendable {
    public let repoName: String
    public let worktreeCount: Int
    public let orphanedCount: Int
    public let staleCount: Int
    public let activeCount: Int
    public let protectedCount: Int
    public let totalAllocatedBytes: Int64
    public let heavyArtifactAllocatedBytes: Int64
    public let tools: [WorktreeToolSource]

    public var id: String { repoName }

    public init(
        repoName: String,
        worktreeCount: Int,
        orphanedCount: Int,
        staleCount: Int,
        activeCount: Int,
        protectedCount: Int,
        totalAllocatedBytes: Int64,
        heavyArtifactAllocatedBytes: Int64,
        tools: [WorktreeToolSource]
    ) {
        self.repoName = repoName
        self.worktreeCount = worktreeCount
        self.orphanedCount = orphanedCount
        self.staleCount = staleCount
        self.activeCount = activeCount
        self.protectedCount = protectedCount
        self.totalAllocatedBytes = totalAllocatedBytes
        self.heavyArtifactAllocatedBytes = heavyArtifactAllocatedBytes
        self.tools = tools
    }
}

public struct WorktreeAuditReport: Codable, Equatable, Sendable {
    public static let defaultStaleThresholdDays = 30
    public static let defaultAccountingContract =
        "Read-only POSIX metadata audit of AI coding-agent linked git worktrees (~/.codex/worktrees, $CODEX_HOME/worktrees, ~/.claude/worktrees, <repo>/.claude/worktrees, ~/.cursor/worktrees, ~/conductor/workspaces, ~/.windsurf/worktrees). Inspects .git gitdir pointers, .git/worktrees/*/gitdir siblings, HEAD, refs/remotes, packed-refs, Git DIRC v2/v3/v4 index metadata, lock files, local .env/secret filenames, active Darwin libproc process working directories, and duplicated build/dependency directories via O_NOFOLLOW without running git or lsof or reading file contents; shields in-use, dirty/uncommitted, local-secret, unpushed, detached HEAD, locked, and recently active orphaned worktrees from cleanup commands, never emits destructive shell removal commands, and freedBytes is always 0."

    public let accountingContract: String
    public let staleThresholdDays: Int
    public let totalWorktreeCount: Int
    public let orphanedCount: Int
    public let staleCount: Int
    public let activeCount: Int
    public let protectedCount: Int
    public let dirtyCount: Int
    public let inUseCount: Int
    public let danglingMetadataCount: Int
    public let totalAllocatedBytes: Int64
    public let orphanedAllocatedBytes: Int64
    public let staleAllocatedBytes: Int64
    public let protectedAllocatedBytes: Int64
    public let totalHeavyArtifactAllocatedBytes: Int64
    public let freedBytes: Int64
    public let repositories: [WorktreeRepoSummary]
    public let items: [WorktreeAuditItem]

    public init(
        accountingContract: String = WorktreeAuditReport.defaultAccountingContract,
        staleThresholdDays: Int = WorktreeAuditReport.defaultStaleThresholdDays,
        totalWorktreeCount: Int,
        orphanedCount: Int,
        staleCount: Int,
        activeCount: Int,
        protectedCount: Int = 0,
        dirtyCount: Int = 0,
        inUseCount: Int = 0,
        danglingMetadataCount: Int = 0,
        totalAllocatedBytes: Int64,
        orphanedAllocatedBytes: Int64,
        staleAllocatedBytes: Int64,
        protectedAllocatedBytes: Int64 = 0,
        totalHeavyArtifactAllocatedBytes: Int64 = 0,
        repositories: [WorktreeRepoSummary] = [],
        items: [WorktreeAuditItem]
    ) {
        self.accountingContract = accountingContract
        self.staleThresholdDays = staleThresholdDays
        self.totalWorktreeCount = totalWorktreeCount
        self.orphanedCount = orphanedCount
        self.staleCount = staleCount
        self.activeCount = activeCount
        self.protectedCount = protectedCount
        self.dirtyCount = max(0, dirtyCount)
        self.inUseCount = max(0, inUseCount)
        self.danglingMetadataCount = max(0, danglingMetadataCount)
        self.totalAllocatedBytes = totalAllocatedBytes
        self.orphanedAllocatedBytes = orphanedAllocatedBytes
        self.staleAllocatedBytes = staleAllocatedBytes
        self.protectedAllocatedBytes = protectedAllocatedBytes
        self.totalHeavyArtifactAllocatedBytes = totalHeavyArtifactAllocatedBytes
        self.freedBytes = 0
        self.repositories = repositories
        self.items = items
    }

    public var actionableItems: [WorktreeAuditItem] {
        items.filter { $0.recommendedCommand != nil }
    }

    public var recommendedCommandsScript: String? {
        let commands = items.compactMap(\.recommendedCommand)
        return commands.isEmpty ? nil : commands.joined(separator: "\n")
    }

    public var heavyArtifactSharePercent: Int {
        guard totalAllocatedBytes > 0, totalHeavyArtifactAllocatedBytes > 0 else { return 0 }
        let pct = (Double(totalHeavyArtifactAllocatedBytes) / Double(totalAllocatedBytes)) * 100.0
        return min(100, max(1, Int(pct.rounded())))
    }

    public func anonymized() -> WorktreeAuditReport {
        var repoMap: [String: String] = [:]
        var nextRepoIndex = 1
        let masked = items.enumerated().map { index, item -> WorktreeAuditItem in
            let maskedRepo: String?
            if let rawRepo = item.parentRepoName, !rawRepo.isEmpty {
                if let existing = repoMap[rawRepo] {
                    maskedRepo = existing
                } else {
                    let assigned = "repo-\(nextRepoIndex)"
                    nextRepoIndex += 1
                    repoMap[rawRepo] = assigned
                    maskedRepo = assigned
                }
            } else {
                maskedRepo = nil
            }
            let maskedSecrets = (0..<item.localSecretFiles.count).map { "secret-\($0 + 1)" }
            return WorktreeAuditItem(
                tool: item.tool,
                name: "worktree-\(index + 1)",
                path: "~/…/worktree-\(index + 1)",
                branch: item.branch == nil ? nil : "branch-\(index + 1)",
                parentRepoName: maskedRepo,
                status: item.status,
                pushSafety: item.pushSafety,
                workingTreeSafety: item.workingTreeSafety,
                uncommittedChangeCount: item.uncommittedChangeCount,
                hasLocalSecrets: item.hasLocalSecrets,
                localSecretFiles: maskedSecrets,
                isInUseByProcess: item.isInUseByProcess,
                activeProcessCount: item.activeProcessCount,
                isRecentlyActiveOrphan: item.isRecentlyActiveOrphan,
                isLocked: item.isLocked,
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                heavyArtifactAllocatedBytes: item.heavyArtifactAllocatedBytes,
                inactiveDays: item.inactiveDays,
                heavyArtifactDirs: item.heavyArtifactDirs,
                recommendedCommand: nil
            )
        }
        return WorktreeAuditReport.buildSummary(
            accountingContract: accountingContract,
            items: masked,
            staleThresholdDays: staleThresholdDays,
            danglingMetadataCount: danglingMetadataCount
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
                workingTreeSafety: .unknown,
                uncommittedChangeCount: 0,
                hasLocalSecrets: false,
                localSecretFiles: [],
                isInUseByProcess: false,
                activeProcessCount: 0,
                isRecentlyActiveOrphan: false,
                isLocked: false,
                allocatedBytes: 3 * gib + 420 * mib,
                logicalBytes: 3 * gib + 450 * mib,
                heavyArtifactAllocatedBytes: 2 * gib + 960 * mib,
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
                workingTreeSafety: .clean,
                uncommittedChangeCount: 0,
                hasLocalSecrets: false,
                localSecretFiles: [],
                isInUseByProcess: false,
                activeProcessCount: 0,
                isRecentlyActiveOrphan: false,
                isLocked: false,
                allocatedBytes: 2 * gib + 640 * mib,
                logicalBytes: 2 * gib + 680 * mib,
                heavyArtifactAllocatedBytes: 2 * gib + 210 * mib,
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
                workingTreeSafety: .uncommittedChanges,
                uncommittedChangeCount: 3,
                hasLocalSecrets: true,
                localSecretFiles: [".env.local"],
                isInUseByProcess: false,
                activeProcessCount: 0,
                isRecentlyActiveOrphan: false,
                isLocked: false,
                allocatedBytes: 1 * gib + 890 * mib,
                logicalBytes: 1 * gib + 920 * mib,
                heavyArtifactAllocatedBytes: 1 * gib + 540 * mib,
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
                workingTreeSafety: .clean,
                uncommittedChangeCount: 0,
                hasLocalSecrets: false,
                localSecretFiles: [],
                isInUseByProcess: true,
                activeProcessCount: 2,
                isRecentlyActiveOrphan: false,
                isLocked: false,
                allocatedBytes: 1 * gib + 120 * mib,
                logicalBytes: 1 * gib + 140 * mib,
                heavyArtifactAllocatedBytes: 910 * mib,
                inactiveDays: 2,
                heavyArtifactDirs: ["node_modules"],
                recommendedCommand: nil
            )
        ]

        return buildSummary(
            items: items,
            staleThresholdDays: defaultStaleThresholdDays,
            danglingMetadataCount: 1
        )
    }

    static func buildSummary(
        accountingContract: String = WorktreeAuditReport.defaultAccountingContract,
        items: [WorktreeAuditItem],
        staleThresholdDays: Int,
        danglingMetadataCount: Int = 0
    ) -> WorktreeAuditReport {
        var orphanedCount = 0
        var staleCount = 0
        var activeCount = 0
        var protectedCount = 0
        var dirtyCount = 0
        var inUseCount = 0
        var totalAllocated: Int64 = 0
        var orphanedAllocated: Int64 = 0
        var staleAllocated: Int64 = 0
        var protectedAllocated: Int64 = 0
        var totalHeavyAllocated: Int64 = 0

        struct RepoAccumulator {
            var worktreeCount = 0
            var orphanedCount = 0
            var staleCount = 0
            var activeCount = 0
            var protectedCount = 0
            var totalAllocatedBytes: Int64 = 0
            var heavyArtifactAllocatedBytes: Int64 = 0
            var toolSet: Set<WorktreeToolSource> = []
        }
        var repoBuckets: [String: RepoAccumulator] = [:]

        for item in items {
            totalAllocated = safeAdd(totalAllocated, item.allocatedBytes)
            totalHeavyAllocated = safeAdd(totalHeavyAllocated, item.heavyArtifactAllocatedBytes)
            if item.isProtectedFromCleanup {
                protectedCount += 1
                protectedAllocated = safeAdd(protectedAllocated, item.allocatedBytes)
            }
            if item.workingTreeSafety == .uncommittedChanges {
                dirtyCount += 1
            }
            if item.isInUseByProcess {
                inUseCount += 1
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

            let repoKey = (item.parentRepoName?.isEmpty == false) ? item.parentRepoName! : "unlinked-worktrees"
            var bucket = repoBuckets[repoKey] ?? RepoAccumulator()
            bucket.worktreeCount += 1
            if item.isProtectedFromCleanup {
                bucket.protectedCount += 1
            }
            switch item.status {
            case .orphaned: bucket.orphanedCount += 1
            case .stale: bucket.staleCount += 1
            case .active: bucket.activeCount += 1
            }
            bucket.totalAllocatedBytes = safeAdd(bucket.totalAllocatedBytes, item.allocatedBytes)
            bucket.heavyArtifactAllocatedBytes = safeAdd(bucket.heavyArtifactAllocatedBytes, item.heavyArtifactAllocatedBytes)
            bucket.toolSet.insert(item.tool)
            repoBuckets[repoKey] = bucket
        }

        let repositories = repoBuckets.map { repoName, bucket -> WorktreeRepoSummary in
            let orderedTools = WorktreeToolSource.allCases.filter { bucket.toolSet.contains($0) }
            return WorktreeRepoSummary(
                repoName: repoName,
                worktreeCount: bucket.worktreeCount,
                orphanedCount: bucket.orphanedCount,
                staleCount: bucket.staleCount,
                activeCount: bucket.activeCount,
                protectedCount: bucket.protectedCount,
                totalAllocatedBytes: bucket.totalAllocatedBytes,
                heavyArtifactAllocatedBytes: bucket.heavyArtifactAllocatedBytes,
                tools: orderedTools
            )
        }.sorted { lhs, rhs in
            if lhs.totalAllocatedBytes != rhs.totalAllocatedBytes {
                return lhs.totalAllocatedBytes > rhs.totalAllocatedBytes
            }
            if lhs.worktreeCount != rhs.worktreeCount {
                return lhs.worktreeCount > rhs.worktreeCount
            }
            return lhs.repoName < rhs.repoName
        }

        return WorktreeAuditReport(
            accountingContract: accountingContract,
            staleThresholdDays: staleThresholdDays,
            totalWorktreeCount: items.count,
            orphanedCount: orphanedCount,
            staleCount: staleCount,
            activeCount: activeCount,
            protectedCount: protectedCount,
            dirtyCount: dirtyCount,
            inUseCount: inUseCount,
            danglingMetadataCount: danglingMetadataCount,
            totalAllocatedBytes: totalAllocated,
            orphanedAllocatedBytes: orphanedAllocated,
            staleAllocatedBytes: staleAllocated,
            protectedAllocatedBytes: protectedAllocated,
            totalHeavyArtifactAllocatedBytes: totalHeavyAllocated,
            repositories: repositories,
            items: items
        )
    }

    static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

/// Zero-dependency, 100% read-only POSIX auditor for AI coding-agent linked git worktrees.
/// Never executes `git` or `lsof`, never follows symlinks (`O_NOFOLLOW` / `AT_SYMLINK_NOFOLLOW`),
/// never reads source code or credential contents, never emits destructive removal commands,
/// parses Git `DIRC` v2/v3/v4 index metadata and Darwin `libproc` active process working directories
/// to shield in-use, uncommitted, local-secret, unpushed, detached HEAD, locked, and recently active
/// orphaned worktrees from cleanup commands, attributes duplicated build/dependency bloat,
/// and never modifies disk state.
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
        "node_modules", ".build", "build", "dist", "target",
        ".venv", "venv", ".next", ".nuxt", ".turbo",
        "DerivedData", "Pods", ".gradle"
    ]
    private static let maxPointerFileBytes = 4_096
    private static let maxHeadFileBytes = 256
    private static let maxPackedRefsBytes = 2 * 1024 * 1024
    private static let maxIndexFileBytes = 8 * 1024 * 1024
    private static let maxIndexEntries = 25_000
    private static let maxTrackedLocalSecrets = 8
    private static let maxScanDepth = 48
    private static let maxRefWalkDepth = 8
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    public init() {}

    public func audit(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        roots: [SearchRoot] = WorktreeAuditor.defaultRoots,
        environment: [String: String]? = nil,
        activeProcessWorkingDirectories: [String]? = nil,
        staleThresholdDays: Int = WorktreeAuditReport.defaultStaleThresholdDays,
        now: Date = Date()
    ) -> WorktreeAuditReport {
        let homePath = normalizedPath(homeDirectory.path)
        let currentHomePath = normalizedPath(FileManager.default.homeDirectoryForCurrentUser.path)
        let effectiveEnvironment: [String: String]
        if let environment {
            effectiveEnvironment = environment
        } else if homePath == currentHomePath {
            effectiveEnvironment = ProcessInfo.processInfo.environment
        } else {
            effectiveEnvironment = [:]
        }

        let processCWDs: [String]
        if let activeProcessWorkingDirectories {
            processCWDs = activeProcessWorkingDirectories.map { normalizedPath($0) }
        } else {
            processCWDs = collectActiveProcessWorkingDirectories()
        }

        let envResolver = EnvironmentPathResolver(environment: effectiveEnvironment, home: homeDirectory)
        var candidateRoots: [(tool: WorktreeToolSource, path: String)] = roots.map {
            ($0.tool, normalizedPath(homeDirectory.appendingPathComponent($0.relativePath, isDirectory: true).path))
        }
        if let customCodexURL = envResolver.codexWorktreesURL() {
            candidateRoots.append((.codex, normalizedPath(customCodexURL.path)))
        }

        let nowSeconds = Int64(now.timeIntervalSince1970)
        var items: [WorktreeAuditItem] = []
        var seenRootPaths: Set<String> = []
        var seenWorktreePaths: Set<String> = []
        var discoveredCommonGitDirs: [String] = []
        var inspectedCommonGitDirs: Set<String> = []
        var remoteSHACache: [String: Set<String>] = [:]
        var packedRefsCache: [String: [String: String]] = [:]
        var danglingMetadataCount = 0

        for candidate in candidateRoots {
            guard seenRootPaths.insert(candidate.path).inserted,
                  isRealDirectory(at: candidate.path) else { continue }

            // Inspect up to 3 levels under each agent worktree container
            // (handles `<root>/<wt>`, `<root>/<repo>/<wt>`, and Codex `<root>/<thread>/<repo>` layouts).
            discoverWorktrees(
                in: candidate.path,
                tool: candidate.tool,
                homePath: homePath,
                customCodexRoot: envResolver.codexWorktreesURL().map { normalizedPath($0.path) },
                processCWDs: processCWDs,
                depthRemaining: 3,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                seenPaths: &seenWorktreePaths,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache,
                into: &items
            )
        }

        // Reverse-discover any sibling linked worktrees (such as `<repo>/.claude/worktrees/<name>`
        // or `<repo>/.worktrees/<name>`) registered inside `<repo>/.git/worktrees/*/gitdir`
        // for every repository already referenced by an agent worktree.
        let customCodexRoot = envResolver.codexWorktreesURL().map { normalizedPath($0.path) }
        var queueIndex = 0
        while queueIndex < discoveredCommonGitDirs.count {
            let commonGitDir = discoveredCommonGitDirs[queueIndex]
            queueIndex += 1
            guard inspectedCommonGitDirs.insert(commonGitDir).inserted else { continue }
            discoverRegisteredSiblings(
                commonGitDir: commonGitDir,
                homePath: homePath,
                customCodexRoot: customCodexRoot,
                processCWDs: processCWDs,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                seenPaths: &seenWorktreePaths,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache,
                danglingMetadataCount: &danglingMetadataCount,
                into: &items
            )
        }

        sortWorktreeItems(&items)
        return WorktreeAuditReport.buildSummary(
            items: items,
            staleThresholdDays: staleThresholdDays,
            danglingMetadataCount: danglingMetadataCount
        )
    }

    /// Audits all linked git worktrees attached to a specific user-selected project repository
    /// (both external worktrees registered in `<project>/.git/worktrees/*/gitdir` and repo-local
    /// worktrees under `<project>/.claude/worktrees`, `<project>/.cursor/worktrees`, or `<project>/.worktrees`).
    /// Strictly 100% read-only (`O_NOFOLLOW`, zero `git`/`lsof` subprocesses, `freedBytes == 0`).
    public func auditRepository(
        at projectDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        activeProcessWorkingDirectories: [String]? = nil,
        staleThresholdDays: Int = WorktreeAuditReport.defaultStaleThresholdDays,
        now: Date = Date()
    ) -> WorktreeAuditReport {
        let canonicalProjectURL = macOSDirectoryURL(projectDirectory)
        let projectPath = normalizedPath(canonicalProjectURL.path)
        let homePath = normalizedPath(homeDirectory.path)

        guard isRealDirectory(at: projectPath) else {
            return WorktreeAuditReport.buildSummary(items: [], staleThresholdDays: staleThresholdDays)
        }

        let processCWDs: [String]
        if let activeProcessWorkingDirectories {
            processCWDs = activeProcessWorkingDirectories.map { normalizedPath($0) }
        } else {
            processCWDs = collectActiveProcessWorkingDirectories()
        }

        let nowSeconds = Int64(now.timeIntervalSince1970)
        var items: [WorktreeAuditItem] = []
        var seenWorktreePaths: Set<String> = []
        var discoveredCommonGitDirs: [String] = []
        var inspectedCommonGitDirs: Set<String> = []
        var remoteSHACache: [String: Set<String>] = [:]
        var packedRefsCache: [String: [String: String]] = [:]
        var danglingMetadataCount = 0

        let dotGitPath = projectPath + "/.git"
        var dotGitStat = stat()
        if lstat(dotGitPath, &dotGitStat) == 0 {
            let kind = dotGitStat.st_mode & S_IFMT
            if kind == S_IFDIR {
                discoveredCommonGitDirs.append(dotGitPath)
            } else if kind == S_IFREG {
                // Selected folder is itself a linked worktree; inspect it and its sibling worktrees.
                seenWorktreePaths.insert(projectPath)
                let inferredTool = inferToolSource(forPath: projectPath, customCodexRoot: nil)
                if let selfItem = inspectWorktreeDirectory(
                    at: projectPath,
                    name: canonicalProjectURL.lastPathComponent,
                    tool: inferredTool,
                    homePath: homePath,
                    processCWDs: processCWDs,
                    staleThresholdDays: staleThresholdDays,
                    nowSeconds: nowSeconds,
                    discoveredCommonGitDirs: &discoveredCommonGitDirs,
                    remoteSHACache: &remoteSHACache,
                    packedRefsCache: &packedRefsCache
                ) {
                    items.append(selfItem)
                }
            }
        }

        var queueIndex = 0
        while queueIndex < discoveredCommonGitDirs.count {
            let commonGitDir = discoveredCommonGitDirs[queueIndex]
            queueIndex += 1
            guard inspectedCommonGitDirs.insert(commonGitDir).inserted else { continue }
            discoverRegisteredSiblings(
                commonGitDir: commonGitDir,
                homePath: homePath,
                customCodexRoot: nil,
                processCWDs: processCWDs,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                seenPaths: &seenWorktreePaths,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache,
                danglingMetadataCount: &danglingMetadataCount,
                into: &items
            )
        }

        // Also check repo-local agent worktree folders in case `.git/worktrees` was already pruned.
        let repoLocalContainers: [(WorktreeToolSource, String)] = [
            (.claudeCode, projectPath + "/.claude/worktrees"),
            (.cursor, projectPath + "/.cursor/worktrees"),
            (.codex, projectPath + "/.codex/worktrees"),
            (.custom, projectPath + "/.worktrees")
        ]
        for (tool, containerPath) in repoLocalContainers where isRealDirectory(at: containerPath) {
            discoverWorktrees(
                in: containerPath,
                tool: tool,
                homePath: homePath,
                customCodexRoot: nil,
                processCWDs: processCWDs,
                depthRemaining: 2,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                seenPaths: &seenWorktreePaths,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache,
                into: &items
            )
        }

        sortWorktreeItems(&items)
        return WorktreeAuditReport.buildSummary(
            items: items,
            staleThresholdDays: staleThresholdDays,
            danglingMetadataCount: danglingMetadataCount
        )
    }

    private func sortWorktreeItems(_ items: inout [WorktreeAuditItem]) {
        items.sort { lhs, rhs in
            let lhsRank = statusRank(lhs.status)
            let rhsRank = statusRank(rhs.status)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
            return lhs.path < rhs.path
        }
    }

    private func discoverWorktrees(
        in directoryPath: String,
        tool: WorktreeToolSource,
        homePath: String,
        customCodexRoot: String?,
        processCWDs: [String],
        depthRemaining: Int,
        staleThresholdDays: Int,
        nowSeconds: Int64,
        seenPaths: inout Set<String>,
        discoveredCommonGitDirs: inout [String],
        remoteSHACache: inout [String: Set<String>],
        packedRefsCache: inout [String: [String: String]],
        into items: inout [WorktreeAuditItem]
    ) {
        guard depthRemaining > 0 else { return }
        for childName in directSubdirectoryNames(in: directoryPath) {
            let childPath = directoryPath + "/" + childName
            if seenPaths.contains(childPath) { continue }

            if let item = inspectWorktreeDirectory(
                at: childPath,
                name: childName,
                tool: tool,
                homePath: homePath,
                processCWDs: processCWDs,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache
            ) {
                seenPaths.insert(childPath)
                items.append(item)
            } else if depthRemaining > 1 {
                discoverWorktrees(
                    in: childPath,
                    tool: tool,
                    homePath: homePath,
                    customCodexRoot: customCodexRoot,
                    processCWDs: processCWDs,
                    depthRemaining: depthRemaining - 1,
                    staleThresholdDays: staleThresholdDays,
                    nowSeconds: nowSeconds,
                    seenPaths: &seenPaths,
                    discoveredCommonGitDirs: &discoveredCommonGitDirs,
                    remoteSHACache: &remoteSHACache,
                    packedRefsCache: &packedRefsCache,
                    into: &items
                )
            }
        }
    }

    private func discoverRegisteredSiblings(
        commonGitDir: String,
        homePath: String,
        customCodexRoot: String?,
        processCWDs: [String],
        staleThresholdDays: Int,
        nowSeconds: Int64,
        seenPaths: inout Set<String>,
        discoveredCommonGitDirs: inout [String],
        remoteSHACache: inout [String: Set<String>],
        packedRefsCache: inout [String: [String: String]],
        danglingMetadataCount: inout Int,
        into items: inout [WorktreeAuditItem]
    ) {
        let worktreesRegistryDir = commonGitDir + "/worktrees"
        guard isRealDirectory(at: worktreesRegistryDir) else { return }

        for entryName in directSubdirectoryNames(in: worktreesRegistryDir, includeHidden: false) {
            let entryDir = worktreesRegistryDir + "/" + entryName
            let gitdirFile = entryDir + "/gitdir"
            guard let rawContent = readSmallRegularFile(at: gitdirFile, maxBytes: Self.maxPointerFileBytes) else {
                continue
            }
            guard let dotGitTarget = parseRegisteredGitdirTarget(rawContent, baseDirectory: entryDir) else {
                continue
            }
            let candidateWorktreePath: String
            if dotGitTarget.hasSuffix("/.git") {
                candidateWorktreePath = normalizedPath(String(dotGitTarget.dropLast("/.git".count)))
            } else {
                candidateWorktreePath = normalizedPath(dotGitTarget)
            }

            guard isRealDirectory(at: candidateWorktreePath) else {
                // Worktree folder was deleted outside Git while `.git/worktrees/<entry>` remained.
                danglingMetadataCount += 1
                continue
            }

            guard seenPaths.insert(candidateWorktreePath).inserted else { continue }
            let tool = inferToolSource(forPath: candidateWorktreePath, customCodexRoot: customCodexRoot)
            let worktreeName = URL(fileURLWithPath: candidateWorktreePath).lastPathComponent
            if let item = inspectWorktreeDirectory(
                at: candidateWorktreePath,
                name: worktreeName,
                tool: tool,
                homePath: homePath,
                processCWDs: processCWDs,
                staleThresholdDays: staleThresholdDays,
                nowSeconds: nowSeconds,
                discoveredCommonGitDirs: &discoveredCommonGitDirs,
                remoteSHACache: &remoteSHACache,
                packedRefsCache: &packedRefsCache
            ) {
                items.append(item)
            }
        }
    }

    private func parseRegisteredGitdirTarget(_ content: String, baseDirectory: String) -> String? {
        for line in content.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let rawPath: String
            if trimmed.lowercased().hasPrefix("gitdir:") {
                rawPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                rawPath = trimmed
            }
            guard !rawPath.isEmpty else { continue }
            if rawPath.hasPrefix("/") {
                return normalizedPath(rawPath)
            }
            let combined = URL(fileURLWithPath: baseDirectory, isDirectory: true)
                .appendingPathComponent(rawPath)
                .standardized.path
            return normalizedPath(combined)
        }
        return nil
    }

    private func inferToolSource(forPath path: String, customCodexRoot: String?) -> WorktreeToolSource {
        if let customCodexRoot, (path == customCodexRoot || path.hasPrefix(customCodexRoot + "/")) {
            return .codex
        }
        if path.contains("/.codex/worktrees/") { return .codex }
        if path.contains("/.claude/worktrees/") { return .claudeCode }
        if path.contains("/.cursor/worktrees/") { return .cursor }
        if path.contains("/conductor/workspaces/") { return .conductor }
        if path.contains("/.windsurf/worktrees/") { return .windsurf }
        return .custom
    }

    private func inspectWorktreeDirectory(
        at worktreePath: String,
        name: String,
        tool: WorktreeToolSource,
        homePath: String,
        processCWDs: [String],
        staleThresholdDays: Int,
        nowSeconds: Int64,
        discoveredCommonGitDirs: inout [String],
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
        let commonGitDir = gitDirExists ? resolveCommonGitDir(fromGitDir: resolvedGitDir) : nil
        if let commonGitDir {
            discoveredCommonGitDirs.append(commonGitDir)
        }
        let parentRepoName = inferParentRepoName(fromGitDir: resolvedGitDir, commonGitDir: commonGitDir)

        let pushSafety: WorktreePushSafety
        if gitDirExists, let headInfo, let commonGitDir {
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

        let (workingTreeSafety, uncommittedChangeCount): (WorktreeWorkingTreeSafety, Int) = gitDirExists
            ? inspectWorkingTreeSafety(worktreePath: worktreePath, gitDirPath: resolvedGitDir)
            : (.unknown, 0)

        var seenInodes: Set<WorktreeInode> = []
        var heavyArtifacts: Set<String> = []
        var localSecrets: Set<String> = []
        let stats = measureDirectory(
            at: worktreePath,
            relativePrefix: "",
            depth: 0,
            insideHeavyArtifact: false,
            seenInodes: &seenInodes,
            heavyArtifacts: &heavyArtifacts,
            localSecrets: &localSecrets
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

        let worktreePrefix = worktreePath + "/"
        var activeProcessCount = 0
        for cwd in processCWDs {
            if cwd == worktreePath || cwd.hasPrefix(worktreePrefix) {
                activeProcessCount += 1
            }
        }
        let isInUseByProcess = activeProcessCount > 0
        let sortedSecrets = Array(localSecrets.sorted().prefix(Self.maxTrackedLocalSecrets))
        let hasLocalSecrets = !sortedSecrets.isEmpty
        let isRecentlyActiveOrphan = (status == .orphaned && inactiveDays < staleThresholdDays)

        let displayPath = abbreviate(worktreePath, homePath: homePath)
        let command = Self.recommendedCommand(
            for: worktreePath,
            homePath: homePath,
            status: status,
            pushSafety: pushSafety,
            workingTreeSafety: workingTreeSafety,
            isLocked: isLocked,
            hasLocalSecrets: hasLocalSecrets,
            isInUseByProcess: isInUseByProcess,
            isRecentlyActiveOrphan: isRecentlyActiveOrphan
        )

        return WorktreeAuditItem(
            tool: tool,
            name: name,
            path: displayPath,
            branch: branch,
            parentRepoName: parentRepoName,
            status: status,
            pushSafety: pushSafety,
            workingTreeSafety: workingTreeSafety,
            uncommittedChangeCount: uncommittedChangeCount,
            hasLocalSecrets: hasLocalSecrets,
            localSecretFiles: sortedSecrets,
            isInUseByProcess: isInUseByProcess,
            activeProcessCount: activeProcessCount,
            isRecentlyActiveOrphan: isRecentlyActiveOrphan,
            isLocked: isLocked,
            allocatedBytes: stats.allocatedBytes,
            logicalBytes: stats.logicalBytes,
            heavyArtifactAllocatedBytes: stats.heavyArtifactAllocatedBytes,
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
        workingTreeSafety: WorktreeWorkingTreeSafety = .unknown,
        isLocked: Bool = false,
        hasLocalSecrets: Bool = false,
        isInUseByProcess: Bool = false,
        isRecentlyActiveOrphan: Bool = false
    ) -> String? {
        guard status != .active else { return nil }
        // Never emit removal/cleanup commands for locked, in-use, dirty/uncommitted,
        // local-secret, unpushed, detached HEAD, or recently active orphaned worktrees.
        guard !isLocked,
              !isInUseByProcess,
              !hasLocalSecrets,
              !isRecentlyActiveOrphan,
              workingTreeSafety != .uncommittedChanges,
              pushSafety != .unpushed,
              pushSafety != .detachedHead else {
            return nil
        }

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

    // MARK: - Pure-Darwin libproc Active Process CWD Detection (Zero `lsof` Subprocesses)

    private func collectActiveProcessWorkingDirectories() -> [String] {
        let estimatedBytes = proc_listallpids(nil, 0)
        guard estimatedBytes > 0 else { return [] }
        let capacity = Int(estimatedBytes) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesFilled = pids.withUnsafeMutableBytes { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count))
        }
        guard bytesFilled > 0 else { return [] }
        let count = Int(bytesFilled) / MemoryLayout<pid_t>.size
        var cwds: [String] = []
        cwds.reserveCapacity(count)
        let infoSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        for index in 0..<count {
            let pid = pids[index]
            guard pid > 0 else { continue }
            var vnodeInfo = proc_vnodepathinfo()
            let ret = withUnsafeMutablePointer(to: &vnodeInfo) { ptr in
                proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, ptr, infoSize)
            }
            guard ret == infoSize else { continue }
            let cwd = withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { pathPtr in
                pathPtr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                    String(cString: $0)
                }
            }
            if !cwd.isEmpty {
                cwds.append(normalizedPath(cwd))
            }
        }
        return cwds
    }

    // MARK: - Pure-POSIX Git Index (DIRC v2/v3/v4) Read-Only Dirty Check

    /// Reads `<gitDir>/index` with `O_RDONLY | O_NOFOLLOW` (never touching index mtime or invoking `git`)
    /// and compares tracked entries' `mtime_sec`, `fileSize`, merge conflict stages, and `intent-to-add` flags
    /// against `lstat` on disk.
    private func inspectWorkingTreeSafety(
        worktreePath: String,
        gitDirPath: String
    ) -> (WorktreeWorkingTreeSafety, Int) {
        guard let bytes = readRegularFileBytes(at: gitDirPath + "/index", maxBytes: Self.maxIndexFileBytes),
              bytes.count >= 12 else {
            return (.unknown, 0)
        }
        // Validate "DIRC" magic
        guard bytes[0] == 0x44, bytes[1] == 0x49, bytes[2] == 0x52, bytes[3] == 0x43 else {
            return (.unknown, 0)
        }
        let version = readUInt32BE(bytes, at: 4)
        guard version == 2 || version == 3 || version == 4 else {
            return (.unknown, 0)
        }
        let entryCount = Int(readUInt32BE(bytes, at: 8))
        guard entryCount <= Self.maxIndexEntries else {
            return (.unknown, 0)
        }

        var cursor = 12
        var previousPathBytes: [UInt8] = []
        var changeCount = 0

        for _ in 0..<entryCount {
            let entryStart = cursor
            guard entryStart + 62 <= bytes.count else {
                return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.unknown, 0)
            }

            let mtimeSec = readUInt32BE(bytes, at: entryStart + 8)
            let mode = readUInt32BE(bytes, at: entryStart + 24)
            let fileSize = readUInt32BE(bytes, at: entryStart + 36)
            let flags = readUInt16BE(bytes, at: entryStart + 60)

            let stage = (flags >> 12) & 0x3
            let hasExtended = (version >= 3) && ((flags & 0x4000) != 0)
            cursor = entryStart + 62

            var skipWorktree = false
            var intentToAdd = false
            if hasExtended {
                guard cursor + 2 <= bytes.count else {
                    return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.unknown, 0)
                }
                let extFlags = readUInt16BE(bytes, at: cursor)
                cursor += 2
                intentToAdd = (extFlags & 0x2000) != 0
                skipWorktree = (extFlags & 0x4000) != 0
            }

            let pathBytes: [UInt8]
            if version == 4 {
                guard let (stripLen, nextCursor) = readGitVarInt(bytes, from: cursor) else {
                    return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.unknown, 0)
                }
                cursor = nextCursor
                guard let nulPos = findNUL(in: bytes, from: cursor) else {
                    return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.unknown, 0)
                }
                let keepCount = max(0, previousPathBytes.count - Int(stripLen))
                var combined = Array(previousPathBytes.prefix(keepCount))
                combined.append(contentsOf: bytes[cursor..<nulPos])
                pathBytes = combined
                cursor = nulPos + 1
            } else {
                guard let nulPos = findNUL(in: bytes, from: cursor) else {
                    return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.unknown, 0)
                }
                pathBytes = Array(bytes[cursor..<nulPos])
                cursor = nulPos + 1
                let entryLen = cursor - entryStart
                let rem = entryLen % 8
                if rem != 0 {
                    cursor += (8 - rem)
                }
            }
            previousPathBytes = pathBytes

            if skipWorktree { continue }
            if stage != 0 || intentToAdd {
                changeCount += 1
                continue
            }
            // Skip gitlink (submodule) entries
            if (mode & 0o170000) == 0o160000 { continue }

            guard let relPath = String(bytes: pathBytes, encoding: .utf8),
                  !relPath.isEmpty,
                  !relPath.hasPrefix("/"),
                  !relPath.contains("..") else {
                continue
            }

            let fullPath = worktreePath + "/" + relPath
            var st = stat()
            if lstat(fullPath, &st) != 0 {
                // Tracked file was deleted from the working tree.
                changeCount += 1
                continue
            }

            let diskKind = st.st_mode & S_IFMT
            if (mode & 0o170000) == 0o120000 {
                if diskKind != S_IFLNK {
                    changeCount += 1
                }
            } else {
                if diskKind != S_IFREG {
                    changeCount += 1
                    continue
                }
                let diskMtime = UInt32(truncatingIfNeeded: st.st_mtimespec.tv_sec)
                let diskSize = UInt32(truncatingIfNeeded: st.st_size)
                if diskMtime != mtimeSec || diskSize != fileSize {
                    changeCount += 1
                }
            }
        }

        return changeCount > 0 ? (.uncommittedChanges, changeCount) : (.clean, 0)
    }

    private func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private func readUInt16BE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private func findNUL(in bytes: [UInt8], from start: Int) -> Int? {
        var i = start
        while i < bytes.count {
            if bytes[i] == 0 { return i }
            i += 1
        }
        return nil
    }

    private func readGitVarInt(_ bytes: [UInt8], from start: Int) -> (UInt64, Int)? {
        guard start < bytes.count else { return nil }
        var cursor = start
        var c = bytes[cursor]
        var value = UInt64(c & 0x7f)
        cursor += 1
        while (c & 0x80) != 0 {
            guard cursor < bytes.count else { return nil }
            c = bytes[cursor]
            cursor += 1
            value = ((value + 1) << 7) | UInt64(c & 0x7f)
        }
        return (value, cursor)
    }

    private func isLocalSecretFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasSuffix(".example")
            || lower.hasSuffix(".sample")
            || lower.hasSuffix(".template")
            || lower.hasSuffix(".dist") {
            return false
        }
        return lower == ".env"
            || lower.hasPrefix(".env.")
            || lower == ".dev.vars"
            || lower.hasSuffix(".pem")
            || lower.hasSuffix(".key")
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

    private func inferParentRepoName(fromGitDir gitDirPath: String, commonGitDir: String?) -> String? {
        if let commonGitDir {
            let components = commonGitDir.split(separator: "/").map(String.init)
            if let last = components.last {
                if last == ".git", components.count >= 2 {
                    return components[components.count - 2]
                }
                if last.hasSuffix(".git") {
                    return String(last.dropLast(".git".count))
                }
            }
        }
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
        var heavyArtifactAllocatedBytes: Int64 = 0
        var latestActivitySeconds: Int64 = 0
    }

    private func measureDirectory(
        at path: String,
        relativePrefix: String,
        depth: Int,
        insideHeavyArtifact: Bool,
        seenInodes: inout Set<WorktreeInode>,
        heavyArtifacts: inout Set<String>,
        localSecrets: inout Set<String>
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
                if !insideHeavyArtifact, depth <= 2, isLocalSecretFileName(name),
                   localSecrets.count < Self.maxTrackedLocalSecrets {
                    let relName = relativePrefix.isEmpty ? name : (relativePrefix + "/" + name)
                    localSecrets.insert(relName)
                }
                let id = WorktreeInode(device: info.st_dev, inode: info.st_ino)
                guard seenInodes.insert(id).inserted else { continue }
                let (blocksBytes, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
                let allocated = overflow ? Int64.max : blocksBytes
                total.allocatedBytes = WorktreeAuditReport.safeAdd(total.allocatedBytes, allocated)
                total.logicalBytes = WorktreeAuditReport.safeAdd(total.logicalBytes, max(0, info.st_size))
                if insideHeavyArtifact {
                    total.heavyArtifactAllocatedBytes = WorktreeAuditReport.safeAdd(total.heavyArtifactAllocatedBytes, allocated)
                }
                let activity = max(Int64(info.st_mtimespec.tv_sec), Int64(info.st_atimespec.tv_sec))
                if activity > total.latestActivitySeconds {
                    total.latestActivitySeconds = activity
                }
            } else if kind == S_IFDIR {
                let isNamedHeavy = Self.heavyArtifactNames.contains(name)
                if !insideHeavyArtifact, depth <= 2, isNamedHeavy {
                    heavyArtifacts.insert(name)
                }
                let nextPrefix = relativePrefix.isEmpty ? name : (relativePrefix + "/" + name)
                let child = measureDirectory(
                    at: path + "/" + name,
                    relativePrefix: nextPrefix,
                    depth: depth + 1,
                    insideHeavyArtifact: insideHeavyArtifact || isNamedHeavy,
                    seenInodes: &seenInodes,
                    heavyArtifacts: &heavyArtifacts,
                    localSecrets: &localSecrets
                )
                total.allocatedBytes = WorktreeAuditReport.safeAdd(total.allocatedBytes, child.allocatedBytes)
                total.logicalBytes = WorktreeAuditReport.safeAdd(total.logicalBytes, child.logicalBytes)
                total.heavyArtifactAllocatedBytes = WorktreeAuditReport.safeAdd(
                    total.heavyArtifactAllocatedBytes,
                    child.heavyArtifactAllocatedBytes
                )
                if child.latestActivitySeconds > total.latestActivitySeconds {
                    total.latestActivitySeconds = child.latestActivitySeconds
                }
            }
        }
        return total
    }

    private func directSubdirectoryNames(in path: String, includeHidden: Bool = false) -> [String] {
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
            guard let name, name != ".", name != ".." else { continue }
            if !includeHidden && name.hasPrefix(".") { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  (info.st_mode & S_IFMT) == S_IFDIR else { continue }
            result.append(name)
        }
        return result.sorted()
    }

    private func readSmallRegularFile(at path: String, maxBytes: Int) -> String? {
        guard let bytes = readRegularFileBytes(at: path, maxBytes: maxBytes) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func readRegularFileBytes(at path: String, maxBytes: Int) -> [UInt8]? {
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

        let targetCount = Int(info.st_size)
        var buffer = [UInt8](repeating: 0, count: targetCount)
        var totalRead = 0
        while totalRead < targetCount {
            let chunk = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress!.advanced(by: totalRead), targetCount - totalRead)
            }
            if chunk <= 0 { break }
            totalRead += chunk
        }
        guard totalRead > 0 else { return nil }
        if totalRead < targetCount {
            return Array(buffer.prefix(totalRead))
        }
        return buffer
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
