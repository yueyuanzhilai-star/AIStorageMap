import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class DoclingRembgCudaTests: XCTestCase {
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

    func testDoclingDefaultAndEnvironmentOverridesWithSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "docling-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customArtifacts = root.appendingPathComponent("custom-docling-artifacts", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let symlinkArtifacts = root.appendingPathComponent("symlink-docling-artifacts", isDirectory: true)

        try writeFile(home.appendingPathComponent(".cache/docling/models/layout.onnx"), bytes: 2048)
        try writeFile(customArtifacts.appendingPathComponent("tableformer.bin"), bytes: 1024)
        try writeFile(xdgCache.appendingPathComponent("docling/models/ocr.onnx"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkArtifacts, withDestinationURL: customArtifacts)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "DOCLING_ARTIFACTS_PATH": customArtifacts.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let docling = try XCTUnwrap(discovered.first { $0.id == "docling-models" })
        XCTAssertEqual(docling.name, "Docling Models")
        XCTAssertEqual(docling.roots.count, 3)
        XCTAssertTrue(docling.roots.allSatisfy { $0.category == .models })

        let resolver = EnvironmentPathResolver(
            environment: ["DOCLING_ARTIFACTS_PATH": symlinkArtifacts.path],
            home: home
        )
        XCTAssertNil(resolver.doclingArtifactsURL(), "DOCLING_ARTIFACTS_PATH symlink must be rejected")
    }

    func testRembgAndDeepFaceDiscoveryWithStrictDeepFaceScoping() throws {
        let root = try makeRealTempDir(prefix: "rembg-deepface-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customRembg = root.appendingPathComponent("custom-rembg", isDirectory: true)
        let xdgData = root.appendingPathComponent("xdg-data", isDirectory: true)
        let customU2Net = root.appendingPathComponent("custom-u2net", isDirectory: true)
        let customDeepFace = root.appendingPathComponent("custom-deepface", isDirectory: true)
        let symlinkDeepFace = root.appendingPathComponent("symlink-deepface", isDirectory: true)

        try writeFile(home.appendingPathComponent(".rembg/u2net.onnx"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".u2net/silueta.onnx"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".deepface/weights/vgg_face.h5"), bytes: 2048)
        try writeFile(customRembg.appendingPathComponent("isnet.onnx"), bytes: 1024)
        try writeFile(xdgData.appendingPathComponent("rembg/bria.onnx"), bytes: 1024)
        try writeFile(customU2Net.appendingPathComponent("u2netp.onnx"), bytes: 1024)
        try writeFile(customDeepFace.appendingPathComponent(".deepface/weights/arcface.h5"), bytes: 1024)
        try writeFile(customDeepFace.appendingPathComponent("unrelated.json"), bytes: 9999)
        try FileManager.default.createSymbolicLink(at: symlinkDeepFace, withDestinationURL: customDeepFace)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "REMBG_HOME": customRembg.path,
                "XDG_DATA_HOME": xdgData.path,
                "U2NET_HOME": customU2Net.path,
                "DEEPFACE_HOME": customDeepFace.path
            ]
        )
        let vision = try XCTUnwrap(discovered.first { $0.id == "rembg-deepface-models" })
        XCTAssertEqual(vision.name, "Rembg / DeepFace Models")
        XCTAssertEqual(vision.roots.count, 7)
        XCTAssertTrue(vision.roots.allSatisfy { $0.category == .models })
        XCTAssertFalse(vision.roots.contains { $0.url.path == customDeepFace.path }, "DEEPFACE_HOME must scope strictly to .deepface/weights")

        let resolver = EnvironmentPathResolver(
            environment: ["DEEPFACE_HOME": symlinkDeepFace.path],
            home: home
        )
        XCTAssertNil(resolver.deepFaceWeightsURL(), "DEEPFACE_HOME base symlink must be rejected")
    }

    func testCudaAndPyTorchExtensionsDiscoveryWithEnvOverrides() throws {
        let root = try makeRealTempDir(prefix: "cuda-torchext-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customCuda = root.appendingPathComponent("custom-cuda-cache", isDirectory: true)
        let customTorchExt = root.appendingPathComponent("custom-torch-ext", isDirectory: true)
        let symlinkCuda = root.appendingPathComponent("symlink-cuda-cache", isDirectory: true)

        try writeFile(home.appendingPathComponent("Library/Application Support/NVIDIA/ComputeCache/v0/kernel.cubin"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".nv/ComputeCache/ptx.bin"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".cache/torch_extensions/py311/ext.so"), bytes: 1024)
        try writeFile(customCuda.appendingPathComponent("jit.cubin"), bytes: 1024)
        try writeFile(customTorchExt.appendingPathComponent("fused_adam.so"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkCuda, withDestinationURL: customCuda)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "CUDA_CACHE_PATH": customCuda.path,
                "TORCH_EXTENSIONS_DIR": customTorchExt.path
            ]
        )
        let cudaExt = try XCTUnwrap(discovered.first { $0.id == "cuda-torch-extensions" })
        XCTAssertEqual(cudaExt.name, "CUDA / PyTorch Extensions Cache")
        XCTAssertEqual(cudaExt.roots.count, 5)
        XCTAssertTrue(cudaExt.roots.allSatisfy { $0.category == .cache })

        let resolver = EnvironmentPathResolver(
            environment: ["CUDA_CACHE_PATH": symlinkCuda.path],
            home: home
        )
        XCTAssertNil(resolver.cudaCacheURL(), "CUDA_CACHE_PATH symlink must be rejected")
    }

    func testStorageHistorySupportsAll75BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 115)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("docling-models"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("rembg-deepface-models"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("cuda-torch-extensions"))
        XCTAssertEqual(AppDiscovery.displayName(for: "docling-models"), "Docling Models")
        XCTAssertEqual(AppDiscovery.displayName(for: "rembg-deepface-models"), "Rembg / DeepFace Models")
        XCTAssertEqual(AppDiscovery.displayName(for: "cuda-torch-extensions"), "CUDA / PyTorch Extensions Cache")
    }
}
