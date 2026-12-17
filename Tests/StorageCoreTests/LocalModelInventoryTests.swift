@testable import StorageCore
import XCTest

final class LocalModelInventoryTests: XCTestCase {
    func testReadsVendorSizesAndLoadedStatesThroughFixedRoutes() async throws {
        let service = ServiceFixture([
            .ollamaInstalled: """
            {"models":[
              {"name":"small:latest","size":1000,"digest":"\(Self.digestA)"},
              {"model":"embedding:latest","size":2000,"digest":"sha256:\(Self.digestB)","details":{"quantization_level":"Q8_0"}},
              {"name":"changed:latest","size":1500,"digest":"\(Self.digestA)"}
            ]}
            """,
            .ollamaRunning: """
            {"models":[
              {"name":"embedding:latest","digest":"\(Self.digestB)"},
              {"name":"changed:latest","digest":"\(Self.digestB)"}
            ]}
            """,
            .lmStudioInstalled: """
            {"models":[
              {"key":"publisher/model","display_name":"Test Model","size_bytes":6000,
               "quantization":{"name":"Q4_K_M"},"loaded_instances":[{"id":"test-loaded-instance"}]},
              {"key":"standby","size_bytes":4000,"loaded_instances":[]},
              {"key":"status-absent","size_bytes":5000}
            ]}
            """
        ])
        let inventory = LocalModelInventory { try await service.fetch($0) }
        let before = await service.requests
        XCTAssertTrue(before.isEmpty)

        let result = await inventory.check()
        let paths = await service.requests
        XCTAssertEqual(Set(paths), [.ollamaInstalled, .ollamaRunning, .lmStudioInstalled])
        XCTAssertEqual(paths.count, 3)
        XCTAssertEqual(result.map(\.provider), [.ollama, .lmStudio])
        XCTAssertEqual(result.map(\.status), [.available, .available])
        let ollama = try XCTUnwrap(result.first)
        XCTAssertEqual(ollama.models.map(\.name), ["embedding:latest", "changed:latest", "small:latest"])
        XCTAssertEqual(ollama.models.map(\.size), [2000, 1500, 1000])
        XCTAssertEqual(ollama.models.map(\.loadState), [.loaded, .unknown, .unloaded])
        XCTAssertEqual(ollama.models.first?.revision, String(Self.digestB.prefix(12)))
        XCTAssertEqual(ollama.models.first?.quantization, "Q8_0")
        XCTAssertEqual(ollama.models.map(\.removalCommand), [nil, nil,
            "/usr/bin/env OLLAMA_HOST=http://127.0.0.1:11434 ollama rm 'small:latest'"
        ])
        let studio = try XCTUnwrap(result.last)
        XCTAssertEqual(studio.models.map(\.name), ["Test Model", "status-absent", "standby"])
        XCTAssertEqual(studio.models.map(\.loadState), [.loaded, .unknown, .unloaded])
        XCTAssertEqual(studio.models.first?.revision, "publisher/model")
        XCTAssertEqual(studio.models.first?.loadedLMStudioInstances.map(\.id), ["test-loaded-instance"])
        XCTAssertTrue(studio.models.allSatisfy { $0.removalCommand == nil })
    }

