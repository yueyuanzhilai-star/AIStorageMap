import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class LabelStudioZenmlWeaviateTests: XCTestCase {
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

    func testLabelStudioMeasuresMediaAndExportAndExcludesSqliteDb() throws {
        let root = try makeRealTempDir(prefix: "label-studio-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customBase = root.appendingPathComponent("custom-label-studio", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/label-studio/media/img1.png"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/label-studio/label_studio.sqlite3"), bytes: 9999)
        try writeFile(at: customBase.appendingPathComponent("media/img2.png"), bytes: 512)
        try writeFile(at: customBase.appendingPathComponent("export/batch.json"), bytes: 1024)
        try writeFile(at: customBase.appendingPathComponent("label_studio.sqlite3"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["LABEL_STUDIO_BASE_DATA_DIR": customBase.path]
        )
        let ls = try XCTUnwrap(targets.first(where: { $0.id == "label-studio" }))
        XCTAssertEqual(ls.name, "Label Studio")
        XCTAssertEqual(AppDiscovery.displayName(for: "label-studio"), "Label Studio")

        let report = StorageScanner().scan([ls])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("label_studio.sqlite3") }), "Unexpected Label Studio sqlite DB path")
    }

    func testZenmlMeasuresLocalStoresAndExcludesConfigYaml() throws {
        let root = try makeRealTempDir(prefix: "zenml-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customConfig = root.appendingPathComponent("custom-zenml", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/zenml/local_stores/art1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/zenml/config.yaml"), bytes: 9999)
        try writeFile(at: customConfig.appendingPathComponent("local_stores/art2.bin"), bytes: 1536)
        try writeFile(at: customConfig.appendingPathComponent("config.yaml"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["ZENML_CONFIG_PATH": customConfig.path]
        )
        let zenml = try XCTUnwrap(targets.first(where: { $0.id == "zenml" }))
        XCTAssertEqual(zenml.name, "ZenML")
        XCTAssertEqual(AppDiscovery.displayName(for: "zenml"), "ZenML")

        let report = StorageScanner().scan([zenml])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.yaml") }), "Unexpected ZenML config.yaml credentials path")
    }

    func testWeaviateEmbeddedDefaultAndEnvOverrides() throws {
        let root = try makeRealTempDir(prefix: "weaviate-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customPersist = root.appendingPathComponent("custom-weaviate-persist", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let xdgData = root.appendingPathComponent("xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".cache/weaviate-embedded/weaviate.bin"), bytes: 512)
        try writeFile(at: customPersist.appendingPathComponent("index.db"), bytes: 512)
        try writeFile(at: xdgCache.appendingPathComponent("weaviate-embedded/bin2.bin"), bytes: 512)
        try writeFile(at: xdgData.appendingPathComponent("weaviate/shard1.bin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "PERSISTENCE_DATA_PATH": customPersist.path,
                "XDG_CACHE_HOME": xdgCache.path,
                "XDG_DATA_HOME": xdgData.path
            ]
        )
        let weaviate = try XCTUnwrap(targets.first(where: { $0.id == "weaviate-embedded" }))
        XCTAssertEqual(weaviate.name, "Weaviate Embedded")
        XCTAssertEqual(AppDiscovery.displayName(for: "weaviate-embedded"), "Weaviate Embedded")

        let report = StorageScanner().scan([weaviate])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
    }

    func testRound64SymlinkOverridesRejectedAndHistorySupports148Tools() throws {
        let root = try makeRealTempDir(prefix: "r64-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symDir = root.appendingPathComponent("sym-dir", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("media/m.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("export/e.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("local_stores/l.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("weaviate-embedded/w.bin"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("weaviate/d.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symDir, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "LABEL_STUDIO_BASE_DATA_DIR": symDir.path,
                "ZENML_CONFIG_PATH": symDir.path,
                "PERSISTENCE_DATA_PATH": symDir.path,
                "XDG_CACHE_HOME": symDir.path,
                "XDG_DATA_HOME": symDir.path
            ],
            home: home
        )
        XCTAssertNil(resolver.labelStudioMediaDirURL())
        XCTAssertNil(resolver.labelStudioExportDirURL())
        XCTAssertNil(resolver.zenmlLocalStoresDirURL())
        XCTAssertNil(resolver.weaviatePersistenceDataPathURL())
        XCTAssertNil(resolver.weaviateEmbeddedXdgCacheURL())
        XCTAssertNil(resolver.weaviateXdgDataURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 148)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("label-studio"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("zenml"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("weaviate-embedded"))
    }
}
