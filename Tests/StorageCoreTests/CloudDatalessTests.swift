import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class CloudDatalessTests: XCTestCase {
    func testSFDatalessBitmaskClassification() {
        XCTAssertTrue(StorageScanner.isCloudOnlyDataless(flags: UInt32(SF_DATALESS)))
        XCTAssertTrue(StorageScanner.isCloudOnlyDataless(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
        XCTAssertFalse(StorageScanner.isCloudOnlyDataless(flags: 0))
        XCTAssertFalse(StorageScanner.isCloudOnlyDataless(flags: UInt32(UF_HIDDEN) | UInt32(UF_COMPRESSED)))
    }

    func testCloudOnlyDoesNotInflateSparseOrLocalTotals() {
        let loc = LocationUsage(
            path: "/Users/demo/Documents/ComfyUI/models",
            category: .models,
            role: .localModels,
            bytes: 4_194_304,
            allocatedBytes: 4_194_304,
            status: .complete,
            issues: [],
            hasCountedElsewhere: false,
            cloudOnlyFileCount: 3,
            cloudOnlyLogicalBytes: 12_884_901_888
        )
        XCTAssertEqual(loc.effectiveCloudOnlyFileCount, 3)
        XCTAssertEqual(loc.effectiveCloudOnlyLogicalBytes, 12_884_901_888)
        XCTAssertEqual(loc.sparseSavingsBytes, 0)
        XCTAssertFalse(loc.hasSignificantSparseSavings)

        let app = AppUsage(
            id: "comfyui",
            name: "ComfyUI",
            version: nil,
            bytes: 4_194_304,
            allocatedBytes: 4_194_304,
            rootPaths: [loc.path],
            categories: [CategoryUsage(category: .models, bytes: 4_194_304, allocatedBytes: 4_194_304)],
            issues: [],
            status: .complete,
            scannedRootCount: 1,
            hasSharedStorage: false,
            skippedSymbolicLinkCount: 0,
            locations: [loc],
            cloudOnlyFileCount: 3,
            cloudOnlyLogicalBytes: 12_884_901_888
        )
        let report = ScanReport(
            apps: [app],
            totalBytes: app.bytes,
            totalAllocatedBytes: app.allocatedBytes,
            elapsed: 0.05,
            cancelled: false
        )
        XCTAssertEqual(report.totalCloudOnlyFileCount, 3)
        XCTAssertEqual(report.totalCloudOnlyLogicalBytes, 12_884_901_888)
        XCTAssertEqual(report.totalSparseSavingsBytes, 0)
    }

    func testCodableBackwardCompatibility() throws {
        let legacyAppJSON = """
        {
          "id": "legacy-tool",
          "name": "Legacy Tool",
          "bytes": 1024,
          "allocatedBytes": 1024,
          "rootPaths": ["/Users/demo/.legacy"],
          "categories": [{"category": "cache", "bytes": 1024, "allocatedBytes": 1024}],
          "issues": [],
          "status": "complete",
          "scannedRootCount": 1,
          "hasSharedStorage": false,
          "skippedSymbolicLinkCount": 0
        }
        """
        let decoded = try JSONDecoder().decode(AppUsage.self, from: Data(legacyAppJSON.utf8))
        XCTAssertNil(decoded.cloudOnlyFileCount)
        XCTAssertEqual(decoded.effectiveCloudOnlyFileCount, 0)
        XCTAssertEqual(decoded.effectiveCloudOnlyLogicalBytes, 0)
    }

    func testHeadlessDiagnosticsCloudOnlyReporting() throws {
        let app = AppUsage(
            id: "comfyui",
            name: "ComfyUI",
            version: nil,
            bytes: 1_048_576,
            allocatedBytes: 1_048_576,
            rootPaths: ["/Users/demo/Documents/ComfyUI/models"],
            categories: [CategoryUsage(category: .models, bytes: 1_048_576, allocatedBytes: 1_048_576)],
            issues: [],
            status: .complete,
            scannedRootCount: 1,
            hasSharedStorage: false,
            skippedSymbolicLinkCount: 0,
            locations: nil,
            cloudOnlyFileCount: 2,
            cloudOnlyLogicalBytes: 8_589_934_592
        )
        let report = ScanReport(
            apps: [app],
            totalBytes: app.bytes,
            totalAllocatedBytes: app.allocatedBytes,
            elapsed: 0.12,
            cancelled: false
        )

        let jsonOptions = HeadlessCLIOptions(format: .json)
        let payload = HeadlessReportFormatter.buildPayload(from: report, options: jsonOptions)
        XCTAssertEqual(payload.toolVersion, HeadlessReportFormatter.toolVersion)
        XCTAssertEqual(payload.summary.freedBytes, 0)
        XCTAssertEqual(payload.summary.cloudOnlyFileCount, 2)
        XCTAssertEqual(payload.summary.cloudOnlyLogicalBytes, 8_589_934_592)
        XCTAssertEqual(payload.apps.first?.cloudOnlyFileCount, 2)
        XCTAssertEqual(payload.apps.first?.cloudOnlyLogicalBytes, 8_589_934_592)

        let mdOutput = try HeadlessReportFormatter.format(report, options: HeadlessCLIOptions(format: .markdown))
        XCTAssertTrue(mdOutput.contains("Cloud-Only / Dataless Skipped (0 B Local)"))
        XCTAssertTrue(mdOutput.contains("2 files (8.00 GiB in cloud)"))

        let textOutput = try HeadlessReportFormatter.format(report, options: HeadlessCLIOptions(format: .text))
        XCTAssertTrue(textOutput.contains("Cloud-Only / Dataless Skipped (0 B local, zero downloads)"))
    }

    func testLocalScanRegularFileNotMarkedCloudOnly() throws {
        let baseTemp = FileManager.default.isWritableFile(atPath: "/private/tmp")
            ? URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            : FileManager.default.temporaryDirectory
        let rawTempDir = baseTemp.appendingPathComponent("asm-r25-cloud-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: rawTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rawTempDir) }

        guard let resolvedCStr = realpath(rawTempDir.path, nil) else {
            XCTFail("Could not resolve realpath for temp directory")
            return
        }
        defer { free(resolvedCStr) }
        let tempDir = URL(fileURLWithPath: String(cString: resolvedCStr), isDirectory: true)

        let sampleFile = tempDir.appendingPathComponent("local-weights.bin")
        try Data(repeating: 0x42, count: 8192).write(to: sampleFile)

        let target = ScanTarget(
            id: "test-local",
            name: "Test Local",
            roots: [ScanRoot(url: tempDir, category: .models, role: .localModels)]
        )
        let report = StorageScanner().scan([target])
        XCTAssertEqual(report.totalCloudOnlyFileCount, 0)
        XCTAssertEqual(report.totalCloudOnlyLogicalBytes, 0)
        XCTAssertEqual(report.totalBytes, 8192)
        XCTAssertGreaterThan(report.totalAllocatedBytes, 0)
    }
}
