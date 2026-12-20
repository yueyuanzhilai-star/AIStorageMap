import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class RuntimeVersionAuditTests: XCTestCase {
    private func makeIsolatedTempHome() throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-runtime-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(raw.path, &resolved) != nil else { return raw }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func writeFile(_ url: URL, size: Int, mtime: Date? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: size).write(to: url)
        if let mtime {
            try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        }
    }

    func testClaudeCodeVersionsProtectActiveSymlinkAndRunningBinary() throws {
        let home = try makeIsolatedTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let now = Date()
        let oldDate = now.addingTimeInterval(-10 * 86_400)
        let midDate = now.addingTimeInterval(-4 * 86_400)
        let newDate = now.addingTimeInterval(-3600)

        let versionsDir = home.appendingPathComponent(".local/share/claude/versions", isDirectory: true)
        let oldBin = versionsDir.appendingPathComponent("2.1.100")
        let runningBin = versionsDir.appendingPathComponent("2.1.104")
        let activeBin = versionsDir.appendingPathComponent("2.1.110")

        try writeFile(oldBin, size: 8192, mtime: oldDate)
        try writeFile(runningBin, size: 8192, mtime: midDate)
        try writeFile(activeBin, size: 8192, mtime: newDate)

        // Create ~/.local/bin/claude -> ~/.local/share/claude/versions/2.1.110
        let binDir = home.appendingPathComponent(".local/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: binDir.appendingPathComponent("claude").path,
            withDestinationPath: activeBin.path
        )

        let report = RuntimeVersionAuditor().audit(
            homeDirectory: home,
            now: now,
            environment: [:],
            activeProcessExecutablePaths: [runningBin.path]
        )

        XCTAssertEqual(report.freedBytes, 0)
        XCTAssertEqual(report.totalCount, 3)
        XCTAssertEqual(report.protectedCount, 2)
        XCTAssertEqual(report.staleVersionCount, 1)
        XCTAssertEqual(report.inUseCount, 1)

        let byName = Dictionary(uniqueKeysWithValues: report.items.map { ($0.name, $0) })
        XCTAssertEqual(byName["2.1.110"]?.status, .activeSymlink)
        XCTAssertEqual(byName["2.1.110"]?.isProtected, true)
        XCTAssertNil(byName["2.1.110"]?.inspectCommand)

        XCTAssertEqual(byName["2.1.104"]?.status, .inUse)
        XCTAssertEqual(byName["2.1.104"]?.isProtected, true)
        XCTAssertEqual(byName["2.1.104"]?.activeProcessCount, 1)
        XCTAssertNil(byName["2.1.104"]?.inspectCommand)

        XCTAssertEqual(byName["2.1.100"]?.status, .staleVersion)
        XCTAssertEqual(byName["2.1.100"]?.isProtected, false)
        XCTAssertNotNil(byName["2.1.100"]?.inspectCommand)
        XCTAssertFalse(byName["2.1.100"]?.inspectCommand?.contains("rm ") ?? true)
    }

    func testCodexComputerUseRefreshStagingProtectsRecentAndRunningHelpers() throws {
        let home = try makeIsolatedTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let now = Date()
        let oldDate = now.addingTimeInterval(-72 * 3600)
        let recentDate = now.addingTimeInterval(-3 * 3600)

        let cuRoot = home.appendingPathComponent(".codex/computer-use", isDirectory: true)
        let staleRefresh = cuRoot.appendingPathComponent(".refresh-261105-old", isDirectory: true)
        let recentRefresh = cuRoot.appendingPathComponent(".refresh-261119-recent", isDirectory: true)
        let liveRefresh = cuRoot.appendingPathComponent(".refresh-261118-live", isDirectory: true)
        let activeHelper = cuRoot.appendingPathComponent("Codex Computer Use.app", isDirectory: true)

        try writeFile(staleRefresh.appendingPathComponent("previous.app/bin"), size: 16384, mtime: oldDate)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleRefresh.appendingPathComponent("previous.app").path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: staleRefresh.path)
        try writeFile(recentRefresh.appendingPathComponent("helper.app/bin"), size: 8192, mtime: recentDate)
        let liveBinary = liveRefresh.appendingPathComponent("Codex Computer Use.app/Contents/MacOS/helper")
        try writeFile(liveBinary, size: 8192, mtime: oldDate)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: liveRefresh.path)
        // Non-.refresh-* active app bundle should not be flagged as staging leftover.
        try writeFile(activeHelper.appendingPathComponent("Contents/MacOS/helper"), size: 8192, mtime: oldDate)

        let report = RuntimeVersionAuditor().audit(
            homeDirectory: home,
            now: now,
            stagingGraceHours: 24,
            environment: [:],
            activeProcessExecutablePaths: [liveBinary.path]
        )

        XCTAssertEqual(report.totalCount, 3)
        XCTAssertEqual(report.stagingLeftoverCount, 1)
        XCTAssertEqual(report.protectedCount, 2)
        XCTAssertEqual(report.inUseCount, 1)

        let byName = Dictionary(uniqueKeysWithValues: report.items.map { ($0.name, $0) })
        XCTAssertEqual(byName[".refresh-261105-old"]?.status, .stagingLeftover)
        XCTAssertEqual(byName[".refresh-261119-recent"]?.status, .recentStaging)
        XCTAssertEqual(byName[".refresh-261118-live"]?.status, .inUse)
    }

    func testAppDiscoveryCoversCodexRuntimeCrashpadAndClaudeVersionsWithCategories() throws {
        let home = try makeIsolatedTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent(".local/share/claude/versions/2.1.104"), size: 4096)
        try writeFile(home.appendingPathComponent(".claude/remote/ccd-cli/2.1.309"), size: 4096)
        try writeFile(home.appendingPathComponent(".claude/debug/trace.log"), size: 2048)
        try writeFile(home.appendingPathComponent(".claude/shell-snapshots/snap.sh"), size: 1024)

        try writeFile(home.appendingPathComponent(".codex/sessions/s1.jsonl"), size: 1024)
        try writeFile(home.appendingPathComponent(".codex/computer-use/.refresh-01/bin"), size: 4096)
        try writeFile(home.appendingPathComponent(".cache/codex-runtimes/cua/bin"), size: 4096)
        try writeFile(home.appendingPathComponent("Library/Application Support/Codex/Crashpad/pending/a.dmp"), size: 4096)

        let appsDir = home.appendingPathComponent("EmptyApps", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)

        let targets = AppDiscovery().discover(home: home, systemApplications: appsDir, environment: [:])
        let claude = try XCTUnwrap(targets.first(where: { $0.id == "claude-code" }))
        let codex = try XCTUnwrap(targets.first(where: { $0.id == "openai-codex" }))

        XCTAssertTrue(claude.roots.contains { $0.url.path.hasSuffix(".local/share/claude/versions") && $0.category == .environment })
        XCTAssertTrue(claude.roots.contains { $0.url.path.hasSuffix(".claude/remote/ccd-cli") && $0.category == .environment })
        XCTAssertTrue(claude.roots.contains { $0.url.path.hasSuffix(".claude/debug") && $0.category == .logs })
        XCTAssertTrue(claude.roots.contains { $0.url.path.hasSuffix(".claude/shell-snapshots") && $0.category == .cache })

        XCTAssertTrue(codex.roots.contains { $0.url.path.hasSuffix(".codex/computer-use") && $0.category == .environment })
        XCTAssertTrue(codex.roots.contains { $0.url.path.hasSuffix(".cache/codex-runtimes") && $0.category == .environment })
        XCTAssertTrue(codex.roots.contains { $0.url.path.hasSuffix("Library/Application Support/Codex/Crashpad") && $0.category == .logs })
    }

    func testDemoAnonymizationAndHeadlessCLIRuntimeVersions() throws {
        let demo = RuntimeVersionAuditReport.demo()
        XCTAssertEqual(demo.freedBytes, 0)
        XCTAssertEqual(demo.totalCount, 5)
        XCTAssertEqual(demo.protectedCount, 3)
        XCTAssertEqual(demo.staleVersionCount, 1)
        XCTAssertEqual(demo.stagingLeftoverCount, 1)

        let anon = demo.anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        for item in anon.items {
            XCTAssertTrue(item.path.hasPrefix("~/…/runtime-"))
            XCTAssertNil(item.inspectCommand)
        }

        let jsonResult = HeadlessReportFormatter.execute(
            arguments: ["storage-map-check", "--demo", "--runtime-versions", "--json"],
            executableName: "storage-map-check"
        )
        XCTAssertEqual(jsonResult.exitCode, 0)
        XCTAssertTrue(jsonResult.stdout.contains("\"runtimeVersionAudit\""))
        XCTAssertTrue(jsonResult.stdout.contains("\"stagingLeftoverCount\" : 1"))

        let mdResult = HeadlessReportFormatter.execute(
            arguments: ["storage-map-check", "--demo", "--runtime-versions", "--markdown", "--anonymize"],
            executableName: "storage-map-check"
        )
        XCTAssertEqual(mdResult.exitCode, 0)
        XCTAssertTrue(mdResult.stdout.contains("## AI Runtime & Auto-Updater Version Audit (Read-Only)"))
        XCTAssertFalse(mdResult.stdout.contains(".refresh-261105-01"))
    }

    func testRecommendedInspectScriptExcludesProtectedAndAnonymizedItems() throws {
        let demo = RuntimeVersionAuditReport.demo()
        XCTAssertEqual(demo.reviewableItems.count, 2)
        XCTAssertEqual(demo.protectedItems.count, 3)

        let script = try XCTUnwrap(demo.recommendedInspectScript)
        XCTAssertTrue(script.contains(".refresh-261105-01"))
        XCTAssertTrue(script.contains("2.1.104"))
        XCTAssertFalse(script.contains("2.1.112"))
        XCTAssertFalse(script.contains("2.1.108"))
        XCTAssertFalse(script.contains(".refresh-261119-live"))
        XCTAssertFalse(script.contains("rm -rf"))
        XCTAssertFalse(script.contains("rm "))

        let anonymized = demo.anonymized()
        XCTAssertNil(anonymized.recommendedInspectScript)
    }

    func testAgentMarkdownSummaryIsReadOnlyAndIncludesInspectCommands() {
        let demo = RuntimeVersionAuditReport.demo()
        let md = demo.agentMarkdownSummary
        XCTAssertTrue(md.contains("## AI Runtime & Auto-Updater Version Audit (Read-Only · 0 B Freed)"))
        XCTAssertTrue(md.contains("Codex Computer Use Helper"))
        XCTAssertTrue(md.contains("Claude Code CLI"))
        XCTAssertTrue(md.contains("### Non-Destructive Inspection Commands"))
        XCTAssertTrue(md.contains("ls -ldh"))
        XCTAssertFalse(md.contains("\nrm "))
        XCTAssertFalse(md.contains("rm -rf \""))
        XCTAssertFalse(md.contains("rm -rf '"))

        let anonymizedMD = demo.anonymized().agentMarkdownSummary
        XCTAssertFalse(anonymizedMD.contains("### Non-Destructive Inspection Commands"))
        XCTAssertFalse(anonymizedMD.contains(".refresh-261105-01"))
        XCTAssertTrue(anonymizedMD.contains("version-1"))
    }
}
