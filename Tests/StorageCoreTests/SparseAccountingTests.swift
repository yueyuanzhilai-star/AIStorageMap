import Darwin
import Foundation
import StorageCore
import XCTest

final class SparseAccountingTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        // Foundation keeps /var as a display path even though it is a symlink.
        let resolvedPath = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolvedPath) }
        let base = URL(fileURLWithPath: String(cString: resolvedPath), isDirectory: true)
            .appendingPathComponent("ai-storage-map-sparse-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testSparseFileMeasuresUnallocatedSavingsAccurately() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // Create a 16 MiB POSIX sparse file (1 byte written, then truncated to 16 MiB).
        let sparseURL = root.appendingPathComponent("vm-rootfs.img")
        try Data(repeating: 0x42, count: 1).write(to: sparseURL)
        let logicalSize = 16 * 1024 * 1024
        let handle = try FileHandle(forWritingTo: sparseURL)
        try handle.truncate(atOffset: UInt64(logicalSize))
        try handle.close()

        let resourceValues = try sparseURL.resourceValues(forKeys: [.fileAllocatedSizeKey])
        let allocated = try XCTUnwrap(resourceValues.fileAllocatedSize)
        try XCTSkipIf(allocated >= logicalSize, "Fixture volume did not allocate this file sparsely.")

        let target = ScanTarget(
            id: "sparse-vm-test",
            name: "Sparse VM Test",
            roots: [ScanRoot(url: root, category: .environment, role: .runtime)]
        )
        let report = StorageScanner().scan([target])

        XCTAssertEqual(report.apps.count, 1)
        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, Int64(logicalSize))
        XCTAssertLessThan(app.allocatedBytes, app.bytes)
        XCTAssertGreaterThan(app.sparseSavingsBytes, 8 * 1024 * 1024)
        XCTAssertTrue(app.hasSignificantSparseSavings)
        XCTAssertLessThan(app.allocatedRatio, 0.25)
        XCTAssertEqual(report.totalSparseSavingsBytes, app.sparseSavingsBytes)
        XCTAssertTrue(report.hasSignificantSparseSavings)

        let location = try XCTUnwrap(app.locations?.first)
        XCTAssertEqual(location.sparseSavingsBytes, app.sparseSavingsBytes)
        XCTAssertTrue(location.hasSignificantSparseSavings)
    }

    func testHardLinkDeduplicationTracksCountAndAvoidsDoubleCounting() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let originalURL = root.appendingPathComponent("blob-original.bin")
        let linkURL = root.appendingPathComponent("blob-hardlink.bin")
        let payload = Data(repeating: 0xAB, count: 256 * 1024)
        try payload.write(to: originalURL)
        XCTAssertEqual(Darwin.link(originalURL.path, linkURL.path), 0)

        let target = ScanTarget(
            id: "hardlink-test",
            name: "Hard-Link Test",
            roots: [ScanRoot(url: root, category: .models, role: .localModels)]
        )
        let report = StorageScanner().scan([target])

        let app = try XCTUnwrap(report.apps.first)
        XCTAssertEqual(app.bytes, Int64(payload.count), "Hard-linked file must only be counted once")
        XCTAssertEqual(app.effectiveDeduplicatedHardLinkCount, 1)
        XCTAssertGreaterThanOrEqual(app.effectiveDeduplicatedHardLinkBytes, Int64(payload.count))
        XCTAssertEqual(report.totalDeduplicatedHardLinkCount, 1)
        XCTAssertEqual(report.totalDeduplicatedHardLinkBytes, app.effectiveDeduplicatedHardLinkBytes)

        let location = try XCTUnwrap(app.locations?.first)
        XCTAssertEqual(location.effectiveDeduplicatedHardLinkCount, 1)
        XCTAssertGreaterThanOrEqual(location.effectiveDeduplicatedHardLinkBytes, Int64(payload.count))
    }

    func testDemoReportSparseSavingsAndHeadlessParity() throws {
        let report = DemoStorageReport.make()
        let claude = try XCTUnwrap(report.apps.first(where: { $0.id == "claude-desktop" }))

        XCTAssertTrue(claude.hasSignificantSparseSavings)
        XCTAssertGreaterThan(claude.sparseSavingsBytes, 5_000_000_000)
        XCTAssertTrue(report.hasSignificantSparseSavings)
        XCTAssertGreaterThan(report.totalSparseSavingsBytes, 5_000_000_000)

        let options = HeadlessCLIOptions(format: .json, isDemo: true, isAnonymized: false, topLimit: 10)
        let payload = HeadlessReportFormatter.buildPayload(from: report, options: options)
        XCTAssertEqual(payload.toolVersion, HeadlessReportFormatter.toolVersion)
        XCTAssertEqual(payload.summary.sparseSavingsBytes, report.totalSparseSavingsBytes)
        XCTAssertEqual(payload.summary.deduplicatedHardLinkCount, report.totalDeduplicatedHardLinkCount)
        XCTAssertEqual(payload.summary.deduplicatedHardLinkBytes, report.totalDeduplicatedHardLinkBytes)
        XCTAssertEqual(payload.summary.freedBytes, 0)

        let mdOptions = HeadlessCLIOptions(format: .markdown, isDemo: true, isAnonymized: false, topLimit: 10)
        let markdown = try HeadlessReportFormatter.format(report, options: mdOptions)
        XCTAssertTrue(markdown.contains("Hard-Links Deduplicated"))
        XCTAssertTrue(markdown.contains("Sparse / Compression Delta"))
    }

    func testLegacyReportCodableCompatibilityWithoutHardLinkFields() throws {
        let legacyJSON = """
        {
          "apps": [
            {
              "id": "legacy-app",
              "name": "Legacy App",
              "bytes": 10485760,
              "allocatedBytes": 2097152,
              "rootPaths": ["/tmp/legacy"],
              "categories": [{"category": "cache", "bytes": 10485760, "allocatedBytes": 2097152}],
              "issues": [],
              "status": "complete",
              "scannedRootCount": 1,
              "hasSharedStorage": false,
              "skippedSymbolicLinkCount": 0
            }
          ],
          "totalBytes": 10485760,
          "totalAllocatedBytes": 2097152,
          "elapsed": 0.1,
          "cancelled": false
        }
        """
        let decoded = try JSONDecoder().decode(ScanReport.self, from: Data(legacyJSON.utf8))
        let app = try XCTUnwrap(decoded.apps.first)
        XCTAssertNil(app.deduplicatedHardLinkCount)
        XCTAssertNil(app.deduplicatedHardLinkBytes)
        XCTAssertEqual(app.effectiveDeduplicatedHardLinkCount, 0)
        XCTAssertEqual(app.effectiveDeduplicatedHardLinkBytes, 0)
        XCTAssertEqual(app.sparseSavingsBytes, 8_388_608)
        XCTAssertTrue(app.hasSignificantSparseSavings)
        XCTAssertEqual(decoded.totalDeduplicatedHardLinkCount, 0)
    }
}
