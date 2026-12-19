import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class DuplicateCandidatesTests: XCTestCase {
    func testCollectorGroupsExactSizeAndIgnoresHardLinks() {
        var collector = DuplicateCandidateCollector(minimumBytes: 1_000)

        // Two distinct inodes with identical logical size across two tools
        collector.consider(
            DuplicateCandidateFile(
                path: "/Users/demo/.lmstudio/models/qwen.gguf",
                appID: "lm-studio",
                appName: "LM Studio",
                category: .models,
                allocatedBytes: 8_000,
                logicalBytes: 8_000
            ),
            device: 1,
            inode: 101
        )
        collector.consider(
            DuplicateCandidateFile(
                path: "/Users/demo/.ollama/models/blobs/sha256-abc",
                appID: "ollama",
                appName: "Ollama",
                category: .models,
                allocatedBytes: 8_000,
                logicalBytes: 8_000
            ),
            device: 1,
            inode: 202
        )

        // Hard link to inode 101 must never be counted as a third copy
        collector.consider(
            DuplicateCandidateFile(
                path: "/Users/demo/.lmstudio/models/qwen-hardlink.gguf",
                appID: "lm-studio",
                appName: "LM Studio",
                category: .models,
                allocatedBytes: 8_000,
                logicalBytes: 8_000
            ),
            device: 1,
            inode: 101
        )

        // Below minimum threshold should be ignored
        collector.consider(
            DuplicateCandidateFile(
                path: "/Users/demo/.ollama/small-a",
                appID: "ollama",
                appName: "Ollama",
                category: .logs,
                allocatedBytes: 512,
                logicalBytes: 512
            ),
            device: 1,
            inode: 301
        )
        collector.consider(
            DuplicateCandidateFile(
                path: "/Users/demo/.lmstudio/small-b",
                appID: "lm-studio",
                appName: "LM Studio",
                category: .logs,
                allocatedBytes: 512,
                logicalBytes: 512
            ),
            device: 1,
            inode: 302
        )

        let groups = collector.buildGroups()
        XCTAssertEqual(groups.count, 1)
        let group = groups[0]
        XCTAssertTrue(group.isCrossApp)
        XCTAssertEqual(group.files.count, 2)
        XCTAssertEqual(group.potentialRedundantAllocatedBytes, 8_000)
        XCTAssertEqual(group.verificationMethod, "metadata_exact_size_only")
        XCTAssertEqual(group.freedBytes, 0)
    }

    func testLiveScannerDetectsCrossAppExactSizeDuplicatesAndSkipsHardLinks() throws {
        let rawTemp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-storage-map-dup-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: rawTemp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawTemp) }

        // Resolve canonical POSIX realpath so openat(..., O_NOFOLLOW) works cleanly on macOS CI (/private/var/...).
        let canonicalPath = rawTemp.path.withCString { cPath -> String in
            guard let resolved = realpath(cPath, nil) else { return rawTemp.path }
            defer { free(resolved) }
            return String(cString: resolved)
        }
        let tempRoot = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        let lmDir = tempRoot.appendingPathComponent("lmstudio", isDirectory: true)
        let ollamaDir = tempRoot.appendingPathComponent("ollama", isDirectory: true)
        try FileManager.default.createDirectory(at: lmDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ollamaDir, withIntermediateDirectories: true)

        let payloadA = Data(repeating: 0x41, count: 16_384)
        let payloadB = Data(repeating: 0x42, count: 16_384) // same exact byte size, different contents
        let uniquePayload = Data(repeating: 0x43, count: 12_288)

        let fileA = lmDir.appendingPathComponent("model-a.gguf")
        let fileB = ollamaDir.appendingPathComponent("sha256-blob")
        let hardLinkToA = lmDir.appendingPathComponent("model-a-hardlink.gguf")
        let uniqueFile = ollamaDir.appendingPathComponent("unique.gguf")

        try payloadA.write(to: fileA)
        try payloadB.write(to: fileB)
        try FileManager.default.linkItem(at: fileA, to: hardLinkToA)
        try uniquePayload.write(to: uniqueFile)

        let targets = [
            ScanTarget(
                id: "lm-studio",
                name: "LM Studio",
                roots: [ScanRoot(url: lmDir, category: .models, role: .localModels)]
            ),
            ScanTarget(
                id: "ollama",
                name: "Ollama",
                roots: [ScanRoot(url: ollamaDir, category: .models, role: .localModels)]
            )
        ]

        let report = StorageScanner().scan(targets, duplicateMinimumBytes: 4_096)
        XCTAssertEqual(report.effectiveDuplicateCandidateGroups.count, 1)
        let group = report.effectiveDuplicateCandidateGroups[0]
        XCTAssertEqual(group.logicalBytes, 16_384)
        XCTAssertTrue(group.isCrossApp)
        XCTAssertEqual(group.files.count, 2)
        XCTAssertEqual(group.verificationMethod, "metadata_exact_size_only")
        XCTAssertEqual(group.freedBytes, 0)
        XCTAssertGreaterThan(report.totalPotentialRedundantAllocatedBytes, 0)
        XCTAssertEqual(report.crossAppDuplicateGroupCount, 1)
        // Hard link was deduplicated by scanner, never flagged as duplicate copy
        XCTAssertEqual(report.totalDeduplicatedHardLinkCount, 1)
    }

    func testHeadlessCLIDuplicatesJSONAnonymizedAndMarkdown() throws {
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--duplicates"]))
        let parsed = try HeadlessCLIOptions.parse(["AIStorageMap", "--demo", "--duplicates", "--json", "--anonymize"])
        XCTAssertTrue(parsed.includeDuplicates)
        XCTAssertTrue(parsed.isAnonymized)

        let result = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--duplicates", "--json", "--anonymize"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertFalse(result.stdout.contains("/Users/"))

        let data = try XCTUnwrap(result.stdout.data(using: .utf8))
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: data)
        XCTAssertEqual(payload.toolVersion, HeadlessReportFormatter.toolVersion)
        let dupes = try XCTUnwrap(payload.duplicateCandidates)
        XCTAssertEqual(dupes.verificationMethod, "metadata_exact_size_only")
        XCTAssertEqual(dupes.freedBytes, 0)
        XCTAssertEqual(dupes.groupCount, 2)
        XCTAssertEqual(dupes.crossAppGroupCount, 2)
        XCTAssertGreaterThan(dupes.potentialRedundantAllocatedBytes, 0)
        XCTAssertTrue(dupes.groups[0].files[0].path.hasPrefix("~/…/dup-"))

        let mdResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--duplicates", "--markdown"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(mdResult.exitCode, 0)
        XCTAssertTrue(mdResult.stdout.contains("## Potential Duplicate Candidates (Read-Only · Exact Size Metadata Only)"))
        XCTAssertTrue(mdResult.stdout.contains("`cross-app`"))
        XCTAssertFalse(mdResult.stdout.contains("/Users/"))

        let textResult = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--duplicates", "--text"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(textResult.exitCode, 0)
        XCTAssertTrue(textResult.stdout.contains("Duplicate Candidates (Metadata-Only, 0 B freed)"))
    }

    func testScanReportCodableBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "apps": [],
          "totalBytes": 0,
          "totalAllocatedBytes": 0,
          "elapsed": 0.1,
          "cancelled": false
        }
        """
        let decoded = try JSONDecoder().decode(ScanReport.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.duplicateCandidateGroups)
        XCTAssertTrue(decoded.effectiveDuplicateCandidateGroups.isEmpty)
        XCTAssertEqual(decoded.totalPotentialRedundantAllocatedBytes, 0)
    }
}
