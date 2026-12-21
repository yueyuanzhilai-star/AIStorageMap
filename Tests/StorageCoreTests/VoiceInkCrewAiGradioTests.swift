import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class VoiceInkCrewAiGradioTests: XCTestCase {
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

    func testVoiceInkDiscoversWhisperAndFluidAudioModelsWhileExcludingStores() throws {
        let root = try makeRealTempDir(prefix: "voiceink-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let support = home.appendingPathComponent("Library/Application Support/com.prakashjoshipax.VoiceInk", isDirectory: true)

        try writeFile(support.appendingPathComponent("WhisperModels/ggml-large-v3-turbo.bin"), bytes: 4096)
        try writeFile(home.appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3-coreml/model.mlmodelc"), bytes: 2048)
        try writeFile(home.appendingPathComponent("Library/Caches/com.prakashjoshipax.VoiceInk/cache.db"), bytes: 512)
        try writeFile(home.appendingPathComponent("Library/HTTPStorages/com.prakashjoshipax.VoiceInk/http.bin"), bytes: 512)

        // Protected user SQLite stores that MUST NOT be scanned
        try writeFile(support.appendingPathComponent("default.store"), bytes: 8192)
        try writeFile(support.appendingPathComponent("dictionary.store"), bytes: 1024)
        try writeFile(support.appendingPathComponent("stats.store"), bytes: 1024)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true)
        )
        let voiceInk = try XCTUnwrap(discovered.first { $0.id == "voiceink" })
        XCTAssertEqual(voiceInk.name, "VoiceInk")
        XCTAssertEqual(voiceInk.roots.count, 4)
        XCTAssertTrue(voiceInk.roots.contains { $0.url.path.hasSuffix("/WhisperModels") && $0.category == .models })
        XCTAssertTrue(voiceInk.roots.contains { $0.url.path.hasSuffix("/FluidAudio/Models") && $0.category == .models })
        XCTAssertFalse(voiceInk.roots.contains { $0.url.path == support.path }, "VoiceInk root support dir must not be scanned so default.store is excluded")

        let report = StorageScanner().scan([voiceInk])
        let app = try XCTUnwrap(report.apps.first { $0.id == "voiceink" })
        XCTAssertEqual(app.bytes, 7168)
    }

    func testCrewAIStorageAndEnvOverrideDiscovery() throws {
        let root = try makeRealTempDir(prefix: "crewai-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customCrew = root.appendingPathComponent("custom-crewai-storage", isDirectory: true)
        let symlinkCrew = root.appendingPathComponent("symlink-crewai-storage", isDirectory: true)

        try writeFile(home.appendingPathComponent("Library/Application Support/CrewAI/memory.sqlite"), bytes: 1024)
        try writeFile(home.appendingPathComponent(".local/share/CrewAI/knowledge.db"), bytes: 1024)
        try writeFile(customCrew.appendingPathComponent("short_term.db"), bytes: 2048)
        try FileManager.default.createSymbolicLink(at: symlinkCrew, withDestinationURL: customCrew)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: ["CREWAI_STORAGE_DIR": customCrew.path]
        )
        let crew = try XCTUnwrap(discovered.first { $0.id == "crewai-storage" })
        XCTAssertEqual(crew.name, "CrewAI Storage")
        XCTAssertEqual(crew.roots.count, 3)
        XCTAssertTrue(crew.roots.allSatisfy { $0.category == .sessions })

        let report = StorageScanner().scan([crew])
        let app = try XCTUnwrap(report.apps.first { $0.id == "crewai-storage" })
        XCTAssertEqual(app.bytes, 4096)

        let resolver = EnvironmentPathResolver(environment: ["CREWAI_STORAGE_DIR": symlinkCrew.path], home: home)
        XCTAssertNil(resolver.crewAIStorageURL(), "CREWAI_STORAGE_DIR symlink must be rejected")
    }

    func testGradioTempCacheAndEnvOverrideDiscovery() throws {
        let root = try makeRealTempDir(prefix: "gradio-test")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        let customGradio = root.appendingPathComponent("custom-gradio-tmp", isDirectory: true)
        let symlinkGradio = root.appendingPathComponent("symlink-gradio-tmp", isDirectory: true)

        try writeFile(home.appendingPathComponent(".cache/gradio/upload.tmp"), bytes: 1024)
        try writeFile(customGradio.appendingPathComponent("preview.webp"), bytes: 2048)
        try FileManager.default.createSymbolicLink(at: symlinkGradio, withDestinationURL: customGradio)

        let discovered = AppDiscovery().discover(
            home: home,
            systemApplications: root.appendingPathComponent("Apps", isDirectory: true),
            environment: ["GRADIO_TEMP_DIR": customGradio.path]
        )
        let gradio = try XCTUnwrap(discovered.first { $0.id == "gradio-cache" })
        XCTAssertEqual(gradio.name, "Gradio Temp Cache")
        XCTAssertEqual(gradio.roots.count, 2)
        XCTAssertTrue(gradio.roots.allSatisfy { $0.category == .cache })

        let report = StorageScanner().scan([gradio])
        let app = try XCTUnwrap(report.apps.first { $0.id == "gradio-cache" })
        XCTAssertEqual(app.bytes, 3072)

        let resolver = EnvironmentPathResolver(environment: ["GRADIO_TEMP_DIR": symlinkGradio.path], home: home)
        XCTAssertNil(resolver.gradioTempURL(), "GRADIO_TEMP_DIR symlink must be rejected")
    }

    func testStorageHistorySupportsAll93BuiltInTools() {
        XCTAssertEqual(StorageHistory.supportedIDs.count, 118)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("voiceink"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("crewai-storage"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("gradio-cache"))
        XCTAssertEqual(AppDiscovery.displayName(for: "voiceink"), "VoiceInk")
        XCTAssertEqual(AppDiscovery.displayName(for: "crewai-storage"), "CrewAI Storage")
        XCTAssertEqual(AppDiscovery.displayName(for: "gradio-cache"), "Gradio Temp Cache")
    }
}
