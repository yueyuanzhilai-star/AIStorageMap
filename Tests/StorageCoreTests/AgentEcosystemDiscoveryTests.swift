import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class AgentEcosystemDiscoveryTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var apps: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-agent-ecosystem-\(UUID().uuidString)", isDirectory: true)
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

    func testGooseDiscoveryExcludesConfigAndSecretsDirectory() throws {
        // Legitimate data, sessions, models, and logs
        try writeFile(".local/share/goose/sessions/session.db", size: 4096)
        try writeFile(".local/share/goose/models/whisper-tiny.bin", size: 8192)
        try writeFile(".local/state/goose/goose.log", size: 1024)
        // Sensitive config & credential files that MUST NEVER be scanned
        try writeFile(".config/goose/secrets.yaml", size: 65536)
        try writeFile(".config/goose/config.yaml", size: 32768)
        try writeFile("Library/Application Support/Block/goose/config/secrets.yaml", size: 65536)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let goose = try XCTUnwrap(targets.first(where: { $0.id == "goose" }))
        XCTAssertEqual(goose.name, "Goose")
        XCTAssertEqual(AppDiscovery.displayName(for: "goose"), "Goose")

        for root in goose.roots {
            XCTAssertFalse(root.url.path.contains(".config/goose"), "Goose config/secrets must never be scanned: \(root.url.path)")
            XCTAssertFalse(root.url.path.contains("Block/goose/config"), "Block goose config must never be scanned: \(root.url.path)")
        }

        let report = StorageScanner().scan([goose])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 4096 + 8192 + 1024)
        XCTAssertEqual(usage.status, .complete)
    }

    func testPlaywrightAndUvCachesAreDiscoveredAndMeasured() throws {
        try writeFile("Library/Caches/ms-playwright/chromium-1161/chrome", size: 12000)
        try writeFile(".cache/ms-playwright/mcp-chrome-abc123/profile.bin", size: 3000)
        try writeFile("Library/Caches/uv/wheels-v1/torch.whl", size: 9000)
        try writeFile(".cache/uv/archive-v0/mcp-server.bin", size: 2000)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let playwright = try XCTUnwrap(targets.first(where: { $0.id == "playwright-mcp" }))
        let uv = try XCTUnwrap(targets.first(where: { $0.id == "uv-cache" }))

        XCTAssertEqual(AppDiscovery.displayName(for: "playwright-mcp"), "Playwright / Browser MCP")
        XCTAssertEqual(AppDiscovery.displayName(for: "uv-cache"), "uv Cache")

        let report = StorageScanner().scan([playwright, uv])
        let pwUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "playwright-mcp" }))
        let uvUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "uv-cache" }))

        XCTAssertEqual(pwUsage.bytes, 15000)
        XCTAssertEqual(uvUsage.bytes, 11000)
        XCTAssertEqual(pwUsage.categories.first?.category, .cache)
        XCTAssertEqual(uvUsage.categories.first?.category, .cache)
    }

    func testAiderDiscoveryExcludesConfAndEnvCredentials() throws {
        try writeFile(".aider/caches/repomap.bin", size: 2500)
        try writeFile(".aider.chat.history.md", size: 1500)
        // Sensitive config files that must never be scanned
        try writeFile(".aider.conf.yml", size: 50000)
        try writeFile(".env", size: 50000)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let aider = try XCTUnwrap(targets.first(where: { $0.id == "aider" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "aider"), "Aider")

        for root in aider.roots {
            XCTAssertFalse(root.url.lastPathComponent == ".aider.conf.yml")
            XCTAssertFalse(root.url.lastPathComponent == ".env")
        }

        let report = StorageScanner().scan([aider])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 4000)
    }

    func testOpenHandsDiscoveryAndSymlinkProtection() throws {
        try writeFile(".openhands/sessions/run-01.json", size: 3200)
        try writeFile(".openhands/cache/index.bin", size: 1800)

        // Symlink inside Playwright cache must be blocked and never followed
        let outside = root.appendingPathComponent("outside-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 99999).write(to: outside.appendingPathComponent("secret.bin"))
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: caches.appendingPathComponent("ms-playwright"),
            withDestinationURL: outside
        )

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let openHands = try XCTUnwrap(targets.first(where: { $0.id == "openhands" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "openhands"), "OpenHands")
        XCTAssertNil(targets.first(where: { $0.id == "playwright-mcp" }),
                     "Symlinked root must not trigger discovery as a valid marker")

        let report = StorageScanner().scan([openHands])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 5000)
    }

    private func writeFile(_ relativePath: String, size: Int) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: size).write(to: url)
    }
}
