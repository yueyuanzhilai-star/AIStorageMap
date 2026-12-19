import Foundation
@testable import StorageCore
import XCTest

final class HeadlessDiagnosticsTests: XCTestCase {
    func testShouldRunHeadlessKeepsBareDemoInDesktopMode() {
        XCTAssertFalse(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap"]))
        XCTAssertFalse(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--demo"]))
        XCTAssertFalse(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "-psn_0_12345"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--json"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--demo", "--markdown"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--format=json"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--help"]))
        XCTAssertTrue(HeadlessCLIOptions.shouldRunHeadless(arguments: ["AIStorageMap", "--version"]))
    }

    func testParseCLIOptionsSupportsFlagsAndRejectsMalformedArguments() throws {
        let parsed = try HeadlessCLIOptions.parse([
            "storage-map-check", "--demo", "--format=markdown",
            "--app", "ollama,Claude-Desktop", "--app=cursor",
            "--top=3", "--include-paths"
        ])
        XCTAssertEqual(parsed.format, .markdown)
        XCTAssertTrue(parsed.isDemo)
        XCTAssertFalse(parsed.isAnonymized)
        XCTAssertTrue(parsed.includePaths)
        XCTAssertEqual(parsed.appFilter, ["ollama", "claude-desktop", "cursor"])
        XCTAssertEqual(parsed.topLimit, 3)

        let anonymized = try HeadlessCLIOptions.parse([
            "storage-map-check", "--json", "--include-paths", "--anonymize"
        ])
        XCTAssertTrue(anonymized.isAnonymized)
        XCTAssertFalse(anonymized.includePaths, "Anonymized mode must never emit paths")

        XCTAssertThrowsError(try HeadlessCLIOptions.parse(["storage-map-check", "--bogus"])) { error in
            XCTAssertEqual(error as? HeadlessCLIError, .unknownOption("--bogus"))
        }
        XCTAssertThrowsError(try HeadlessCLIOptions.parse(["storage-map-check", "--format", "xml"])) { error in
            XCTAssertEqual(error as? HeadlessCLIError, .invalidFormat("xml"))
        }
        XCTAssertThrowsError(try HeadlessCLIOptions.parse(["storage-map-check", "--top", "0"])) { error in
            XCTAssertEqual(error as? HeadlessCLIError, .invalidTopLimit("0"))
        }
    }

    func testDemoJSONPayloadEnforcesHonestSpaceAccountingAndSparseDelta() throws {
        let result = HeadlessReportFormatter.execute(
            arguments: ["storage-map-check", "--demo", "--json", "--include-paths"],
            executableName: "storage-map-check",
            scanLive: {
                XCTFail("Demo mode must never invoke a live disk scan")
                return DemoStorageReport.make()
            }
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stderr, "")

        let data = try XCTUnwrap(result.stdout.data(using: .utf8))
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: data)
        XCTAssertEqual(payload.schemaVersion, "1.0")
        XCTAssertEqual(payload.mode, "read-only")
        XCTAssertTrue(payload.isDemo)
        XCTAssertFalse(payload.isAnonymized)
        XCTAssertEqual(payload.summary.freedBytes, 0)
        XCTAssertEqual(payload.summary.scannedAppCount, 10)
        XCTAssertGreaterThan(payload.summary.protectedAllocatedBytes, 0)
        XCTAssertGreaterThan(payload.summary.sparseSavingsBytes, 6_000_000_000)

        let tierSum = payload.summary.protectedAllocatedBytes
            + payload.summary.needsVerificationAllocatedBytes
            + payload.summary.previewableEstimateAllocatedBytes
        XCTAssertEqual(tierSum, payload.summary.totalAllocatedBytes)

