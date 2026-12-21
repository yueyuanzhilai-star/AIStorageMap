import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class SglangDspyFvcoreTests: XCTestCase {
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

    func testSglangCacheDefaultAndEnvOverridesWithSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "sglang-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customDG = root.appendingPathComponent("custom-sglang-dg", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let symlinkDG = root.appendingPathComponent("symlink-sglang-dg", isDirectory: true)

        try writeFile(home.appendingPathComponent(".cache/sglang/jit_kernel.cubin"), bytes: 2048)
        try writeFile(customDG.appendingPathComponent("deepgemm_fp8.so"), bytes: 1024)
        try writeFile(xdgCache.appendingPathComponent("sglang/triton_cache.bin"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkDG, withDestinationURL: customDG)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "SGLANG_DG_CACHE_DIR": customDG.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let sglang = try XCTUnwrap(discovered.first { $0.id == "sglang-cache" })
        XCTAssertEqual(sglang.name, "SGLang Cache")
        XCTAssertEqual(sglang.roots.count, 3)
        XCTAssertTrue(sglang.roots.allSatisfy { $0.category == .cache })

        let resolver = EnvironmentPathResolver(
            environment: ["SGLANG_DG_CACHE_DIR": symlinkDG.path],
            home: home
        )
        XCTAssertNil(resolver.sglangDGCacheURL(), "SGLANG_DG_CACHE_DIR symlink must be rejected")
    }

    func testDspyCacheDiscoveryAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "dspy-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customDspy = root.appendingPathComponent("custom-dspy-cache", isDirectory: true)
        let symlinkDspy = root.appendingPathComponent("symlink-dspy-cache", isDirectory: true)

        try writeFile(home.appendingPathComponent(".dspy_cache/cache.db"), bytes: 2048)
        try writeFile(customDspy.appendingPathComponent("fanout.db"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkDspy, withDestinationURL: customDspy)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "DSPY_CACHEDIR": customDspy.path
            ]
        )
        let dspy = try XCTUnwrap(discovered.first { $0.id == "dspy-cache" })
        XCTAssertEqual(dspy.name, "DSPy Cache")
        XCTAssertEqual(dspy.roots.count, 2)
        XCTAssertTrue(dspy.roots.allSatisfy { $0.category == .cache })

        let resolver = EnvironmentPathResolver(
            environment: ["DSPY_CACHEDIR": symlinkDspy.path],
            home: home
        )
        XCTAssertNil(resolver.dspyCacheURL(), "DSPY_CACHEDIR symlink must be rejected")
    }

    func testFvcoreDetectron2DiscoveryAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "fvcore-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customFvcore = root.appendingPathComponent("custom-fvcore-cache", isDirectory: true)
        let symlinkFvcore = root.appendingPathComponent("symlink-fvcore-cache", isDirectory: true)

        try writeFile(home.appendingPathComponent(".torch/iopath_cache/detectron2/model_final.pkl"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".torch/fvcore_cache/mask_rcnn.pkl"), bytes: 1024)
        try writeFile(customFvcore.appendingPathComponent("retinanet.pkl"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkFvcore, withDestinationURL: customFvcore)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "FVCORE_CACHE": customFvcore.path
            ]
        )
        let fvcore = try XCTUnwrap(discovered.first { $0.id == "fvcore-detectron2" })
        XCTAssertEqual(fvcore.name, "Detectron2 / fvcore Cache")
        XCTAssertEqual(fvcore.roots.count, 3)
        XCTAssertTrue(fvcore.roots.allSatisfy { $0.category == .models })
        XCTAssertNil(discovered.first { $0.id == "pytorch-cache" }, "~/.torch must remain disjoint from pytorch-cache (~/.cache/torch)")

        let resolver = EnvironmentPathResolver(
            environment: ["FVCORE_CACHE": symlinkFvcore.path],
            home: home
        )
        XCTAssertNil(resolver.fvcoreCacheURL(), "FVCORE_CACHE symlink must be rejected")
    }

    func testStorageHistorySupportsAll78BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 100)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("sglang-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("dspy-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("fvcore-detectron2"))
        XCTAssertEqual(AppDiscovery.displayName(for: "sglang-cache"), "SGLang Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "dspy-cache"), "DSPy Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "fvcore-detectron2"), "Detectron2 / fvcore Cache")
    }
}
