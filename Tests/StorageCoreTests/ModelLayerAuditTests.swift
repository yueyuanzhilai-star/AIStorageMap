import Foundation
import XCTest
@testable import StorageCore

final class ModelLayerAuditTests: XCTestCase {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(_ url: URL, bytes: Int, fill: UInt8 = 0x41) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data(repeating: fill, count: bytes)
        try data.write(to: url)
    }

    private func writeUTF8(_ url: URL, text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func hex64(_ char: Character) -> String {
        String(repeating: char, count: 64)
    }

    func testOllamaClassicAndV2ManifestsSharedOrphanedAndPartialBlobs() throws {
        let root = try makeTempDir("ollama-audit")
        defer { try? FileManager.default.removeItem(at: root) }

        let modelsRoot = root.appendingPathComponent(".ollama/models", isDirectory: true)
        let blobsDir = modelsRoot.appendingPathComponent("blobs", isDirectory: true)

        let sharedHex = hex64("a")
        let unique1Hex = hex64("b")
        let unique2Hex = hex64("c")
        let v2ManifestHex = hex64("d")
        let orphanHex = hex64("e")
        let partialName = "sha256-\(hex64("f"))-partial-0"

        try writeFile(blobsDir.appendingPathComponent("sha256-\(sharedHex)"), bytes: 8192)
        try writeFile(blobsDir.appendingPathComponent("sha256-\(unique1Hex)"), bytes: 4096)
        try writeFile(blobsDir.appendingPathComponent("sha256-\(unique2Hex)"), bytes: 4096)
        try writeFile(blobsDir.appendingPathComponent("sha256-\(orphanHex)"), bytes: 12_288)
        try writeFile(blobsDir.appendingPathComponent(partialName), bytes: 4096)

        // Classic manifest referencing sharedHex + unique1Hex
        let classicManifestJSON = """
        {
          "config": { "digest": "sha256:\(unique1Hex)" },
          "layers": [
            { "digest": "sha256:\(sharedHex)" }
          ]
        }
        """
        let classicManifestURL = modelsRoot
            .appendingPathComponent("manifests/registry.ollama.ai/library/qwen2.5/7b")
        try writeUTF8(classicManifestURL, text: classicManifestJSON)

        // v2 manifest stored inside blobs/ and symlinked from manifests-v2/
        let v2ManifestJSON = """
        {
          "config": { "digest": "sha256:\(unique2Hex)" },
          "layers": [
            { "digest": "sha256:\(sharedHex)" }
          ]
        }
        """
        try writeUTF8(blobsDir.appendingPathComponent("sha256-\(v2ManifestHex)"), text: v2ManifestJSON)
        let v2LinkURL = modelsRoot
            .appendingPathComponent("manifests-v2/registry.ollama.ai/library/qwen2.5/7b-instruct")
        try FileManager.default.createDirectory(at: v2LinkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: v2LinkURL.path,
            withDestinationPath: "../../../../blobs/sha256-\(v2ManifestHex)"
        )

        // Malicious v2 symlink escaping blobs/ must be rejected as unreadable, never followed.
        let escapeLinkURL = modelsRoot
            .appendingPathComponent("manifests-v2/registry.ollama.ai/library/evil/escape")
        try FileManager.default.createDirectory(at: escapeLinkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: escapeLinkURL.path, withDestinationPath: "/etc/hosts")

        let audit = ModelLayerAuditor().auditOllama(modelsRoot: modelsRoot)
        XCTAssertTrue(audit.present)
        XCTAssertEqual(audit.manifestCount, 2)
        XCTAssertEqual(audit.manifestV2Count, 1)
        XCTAssertEqual(audit.unreadableManifestCount, 1)
        XCTAssertEqual(audit.totalBlobCount, 6)
        XCTAssertEqual(audit.referencedBlobCount, 4) // shared + unique1 + unique2 + v2ManifestHex
        XCTAssertEqual(audit.sharedBlobCount, 1)
        XCTAssertEqual(audit.orphanedBlobCount, 1)
        XCTAssertEqual(audit.partialBlobCount, 1)
        XCTAssertEqual(audit.topOrphanedBlobs.count, 1)
        XCTAssertEqual(audit.topOrphanedBlobs[0].referenceCount, 0)
        XCTAssertEqual(audit.topOrphanedBlobs[0].logicalBytes, 12_288)
        XCTAssertEqual(audit.topSharedBlobs.count, 1)
        XCTAssertEqual(audit.topSharedBlobs[0].referenceCount, 2)
        XCTAssertEqual(audit.topSharedBlobs[0].referencedBy, ["qwen2.5:7b", "qwen2.5:7b-instruct"])
        XCTAssertTrue(audit.orphanedAllocatedBytes > 0)
        XCTAssertTrue(audit.partialAllocatedBytes > 0)
    }

    func testHuggingFaceHubRefsDetachedSnapshotsOrphansIncompleteAndTokenExclusion() throws {
        let root = try makeTempDir("hf-audit")
        defer { try? FileManager.default.removeItem(at: root) }

        let hfBase = root.appendingPathComponent(".cache/huggingface", isDirectory: true)
        let hubRoot = hfBase.appendingPathComponent("hub", isDirectory: true)

        // Sensitive token file outside hub/ must never be touched or counted.
        try writeUTF8(hfBase.appendingPathComponent("token"), text: "hf_secret_never_read")

        let repoRoot = hubRoot.appendingPathComponent("models--acme--coder-7b", isDirectory: true)
        let blobsDir = repoRoot.appendingPathComponent("blobs", isDirectory: true)

        try writeFile(blobsDir.appendingPathComponent("blob_shared"), bytes: 8192)
        try writeFile(blobsDir.appendingPathComponent("blob_active_only"), bytes: 4096)
        try writeFile(blobsDir.appendingPathComponent("blob_detached_only"), bytes: 16_384)
        try writeFile(blobsDir.appendingPathComponent("blob_orphan"), bytes: 8192)
        try writeFile(blobsDir.appendingPathComponent("blob_dl.incomplete"), bytes: 4096)

        // Active ref points to revActive
        try writeUTF8(repoRoot.appendingPathComponent("refs/main"), text: "revActive\n")

        // Active snapshot links to blob_shared and blob_active_only
        let activeSnap = repoRoot.appendingPathComponent("snapshots/revActive", isDirectory: true)
        try FileManager.default.createDirectory(at: activeSnap, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: activeSnap.appendingPathComponent("tokenizer.json").path,
            withDestinationPath: "../../blobs/blob_shared"
        )
        try FileManager.default.createSymbolicLink(
            atPath: activeSnap.appendingPathComponent("weights_new.safetensors").path,
            withDestinationPath: "../../blobs/blob_active_only"
        )

        // Detached snapshot links to blob_shared, blob_detached_only, plus an escaping symlink
        let detachedSnap = repoRoot.appendingPathComponent("snapshots/revOldDetached", isDirectory: true)
        try FileManager.default.createDirectory(at: detachedSnap, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: detachedSnap.appendingPathComponent("tokenizer.json").path,
            withDestinationPath: "../../blobs/blob_shared"
        )
        try FileManager.default.createSymbolicLink(
            atPath: detachedSnap.appendingPathComponent("weights_old.safetensors").path,
            withDestinationPath: "../../blobs/blob_detached_only"
        )
        try FileManager.default.createSymbolicLink(
            atPath: detachedSnap.appendingPathComponent("escape_token").path,
            withDestinationPath: "../../../../token"
        )

        let audit = ModelLayerAuditor().auditHuggingFace(hubRoot: hubRoot)
        XCTAssertTrue(audit.present)
        XCTAssertEqual(audit.repoCount, 1)
        XCTAssertEqual(audit.referencedSnapshotCount, 1)
        XCTAssertEqual(audit.detachedSnapshotCount, 1)
        XCTAssertEqual(audit.totalBlobCount, 5)
        XCTAssertEqual(audit.sharedBlobCount, 1)
        XCTAssertEqual(audit.orphanedBlobCount, 1)
        XCTAssertEqual(audit.incompleteBlobCount, 1)
        XCTAssertTrue(audit.sharedAllocatedBytes > 0)
        XCTAssertTrue(audit.orphanedAllocatedBytes > 0)
        XCTAssertTrue(audit.incompleteAllocatedBytes > 0)
        XCTAssertTrue(audit.detachedOnlyAllocatedBytes > 0)

        let repo = try XCTUnwrap(audit.repos.first)
        XCTAssertEqual(repo.repoID, "models/acme/coder-7b")
        XCTAssertEqual(repo.repoType, "model")
        XCTAssertEqual(repo.referencedSnapshots, 1)
        XCTAssertEqual(repo.detachedSnapshots, 1)
        XCTAssertEqual(repo.orphanedBlobCount, 1)
        XCTAssertEqual(repo.incompleteBlobCount, 1)
    }

    func testHeadlessCLIModelLayersJSONMarkdownAndAnonymize() throws {
        // Without --model-layers, modelLayers stays nil for backwards compatibility.
        let baseResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--json"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(baseResult.exitCode, 0)
        let basePayload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: Data(baseResult.stdout.utf8)
        )
        XCTAssertNil(basePayload.modelLayers)
        XCTAssertEqual(basePayload.toolVersion, HeadlessReportFormatter.toolVersion)

        // With --demo --model-layers --json, populated with demo fixture & freedBytes == 0.
        let layerResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--model-layers", "--json"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(layerResult.exitCode, 0)
        let layerPayload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: Data(layerResult.stdout.utf8)
        )
        let layers = try XCTUnwrap(layerPayload.modelLayers)
        XCTAssertEqual(layers.freedBytes, 0)
        XCTAssertTrue(layers.ollama.present)
        XCTAssertEqual(layers.ollama.orphanedBlobCount, 2)
        XCTAssertTrue(layers.huggingFace.present)
        XCTAssertEqual(layers.huggingFace.detachedSnapshotCount, 2)

        // With --anonymize, digests, model tags, repo IDs, and paths are masked.
        let anonResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--model-layers", "--json", "--anonymize"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(anonResult.exitCode, 0)
        let anonPayload = try JSONDecoder().decode(
            HeadlessDiagnosticPayload.self,
            from: Data(anonResult.stdout.utf8)
        )
        let anonLayers = try XCTUnwrap(anonPayload.modelLayers)
        XCTAssertNil(anonLayers.ollama.rootAbbreviatedPath)
        XCTAssertNil(anonLayers.huggingFace.rootAbbreviatedPath)
        XCTAssertEqual(anonLayers.ollama.topOrphanedBlobs.first?.digest, "orphan-blob-1")
        XCTAssertEqual(anonLayers.huggingFace.repos.first?.repoID, "repo-1")
        XCTAssertFalse(anonResult.stdout.contains("qwen2.5-coder"))
        XCTAssertFalse(anonResult.stdout.contains("example-org"))

        // Markdown output renders Model Layer Audit tables.
        let mdResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--model-layers", "--markdown", "--top", "3"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(mdResult.exitCode, 0)
        XCTAssertTrue(mdResult.stdout.contains("## Model Layer Audit (Read-Only)"))
        XCTAssertTrue(mdResult.stdout.contains("### Ollama Unreferenced (Orphaned) Blobs"))
        XCTAssertTrue(mdResult.stdout.contains("### Hugging Face Hub Repositories"))
    }
}
