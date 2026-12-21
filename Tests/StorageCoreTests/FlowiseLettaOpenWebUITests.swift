import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class FlowiseLettaOpenWebUITests: XCTestCase {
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
        let data = Data(repeating: 0x42, count: bytes)
        try data.write(to: url)
    }

    func testFlowiseDefaultAndEnvOverridesExcludeSecrets() throws {
        let root = try makeRealTempDir(prefix: "flowise-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customBlob = root.appendingPathComponent("custom-flowise-blob", isDirectory: true)
        let customLog = root.appendingPathComponent("custom-flowise-logs", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".flowise/storage/doc.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".flowise/uploads/file.pdf"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".flowise/logs/server.log"), bytes: 256)
        try writeFile(at: home.appendingPathComponent(".flowise/encryption.key"), bytes: 4096)
        try writeFile(at: home.appendingPathComponent(".flowise/token_hash_secret.key"), bytes: 4096)
        try writeFile(at: home.appendingPathComponent(".flowise/database.sqlite"), bytes: 8192)
        try writeFile(at: customBlob.appendingPathComponent("external.bin"), bytes: 512)
        try writeFile(at: customLog.appendingPathComponent("external.log"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "BLOB_STORAGE_PATH": customBlob.path,
                "LOG_PATH": customLog.path
            ]
        )
        let flowise = try XCTUnwrap(targets.first(where: { $0.id == "flowise" }))
        XCTAssertEqual(flowise.name, "Flowise")
        let report = StorageScanner().scan([flowise])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        XCTAssertFalse((usage.locations ?? []).contains(where: { $0.path.contains("encryption.key") || $0.path.contains("database.sqlite") }))
    }

    func testLettaDefaultAndLettaDirExcludeCredentialsAndDB() throws {
        let root = try makeRealTempDir(prefix: "letta-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customLetta = root.appendingPathComponent("custom-letta-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".letta/logs/agent.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".letta/chroma/index.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".letta/credentials"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".letta/pg_uri"), bytes: 8888)
        try writeFile(at: home.appendingPathComponent(".letta/settings.json"), bytes: 7777)
        try writeFile(at: home.appendingPathComponent(".letta/sqlite.db"), bytes: 6666)
        try writeFile(at: customLetta.appendingPathComponent("mod-cache/pkg.bin"), bytes: 512)
        try writeFile(at: customLetta.appendingPathComponent("tool_execution_dir/runner.bin"), bytes: 256)
        try writeFile(at: customLetta.appendingPathComponent("bin/letta-helper"), bytes: 256)
        try writeFile(at: customLetta.appendingPathComponent("credentials"), bytes: 5555)
        try writeFile(at: customLetta.appendingPathComponent("lc-local-backend/providers/auth.json"), bytes: 4444)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["LETTA_DIR": customLetta.path]
        )
        let letta = try XCTUnwrap(targets.first(where: { $0.id == "letta" }))
        XCTAssertEqual(letta.name, "Letta")
        let report = StorageScanner().scan([letta])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        XCTAssertFalse((usage.locations ?? []).contains(where: { $0.path.contains("credentials") || $0.path.contains("pg_uri") || $0.path.contains("sqlite.db") }))
    }

    func testOpenWebUIDefaultAndDataDirExcludeWebUIDBAndSecretKey() throws {
        let root = try makeRealTempDir(prefix: "openwebui-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customData = root.appendingPathComponent("custom-openwebui-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".open-webui/cache/embed.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".open-webui/uploads/report.pdf"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".open-webui/vector_db/chroma.sqlite3"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".open-webui/webui.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".open-webui/.webui_secret_key"), bytes: 8888)
        try writeFile(at: home.appendingPathComponent(".open-webui/config.json"), bytes: 7777)
        try writeFile(at: customData.appendingPathComponent("cache/tts.wav"), bytes: 512)
        try writeFile(at: customData.appendingPathComponent("webui.db"), bytes: 6666)
        try writeFile(at: customData.appendingPathComponent("l.data"), bytes: 5555)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["DATA_DIR": customData.path]
        )
        let openWebUI = try XCTUnwrap(targets.first(where: { $0.id == "open-webui" }))
        XCTAssertEqual(openWebUI.name, "Open WebUI")
        let report = StorageScanner().scan([openWebUI])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2560)
        XCTAssertFalse((usage.locations ?? []).contains(where: { $0.path.contains("webui.db") || $0.path.contains(".webui_secret_key") || $0.path.contains("config.json") }))
    }

    func testSymlinkRejectionAndHistorySupportedIDsCount() throws {
        let root = try makeRealTempDir(prefix: "r47-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try writeFile(at: realTarget.appendingPathComponent("logs/a.log"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("cache/b.bin"), bytes: 128)
        let linkURL = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "BLOB_STORAGE_PATH": linkURL.path,
                "LOG_PATH": linkURL.path,
                "LETTA_DIR": linkURL.path,
                "DATA_DIR": linkURL.path
            ],
            home: root
        )
        XCTAssertNil(resolver.flowiseBlobStorageURL())
        XCTAssertNil(resolver.flowiseLogPathURL())
        XCTAssertNil(resolver.lettaSubdirectoryURL("logs"))
        XCTAssertNil(resolver.openWebUIDataSubdirectoryURL("cache"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 115)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("flowise"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("letta"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("open-webui"))
    }
}
