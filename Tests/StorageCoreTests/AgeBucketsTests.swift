import Darwin
import Foundation
import StorageCore
import XCTest

final class AgeBucketsTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let resolvedPath = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(resolvedPath) }
        let base = URL(fileURLWithPath: String(cString: resolvedPath), isDirectory: true)
            .appendingPathComponent("ai-storage-map-age-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testClassifyBoundariesAndArithmetic() {
        let now: Int64 = 1_800_000_000
        XCTAssertEqual(StorageAgeBreakdown.classify(mtimeSeconds: now, nowSeconds: now), .recent)
        XCTAssertEqual(StorageAgeBreakdown.classify(mtimeSeconds: now + 3600, nowSeconds: now), .recent)
        XCTAssertEqual(
            StorageAgeBreakdown.classify(mtimeSeconds: now - (StorageAgeBreakdown.sevenDaysSeconds - 1), nowSeconds: now),
            .recent
        )
        XCTAssertEqual(
            StorageAgeBreakdown.classify(mtimeSeconds: now - StorageAgeBreakdown.sevenDaysSeconds, nowSeconds: now),
            .warm
        )
        XCTAssertEqual(
            StorageAgeBreakdown.classify(mtimeSeconds: now - StorageAgeBreakdown.thirtyDaysSeconds, nowSeconds: now),
            .cool
        )
        XCTAssertEqual(
            StorageAgeBreakdown.classify(mtimeSeconds: now - StorageAgeBreakdown.ninetyDaysSeconds, nowSeconds: now),
            .cold
        )

        var breakdown = StorageAgeBreakdown.empty
        breakdown = breakdown.adding(100, bucket: .recent)
        breakdown = breakdown.adding(200, bucket: .warm)
        breakdown = breakdown.adding(300, bucket: .cool)
        breakdown = breakdown.adding(400, bucket: .cold)
        XCTAssertEqual(breakdown.totalBytes, 1000)
        XCTAssertEqual(breakdown.staleBytes, 700)
        XCTAssertEqual(breakdown.staleSharePercent, 70.0)
        XCTAssertFalse(breakdown.isEmpty)
    }

    func testScannerBucketsRealFilesystemMtimes() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Int(Date().timeIntervalSince1970)
        let files: [(String, Int)] = [
            ("recent.bin", now - 2 * 86_400),
            ("warm.bin", now - 15 * 86_400),
            ("cool.bin", now - 45 * 86_400),
            ("cold.bin", now - 120 * 86_400)
        ]

        let payload = Data(repeating: 0x5A, count: 65_536)
        for (name, mtime) in files {
            let fileURL = root.appendingPathComponent(name)
            try payload.write(to: fileURL)
            var times = [timeval(tv_sec: mtime, tv_usec: 0), timeval(tv_sec: mtime, tv_usec: 0)]
            XCTAssertEqual(utimes(fileURL.path, &times), 0)
        }

        let target = ScanTarget(
            id: "age-test-app",
            name: "Age Test App",
            roots: [ScanRoot(url: root, category: .models, role: .localModels)]
        )
        let report = StorageScanner().scan([target])
        XCTAssertEqual(report.apps.count, 1)

        let breakdown = report.totalAgeBreakdown
        XCTAssertGreaterThan(breakdown.recentBytes, 0)
        XCTAssertGreaterThan(breakdown.warmBytes, 0)
        XCTAssertGreaterThan(breakdown.coolBytes, 0)
        XCTAssertGreaterThan(breakdown.coldBytes, 0)
        XCTAssertEqual(breakdown.totalBytes, report.totalAllocatedBytes)
        XCTAssertEqual(report.totalStaleAllocatedBytes, breakdown.coolBytes + breakdown.coldBytes)
    }

    func testLegacyCodableReportsDecodeWithoutAgeBreakdown() throws {
        let legacyJSON = """
        {
          "apps": [
            {
              "allocatedBytes": 4096,
              "bytes": 4096,
              "categories": [{"allocatedBytes": 4096, "bytes": 4096, "category": "cache"}],
              "hasSharedStorage": false,
              "id": "legacy-app",
              "issues": [],
              "name": "Legacy App",
              "rootPaths": ["~/Library/Caches/Legacy"],
              "scannedRootCount": 1,
              "skippedSymbolicLinkCount": 0,
              "status": "complete"
            }
          ],
          "cancelled": false,
          "elapsed": 0.1,
          "totalAllocatedBytes": 4096,
          "totalBytes": 4096
        }
        """
        let report = try JSONDecoder().decode(ScanReport.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(report.apps.count, 1)
        XCTAssertTrue(report.totalAgeBreakdown.isEmpty)
        XCTAssertEqual(report.totalStaleAllocatedBytes, 0)
    }

    func testDemoReportAgeTotalsMatchAllocatedBytes() {
        let report = DemoStorageReport.make()
        XCTAssertFalse(report.totalAgeBreakdown.isEmpty)
        XCTAssertEqual(report.totalAgeBreakdown.totalBytes, report.totalAllocatedBytes)
        XCTAssertGreaterThan(report.totalStaleAllocatedBytes, 0)
        for app in report.apps {
            XCTAssertEqual(app.effectiveAgeBreakdown.totalBytes, app.allocatedBytes, "Mismatch for \(app.id)")
        }
    }

    func testHeadlessCLIDemoOutputsAgeStratificationWithZeroFreedBytes() throws {
        let jsonRes = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--json"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(jsonRes.exitCode, 0)
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: Data(jsonRes.stdout.utf8))
        XCTAssertEqual(payload.toolVersion, "0.38.0")
        XCTAssertEqual(payload.summary.freedBytes, 0)
        XCTAssertGreaterThan(payload.summary.staleAllocatedBytes, 0)
        XCTAssertEqual(payload.summary.ageBreakdown?.totalBytes, payload.summary.totalAllocatedBytes)
        XCTAssertEqual(payload.summary.ageBreakdown?.staleBytes, payload.summary.staleAllocatedBytes)

        let mdRes = HeadlessReportFormatter.execute(
            arguments: ["AIStorageMap", "--demo", "--markdown"],
            executableName: "AIStorageMap"
        )
        XCTAssertEqual(mdRes.exitCode, 0)
        XCTAssertTrue(mdRes.stdout.contains("## Data Age Stratification (Read-Only · mtime)"))
        XCTAssertTrue(mdRes.stdout.contains("Stale Data (>= 30d, Read-Only)"))
        XCTAssertTrue(mdRes.stdout.contains("Recent (< 7d)"))
        XCTAssertTrue(mdRes.stdout.contains("Cold (> 90d)"))
    }
}
