import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class VoidOmpZCodeTests: XCTestCase {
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

    func testVoidEditorScopesToRebuildableElectronCachesAndExcludesGlobalStorageAndSecrets() throws {
        let root = try makeRealTempDir(prefix: "void-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/Cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/GPUCache/g1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/logs/main.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/User/globalStorage/state.vscdb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/Local Storage/leveldb/000001.ldb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/IndexedDB/db.ldb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Void/analytics.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let voidTarget = try XCTUnwrap(targets.first(where: { $0.id == "void-editor" }))
        XCTAssertEqual(voidTarget.name, "Void")
        XCTAssertEqual(AppDiscovery.displayName(for: "void-editor"), "Void")

        let report = StorageScanner().scan([voidTarget])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["globalStorage", "Local Storage", "IndexedDB", "analytics.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Void secret/DB path: \(forbidden)")
        }
    }

    func testOhMyPiScopesToSessionsLogsCacheAndExcludesAgentDBAndSigningKeys() throws {
        let root = try makeRealTempDir(prefix: "omp-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".omp/agent/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".omp/agent/logs/omp.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".omp/agent/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".omp/agent/agent.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".omp/agent/auth.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".omp/agent/omp-web-auth.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".omp/agent/models.yml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".omp/agent/SYSTEM.md"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".omp/omp-web/omp-desktop-signing.key"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let omp = try XCTUnwrap(targets.first(where: { $0.id == "oh-my-pi" }))
        XCTAssertEqual(omp.name, "Oh My Pi")
        XCTAssertEqual(AppDiscovery.displayName(for: "oh-my-pi"), "Oh My Pi")

        let report = StorageScanner().scan([omp])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["agent.db", "auth.json", "omp-web-auth.json", "models.yml", "SYSTEM.md", "omp-desktop-signing.key"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Oh My Pi secret/DB path: \(forbidden)")
        }
    }

    func testZCodeScopesToCliLogsAndDesktopCachesWhileExcludingSqliteAndConfig() throws {
        let root = try makeRealTempDir(prefix: "zcode-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".zcode/cli/log/cli.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".zcode/cli/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/ZCode/Cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/ZCode/GPUCache/g1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".zcode/cli/db/db.sqlite"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".zcode/cli/config.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/ZCode/User/globalStorage/state.vscdb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/ZCode/IndexedDB/db.ldb"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let zcode = try XCTUnwrap(targets.first(where: { $0.id == "zcode-cli" }))
        XCTAssertEqual(zcode.name, "ZCode")
        XCTAssertEqual(AppDiscovery.displayName(for: "zcode-cli"), "ZCode")

        let report = StorageScanner().scan([zcode])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["db.sqlite", "config.json", "globalStorage", "IndexedDB"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected ZCode DB/secret path: \(forbidden)")
        }
    }

    func testHistorySupports148ToolsAndRejectsSymlinkedRound56Roots() throws {
        let root = try makeRealTempDir(prefix: "r56-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let realTarget = root.appendingPathComponent("outside-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try writeFile(at: realTarget.appendingPathComponent("leak.jsonl"), bytes: 4096)

        let ompAgentDir = home.appendingPathComponent(".omp/agent", isDirectory: true)
        try FileManager.default.createDirectory(at: ompAgentDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: ompAgentDir.appendingPathComponent("sessions"),
            withDestinationURL: realTarget
        )

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        if let omp = targets.first(where: { $0.id == "oh-my-pi" }) {
            let report = StorageScanner().scan([omp])
            XCTAssertEqual(report.apps.first?.bytes ?? 0, 0)
        }

        XCTAssertEqual(StorageHistory.supportedIDs.count, 148)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("void-editor"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("oh-my-pi"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("zcode-cli"))
    }
}
