import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class DeepSeekHarnessChromaLiteLlmTests: XCTestCase {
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

    func testDeepSeekHarnessDefaultAndEnvOverrideExcludeProfilesAndAuth() throws {
        let root = try makeRealTempDir(prefix: "dsh-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customDsh = root.appendingPathComponent("custom-dsh-home", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".dsh/sessions/s1/session.jsonl"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".dsh/profiles/web/cordis.patch.yml"), bytes: 9999)
        try writeFile(at: home.appendingPathComponent(".dsh/auth.json"), bytes: 9999)
        try writeFile(at: customDsh.appendingPathComponent("logs/dsh.log"), bytes: 1024)
        try writeFile(at: customDsh.appendingPathComponent("auth.json"), bytes: 9999)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["DSH_HOME": customDsh.path]
        )
        let dsh = try XCTUnwrap(targets.first(where: { $0.id == "deepseek-harness" }))
        XCTAssertEqual(dsh.name, "DeepSeek Harness")
        XCTAssertEqual(AppDiscovery.displayName(for: "deepseek-harness"), "DeepSeek Harness")

        let report = StorageScanner().scan([dsh])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        for forbidden in ["cordis.patch.yml", "auth.json"] {
            XCTAssertFalse(paths.contains(where: { $0.contains(forbidden) }), "Unexpected DSH protected path: \(forbidden)")
        }
    }

    func testChromaDbCacheScopesToOnnxModelsAndExcludesSqlite() throws {
        let root = try makeRealTempDir(prefix: "chroma-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".cache/chroma/onnx_models/all-MiniLM-L6-v2/model.onnx"), bytes: 1024)
        try writeFile(at: home.appendingPathComponent(".cache/chroma/chroma.sqlite3"), bytes: 9999)
        try writeFile(at: xdgCache.appendingPathComponent("chroma/onnx_models/m2.onnx"), bytes: 1024)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["XDG_CACHE_HOME": xdgCache.path]
        )
        let chroma = try XCTUnwrap(targets.first(where: { $0.id == "chromadb-cache" }))
        XCTAssertEqual(chroma.name, "ChromaDB Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "chromadb-cache"), "ChromaDB Cache")

        let report = StorageScanner().scan([chroma])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("chroma.sqlite3") }), "Unexpected ChromaDB sqlite path")
    }

    func testLiteLlmCacheDefaultAndEnvOverridesExcludeConfigYaml() throws {
        let root = try makeRealTempDir(prefix: "litellm-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let customLitellm = root.appendingPathComponent("custom-litellm", isDirectory: true)
        let xdgCache = root.appendingPathComponent("xdg-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)

        try writeFile(at: home.appendingPathComponent(".litellm_cache/cache.db"), bytes: 512)
        try writeFile(at: home.appendingPathComponent(".config/litellm/config.yaml"), bytes: 9999)
        try writeFile(at: customLitellm.appendingPathComponent("c2.bin"), bytes: 1024)
        try writeFile(at: xdgCache.appendingPathComponent("litellm/c3.bin"), bytes: 512)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: [
                "LITELLM_CACHE_DIR": customLitellm.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let litellm = try XCTUnwrap(targets.first(where: { $0.id == "litellm-cache" }))
        XCTAssertEqual(litellm.name, "LiteLLM Cache")
        XCTAssertEqual(AppDiscovery.displayName(for: "litellm-cache"), "LiteLLM Cache")

        let report = StorageScanner().scan([litellm])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 2048)
        let paths = (usage.locations ?? []).map(\.path)
        XCTAssertFalse(paths.contains(where: { $0.contains("config.yaml") }), "Unexpected LiteLLM config.yaml secret path")
    }

    func testRound62SymlinkOverridesRejectedAndHistorySupports142Tools() throws {
        let root = try makeRealTempDir(prefix: "r62-symlink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        let symDsh = root.appendingPathComponent("sym-dsh", isDirectory: true)
        let symXdg = root.appendingPathComponent("sym-xdg-cache", isDirectory: true)
        let symLitellm = root.appendingPathComponent("sym-litellm", isDirectory: true)

        try writeFile(at: realTarget.appendingPathComponent("sessions/s1.jsonl"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("chroma/onnx_models/m1.onnx"), bytes: 128)
        try writeFile(at: realTarget.appendingPathComponent("litellm/c1.bin"), bytes: 128)
        try FileManager.default.createSymbolicLink(at: symDsh, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symXdg, withDestinationURL: realTarget)
        try FileManager.default.createSymbolicLink(at: symLitellm, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "DSH_HOME": symDsh.path,
                "XDG_CACHE_HOME": symXdg.path,
                "LITELLM_CACHE_DIR": symLitellm.path
            ],
            home: home
        )
        XCTAssertNil(resolver.dshHomeSubdirectoryURL("sessions"))
        XCTAssertNil(resolver.chromaXdgOnnxModelsURL())
        XCTAssertNil(resolver.litellmCacheDirURL())
        XCTAssertNil(resolver.litellmXdgCacheURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 142)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("deepseek-harness"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("chromadb-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("litellm-cache"))
    }
}
