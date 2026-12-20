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
        let repoGitDir = root.appendingPathComponent("repos/demo-service/.git/worktrees", isDirectory: true)
        let activeGitDir = repoGitDir.appendingPathComponent("active-wt", isDirectory: true)
        let staleGitDir = repoGitDir.appendingPathComponent("stale-wt", isDirectory: true)
        try FileManager.default.createDirectory(at: activeGitDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staleGitDir, withIntermediateDirectories: true)

        try Data("ref: refs/heads/feat/live-ui\n".utf8).write(to: activeGitDir.appendingPathComponent("HEAD"))
        try Data("abcdef1234567890abcdef1234567890abcdef12\n".utf8).write(to: staleGitDir.appendingPathComponent("HEAD"))

        // 1. Active Claude Code worktree
        let activeWT = home.appendingPathComponent(".claude/worktrees/active-wt", isDirectory: true)
        try createWorktree(at: activeWT, gitDir: activeGitDir.path, payloadBytes: 8_192, heavyDir: "node_modules")

        // 2. Stale Cursor worktree (45 days old)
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
        XCTAssertGreaterThan(report.totalAllocatedBytes, 0)
        XCTAssertGreaterThan(report.orphanedAllocatedBytes, 0)
        XCTAssertGreaterThan(report.staleAllocatedBytes, 0)

        // Ordering: orphaned first, then stale, then active
        XCTAssertEqual(report.items.map(\.status), [.orphaned, .stale, .active])

        let orphan = report.items[0]
        XCTAssertEqual(orphan.tool, .codex)
        XCTAssertEqual(orphan.parentRepoName, "deleted-repo")
        XCTAssertNil(orphan.branch)
        XCTAssertEqual(orphan.heavyArtifactDirs, [".venv"])
        XCTAssertEqual(orphan.recommendedCommand, #"git worktree prune && rm -rf "$HOME/.codex/worktrees/orphan-wt""#)

        let stale = report.items[1]
        XCTAssertEqual(stale.tool, .cursor)
        XCTAssertEqual(stale.parentRepoName, "demo-service")
        XCTAssertEqual(stale.branch, "detached@abcdef1")
        XCTAssertGreaterThanOrEqual(stale.inactiveDays, 44)
        XCTAssertEqual(stale.heavyArtifactDirs, [".build"])
        XCTAssertEqual(stale.recommendedCommand, #"git worktree remove "$HOME/.cursor/worktrees/stale-wt""#)

        let active = report.items[2]
        XCTAssertEqual(active.tool, .claudeCode)
        XCTAssertEqual(active.branch, "feat/live-ui")
        XCTAssertEqual(active.heavyArtifactDirs, ["node_modules"])
        XCTAssertNil(active.recommendedCommand)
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
        XCTAssertEqual(demo.activeCount, 1)
        XCTAssertTrue(demo.items.contains(where: { $0.recommendedCommand != nil }))

        let anon = demo.anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        XCTAssertEqual(anon.totalAllocatedBytes, demo.totalAllocatedBytes)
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
        XCTAssertTrue(mdRun.stdout.contains("git worktree remove"))

        let textRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--worktrees", "--text"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(textRun.exitCode, 0)
        XCTAssertTrue(textRun.stdout.contains("AI Agent Worktrees (Read-Only, 0 B freed)"))
    }

    func testRecommendedCommandsScriptCombinesActionableCommandsAndOmitsWhenAnonymized() throws {
        let demo = WorktreeAuditReport.demo()
        XCTAssertEqual(demo.actionableItems.count, 3)

        let script = try XCTUnwrap(demo.recommendedCommandsScript)
        let lines = script.split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix("git worktree prune && rm -rf "))
        XCTAssertTrue(lines[1].hasPrefix("git worktree remove "))
        XCTAssertTrue(lines[2].hasPrefix("git worktree remove "))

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
