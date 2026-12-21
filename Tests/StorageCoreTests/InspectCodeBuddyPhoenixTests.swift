import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class InspectCodeBuddyPhoenixTests: XCTestCase {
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

    func testInspectAIDefaultAndEnvOverridesScopeCachesAndLogs() throws {
        let root = try makeRealTempDir(prefix: "inspect-ai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customCache = root.appendingPathComponent("custom-inspect-cache", isDirectory: true)
        let customLogs = root.appendingPathComponent("custom-inspect-logs", isDirectory: true)
        let customXdg = root.appendingPathComponent("custom-xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Caches/inspect_ai/gen1.json"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".cache/inspect_ai/gen2.json"), bytes: 512)
        try writeFile(at: customCache.appendingPathComponent("gen3.json"), bytes: 512)
        try writeFile(at: customLogs.appendingPathComponent("eval1.eval"), bytes: 256)
        try writeFile(at: customXdg.appendingPathComponent("inspect_ai/gen4.json"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "INSPECT_CACHE_DIR": customCache.path,
                "INSPECT_LOG_DIR": customLogs.path,
                "XDG_CACHE_HOME": customXdg.path
            ]
        )
        let inspect = try XCTUnwrap(targets.first(where: { $0.id == "inspect-ai" }))
        XCTAssertEqual(inspect.name, "Inspect AI")
        XCTAssertEqual(AppDiscovery.displayName(for: "inspect-ai"), "Inspect AI")

        let report = StorageScanner().scan([inspect])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
    }

    func testCodeBuddyDefaultAndEnvOverridesExcludeEnvAndCredentials() throws {
        let root = try makeRealTempDir(prefix: "codebuddy-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customHome = root.appendingPathComponent("custom-codebuddy-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".codebuddy/projects/p1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".codebuddy/sessions/s1.jsonl"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".codebuddy/logs/cb.log"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".codebuddy/cache/c1.bin"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".codebuddy/.env"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".codebuddy/env.sh"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".codebuddy/credentials"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".codebuddy/memory/m1.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".codebuddy/settings.json"), bytes: 9999)

        try writeFile(at: customHome.appendingPathComponent("sessions/s2.jsonl"), bytes: 512)
        try writeFile(at: customHome.appendingPathComponent("env.sh"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["CODEBUDDY_HOME": customHome.path]
        )
        let cb = try XCTUnwrap(targets.first(where: { $0.id == "codebuddy" }))
        XCTAssertEqual(cb.name, "CodeBuddy")
        XCTAssertEqual(AppDiscovery.displayName(for: "codebuddy"), "CodeBuddy")

        let report = StorageScanner().scan([cb])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in [".env", "env.sh", "credentials", "memory", "settings.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected CodeBuddy secret/memory path: \(forbidden)")
        }
    }

    func testArizePhoenixDefaultAndEnvOverridesExcludePhoenixDBAndEnv() throws {
        let root = try makeRealTempDir(prefix: "phoenix-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customPhoenix = root.appendingPathComponent("custom-phoenix-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".phoenix/traces/t1.parquet"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".phoenix/logs/p.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".phoenix/cache/c1.bin"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".phoenix/exports/e1.parquet"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".phoenix/phoenix.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".phoenix/.env"), bytes: 9999)

        try writeFile(at: customPhoenix.appendingPathComponent("traces/t2.parquet"), bytes: 512)
        try writeFile(at: customPhoenix.appendingPathComponent("phoenix.db"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["PHOENIX_WORKING_DIR": customPhoenix.path]
        )
        let phoenix = try XCTUnwrap(targets.first(where: { $0.id == "arize-phoenix" }))
        XCTAssertEqual(phoenix.name, "Arize Phoenix")
        XCTAssertEqual(AppDiscovery.displayName(for: "arize-phoenix"), "Arize Phoenix")

        let report = StorageScanner().scan([phoenix])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["phoenix.db", ".env"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Phoenix DB/secret path: \(forbidden)")
        }
    }

    func testRound54EnvSymlinksAreRejectedAndHistorySupports118Tools() throws {
        let root = try makeRealTempDir(prefix: "r54-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symInspectCache = root.appendingPathComponent("sym-inspect-cache", isDirectory: true)
        let symInspectLog = root.appendingPathComponent("sym-inspect-log", isDirectory: true)
        let symCodeBuddy = root.appendingPathComponent("sym-codebuddy", isDirectory: true)
        let symPhoenix = root.appendingPathComponent("sym-phoenix", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("sessions/s.jsonl"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("traces/t.parquet"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symInspectCache, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symInspectLog, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symCodeBuddy, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symPhoenix, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "INSPECT_CACHE_DIR": symInspectCache.path,
                "INSPECT_LOG_DIR": symInspectLog.path,
                "CODEBUDDY_HOME": symCodeBuddy.path,
                "PHOENIX_WORKING_DIR": symPhoenix.path
            ],
            home: home
        )
        XCTAssertNil(resolver.inspectCacheDirURL())
        XCTAssertNil(resolver.inspectLogDirURL())
        XCTAssertNil(resolver.codeBuddyHomeSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.phoenixWorkingDirSubdirectoryURL("traces"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("inspect-ai"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("codebuddy"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("arize-phoenix"))
    }
}
