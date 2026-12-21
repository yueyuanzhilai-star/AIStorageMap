import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class LocalAICrushAuggieTests: XCTestCase {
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

    func testLocalAIDefaultAndEnvOverridesExcludeConfigAndData() throws {
        let root = try makeRealTempDir(prefix: "localai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customBase = root.appendingPathComponent("custom-localai-base", isDirectory: true)
        let customModels = root.appendingPathComponent("custom-localai-models", isDirectory: true)
        let customBackends = root.appendingPathComponent("custom-localai-backends", isDirectory: true)
        let customStaging = root.appendingPathComponent("custom-localai-staging", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".localai/models/qwen.gguf"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".localai/backends/llama-cpp.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".localai/downloading/part.tmp"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".localai/configuration/runtime_settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".localai/data/chats.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".localai/localai.env"), bytes: 9999)

        try writeFile(at: customBase.appendingPathComponent("models/base.gguf"), bytes: 512)
        try writeFile(at: customBase.appendingPathComponent("configuration/api_keys.json"), bytes: 9999)
        try writeFile(at: customBase.appendingPathComponent("data/users.db"), bytes: 9999)
        try writeFile(at: customModels.appendingPathComponent("extra.gguf"), bytes: 512)
        try writeFile(at: customBackends.appendingPathComponent("vllm.bin"), bytes: 256)
        try writeFile(at: customStaging.appendingPathComponent("dl.part"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "LOCALAI_BASE_PATH": customBase.path,
                "LOCALAI_MODELS_PATH": customModels.path,
                "LOCALAI_BACKENDS_PATH": customBackends.path,
                "LOCALAI_DOWNLOAD_STAGING_PATH": customStaging.path
            ]
        )
        let localai = try XCTUnwrap(targets.first(where: { $0.id == "localai" }))
        XCTAssertEqual(localai.name, "LocalAI")
        XCTAssertEqual(AppDiscovery.displayName(for: "localai"), "LocalAI")

        let report = StorageScanner().scan([localai])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 3328)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["configuration", "data", "localai.env", "api_keys.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected secret/data path: \(forbidden)")
        }
    }

    func testCrushDefaultAndEnvOverridesExcludeCrushrcConfig() throws {
        let root = try makeRealTempDir(prefix: "crush-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customData = root.appendingPathComponent("custom-crush-data", isDirectory: true)
        let customXdg = root.appendingPathComponent("custom-xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".local/share/crush/state.json"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".config/crush/crushrc"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".config/crush/crush.json"), bytes: 9999)
        try writeFile(at: customData.appendingPathComponent("sessions.db"), bytes: 512)
        try writeFile(at: customXdg.appendingPathComponent("crush/cache.json"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "CRUSH_GLOBAL_DATA": customData.path,
                "XDG_DATA_HOME": customXdg.path
            ]
        )
        let crush = try XCTUnwrap(targets.first(where: { $0.id == "crush" }))
        XCTAssertEqual(crush.name, "Crush")
        XCTAssertEqual(AppDiscovery.displayName(for: "crush"), "Crush")

        let report = StorageScanner().scan([crush])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 1792)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains(".config/crush") || $0.contains("crushrc") }))
    }

    func testAuggieCLIScopesStrictlyAndExcludesSessionJsonCredentials() throws {
        let root = try makeRealTempDir(prefix: "auggie-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".augment/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".augment/cache/index.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".augment/logs/auggie.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".augment/session.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".augment/settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".augment/commands/review.md"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let auggie = try XCTUnwrap(targets.first(where: { $0.id == "auggie" }))
        XCTAssertEqual(auggie.name, "Auggie CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "auggie"), "Auggie CLI")

        let report = StorageScanner().scan([auggie])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("session.json") || $0.contains("settings.json") || $0.contains("commands") }))
    }

    func testSymlinkRejectionAnd106SupportedIDs() throws {
        let root = try makeRealTempDir(prefix: "r50-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try writeFile(at: realTarget.appendingPathComponent("models/m.gguf"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("crush/state.json"), bytes: 128)
        let linkURL = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "LOCALAI_MODELS_PATH": linkURL.path,
                "LOCALAI_BACKENDS_PATH": linkURL.path,
                "LOCALAI_DOWNLOAD_STAGING_PATH": linkURL.path,
                "LOCALAI_BASE_PATH": linkURL.path,
                "CRUSH_GLOBAL_DATA": linkURL.path,
                "XDG_DATA_HOME": linkURL.path
            ],
            home: root
        )
        XCTAssertNil(resolver.localAIModelsURL())
        XCTAssertNil(resolver.localAIBackendsURL())
        XCTAssertNil(resolver.localAIDownloadStagingURL())
        XCTAssertNil(resolver.localAIBaseSubdirectoryURL("models"))
        XCTAssertNil(resolver.crushGlobalDataURL())
        XCTAssertNil(resolver.crushXdgDataURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 115)
        for id in ["localai", "crush", "auggie"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "Missing \(id)")
        }
    }
}
