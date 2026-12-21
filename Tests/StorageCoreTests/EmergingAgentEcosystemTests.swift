import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class EmergingAgentEcosystemTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var apps: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-emerging-ecosystem-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testKiroDiscoveryMeasuresAgentSessionsAndExcludesAWSSSOAuthToken() throws {
        try writeFile("Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent/session-1.json", size: 8_192)
        try writeFile("Library/Application Support/Kiro/User/workspaceStorage/ws-1/state.vscdb", size: 4_096)
        try writeFile("Library/Application Support/Kiro/Cache/entry.bin", size: 2_048)
        try writeFile("Library/Application Support/Kiro/logs/main.log", size: 1_024)
        try writeFile(".kiro/specs/feature.md", size: 512)
        // AWS SSO auth token must remain strictly outside the Kiro scan footprint
        try writeFile(".aws/sso/cache/kiro-auth-token.json", size: 65_536)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let kiro = try XCTUnwrap(targets.first(where: { $0.id == "kiro-ide" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "kiro-ide"), "Kiro")
        for scanRoot in kiro.roots {
            XCTAssertFalse(scanRoot.url.path.contains(".aws"), "Kiro must never scan ~/.aws SSO credentials: \(scanRoot.url.path)")
        }

        let report = StorageScanner().scan([kiro])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 15_872)
        XCTAssertEqual(usage.status, .complete)
    }

    func testAmpDiscoveryMeasuresCacheAndThreadsAndExcludesSecretsJSON() throws {
        try writeFile(".cache/amp/logs/threads/T-100.log", size: 4_096)
        try writeFile(".cache/amp-desktop-updater/pending.zip", size: 2_048)
        try writeFile(".local/share/amp/threads/T-100.json", size: 1_024)
        // Sensitive secrets.json in raw ~/.local/share/amp must NEVER be scanned
        try writeFile(".local/share/amp/secrets.json", size: 65_536)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let amp = try XCTUnwrap(targets.first(where: { $0.id == "amp" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "amp"), "Amp")
        for scanRoot in amp.roots {
            XCTAssertFalse(
                scanRoot.url.path.hasSuffix("/.local/share/amp"),
                "Amp must never scan raw ~/.local/share/amp root containing secrets.json"
            )
        }

        let report = StorageScanner().scan([amp])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 7_168)
        XCTAssertEqual(usage.status, .complete)
    }

    func testQwenCodeDiscoverySupportsQwenHomeOverrideAndExcludesCredentials() throws {
        try writeFile(".qwen/projects/demo/history.jsonl", size: 3_000)
        try writeFile(".qwen/logs/qwen.log", size: 1_000)
        // Default credentials in ~/.qwen must NEVER be scanned
        try writeFile(".qwen/.env", size: 50_000)
        try writeFile(".qwen/oauth_creds.json", size: 50_000)
        try writeFile(".qwen/settings.json", size: 20_000)

        let customQwen = root.appendingPathComponent("custom-qwen-home", isDirectory: true)
        try FileManager.default.createDirectory(at: customQwen.appendingPathComponent("sessions", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: customQwen.appendingPathComponent("cache", isDirectory: true), withIntermediateDirectories: true)
        try Data(repeating: 0x51, count: 2_500).write(to: customQwen.appendingPathComponent("sessions/s1.jsonl"))
        try Data(repeating: 0x51, count: 1_500).write(to: customQwen.appendingPathComponent("cache/index.bin"))
        // Custom QWEN_HOME credentials must also NEVER be scanned
        try Data(repeating: 0x51, count: 65_536).write(to: customQwen.appendingPathComponent(".env"))
        try Data(repeating: 0x51, count: 65_536).write(to: customQwen.appendingPathComponent("oauth_creds.json"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["QWEN_HOME": customQwen.path]
        )
        let qwen = try XCTUnwrap(targets.first(where: { $0.id == "qwen-code" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "qwen-code"), "Qwen Code")
        for scanRoot in qwen.roots {
            XCTAssertFalse(scanRoot.url.lastPathComponent == ".qwen", "Qwen Code must never scan raw ~/.qwen root")
            XCTAssertNotEqual(scanRoot.url.standardized.path, customQwen.standardized.path, "Qwen Code must never scan raw $QWEN_HOME root")
        }

        let report = StorageScanner().scan([qwen])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 8_000)
        XCTAssertEqual(usage.status, .complete)
    }

    func testWarpDiscoveryAndSymlinkProtection() throws {
        try writeFile("Library/Application Support/dev.warp.Warp-Stable/warp.sqlite", size: 6_000)
        try writeFile("Library/Caches/dev.warp.Warp-Stable/cache.db", size: 2_000)
        try writeFile("Library/Logs/warp.log", size: 1_000)

        // Symlinked Amp cache must be blocked and never followed
        let outside = root.appendingPathComponent("outside-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 99_999).write(to: outside.appendingPathComponent("secret.bin"))
        let dotCache = home.appendingPathComponent(".cache", isDirectory: true)
        try FileManager.default.createDirectory(at: dotCache, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: dotCache.appendingPathComponent("amp"),
            withDestinationURL: outside
        )

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let warp = try XCTUnwrap(targets.first(where: { $0.id == "warp" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "warp"), "Warp")
        XCTAssertNil(targets.first(where: { $0.id == "amp" }), "Symlinked Amp cache root must not trigger discovery")

        let report = StorageScanner().scan([warp])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 9_000)
        XCTAssertEqual(usage.status, .complete)
    }

    func testStorageHistorySupportsAll39BuiltInToolIDs() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        for id in ["kiro-ide", "amp", "qwen-code", "warp"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "StorageHistory.supportedIDs missing \(id)")
        }
    }

    private func writeFile(_ relativePath: String, size: Int) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: size).write(to: url)
    }
}
