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

        // 3. Orphaned Codex worktree (gitdir does not exist)
        let missingGitDir = root.appendingPathComponent("repos/deleted-repo/.git/worktrees/orphan-wt").path
        let orphanWT = home.appendingPathComponent(".codex/worktrees/orphan-wt", isDirectory: true)
        try createWorktree(at: orphanWT, gitDir: missingGitDir, payloadBytes: 12_288, heavyDir: ".venv")

        // 4. Plain non-worktree directory (must be ignored)
        let plainDir = home.appendingPathComponent(".codex/worktrees/not-a-worktree", isDirectory: true)
        try FileManager.default.createDirectory(at: plainDir, withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: 4_096).write(to: plainDir.appendingPathComponent("readme.txt"))

        let report = WorktreeAuditor().audit(homeDirectory: home)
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

        let report = WorktreeAuditor().audit(homeDirectory: home)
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

    func testOrphanedWorktreeNeverEmitsRmRf() throws {
        let missingGitDir = root.appendingPathComponent("repos/gone-repo/.git/worktrees/orphan-check").path
        let orphanWT = home.appendingPathComponent(".claude/worktrees/orphan-check", isDirectory: true)
        try createWorktree(at: orphanWT, gitDir: missingGitDir, payloadBytes: 4_096, heavyDir: nil)

        let report = WorktreeAuditor().audit(homeDirectory: home)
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

        let report = WorktreeAuditor().audit(homeDirectory: home)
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
            environment: ["CODEX_HOME": customCodexHome.path]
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

        let projectReport = WorktreeAuditor().auditRepository(at: projectRoot, homeDirectory: home)
        XCTAssertEqual(projectReport.freedBytes, 0)
        XCTAssertEqual(projectReport.totalWorktreeCount, 3)
        XCTAssertEqual(projectReport.orphanedCount, 1)
        XCTAssertEqual(Set(projectReport.items.map(\.name)), ["ext-cursor", "local-claude", "orphan-local"])
        XCTAssertGreaterThan(projectReport.totalHeavyArtifactAllocatedBytes, 0)

        // Symlinked project root must be rejected safely with 0 items
        let symlinkProject = root.appendingPathComponent("project-symlink")
        try FileManager.default.createSymbolicLink(at: symlinkProject, withDestinationURL: projectRoot)
        let rejected = WorktreeAuditor().auditRepository(at: symlinkProject, homeDirectory: home)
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

        let report = WorktreeAuditor().audit(homeDirectory: home)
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
        XCTAssertEqual(demo.protectedCount, 1)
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
        XCTAssertEqual(anon.repositories.count, 3)
        XCTAssertEqual(anon.repositories.first?.repoName, "repo-1")
        XCTAssertEqual(anon.repositories.first?.worktreeCount, 2)
        XCTAssertTrue(anon.items.allSatisfy { $0.path.hasPrefix("~/…/worktree-") && $0.recommendedCommand == nil })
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
        XCTAssertEqual(wt.protectedCount, 1)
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
        XCTAssertTrue(mdRun.stdout.contains("Protected (Unpushed / Detached / Locked)"))
        XCTAssertTrue(mdRun.stdout.contains("git worktree remove"))
        XCTAssertFalse(mdRun.stdout.contains("rm -rf"))

        let textRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--text"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(textRun.exitCode, 0)
        XCTAssertTrue(textRun.stdout.contains("AI Agent Worktrees (Read-Only, 0 B freed)"))
        XCTAssertTrue(textRun.stdout.contains("Build/Deps Bloat:"))
        XCTAssertTrue(textRun.stdout.contains("Protected (Unpushed/Locked): 1"))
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
