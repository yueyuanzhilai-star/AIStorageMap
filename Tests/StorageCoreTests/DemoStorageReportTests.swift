@testable import StorageCore
import XCTest

final class DemoStorageReportTests: XCTestCase {
    func testDemoReportStructureAndSanitizedHomeInvariants() throws {
        let report = DemoStorageReport.make()
        let realHome = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path

        XCTAssertEqual(report.apps.count, 10)
        XCTAssertFalse(report.cancelled)
        XCTAssertGreaterThan(report.totalAllocatedBytes, 60 * 1_073_741_824)
        XCTAssertEqual(report.totalBytes, report.apps.reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(report.totalAllocatedBytes, report.apps.reduce(0) { $0 + $1.allocatedBytes })

        for app in report.apps {
            XCTAssertEqual(app.status, .complete)
            XCTAssertTrue(app.issues.isEmpty)
            let locations = try XCTUnwrap(app.locations)
            XCTAssertFalse(locations.isEmpty)
            XCTAssertEqual(app.bytes, locations.reduce(0) { $0 + $1.bytes })
            XCTAssertEqual(app.allocatedBytes, locations.reduce(0) { $0 + $1.allocatedBytes })
            XCTAssertEqual(app.bytes, app.categories.reduce(0) { $0 + $1.bytes })
            XCTAssertEqual(app.allocatedBytes, app.categories.reduce(0) { $0 + $1.allocatedBytes })

            for location in locations {
                XCTAssertTrue(location.path.hasPrefix(DemoStorageReport.demoHomePath + "/"))
                if realHome != DemoStorageReport.demoHomePath {
                    XCTAssertFalse(location.path.hasPrefix(realHome + "/"))
                }
                let abbreviated = DemoStorageReport.abbreviatePath(location.path)
                XCTAssertTrue(abbreviated.hasPrefix("~/"))
                XCTAssertFalse(abbreviated.contains(DemoStorageReport.demoHomePath))
            }
        }

        XCTAssertEqual(DemoStorageReport.abbreviatePath(DemoStorageReport.demoHomePath), "~")
        XCTAssertEqual(DemoStorageReport.abbreviatePath("/Volumes/ExternalArchive/AI"), "/Volumes/ExternalArchive/AI")
    }

    func testDemoReportExposesVerifiedCleanupCandidatesAndThreeReviewGroups() throws {
        let report = DemoStorageReport.make()
        let appsByID = Dictionary(uniqueKeysWithValues: report.apps.map { ($0.id, $0) })

        let claude = try XCTUnwrap(appsByID["claude-desktop"])
        XCTAssertEqual(
            Set(LiveCleanup.availableTargets(for: claude)),
            [.javaScript, .graphicsShaders, .claudeGraphiteRendering]
        )

        let codex = try XCTUnwrap(appsByID["openai-codex"])
        XCTAssertEqual(
            Set(LiveCleanup.availableTargets(for: codex)),
            [.codexGraphicsShaders, .codexGraphiteRendering, .codexWebGPU]
        )

        let cursor = try XCTUnwrap(appsByID["cursor"])
        XCTAssertEqual(
            Set(LiveCleanup.availableTargets(for: cursor)),
            [.cursorJavaScript, .cursorGraphicsShaders]
        )

        let antigravityIDE = try XCTUnwrap(appsByID["antigravity-ide"])
        XCTAssertEqual(
            Set(LiveCleanup.availableTargets(for: antigravityIDE)),
            [.antigravityIDEJavaScript, .antigravityIDEShaders]
        )

        for readOnlyID in ["ollama", "huggingface-cache", "lm-studio", "trae", "cline", "gemini-cli"] {
            let app = try XCTUnwrap(appsByID[readOnlyID])
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }

        let allGroups = Set(report.apps.flatMap { StorageReview.items(for: $0).map(\.group) })
        XCTAssertEqual(allGroups, [.candidate, .keep, .verify])
    }

    func testDisplayNameCoversAllExpandedMainstreamAITools() {
        let expectedIds = [
            "trae",
            "zed",
            "continue-dev",
            "cline",
            "roo-code",
            "huggingface-cache"
        ]
        for id in expectedIds {
            let display = AppDiscovery.displayName(for: id)
            XCTAssertFalse(display.isEmpty)
            XCTAssertNotEqual(display, id)
        }
    }
}
