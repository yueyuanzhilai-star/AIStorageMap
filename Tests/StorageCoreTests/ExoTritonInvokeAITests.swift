import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class ExoTritonInvokeAITests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-r33-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    func testEnvOverridesHonorRealDirsAndRejectSymlinks() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let exoDir = root.appendingPathComponent("custom-exo", isDirectory: true)
        let tritonDir = root.appendingPathComponent("custom-triton", isDirectory: true)
        let invokeRoot = root.appendingPathComponent("custom-invoke", isDirectory: true)
        try writeFile(exoDir.appendingPathComponent("model.safetensors"), bytes: 1024)
        try writeFile(tritonDir.appendingPathComponent("kernel.cubin"), bytes: 512)
        try writeFile(invokeRoot.appendingPathComponent("models/sdxl.safetensors"), bytes: 2048)
        try writeFile(invokeRoot.appendingPathComponent("cache/tmp.bin"), bytes: 256)

        let symDir = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symDir, withDestinationURL: exoDir)

        let realEnv = EnvironmentPathResolver(
            environment: [
                "EXO_DEFAULT_MODELS_DIR": exoDir.path,
                "TRITON_CACHE_DIR": tritonDir.path,
                "INVOKEAI_ROOT": invokeRoot.path
            ],
            home: root
        )
        XCTAssertEqual(realEnv.exoDefaultModelsURL()?.lastPathComponent, "custom-exo")
        XCTAssertEqual(realEnv.tritonCacheURL()?.lastPathComponent, "custom-triton")
        XCTAssertEqual(realEnv.invokeAIModelsURL()?.lastPathComponent, "models")
        XCTAssertEqual(realEnv.invokeAICacheURL()?.lastPathComponent, "cache")

        let symEnv = EnvironmentPathResolver(
            environment: [
                "EXO_DEFAULT_MODELS_DIR": symDir.path,
                "TRITON_CACHE_DIR": symDir.path
            ],
            home: root
        )
        XCTAssertNil(symEnv.exoDefaultModelsURL())
        XCTAssertNil(symEnv.tritonCacheURL())
    }

    func testExoDiscoveryExcludesConfigDirectory() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent(".exo/models/qwen/weights.safetensors"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".config/exo/settings.json"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let exo = targets.first { $0.id == "exo" }
        XCTAssertNotNil(exo)
        let paths = exo?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.exo/models") })
        XCTAssertFalse(paths.contains { $0.contains(".config/exo") })
    }

    func testTritonCacheDiscoveryCombinesDefaultAndOverride() throws {
        let home = try makeTempDir()
        let custom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: custom)
        }

        try writeFile(home.appendingPathComponent(".triton/cache/a.cubin"), bytes: 1024)
        try writeFile(custom.appendingPathComponent("b.cubin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: ["TRITON_CACHE_DIR": custom.path]
        )
        let triton = targets.first { $0.id == "triton-cache" }
        XCTAssertNotNil(triton)
        XCTAssertEqual(triton?.roots.count, 2)
    }

    func testInvokeAIExcludesOutputsAndDatabases() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent("invokeai/models/flux.safetensors"), bytes: 2048)
        try writeFile(home.appendingPathComponent("invokeai/outputs/render.png"), bytes: 8192)
        try writeFile(home.appendingPathComponent("invokeai/databases/invokeai.db"), bytes: 4096)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let invoke = targets.first { $0.id == "invokeai" }
        XCTAssertNotNil(invoke)
        let paths = invoke?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/invokeai/models") })
        XCTAssertFalse(paths.contains { $0.contains("/outputs") || $0.contains("/databases") })
    }
}
