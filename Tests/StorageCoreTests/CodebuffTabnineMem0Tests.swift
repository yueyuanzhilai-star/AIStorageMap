import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class CodebuffTabnineMem0Tests: XCTestCase {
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

    func testCodebuffDefaultAndEnvOverrideExcludeCredentialsJson() throws {
        let root = try makeRealTempDir(prefix: "codebuff-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customData = root.appendingPathComponent("custom-codebuff", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".config/manicode/chats/c1.json"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/manicode/cache/c2.bin"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/manicode/credentials.json"), bytes: 9999)
        try writeFile(at: customData.appendingPathComponent("logs/cb.log"), bytes: 1024)
        try writeFile(at: customData.appendingPathComponent("credentials.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["CODEBUFF_DATA_DIR": customData.path]
        )
        let codebuff = try XCTUnwrap(targets.first(where: { $0.id == "codebuff" }))
        XCTAssertEqual(codebuff.name, "Codebuff")
        XCTAssertEqual(AppDiscovery.displayName(for: "codebuff"), "Codebuff")

        let report = StorageScanner().scan([codebuff])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("credentials.json") }), "Unexpected Codebuff credentials.json path")
    }

    func testTabnineScopesToModelsAndBinariesWhileExcludingMetricsDbAndConfig() throws {
        let root = try makeRealTempDir(prefix: "tabnine-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent("Library/Application Support/TabNine/models/m1.tabninemodel"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/TabNine/binaries/TabNine"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/Code/User/globalStorage/tabnine.tabnine-vscode/binaries/TabNine"), bytes: 512)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/TabNine/metrics.db"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent("Library/Application Support/TabNine/tabnine_config.json"), bytes: 9999)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps, environment: [:])
        let tabnine = try XCTUnwrap(targets.first(where: { $0.id == "tabnine" }))
        XCTAssertEqual(tabnine.name, "Tabnine")
        XCTAssertEqual(AppDiscovery.displayName(for: "tabnine"), "Tabnine")

        let report = StorageScanner().scan([tabnine])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["metrics.db", "tabnine_config.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Tabnine DB/config path: \(forbidden)")
        }
    }

    func testMem0DefaultAndEnvOverrideExcludeHistoryDbAndConfig() throws {
        let root = try makeRealTempDir(prefix: "mem0-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customMem0 = root.appendingPathComponent("custom-mem0", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".mem0/cache/c1.bin"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".mem0/history.db"), bytes: 9999)
        try writeFile(at: customMem0.appendingPathComponent("vectors/v1.bin"), bytes: 1024)
        try writeFile(at: customMem0.appendingPathComponent("history.db"), bytes: 9999)
        try writeFile(at: customMem0.appendingPathComponent("config.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["MEM0_DIR": customMem0.path]
        )
        let mem0 = try XCTUnwrap(targets.first(where: { $0.id == "mem0" }))
        XCTAssertEqual(mem0.name, "Mem0")
        XCTAssertEqual(AppDiscovery.displayName(for: "mem0"), "Mem0")

        let report = StorageScanner().scan([mem0])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["history.db", "config.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected Mem0 DB/config path: \(forbidden)")
        }
    }

    func testRound58SymlinkOverridesRejectedAndHistorySupports142Tools() throws {
        let root = try makeRealTempDir(prefix: "r58-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symCodebuff = root.appendingPathComponent("sym-codebuff", isDirectory: true)
        let symMem0 = root.appendingPathComponent("sym-mem0", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("cache/c1.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symCodebuff, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symMem0, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "CODEBUFF_DATA_DIR": symCodebuff.path,
                "MEM0_DIR": symMem0.path
            ],
            home: home
        )
        XCTAssertNil(resolver.codebuffDataSubdirectoryURL("cache"))
        XCTAssertNil(resolver.mem0DirSubdirectoryURL("cache"))

        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("codebuff"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("tabnine"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("mem0"))
    }
}
