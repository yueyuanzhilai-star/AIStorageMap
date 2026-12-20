import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class PipNltkCompilerCacheTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-r36-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    func testPipCacheHonorsEnvOverrideAndRejectsSymlink() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let customPip = root.appendingPathComponent("custom-pip", isDirectory: true)
        try writeFile(customPip.appendingPathComponent("torch.whl"), bytes: 2048)
        let symPip = root.appendingPathComponent("sym-pip", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symPip, withDestinationURL: customPip)

        let realEnv = EnvironmentPathResolver(environment: ["PIP_CACHE_DIR": customPip.path], home: root)
        XCTAssertEqual(realEnv.pipCacheURL()?.lastPathComponent, "custom-pip")

        let symEnv = EnvironmentPathResolver(environment: ["PIP_CACHE_DIR": symPip.path], home: root)
        XCTAssertNil(symEnv.pipCacheURL())
    }

    func testPipCacheExcludesPipConfAndNetrc() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeFile(home.appendingPathComponent("Library/Caches/pip/wheels/a.whl"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".pip/pip.conf"), bytes: 256)
        try writeFile(home.appendingPathComponent(".netrc"), bytes: 128)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [:]
        )
        let pip = targets.first { $0.id == "pip-cache" }
        XCTAssertNotNil(pip)
        let paths = pip?.roots.map(\.url.path) ?? []
        XCTAssertEqual(paths.count, 1)
        XCTAssertFalse(paths.contains { $0.contains("pip.conf") || $0.contains(".netrc") })
    }

    func testNltkDataSupportsColonListAndRejectsSymlinks() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let d1 = root.appendingPathComponent("nltk-1", isDirectory: true)
        let d2 = root.appendingPathComponent("nltk-2", isDirectory: true)
        try writeFile(d1.appendingPathComponent("punkt.zip"), bytes: 512)
        try writeFile(d2.appendingPathComponent("wordnet.zip"), bytes: 512)
        let sym = root.appendingPathComponent("nltk-sym", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: sym, withDestinationURL: d1)

        let env = EnvironmentPathResolver(
            environment: ["NLTK_DATA": "\(d1.path):\(sym.path):\(d2.path)"],
            home: root
        )
        XCTAssertEqual(env.nltkDataURLs().map(\.lastPathComponent), ["nltk-1", "nltk-2"])
    }

    func testMlCompilerCacheCombinesInductorTfhubAndTiktoken() throws {
        let home = try makeTempDir()
        let inductor = try makeTempDir()
        let tfhub = try makeTempDir()
        let tiktoken = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: inductor)
            try? FileManager.default.removeItem(at: tfhub)
            try? FileManager.default.removeItem(at: tiktoken)
        }

        try writeFile(inductor.appendingPathComponent("kernel.so"), bytes: 1024)
        try writeFile(tfhub.appendingPathComponent("model.pb"), bytes: 2048)
        try writeFile(tiktoken.appendingPathComponent("cl100k_base.tiktoken"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [
                "TORCHINDUCTOR_CACHE_DIR": inductor.path,
                "TFHUB_CACHE_DIR": tfhub.path,
                "TIKTOKEN_CACHE_DIR": tiktoken.path
            ]
        )
        let ml = targets.first { $0.id == "ml-compiler-cache" }
        XCTAssertNotNil(ml)
        XCTAssertEqual(ml?.roots.count, 3)
    }
}
