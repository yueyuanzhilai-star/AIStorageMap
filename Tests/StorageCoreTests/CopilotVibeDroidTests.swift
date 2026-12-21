import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class CopilotVibeDroidTests: XCTestCase {
    private func makeRealTempDir(prefix: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let cPath = realpath(base.path, nil) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { free(cPath) }
        return URL(fileURLWithPath: String(cString: cPath), isDirectory: true)
    }

    private func writeFile(at url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
    }

    func testGitHubCopilotCLIDefaultAndEnvOverridesExcludeSecrets() throws {
        let root = try makeRealTempDir(prefix: "copilot-cli-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customHome = root.appendingPathComponent("custom-copilot-home", isDirectory: true)
        let customCache = root.appendingPathComponent("custom-copilot-cache", isDirectory: true)
        let customXdgCache = root.appendingPathComponent("custom-xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".copilot/session-state/s1.json"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".copilot/command-history-state/h1.json"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".copilot/logs/cli.log"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".copilot/plugin-data/p1.bin"), bytes: 256)
        try writeFile(at: home.appendingPathComponent("Library/Caches/copilot/c1.bin"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".cache/copilot/c2.bin"), bytes: 256)

        // Secrets & config that MUST be excluded
        for excluded in [
            "providers.json", "config.json", "mcp-oauth-config/oauth.json",
            "mcp-secrets/secret.json", "settings.json", "permissions-config.json",
            "mcp-config.json", "lsp-config.json", "session-store.db"
        ] {
            try writeFile(at: home.appendingPathComponent(".copilot/\(excluded)"), bytes: 9999)
            try writeFile(at: customHome.appendingPathComponent(excluded), bytes: 9999)
        }

        try writeFile(at: customHome.appendingPathComponent("session-state/s2.json"), bytes: 512)
        try writeFile(at: customHome.appendingPathComponent("logs/custom.log"), bytes: 256)
        try writeFile(at: customCache.appendingPathComponent("c3.bin"), bytes: 512)
        try writeFile(at: customXdgCache.appendingPathComponent("copilot/c4.bin"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "COPILOT_HOME": customHome.path,
                "COPILOT_CACHE_HOME": customCache.path,
                "XDG_CACHE_HOME": customXdgCache.path
            ]
        )
        let copilot = try XCTUnwrap(targets.first(where: { $0.id == "github-copilot-cli" }))
        XCTAssertEqual(copilot.name, "GitHub Copilot CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "github-copilot-cli"), "GitHub Copilot CLI")

        let report = StorageScanner().scan([copilot])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 3328)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["providers.json", "config.json", "mcp-oauth-config", "mcp-secrets", "session-store.db"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected secret path: \(forbidden)")
        }
    }

    func testMistralVibeDefaultAndVibeHomeExcludeEnvAndConfig() throws {
        let root = try makeRealTempDir(prefix: "mistral-vibe-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customVibe = root.appendingPathComponent("custom-vibe-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".vibe/logs/session/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".vibe/logs/vibe.log"), bytes: 512)
        try writeFile(at: customVibe.appendingPathComponent("logs/session/s2.jsonl"), bytes: 1024)

        for excluded in [".env", "config.toml", "config.d/override.toml", "hooks.toml", "trusted_folders.toml"] {
            try writeFile(at: home.appendingPathComponent(".vibe/\(excluded)"), bytes: 9999)
            try writeFile(at: customVibe.appendingPathComponent(excluded), bytes: 9999)
        }

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["VIBE_HOME": customVibe.path]
        )
        let vibe = try XCTUnwrap(targets.first(where: { $0.id == "mistral-vibe" }))
        XCTAssertEqual(vibe.name, "Mistral Vibe")
        XCTAssertEqual(AppDiscovery.displayName(for: "mistral-vibe"), "Mistral Vibe")

        let report = StorageScanner().scan([vibe])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains(".env") || $0.contains("config.toml") || $0.contains("hooks.toml") }))
    }

    func testFactoryDroidScopesStrictlyToSessionsLogsCache() throws {
        let root = try makeRealTempDir(prefix: "factory-droid-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".factory/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".factory/logs/droid.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".factory/cache/c1.bin"), bytes: 512)

        for excluded in ["settings.json", "settings.local.json", "mcp.json", "hooks.json"] {
            try writeFile(at: home.appendingPathComponent(".factory/\(excluded)"), bytes: 9999)
        }

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let droid = try XCTUnwrap(targets.first(where: { $0.id == "factory-droid" }))
        XCTAssertEqual(droid.name, "Factory Droid")
        XCTAssertEqual(AppDiscovery.displayName(for: "factory-droid"), "Factory Droid")

        let report = StorageScanner().scan([droid])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("settings.json") || $0.contains("mcp.json") || $0.contains("hooks.json") }))
    }

    func testSymlinkRejectionAnd103SupportedIDs() throws {
        let root = try makeRealTempDir(prefix: "r49-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try writeFile(at: realTarget.appendingPathComponent("session-state/s.json"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("logs/vibe.log"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("copilot/c.bin"), bytes: 128)
        let linkURL = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "COPILOT_HOME": linkURL.path,
                "COPILOT_CACHE_HOME": linkURL.path,
                "XDG_CACHE_HOME": linkURL.path,
                "VIBE_HOME": linkURL.path
            ],
            home: root
        )
        XCTAssertNil(resolver.copilotHomeSubdirectoryURL("session-state"))
        XCTAssertNil(resolver.copilotCacheURL())
        XCTAssertNil(resolver.copilotXdgCacheURL())
        XCTAssertNil(resolver.vibeHomeSubdirectoryURL("logs"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 127)
        for id in ["github-copilot-cli", "mistral-vibe", "factory-droid"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "Missing \(id)")
        }
    }
}
