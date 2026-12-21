import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class AmazonQQoderBrowserUseTests: XCTestCase {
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

    func testAmazonQScopesToLogsAndCachesWhileExcludingDataSqlite3AndMcpSettings() throws {
        let root = try makeRealTempDir(prefix: "amazonq-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/amazon-q/logs/q.log"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Caches/amazon-q/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".aws/amazonq/cache/c2.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/amazon-q/data.sqlite3"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".aws/amazonq/settings/mcp.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".aws/amazonq/.cli_bash_history"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".aws/sso/cache/token.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let amazonQ = try XCTUnwrap(targets.first(where: { $0.id == "amazon-q" }))
        XCTAssertEqual(amazonQ.name, "Amazon Q")
        XCTAssertEqual(AppDiscovery.displayName(for: "amazon-q"), "Amazon Q")

        let report = StorageScanner().scan([amazonQ])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["data.sqlite3", "mcp.json", ".cli_bash_history", "sso/cache"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Amazon Q secret/DB path: \(forbidden)")
        }
    }

    func testQoderIDEScopesToLogsAndRebuildableElectronCachesOnly() throws {
        let root = try makeRealTempDir(prefix: "qoder-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".qoder/logs/cli.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Qoder/Cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Qoder/GPUCache/g1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Qoder/User/globalStorage/state.vscdb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Qoder/Local Storage/leveldb/000001.ldb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Qoder/IndexedDB/db.ldb"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let qoder = try XCTUnwrap(targets.first(where: { $0.id == "qoder-ide" }))
        XCTAssertEqual(qoder.name, "Qoder")
        XCTAssertEqual(AppDiscovery.displayName(for: "qoder-ide"), "Qoder")

        let report = StorageScanner().scan([qoder])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["globalStorage", "Local Storage", "IndexedDB"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Qoder secret/DB path: \(forbidden)")
        }
    }

    func testBrowserUseDefaultAndEnvOverridesExcludeConfigJson() throws {
        let root = try makeRealTempDir(prefix: "browseruse-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customConfig = root.appendingPathComponent("custom-bu-config", isDirectory: true)
        let customProfiles = root.appendingPathComponent("custom-bu-profiles", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".config/browseruse/profiles/default/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/browseruse/config.json"), bytes: 9999)
        try writeFile(at: customConfig.appendingPathComponent("cache/c2.bin"), bytes: 512)
        try writeFile(at: customConfig.appendingPathComponent("config.json"), bytes: 9999)
        try writeFile(at: customProfiles.appendingPathComponent("p1/session.bin"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "BROWSER_USE_CONFIG_DIR": customConfig.path,
                "BROWSER_USE_PROFILES_DIR": customProfiles.path
            ]
        )
        let bu = try XCTUnwrap(targets.first(where: { $0.id == "browser-use" }))
        XCTAssertEqual(bu.name, "Browser Use")
        XCTAssertEqual(AppDiscovery.displayName(for: "browser-use"), "Browser Use")

        let report = StorageScanner().scan([bu])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.json") }), "Unexpected Browser Use config.json path")
    }

    func testBrowserUseSymlinkOverridesRejectedAndHistorySupports145Tools() throws {
        let root = try makeRealTempDir(prefix: "r57-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symConfig = root.appendingPathComponent("sym-bu-config", isDirectory: true)
        let symProfiles = root.appendingPathComponent("sym-bu-profiles", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("cache/c1.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symConfig, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symProfiles, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "BROWSER_USE_CONFIG_DIR": symConfig.path,
                "BROWSER_USE_PROFILES_DIR": symProfiles.path
            ],
            home: home
        )
        XCTAssertNil(resolver.browserUseConfigSubdirectoryURL("cache"))
        XCTAssertNil(resolver.browserUseProfilesURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 145)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("amazon-q"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("qoder-ide"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("browser-use"))
    }
}
