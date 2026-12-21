import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class PinokioKaggleSuperwhisperTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var apps: URL!

    override func setUpWithError() throws {
        let resolved = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolved) }
        root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("ai-storage-map-r31-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testPinokioDiscoveryMeasuresHomeAndCachesWhileExcludingStateAndConfig() throws {
        try writeFile("pinokio/drive/models/flux-schnell.safetensors", size: 8_192)
        try writeFile("pinokio/api/comfy-app/weights.bin", size: 4_096)
        try writeFile("pinokio/bin/miniconda/python", size: 2_048)
        try writeFile("pinokio/cache/Pip_Cache/wheel.whl", size: 1_024)
        try writeFile("pinokio/logs/stdout.log", size: 512)
        try writeFile("Library/Application Support/Pinokio/GPUCache/shader.bin", size: 512)
        // Sensitive Electron state & config MUST NEVER be scanned
        try writeFile("Library/Application Support/Pinokio/Local Storage/leveldb/000001.ldb", size: 65_536)
        try writeFile("Library/Application Support/Pinokio/IndexedDB/db.leveldb", size: 65_536)
        try writeFile("Library/Application Support/Pinokio/Preferences", size: 32_768)
        try writeFile("Library/Application Support/Pinokio/config.json", size: 32_768)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let pinokio = try XCTUnwrap(targets.first(where: { $0.id == "pinokio" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "pinokio"), "Pinokio")
        for scanRoot in pinokio.roots {
            XCTAssertFalse(scanRoot.url.path.contains("Local Storage"))
            XCTAssertFalse(scanRoot.url.path.contains("IndexedDB"))
            XCTAssertFalse(scanRoot.url.lastPathComponent == "Preferences")
            XCTAssertFalse(scanRoot.url.lastPathComponent == "config.json")
        }

        let report = StorageScanner().scan([pinokio])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 16_384)
        XCTAssertEqual(usage.status, .complete)
    }

    func testKaggleHubCacheDiscoveryAndEnvOverrideWithSymlinkRejection() throws {
        try writeFile(".cache/kagglehub/models/google/gemma-3/weights.safetensors", size: 6_000)
        // Kaggle API credentials MUST NEVER be scanned
        try writeFile(".kaggle/kaggle.json", size: 65_536)

        let customCache = root.appendingPathComponent("custom-kagglehub", isDirectory: true)
        try FileManager.default.createDirectory(at: customCache, withIntermediateDirectories: true)
        try Data(repeating: 0x4B, count: 4_000).write(to: customCache.appendingPathComponent("dataset.parquet"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: apps,
            environment: ["KAGGLEHUB_CACHE": customCache.path]
        )
        let kaggle = try XCTUnwrap(targets.first(where: { $0.id == "kagglehub-cache" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "kagglehub-cache"), "KaggleHub Cache")
        for scanRoot in kaggle.roots {
            XCTAssertFalse(scanRoot.url.path.contains(".kaggle"))
        }

        let report = StorageScanner().scan([kaggle])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 10_000)
        XCTAssertEqual(usage.status, .complete)

        // Symlinked KAGGLEHUB_CACHE must be rejected by EnvironmentPathResolver
        let symlinkCache = root.appendingPathComponent("symlink-kagglehub")
        try FileManager.default.createSymbolicLink(at: symlinkCache, withDestinationURL: customCache)
        let resolver = EnvironmentPathResolver(environment: ["KAGGLEHUB_CACHE": symlinkCache.path], home: home)
        XCTAssertNil(resolver.kaggleHubCacheURL(), "Symlinked KAGGLEHUB_CACHE must be rejected")
    }

    func testSuperwhisperDiscoveryCoversDirectAndLegacyPathsWhileExcludingSettingsAndModes() throws {
        try writeFile("superwhisper/models/ultra-v3.bin", size: 8_000)
        try writeFile("superwhisper/recordings/2026-12-20/audio.wav", size: 2_000)
        try writeFile("Documents/superwhisper/models/legacy-medium.bin", size: 4_000)
        try writeFile("Documents/superwhisper/recordings/legacy/audio.wav", size: 1_000)
        try writeFile("Library/Caches/com.superduper.superwhisper/cache.db", size: 500)
        // User settings, custom modes, and preferences MUST NEVER be scanned
        try writeFile("superwhisper/settings/vocabulary.json", size: 65_536)
        try writeFile("superwhisper/modes/custom-mode.json", size: 65_536)
        try writeFile("Documents/superwhisper/settings/replacements.json", size: 65_536)

        let targets = AppDiscovery().discover(home: home, systemApplications: apps)
        let sw = try XCTUnwrap(targets.first(where: { $0.id == "superwhisper" }))
        XCTAssertEqual(AppDiscovery.displayName(for: "superwhisper"), "Superwhisper")
        for scanRoot in sw.roots {
            XCTAssertFalse(scanRoot.url.path.contains("/settings"))
            XCTAssertFalse(scanRoot.url.path.contains("/modes"))
        }

        let report = StorageScanner().scan([sw])
        let usage = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(usage.bytes, 15_500)
        XCTAssertEqual(usage.status, .complete)
    }

    func testStorageHistorySupportsAll48BuiltInToolIDs() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 133)
        for id in ["pinokio", "kagglehub-cache", "superwhisper"] {
            XCTAssertTrue(StorageHistory.supportedIDs.contains(id), "StorageHistory.supportedIDs missing \(id)")
        }
    }

    private func writeFile(_ relativePath: String, size: Int) throws {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x50, count: size).write(to: url)
    }
}
