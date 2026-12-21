import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class LlamaIndexCrawl4AiSklearnTests: XCTestCase {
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

    func testLlamaIndexCacheDefaultAndEnvOverridesWithSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "llamaindex-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customLI = root.appendingPathComponent("custom-llamaindex", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        let symlinkLI = root.appendingPathComponent("symlink-llamaindex", isDirectory: true)

        try writeFile(home.appendingPathComponent(".cache/llama_index/models/embed.bin"), bytes: 2048)
        try writeFile(home.appendingPathComponent("Library/Caches/llama_index/tiktoken.cache"), bytes: 1024)
        try writeFile(customLI.appendingPathComponent("qwen_embed.safetensors"), bytes: 1024)
        try writeFile(xdgCache.appendingPathComponent("llama_index/rerank.bin"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkLI, withDestinationURL: customLI)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "LLAMA_INDEX_CACHE_DIR": customLI.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let llamaIndex = try XCTUnwrap(discovered.first { $0.id == "llamaindex-cache" })
        XCTAssertEqual(llamaIndex.name, "LlamaIndex Cache")
        XCTAssertEqual(llamaIndex.roots.count, 4)
        XCTAssertTrue(llamaIndex.roots.allSatisfy { $0.category == .cache })

        let resolver = EnvironmentPathResolver(
            environment: ["LLAMA_INDEX_CACHE_DIR": symlinkLI.path],
            home: home
        )
        XCTAssertNil(resolver.llamaIndexCacheURL(), "LLAMA_INDEX_CACHE_DIR symlink must be rejected")
    }

    func testCrawl4AICacheStrictSubdirectoryScopingAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "crawl4ai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customBase = root.appendingPathComponent("custom-crawl4ai-base", isDirectory: true)
        let symlinkBase = root.appendingPathComponent("symlink-crawl4ai-base", isDirectory: true)

        try writeFile(home.appendingPathComponent(".crawl4ai/cache/page.html"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".crawl4ai/models/bm25.bin"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".crawl4ai/crawl4ai.db"), bytes: 9999)
        try writeFile(customBase.appendingPathComponent(".crawl4ai/cache/remote.html"), bytes: 1024)
        try writeFile(customBase.appendingPathComponent(".crawl4ai/models/classifier.onnx"), bytes: 1024)
        try writeFile(customBase.appendingPathComponent(".crawl4ai/config.yml"), bytes: 9999)
        try FileManager.default.createSymbolicLink(at: symlinkBase, withDestinationURL: customBase)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "CRAWL4_AI_BASE_DIRECTORY": customBase.path
            ]
        )
        let crawl = try XCTUnwrap(discovered.first { $0.id == "crawl4ai-cache" })
        XCTAssertEqual(crawl.name, "Crawl4AI Cache")
        XCTAssertEqual(crawl.roots.count, 4)
        XCTAssertFalse(crawl.roots.contains { $0.url.path == customBase.path }, "CRAWL4_AI_BASE_DIRECTORY must scope strictly to .crawl4ai/cache and .crawl4ai/models")
        XCTAssertFalse(crawl.roots.contains { $0.url.lastPathComponent == ".crawl4ai" }, "Root .crawl4ai must not be scanned directly")

        let resolver = EnvironmentPathResolver(
            environment: ["CRAWL4_AI_BASE_DIRECTORY": symlinkBase.path],
            home: home
        )
        XCTAssertNil(resolver.crawl4AICacheURL(), "CRAWL4_AI_BASE_DIRECTORY base symlink must be rejected")
        XCTAssertNil(resolver.crawl4AIModelsURL(), "CRAWL4_AI_BASE_DIRECTORY base symlink must be rejected")
    }

    func testSklearnDataDiscoveryAndSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "sklearn-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customSklearn = root.appendingPathComponent("custom-sklearn-data", isDirectory: true)
        let symlinkSklearn = root.appendingPathComponent("symlink-sklearn-data", isDirectory: true)

        try writeFile(home.appendingPathComponent("scikit_learn_data/openml/mnist.gz"), bytes: 2048)
        try writeFile(customSklearn.appendingPathComponent("20news-bydate.pkz"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkSklearn, withDestinationURL: customSklearn)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "SCIKIT_LEARN_DATA": customSklearn.path
            ]
        )
        let sklearn = try XCTUnwrap(discovered.first { $0.id == "sklearn-data" })
        XCTAssertEqual(sklearn.name, "scikit-learn Data")
        XCTAssertEqual(sklearn.roots.count, 2)
        XCTAssertTrue(sklearn.roots.allSatisfy { $0.category == .models })

        let resolver = EnvironmentPathResolver(
            environment: ["SCIKIT_LEARN_DATA": symlinkSklearn.path],
            home: home
        )
        XCTAssertNil(resolver.scikitLearnDataURL(), "SCIKIT_LEARN_DATA symlink must be rejected")
    }

    func testStorageHistorySupportsAll81BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 127)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("llamaindex-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("crawl4ai-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("sklearn-data"))
        XCTAssertEqual(AppDiscovery.displayName(for: "llamaindex-cache"), "LlamaIndex Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "crawl4ai-cache"), "Crawl4AI Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "sklearn-data"), "scikit-learn Data")
    }
}
