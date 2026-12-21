import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class KimiInterpreterGrokTests: XCTestCase {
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

    func testKimiCodeCLIDefaultAndEnvOverridesExcludeConfigAndMCP() throws {
        let root = try makeRealTempDir(prefix: "kimi-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customShare = root.appendingPathComponent("custom-kimi-share", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".kimi-code/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".kimi-code/logs/kimi.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".kimi/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".kimi-code/config.toml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".kimi-code/tui.toml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".kimi/mcp.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".kimi/skills/s1.md"), bytes: 9999)

        try writeFile(at: customShare.appendingPathComponent("sessions/s2.jsonl"), bytes: 512)
        try writeFile(at: customShare.appendingPathComponent("logs/custom.log"), bytes: 256)
        try writeFile(at: customShare.appendingPathComponent("config.toml"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["KIMI_SHARE_DIR": customShare.path]
        )
        let kimi = try XCTUnwrap(targets.first(where: { $0.id == "kimi-code" }))
        XCTAssertEqual(kimi.name, "Kimi Code CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "kimi-code"), "Kimi Code CLI")

        let report = StorageScanner().scan([kimi])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2816)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["config.toml", "tui.toml", "mcp.json", "skills"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Kimi config/secret path: \(forbidden)")
        }
    }

    func testOpenInterpreterDefaultAndEnvOverridesExcludeAuthAndSQLite() throws {
        let root = try makeRealTempDir(prefix: "open-interpreter-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customHome = root.appendingPathComponent("custom-interpreter-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".openinterpreter/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/archived_sessions/a1.jsonl"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/logs/oi.log"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/cache/c1.bin"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/auth.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/config.toml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/.env"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/skills/s1.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".openinterpreter/logs_2.sqlite"), bytes: 9999)

        try writeFile(at: customHome.appendingPathComponent("sessions/s2.jsonl"), bytes: 512)
        try writeFile(at: customHome.appendingPathComponent("auth.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["INTERPRETER_HOME": customHome.path]
        )
        let oi = try XCTUnwrap(targets.first(where: { $0.id == "open-interpreter" }))
        XCTAssertEqual(oi.name, "Open Interpreter")
        XCTAssertEqual(AppDiscovery.displayName(for: "open-interpreter"), "Open Interpreter")

        let report = StorageScanner().scan([oi])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["auth.json", "config.toml", ".env", "skills", "logs_2.sqlite"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Open Interpreter secret/DB path: \(forbidden)")
        }
    }

    func testGrokCLIScopesToSessionsLogsAndCacheOnly() throws {
        let root = try makeRealTempDir(prefix: "grok-cli-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".grok/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".grok/logs/grok.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".grok/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".grok/user-settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".grok/workspace-trust.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".grok/settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".grok/generated-media/img.png"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let grok = try XCTUnwrap(targets.first(where: { $0.id == "grok-cli" }))
        XCTAssertEqual(grok.name, "Grok CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "grok-cli"), "Grok CLI")

        let report = StorageScanner().scan([grok])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["user-settings.json", "workspace-trust.json", "settings.json", "generated-media"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Grok CLI secret/media path: \(forbidden)")
        }
    }

    func testKimiAndInterpreterEnvSymlinksAreRejectedAndHistorySupports115Tools() throws {
        let root = try makeRealTempDir(prefix: "r53-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symlinkKimi = root.appendingPathComponent("sym-kimi", isDirectory: true)
        let symlinkInterpreter = root.appendingPathComponent("sym-interpreter", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("sessions/s.jsonl"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symlinkKimi, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symlinkInterpreter, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "KIMI_SHARE_DIR": symlinkKimi.path,
                "INTERPRETER_HOME": symlinkInterpreter.path
            ],
            home: home
        )
        XCTAssertNil(resolver.kimiShareSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.interpreterHomeSubdirectoryURL("sessions"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 115)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("kimi-code"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("open-interpreter"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("grok-cli"))
    }
}
