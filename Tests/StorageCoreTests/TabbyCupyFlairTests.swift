import Foundation
import XCTest
@testable import StorageCore

final class TabbyCupyFlairTests: XCTestCase {
    private func makeRealTempDir(prefix: String) throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        guard let resolved = realpath(raw.path, nil) else {
            return raw
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func writeBytes(_ count: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x4B, count: count).write(to: url)
    }

    func testTabbyDiscoveryEnvOverridesAndCredentialExclusion() throws {
        let root = try makeRealTempDir(prefix: "tabby-ml")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let customTabbyRoot = root.appendingPathComponent("custom-tabby-root", isDirectory: true)
        let customModelCache = root.appendingPathComponent("custom-tabby-models", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(2048, to: home.appendingPathComponent(".tabby/models/TabbyML/StarCoder-1B/ggml/model.gguf"))
        try writeBytes(512, to: home.appendingPathComponent(".tabby/index/meta.json"))
        // Sensitive config, auth DB, completion telemetry, and client token must remain strictly untouched.
        try writeBytes(9999, to: home.appendingPathComponent(".tabby/config.toml"))
        try writeBytes(8888, to: home.appendingPathComponent(".tabby/ee/db.sqlite"))
        try writeBytes(7777, to: home.appendingPathComponent(".tabby/events/2026-12-20.json"))
        try writeBytes(6666, to: home.appendingPathComponent(".tabby-client/agent/config.toml"))

        try writeBytes(1024, to: customTabbyRoot.appendingPathComponent("models/Qwen2.5-Coder/model.gguf"))
        try writeBytes(256, to: customTabbyRoot.appendingPathComponent("index/seg.store"))
        try writeBytes(5555, to: customTabbyRoot.appendingPathComponent("config.toml"))
        try writeBytes(4444, to: customTabbyRoot.appendingPathComponent("ee/db.sqlite"))
        try writeBytes(256, to: customModelCache.appendingPathComponent("TabbyML/DeepSeek-Coder/model.gguf"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: [
                "TABBY_ROOT": customTabbyRoot.path,
                "TABBY_MODEL_CACHE_ROOT": customModelCache.path
            ]
        )
        let tabby = try XCTUnwrap(targets.first(where: { $0.id == "tabby-ml" }))
        XCTAssertEqual(tabby.name, "Tabby (TabbyML)")
        XCTAssertEqual(tabby.roots.count, 5)
        XCTAssertFalse(tabby.roots.contains(where: {
            $0.url.path.hasSuffix(".tabby") || $0.url.path.contains(".tabby-client") || $0.url.path.contains("/ee") || $0.url.path.contains("/events")
        }))

        let report = StorageScanner().scan([tabby])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "tabby-ml" }))
        XCTAssertEqual(app.bytes, 4096)
        XCTAssertEqual(app.status, .complete)
    }

    func testCupyNumbaDiscoveryAndEnvOverrides() throws {
        let root = try makeRealTempDir(prefix: "cupy-numba")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let customCupy = root.appendingPathComponent("custom-cupy", isDirectory: true)
        let customNumba = root.appendingPathComponent("custom-numba", isDirectory: true)
        let customXdgCache = root.appendingPathComponent("custom-xdg-cache", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(1024, to: home.appendingPathComponent(".cupy/kernel_cache/kernel_01.cubin"))
        try writeBytes(512, to: home.appendingPathComponent(".cache/numba/fn.nbc"))
        try writeBytes(1024, to: customCupy.appendingPathComponent("kernel_02.cubin"))
        try writeBytes(512, to: customNumba.appendingPathComponent("jit.nbi"))
        try writeBytes(1024, to: customXdgCache.appendingPathComponent("numba/xdg.nbc"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: [
                "CUPY_CACHE_DIR": customCupy.path,
                "NUMBA_CACHE_DIR": customNumba.path,
                "XDG_CACHE_HOME": customXdgCache.path
            ]
        )
        let cache = try XCTUnwrap(targets.first(where: { $0.id == "cupy-numba-cache" }))
        XCTAssertEqual(cache.name, "CuPy / Numba JIT Cache")
        XCTAssertEqual(cache.roots.count, 5)

        let report = StorageScanner().scan([cache])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "cupy-numba-cache" }))
        XCTAssertEqual(app.bytes, 4096)
        XCTAssertEqual(app.status, .complete)
    }

    func testFlairAndAllenNLPDiscoveryAndEnvOverrides() throws {
        let root = try makeRealTempDir(prefix: "flair-allennlp")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let customFlair = root.appendingPathComponent("custom-flair", isDirectory: true)
        let customAllenNLP = root.appendingPathComponent("custom-allennlp", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(1024, to: home.appendingPathComponent(".flair/models/ner-english/pytorch_model.bin"))
        try writeBytes(1024, to: home.appendingPathComponent(".allennlp/cache/model.tar.gz"))
        try writeBytes(1024, to: customFlair.appendingPathComponent("embeddings/glove.gensim"))
        try writeBytes(1024, to: customAllenNLP.appendingPathComponent("datasets/squad.json"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: [
                "FLAIR_CACHE_ROOT": customFlair.path,
                "ALLENNLP_CACHE_ROOT": customAllenNLP.path
            ]
        )
        let nlp = try XCTUnwrap(targets.first(where: { $0.id == "flair-allennlp" }))
        XCTAssertEqual(nlp.name, "Flair / AllenNLP Models")
        XCTAssertEqual(nlp.roots.count, 4)

        let report = StorageScanner().scan([nlp])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "flair-allennlp" }))
        XCTAssertEqual(app.bytes, 4096)
        XCTAssertEqual(app.status, .complete)
    }

    func testEnvResolversRejectSymlinksAndHistoryIncludesAll72Tools() throws {
        let root = try makeRealTempDir(prefix: "r39-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("models"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("index"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("numba"), withIntermediateDirectories: true)

        let link = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "TABBY_ROOT": link.path,
                "TABBY_MODEL_CACHE_ROOT": link.path,
                "CUPY_CACHE_DIR": link.path,
                "NUMBA_CACHE_DIR": link.path,
                "XDG_CACHE_HOME": link.path,
                "FLAIR_CACHE_ROOT": link.path,
                "ALLENNLP_CACHE_ROOT": link.path
            ],
            home: home
        )
        XCTAssertNil(resolver.tabbyModelsURL())
        XCTAssertNil(resolver.tabbyIndexURL())
        XCTAssertNil(resolver.tabbyModelCacheRootURL())
        XCTAssertNil(resolver.cupyCacheURL())
        XCTAssertNil(resolver.numbaCacheURL())
        XCTAssertNil(resolver.numbaXdgCacheURL())
        XCTAssertNil(resolver.flairCacheURL())
        XCTAssertNil(resolver.allenNLPCacheURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 139)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("tabby-ml"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("cupy-numba-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("flair-allennlp"))
    }
}
