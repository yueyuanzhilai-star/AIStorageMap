import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class WandbFlashInferNlpTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        let dir = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-r37-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
    }

    func testWandbCacheHonorsEnvOverridesRejectsSymlinksAndExcludesCredentials() throws {
        let home = try makeTempDir()
        let customCache = try makeTempDir()
        let customData = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: customCache)
            try? FileManager.default.removeItem(at: customData)
        }

        try writeFile(home.appendingPathComponent(".cache/wandb/artifacts/obj.bin"), bytes: 2048)
        try writeFile(home.appendingPathComponent(".cache/wandb-data/staging.tar"), bytes: 1024)
        // Credentials must remain strictly outside the W&B cache scan footprint
        try writeFile(home.appendingPathComponent(".netrc"), bytes: 512)
        try writeFile(home.appendingPathComponent(".config/wandb/settings"), bytes: 512)

        try writeFile(customCache.appendingPathComponent("artifact.bin"), bytes: 1024)
        try writeFile(customData.appendingPathComponent("upload.bin"), bytes: 512)

        let symCache = home.appendingPathComponent("sym-wandb-cache", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symCache, withDestinationURL: customCache)

        let symResolver = EnvironmentPathResolver(environment: ["WANDB_CACHE_DIR": symCache.path], home: home)
        XCTAssertNil(symResolver.wandbCacheURL())

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [
                "WANDB_CACHE_DIR": customCache.path,
                "WANDB_DATA_DIR": customData.path
            ]
        )
        let wandb = try XCTUnwrap(targets.first { $0.id == "wandb-cache" })
        XCTAssertEqual(AppDiscovery.displayName(for: "wandb-cache"), "Weights & Biases Cache")
        XCTAssertEqual(wandb.roots.count, 4)
        for root in wandb.roots {
            XCTAssertFalse(root.url.path.contains(".netrc"))
            XCTAssertFalse(root.url.path.contains(".config/wandb"))
        }

        let report = StorageScanner().scan([wandb])
        XCTAssertEqual(report.apps.first?.bytes, 4608)
    }

    func testFlashInferWorkspaceBaseAppendsSubdirAndRejectsBaseSymlink() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let workspaceBase = root.appendingPathComponent("fi-workspace", isDirectory: true)
        try writeFile(workspaceBase.appendingPathComponent(".cache/flashinfer/93a/kernel.cubin"), bytes: 4096)

        let symBase = root.appendingPathComponent("fi-workspace-sym", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symBase, withDestinationURL: workspaceBase)

        let realEnv = EnvironmentPathResolver(environment: ["FLASHINFER_WORKSPACE_BASE": workspaceBase.path], home: root)
        XCTAssertEqual(realEnv.flashInferCacheURL()?.lastPathComponent, "flashinfer")

        let symEnv = EnvironmentPathResolver(environment: ["FLASHINFER_WORKSPACE_BASE": symBase.path], home: root)
        XCTAssertNil(symEnv.flashInferCacheURL())
    }

    func testFlashInferAndJaxCachesCombinedDiscovery() throws {
        let home = try makeTempDir()
        let fiBase = try makeTempDir()
        let jaxCustom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: fiBase)
            try? FileManager.default.removeItem(at: jaxCustom)
        }

        try writeFile(home.appendingPathComponent(".cache/flashinfer/default.cubin"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".cache/jax_cache/xla_jit.bin"), bytes: 2048)
        try writeFile(fiBase.appendingPathComponent(".cache/flashinfer/custom.cubin"), bytes: 512)
        try writeFile(jaxCustom.appendingPathComponent("autotune.cache"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [
                "FLASHINFER_WORKSPACE_BASE": fiBase.path,
                "JAX_COMPILATION_CACHE_DIR": jaxCustom.path
            ]
        )
        let combined = try XCTUnwrap(targets.first { $0.id == "flashinfer-jax-cache" })
        XCTAssertEqual(AppDiscovery.displayName(for: "flashinfer-jax-cache"), "FlashInfer / JAX Cache")
        XCTAssertEqual(combined.roots.count, 4)

        let report = StorageScanner().scan([combined])
        XCTAssertEqual(report.apps.first?.bytes, 4096)
    }

    func testStanzaAndGensimModelsDiscoveryAndEnvOverrides() throws {
        let home = try makeTempDir()
        let stanzaCustom = try makeTempDir()
        let gensimCustom = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: stanzaCustom)
            try? FileManager.default.removeItem(at: gensimCustom)
        }

        try writeFile(home.appendingPathComponent("stanza_resources/en/tokenize/combined.pt"), bytes: 2048)
        try writeFile(home.appendingPathComponent("gensim-data/glove-wiki-gigaword-100/glove.gz"), bytes: 4096)
        try writeFile(stanzaCustom.appendingPathComponent("zh/ner.pt"), bytes: 1024)
        try writeFile(gensimCustom.appendingPathComponent("word2vec/model.bin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: home.appendingPathComponent("Applications", isDirectory: true),
            environment: [
                "STANZA_RESOURCES_DIR": stanzaCustom.path,
                "GENSIM_DATA_DIR": gensimCustom.path
            ]
        )
        let nlp = try XCTUnwrap(targets.first { $0.id == "nlp-models" })
        XCTAssertEqual(AppDiscovery.displayName(for: "nlp-models"), "Stanza / Gensim Models")
        XCTAssertEqual(nlp.roots.count, 4)

        let report = StorageScanner().scan([nlp])
        XCTAssertEqual(report.apps.first?.bytes, 7680)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("wandb-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("flashinfer-jax-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("nlp-models"))
    }
}
