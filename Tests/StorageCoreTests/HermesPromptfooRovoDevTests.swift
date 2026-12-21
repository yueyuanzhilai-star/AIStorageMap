import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class HermesPromptfooRovoDevTests: XCTestCase {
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

    func testHermesAgentDefaultAndEnvOverridesExcludeSecretsAndStateDB() throws {
        let root = try makeRealTempDir(prefix: "hermes-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customHermes = root.appendingPathComponent("custom-hermes-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".hermes/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".hermes/logs/hermes.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".hermes/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".hermes/.env"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/config.yaml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/SOUL.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/state.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/memories/m1.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/skills/s1.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".hermes/plugins/p1.py"), bytes: 9999)

        try writeFile(at: customHermes.appendingPathComponent("sessions/s2.jsonl"), bytes: 512)
        try writeFile(at: customHermes.appendingPathComponent("logs/custom.log"), bytes: 256)
        try writeFile(at: customHermes.appendingPathComponent(".env"), bytes: 9999)
        try writeFile(at: customHermes.appendingPathComponent("state.db"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["HERMES_HOME": customHermes.path]
        )
        let hermes = try XCTUnwrap(targets.first(where: { $0.id == "hermes-agent" }))
        XCTAssertEqual(hermes.name, "Hermes Agent")
        XCTAssertEqual(AppDiscovery.displayName(for: "hermes-agent"), "Hermes Agent")

        let report = StorageScanner().scan([hermes])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2816)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in [".env", "config.yaml", "SOUL.md", "state.db", "memories", "skills", "plugins"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Hermes secret/state path: \(forbidden)")
        }
    }

    func testPromptfooDefaultAndEnvOverridesExcludeEvalDatabaseAndConfig() throws {
        let root = try makeRealTempDir(prefix: "promptfoo-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customCache = root.appendingPathComponent("custom-promptfoo-cache", isDirectory: true)
        let customConfig = root.appendingPathComponent("custom-promptfoo-config", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".promptfoo/cache/eval1.json"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".promptfoo/promptfoo.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".promptfoo/promptfoo.yaml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".promptfoo/.env"), bytes: 9999)

        try writeFile(at: customCache.appendingPathComponent("eval2.json"), bytes: 512)
        try writeFile(at: customConfig.appendingPathComponent("cache/eval3.json"), bytes: 256)
        try writeFile(at: customConfig.appendingPathComponent("promptfoo.db"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "PROMPTFOO_CACHE_PATH": customCache.path,
                "PROMPTFOO_CONFIG_DIR": customConfig.path
            ]
        )
        let promptfoo = try XCTUnwrap(targets.first(where: { $0.id == "promptfoo" }))
        XCTAssertEqual(promptfoo.name, "Promptfoo")
        XCTAssertEqual(AppDiscovery.displayName(for: "promptfoo"), "Promptfoo")

        let report = StorageScanner().scan([promptfoo])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 1792)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["promptfoo.db", "promptfoo.yaml", ".env"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Promptfoo DB/config path: \(forbidden)")
        }
    }

    func testRovoDevCLIScopesToSessionsLogsAndCacheOnly() throws {
        let root = try makeRealTempDir(prefix: "rovodev-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".rovodev/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".rovodev/logs/rovodev.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".rovodev/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".rovodev/config.yml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".rovodev/mcp.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".rovodev/mcp_config.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let rovo = try XCTUnwrap(targets.first(where: { $0.id == "rovo-dev" }))
        XCTAssertEqual(rovo.name, "Rovo Dev CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "rovo-dev"), "Rovo Dev CLI")

        let report = StorageScanner().scan([rovo])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["config.yml", "mcp.json", "mcp_config.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Rovo Dev config path: \(forbidden)")
        }
    }

    func testHermesAndPromptfooEnvSymlinksAreRejectedAndHistorySupports112Tools() throws {
        let root = try makeRealTempDir(prefix: "r52-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symlinkHermes = root.appendingPathComponent("sym-hermes", isDirectory: true)
        let symlinkPromptfooCache = root.appendingPathComponent("sym-promptfoo-cache", isDirectory: true)
        let symlinkPromptfooConfig = root.appendingPathComponent("sym-promptfoo-config", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("sessions/s.jsonl"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("cache/c.json"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symlinkHermes, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symlinkPromptfooCache, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symlinkPromptfooConfig, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "HERMES_HOME": symlinkHermes.path,
                "PROMPTFOO_CACHE_PATH": symlinkPromptfooCache.path,
                "PROMPTFOO_CONFIG_DIR": symlinkPromptfooConfig.path
            ],
            home: home
        )
        XCTAssertNil(resolver.hermesHomeSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.promptfooCachePathURL())
        XCTAssertNil(resolver.promptfooConfigCacheURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 133)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("hermes-agent"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("promptfoo"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("rovo-dev"))
    }
}
