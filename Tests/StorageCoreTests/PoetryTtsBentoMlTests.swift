import Foundation
import XCTest
@testable import StorageCore

final class PoetryTtsBentoMlTests: XCTestCase {
    private func makeRealTempDir(prefix: String) throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        guard let resolved = realpath(raw.path, nil) else {
            return raw
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func writeBytes(_ count: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x3A, count: count).write(to: url)
    }

    func testPoetryCacheDiscoveryEnvOverrideAndCredentialExclusion() throws {
        let root = try makeRealTempDir(prefix: "poetry-cache")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let customPoetry = root.appendingPathComponent("custom-poetry", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(2048, to: home.appendingPathComponent("Library/Caches/pypoetry/artifacts/torch.whl"))
        try writeBytes(1024, to: customPoetry.appendingPathComponent("virtualenvs/venv.bin"))
        // Credentials and config must remain strictly untouched.
        try writeBytes(9999, to: home.appendingPathComponent("Library/Application Support/pypoetry/auth.toml"))
        try writeBytes(8888, to: home.appendingPathComponent("Library/Application Support/pypoetry/config.toml"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: ["POETRY_CACHE_DIR": customPoetry.path]
        )
        let poetry = try XCTUnwrap(targets.first(where: { $0.id == "poetry-cache" }))
        XCTAssertEqual(poetry.name, "Poetry Cache")
        XCTAssertEqual(poetry.roots.count, 2)
        XCTAssertFalse(poetry.roots.contains(where: { $0.url.path.contains("Application Support/pypoetry") }))

        let report = StorageScanner().scan([poetry])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "poetry-cache" }))
        XCTAssertEqual(app.bytes, 3072)
        XCTAssertEqual(app.status, .complete)
    }

    func testCoquiTtsAndBarkDiscoveryAndEnvOverrides() throws {
        let root = try makeRealTempDir(prefix: "tts-models")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let ttsHome = root.appendingPathComponent("custom-tts-home", isDirectory: true)
        let xdgData = root.appendingPathComponent("custom-xdg-data", isDirectory: true)
        let xdgCache = root.appendingPathComponent("custom-xdg-cache", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(2048, to: home.appendingPathComponent("Library/Application Support/tts/xtts_v2/model.pth"))
        try writeBytes(1024, to: home.appendingPathComponent(".cache/suno/bark_v0/text_2.pt"))
        try writeBytes(512, to: ttsHome.appendingPathComponent("tts/vits/model.pth"))
        try writeBytes(256, to: xdgData.appendingPathComponent("tts/tacotron/model.pth"))
        try writeBytes(256, to: xdgCache.appendingPathComponent("suno/bark_v0/coarse_2.pt"))
        // Unrelated sibling under TTS_HOME must not be scanned.
        try writeBytes(7777, to: ttsHome.appendingPathComponent("unrelated.secret"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: [
                "TTS_HOME": ttsHome.path,
                "XDG_DATA_HOME": xdgData.path,
                "XDG_CACHE_HOME": xdgCache.path
            ]
        )
        let tts = try XCTUnwrap(targets.first(where: { $0.id == "tts-models" }))
        XCTAssertEqual(tts.name, "Coqui TTS / Bark")
        XCTAssertEqual(tts.roots.count, 5)

        let report = StorageScanner().scan([tts])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "tts-models" }))
        XCTAssertEqual(app.bytes, 4096)
        XCTAssertEqual(app.status, .complete)
    }

    func testBentoMLStoreDiscoveryEnvOverrideAndCredentialExclusion() throws {
        let root = try makeRealTempDir(prefix: "bentoml-store")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let bentoHome = root.appendingPathComponent("custom-bentoml", isDirectory: true)
        let emptyApps = root.appendingPathComponent("apps", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyApps, withIntermediateDirectories: true)

        try writeBytes(2048, to: home.appendingPathComponent("bentoml/models/llama3/model.safetensors"))
        try writeBytes(512, to: home.appendingPathComponent("bentoml/bentos/svc/bento.yaml"))
        try writeBytes(9999, to: home.appendingPathComponent("bentoml/.yatai.yaml"))
        try writeBytes(8888, to: home.appendingPathComponent("bentoml/configuration.yaml"))
        try writeBytes(1024, to: bentoHome.appendingPathComponent("models/whisper/model.bin"))
        try writeBytes(512, to: bentoHome.appendingPathComponent("bentos/api/bento.tar"))
        try writeBytes(7777, to: bentoHome.appendingPathComponent(".yatai.yaml"))

        let targets = AppDiscovery().discover(
            home: home,
            systemApplications: emptyApps,
            environment: ["BENTOML_HOME": bentoHome.path]
        )
        let bento = try XCTUnwrap(targets.first(where: { $0.id == "bentoml-store" }))
        XCTAssertEqual(bento.name, "BentoML Store")
        XCTAssertEqual(bento.roots.count, 4)

        let report = StorageScanner().scan([bento])
        let app = try XCTUnwrap(report.apps.first(where: { $0.id == "bentoml-store" }))
        XCTAssertEqual(app.bytes, 4096)
        XCTAssertEqual(app.status, .complete)
    }

    func testEnvResolversRejectSymlinksAndHistoryIncludesAll69Tools() throws {
        let root = try makeRealTempDir(prefix: "r38-symlink")
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let realTarget = root.appendingPathComponent("real-target", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("tts"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("models"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget.appendingPathComponent("bentos"), withIntermediateDirectories: true)

        let link = root.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realTarget)

        let resolver = EnvironmentPathResolver(
            environment: [
                "POETRY_CACHE_DIR": link.path,
                "TTS_HOME": link.path,
                "BENTOML_HOME": link.path
            ],
            home: home
        )
        XCTAssertNil(resolver.poetryCacheURL())
        XCTAssertNil(resolver.ttsHomeModelsURL())
        XCTAssertNil(resolver.bentoMLModelsURL())
        XCTAssertNil(resolver.bentoMLBentosURL())

        XCTAssertEqual(StorageHistory.supportedIDs.count, 124)
        XCTAssertTrue(StorageHistory.supportedIDs.contains("poetry-cache"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("tts-models"))
        XCTAssertTrue(StorageHistory.supportedIDs.contains("bentoml-store"))
    }
}
