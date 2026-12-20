import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class RunawayBloatCoverageTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-bloat-\(UUID().uuidString)", isDirectory: true)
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

    private func writeBytes(_ count: Int, to relativePath: String, under base: URL? = nil) throws -> URL {
        let url = (base ?? home).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: count).write(to: url)
        return url
    }

    func testClaudeCodeDiscoversMacOSAndXDGMcpLogCaches() throws {
        try writeBytes(4_096, to: "Library/Caches/claude-cli-nodejs/project-a/mcp-logs-github/2026.jsonl")
        try writeBytes(2_048, to: ".cache/claude-cli-nodejs/project-b/mcp-logs-local/2026.jsonl")

        let customXdg = root.appendingPathComponent("xdg-cache", isDirectory: true)
        try writeBytes(1_024, to: "claude-cli-nodejs/project-c/mcp-logs-custom/2026.jsonl", under: customXdg)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["XDG_CACHE_HOME": customXdg.path]
        )
        let claude = try XCTUnwrap(targets.first(where: { $0.id == "claude-code" }))
        let paths = claude.roots.map(\.url.path)
        XCTAssertTrue(paths.contains { $0.hasSuffix("/Library/Caches/claude-cli-nodejs") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("/.cache/claude-cli-nodejs") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("/xdg-cache/claude-cli-nodejs") })

        let report = StorageScanner().scan([claude])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 4_096 + 2_048 + 1_024)
        let items = StorageReview.items(for: app)
        let logItems = items.filter { $0.location.path.contains("claude-cli-nodejs") }
        XCTAssertEqual(logItems.count, 3)
        XCTAssertTrue(logItems.allSatisfy { $0.location.category == .logs && $0.location.role == .diagnosticLog && $0.group == .verify })
        XCTAssertTrue(LiveCleanup.candidates(for: app).isEmpty)
    }

    func testCursorSeparatesFallbackStateVscdbBackupFromProtectedGlobalStorage() throws {
        try writeBytes(8_192, to: "Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        try writeBytes(4_096, to: "Library/Application Support/Cursor/User/globalStorage/state.vscdb.backup")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let cursor = try XCTUnwrap(targets.first(where: { $0.id == "cursor" }))
        let report = StorageScanner().scan([cursor])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 8_192 + 4_096)

        let items = StorageReview.items(for: app)
        let backupItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("state.vscdb.backup") }))
        XCTAssertEqual(backupItem.location.category, .cache)
        XCTAssertEqual(backupItem.location.role, .temporary)
        XCTAssertEqual(backupItem.group, .verify)
        XCTAssertEqual(backupItem.location.bytes, 4_096)

        let globalStorageItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/globalStorage") }))
        XCTAssertEqual(globalStorageItem.location.category, .appData)
        XCTAssertEqual(globalStorageItem.location.role, .appState)
        XCTAssertEqual(globalStorageItem.group, .keep)
        XCTAssertEqual(globalStorageItem.location.bytes, 8_192)
    }

    func testClaudeMemExcludesSettingsAndSeparatesDatabaseFromChromaVectorBloat() throws {
        try writeBytes(2_048, to: ".claude-mem/claude-mem.db")
        try writeBytes(512, to: ".claude-mem/claude-mem.db-wal")
        try writeBytes(6_144, to: ".claude-mem/chroma/index.bin")
        try writeBytes(1_024, to: ".claude-mem/logs/worker.log")
        try writeBytes(9_999, to: ".claude-mem/settings.json")
        try writeBytes(8_888, to: ".claude-mem/.env")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let mem = try XCTUnwrap(targets.first(where: { $0.id == "claude-mem" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "claude-mem"), "Claude-Mem")

        let report = StorageScanner().scan([mem])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 2_048 + 512 + 6_144 + 1_024)

        let items = StorageReview.items(for: app)
        let dbItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("claude-mem.db") }))
        XCTAssertEqual(dbItem.group, .keep)
        XCTAssertEqual(dbItem.location.role, .workHistory)

        let chromaItem = try XCTUnwrap(items.first(where: { $0.location.path.hasSuffix("/chroma") }))
        XCTAssertEqual(chromaItem.group, .verify)
        XCTAssertEqual(chromaItem.location.category, .cache)
    }

    func testEmbeddingCacheSupportsDefaultAndFastEmbedEnvOverrideWithoutFollowingSymlinks() throws {
        try writeBytes(1_500, to: ".cache/chroma/onnx/model.onnx")
        try writeBytes(2_500, to: "Library/Caches/fastembed/bge-small/model.onnx")

        let customFastembed = root.appendingPathComponent("custom-fastembed", isDirectory: true)
        try writeBytes(3_500, to: "minilm/model.onnx", under: customFastembed)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["FASTEMBED_CACHE_PATH": customFastembed.path]
        )
        let embed = try XCTUnwrap(targets.first(where: { $0.id == "embedding-cache" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "embedding-cache"), "FastEmbed / Chroma Cache")

        let report = StorageScanner().scan([embed])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 1_500 + 2_500 + 3_500)
        let items = StorageReview.items(for: app)
        XCTAssertTrue(items.allSatisfy { $0.location.category == .models && $0.group == .keep })

        // Symlinked FASTEMBED_CACHE_PATH must be rejected safely.
        let symlinkPath = root.appendingPathComponent("fastembed-link")
        try FileManager.default.createSymbolicLink(at: symlinkPath, withDestinationURL: customFastembed)
        let resolver = EnvironmentPathResolver(
            environment: ["FASTEMBED_CACHE_PATH": symlinkPath.path],
            home: home
        )
        XCTAssertNil(resolver.fastembedCacheURL())
    }
}
