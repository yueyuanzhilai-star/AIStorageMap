import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class FoundryRamaLamaKritaPodmanTests: XCTestCase {
    private func makeRealTempDir(prefix: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        guard let cPath = realpath(base.path, nil) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { free(cPath) }
        return URL(fileURLWithPath: String(cString: cPath), isDirectory: true)
    }

    private func writeFile(at url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
    }

    func testFoundryLocalScopesStrictlyToCacheModels() throws {
        let root = try makeRealTempDir(prefix: "foundry-local-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".foundry/cache/models/phi-4/model.onnx"), bytes: 2048)
        try writeFile(at: home.appendingPathComponent(".foundry/config.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".foundry/auth.json"), bytes: 8888)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let foundry = try XCTUnwrap(targets.first(where: { $0.id == "foundry-local" }))
        XCTAssertEqual(foundry.name, "Foundry Local")
        XCTAssertEqual(AppDiscovery.displayName(for: "foundry-local"), "Foundry Local")

        let report = StorageScanner().scan([foundry])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        XCTAssertFalse((usage.locations ?? []).contains(where: { $0.path.contains("config.json") || $0.path.contains("auth.json") }))
    }

    func testRamaLamaDefaultAndEnvOverridesExcludeConfig() throws {
        let root = try makeRealTempDir(prefix: "ramalama-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customStore = root.appendingPathComponent("custom-ramalama-store", isDirectory: true)
        let customXdg = root.appendingPathComponent("custom-xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".local/share/ramalama/store/llama.gguf"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".config/ramalama/ramalama.conf"), bytes: 9999)
        try writeFile(at: customStore.appendingPathComponent("models/qwen.gguf"), bytes: 1024)
        try writeFile(at: customXdg.appendingPathComponent("ramalama/store/gemma.gguf"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "RAMALAMA_STORE": customStore.path,
                "XDG_DATA_HOME": customXdg.path
            ]
        )
        let ramalama = try XCTUnwrap(targets.first(where: { $0.id == "ramalama" }))
        XCTAssertEqual(ramalama.name, "RamaLama")
        XCTAssertEqual(AppDiscovery.displayName(for: "ramalama"), "RamaLama")

        let report = StorageScanner().scan([ramalama])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        XCTAssertFalse((usage.locations ?? []).contains(where: { $0.path.contains("ramalama.conf") }))
    }

    func testKritaAIDiffusionAndPodmanAILabExcludeSettingsAndCatalog() throws {
        let root = try makeRealTempDir(prefix: "krita-podman-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/krita/ai_diffusion/server/ComfyUI/models/flux.safetensors"), bytes: 2048)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/krita/ai_diffusion/logs/client.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/krita/ai_diffusion/settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/krita/ai_diffusion/styles/custom.json"), bytes: 8888)
        try writeFile(at: home.appendingPathComponent(".local/share/containers/podman-desktop/extensions-storage/redhat.ai-lab/models/granite.gguf"), bytes: 2048)
        try writeFile(at: home.appendingPathComponent(".local/share/containers/podman-desktop/extensions-storage/redhat.ai-lab/user-catalog.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let krita = try XCTUnwrap(targets.first(where: { $0.id == "krita-ai-diffusion" }))
        let podman = try XCTUnwrap(targets.first(where: { $0.id == "podman-ai-lab" }))
        XCTAssertEqual(krita.name, "Krita AI Diffusion")
        XCTAssertEqual(podman.name, "Podman AI Lab")

        let report = StorageScanner().scan([krita, podman])
        let kritaUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "krita-ai-diffusion" }))
        let podmanUsage = try XCTUnwrap(report.apps.first(where: { $0.id == "podman-ai-lab" }))
        XCTAssertEqual(kritaUsage.bytes, 2560)
        XCTAssertFalse((kritaUsage.locations ?? []).contains(where: { $0.path.contains("settings.json") || $0.path.contains("styles") }))
        XCTAssertEqual(podmanUsage.bytes, 2048)
        XCTAssertFalse((podmanUsage.locations ?? []).contains(where: { $0.path.contains("user-catalog.json") }))
    }

    func testSymlinkRejectionAnd100SupportedIDsMilestone() throws {
        let root = try makeRealTempDir(prefix: "r48-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try writeFile(at: realTarget.appendingPathComponent("ramalama/model.gguf"), bytes: 256)
        let linkURL = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "RAMALAMA_STORE": linkURL.path,
                "XDG_DATA_HOME": linkURL.path
            ],
            home: root
        )
        XCTAssertNil(resolver.ramalamaStoreURL())
        XCTAssertNil(resolver.ramalamaXdgDataURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 112)
        for id in ["foundry-local", "ramalama", "krita-ai-diffusion", "podman-ai-lab"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "Missing \(id)")
        }
    }
}
