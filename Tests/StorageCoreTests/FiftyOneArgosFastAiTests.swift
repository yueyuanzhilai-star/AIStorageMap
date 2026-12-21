import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class FiftyOneArgosFastAiTests: XCTestCase {
    private func makeRealTempDir(prefix: String) throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(base.path, &resolved) != nil else {
            return base
        }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func writeFile(_ url: URL, bytes: Int = 1024) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
    }

    func testFiftyOneZooDiscoveryAndCredentialConfigExclusion() throws {
        let root = try makeRealTempDir(prefix: "fiftyone-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customModelZoo = root.appendingPathComponent("custom-fo-models", isDirectory: true)
        let customDatasetZoo = root.appendingPathComponent("custom-fo-datasets", isDirectory: true)
        let symlinkModelZoo = root.appendingPathComponent("symlink-fo-models", isDirectory: true)

        try writeFile(home.appendingPathComponent("fiftyone/__models__/faster-rcnn/model.pth"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".fiftyone/config.json"), bytes: 9999)
        try writeFile(customModelZoo.appendingPathComponent("yolov8.pt"), bytes: 1024)
        try writeFile(customDatasetZoo.appendingPathComponent("coco-2017/data.json"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkModelZoo, withDestinationURL: customModelZoo)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "FIFTYONE_MODEL_ZOO_DIR": customModelZoo.path,
                "FIFTYONE_DATASET_ZOO_DIR": customDatasetZoo.path
            ]
        )
        let fo = try XCTUnwrap(discovered.first { $0.id == "fiftyone-zoo" })
        XCTAssertEqual(fo.name, "FiftyOne Zoo")
        XCTAssertEqual(fo.roots.count, 3)
        XCTAssertTrue(fo.roots.allSatisfy { $0.category == .models })
        XCTAssertFalse(fo.roots.contains { $0.url.path.contains(".fiftyone") }, "~/.fiftyone/config.json must never be scanned")

        let resolver = EnvironmentPathResolver(
            environment: ["FIFTYONE_MODEL_ZOO_DIR": symlinkModelZoo.path],
            home: home
        )
        XCTAssertNil(resolver.fiftyOneModelZooURL(), "FIFTYONE_MODEL_ZOO_DIR symlink must be rejected")
    }

    func testArgosTranslateDiscoveryAndConfigExclusion() throws {
        let root = try makeRealTempDir(prefix: "argos-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customPackages = root.appendingPathComponent("custom-argos-pkg", isDirectory: true)
        let xdgData = root.appendingPathComponent("xdg-data", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let symlinkPackages = root.appendingPathComponent("symlink-argos-pkg", isDirectory: true)

        try writeFile(home.appendingPathComponent(".local/share/argos-translate/packages/en_zh/model.bin"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".local/cache/argos-translate/downloads/en_zh.argosmodel"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".config/argos-translate/settings.json"), bytes: 9999)
        try writeFile(customPackages.appendingPathComponent("fr_en/model.bin"), bytes: 1024)
        try writeFile(xdgData.appendingPathComponent("argos-translate/packages/de_en/model.bin"), bytes: 1024)
        try writeFile(xdgCache.appendingPathComponent("argos-translate/downloads/de_en.argosmodel"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkPackages, withDestinationURL: customPackages)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "ARGOS_PACKAGES_DIR": customPackages.path,
                "XDG_DATA_HOME": xdgData.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let argos = try XCTUnwrap(discovered.first { $0.id == "argos-translate" })
        XCTAssertEqual(argos.name, "Argos Translate")
        XCTAssertEqual(argos.roots.count, 5)
        XCTAssertFalse(argos.roots.contains { $0.url.path.contains(".config/argos-translate") }, "~/.config/argos-translate must never be scanned")

        let resolver = EnvironmentPathResolver(
            environment: ["ARGOS_PACKAGES_DIR": symlinkPackages.path],
            home: home
        )
        XCTAssertNil(resolver.argosPackagesURL(), "ARGOS_PACKAGES_DIR symlink must be rejected")
    }

    func testFastAICacheStrictSubdirectoryScopingAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "fastai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customFastAI = root.appendingPathComponent("custom-fastai-home", isDirectory: true)
        let symlinkFastAI = root.appendingPathComponent("symlink-fastai-home", isDirectory: true)

        try writeFile(home.appendingPathComponent(".fastai/archive/oxford-iiit-pet.tgz"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".fastai/data/oxford-iiit-pet/img.jpg"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".fastai/models/resnet34.pth"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".fastai/config.yml"), bytes: 9999)
        try writeFile(customFastAI.appendingPathComponent("archive/mnist.tgz"), bytes: 512)
        try writeFile(customFastAI.appendingPathComponent("data/mnist/train.bin"), bytes: 512)
        try writeFile(customFastAI.appendingPathComponent("models/convnext.pth"), bytes: 512)
        try writeFile(customFastAI.appendingPathComponent("config.yml"), bytes: 9999)
        try FileManager.default.createSymbolicLink(at: symlinkFastAI, withDestinationURL: customFastAI)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "FASTAI_HOME": customFastAI.path
            ]
        )
        let fastai = try XCTUnwrap(discovered.first { $0.id == "fastai-cache" })
        XCTAssertEqual(fastai.name, "fastai Data & Models")
        XCTAssertEqual(fastai.roots.count, 6)
        XCTAssertTrue(fastai.roots.allSatisfy { $0.category == .models })
        XCTAssertFalse(fastai.roots.contains { $0.url.path == customFastAI.path }, "FASTAI_HOME must scope strictly to archive, data, and models")

        let resolver = EnvironmentPathResolver(
            environment: ["FASTAI_HOME": symlinkFastAI.path],
            home: home
        )
        XCTAssertNil(resolver.fastAIArchiveURL(), "FASTAI_HOME base symlink must be rejected")
        XCTAssertNil(resolver.fastAIDataURL(), "FASTAI_HOME base symlink must be rejected")
        XCTAssertNil(resolver.fastAIModelsURL(), "FASTAI_HOME base symlink must be rejected")
    }

    func testStorageHistorySupportsAll84BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("fiftyone-zoo"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("argos-translate"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("fastai-cache"))
        XCTAssertEqual(AppDiscovery.displayName(for: "fiftyone-zoo"), "FiftyOne Zoo")
        XCTAssertEqual(AppDiscovery.displayName(for: "argos-translate"), "Argos Translate")
        XCTAssertEqual(AppDiscovery.displayName(for: "fastai-cache"), "fastai Data & Models")
    }
}
