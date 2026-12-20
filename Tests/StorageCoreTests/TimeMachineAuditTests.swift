import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class TimeMachineAuditTests: XCTestCase {
    private var root: URL!
    private var home: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-tm-audit-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testDirectAndInheritedXattrExclusionDetection() throws {
        let directDir = home.appendingPathComponent("Library/Caches/uv", isDirectory: true)
        let parentDir = home.appendingPathComponent(".cache/huggingface", isDirectory: true)
        let inheritedChildDir = parentDir.appendingPathComponent("hub", isDirectory: true)
        let exposedDir = home.appendingPathComponent(".ollama/models", isDirectory: true)

        try FileManager.default.createDirectory(at: directDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inheritedChildDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: exposedDir, withIntermediateDirectories: true)

        let payload = Data("com.apple.backupd".utf8)
        let directStatus = payload.withUnsafeBytes { ptr in
            setxattr(directDir.path, TimeMachineAuditReport.excludeAttributeName, ptr.baseAddress, ptr.count, 0, XATTR_NOFOLLOW)
        }
        let parentStatus = payload.withUnsafeBytes { ptr in
            setxattr(parentDir.path, TimeMachineAuditReport.excludeAttributeName, ptr.baseAddress, ptr.count, 0, XATTR_NOFOLLOW)
        }
        XCTAssertEqual(directStatus, 0)
        XCTAssertEqual(parentStatus, 0)

        let auditor = TimeMachineAuditor()
        XCTAssertEqual(auditor.inspectExclusion(at: directDir.path, stopAtAncestor: root.path).status, .excludedDirect)

        let inherited = auditor.inspectExclusion(at: inheritedChildDir.path, stopAtAncestor: root.path)
        XCTAssertEqual(inherited.status, .excludedInherited)
        XCTAssertEqual(inherited.inheritedFrom, parentDir.standardizedFileURL.path)

        XCTAssertEqual(auditor.inspectExclusion(at: exposedDir.path, stopAtAncestor: root.path).status, .notExcluded)
    }

    func testStopAtAncestorIsolatesHostDirectoryExclusions() throws {
        let exposedDir = home.appendingPathComponent(".ollama/models", isDirectory: true)
        try FileManager.default.createDirectory(at: exposedDir, withIntermediateDirectories: true)

        // Simulate a host temp ancestor (like /private/var/folders on CI VMs) carrying a Time Machine xattr.
        let payload = Data("com.apple.backupd".utf8)
        let status = payload.withUnsafeBytes { ptr in
            setxattr(root.path, TimeMachineAuditReport.excludeAttributeName, ptr.baseAddress, ptr.count, 0, XATTR_NOFOLLOW)
        }
        XCTAssertEqual(status, 0)

        let auditor = TimeMachineAuditor()
        let inheritedFromRoot = auditor.inspectExclusion(at: exposedDir.path, stopAtAncestor: root.path)
        XCTAssertEqual(inheritedFromRoot.status, .excludedInherited)
        XCTAssertEqual(inheritedFromRoot.inheritedFrom, root.standardizedFileURL.path)

        let isolatedAtHome = auditor.inspectExclusion(at: exposedDir.path, stopAtAncestor: home.path)
        XCTAssertEqual(isolatedAtHome.status, .notExcluded)
        XCTAssertNil(isolatedAtHome.inheritedFrom)
    }

    func testSessionsAndAppDataAreNeverRecommendedForExclusion() throws {
        let modelsDir = home.appendingPathComponent(".ollama/models", isDirectory: true)
        let sessionsDir = home.appendingPathComponent(".claude/projects", isDirectory: true)
        let appStateDir = home.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appStateDir, withIntermediateDirectories: true)

        let report = ScanReport(
            apps: [
                AppUsage(
                    id: "ollama",
                    name: "Ollama",
                    version: nil,
                    bytes: 40_000_000,
                    allocatedBytes: 40_000_000,
                    rootPaths: [modelsDir.path],
                    categories: [CategoryUsage(category: .models, bytes: 40_000_000, allocatedBytes: 40_000_000)],
                    issues: [],
                    status: .complete,
                    scannedRootCount: 1,
                    hasSharedStorage: false,
                    skippedSymbolicLinkCount: 0,
                    locations: [
                        LocationUsage(
                            path: modelsDir.path,
                            category: .models,
                            role: .localModels,
                            bytes: 40_000_000,
                            allocatedBytes: 40_000_000,
                            status: .complete,
                            issues: [],
                            hasCountedElsewhere: false
                        )
                    ]
                ),
                AppUsage(
                    id: "claude-code",
                    name: "Claude Code",
                    version: nil,
                    bytes: 50_000_000,
                    allocatedBytes: 50_000_000,
                    rootPaths: [sessionsDir.path, appStateDir.path],
                    categories: [
                        CategoryUsage(category: .sessions, bytes: 30_000_000, allocatedBytes: 30_000_000),
                        CategoryUsage(category: .appData, bytes: 20_000_000, allocatedBytes: 20_000_000)
                    ],
                    issues: [],
                    status: .complete,
                    scannedRootCount: 2,
                    hasSharedStorage: false,
                    skippedSymbolicLinkCount: 0,
                    locations: [
                        LocationUsage(
                            path: sessionsDir.path,
                            category: .sessions,
                            role: .workHistory,
                            bytes: 30_000_000,
                            allocatedBytes: 30_000_000,
                            status: .complete,
                            issues: [],
                            hasCountedElsewhere: false
                        ),
                        LocationUsage(
                            path: appStateDir.path,
                            category: .appData,
                            role: .appState,
                            bytes: 20_000_000,
                            allocatedBytes: 20_000_000,
                            status: .complete,
                            issues: [],
                            hasCountedElsewhere: false
                        )
                    ]
                )
            ],
            totalBytes: 90_000_000,
            totalAllocatedBytes: 90_000_000,
            elapsed: 0.01,
            cancelled: false
        )

        let audit = TimeMachineAuditor().audit(report: report, homeDirectory: home, stopAtAncestor: root.path)
        XCTAssertEqual(audit.freedBytes, 0)
        XCTAssertEqual(audit.exposedLocationCount, 1)
        XCTAssertEqual(audit.exposedAllocatedBytes, 40_000_000)
        XCTAssertEqual(audit.protectedSessionLocationCount, 2)
        XCTAssertEqual(audit.items.map(\.appID), ["ollama"])
        XCTAssertEqual(audit.items.first?.recommendedCommand, #"tmutil addexclusion "$HOME/.ollama/models""#)
    }

    func testRecommendedCommandsScriptCombinesExposedCommandsAndOmitsWhenAnonymized() {
        let demo = TimeMachineAuditReport.demo()
        XCTAssertEqual(demo.exposedItems.count, demo.exposedLocationCount)
        XCTAssertEqual(demo.excludedItems.count, demo.excludedLocationCount)

        let script = demo.recommendedCommandsScript
        XCTAssertNotNil(script)
        let lines = script?.split(separator: "\n") ?? []
        XCTAssertEqual(lines.count, demo.exposedLocationCount)
        XCTAssertTrue(lines.allSatisfy { $0.hasPrefix("tmutil addexclusion ") })

        let anon = demo.anonymized()
        XCTAssertNil(anon.recommendedCommandsScript)
    }

    func testRecommendedCommandUsesShellSafeQuotingForSpacesAndExternalVolumes() {
        let homePath = "/Users/example"
        let withSpaces = "/Users/example/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img"
        XCTAssertEqual(
            TimeMachineAuditor.recommendedCommand(for: withSpaces, homePath: homePath),
            #"tmutil addexclusion "$HOME/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img""#
        )

        let externalPath = "/Volumes/AI SSD/ollama-models"
        XCTAssertEqual(
            TimeMachineAuditor.recommendedCommand(for: externalPath, homePath: homePath),
            "tmutil addexclusion '/Volumes/AI SSD/ollama-models'"
        )
    }

    func testSymlinkPathIsNeverFollowed() throws {
        let realTarget = home.appendingPathComponent("real-target", isDirectory: true)
        try FileManager.default.createDirectory(at: realTarget, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("symlink-models", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realTarget)

        let result = TimeMachineAuditor().inspectExclusion(at: link.path, stopAtAncestor: root.path)
        XCTAssertEqual(result.status, .unreadable)
        XCTAssertNil(result.inheritedFrom)
    }

    func testDemoAndAnonymizedTimeMachineAuditPreserveReadOnlyContract() {
        let demo = TimeMachineAuditReport.demo()
        XCTAssertEqual(demo.freedBytes, 0)
        XCTAssertGreaterThan(demo.exposedLocationCount, 0)
        XCTAssertGreaterThan(demo.excludedLocationCount, 0)
        XCTAssertGreaterThan(demo.protectedSessionLocationCount, 0)
        XCTAssertTrue(demo.items.contains(where: { $0.status == .notExcluded && $0.recommendedCommand != nil }))
        XCTAssertTrue(demo.items.contains(where: { $0.status == .excludedDirect && $0.recommendedCommand == nil }))

        let anon = demo.anonymized()
        XCTAssertEqual(anon.freedBytes, 0)
        XCTAssertEqual(anon.exposedAllocatedBytes, demo.exposedAllocatedBytes)
        XCTAssertTrue(anon.items.allSatisfy { $0.path.hasPrefix("~/…/tm-") && $0.recommendedCommand == nil })
    }

    func testHeadlessCLITimeMachineAuditJSONAndMarkdownOutput() throws {
        let jsonRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--tm-audit", "--json"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(jsonRun.exitCode, 0)
        let data = try XCTUnwrap(jsonRun.stdout.data(using: .utf8))
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: data)
        XCTAssertEqual(payload.summary.freedBytes, 0)
        let tm = try XCTUnwrap(payload.timeMachineAudit)
        XCTAssertEqual(tm.freedBytes, 0)
        XCTAssertGreaterThan(tm.exposedLocationCount, 0)

        let anonRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--tm-audit", "--anonymize", "--json"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(anonRun.exitCode, 0)
        let anonPayload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: try XCTUnwrap(anonRun.stdout.data(using: .utf8)))
        XCTAssertTrue(try XCTUnwrap(anonPayload.timeMachineAudit).items.allSatisfy { $0.recommendedCommand == nil })

        let mdRun = HeadlessReportFormatter.execute(
            arguments: ["ai-storage-map", "--demo", "--tm-audit", "--markdown"],
            executableName: "ai-storage-map"
        )
        XCTAssertEqual(mdRun.exitCode, 0)
        XCTAssertTrue(mdRun.stdout.contains("## Time Machine Backup Exclusion Audit (Read-Only)"))
        XCTAssertTrue(mdRun.stdout.contains("tmutil addexclusion"))
    }
}