    func testLMStudioReportsExactInstancesAndHidesAmbiguousOrUnsafeIdentifiers() async throws {
        let service = ServiceFixture([
            .lmStudioInstalled: #"""
            {"models":[
              {"key":"publisher/alpha","size_bytes":1024,"loaded_instances":[
                {"id":"secondary","config":{"context_length":-1}},
                {"id":"primary","config":{"context_length":8192}},
                {"id":"shared"},{"id":"\u200Ehidden"},{"id":" name with leading space"}
              ]},
              {"key":"publisher/beta","size_bytes":512,"loaded_instances":[{"id":"shared"}]}
            ]}
            """#
        ])
        let result = await LocalModelInventory { try await service.fetch($0) }.check()
        let catalog = try XCTUnwrap(result.last)
        XCTAssertEqual(catalog.status, .available)
        XCTAssertEqual(catalog.models.map(\.loadState), [.loaded, .loaded])
        XCTAssertEqual(catalog.models.first?.loadedLMStudioInstances, [
            LMStudioLoadedInstance(id: "primary", contextLength: 8192),
            LMStudioLoadedInstance(id: "secondary", contextLength: nil),
        ])
        XCTAssertEqual(catalog.models.last?.loadedLMStudioInstances, [])
    }

    func testLMStudioAuthorizationStateKeepsOllamaInventoryIndependent() async {
        let inventory = LocalModelInventory { endpoint in
            if endpoint == .lmStudioInstalled { throw LocalModelInventory.ReadError.authorizationRequired }
            return Data(#"{"models":[]}"#.utf8)
        }
        let result = await inventory.check()
        XCTAssertEqual(result.map(\.status), [.available, .authorizationRequired])
        XCTAssertTrue(result.allSatisfy(\.models.isEmpty))
    }

    func testAuthenticationFailuresAreDistinguishedForLMStudioOnly() {
        for status in [401, 403] {
            XCTAssertThrowsError(try LocalModelInventory.validateHTTPStatus(status, for: .lmStudioInstalled)) {
                XCTAssertEqual($0 as? LocalModelInventory.ReadError, .authorizationRequired)
            }
            XCTAssertThrowsError(try LocalModelInventory.validateHTTPStatus(status, for: .ollamaInstalled)) {
                XCTAssertEqual($0 as? LocalModelInventory.ReadError, .unavailable)
            }
        }
        XCTAssertThrowsError(try LocalModelInventory.validateHTTPStatus(500, for: .lmStudioInstalled)) {
            XCTAssertEqual($0 as? LocalModelInventory.ReadError, .unavailable)
        }
        XCTAssertNoThrow(try LocalModelInventory.validateHTTPStatus(200, for: .lmStudioInstalled))
    }

    func testIndependentUnavailableServiceAndUnknownLoadState() async throws {
        let service = ServiceFixture([
            .ollamaInstalled: #"{"models":[{"name":"available:latest","size":1024}]}"#
        ])
        let result = await LocalModelInventory { try await service.fetch($0) }.check()
        XCTAssertEqual(result.map(\.status), [.available, .unavailable])
        XCTAssertEqual(result.first?.models.first?.loadState, .unknown)
        XCTAssertNil(result.first?.models.first?.removalCommand)
        XCTAssertTrue(try XCTUnwrap(result.last?.models).isEmpty)
    }

    func testOllamaRemovalCopyRequiresAnExactLocalTagAndOneManifest() async throws {
        let cases: [[String: Any]] = [
            ["name": "registry.example:5000/team/local:v1.2-Q4", "size": 100, "digest": Self.digestA],
            ["name": "unsafe;echo:latest", "size": 100, "digest": Self.digestA],
            ["name": "unsafe'echo:latest", "size": 100, "digest": Self.digestA],
            ["name": "-option:latest", "size": 100, "digest": Self.digestA],
            ["name": "no-tag", "size": 100, "digest": Self.digestA],
            ["name": "local:cloud", "size": 100, "digest": Self.digestA],
            ["name": "local-cloud:latest", "size": 100, "digest": Self.digestA],
            ["name": "local:remote", "size": 100, "digest": Self.digestA, "remote_host": "https://example.test"],
            ["name": "unknown-digest:latest", "size": 100, "digest": "invalid"],
            ["name": "empty:latest", "size": 0, "digest": Self.digestA],
            ["name": "0123456789ab:latest", "size": 100, "digest": Self.digestA],
            ["name": "SHA256-0123456789AB:latest", "size": 100, "digest": Self.digestA],
            ["name": "variants:latest", "size": 100, "digest": Self.digestA],
            ["name": "variants:latest", "size": 200, "digest": Self.digestB],
            ["name": "alias:latest", "size": 100, "digest": Self.digestA],
            ["name": "ollama.com/library/ALIAS", "size": 200, "digest": Self.digestB],
            ["name": "load-alias:latest", "size": 100, "digest": Self.digestA],
        ]
        let data = try JSONSerialization.data(withJSONObject: ["models": cases])
        let service = ServiceFixture([
            .ollamaInstalled: String(decoding: data, as: UTF8.self),
            .ollamaRunning: #"{"models":[{"name":"ollama.com/library/LOAD-ALIAS","digest":"\#(Self.digestA)"}]}"#,
        ])

        let result = await LocalModelInventory { try await service.fetch($0) }.check()
        let active = try XCTUnwrap(result.first)
        XCTAssertEqual(active.status, .available)
        XCTAssertEqual(active.models.count, cases.count)
        let variants = active.models.filter { $0.name == "variants:latest" }
        XCTAssertEqual(Set(variants.map(\.id)).count, 2)
        XCTAssertTrue(variants.allSatisfy { $0.removalCommand == nil })
        XCTAssertEqual(active.models.first { $0.name == "load-alias:latest" }?.loadState, .loaded)
        XCTAssertEqual(active.models.compactMap(\.removalCommand), [
            "/usr/bin/env OLLAMA_HOST=http://127.0.0.1:11434 ollama rm 'registry.example:5000/team/local:v1.2-Q4'",
        ])
    }

    func testDesktopApplicationResolutionRejectsOtherProvidersAndNonexecutables() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("Renamed Provider.app", isDirectory: true)
        let binary = app.appendingPathComponent("Contents/MacOS/Fixture")
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        let propertyList: [String: Any] = [
            "CFBundleIdentifier": "ai.elementlabs.lmstudio",
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "Fixture",
        ]
        let info = try PropertyListSerialization.data(fromPropertyList: propertyList, format: .xml, options: 0)
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data("fixture".utf8).write(to: binary)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: binary.path)
        XCTAssertNil(LocalModelProvider.lmStudio.desktopApplicationURL { _ in app })
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        XCTAssertEqual(LocalModelProvider.lmStudio.desktopApplicationURL { identifier in
            XCTAssertEqual(identifier, "ai.elementlabs.lmstudio")
            return app
        }, app)
        XCTAssertNil(LocalModelProvider.ollama.desktopApplicationURL { _ in app })
        XCTAssertNil(LocalModelProvider.lmStudio.desktopApplicationURL { _ in URL(string: "https://example.test/Studio.app") })
        XCTAssertNil(LocalModelProvider.lmStudio.desktopApplicationURL { _ in nil })
    }

    func testMalformedAndDuplicateCatalogsAreRejectedAndEmptyListSkipsOllamaLoadCheck() async {
        let malformed = ServiceFixture([
            .ollamaInstalled: #"{"models":[{"name":"same","size":2},{"name":"same","size":3}]}"#,
            .ollamaRunning: #"{"models":[]}"#,
            .lmStudioInstalled: #"{"models":[{"key":"unsupported-size","size_bytes":-9}]}"#
        ])
        let rejected = await LocalModelInventory { try await malformed.fetch($0) }.check()
        XCTAssertEqual(rejected.map(\.status), [.invalidResponse, .invalidResponse])
        XCTAssertTrue(rejected.allSatisfy(\.models.isEmpty))

        let empty = ServiceFixture([
            .ollamaInstalled: #"{"models":[]}"#,
            .lmStudioInstalled: #"{"models":[]}"#
        ])
        let available = await LocalModelInventory { try await empty.fetch($0) }.check()
        let requests = await empty.requests
        XCTAssertEqual(available.map(\.status), [.available, .available])
        XCTAssertEqual(Set(requests), [.ollamaInstalled, .lmStudioInstalled])
    }

    func testEndpointsContainOnlyFixedLoopbackLocations() {
        let routes: [LocalModelInventory.Endpoint: String] = [
            .ollamaInstalled: "http://127.0.0.1:11434/api/tags",
            .ollamaRunning: "http://127.0.0.1:11434/api/ps",
            .lmStudioInstalled: "http://127.0.0.1:1234/api/v1/models"
        ]
        for (route, address) in routes {
            XCTAssertEqual(route.url.absoluteString, address)
        }
    }

    private static let digestA = String(repeating: "a", count: 64)
    private static let digestB = String(repeating: "b", count: 64)
}

private actor ServiceFixture {
    private let responses: [LocalModelInventory.Endpoint: String]
    private(set) var requests: [LocalModelInventory.Endpoint] = []

    init(_ responses: [LocalModelInventory.Endpoint: String]) {
        self.responses = responses
    }

    func fetch(_ endpoint: LocalModelInventory.Endpoint) async throws -> Data {
        requests.append(endpoint)
        guard let response = responses[endpoint] else { throw URLError(.cannotConnectToHost) }
        return Data(response.utf8)
    }
}
