import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class WorktreeAuditTests: XCTestCase {
    private var root: URL!
    private var home: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-worktree-audit-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testClassifiesOrphanedStaleAndActiveLinkedWorktreesWithoutRunningGit() throws {
        let commonGitDir = root.appendingPathComponent("repos/demo-service/.git", isDirectory: true)
        let repoGitDir = commonGitDir.appendingPathComponent("worktrees", isDirectory: true)
        let activeGitDir = repoGitDir.appendingPathComponent("active-wt", isDirectory: true)
        let staleGitDir = repoGitDir.appendingPathComponent("stale-wt", isDirectory: true)
        try FileManager.default.createDirectory(at: activeGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staleGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/feat", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/chore", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/remotes/origin/chore", isDirectory: true), withIntermediateDirectories: true)

        let activeSHA = "1111111111111111111111111111111111111111"
        let pushedStaleSHA = "2222222222222222222222222222222222222222"
        try Data("ref: refs/heads/feat/live-ui\n".utf8).write(to: activeGitDir.appendingPathComponent("HEAD"))
        try Data("\(activeSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/live-ui"))

        try Data("ref: refs/heads/chore/old-cache\n".utf8).write(to: staleGitDir.appendingPathComponent("HEAD"))
        try Data("\(pushedStaleSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/chore/old-cache"))
        try Data("\(pushedStaleSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/chore/old-cache"))

        // 1. Active Claude Code worktree
        let activeWT = home.appendingPathComponent(".claude/worktrees/active-wt", isDirectory: true)
        try createWorktree(at: activeWT, gitDir: activeGitDir.path, payloadBytes: 8_192, heavyDir: "node_modules")

        // 2. Stale Cursor worktree (45 days old, pushed to origin)
        let staleWT = home.appendingPathComponent(".cursor/worktrees/stale-wt", isDirectory: true)
        try createWorktree(at: staleWT, gitDir: staleGitDir.path, payloadBytes: 16_384, heavyDir: ".build")
        let oldDate = Date(timeIntervalSinceNow: -45 * 86_400)
        try backdateTree(at: staleWT, to: oldDate)

        // 3. Stale Orphaned Codex worktree (gitdir does not exist, 45 days inactive)
        let missingGitDir = root.appendingPathComponent("repos/deleted-repo/.git/worktrees/orphan-wt").path
        let orphanWT = home.appendingPathComponent(".codex/worktrees/orphan-wt", isDirectory: true)
        try createWorktree(at: orphanWT, gitDir: missingGitDir, payloadBytes: 12_288, heavyDir: ".venv")
        try backdateTree(at: orphanWT, to: oldDate)

        // 4. Plain non-worktree directory (must be ignored)
        let plainDir = home.appendingPathComponent(".codex/worktrees/not-a-worktree", isDirectory: true)
        try FileManager.default.createDirectory(at: plainDir, withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: 4_096).write(to: plainDir.appendingPathComponent("readme.txt"))

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.totalWorktreeCount, 3)
        XCTAssertEqual(report.orphanedCount, 1)
        XCTAssertEqual(report.staleCount, 1)
        XCTAssertEqual(report.activeCount, 1)
        XCTAssertEqual(report.protectedCount, 1)
        XCTAssertGreaterThan(report.totalAllocatedBytes, 0)
        XCTAssertGreaterThan(report.orphanedAllocatedBytes, 0)
        XCTAssertGreaterThan(report.staleAllocatedBytes, 0)
        XCTAssertGreaterThan(report.totalHeavyArtifactAllocatedBytes, 0)
        XCTAssertEqual(report.repositories.count, 2)

        // Ordering: orphaned first, then stale, then active
        XCTAssertEqual(report.items.map(\.status), [.orphaned, .stale, .active])

        let orphan = report.items[0]
        XCTAssertEqual(orphan.tool, .codex)
        XCTAssertEqual(orphan.parentRepoName, "deleted-repo")
        XCTAssertNil(orphan.branch)
        XCTAssertEqual(orphan.pushSafety, .unknown)
        XCTAssertFalse(orphan.isRecentlyActiveOrphan)
        XCTAssertEqual(orphan.heavyArtifactDirs, [".venv"])
        XCTAssertGreaterThan(orphan.heavyArtifactAllocatedBytes, 0)
        XCTAssertEqual(orphan.recommendedCommand, #"git worktree prune --dry-run && ls -la "$HOME/.codex/worktrees/orphan-wt""#)

        let stale = report.items[1]
        XCTAssertEqual(stale.tool, .cursor)
        XCTAssertEqual(stale.parentRepoName, "demo-service")
        XCTAssertEqual(stale.branch, "chore/old-cache")
        XCTAssertEqual(stale.pushSafety, .pushed)
        XCTAssertFalse(stale.isLocked)
        XCTAssertGreaterThanOrEqual(stale.inactiveDays, 44)
        XCTAssertEqual(stale.heavyArtifactDirs, [".build"])
        XCTAssertGreaterThan(stale.heavyArtifactAllocatedBytes, 0)
        XCTAssertEqual(stale.recommendedCommand, #"git worktree remove "$HOME/.cursor/worktrees/stale-wt""#)

        let active = report.items[2]
        XCTAssertEqual(active.tool, .claudeCode)
        XCTAssertEqual(active.branch, "feat/live-ui")
        XCTAssertEqual(active.pushSafety, .unpushed)
        XCTAssertEqual(active.heavyArtifactDirs, ["node_modules"])
        XCTAssertGreaterThan(active.heavyArtifactAllocatedBytes, 0)
        XCTAssertNil(active.recommendedCommand)
    }

    func testProtectsUnpushedBranchDetachedHeadAndLockedWorktreesFromRemovalCommands() throws {
        let commonGitDir = root.appendingPathComponent("repos/guardrail-repo/.git", isDirectory: true)
        let worktreesGitDir = commonGitDir.appendingPathComponent("worktrees", isDirectory: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/feat", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/remotes/origin/feat", isDirectory: true), withIntermediateDirectories: true)

        let unpushedSHA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let remoteOlderSHA = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let packedPushedSHA = "cccccccccccccccccccccccccccccccccccccccc"
        let lockedPushedSHA = "dddddddddddddddddddddddddddddddddddddddd"
        let detachedSHA = "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"

        // 1. Stale unpushed branch (local SHA != origin SHA) -> MUST be protected (recommendedCommand == nil)
        let unpushedGitDir = worktreesGitDir.appendingPathComponent("wt-unpushed", isDirectory: true)
        try FileManager.default.createDirectory(at: unpushedGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/local-only\n".utf8).write(to: unpushedGitDir.appendingPathComponent("HEAD"))
        try Data("\(unpushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/local-only"))
        try Data("\(remoteOlderSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/local-only"))

        // 2. Stale detached HEAD -> MUST be protected (recommendedCommand == nil)
        let detachedGitDir = worktreesGitDir.appendingPathComponent("wt-detached", isDirectory: true)
        try FileManager.default.createDirectory(at: detachedGitDir, withIntermediateDirectories: true)
        try Data("\(detachedSHA)\n".utf8).write(to: detachedGitDir.appendingPathComponent("HEAD"))

        // 3. Stale locked worktree even when pushed -> MUST be protected (recommendedCommand == nil)
        let lockedGitDir = worktreesGitDir.appendingPathComponent("wt-locked", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/locked-pushed\n".utf8).write(to: lockedGitDir.appendingPathComponent("HEAD"))
        try Data("pinned by user\n".utf8).write(to: lockedGitDir.appendingPathComponent("locked"))
        try Data("\(lockedPushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/locked-pushed"))
        try Data("\(lockedPushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/locked-pushed"))

        // 4. Stale pushed branch resolved via packed-refs -> safe to suggest plain `git worktree remove`
        let packedGitDir = worktreesGitDir.appendingPathComponent("wt-packed", isDirectory: true)
        try FileManager.default.createDirectory(at: packedGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/packed-pushed\n".utf8).write(to: packedGitDir.appendingPathComponent("HEAD"))
        try Data("""
        # pack-refs with: peeled fully-peeled sorted
        \(packedPushedSHA) refs/heads/feat/packed-pushed
        \(packedPushedSHA) refs/remotes/origin/feat/packed-pushed
        """.utf8).write(to: commonGitDir.appendingPathComponent("packed-refs"))

        let oldDate = Date(timeIntervalSinceNow: -35 * 86_400)
        for (name, gitDir) in [
            ("wt-unpushed", unpushedGitDir),
            ("wt-detached", detachedGitDir),
            ("wt-locked", lockedGitDir),
            ("wt-packed", packedGitDir)
        ] {
            let wtDir = home.appendingPathComponent(".codex/worktrees/\(name)", isDirectory: true)
            try createWorktree(at: wtDir, gitDir: gitDir.path, payloadBytes: 8_192, heavyDir: nil)
            try backdateTree(at: wtDir, to: oldDate)
        }

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.totalWorktreeCount, 4)
        XCTAssertEqual(report.staleCount, 4)
        XCTAssertEqual(report.protectedCount, 3)
        XCTAssertGreaterThan(report.protectedAllocatedBytes, 0)

        let byName = Dictionary(uniqueKeysWithValues: report.items.map { ($0.name, $0) })

        let unpushed = try XCTUnwrap(byName["wt-unpushed"])
        XCTAssertEqual(unpushed.pushSafety, .unpushed)
        XCTAssertTrue(unpushed.isProtectedFromCleanup)
        XCTAssertNil(unpushed.recommendedCommand)

        let detached = try XCTUnwrap(byName["wt-detached"])
        XCTAssertEqual(detached.pushSafety, .detachedHead)
        XCTAssertTrue(detached.isProtectedFromCleanup)
        XCTAssertNil(detached.recommendedCommand)

        let locked = try XCTUnwrap(byName["wt-locked"])
        XCTAssertEqual(locked.pushSafety, .pushed)
        XCTAssertTrue(locked.isLocked)
        XCTAssertTrue(locked.isProtectedFromCleanup)
        XCTAssertNil(locked.recommendedCommand)

        let packed = try XCTUnwrap(byName["wt-packed"])
        XCTAssertEqual(packed.pushSafety, .pushed)
        XCTAssertFalse(packed.isLocked)
        XCTAssertFalse(packed.isProtectedFromCleanup)
        XCTAssertEqual(packed.recommendedCommand, #"git worktree remove "$HOME/.codex/worktrees/wt-packed""#)
        XCTAssertFalse(packed.recommendedCommand?.contains("--force") == true)
    }

    func testDetectsDirtyWorkingTreeViaGitIndexAndProtectsLocalSecretFiles() throws {
        let commonGitDir = root.appendingPathComponent("repos/dirty-guard-repo/.git", isDirectory: true)
        let worktreesGitDir = commonGitDir.appendingPathComponent("worktrees", isDirectory: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/feat", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/remotes/origin/feat", isDirectory: true), withIntermediateDirectories: true)

        let pushedSHA = "3333333333333333333333333333333333333333"
        let oldDate = Date(timeIntervalSinceNow: -40 * 86_400)

        // 1. Clean pushed worktree with `.env.example` (template only -> NOT a secret) -> MUST be actionable
        let cleanGitDir = worktreesGitDir.appendingPathComponent("wt-clean", isDirectory: true)
        try FileManager.default.createDirectory(at: cleanGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/clean\n".utf8).write(to: cleanGitDir.appendingPathComponent("HEAD"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/clean"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/clean"))

        let cleanWT = home.appendingPathComponent(".codex/worktrees/wt-clean", isDirectory: true)
        try createWorktree(at: cleanWT, gitDir: cleanGitDir.path, payloadBytes: 4_096, heavyDir: nil)
        let cleanFile = cleanWT.appendingPathComponent("README.md")
        try Data("hello\n".utf8).write(to: cleanFile)
        try Data("API_KEY=placeholder\n".utf8).write(to: cleanWT.appendingPathComponent(".env.example"))
        try backdateTree(at: cleanWT, to: oldDate)
        var cleanStat = stat()
        XCTAssertEqual(lstat(cleanFile.path, &cleanStat), 0)
        try buildGitIndexV2(entries: [
            (path: "README.md", mtimeSec: UInt32(truncatingIfNeeded: cleanStat.st_mtimespec.tv_sec), size: UInt32(truncatingIfNeeded: cleanStat.st_size), mode: 0o100644, stage: 0)
        ]).write(to: cleanGitDir.appendingPathComponent("index"))

        // 2. Dirty pushed worktree (modified file + deleted file + conflict stage 2) -> MUST be protected
        let dirtyGitDir = worktreesGitDir.appendingPathComponent("wt-dirty", isDirectory: true)
        try FileManager.default.createDirectory(at: dirtyGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/dirty\n".utf8).write(to: dirtyGitDir.appendingPathComponent("HEAD"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/dirty"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/dirty"))

        let dirtyWT = home.appendingPathComponent(".codex/worktrees/wt-dirty", isDirectory: true)
        try createWorktree(at: dirtyWT, gitDir: dirtyGitDir.path, payloadBytes: 4_096, heavyDir: nil)
        let modifiedFile = dirtyWT.appendingPathComponent("app.swift")
        try Data("let x = 42 // edited\n".utf8).write(to: modifiedFile)
        try backdateTree(at: dirtyWT, to: oldDate)
        let dirtyIndexURL = dirtyGitDir.appendingPathComponent("index")
        try buildGitIndexV2(entries: [
            (path: "app.swift", mtimeSec: 1_600_000_000, size: 10, mode: 0o100644, stage: 0),
            (path: "deleted.swift", mtimeSec: 1_600_000_000, size: 20, mode: 0o100644, stage: 0),
            (path: "conflict.swift", mtimeSec: 1_600_000_000, size: 5, mode: 0o100644, stage: 2)
        ]).write(to: dirtyIndexURL)
        try backdateTree(at: dirtyGitDir, to: oldDate)
        var beforeIndexStat = stat()
        XCTAssertEqual(lstat(dirtyIndexURL.path, &beforeIndexStat), 0)

        // 3. Clean pushed worktree containing `.env.local` -> MUST be protected even when index is clean
        let secretGitDir = worktreesGitDir.appendingPathComponent("wt-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: secretGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/secret\n".utf8).write(to: secretGitDir.appendingPathComponent("HEAD"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/secret"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/secret"))

        let secretWT = home.appendingPathComponent(".codex/worktrees/wt-secret", isDirectory: true)
        try createWorktree(at: secretWT, gitDir: secretGitDir.path, payloadBytes: 4_096, heavyDir: nil)
        try Data("SECRET=1\n".utf8).write(to: secretWT.appendingPathComponent(".env.local"))
        try backdateTree(at: secretWT, to: oldDate)

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.dirtyCount, 1)
        XCTAssertEqual(report.protectedCount, 2)

        // Verify pure-POSIX read NEVER modified `.git/index` mtime
        var afterIndexStat = stat()
        XCTAssertEqual(lstat(dirtyIndexURL.path, &afterIndexStat), 0)
        XCTAssertEqual(beforeIndexStat.st_mtimespec.tv_sec, afterIndexStat.st_mtimespec.tv_sec)

        let byName = Dictionary(uniqueKeysWithValues: report.items.map { ($0.name, $0) })

        let clean = try XCTUnwrap(byName["wt-clean"])
        XCTAssertEqual(clean.workingTreeSafety, .clean)
        XCTAssertEqual(clean.uncommittedChangeCount, 0)
        XCTAssertFalse(clean.hasLocalSecrets)
        XCTAssertFalse(clean.isProtectedFromCleanup)
        XCTAssertEqual(clean.recommendedCommand, #"git worktree remove "$HOME/.codex/worktrees/wt-clean""#)

        let dirty = try XCTUnwrap(byName["wt-dirty"])
        XCTAssertEqual(dirty.workingTreeSafety, .uncommittedChanges)
        XCTAssertEqual(dirty.uncommittedChangeCount, 3)
        XCTAssertTrue(dirty.isProtectedFromCleanup)
        XCTAssertNil(dirty.recommendedCommand)

        let secret = try XCTUnwrap(byName["wt-secret"])
        XCTAssertTrue(secret.hasLocalSecrets)
        XCTAssertEqual(secret.localSecretFiles, [".env.local"])
        XCTAssertTrue(secret.isProtectedFromCleanup)
        XCTAssertNil(secret.recommendedCommand)
    }

    func testProtectsInUseWorktreeAndRecentlyActiveOrphanFromCleanupCommands() throws {
        let commonGitDir = root.appendingPathComponent("repos/live-use-repo/.git", isDirectory: true)
        let staleGitDir = commonGitDir.appendingPathComponent("worktrees/wt-in-use", isDirectory: true)
        try FileManager.default.createDirectory(at: staleGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/feat", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/remotes/origin/feat", isDirectory: true), withIntermediateDirectories: true)

        let pushedSHA = "4444444444444444444444444444444444444444"
        try Data("ref: refs/heads/feat/in-use\n".utf8).write(to: staleGitDir.appendingPathComponent("HEAD"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/in-use"))
        try Data("\(pushedSHA)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/in-use"))

        let oldDate = Date(timeIntervalSinceNow: -45 * 86_400)

        // 1. Stale pushed worktree with an active process inside a subdirectory -> MUST be protected
        let inUseWT = home.appendingPathComponent(".claude/worktrees/wt-in-use", isDirectory: true)
        try createWorktree(at: inUseWT, gitDir: staleGitDir.path, payloadBytes: 4_096, heavyDir: nil)
        try backdateTree(at: inUseWT, to: oldDate)

        // 2. Stale orphaned worktree ALSO currently in use by a shell/agent -> MUST be protected
        let inUseOrphanWT = home.appendingPathComponent(".codex/worktrees/orphan-in-use", isDirectory: true)
        try createWorktree(
            at: inUseOrphanWT,
            gitDir: root.appendingPathComponent("repos/gone/.git/worktrees/orphan-in-use").path,
            payloadBytes: 4_096,
            heavyDir: nil
        )
        try backdateTree(at: inUseOrphanWT, to: oldDate)

        // 3. Recently active orphaned worktree (0 days inactive, no active process) -> MUST be protected
        let recentOrphanWT = home.appendingPathComponent(".cursor/worktrees/orphan-recent", isDirectory: true)
        try createWorktree(
            at: recentOrphanWT,
            gitDir: root.appendingPathComponent("repos/gone/.git/worktrees/orphan-recent").path,
            payloadBytes: 4_096,
            heavyDir: nil
        )

        let report = WorktreeAuditor().audit(
            homeDirectory: home,
            activeProcessWorkingDirectories: [
                inUseWT.appendingPathComponent("packages/web").path,
                inUseOrphanWT.path
            ]
        )
        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.inUseCount, 2)
        XCTAssertEqual(report.protectedCount, 3)

        let byName = Dictionary(uniqueKeysWithValues: report.items.map { ($0.name, $0) })

        let inUse = try XCTUnwrap(byName["wt-in-use"])
        XCTAssertTrue(inUse.isInUseByProcess)
        XCTAssertEqual(inUse.activeProcessCount, 1)
        XCTAssertTrue(inUse.isProtectedFromCleanup)
        XCTAssertNil(inUse.recommendedCommand)

        let inUseOrphan = try XCTUnwrap(byName["orphan-in-use"])
        XCTAssertEqual(inUseOrphan.status, .orphaned)
        XCTAssertTrue(inUseOrphan.isInUseByProcess)
        XCTAssertTrue(inUseOrphan.isProtectedFromCleanup)
        XCTAssertNil(inUseOrphan.recommendedCommand)

        let recentOrphan = try XCTUnwrap(byName["orphan-recent"])
        XCTAssertEqual(recentOrphan.status, .orphaned)
        XCTAssertTrue(recentOrphan.isRecentlyActiveOrphan)
        XCTAssertTrue(recentOrphan.isProtectedFromCleanup)
        XCTAssertNil(recentOrphan.recommendedCommand)
    }

    func testDetectsDirtyWorkingTreeViaGitIndexV4PrefixCompression() throws {
        let commonGitDir = root.appendingPathComponent("repos/v4-repo/.git", isDirectory: true)
        let wtGitDir = commonGitDir.appendingPathComponent("worktrees/wt-v4", isDirectory: true)
        try FileManager.default.createDirectory(at: wtGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/heads/feat", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: commonGitDir.appendingPathComponent("refs/remotes/origin/feat", isDirectory: true), withIntermediateDirectories: true)

        let sha = "5555555555555555555555555555555555555555"
        try Data("ref: refs/heads/feat/v4\n".utf8).write(to: wtGitDir.appendingPathComponent("HEAD"))
        try Data("\(sha)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/heads/feat/v4"))
        try Data("\(sha)\n".utf8).write(to: commonGitDir.appendingPathComponent("refs/remotes/origin/feat/v4"))

        let wt = home.appendingPathComponent(".codex/worktrees/wt-v4", isDirectory: true)
        try createWorktree(at: wt, gitDir: wtGitDir.path, payloadBytes: 4_096, heavyDir: nil)
        let srcDir = wt.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let fileA = srcDir.appendingPathComponent("alpha.swift")
        let fileB = srcDir.appendingPathComponent("beta.swift")
        try Data("a\n".utf8).write(to: fileA)
        try Data("b-modified\n".utf8).write(to: fileB)
        try backdateTree(at: wt, to: Date(timeIntervalSinceNow: -35 * 86_400))

        var statA = stat()
        XCTAssertEqual(lstat(fileA.path, &statA), 0)

        // Build DIRC v4 index: entry 0 = "src/alpha.swift" (clean), entry 1 = strip 11 ("alpha.swift") + "beta.swift" (size mismatch)
        var bytes: [UInt8] = [0x44, 0x49, 0x52, 0x43] // DIRC
        appendUInt32BE(&bytes, 4) // version 4
        appendUInt32BE(&bytes, 2) // 2 entries

        // Entry 0: src/alpha.swift
        appendIndexEntryFixed(&bytes, mtimeSec: UInt32(truncatingIfNeeded: statA.st_mtimespec.tv_sec), size: UInt32(truncatingIfNeeded: statA.st_size), mode: 0o100644, stage: 0)
        bytes.append(0) // strip 0
        bytes.append(contentsOf: "src/alpha.swift".utf8)
        bytes.append(0)

        // Entry 1: strip 11 chars ("alpha.swift") -> "src/" + "beta.swift"
        appendIndexEntryFixed(&bytes, mtimeSec: 1_600_000_000, size: 1, mode: 0o100644, stage: 0)
        bytes.append(11) // strip 11
        bytes.append(contentsOf: "beta.swift".utf8)
        bytes.append(0)

        try Data(bytes).write(to: wtGitDir.appendingPathComponent("index"))

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        let item = try XCTUnwrap(report.items.first)
        XCTAssertEqual(item.workingTreeSafety, .uncommittedChanges)
        XCTAssertEqual(item.uncommittedChangeCount, 1)
        XCTAssertTrue(item.isProtectedFromCleanup)
        XCTAssertNil(item.recommendedCommand)
    }

    func testOrphanedWorktreeNeverEmitsRmRf() throws {
        let missingGitDir = root.appendingPathComponent("repos/gone-repo/.git/worktrees/orphan-check").path
        let orphanWT = home.appendingPathComponent(".claude/worktrees/orphan-check", isDirectory: true)
        try createWorktree(at: orphanWT, gitDir: missingGitDir, payloadBytes: 4_096, heavyDir: nil)
        try backdateTree(at: orphanWT, to: Date(timeIntervalSinceNow: -40 * 86_400))

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        let orphan = try XCTUnwrap(report.items.first)
        XCTAssertEqual(orphan.status, .orphaned)
        let command = try XCTUnwrap(orphan.recommendedCommand)
        XCTAssertTrue(command.hasPrefix("git worktree prune --dry-run && ls -la "))
        XCTAssertFalse(command.contains("rm -rf"))
        XCTAssertFalse(command.contains("--force"))
    }

    func testZeroSyscallHeavyArtifactBloatAndPerRepoParallelAggregation() throws {
        let commonGitDir = root.appendingPathComponent("repos/monorepo-blackhole/.git", isDirectory: true)
        let wt1Git = commonGitDir.appendingPathComponent("worktrees/wt-1", isDirectory: true)
        let wt2Git = commonGitDir.appendingPathComponent("worktrees/wt-2", isDirectory: true)
        try FileManager.default.createDirectory(at: wt1Git, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wt2Git, withIntermediateDirectories: true)
        try Data("ref: refs/heads/feat/one\n".utf8).write(to: wt1Git.appendingPathComponent("HEAD"))
        try Data("ref: refs/heads/feat/two\n".utf8).write(to: wt2Git.appendingPathComponent("HEAD"))

        let wt1 = home.appendingPathComponent(".codex/worktrees/wt-1", isDirectory: true)
        try createWorktree(at: wt1, gitDir: wt1Git.path, payloadBytes: 32_768, heavyDir: "node_modules")
        let sourceFile = wt1.appendingPathComponent("src/index.ts")
        try FileManager.default.createDirectory(at: sourceFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x22, count: 4_096).write(to: sourceFile)

        let wt2 = home.appendingPathComponent("conductor/workspaces/monorepo-blackhole/wt-2", isDirectory: true)
        try createWorktree(at: wt2, gitDir: wt2Git.path, payloadBytes: 24_576, heavyDir: "target")

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        XCTAssertEqual(report.totalWorktreeCount, 2)
        XCTAssertEqual(report.repositories.count, 1)
        let repoSummary = try XCTUnwrap(report.repositories.first)
        XCTAssertEqual(repoSummary.repoName, "monorepo-blackhole")
        XCTAssertEqual(repoSummary.worktreeCount, 2)
        XCTAssertEqual(repoSummary.tools, [.codex, .conductor])
        XCTAssertEqual(repoSummary.totalAllocatedBytes, report.totalAllocatedBytes)
        XCTAssertEqual(repoSummary.heavyArtifactAllocatedBytes, report.totalHeavyArtifactAllocatedBytes)
        XCTAssertGreaterThan(report.totalHeavyArtifactAllocatedBytes, 0)
        XCTAssertLessThan(report.totalHeavyArtifactAllocatedBytes, report.totalAllocatedBytes)

        let wt1Item = try XCTUnwrap(report.items.first(where: { $0.name == "wt-1" }))
        XCTAssertGreaterThan(wt1Item.heavyArtifactAllocatedBytes, 0)
        XCTAssertGreaterThan(wt1Item.checkoutAllocatedBytes, 0)
        XCTAssertEqual(wt1Item.heavyArtifactAllocatedBytes + wt1Item.checkoutAllocatedBytes, wt1Item.allocatedBytes)
    }

    func testReverseDiscoversRepoLocalClaudeWorktreesDanglingGitdirEntriesAndCodexHome() throws {
        let projectRoot = root.appendingPathComponent("workspace/saas-core", isDirectory: true)
        let commonGitDir = projectRoot.appendingPathComponent(".git", isDirectory: true)
        let codexEntryGitDir = commonGitDir.appendingPathComponent("worktrees/codex-thread", isDirectory: true)
        let repoLocalClaudeGitDir = commonGitDir.appendingPathComponent("worktrees/claude-in-repo", isDirectory: true)
        let deletedEntryGitDir = commonGitDir.appendingPathComponent("worktrees/deleted-wt", isDirectory: true)
        try FileManager.default.createDirectory(at: codexEntryGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoLocalClaudeGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: deletedEntryGitDir, withIntermediateDirectories: true)

        try Data("ref: refs/heads/codex/api\n".utf8).write(to: codexEntryGitDir.appendingPathComponent("HEAD"))
        try Data("ref: refs/heads/worktree-ui\n".utf8).write(to: repoLocalClaudeGitDir.appendingPathComponent("HEAD"))

        // 1. Custom CODEX_HOME with 2-level nested layout: $CODEX_HOME/worktrees/<thread>/<repo>
        let customCodexHome = root.appendingPathComponent("custom-codex-home", isDirectory: true)
        let codexWT = customCodexHome.appendingPathComponent("worktrees/thread-99/saas-core", isDirectory: true)
        try createWorktree(at: codexWT, gitDir: codexEntryGitDir.path, payloadBytes: 8_192, heavyDir: "node_modules")
        try Data("\(codexWT.path)/.git\n".utf8).write(to: codexEntryGitDir.appendingPathComponent("gitdir"))

        // 2. Repo-local Claude Code worktree (<repo>/.claude/worktrees/<name>) NOT under ~/.claude/worktrees
        let repoLocalClaudeWT = projectRoot.appendingPathComponent(".claude/worktrees/claude-in-repo", isDirectory: true)
        try createWorktree(at: repoLocalClaudeWT, gitDir: repoLocalClaudeGitDir.path, payloadBytes: 16_384, heavyDir: ".next")
        try Data("\(repoLocalClaudeWT.path)/.git\n".utf8).write(to: repoLocalClaudeGitDir.appendingPathComponent("gitdir"))

        // 3. Dangling `.git/worktrees/deleted-wt/gitdir` pointing to a folder deleted outside Git
        let missingWTPath = projectRoot.appendingPathComponent(".claude/worktrees/already-trashed/.git").path
        try Data("\(missingWTPath)\n".utf8).write(to: deletedEntryGitDir.appendingPathComponent("gitdir"))

        let report = WorktreeAuditor().audit(
            homeDirectory: home,
            environment: ["CODEX_HOME": customCodexHome.path],
            activeProcessWorkingDirectories: []
        )
        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.totalWorktreeCount, 2)
        XCTAssertEqual(report.danglingMetadataCount, 1)

        let tools = Set(report.items.map(\.tool))
        XCTAssertEqual(tools, [.codex, .claudeCode])
        XCTAssertTrue(report.items.contains(where: { $0.name == "claude-in-repo" && $0.tool == .claudeCode }))
        XCTAssertEqual(report.repositories.first?.repoName, "saas-core")
        XCTAssertEqual(report.repositories.first?.worktreeCount, 2)
    }

    func testAuditRepositoryFindsExternalAndRepoLocalLinkedWorktreesForSelectedProject() throws {
        let projectRoot = root.appendingPathComponent("projects/flagship-app", isDirectory: true)
        let commonGitDir = projectRoot.appendingPathComponent(".git", isDirectory: true)
        let extCursorGitDir = commonGitDir.appendingPathComponent("worktrees/ext-cursor", isDirectory: true)
        let localClaudeGitDir = commonGitDir.appendingPathComponent("worktrees/local-claude", isDirectory: true)
        try FileManager.default.createDirectory(at: extCursorGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: localClaudeGitDir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/cursor/perf\n".utf8).write(to: extCursorGitDir.appendingPathComponent("HEAD"))
        try Data("ref: refs/heads/claude/fix\n".utf8).write(to: localClaudeGitDir.appendingPathComponent("HEAD"))

        let externalCursorWT = home.appendingPathComponent(".cursor/worktrees/flagship-app/ext-cursor", isDirectory: true)
        try createWorktree(at: externalCursorWT, gitDir: extCursorGitDir.path, payloadBytes: 12_288, heavyDir: "DerivedData")
        try Data("\(externalCursorWT.path)/.git\n".utf8).write(to: extCursorGitDir.appendingPathComponent("gitdir"))

        let localClaudeWT = projectRoot.appendingPathComponent(".claude/worktrees/local-claude", isDirectory: true)
        try createWorktree(at: localClaudeWT, gitDir: localClaudeGitDir.path, payloadBytes: 8_192, heavyDir: "node_modules")
        try Data("\(localClaudeWT.path)/.git\n".utf8).write(to: localClaudeGitDir.appendingPathComponent("gitdir"))

        // Orphaned repo-local `.worktrees/orphan-local` whose `.git/worktrees` entry was removed
        let orphanLocalWT = projectRoot.appendingPathComponent(".worktrees/orphan-local", isDirectory: true)
        try createWorktree(
            at: orphanLocalWT,
            gitDir: commonGitDir.appendingPathComponent("worktrees/gone-entry").path,
            payloadBytes: 4_096,
            heavyDir: ".venv"
        )

        let projectReport = WorktreeAuditor().auditRepository(
            at: projectRoot,
            homeDirectory: home,
            activeProcessWorkingDirectories: []
        )
        XCTAssertEqual(projectReport.freedBytes, 0)
        XCTAssertEqual(projectReport.totalWorktreeCount, 3)
        XCTAssertEqual(projectReport.orphanedCount, 1)
        XCTAssertEqual(Set(projectReport.items.map(\.name)), ["ext-cursor", "local-claude", "orphan-local"])
        XCTAssertGreaterThan(projectReport.totalHeavyArtifactAllocatedBytes, 0)

        // Symlinked project root must be rejected safely with 0 items
        let symlinkProject = root.appendingPathComponent("project-symlink")
        try FileManager.default.createSymbolicLink(at: symlinkProject, withDestinationURL: projectRoot)
        let rejected = WorktreeAuditor().auditRepository(
            at: symlinkProject,
            homeDirectory: home,
            activeProcessWorkingDirectories: []
        )
        XCTAssertEqual(rejected.totalWorktreeCount, 0)
    }

    func testSymlinkedWorktreeAndNestedRepoLayoutAreHandledSafely() throws {
        let outside = root.appendingPathComponent("outside-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("gitdir: /nonexistent/.git/worktrees/x\n".utf8).write(to: outside.appendingPathComponent(".git"))
        try Data(repeating: 0x41, count: 8_192).write(to: outside.appendingPathComponent("secret.bin"))

        let codexRoot = home.appendingPathComponent(".codex/worktrees", isDirectory: true)
        try FileManager.default.createDirectory(at: codexRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: codexRoot.appendingPathComponent("symlink-wt"),
            withDestinationURL: outside
        )

        // Nested layout: ~/conductor/workspaces/<repo>/<workspace>
        let nestedWT = home.appendingPathComponent("conductor/workspaces/my-repo/ws-1", isDirectory: true)
        let missingGitDir = root.appendingPathComponent("repos/my-repo/.git/worktrees/ws-1").path
        try createWorktree(at: nestedWT, gitDir: missingGitDir, payloadBytes: 4_096, heavyDir: nil)

        let report = WorktreeAuditor().audit(homeDirectory: home, activeProcessWorkingDirectories: [])
        XCTAssertEqual(report.totalWorktreeCount, 1)
        XCTAssertEqual(report.items.first?.tool, .conductor)
        XCTAssertEqual(report.items.first?.name, "ws-1")
        XCTAssertFalse(report.items.contains(where: { $0.name == "symlink-wt" }))
    }

    func testDemoAndAnonymizedWorktreeAuditPreserveReadOnlyContract() {
        let demo = WorktreeAuditReport.demo()
        XCTAssertEqual(demo.freedBytes, 0)
        XCTAssertEqual(demo.totalWorktreeCount, 4)
        XCTAssertEqual(demo.orphanedCount, 1)
        XCTAssertEqual(demo.staleCount, 2)
        XCTAssertEqual(demo.protectedCount, 2)
        XCTAssertEqual(demo.dirtyCount, 1)
        XCTAssertEqual(demo.inUseCount, 1)
        XCTAssertEqual(demo.danglingMetadataCount, 1)
        XCTAssertGreaterThan(demo.protectedAllocatedBytes, 0)
        XCTAssertGreaterThan(demo.totalHeavyArtifactAllocatedBytes, 0)
        XCTAssertEqual(demo.repositories.count, 3)
        XCTAssertEqual(demo.repositories.first?.repoName, "demo-web-app")
        XCTAssertEqual(demo.repositories.first?.worktreeCount, 2)
        XCTAssertEqual(demo.activeCount, 1)
        XCTAssertTrue(demo.items.contains(where: { $0.recommendedCommand != nil }))
        XCTAssertTrue(demo.items.allSatisfy { !($0.recommendedCommand?.contains("rm -rf") ?? false) })

        let anon = demo.anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        XCTAssertEqual(anon.totalAllocatedBytes, demo.totalAllocatedBytes)
        XCTAssertEqual(anon.totalHeavyArtifactAllocatedBytes, demo.totalHeavyArtifactAllocatedBytes)
        XCTAssertEqual(anon.protectedCount, demo.protectedCount)
        XCTAssertEqual(anon.dirtyCount, demo.dirtyCount)
        XCTAssertEqual(anon.inUseCount, demo.inUseCount)
        XCTAssertEqual(anon.repositories.count, 3)
        XCTAssertEqual(anon.repositories.first?.repoName, "repo-1")
        XCTAssertEqual(anon.repositories.first?.worktreeCount, 2)
        XCTAssertTrue(anon.items.allSatisfy { $0.path.hasPrefix("~/…/worktree-") && $0.recommendedCommand == nil })
        XCTAssertTrue(anon.items.allSatisfy { !$0.localSecretFiles.contains(".env.local") })
    }

    func testHeadlessCLIWorktreesJSONMarkdownAndTextOutput() throws {
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["ai-storage-map", "--worktrees"]))

        let jsonRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--json"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(jsonRun.exitCode, 0)
        let payload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: try XCTUnwrap(jsonRun.stdout.data(using: .utf8))
        )
        let wt = try XCTUnwrap(payload.worktreeAudit)
        XCTAssertEqual(wt.freedBytes, 0)
        XCTAssertEqual(wt.totalWorktreeCount, 4)
        XCTAssertEqual(wt.orphanedCount, 1)
        XCTAssertEqual(wt.protectedCount, 2)
        XCTAssertEqual(wt.dirtyCount, 1)
        XCTAssertEqual(wt.inUseCount, 1)
        XCTAssertEqual(wt.repositories.count, 3)
        XCTAssertGreaterThan(wt.totalHeavyArtifactAllocatedBytes, 0)

        let anonRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--anonymize", "--json"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(anonRun.exitCode, 0)
        let anonPayload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: try XCTUnwrap(anonRun.stdout.data(using: .utf8))
        )
        let anonWT = try XCTUnwrap(anonPayload.worktreeAudit)
        XCTAssertTrue(anonWT.items.allSatisfy { $0.recommendedCommand == nil })
        XCTAssertTrue(anonWT.repositories.allSatisfy { $0.repoName.hasPrefix("repo-") })

        let mdRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--markdown"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(mdRun.exitCode, 0)
        XCTAssertTrue(mdRun.stdout.contains("## AI Agent Git Worktree Audit (Read-Only)"))
        XCTAssertTrue(mdRun.stdout.contains("Duplicated Build / Deps Bloat"))
        XCTAssertTrue(mdRun.stdout.contains("### Parallel Worktrees by Repository"))
        XCTAssertTrue(mdRun.stdout.contains("Protected (In-Use / Uncommitted / Local .env / Unpushed / Locked)"))
        XCTAssertTrue(mdRun.stdout.contains("uncommitted(3)"))
        XCTAssertTrue(mdRun.stdout.contains("in-use(2)"))
        XCTAssertTrue(mdRun.stdout.contains("git worktree remove"))
        XCTAssertFalse(mdRun.stdout.contains("rm -rf"))

        let textRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--text"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(textRun.exitCode, 0)
        XCTAssertTrue(textRun.stdout.contains("AI Agent Worktrees (Read-Only, 0 B freed)"))
        XCTAssertTrue(textRun.stdout.contains("Build/Deps Bloat:"))
        XCTAssertTrue(textRun.stdout.contains("Protected (In-Use/Dirty/Unpushed/Locked): 2"))
        XCTAssertTrue(textRun.stdout.contains("[dirty: 1, in-use: 1]"))
    }

    func testRecommendedCommandsScriptCombinesActionableCommandsAndOmitsWhenAnonymized() throws {
        let demo = WorktreeAuditReport.demo()
        XCTAssertEqual(demo.actionableItems.count, 2)

        let script = try XCTUnwrap(demo.recommendedCommandsScript)
        let lines = script.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("git worktree prune --dry-run && ls -la "))
        XCTAssertTrue(lines[1].hasPrefix("git worktree remove "))
        XCTAssertFalse(script.contains("rm -rf"))

        XCTAssertNil(demo.anonymized().recommendedCommandsScript)
    }

    private func buildGitIndexV2(
        entries: [(path: String, mtimeSec: UInt32, size: UInt32, mode: UInt32, stage: UInt16)]
    ) -> Data {
        var bytes: [UInt8] = [0x44, 0x49, 0x52, 0x43] // "DIRC"
        appendUInt32BE(&bytes, 2)
        appendUInt32BE(&bytes, UInt32(entries.count))
        for entry in entries {
            let start = bytes.count
            appendIndexEntryFixed(&bytes, mtimeSec: entry.mtimeSec, size: entry.size, mode: entry.mode, stage: entry.stage)
            bytes.append(contentsOf: entry.path.utf8)
            bytes.append(0)
            let len = bytes.count - start
            let rem = len % 8
            if rem != 0 {
                bytes.append(contentsOf: repeatElement(UInt8(0), count: 8 - rem))
            }
        }
        return Data(bytes)
    }

    private func appendIndexEntryFixed(
        _ bytes: inout [UInt8],
        mtimeSec: UInt32,
        size: UInt32,
        mode: UInt32,
        stage: UInt16
    ) {
        appendUInt32BE(&bytes, mtimeSec) // ctime sec
        appendUInt32BE(&bytes, 0)        // ctime nsec
        appendUInt32BE(&bytes, mtimeSec) // mtime sec
        appendUInt32BE(&bytes, 0)        // mtime nsec
        appendUInt32BE(&bytes, 0)        // dev
        appendUInt32BE(&bytes, 0)        // ino
        appendUInt32BE(&bytes, mode)     // mode
        appendUInt32BE(&bytes, 0)        // uid
        appendUInt32BE(&bytes, 0)        // gid
        appendUInt32BE(&bytes, size)     // file size
        bytes.append(contentsOf: repeatElement(UInt8(0x11), count: 20)) // SHA-1
        let flags: UInt16 = (stage & 0x3) << 12
        bytes.append(UInt8((flags >> 8) & 0xff))
        bytes.append(UInt8(flags & 0xff))
    }

    private func appendUInt32BE(_ bytes: inout [UInt8], _ value: UInt32) {
        bytes.append(UInt8((value >> 24) & 0xff))
        bytes.append(UInt8((value >> 16) & 0xff))
        bytes.append(UInt8((value >> 8) & 0xff))
        bytes.append(UInt8(value & 0xff))
    }

    private func createWorktree(at dir: URL, gitDir: String, payloadBytes: Int, heavyDir: String?) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("gitdir: \(gitDir)\n".utf8).write(to: dir.appendingPathComponent(".git"))
        if let heavyDir {
            let sub = dir.appendingPathComponent(heavyDir, isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(repeating: 0x5A, count: payloadBytes).write(to: sub.appendingPathComponent("bundle.bin"))
        } else {
            try Data(repeating: 0x5A, count: payloadBytes).write(to: dir.appendingPathComponent("index.bin"))
        }
    }

    private func backdateTree(at dir: URL, to date: Date) throws {
        let attrs: [FileAttributeKey: Any] = [.modificationDate: date]
        let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            try FileManager.default.setAttributes(attrs, ofItemAtPath: url.path)
            var times = [
                timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0),
                timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0)
            ]
            utimensat(AT_FDCWD, url.path, &times, AT_SYMLINK_NOFOLLOW)
        }
        try FileManager.default.setAttributes(attrs, ofItemAtPath: dir.path)
    }
}
