import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class LocalInferenceEcosystemTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var apps: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-inference-ecosystem-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testLlamaCppAndPyTorchWhisperCachesDiscoveredAndMeasured() throws {
        try writeFile("Library/Caches/llama.cpp/qwen2.5-14b-q4_k_m.gguf", size: 16_384)
        try writeFile(".cache/torch/hub/checkpoints/resnet.pt", size: 8_192)
        try writeFile(".cache/whisper/large-v3.pt", size: 4_096)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let llama = try XCTUnwrap(targets.first(where: { $0.id == "llama-cpp" }))
        let pytorch = try XCTUnwrap(targets.first(where: { $0.id == "pytorch-cache" }))

        XCTAssertEqual(AppDiscovery.displayName(for: "llama-cpp"), "llama.cpp")
        XCTAssertEqual(AppDiscovery.displayName(for: "pytorch-cache"), "PyTorch / Whisper Cache")

        let report = StorageScanner().scan([llama, pytorch])
        let llamaUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "llama-cpp" }))
        let pytorchUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "pytorch-cache" }))

        XCTAssertEqual(llamaUsage.bytes, 16_384)
        XCTAssertEqual(llamaUsage.categories.first?.category, .models)
        XCTAssertTrue(llamaUsage.isModelWeightDominated)

        XCTAssertEqual(pytorchUsage.bytes, 12_288)
        XCTAssertEqual(pytorchUsage.categories.first?.category, .models)
        XCTAssertTrue(pytorchUsage.isModelWeightDominated)
    }

    func testComfyUIDiscoveryScopesModelsAndCachesSafely() throws {
        try writeFile("Documents/ComfyUI/models/checkpoints/flux-dev.safetensors", size: 20_000)
        try writeFile("Documents/ComfyUI/output/render_001.png", size: 3_000)
        try writeFile("Library/Application Support/ComfyUI/logs/comfyui.log", size: 1_000)
        try writeFile("Library/Caches/ComfyUI/http.cache", size: 2_000)
        // Sensitive root config/.env files must never be scanned
        try writeFile("Library/Application Support/ComfyUI/.env", size: 50_000)
        try writeFile("Library/Application Support/ComfyUI/extra_models_config.yaml", size: 10_000)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let comfy = try XCTUnwrap(targets.first(where: { $0.id == "comfyui" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "comfyui"), "ComfyUI")

        for scanRoot in comfy.roots {
            XCTAssertFalse(scanRoot.url.lastPathComponent == ".env")
            XCTAssertFalse(scanRoot.url.lastPathComponent == "extra_models_config.yaml")
        }

        let report = StorageScanner().scan([comfy])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 26_000)
        XCTAssertEqual(usage.status, .complete)
    }

    func testJanDiscoveryExcludesSettingsAndApiCredentials() throws {
        try writeFile("Library/Application Support/Jan/data/models/llama3-8b.gguf", size: 12_000)
        try writeFile("Library/Application Support/Jan/data/threads/thread-1/messages.jsonl", size: 4_000)
        try writeFile("jan/logs/app.log", size: 1_500)
        // Sensitive settings & provider API key files MUST NEVER be scanned
        try writeFile("Library/Application Support/Jan/data/settings/openai.json", size: 65_536)
        try writeFile("jan/settings/providers.json", size: 65_536)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let jan = try XCTUnwrap(targets.first(where: { $0.id == "jan" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "jan"), "Jan")

        for scanRoot in jan.roots {
            XCTAssertFalse(scanRoot.url.path.contains("/settings"), "Jan settings/API keys must never be scanned: \(scanRoot.url.path)")
        }

        let report = StorageScanner().scan([jan])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 17_500)
        XCTAssertEqual(usage.status, .complete)
    }

    func testKiloCodeDiscoveryAndSymlinkProtection() throws {
        try writeFile("Library/Application Support/Code/User/globalStorage/kilocode.kilo-code/tasks/task-1/history.json", size: 5_000)
        try writeFile("Library/Application Support/Code/User/globalStorage/kilocode.kilo-code/cache/index.bin", size: 2_500)

        // Symlinked llama.cpp cache must be blocked and never followed
        let outside = root.appendingPathComponent("outside-secret", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 99_999).write(to: outside.appendingPathComponent("secret.gguf"))
        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: caches.appendingPathComponent("llama.cpp"),
            withDestinationURL: outside
        )

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let kilo = try XCTUnwrap(targets.first(where: { $0.id == "kilo-code" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "kilo-code"), "Kilo Code")
        XCTAssertNil(targets.first(where: { $0.id == "llama-cpp" }),
                     "Symlinked llama.cpp cache root must not trigger discovery")

        let report = StorageScanner().scan([kilo])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 7_500)
    }

    func testStorageHistorySupportsAll39BuiltInToolIDs() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 130)
        for id in ["llama-cpp", "comfyui", "jan", "kilo-code", "pytorch-cache"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "StorageHistory.supportedIDs missing \(id)")
        }
    }

    private func writeFile(_ relativePath: String, size: Int) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: size).write(to: url)
    }
}
