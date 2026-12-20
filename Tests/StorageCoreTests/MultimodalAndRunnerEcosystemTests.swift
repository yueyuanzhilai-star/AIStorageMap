import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class MultimodalAndRunnerEcosystemTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-multimodal-runner-\(UUID().uuidString)", isDirectory: true)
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

    func testDrawThingsDiscoversSandboxedModelsAndCachesWhileExcludingPreferences() throws {
        let container = "Library/Containers/com.liuliu.draw-things/Data"
        try writeBytes(16_384, to: container + "/Documents/Models/flux_1_dev_q8p.ckpt")
        try writeBytes(2_048, to: container + "/Library/Caches/com.liuliu.draw-things/Cache.db")
        try writeBytes(9_999, to: container + "/Library/Preferences/com.liuliu.draw-things.plist")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let dt = try XCTUnwrap(targets.first(where: { $0.id == "draw-things" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "draw-things"), "Draw Things")
        XCTAssertTrue(dt.roots.allSatisfy { !$0.url.path.contains("/Preferences") })

        let report = StorageScanner().scan([dt])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 18_432)
        let items = StorageReview.items(for: app)
        let modelsItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/Documents/Models") }))
        XCTAssertEqual(modelsItem.location.category, .models)
        XCTAssertEqual(modelsItem.group, .keep)
    }

    func testDockerModelRunnerSupportsModelsPathOverrideRejectsSymlinksAndExcludesAuthConfig() throws {
        try writeBytes(8_192, to: ".docker/models/blobs/sha256-qwen3")
        try writeBytes(9_999, to: ".docker/config.json")

        let customModels = root.appendingPathComponent("custom-docker-models", isDirectory: true)
        try writeBytes(4_096, to: "blobs/sha256-llama4", under: customModels)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["MODELS_PATH": customModels.path]
        )
        let docker = try XCTUnwrap(targets.first(where: { $0.id == "docker-models" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "docker-models"), "Docker Model Runner")
        XCTAssertTrue(docker.roots.allSatisfy { !$0.url.path.hasSuffix("/.docker") && !$0.url.path.hasSuffix("config.json") })

        let report = StorageScanner().scan([docker])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 12_288)
        XCTAssertTrue(StorageReview.items(for: app).allSatisfy { $0.location.category == .models && $0.group == .keep })

        let symlinkPath = root.appendingPathComponent("docker-models-link")
        try FileManager.default.createSymbolicLink(at: symlinkPath, withDestinationURL: customModels)
        let resolver = EnvironmentPathResolver(
            environment: ["MODELS_PATH": symlinkPath.path],
            home: home
        )
        XCTAssertNil(resolver.dockerModelsPathURL())
    }

    func testAnythingLLMDesktopMeasuresModelsVectorStoreAndCacheWhileExcludingDatabase() throws {
        let storage = "Library/Application Support/anythingllm-desktop/storage"
        try writeBytes(8_192, to: storage + "/models/downloaded/qwen.gguf")
        try writeBytes(2_048, to: storage + "/lancedb/workspace.lance")
        try writeBytes(1_024, to: storage + "/documents/custom-documents/spec.json")
        try writeBytes(512, to: storage + "/direct-uploads/raw.pdf")
        try writeBytes(768, to: storage + "/vector-cache/embed.json")
        try writeBytes(256, to: storage + "/logs/server.log")
        try writeBytes(9_999, to: storage + "/anythingllm.db")
        try writeBytes(8_888, to: storage + "/.env")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let anything = try XCTUnwrap(targets.first(where: { $0.id == "anythingllm" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "anythingllm"), "AnythingLLM")
        XCTAssertTrue(anything.roots.allSatisfy { !$0.url.path.hasSuffix("/storage") && !$0.url.path.hasSuffix("anythingllm.db") && !$0.url.path.hasSuffix(".env") })

        let report = StorageScanner().scan([anything])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 8_192 + 2_048 + 1_024 + 512 + 768 + 256)
        let items = StorageReview.items(for: app)
        let modelItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/models") }))
        XCTAssertEqual(modelItem.location.category, .models)
        XCTAssertEqual(modelItem.group, .keep)
        let logItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/logs") }))
        XCTAssertEqual(logItem.location.category, .logs)
        XCTAssertEqual(logItem.group, .verify)
    }

    func testLMStudioServerLogsAndOpenClawAgentsTracesAreDiscoveredSafely() throws {
        try writeBytes(1_536, to: ".lmstudio/server-logs/2026-12-20.log")
        try writeBytes(2_048, to: ".openclaw/agents/main/sessions/trace.jsonl")
        let customState = root.appendingPathComponent("openclaw-agents-state", isDirectory: true)
        try writeBytes(1_024, to: "agents/worker/trace.jsonl", under: customState)
        try writeBytes(9_999, to: "openclaw.json", under: customState)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["OPENCLAW_STATE_DIR": customState.path]
        )
        let lm = try XCTUnwrap(targets.first(where: { $0.id == "lm-studio" }))
        let openclaw = try XCTUnwrap(targets.first(where: { $0.id == "openclaw" }))

        let lmReport = StorageScanner().scan([lm])
        let lmApp = try XCTUnwrap(lmReport.apps.first)
        XCTAssertEqual(lmApp.bytes, 1_536)
        let lmLog = try XCTUnwrap(StorageReview.items(for: lmApp).first(where: { $0.location.path.hasSuffix("/server-logs") }))
        XCTAssertEqual(lmLog.location.category, .logs)
        XCTAssertEqual(lmLog.group, .verify)

        let clawReport = StorageScanner().scan([openclaw])
        let clawApp = try XCTUnwrap(clawReport.apps.first)
        XCTAssertEqual(clawApp.bytes, 3_072)
        XCTAssertTrue(StorageReview.items(for: clawApp).allSatisfy { $0.location.category == .sessions && $0.group == .keep })
    }
}
