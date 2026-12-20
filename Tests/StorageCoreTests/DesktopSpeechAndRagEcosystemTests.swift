import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class DesktopSpeechAndRagEcosystemTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-speech-rag-\(UUID().uuidString)", isDirectory: true)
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

    private func writeBytes(_ count: Int, to relativePath: String, under base: URL? = nil) throws {
        let url = (base ?? home).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: count).write(to: url)
    }

    func testCherryStudioMeasuresDataFilesCachesLogsAndRuntimeWhileExcludingCredentials() throws {
        let support = "Library/Application Support/CherryStudio"
        try writeBytes(4_096, to: support + "/Data/Files/report.pdf")
        try writeBytes(1_024, to: support + "/GPUCache/shader.bin")
        try writeBytes(512, to: "Library/Logs/CherryStudio/main.log")
        try writeBytes(2_048, to: ".cherrystudio/bin/uv")
        try writeBytes(9_999, to: support + "/Local Storage/leveldb/000001.ldb")
        try writeBytes(8_888, to: support + "/IndexedDB/app.indexeddb.leveldb/data")
        try writeBytes(7_777, to: support + "/config.json")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let cherry = try XCTUnwrap(targets.first(where: { $0.id == "cherry-studio" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "cherry-studio"), "Cherry Studio")
        XCTAssertTrue(cherry.roots.allSatisfy {
            !$0.url.path.hasSuffix("Application Support/CherryStudio") &&
                !$0.url.path.contains("Local Storage") &&
                !$0.url.path.contains("IndexedDB") &&
                !$0.url.path.hasSuffix("config.json")
        })

        let report = StorageScanner().scan([cherry])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 4_096 + 1_024 + 512 + 2_048)
    }

    func testMacWhisperMeasuresDirectAndSandboxedModelsWhileExcludingPreferences() throws {
        let container = "Library/Containers/com.goodsnooze.MacWhisper/Data"
        try writeBytes(8_192, to: "Library/Application Support/MacWhisper/models/ggml-large-v3.bin")
        try writeBytes(4_096, to: container + "/Library/Application Support/MacWhisper/models/parakeet.mlmodelc")
        try writeBytes(1_024, to: "Library/Caches/com.goodsnooze.MacWhisper/Cache.db")
        try writeBytes(9_999, to: "Library/Application Support/MacWhisper/settings.plist")
        try writeBytes(8_888, to: container + "/Library/Preferences/com.goodsnooze.MacWhisper.plist")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let mw = try XCTUnwrap(targets.first(where: { $0.id == "macwhisper" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "macwhisper"), "MacWhisper")
        XCTAssertTrue(mw.roots.allSatisfy { !$0.url.path.contains("Preferences") && !$0.url.path.hasSuffix("settings.plist") })

        let report = StorageScanner().scan([mw])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 8_192 + 4_096 + 1_024)
    }

    func testGPT4AllCombinesDesktopModelsAndPythonCache() throws {
        try writeBytes(16_384, to: "Library/Application Support/nomic.ai/GPT4All/Llama-3-8B.gguf")
        try writeBytes(2_048, to: ".cache/gpt4all/nomic-embed.gguf")

        let targets = AppDiscovery().discover(home: home, systemApplications: applications)
        let gpt4all = try XCTUnwrap(targets.first(where: { $0.id == "gpt4all" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "gpt4all"), "GPT4All")

        let report = StorageScanner().scan([gpt4all])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 18_432)
        XCTAssertTrue(StorageReview.items(for: app).allSatisfy { $0.location.category == .models && $0.group == .keep })
    }

    func testWhisperXdgCacheHomeOverrideResolvesSafelyAndRejectsSymlinks() throws {
        let customXdg = root.appendingPathComponent("custom-xdg-cache", isDirectory: true)
        try writeBytes(3_072, to: "whisper/large-v3-turbo.pt", under: customXdg)

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: applications,
            environment: ["XDG_CACHE_HOME": customXdg.path]
        )
        let cache = try XCTUnwrap(targets.first(where: { $0.id == "pytorch-cache" }))
        let report = StorageScanner().scan([cache])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, 3_072)

        let symlinkXdg = root.appendingPathComponent("symlink-xdg-cache")
        try FileManager.default.createSymbolicLink(at: symlinkXdg, withDestinationURL: customXdg)
        let resolver = EnvironmentPathResolver(environment: ["XDG_CACHE_HOME": symlinkXdg.path], home: home)
        XCTAssertNil(resolver.whisperCacheURL())
    }
}
