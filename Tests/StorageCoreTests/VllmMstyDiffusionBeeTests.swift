import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class VllmMstyDiffusionBeeTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-r32-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    func testVllmCacheHonorsEnvOverrideAndRejectsSymlink() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let customCache = root.appendingPathComponent("custom-vllm", isDirectory: true)
        try writeFile(customCache.appendingPathComponent("torch_compile_cache/kernel.bin"), bytes: 2048)

        let symlinkCache = root.appendingPathComponent("symlink-vllm", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkCache, withDestinationURL: customCache)

        let realEnv = EnvironmentPathResolver(environment: ["VLLM_CACHE_ROOT": customCache.path], home: root)
        XCTAssertEqual(realEnv.vllmCacheURL()?.lastPathComponent, "custom-vllm")

        let symEnv = EnvironmentPathResolver(environment: ["VLLM_CACHE_ROOT": symlinkCache.path], home: root)
        XCTAssertNil(symEnv.vllmCacheURL())
    }

    func testVllmCacheDiscoveryTracksDefaultAndOverride() throws {
        let home = try makeTempDir()
        let custom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: custom)
        }

        try writeFile(home.appendingPathComponent(".cache/vllm/triton/a.bin"), bytes: 1024)
        try writeFile(custom.appendingPathComponent("torch/b.bin"), bytes: 512)

        let targets = AppDiscovery().discover(home: home, systemApplications: home.appendingPathComponent("Applications", isDirectory: true), environment: ["VLLM_CACHE_ROOT": custom.path])
        let vllm = targets.first { $0.id == "vllm-cache" }
        XCTAssertNotNil(vllm)
        XCTAssertEqual(vllm?.roots.count, 2)
    }

    func testMstyStudioExcludesLocalStorageAndDatabases() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let support = home.appendingPathComponent("Library/Application Support/MstyStudio", isDirectory: true)
        try writeFile(support.appendingPathComponent("GPUCache/shader.bin"), bytes: 512)
        try writeFile(support.appendingPathComponent("Local Storage/leveldb/000001.ldb"), bytes: 4096)
        try writeFile(support.appendingPathComponent("IndexedDB/chat.db"), bytes: 4096)
        try writeFile(support.appendingPathComponent("config.json"), bytes: 512)

        let targets = AppDiscovery().discover(home: home, systemApplications: home.appendingPathComponent("Applications", isDirectory: true), environment: [:])
        let msty = targets.first { $0.id == "msty-studio" }
        XCTAssertNotNil(msty)
        let paths = msty?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/MstyStudio/GPUCache") })
        XCTAssertFalse(paths.contains { $0.contains("Local Storage") || $0.contains("IndexedDB") || $0.contains("config.json") })
    }

    func testDiffusionBeeExcludesUserGeneratedImages() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent(".diffusionbee/downloaded_assets/sdxl.tdict"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".diffusionbee/imported_models/lora.tdict"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".diffusionbee/images/render.png"), bytes: 8192)

        let targets = AppDiscovery().discover(home: home, systemApplications: home.appendingPathComponent("Applications", isDirectory: true), environment: [:])
        let bee = targets.first { $0.id == "diffusionbee" }
        XCTAssertNotNil(bee)
        let paths = bee?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.diffusionbee/downloaded_assets") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.diffusionbee/imported_models") })
        XCTAssertFalse(paths.contains { $0.hasSuffix("/.diffusionbee/images") })
    }
}
