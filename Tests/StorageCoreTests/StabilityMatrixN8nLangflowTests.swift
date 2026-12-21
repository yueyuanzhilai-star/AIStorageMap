import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class StabilityMatrixN8nLangflowTests: XCTestCase {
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

    func testStabilityMatrixDiscoversModelsPackagesLogsWhileExcludingSecretsAndImages() throws {
        let root = try makeRealTempDir(prefix: "sm-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let smRoot = home.appendingPathComponent("Library/Application Support/StabilityMatrix", isDirectory: true)

        try writeFile(smRoot.appendingPathComponent("Models/StableDiffusion/flux.safetensors"), bytes: 4096)
        try writeFile(smRoot.appendingPathComponent("Packages/ComfyUI/venv.bin"), bytes: 2048)
        try writeFile(smRoot.appendingPathComponent("Logs/app.log"), bytes: 512)
        // Strictly excluded secrets & user images
        try writeFile(smRoot.appendingPathComponent("user-secrets.data"), bytes: 9999)
        try writeFile(smRoot.appendingPathComponent("settings.json"), bytes: 1024)
        try writeFile(smRoot.appendingPathComponent("Images/render.png"), bytes: 8192)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true)
        )
        let sm = try XCTUnwrap(discovered.first { $0.id == "stability-matrix" })
        XCTAssertEqual(sm.name, "Stability Matrix")
        XCTAssertEqual(sm.roots.count, 3)
        XCTAssertFalse(sm.roots.contains { $0.url.path == smRoot.path }, "StabilityMatrix root must be excluded to protect user-secrets.data")
        XCTAssertTrue(sm.roots.contains { $0.url.path.hasSuffix("/Models") && $0.category == .models })
        XCTAssertTrue(sm.roots.contains { $0.url.path.hasSuffix("/Packages") && $0.category == .environment })
        XCTAssertTrue(sm.roots.contains { $0.url.path.hasSuffix("/Logs") && $0.category == .logs })

        let report = StorageScanner().scan([sm])
        let app = try XCTUnwrap(report.apps.first { $0.id == "stability-matrix" })
        XCTAssertEqual(app.bytes, 6656)
    }

    func testN8nLocalDiscoveryAndEnvOverrideWhileExcludingEncryptionKeyConfig() throws {
        let root = try makeRealTempDir(prefix: "n8n-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customN8n = root.appendingPathComponent("custom-n8n-user", isDirectory: true)
        let symlinkN8n = root.appendingPathComponent("symlink-n8n-user", isDirectory: true)

        try writeFile(home.appendingPathComponent(".n8n/binaryData/exec1.bin"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".n8n/cache/nodes.json"), bytes: 512)
        try writeFile(home.appendingPathComponent(".n8n/config"), bytes: 9999)
        try writeFile(home.appendingPathComponent(".n8n/database.sqlite"), bytes: 8888)
        try writeFile(customN8n.appendingPathComponent(".n8n/storage/exec2.bin"), bytes: 2048)
        try writeFile(customN8n.appendingPathComponent(".n8n/config"), bytes: 7777)
        try FileManager.default.createSymbolicLink(at: symlinkN8n, withDestinationURL: customN8n)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: ["N8N_USER_FOLDER": customN8n.path]
        )
        let n8n = try XCTUnwrap(discovered.first { $0.id == "n8n-local" })
        XCTAssertEqual(n8n.name, "n8n Local")
        XCTAssertEqual(n8n.roots.count, 3)
        XCTAssertFalse(n8n.roots.contains { $0.url.lastPathComponent == ".n8n" }, ".n8n root must be excluded to protect config/encryptionKey")

        let report = StorageScanner().scan([n8n])
        let app = try XCTUnwrap(report.apps.first { $0.id == "n8n-local" })
        XCTAssertEqual(app.bytes, 3584)

        let resolver = EnvironmentPathResolver(environment: ["N8N_USER_FOLDER": symlinkN8n.path], home: home)
        XCTAssertNil(resolver.n8nUserFolderSubdirectoryURL("storage"), "N8N_USER_FOLDER symlink must be rejected")
    }

    func testLangflowDiscoveryAndEnvOverridesWithSymlinkRejection() throws {
        let root = try makeRealTempDir(prefix: "langflow-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customCfg = root.appendingPathComponent("custom-lf-cfg", isDirectory: true)
        let customKb = root.appendingPathComponent("custom-lf-kb", isDirectory: true)
        let symlinkCfg = root.appendingPathComponent("symlink-lf-cfg", isDirectory: true)
        let symlinkKb = root.appendingPathComponent("symlink-lf-kb", isDirectory: true)

        try writeFile(home.appendingPathComponent("Library/Caches/langflow/flow.cache"), bytes: 1024)
        try writeFile(home.appendingPathComponent("Library/Logs/com.LangflowDesktop/langflow.log"), bytes: 512)
        try writeFile(home.appendingPathComponent(".langflow/knowledge_bases/kb1.parquet"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".langflow/data/database.db"), bytes: 9999)
        try writeFile(customCfg.appendingPathComponent("cache.bin"), bytes: 512)
        try writeFile(customKb.appendingPathComponent("kb2.parquet"), bytes: 1024)
        try FileManager.default.createSymbolicLink(at: symlinkCfg, withDestinationURL: customCfg)
        try FileManager.default.createSymbolicLink(at: symlinkKb, withDestinationURL: customKb)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: [
                "LANGFLOW_CONFIG_DIR": customCfg.path,
                "LANGFLOW_KNOWLEDGE_BASES_DIR": customKb.path
            ]
        )
        let lf = try XCTUnwrap(discovered.first { $0.id == "langflow" })
        XCTAssertEqual(lf.name, "Langflow")
        XCTAssertEqual(lf.roots.count, 5)
        XCTAssertFalse(lf.roots.contains { $0.url.path.contains("database.db") })

        let report = StorageScanner().scan([lf])
        let app = try XCTUnwrap(report.apps.first { $0.id == "langflow" })
        XCTAssertEqual(app.bytes, 4096)

        let resolver = EnvironmentPathResolver(
            environment: [
                "LANGFLOW_CONFIG_DIR": symlinkCfg.path,
                "LANGFLOW_KNOWLEDGE_BASES_DIR": symlinkKb.path
            ],
            home: home
        )
        XCTAssertNil(resolver.langflowConfigDirURL(), "LANGFLOW_CONFIG_DIR symlink must be rejected")
        XCTAssertNil(resolver.langflowKnowledgeBasesURL(), "LANGFLOW_KNOWLEDGE_BASES_DIR symlink must be rejected")
    }

    func testStorageHistorySupportsAll93BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 121)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("stability-matrix"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("n8n-local"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("langflow"))
        XCTAssertEqual(AppDiscovery.displayName(for: "stability-matrix"), "Stability Matrix")
        XCTAssertEqual(AppDiscovery.displayName(for: "n8n-local"), "n8n Local")
        XCTAssertEqual(AppDiscovery.displayName(for: "langflow"), "Langflow")
    }
}
