import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class SiliconAndGatewayEcosystemTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-silicon-gw-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        applications = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func writeBytes(_ count: Int, to relativePath: String, under base: URL? = nil) throws {
        let url = (base ?? home).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: count).write(to: url)
    }

    func testOMLXDiscoversSSDKVCacheAndLogsWhileExcludingSettingsAndEnv() throws {
        try writeBytes(8_192, to: ".omlx/cache/prefix-001.safetensors")
        try writeBytes(1_024, to: ".omlx/logs/server.log")
        try writeBytes(9_999, to: ".omlx/settings.json")
        try writeBytes(8_888, to: ".omlx/.env")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let omlx = try XCTUnwrap(targets.first(where: { $0.id == "omlx" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "omlx"), "oMLX")
        XCTAssertTrue(omlx.roots.allSatisfy { !$0.url.path.hasSuffix("/.omlx") && !$0.url.path.hasSuffix("settings.json") && !$0.url.path.hasSuffix(".env") })

        let report = StorageScanner().scan([omlx])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 9_216)
        let items = StorageReview.items(for: app)
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.group == .verify })
    }

    func testOpenClawSupportsStateDirOverrideAndExcludesConfigSecrets() throws {
        try writeBytes(2_048, to: ".openclaw/sessions/s1.jsonl")
        try writeBytes(1_024, to: ".openclaw/logs/openclaw-2026-12-20.log")
        try writeBytes(9_999, to: ".openclaw/openclaw.json")

        let customState = root.appendingPathComponent("openclaw-state", isDirectory: true)
        try writeBytes(512, to: "tmp/openclaw-501/fallback.log", under: customState)
        try writeBytes(768, to: "cache/index.bin", under: customState)
        try writeBytes(8_888, to: "openclaw.json", under: customState)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["OPENCLAW_STATE_DIR": customState.path]
        )
        let openclaw = try XCTUnwrap(targets.first(where: { $0.id == "openclaw" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "openclaw"), "OpenClaw")
        XCTAssertTrue(openclaw.roots.allSatisfy { !$0.url.path.hasSuffix("/.openclaw") && !$0.url.path.hasSuffix("/openclaw-state") })

        let report = StorageScanner().scan([openclaw])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 2_048 + 1_024 + 512 + 768)
        let items = StorageReview.items(for: app)
        let sessionItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/sessions") }))
        XCTAssertEqual(sessionItem.group, .keep)
        let logItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/logs") }))
        XCTAssertEqual(logItem.group, .verify)
    }

    func testModelScopeCacheSupportsOverrideAndRejectsSymlinks() throws {
        try writeBytes(4_096, to: ".cache/modelscope/hub/Qwen/model.safetensors")
        try writeBytes(1_024, to: ".cache/modelscope/datasets/d1/data.parquet")

        let customCache = root.appendingPathComponent("custom-modelscope", isDirectory: true)
        try writeBytes(2_048, to: "hub/DeepSeek/weights.bin", under: customCache)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["MODELSCOPE_CACHE": customCache.path]
        )
        let ms = try XCTUnwrap(targets.first(where: { $0.id == "modelscope-cache" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "modelscope-cache"), "ModelScope Cache")

        let report = StorageScanner().scan([ms])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 7_168)
        XCTAssertTrue(StorageReview.items(for: app).allSatisfy { $0.location.category == .models && $0.group == .keep })

        let symlinkPath = root.appendingPathComponent("modelscope-link")
        try FileManager.default.createSymbolicLink(at: symlinkPath, withDestinationURL: customCache)
        let resolver = EnvironmentPathResolver(
            environment: ["MODELSCOPE_CACHE": symlinkPath.path],
            home: home
        )
        XCTAssertNil(resolver.modelScopeCacheURL())
    }

    func testLMStudioDiscoversLegacyModelCacheAndBackendRuntimes() throws {
        try writeBytes(4_096, to: ".cache/lm-studio/models/lmstudio-community/qwen3.gguf")
        try writeBytes(2_048, to: ".lmstudio/extensions/backends/vendor/llama.so")
        try writeBytes(1_024, to: ".cache/lm-studio/extensions/backends/vendor/mlx.so")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let lm = try XCTUnwrap(targets.first(where: { $0.id == "lm-studio" }))
        let report = StorageScanner().scan([lm])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 7_168)

        let items = StorageReview.items(for: app)
        let legacyModels = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix(".cache/lm-studio/models") }))
        XCTAssertEqual(legacyModels.location.category, .models)
        XCTAssertEqual(legacyModels.group, .keep)
        let backendItems = items.filter { $0.location.path.contains("extensions/backends") }
        XCTAssertEqual(backendItems.count, 2)
        XCTAssertTrue(backendItems.allSatisfy { $0.location.category == .environment && $0.location.role == .runtime })
    }
}
