import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class CondaPaddleVisionTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-r35-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    func testCondaPkgsDirsSupportsColonListAndRejectsSymlinks() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("pkgs-a", isDirectory: true)
        let dirB = root.appendingPathComponent("pkgs-b", isDirectory: true)
        try writeFile(dirA.appendingPathComponent("a.conda"), bytes: 512)
        try writeFile(dirB.appendingPathComponent("b.conda"), bytes: 512)

        let symDir = root.appendingPathComponent("pkgs-sym", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symDir, withDestinationURL: dirA)

        let env = EnvironmentPathResolver(
            environment: ["CONDA_PKGS_DIRS": "\(dirA.path):\(symDir.path):\(dirB.path)"],
            home: root
        )
        let resolved = env.condaPkgsURLs().map(\.lastPathComponent)
        XCTAssertEqual(resolved, ["pkgs-a", "pkgs-b"])
    }

    func testCondaCacheExcludesCondarcAndTracksCustomDirs() throws {
        let home = try makeTempDir()
        let custom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: custom)
        }

        try writeFile(home.appendingPathComponent(".conda/pkgs/torch.conda"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".condarc"), bytes: 256)
        try writeFile(custom.appendingPathComponent("cuda.conda"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: ["CONDA_PKGS_DIRS": custom.path]
        )
        let conda = targets.first { $0.id == "conda-cache" }
        XCTAssertNotNil(conda)
        let paths = conda?.roots.map(\.url.path) ?? []
        XCTAssertEqual(paths.count, 2)
        XCTAssertFalse(paths.contains { $0.contains(".condarc") })
    }

    func testPaddleCacheHonorsOverrideAndRejectsSymlink() throws {
        let home = try makeTempDir()
        let custom = try makeTempDir()
        let sym = home.appendingPathComponent("paddle-sym", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: custom)
        }

        try writeFile(home.appendingPathComponent(".paddlex/official_models/ocr.pdparams"), bytes: 1024)
        try writeFile(custom.appendingPathComponent("vl.pdparams"), bytes: 512)
        try FileManager.default.createSymbolicLink(at: sym, withDestinationURL: custom)

        let symEnv = EnvironmentPathResolver(environment: ["PADDLE_PDX_CACHE_HOME": sym.path], home: home)
        XCTAssertNil(symEnv.paddleXCacheURL())

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: ["PADDLE_PDX_CACHE_HOME": custom.path]
        )
        let paddle = targets.first { $0.id == "paddle-cache" }
        XCTAssertNotNil(paddle)
        XCTAssertEqual(paddle?.roots.count, 2)
    }

    func testOcrVisionCacheTracksEasyOCRAndInsightFace() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent(".EasyOCR/model/craft.pth"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".insightface/models/buffalo_l/det.onnx"), bytes: 2048)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let ocr = targets.first { $0.id == "ocr-vision-cache" }
        XCTAssertNotNil(ocr)
        XCTAssertEqual(ocr?.roots.count, 2)
    }
}