        let claude = try XCTUnwrap(payload.apps.first { $0.id == "claude-desktop" })
        XCTAssertGreaterThan(claude.sparseSavingsBytes, 6_000_000_000)
        let paths = try XCTUnwrap(claude.locations).map(\.abbreviatedPath)
        XCTAssertFalse(paths.isEmpty)
        XCTAssertTrue(paths.allSatisfy { $0.hasPrefix("~/") })
    }

    func testAnonymizedJSONAndMarkdownOmitIdentifiersVersionsAndPaths() throws {
        let report = DemoStorageReport.make()
        let jsonText = try HeadlessReportFormatter.format(
            report,
            options: HeadlessCLIOptions(format: .json, isDemo: true, isAnonymized: true, includePaths: true)
        )
        XCTAssertFalse(jsonText.contains("Ollama"))
        XCTAssertFalse(jsonText.contains("Claude"))
        XCTAssertFalse(jsonText.contains("4.23118.0"))
        XCTAssertFalse(jsonText.contains(".ollama"))
        let decoded = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: Data(jsonText.utf8))
        XCTAssertEqual(decoded.apps.first?.id, "app-1")
        XCTAssertEqual(decoded.apps.first?.name, "App 1")
        XCTAssertNil(decoded.apps.first?.version)
        XCTAssertNil(decoded.apps.first?.locations)
        XCTAssertTrue(decoded.apps.allSatisfy { $0.verifiedCleanupTargets.isEmpty })

        let mdText = try HeadlessReportFormatter.format(
            report,
            options: HeadlessCLIOptions(format: .markdown, isDemo: true, isAnonymized: true, includePaths: true)
        )
        XCTAssertTrue(mdText.contains("# AI Storage Map Report (Read-Only · Demo Dataset · Anonymized)"))
        XCTAssertTrue(mdText.contains("| Freed Disk Space | 0 B (read-only scan) |"))
        XCTAssertTrue(mdText.contains("| App 1 | — |"))
        XCTAssertFalse(mdText.contains("Ollama"))
        XCTAssertFalse(mdText.contains("## Scoped Locations"))
    }

    func testIncludePathsSanitizesArbitraryUserDirectoryPrefixes() throws {
        let customRoot = "/" + ["Users", "synthetic_" + "acct", ".ollama", "models"].joined(separator: "/")
        let location = LocationUsage(
            path: customRoot,
            category: .models,
            role: .localModels,
            bytes: 4096,
            allocatedBytes: 4096,
            status: .complete,
            issues: [],
            hasCountedElsewhere: false
        )
        let app = AppUsage(
            id: "ollama",
            name: "Ollama",
            version: "0.40.19",
            bytes: 4096,
            allocatedBytes: 4096,
            rootPaths: [customRoot],
            categories: [CategoryUsage(category: .models, bytes: 4096, allocatedBytes: 4096)],
            issues: [],
            status: .complete,
            scannedRootCount: 1,
            hasSharedStorage: false,
            skippedSymbolicLinkCount: 0,
            locations: [location],
            desktopInstallation: .installed
        )
        let report = ScanReport(apps: [app], totalBytes: 4096, totalAllocatedBytes: 4096, elapsed: 0.01, cancelled: false)
        let payload = HeadlessReportFormatter.buildPayload(
            from: report,
            options: HeadlessCLIOptions(format: .json, includePaths: true)
        )
        let renderedPath = try XCTUnwrap(payload.apps.first?.locations?.first?.abbreviatedPath)
        XCTAssertEqual(renderedPath, "~/.ollama/models")
        XCTAssertFalse(renderedPath.contains("synthetic_acct"))
    }

    func testAppFilterAndTopLimitRecomputeScopedSummaryTotals() {
        let report = DemoStorageReport.make()
        let payload = HeadlessReportFormatter.buildPayload(
            from: report,
            options: HeadlessCLIOptions(format: .json, isDemo: true, appFilter: ["ollama", "cursor", "gemini-cli"], topLimit: 2)
        )
        XCTAssertEqual(payload.apps.map(\.id), ["ollama", "cursor"])
        XCTAssertEqual(
            payload.summary.totalAllocatedBytes,
            payload.apps.reduce(0) { $0 + $1.allocatedBytes }
        )
    }

    func testHelpAndVersionCommandsExitCleanly() {
        let help = HeadlessReportFormatter.execute(arguments: ["storage-map-check", "--help"], executableName: "storage-map-check")
        XCTAssertEqual(help.exitCode, 0)
        XCTAssertTrue(help.stdout.contains("--json"))
        XCTAssertTrue(help.stdout.contains("--markdown"))

        let version = HeadlessReportFormatter.execute(arguments: ["storage-map-check", "--version"], executableName: "storage-map-check")
        XCTAssertEqual(version.exitCode, 0)
        XCTAssertEqual(version.stdout, "AI Storage Map \(HeadlessReportFormatter.toolVersion)\n")

        let invalid = HeadlessReportFormatter.execute(arguments: ["storage-map-check", "--unknown"], executableName: "storage-map-check")
        XCTAssertEqual(invalid.exitCode, 2)
        XCTAssertTrue(invalid.stderr.contains("Unknown option '--unknown'"))
    }
}
