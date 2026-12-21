import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class ComposioDvcMlflowTests: XCTestCase {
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

    func testComposioDefaultAndEnvOverrideExcludeUserDataJson() throws {
        let root = try makeRealTempDir(prefix: "composio-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customCache = root.appendingPathComponent("custom-composio-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".composio/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".composio/plugins/p1.js"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".composio/user_data.json"), bytes: 9999)
        try writeFile(at: customCache.appendingPathComponent("c2.bin"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["COMPOSIO_CACHE_DIR": customCache.path]
        )
        let composio = try XCTUnwrap(targets.first(where: { $0.id == "composio" }))
        XCTAssertEqual(composio.name, "Composio")
        XCTAssertEqual(AppDiscovery.displayName(for: "composio"), "Composio")

        let report = StorageScanner().scan([composio])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("user_data.json") }), "Unexpected Composio user_data.json secret path")
    }

    func testDvcCacheDefaultAndEnvOverridesExcludeConfigLocal() throws {
        let root = try makeRealTempDir(prefix: "dvc-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customSiteCache = root.appendingPathComponent("custom-dvc-site-cache", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Caches/dvc/obj1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/dvc/config.local"), bytes: 9999)
        try writeFile(at: customSiteCache.appendingPathComponent("obj2.bin"), bytes: 1024)
        try writeFile(at: xdgCache.appendingPathComponent("dvc/obj3.bin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "DVC_SITE_CACHE_DIR": customSiteCache.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let dvc = try XCTUnwrap(targets.first(where: { $0.id == "dvc-cache" }))
        XCTAssertEqual(dvc.name, "DVC Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "dvc-cache"), "DVC Cache")

        let report = StorageScanner().scan([dvc])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.local") }), "Unexpected DVC config.local credentials path")
    }

    func testMlflowDefaultAndEnvOverridesExcludeCredentials() throws {
        let root = try makeRealTempDir(prefix: "mlflow-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customArtifacts = root.appendingPathComponent("custom-mlflow-artifacts", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".cache/mlflow/m1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".mlflow/credentials"), bytes: 9999)
        try writeFile(at: customArtifacts.appendingPathComponent("model.pkl"), bytes: 1024)
        try writeFile(at: xdgCache.appendingPathComponent("mlflow/m2.bin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "MLFLOW_ARTIFACT_ROOT": customArtifacts.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let mlflow = try XCTUnwrap(targets.first(where: { $0.id == "mlflow" }))
        XCTAssertEqual(mlflow.name, "MLflow")
        XCTAssertEqual(AppDiscovery.displayName(for: "mlflow"), "MLflow")

        let report = StorageScanner().scan([mlflow])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("credentials") }), "Unexpected MLflow credentials path")
    }

    func testRound63SymlinkOverridesRejectedAndHistorySupports145Tools() throws {
        let root = try makeRealTempDir(prefix: "r63-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symComposio = root.appendingPathComponent("sym-composio", isDirectory: true)
        let symDvc = root.appendingPathComponent("sym-dvc", isDirectory: true)
        let symMlflow = root.appendingPathComponent("sym-mlflow", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("dvc/obj1.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("mlflow/m1.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symComposio, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symDvc, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symMlflow, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "COMPOSIO_CACHE_DIR": symComposio.path,
                "DVC_SITE_CACHE_DIR": symDvc.path,
                "MLFLOW_ARTIFACT_ROOT": symMlflow.path,
                "XDG_CACHE_HOME": symDvc.path
            ],
            home: home
        )
        XCTAssertNil(resolver.composioCacheDirURL())
        XCTAssertNil(resolver.dvcSiteCacheDirURL())
        XCTAssertNil(resolver.dvcXdgCacheURL())
        XCTAssertNil(resolver.mlflowArtifactRootURL())
        XCTAssertNil(resolver.mlflowXdgCacheURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 145)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("composio"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("dvc-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("mlflow"))
    }
}
