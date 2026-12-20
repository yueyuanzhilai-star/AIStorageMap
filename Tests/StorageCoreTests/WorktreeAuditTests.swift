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

        // Ordering: orphaned first, then stale, then active
        XCTAssertEqual(report.items.map(\.status), [.orphaned, .stale, .active])

        let orphan = report.items[0]
        XCTAssertEqual(orphan.tool, .codex)
        XCTAssertEqual(orphan.parentRepoName, "deleted-repo")
        XCTAssertNil(orphan.branch)
        XCTAssertEqual(orphan.pushSafety, .unknown)
        XCTAssertEqual(orphan.heavyArtifactDirs, [".venv"])
        XCTAssertEqual(orphan.recommendedCommand, #"git worktree prune --dry-run && ls -la "$HOME/.codex/worktrees/orphan-wt""#)

        let stale = report.items[1]
        XCTAssertEqual(stale.tool, .cursor)
        XCTAssertEqual(stale.parentRepoName, "demo-service")
        XCTAssertEqual(stale.branch, "chore/old-cache")
        XCTAssertEqual(stale.pushSafety, .pushed)
        XCTAssertFalse(stale.isLocked)
        XCTAssertGreaterThanOrEqual(stale.inactiveDays, 44)
        XCTAssertEqual(stale.heavyArtifactDirs, [".build"])
        XCTAssertEqual(stale.recommendedCommand, #"git worktree remove "$HOME/.cursor/worktrees/stale-wt""#)

        let active = report.items[2]
        XCTAssertEqual(active.tool, .claudeCode)
        XCTAssertEqual(active.branch, "feat/live-ui")
        XCTAssertEqual(active.pushSafety, .unpushed)
        XCTAssertEqual(active.heavyArtifactDirs, ["node_modules"])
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
        XCTAssertGreaterThan(demo.protectedAllocatedBytes, 0)
        XCTAssertEqual(demo.activeCount, 1)
        XCTAssertTrue(demo.items.contains(where: { $0.recommendedCommand != nil }))
        XCTAssertTrue(demo.items.allSatisfy { !($0.recommendedCommand?.contains("rm -rf") ?? false) })

        let anon = demo.anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        XCTAssertEqual(anon.totalAllocatedBytes, demo.totalAllocatedBytes)
        XCTAssertEqual(anon.protectedCount, demo.protectedCount)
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

        let anonRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--anonymize", "--json"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(anonRun.exitCode, 0)
        let anonPayload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: try XCTUnwrap(anonRun.stdout.data(using: .utf8))
        )
        XCTAssertTrue(try XCTUnwrap(anonPayload.worktreeAudit).items.allSatisfy { $0.recommendedCommand == nil })

        let mdRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--markdown"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(mdRun.exitCode, 0)
        XCTAssertTrue(mdRun.stdout.contains("## AI Agent Git Worktree Audit (Read-Only)"))
        XCTAssertTrue(mdRun.stdout.contains("Protected (Unpushed / Detached / Locked)"))
        XCTAssertTrue(mdRun.stdout.contains("git worktree remove"))
        XCTAssertFalse(mdRun.stdout.contains("rm -rf"))

        let textRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--text"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(textRun.exitCode, 0)
        XCTAssertTrue(textRun.stdout.contains("AI Agent Worktrees (Read-Only, 0 B freed)"))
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
