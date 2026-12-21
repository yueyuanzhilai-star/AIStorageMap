import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class JuniePiChatboxTests: XCTestCase {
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

    func testJetBrainsJunieDefaultAndEnvOverridesExcludePolicyAndSecrets() throws {
        let root = try makeRealTempDir(prefix: "junie-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customJunie = root.appendingPathComponent("custom-junie-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".junie/sessions/s1/events.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".junie/logs/junie.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".junie/cache/update.zip"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".junie/allowlist.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".junie/sandbox.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".junie/auth.json"), bytes: 9999)

        try writeFile(at: customJunie.appendingPathComponent("sessions/s2/events.jsonl"), bytes: 512)
        try writeFile(at: customJunie.appendingPathComponent("logs/custom.log"), bytes: 256)
        try writeFile(at: customJunie.appendingPathComponent("allowlist.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["JUNIE_HOME": customJunie.path]
        )
        let junie = try XCTUnwrap(targets.first(where: { $0.id == "jetbrains-junie" }))
        XCTAssertEqual(junie.name, "JetBrains Junie")
        XCTAssertEqual(AppDiscovery.displayName(for: "jetbrains-junie"), "JetBrains Junie")

        let report = StorageScanner().scan([junie])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2816)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["allowlist.json", "sandbox.json", "auth.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Junie config/secret path: \(forbidden)")
        }
    }

    func testPiCodingAgentDefaultAndEnvOverridesExcludeAuthJson() throws {
        let root = try makeRealTempDir(prefix: "pi-agent-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customAgentDir = root.appendingPathComponent("custom-pi-agent", isDirectory: true)
        let customSessionDir = root.appendingPathComponent("custom-pi-sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".pi/agent/sessions/s1.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".pi/agent/auth.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".pi/agent/settings.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".pi/agent/models.json"), bytes: 9999)

        try writeFile(at: customAgentDir.appendingPathComponent("sessions/s2.jsonl"), bytes: 512)
        try writeFile(at: customAgentDir.appendingPathComponent("auth.json"), bytes: 9999)
        try writeFile(at: customSessionDir.appendingPathComponent("s3.jsonl"), bytes: 256)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "PI_CODING_AGENT_DIR": customAgentDir.path,
                "PI_CODING_AGENT_SESSION_DIR": customSessionDir.path
            ]
        )
        let pi = try XCTUnwrap(targets.first(where: { $0.id == "pi-agent" }))
        XCTAssertEqual(pi.name, "Pi Coding Agent")
        XCTAssertEqual(AppDiscovery.displayName(for: "pi-agent"), "Pi Coding Agent")

        let report = StorageScanner().scan([pi])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 1792)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["auth.json", "settings.json", "models.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Pi secret/config path: \(forbidden)")
        }
    }

    func testChatboxScopesStrictlyToCachesAndLogsExcludingConfigAndIndexedDB() throws {
        let root = try makeRealTempDir(prefix: "chatbox-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/xyz.chatboxapp.app/Cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/xyz.chatboxapp.app/GPUCache/g1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Logs/xyz.chatboxapp.app/main.log"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/xyz.chatboxapp.app/config.json"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/xyz.chatboxapp.app/Local Storage/leveldb/0001.ldb"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/xyz.chatboxapp.app/IndexedDB/chats.ldb"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let chatbox = try XCTUnwrap(targets.first(where: { $0.id == "chatbox" }))
        XCTAssertEqual(chatbox.name, "Chatbox")
        XCTAssertEqual(AppDiscovery.displayName(for: "chatbox"), "Chatbox")

        let report = StorageScanner().scan([chatbox])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["config.json", "Local Storage", "IndexedDB"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Chatbox secret/chat path: \(forbidden)")
        }
    }

    func testSymlinkRejectionAnd109SupportedIDs() throws {
        let root = try makeRealTempDir(prefix: "r51-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try writeFile(at: realTarget.appendingPathComponent("sessions/s.jsonl"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("logs/j.log"), bytes: 128)
        let linkURL = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "JUNIE_HOME": linkURL.path,
                "PI_CODING_AGENT_DIR": linkURL.path,
                "PI_CODING_AGENT_SESSION_DIR": linkURL.path
            ],
            home: root
        )
        XCTAssertNil(resolver.junieHomeSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.piAgentSessionsURL())
        XCTAssertNil(resolver.piSessionDirURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 127)
        for id in ["jetbrains-junie", "pi-agent", "chatbox"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "Missing \(id)")
        }
    }
}
