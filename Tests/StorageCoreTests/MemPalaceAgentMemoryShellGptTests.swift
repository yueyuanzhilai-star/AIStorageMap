import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class MemPalaceAgentMemoryShellGptTests: XCTestCase {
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

    func testMemPalaceDefaultAndEnvOverrideExcludePalaceDbAndWings() throws {
        let root = try makeRealTempDir(prefix: "mempalace-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customPalace = root.appendingPathComponent("custom-palace", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".mempalace/chroma/index.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".mempalace/palace.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".mempalace/wings/default/hall_facts/f1.md"), bytes: 9999)
        try writeFile(at: customPalace.appendingPathComponent("drawers.bin"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["MEMPALACE_PALACE_PATH": customPalace.path]
        )
        let mempalace = try XCTUnwrap(targets.first(where: { $0.id == "mempalace" }))
        XCTAssertEqual(mempalace.name, "MemPalace")
        XCTAssertEqual(AppDiscovery.displayName(for: "mempalace"), "MemPalace")

        let report = StorageScanner().scan([mempalace])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["palace.db", "wings"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected MemPalace protected path: \(forbidden)")
        }
    }

    func testAgentMemoryDefaultAndXdgOverrideExcludeStateStoreDb() throws {
        let root = try makeRealTempDir(prefix: "agentmemory-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let xdgData = root.appendingPathComponent("xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/agentmemory/cache/c1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/agentmemory/vectors/v1.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/agentmemory/state_store.db"), bytes: 9999)
        try writeFile(at: xdgData.appendingPathComponent("agentmemory/logs/am.log"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["XDG_DATA_HOME": xdgData.path]
        )
        let agentmemory = try XCTUnwrap(targets.first(where: { $0.id == "agentmemory" }))
        XCTAssertEqual(agentmemory.name, "AgentMemory")
        XCTAssertEqual(AppDiscovery.displayName(for: "agentmemory"), "AgentMemory")

        let report = StorageScanner().scan([agentmemory])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("state_store.db") }), "Unexpected AgentMemory state_store.db path")
    }

    func testShellGptDefaultAndEnvOverridesExcludeSgptrc() throws {
        let root = try makeRealTempDir(prefix: "shellgpt-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customChatCache = root.appendingPathComponent("custom-chat-cache", isDirectory: true)
        let customCache = root.appendingPathComponent("custom-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".config/shell_gpt/chat_cache/c1.json"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/shell_gpt/.sgptrc"), bytes: 9999)
        try writeFile(at: customChatCache.appendingPathComponent("c2.json"), bytes: 512)
        try writeFile(at: customCache.appendingPathComponent("req1.json"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "CHAT_CACHE_PATH": customChatCache.path,
                "CACHE_PATH": customCache.path
            ]
        )
        let sgpt = try XCTUnwrap(targets.first(where: { $0.id == "shell-gpt" }))
        XCTAssertEqual(sgpt.name, "Shell-GPT")
        XCTAssertEqual(AppDiscovery.displayName(for: "shell-gpt"), "Shell-GPT")

        let report = StorageScanner().scan([sgpt])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains(".sgptrc") }), "Unexpected Shell-GPT .sgptrc secret path")
    }

    func testRound61SymlinkOverridesRejectedAndHistorySupports145Tools() throws {
        let root = try makeRealTempDir(prefix: "r61-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symPalace = root.appendingPathComponent("sym-palace", isDirectory: true)
        let symXdg = root.appendingPathComponent("sym-xdg-data", isDirectory: true)
        let symSgpt = root.appendingPathComponent("sym-sgpt", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("agentmemory/cache/c1.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symPalace, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symXdg, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symSgpt, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "MEMPALACE_PALACE_PATH": symPalace.path,
                "XDG_DATA_HOME": symXdg.path,
                "CHAT_CACHE_PATH": symSgpt.path,
                "CACHE_PATH": symSgpt.path
            ],
            home: home
        )
        XCTAssertNil(resolver.mempalacePalacePathURL())
        XCTAssertNil(resolver.agentmemoryXdgDataSubdirectoryURL("cache"))
        XCTAssertNil(resolver.shellGptChatCachePathURL())
        XCTAssertNil(resolver.shellGptCachePathURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 145)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("mempalace"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("agentmemory"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("shell-gpt"))
    }
}
