import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class PixiKerasPerplexityTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-r34-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    func testPixiAndRattlerEnvPrecedenceAndSymlinkRejection() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let pixiDir = root.appendingPathComponent("custom-pixi", isDirectory: true)
        let rattlerDir = root.appendingPathComponent("custom-rattler", isDirectory: true)
        try writeFile(pixiDir.appendingPathComponent("a.conda"), bytes: 512)
        try writeFile(rattlerDir.appendingPathComponent("b.conda"), bytes: 512)

        let symDir = root.appendingPathComponent("symlink-pixi", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symDir, withDestinationURL: pixiDir)

        let bothEnv = EnvironmentPathResolver(
            environment: ["PIXI_CACHE_DIR": pixiDir.path, "RATTLER_CACHE_DIR": rattlerDir.path],
            home: root
        )
        XCTAssertEqual(bothEnv.pixiCacheURL()?.lastPathComponent, "custom-pixi")

        let fallbackEnv = EnvironmentPathResolver(
            environment: ["RATTLER_CACHE_DIR": rattlerDir.path],
            home: root
        )
        XCTAssertEqual(fallbackEnv.pixiCacheURL()?.lastPathComponent, "custom-rattler")

        let symEnv = EnvironmentPathResolver(
            environment: ["PIXI_CACHE_DIR": symDir.path],
            home: root
        )
        XCTAssertNil(symEnv.pixiCacheURL())
    }

    func testPixiCacheDiscoveryTracksDefaultAndOverride() throws {
        let home = try makeTempDir()
        let custom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: custom)
        }

        try writeFile(home.appendingPathComponent("Library/Caches/rattler/pkg.conda"), bytes: 1024)
        try writeFile(custom.appendingPathComponent("extra.conda"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: ["PIXI_CACHE_DIR": custom.path]
        )
        let pixi = targets.first { $0.id == "pixi-cache" }
        XCTAssertNotNil(pixi)
        XCTAssertEqual(pixi?.roots.count, 2)
    }

    func testKerasCacheExcludesConfigJson() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent(".keras/models/vgg16.h5"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".keras/datasets/mnist.npz"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".keras/keras.json"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let keras = targets.first { $0.id == "keras-cache" }
        XCTAssertNotNil(keras)
        let paths = keras?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.keras/models") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.keras/datasets") })
        XCTAssertFalse(paths.contains { $0.contains("keras.json") })
    }

    func testPerplexityDesktopExcludesApplicationSupport() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent("Library/Caches/ai.perplexity.macv3/cache.db"), bytes: 1024)
        try writeFile(home.appendingPathComponent("Library/Application Support/ai.perplexity.macv3/session.db"), bytes: 4096)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let pplx = targets.first { $0.id == "perplexity-desktop" }
        XCTAssertNotNil(pplx)
        let paths = pplx?.roots.map(\.url.path) ?? []
        XCTAssertTrue(paths.contains { $0.hasSuffix("/Caches/ai.perplexity.macv3") })
        XCTAssertFalse(paths.contains { $0.contains("Application Support/ai.perplexity.macv3") })
    }
}
