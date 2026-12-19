import Darwin
import Foundation
import StorageCore
import XCTest

final class LargestFilesTests: XCTestCase {
    private static func canonicalTemporaryDirectory() -> URL {
        let raw = FileManager.default.temporaryDirectory.path
        if let resolved = realpath(raw, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
    }

    func testCollectorKeepsBoundedTopKInDescendingOrderAndIgnoresSmallFiles() {
        var collector = LargestFilesCollector(limit: 3, minimumBytes: 1_048_576)
        collector.consider(LargestFileEntry(path: "/tmp/tiny.log", appID: "a", appName: "A", category: .logs, allocatedBytes: 512_000, logicalBytes: 512_000))
        collector.consider(LargestFileEntry(path: "/tmp/b.bin", appID: "a", appName: "A", category: .models, allocatedBytes: 2_000_000, logicalBytes: 2_000_000))
        collector.consider(LargestFileEntry(path: "/tmp/d.bin", appID: "a", appName: "A", category: .models, allocatedBytes: 8_000_000, logicalBytes: 8_000_000))
        collector.consider(LargestFileEntry(path: "/tmp/a.bin", appID: "a", appName: "A", category: .models, allocatedBytes: 4_000_000, logicalBytes: 4_000_000))
        collector.consider(LargestFileEntry(path: "/tmp/c.bin", appID: "a", appName: "A", category: .models, allocatedBytes: 6_000_000, logicalBytes: 6_000_000))

        let entries = collector.sortedEntries
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map(\.fileName), ["d.bin", "c.bin", "a.bin"])
        XCTAssertEqual(entries.map(\.allocatedBytes), [8_000_000, 6_000_000, 4_000_000])
    }

    func testScannerCollectsLargestFilesInSinglePassWithoutExtraSyscalls() throws {
        let tempDir = Self.canonicalTemporaryDirectory()
            .appendingPathComponent("largest-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let largeURL = tempDir.appendingPathComponent("weights.gguf")
        let mediumURL = tempDir.appendingPathComponent("cache.bin")
        let tinyURL = tempDir.appendingPathComponent("small.txt")
        try Data(repeating: 0x41, count: 3 * 1_048_576).write(to: largeURL)
        try Data(repeating: 0x42, count: 1_500_000).write(to: mediumURL)
        try Data(repeating: 0x43, count: 4096).write(to: tinyURL)

        let target = ScanTarget(
            id: "test-tool",
            name: "Test Tool",
            roots: [ScanRoot(url: tempDir, category: .models, role: .localModels)]
        )
        let report = StorageScanner().scan([target])
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.effectiveLargestFiles.count, 2)
        XCTAssertEqual(app.effectiveLargestFiles.first?.fileName, "weights.gguf")
        XCTAssertEqual(app.effectiveLargestFiles.last?.fileName, "cache.bin")
        XCTAssertEqual(report.topLargestFiles(limit: 5).count, 2)
    }

    func testHeadlessCLILargestFilesAndAnonymizeMaskPathsAndKeepFreedBytesZero() throws {
        let result = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--largest-files", "--json", "--anonymize"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(result.exitCode, 0)
        let data = try XCTUnwrap(result.stdout.data(using: .utf8))
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: data)
        XCTAssertEqual(payload.toolVersion, HeadlessReportFormatter.toolVersion)
        XCTAssertEqual(payload.summary.freedBytes, 0)

        let files = try XCTUnwrap(payload.largestFiles)
        XCTAssertEqual(files.count, 10)
        XCTAssertTrue(files.first!.allocatedBytes >= files.last!.allocatedBytes)
        XCTAssertTrue(files.allSatisfy { $0.abbreviatedPath.hasPrefix("~/…/file-") })
        XCTAssertTrue(files.allSatisfy { $0.fileName.hasPrefix("file-") })
        XCTAssertFalse(result.stdout.contains("/Users/"))
        XCTAssertFalse(result.stdout.contains("rootfs.img"))
    }

    func testHeadlessCLILargestFilesMarkdownIncludesTableAndSparseRow() {
        let result = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--largest-files", "--markdown"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.stdout.contains("## Largest Individual Files (Read-Only · Top 10)"))
        XCTAssertTrue(result.stdout.contains("rootfs.img"))
        XCTAssertTrue(result.stdout.contains("0 B (read-only scan)"))
    }
}
