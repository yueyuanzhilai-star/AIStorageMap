import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class AIChatGptmeLlmCliTests: XCTestCase {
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

    func testAIChatDefaultAndEnvOverridesExcludeConfigYamlAndRoles() throws {
        let root = try makeRealTempDir(prefix: "aichat-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customConfig = root.appendingPathComponent("custom-aichat-config", isDirectory: true)
        let customSessions = root.appendingPathComponent("custom-aichat-sessions", isDirectory: true)
        let customRags = root.appendingPathComponent("custom-aichat-rags", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/aichat/sessions/s1.yaml"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/aichat/rags/r1.yaml"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/aichat/config.yaml"), bytes: 9999)
        try writeFile(at: customConfig.appendingPathComponent("sessions/s2.yaml"), bytes: 256)
        try writeFile(at: customConfig.appendingPathComponent("config.yaml"), bytes: 9999)
        try writeFile(at: customSessions.appendingPathComponent("s3.yaml"), bytes: 256)
        try writeFile(at: customRags.appendingPathComponent("r2.yaml"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "AICHAT_CONFIG_DIR": customConfig.path,
                "AICHAT_SESSIONS_DIR": customSessions.path,
                "AICHAT_RAGS_DIR": customRags.path
            ]
        )
        let aichat = try XCTUnwrap(targets.first(where: { $0.id == "aichat" }))
        XCTAssertEqual(aichat.name, "AIChat")
        XCTAssertEqual(AppDiscovery.displayName(for: "aichat"), "AIChat")

        let report = StorageScanner().scan([aichat])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.yaml") }), "Unexpected AIChat config.yaml path")
    }

    func testGptmeDefaultAndEnvOverridesExcludeConfigToml() throws {
        let root = try makeRealTempDir(prefix: "gptme-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customLogs = root.appendingPathComponent("custom-gptme-logs", isDirectory: true)
        let xdgData = root.appendingPathComponent("xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".local/share/gptme/logs/c1/conversation.jsonl"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Caches/gptme/cache.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/gptme/config.toml"), bytes: 9999)
        try writeFile(at: customLogs.appendingPathComponent("c2/conversation.jsonl"), bytes: 512)
        try writeFile(at: xdgData.appendingPathComponent("gptme/logs/c3/conversation.jsonl"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "GPTME_LOGS_HOME": customLogs.path,
                "XDG_DATA_HOME": xdgData.path
            ]
        )
        let gptme = try XCTUnwrap(targets.first(where: { $0.id == "gptme" }))
        XCTAssertEqual(gptme.name, "gptme")
        XCTAssertEqual(AppDiscovery.displayName(for: "gptme"), "gptme")

        let report = StorageScanner().scan([gptme])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.toml") }), "Unexpected gptme config.toml path")
    }

    func testLlmCliDefaultAndEnvOverrideExcludeKeysJsonAndLogsDb() throws {
        let root = try makeRealTempDir(prefix: "llm-cli-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customLlm = root.appendingPathComponent("custom-llm-user-path", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/io.datasette.llm/templates/t1.yaml"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/io.datasette.llm/gguf/m1.gguf"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/io.datasette.llm/keys.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/io.datasette.llm/logs.db"), bytes: 9999)
        try writeFile(at: customLlm.appendingPathComponent("llama-cpp/m2.gguf"), bytes: 1024)
        try writeFile(at: customLlm.appendingPathComponent("keys.json"), bytes: 9999)
        try writeFile(at: customLlm.appendingPathComponent("logs.db"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["LLM_USER_PATH": customLlm.path]
        )
        let llm = try XCTUnwrap(targets.first(where: { $0.id == "llm-cli" }))
        XCTAssertEqual(llm.name, "LLM CLI")
        XCTAssertEqual(AppDiscovery.displayName(for: "llm-cli"), "LLM CLI")

        let report = StorageScanner().scan([llm])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["keys.json", "logs.db"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected LLM CLI secret/DB path: \(forbidden)")
        }
    }

    func testRound60SymlinkOverridesRejectedAndHistorySupports142Tools() throws {
        let root = try makeRealTempDir(prefix: "r60-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symAichat = root.appendingPathComponent("sym-aichat", isDirectory: true)
        let symGptme = root.appendingPathComponent("sym-gptme", isDirectory: true)
        let symLlm = root.appendingPathComponent("sym-llm", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("sessions/s1.yaml"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("gguf/m1.gguf"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symAichat, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symGptme, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symLlm, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "AICHAT_CONFIG_DIR": symAichat.path,
                "AICHAT_SESSIONS_DIR": symAichat.path,
                "AICHAT_RAGS_DIR": symAichat.path,
                "GPTME_LOGS_HOME": symGptme.path,
                "LLM_USER_PATH": symLlm.path
            ],
            home: home
        )
        XCTAssertNil(resolver.aichatConfigSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.aichatSessionsURL())
        XCTAssertNil(resolver.aichatRagsURL())
        XCTAssertNil(resolver.gptmeLogsHomeURL())
        XCTAssertNil(resolver.llmUserPathSubdirectoryURL("gguf"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("aichat"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("gptme"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("llm-cli"))
    }
}
