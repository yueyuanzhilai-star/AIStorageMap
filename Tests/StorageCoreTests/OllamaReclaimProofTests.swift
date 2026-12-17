import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class OllamaReclaimProofTests: XCTestCase {
    func testRootProofOnlyRecognizesFirstGeneratedLocalGGUFPath() throws {
        let root = URL(fileURLWithPath: "/Users/example/.ollama/models")
        let digest = String(repeating: "a", count: 64)
        let expected = root.path + "/blobs/sha256-" + digest
        let target = "fixture:latest"
        let valid = try Self.show(path: expected, name: target)
        XCTAssertEqual(try OllamaReclaimProof.modelBlobDigest(from: valid, modelsRoot: root, selectedName: target), digest)
        let candidates = [
            try Self.show(path: "/other/models/blobs/sha256-" + digest, name: target, tail: "FROM " + expected),
            try Self.show(path: expected + "/../unexpected", name: target),
            try Self.show(path: expected, name: "another:latest"),
            try Self.show(path: expected, name: target, format: "safetensors")
        ]
        for response in candidates {
            XCTAssertThrowsError(try OllamaReclaimProof.modelBlobDigest(from: response, modelsRoot: root, selectedName: target))
        }
        let body = try OllamaDaemonIdentity.ReclaimRead.show(target).body()
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: body), ["model": "fixture:latest:local"])
    }

    func testBoundedSocketHTTPResponseDeclinesRedirectsEncodingsAndAmbiguousLengths() throws {
        let accepted = "HTTP/1.0 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nConnection: close\r\n"
        let expected = Data("{\"a\":1}".utf8)
        XCTAssertEqual(try OllamaDaemonIdentity.parseReadResponse(Data((accepted + "\r\n{\"a\":1}").utf8)), expected)
        XCTAssertEqual(try OllamaDaemonIdentity.parseReadResponse(Data((accepted + "Content-Length: 7\r\n\r\n{\"a\":1}").utf8)), expected)
        let unsupported = [
            accepted + "Content-Length: 8\r\n\r\n{\"a\":1}",
            accepted + "Content-Length: 7\r\ncontent-length: 7\r\n\r\n{\"a\":1}",
            accepted + "Transfer-Encoding: chunked\r\n\r\n7\r\n{\"a\":1}\r\n0\r\n\r\n",
            accepted + "Content-Encoding: gzip\r\n\r\n{\"a\":1}",
            accepted.replacingOccurrences(of: "200 OK", with: "302 Found") + "\r\n{\"a\":1}",
            accepted + "X-Large: " + String(repeating: "a", count: 8192) + "\r\n\r\n{\"a\":1}"
        ]
        for response in unsupported {
            XCTAssertThrowsError(try OllamaDaemonIdentity.parseReadResponse(Data(response.utf8)))
        }
    }

    func testReadOnlyGraphDeduplicatesReferencesAndKeepsAllSharedBytes() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.profile) }
        let estimate = try await fixture.estimate()
        XCTAssertEqual(estimate.exclusiveBlobCount, 2)
        XCTAssertEqual(estimate.logicalBytes, try fixture.expectedBytes().logical)
        XCTAssertEqual(estimate.allocatedBytes, try fixture.expectedBytes().allocated)
        XCTAssertEqual(estimate.selectedModelBlobDigest, fixture.sharedWeight)
        let repeated = try await fixture.estimate()
        XCTAssertEqual(repeated, estimate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.modelRoot.appendingPathComponent("blobs/sha256-" + fixture.uniqueLayer).path))

        let link = fixture.profile.appendingPathComponent("duplicate-hardlink")
        try FileManager.default.linkItem(at: fixture.modelRoot.appendingPathComponent("blobs/sha256-" + fixture.uniqueLayer), to: link)
        do {
            _ = try await fixture.estimate()
            XCTFail("Hardlinked input must not produce an estimate.")
        } catch {
            XCTAssertEqual(error as? OllamaReclaimEstimator.Failure, .unavailable)
        }
    }

    func testReadAndSearchOnlyRemovalDirectoriesDeclineEstimatesWithoutChangingTheStore() async throws {
        let fixture = try Fixture()
        let files = FileManager.default
        defer { try? files.removeItem(at: fixture.profile) }
        let blobs = fixture.modelRoot.appendingPathComponent("blobs")
        let tags = fixture.modelRoot.appendingPathComponent("manifests-v2/ollama.com/library/fixture")
        let blobNames = try files.contentsOfDirectory(atPath: blobs.path).sorted()
        let tagNames = try files.contentsOfDirectory(atPath: tags.path).sorted()
        let blobURLs = blobNames.map { blobs.appendingPathComponent($0) }
        let tagPaths = tagNames.map { tags.appendingPathComponent($0).path }
        let blobContents = try blobURLs.map { try Data(contentsOf: $0) }
        let tagTargets = try tagPaths.map { try files.destinationOfSymbolicLink(atPath: $0) }
        let original = try await fixture.estimate()
        XCTAssertGreaterThan(original.allocatedBytes, 0)

        for directory in [blobs, tags] {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
            defer { try? files.setAttributes([.posixPermissions: permissions], ofItemAtPath: directory.path) }
            try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)

            do {
                _ = try await fixture.estimate()
                XCTFail("A removal directory without write permission must not produce an estimate: \(directory.lastPathComponent)")
            } catch {
                XCTAssertEqual(error as? OllamaReclaimEstimator.Failure, .unavailable)
            }
            XCTAssertEqual(try files.contentsOfDirectory(atPath: blobs.path).sorted(), blobNames)
            XCTAssertEqual(try files.contentsOfDirectory(atPath: tags.path).sorted(), tagNames)
            XCTAssertEqual(try blobURLs.map { try Data(contentsOf: $0) }, blobContents)
            XCTAssertEqual(try tagPaths.map { try files.destinationOfSymbolicLink(atPath: $0) }, tagTargets)
        }

        let restoredPermissions = try await fixture.estimate()
        XCTAssertEqual(restoredPermissions.allocatedBytes, original.allocatedBytes)
    }

    private static func show(path: String, name: String, format: String = "gguf", tail: String = "") throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "modelfile": "# Modelfile generated by \"ollama show\"\n# To build a new Modelfile based on this, replace FROM with:\n# FROM \(name)\n\nFROM \(path)\n\(tail)",
            "details": ["format": format]
        ])
    }

    private struct Fixture: Sendable {
        let profile: URL
        let modelRoot: URL
        let selected: OllamaReclaimEstimator.Tag
        let other: OllamaReclaimEstimator.Tag
        let sharedWeight: String
        let uniqueLayer: String

        init() throws {
            let fileManager = FileManager.default
            profile = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
                .appendingPathComponent("ollama-reclaim-test-" + UUID().uuidString, isDirectory: true)
            modelRoot = profile.appendingPathComponent(".ollama/models")
            let blobs = modelRoot.appendingPathComponent("blobs")
            let tags = modelRoot.appendingPathComponent("manifests-v2/ollama.com/library/fixture")
            try fileManager.createDirectory(at: blobs, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: tags, withIntermediateDirectories: true)
            do {
                let config = try Self.blob(Data("fixture config".utf8), in: blobs)
                let weight = try Self.blob(Data(repeating: 1, count: 5_000), in: blobs)
                sharedWeight = weight.digest
                let only = try Self.blob(Data("unique fixture descriptor".utf8), in: blobs)
                uniqueLayer = only.digest
                selected = try Self.tag("remove", in: tags, blobs: blobs, config: config,
                                        layers: [(weight, "model"), (only, "system"), (only, "system")])
                other = try Self.tag("keep", in: tags, blobs: blobs, config: config, layers: [(weight, "model")])
                _ = try Self.blob(Data("unrelated old fixture".utf8), in: blobs)
            } catch {
                try? fileManager.removeItem(at: profile)
                throw error
            }
        }

        func estimate() async throws -> OllamaReclaimEstimator.Estimate {
            let inventory = LocalModelInventory { _ in throw OllamaReclaimEstimator.Failure.unavailable }
            return try await OllamaReclaimProof.estimate(selected: selected, inventory: inventory, modelsRoot: modelRoot) { request in
                switch request {
                case .version:
                    return Data("{\"version\":\"0.40.19\"}".utf8)
                case .tags:
                    return try JSONSerialization.data(withJSONObject: [
                        "models": [["name": selected.name, "digest": selected.digest], ["name": other.name, "digest": other.digest]]
                    ])
                case let .show(name):
                    guard name == selected.name else { throw OllamaReclaimEstimator.Failure.unavailable }
                    let path = modelRoot.path + "/blobs/sha256-" + sharedWeight
                    return try OllamaReclaimProofTests.show(path: path, name: name)
                }
            }
        }

        func expectedBytes() throws -> (logical: Int64, allocated: Int64) {
            var logical: Int64 = 0
            var allocated: Int64 = 0
            for digest in [selected.digest, uniqueLayer] {
                var value = stat()
                let path = modelRoot.appendingPathComponent("blobs/sha256-" + digest).path
                guard lstat(path, &value) == 0 else { throw OllamaReclaimEstimator.Failure.unavailable }
                logical += value.st_size
                allocated += value.st_blocks * 512
            }
            return (logical, allocated)
        }

        private static func blob(_ bytes: Data, in directory: URL) throws -> (digest: String, size: Int) {
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            try bytes.write(to: directory.appendingPathComponent("sha256-" + digest))
            return (digest, bytes.count)
        }

        private static func tag(
            _ name: String, in directory: URL, blobs: URL, config: (digest: String, size: Int),
            layers: [((digest: String, size: Int), String)]
        ) throws -> OllamaReclaimEstimator.Tag {
            let body = try JSONSerialization.data(withJSONObject: [
                "schemaVersion": 2, "format": "gguf", "mediaType": "application/vnd.docker.distribution.manifest.v2+json",
                "config": ["digest": "sha256:" + config.digest, "mediaType": "application/vnd.docker.container.image.v1+json",
                           "size": config.size],
                "layers": layers.map { entry, kind in
                    ["digest": "sha256:" + entry.digest, "mediaType": "application/vnd.ollama.image." + kind, "size": entry.size]
                }
            ])
            let manifest = try blob(body, in: blobs)
            try FileManager.default.createSymbolicLink(atPath: directory.appendingPathComponent(name).path,
                withDestinationPath: "../../../../blobs/sha256-" + manifest.digest)
            return .init(name: "fixture:" + name, digest: manifest.digest)
        }
    }
}
