import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class TfdsOnnxClearMlTests: XCTestCase {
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

    func testTfdsDataDiscoveryAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "tfds-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customTfds = root.appendingPathComponent("custom-tfds", isDirectory: true)
        let symlinkTfds = root.appendingPathComponent("symlink-tfds", isDirectory: true)

        try writeFile(home.appendingPathComponent("tensorflow_datasets/mnist/3.0.1/mnist-train.tfrecord"), bytes: 2048)
        try writeFile(customTfds.appendingPathComponent("cifar10/3.0.2/cifar10-train.tfrecord"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkTfds, withDestinationURL: customTfds)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: ["TFDS_DATA_DIR": customTfds.path]
        )
        let tfds = try XCTUnwrap(discovered.first { $0.id == "tfds-data" })
        XCTAssertEqual(tfds.name, "TensorFlow Datasets")
        XCTAssertEqual(tfds.roots.count, 2)
        XCTAssertTrue(tfds.roots.allSatisfy { $0.category == .models })

        let resolver = EnvironmentPathResolver(environment: ["TFDS_DATA_DIR": symlinkTfds.path], home: home)
        XCTAssertNil(resolver.tfdsDataURL(), "TFDS_DATA_DIR symlink must be rejected")
    }

    func testOnnxHubAndPygCacheDiscoveryWithStrictHubScoping() throws {
        let root = try makeRealTempDir(prefix: "onnx-pyg-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customOnnx = root.appendingPathComponent("custom-onnx-home", isDirectory: true)
        let customPyg = root.appendingPathComponent("custom-pyg-home", isDirectory: true)
        let symlinkOnnx = root.appendingPathComponent("symlink-onnx-home", isDirectory: true)
        let symlinkPyg = root.appendingPathComponent("symlink-pyg-home", isDirectory: true)

        try writeFile(home.appendingPathComponent(".cache/onnx/hub/resnet50.onnx"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".cache/pyg/cora/data.pt"), bytes: 1024)
        try writeFile(customOnnx.appendingPathComponent("hub/bert.onnx"), bytes: 1024)
        try writeFile(customOnnx.appendingPathComponent("ignored.txt"), bytes: 9999)
        try writeFile(customPyg.appendingPathComponent("ogbn/graph.pt"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkOnnx, withDestinationURL: customOnnx)
        try FileManager.default.createSymbolicLink(at: symlinkPyg, withDestinationURL: customPyg)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "ONNX_HOME": customOnnx.path,
                "PYG_HOME": customPyg.path
            ]
        )
        let onnxPyg = try XCTUnwrap(discovered.first { $0.id == "onnx-pyg-cache" })
        XCTAssertEqual(onnxPyg.name, "ONNX Hub / PyG")
        XCTAssertEqual(onnxPyg.roots.count, 4)
        XCTAssertTrue(onnxPyg.roots.allSatisfy { $0.category == .models })
        XCTAssertFalse(onnxPyg.roots.contains { $0.url.path == customOnnx.path }, "ONNX_HOME must scope strictly to hub/")

        let resolver = EnvironmentPathResolver(
            environment: [
                "ONNX_HOME": symlinkOnnx.path,
                "PYG_HOME": symlinkPyg.path
            ],
            home: home
        )
        XCTAssertNil(resolver.onnxHubURL(), "ONNX_HOME base symlink must be rejected")
        XCTAssertNil(resolver.pygHomeURL(), "PYG_HOME symlink must be rejected")
    }

    func testClearMLCacheDiscoveryAndConfigExclusion() throws {
        let root = try makeRealTempDir(prefix: "clearml-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customClearML = root.appendingPathComponent("custom-clearml-cache", isDirectory: true)
        let symlinkClearML = root.appendingPathComponent("symlink-clearml-cache", isDirectory: true)

        try writeFile(home.appendingPathComponent(".clearml/cache/storage_manager/datasets/d1.zip"), bytes: 2048)
        try writeFile(home.appendingPathComponent("clearml.conf"), bytes: 9999)
        try writeFile(customClearML.appendingPathComponent("artifacts/model.bin"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkClearML, withDestinationURL: customClearML)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: ["CLEARML_CACHE_DIR": customClearML.path]
        )
        let clearml = try XCTUnwrap(discovered.first { $0.id == "clearml-cache" })
        XCTAssertEqual(clearml.name, "ClearML Cache")
        XCTAssertEqual(clearml.roots.count, 2)
        XCTAssertTrue(clearml.roots.allSatisfy { $0.category == .cache })
        XCTAssertFalse(clearml.roots.contains { $0.url.lastPathComponent == "clearml.conf" })

        let resolver = EnvironmentPathResolver(environment: ["CLEARML_CACHE_DIR": symlinkClearML.path], home: home)
        XCTAssertNil(resolver.clearMLCacheURL(), "CLEARML_CACHE_DIR symlink must be rejected")
    }

    func testStorageHistorySupportsAll93BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 106)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("tfds-data"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("onnx-pyg-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("clearml-cache"))
        XCTAssertEqual(AppDiscovery.displayName(for: "tfds-data"), "TensorFlow Datasets")
        XCTAssertEqual(AppDiscovery.displayName(for: "onnx-pyg-cache"), "ONNX Hub / PyG")
        XCTAssertEqual(AppDiscovery.displayName(for: "clearml-cache"), "ClearML Cache")
    }
}
