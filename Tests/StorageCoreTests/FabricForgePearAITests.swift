import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class FabricForgePearAITests: XCTestCase {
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

    func testFabricCLIDefaultAndXdgConfigExcludeEnvAndPatterns() throws {
        let root = try makeRealTempDir(prefix: "fabric-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customXdgConfig = root.appendingPathComponent("custom-xdg-config", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".config/fabric/sessions/s1.json"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".config/fabric/logs/fabric.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/fabric/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/fabric/.env"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".config/fabric/patterns/extract_wisdom/system.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".config/fabric/contexts/ctx.md"), bytes: 9999)

        try writeFile(at: customXdgConfig.appendingPathComponent("fabric/sessions/s2.json"), bytes: 512)
        try writeFile(at: customXdgConfig.appendingPathComponent("fabric/.env"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["XDG_CONFIG_HOME": customXdgConfig.path]
        )
        let fabric = try XCTUnwrap(targets.first(where: { $0.id == "fabric-cli" }))
        XCTAssertEqual(fabric.name, "Fabric")
        XCTAssertEqual(AppDiscovery.displayName(for: "fabric-cli"), "Fabric")

        let report = StorageScanner().scan([fabric])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in [".env", "patterns", "contexts"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Fabric secret/pattern path: \(forbidden)")
        }
    }

    func testForgeCodeScopesToSessionsLogsAndCacheWhileExcludingForgeDB() throws {
        let root = try makeRealTempDir(prefix: "forgecode-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".forge/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".forge/logs/f1.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".forge/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("forge/logs/legacy.log"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".forge/.forge.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".forge/skills/s1.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".forge/.env"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let forge = try XCTUnwrap(targets.first(where: { $0.id == "forgecode" }))
        XCTAssertEqual(forge.name, "ForgeCode")
        XCTAssertEqual(AppDiscovery.displayName(for: "forgecode"), "ForgeCode")

        let report = StorageScanner().scan([forge])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2304)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in [".forge.db", "skills", ".env"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected ForgeCode DB/secret path: \(forbidden)")
        }
    }

    func testPearAIScopesToSessionsAndRebuildableElectronCachesOnly() throws {
        let root = try makeRealTempDir(prefix: "pearai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".pearai/sessions/s1.json"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/PearAI/Cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/PearAI/GPUCache/g1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".pearai/config.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".pearai/config.yaml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/PearAI/User/globalStorage/state.vscdb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/PearAI/IndexedDB/db.ldb"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let pear = try XCTUnwrap(targets.first(where: { $0.id == "pearai" }))
        XCTAssertEqual(pear.name, "PearAI")
        XCTAssertEqual(AppDiscovery.displayName(for: "pearai"), "PearAI")

        let report = StorageScanner().scan([pear])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["config.json", "config.yaml", "globalStorage", "IndexedDB"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected PearAI config/DB path: \(forbidden)")
        }
    }

    func testXdgConfigSymlinkIsRejectedAndHistorySupports148Tools() throws {
        let root = try makeRealTempDir(prefix: "r55-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symXdg = root.appendingPathComponent("sym-xdg-config", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("fabric/sessions/s.json"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symXdg, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: ["XDG_CONFIG_HOME": symXdg.path],
            home: home
        )
        XCTAssertNil(resolver.fabricXdgConfigSubdirectoryURL("sessions"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 148)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("fabric-cli"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("forgecode"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("pearai"))
    }
}
