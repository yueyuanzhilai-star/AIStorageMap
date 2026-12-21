import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class DevinCodyPlandexTests: XCTestCase {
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

    func testDevinCliDefaultAndXdgOverridesExcludeConfigAndSessionsDb() throws {
        let root = try makeRealTempDir(prefix: "devin-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let xdgState = root.appendingPathComponent("xdg-state", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".cache/devin/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".local/state/devin/s1.log"), bytes: 512)
        try writeFile(at: xdgCache.appendingPathComponent("devin/c2.bin"), bytes: 512)
        try writeFile(at: xdgState.appendingPathComponent("devin/s2.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/devin/auth.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".local/share/devin/cli/sessions.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".devin-airgap-config/devin/config.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "XDG_CACHE_HOME": xdgCache.path,
                "XDG_STATE_HOME": xdgState.path
            ]
        )
        let devin = try XCTUnwrap(targets.first(where: { $0.id == "devin-cli" }))
        XCTAssertEqual(devin.name, "Devin CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "devin-cli"), "Devin CLI")

        let report = StorageScanner().scan([devin])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in [".config/devin", "sessions.db", "devin-airgap-config"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Devin CLI secret/DB path: \(forbidden)")
        }
    }

    func testSourcegraphCodyScopesToCachesAndLogsOnly() throws {
        let root = try makeRealTempDir(prefix: "cody-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/Code/User/globalStorage/sourcegraph.cody-ai/cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Caches/com.sourcegraph.cody/c2.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".cache/cody/c3.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Code/User/globalStorage/sourcegraph.cody-ai/cody_settings.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let cody = try XCTUnwrap(targets.first(where: { $0.id == "sourcegraph-cody" }))
        XCTAssertEqual(cody.name, "Sourcegraph Cody")
        XCTAssertEqual(AppDiscovery.displayName(for: "sourcegraph-cody"), "Sourcegraph Cody")

        let report = StorageScanner().scan([cody])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("cody_settings.json") }), "Unexpected Cody settings path")
    }

    func testPlandexDefaultAndEnvOverrideExcludeAccountsAndAuthJson() throws {
        let root = try makeRealTempDir(prefix: "plandex-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customPlandex = root.appendingPathComponent("custom-plandex", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".plandex-home/cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".plandex-home/accounts.json"), bytes: 9999)
        try writeFile(at: customPlandex.appendingPathComponent("logs/p.log"), bytes: 1024)
        try writeFile(at: customPlandex.appendingPathComponent("auth.json"), bytes: 9999)
        try writeFile(at: customPlandex.appendingPathComponent(".credentials.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["PLANDEX_HOME": customPlandex.path]
        )
        let plandex = try XCTUnwrap(targets.first(where: { $0.id == "plandex" }))
        XCTAssertEqual(plandex.name, "Plandex")
        XCTAssertEqual(AppDiscovery.displayName(for: "plandex"), "Plandex")

        let report = StorageScanner().scan([plandex])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["accounts.json", "auth.json", ".credentials.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Plandex secret path: \(forbidden)")
        }
    }

    func testRound59SymlinkOverridesRejectedAndHistorySupports145Tools() throws {
        let root = try makeRealTempDir(prefix: "r59-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symXdg = root.appendingPathComponent("sym-xdg-cache", isDirectory: true)
        let symPlandex = root.appendingPathComponent("sym-plandex", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("devin/c1.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("cache/c2.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symXdg, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symPlandex, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "XDG_CACHE_HOME": symXdg.path,
                "PLANDEX_HOME": symPlandex.path
            ],
            home: home
        )
        XCTAssertNil(resolver.devinXdgCacheURL())
        XCTAssertNil(resolver.plandexHomeSubdirectoryURL("cache"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 145)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("devin-cli"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("sourcegraph-cody"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("plandex"))
    }
}
