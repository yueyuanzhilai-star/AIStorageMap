import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class EnvironmentOverridesTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var apps: URL!
    private var external: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-env-overrides-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        external = root.appendingPathComponent("external-ssd", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testOllamaAndHuggingFaceEnvOverridesDiscoverAndExcludeTokens() throws {
        let customOllama = external.appendingPathComponent("ollama-models", isDirectory: true)
        let customHFHome = external.appendingPathComponent("hf-home", isDirectory: true)
        let customHFHubOverride = external.appendingPathComponent("hf-hub-fast", isDirectory: true)

        try writeFile(customOllama.appendingPathComponent("blobs/sha256-aaa"), size: 12_000)
        try writeFile(customHFHome.appendingPathComponent("datasets/bench/train.parquet"), size: 4_000)
        try writeFile(customHFHome.appendingPathComponent("xet/chunk.bin"), size: 2_000)
        try writeFile(customHFHome.appendingPathComponent("hub/ignored-when-overridden.bin"), size: 9_000)
        // Auth tokens under HF_HOME must NEVER be scanned
        try writeFile(customHFHome.appendingPathComponent("token"), size: 65_536)
        try writeFile(customHFHome.appendingPathComponent("stored_tokens"), size: 65_536)
        // Explicit HF_HUB_CACHE takes precedence over HF_HOME/hub
        try writeFile(customHFHubOverride.appendingPathComponent("models--org--demo/blobs/w.bin"), size: 8_000)

        let env: [String: String] = [
            "OLLAMA_MODELS": customOllama.path,
            "HF_HOME": customHFHome.path,
            "HF_HUB_CACHE": customHFHubOverride.path
        ]

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: env)
        let ollama = try XCTUnwrap(targets.first(where: { $0.id == "ollama" }))
        let hf = try XCTUnwrap(targets.first(where: { $0.id == "huggingface-cache" }))

        for scanRoot in hf.roots {
            XCTAssertFalse(scanRoot.url.lastPathComponent == "token")
            XCTAssertFalse(scanRoot.url.lastPathComponent == "stored_tokens")
            XCTAssertNotEqual(scanRoot.url.standardizedFileURL.path, customHFHome.standardizedFileURL.path)
        }

        let report = StorageScanner().scan([ollama, hf])
        let ollamaUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "ollama" }))
        let hfUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "huggingface-cache" }))

        XCTAssertEqual(ollamaUsage.bytes, 12_000)
        XCTAssertEqual(hfUsage.bytes, 14_000) // 8_000 (HF_HUB_CACHE) + 4_000 (datasets) + 2_000 (xet)
    }

    func testLlamaTorchUvPlaywrightAndXdgEnvOverrides() throws {
        let customLlama = external.appendingPathComponent("llama-cache", isDirectory: true)
        let customTorch = external.appendingPathComponent("torch-home", isDirectory: true)
        let customUV = external.appendingPathComponent("uv-cache", isDirectory: true)
        let customXDGData = external.appendingPathComponent("xdg-data", isDirectory: true)
        let customXDGCache = external.appendingPathComponent("xdg-cache", isDirectory: true)

        try writeFile(customLlama.appendingPathComponent("qwen3-q4.gguf"), size: 10_000)
        try writeFile(customTorch.appendingPathComponent("hub/weights.pt"), size: 6_000)
        try writeFile(customUV.appendingPathComponent("wheels/pkg.whl"), size: 3_000)
        try writeFile(customXDGData.appendingPathComponent("opencode/state.db"), size: 2_500)
        try writeFile(customXDGCache.appendingPathComponent("opencode/cache.bin"), size: 1_500)

        // PLAYWRIGHT_BROWSERS_PATH="0" is Playwright's node_modules sentinel and must be ignored.
        let env: [String: String] = [
            "LLAMA_CACHE": customLlama.path,
            "TORCH_HOME": customTorch.path,
            "UV_CACHE_DIR": customUV.path,
            "PLAYWRIGHT_BROWSERS_PATH": "0",
            "XDG_DATA_HOME": customXDGData.path,
            "XDG_CACHE_HOME": customXDGCache.path
        ]

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: env)
        let llama = try XCTUnwrap(targets.first(where: { $0.id == "llama-cpp" }))
        let torch = try XCTUnwrap(targets.first(where: { $0.id == "pytorch-cache" }))
        let uv = try XCTUnwrap(targets.first(where: { $0.id == "uv-cache" }))
        let opencode = try XCTUnwrap(targets.first(where: { $0.id == "opencode" }))
        XCTAssertNil(targets.first(where: { $0.id == "playwright-mcp" }))

        let report = StorageScanner().scan([llama, torch, uv, opencode])
        XCTAssertEqual(report.apps.first(where: { $0.id == "llama-cpp" })?.bytes, 10_000)
        XCTAssertEqual(report.apps.first(where: { $0.id == "pytorch-cache" })?.bytes, 6_000)
        XCTAssertEqual(report.apps.first(where: { $0.id == "uv-cache" })?.bytes, 3_000)
        XCTAssertEqual(report.apps.first(where: { $0.id == "opencode" })?.bytes, 4_000)
    }

    func testUnsafeBroadRootsAndSymlinkEnvOverridesAreRejected() throws {
        let realTarget = external.appendingPathComponent("real-secret", isDirectory: true)
        try writeFile(realTarget.appendingPathComponent("secret.bin"), size: 9_999)
        let symlinkDir = external.appendingPathComponent("symlink-models", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "OLLAMA_MODELS": symlinkDir.path,
                "HF_HUB_CACHE": "/",
                "LLAMA_CACHE": "/Library",
                "TORCH_HOME": "~",
                "UV_CACHE_DIR": "relative/path",
                "PLAYWRIGHT_BROWSERS_PATH": home.path
            ],
            home: home
        )

        XCTAssertNil(resolver.ollamaModelsURL(), "Symlinked env override must be rejected")
        XCTAssertNil(resolver.huggingFaceHubURL(), "Root / must be rejected")
        XCTAssertNil(resolver.llamaCppCacheURL(), "Broad OS root /Library must be rejected")
        XCTAssertNil(resolver.torchHomeURL(), "Raw ~ home directory must be rejected")
        XCTAssertNil(resolver.uvCacheURL(), "Relative paths must be rejected")
        XCTAssertNil(resolver.playwrightBrowsersURL(), "Exact home path must be rejected")
    }

    func testModelLayerAuditorFollowsOllamaModelsAndHFHubCacheEnvVars() throws {
        let customOllama = external.appendingPathComponent("ollama-audit", isDirectory: true)
        let digestHex = String(repeating: "a", count: 64)
        let orphanHex = String(repeating: "b", count: 64)
        let manifestJSON = """
        {"config":{"digest":"sha256:\(digestHex)"},"layers":[{"digest":"sha256:\(digestHex)"}]}
        """
        try writeFile(customOllama.appendingPathComponent("manifests/registry.ollama.ai/library/demo/latest"), data: Data(manifestJSON.utf8))
        try writeFile(customOllama.appendingPathComponent("blobs/sha256-\(digestHex)"), size: 4_096)
        try writeFile(customOllama.appendingPathComponent("blobs/sha256-\(orphanHex)"), size: 8_192)

        let customHFHub = external.appendingPathComponent("hf-audit-hub", isDirectory: true)
        let repoDir = customHFHub.appendingPathComponent("models--org--demo", isDirectory: true)
        try writeFile(repoDir.appendingPathComponent("refs/main"), data: Data("rev1\n".utf8))
        try writeFile(repoDir.appendingPathComponent("blobs/blob1"), size: 4_096)
        let snapDir = repoDir.appendingPathComponent("snapshots/rev1", isDirectory: true)
        try FileManager.default.createDirectory(at: snapDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: snapDir.appendingPathComponent("model.safetensors").path,
            withDestinationPath: "../../blobs/blob1"
        )

        let audit = ModelLayerAuditor().audit(
            homeDirectory: home,
            environment: [
                "OLLAMA_MODELS": customOllama.path,
                "HF_HUB_CACHE": customHFHub.path
            ]
        )

        XCTAssertEqual(audit.freedBytes, 0)
        XCTAssertTrue(audit.ollama.present)
        XCTAssertEqual(audit.ollama.manifestCount, 1)
        XCTAssertEqual(audit.ollama.orphanedBlobCount, 1)
        XCTAssertTrue(audit.huggingFace.present)
        XCTAssertEqual(audit.huggingFace.repoCount, 1)
        XCTAssertEqual(audit.huggingFace.referencedSnapshotCount, 1)
    }

    func testDuplicateDefaultEnvPathDoesNotDoubleCount() throws {
        let defaultOllama = home.appendingPathComponent(".ollama/models", isDirectory: true)
        try writeFile(defaultOllama.appendingPathComponent("blobs/sha256-dup"), size: 5_000)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["OLLAMA_MODELS": defaultOllama.path]
        )
        let ollama = try XCTUnwrap(targets.first(where: { $0.id == "ollama" }))
        XCTAssertEqual(ollama.roots.count, 1)

        let report = StorageScanner().scan([ollama])
        XCTAssertEqual(report.apps.first?.bytes, 5_000)
    }

    func testResolvedEnvPathsPreservePrivatePrefixForNoFollowScanner() throws {
        let customDir = external.appendingPathComponent("private-prefix-check", isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)

        let symlinkedVarPath = customDir.path.hasPrefix("/private/var/")
            ? String(customDir.path.dropFirst("/private".count))
            : customDir.path

        let resolver = EnvironmentPathResolver(
            environment: [
                "OLLAMA_MODELS": customDir.path,
                "LLAMA_CACHE": symlinkedVarPath
            ],
            home: home
        )

        let resolvedOllama = try XCTUnwrap(resolver.ollamaModelsURL())
        let resolvedLlama = try XCTUnwrap(resolver.llamaCppCacheURL())

        if customDir.path.hasPrefix("/private/var/") {
            XCTAssertTrue(resolvedOllama.path.hasPrefix("/private/var/"))
            XCTAssertTrue(resolvedLlama.path.hasPrefix("/private/var/"))
        }
        XCTAssertEqual(resolvedOllama.path, resolvedLlama.path)
    }

    private func writeFile(_ url: URL, size: Int) throws {
        try writeFile(url, data: Data(repeating: 0x5A, count: size))
    }

    private func writeFile(_ url: URL, data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
