import Foundation
import StorageCore
import XCTest

final class TreemapLayoutTests: XCTestCase {
    func testSquarifiedLayoutPreservesAreaProportionalityAndBounds() throws {
        // Canonical Bruls, Huizing & van Wijk (2000) weights [6, 6, 4, 3, 2, 2, 1] inside a 6x4 container.
        let weights: [Int64] = [6, 6, 4, 3, 2, 2, 1]
        let items = weights.enumerated().map { index, weight in
            TreemapItem(id: "item-\(index)", title: "Item \(index)", bytes: weight * 1_000_000)
        }
        let bounds = TreemapRect(x: 0, y: 0, width: 600, height: 400)
        let tiles = SquarifiedTreemap.layout(items, in: bounds)

        XCTAssertEqual(tiles.count, weights.count)

        let totalArea = tiles.reduce(0.0) { $0 + $1.rect.area }
        XCTAssertTrue(abs(totalArea - bounds.area) < 1e-4, "Total tile area must match container area")

        let totalShare = tiles.reduce(0.0) { $0 + $1.share }
        XCTAssertTrue(abs(totalShare - 1.0) < 1e-9, "Shares must sum to 1.0")

        for tile in tiles {
            XCTAssertGreaterThan(tile.rect.width, 0)
            XCTAssertGreaterThan(tile.rect.height, 0)
            XCTAssertGreaterThanOrEqual(tile.rect.x, bounds.x - 1e-6)
            XCTAssertGreaterThanOrEqual(tile.rect.y, bounds.y - 1e-6)
            XCTAssertLessThanOrEqual(tile.rect.maxX, bounds.maxX + 1e-6)
            XCTAssertLessThanOrEqual(tile.rect.maxY, bounds.maxY + 1e-6)

            let expectedArea = tile.share * bounds.area
            XCTAssertTrue(abs(tile.rect.area - expectedArea) < 1e-2, "Tile area must be proportional to bytes")
            XCTAssertLessThan(tile.rect.aspectRatio, 4.5, "Squarified layout should avoid thin slivers")
        }

        // Verify zero pairwise overlap.
        for i in 0..<tiles.count {
            for j in (i + 1)..<tiles.count {
                let a = tiles[i].rect
                let b = tiles[j].rect
                let overlapX = min(a.maxX, b.maxX) - max(a.x, b.x)
                let overlapY = min(a.maxY, b.maxY) - max(a.y, b.y)
                XCTAssertTrue(overlapX <= 1e-6 || overlapY <= 1e-6, "Tiles \(a) and \(b) must not overlap")
            }
        }
    }

    func testSquarifiedLayoutHandlesEmptySingleAndZeroByteItems() throws {
        let bounds = TreemapRect(x: 10, y: 20, width: 500, height: 300)
        XCTAssertEqual(SquarifiedTreemap.layout([], in: bounds).count, 0)
        XCTAssertEqual(
            SquarifiedTreemap.layout([TreemapItem(id: "z", title: "Zero", bytes: 0)], in: bounds).count,
            0
        )
        XCTAssertEqual(
            SquarifiedTreemap.layout([TreemapItem(id: "a", title: "A", bytes: 100)], in: TreemapRect(x: 0, y: 0, width: 0, height: 300)).count,
            0
        )

        let mixed = [
            TreemapItem(id: "zero", title: "Zero", bytes: 0),
            TreemapItem(id: "neg", title: "Neg", bytes: -50),
            TreemapItem(id: "only", title: "Only", bytes: 4096)
        ]
        let single = SquarifiedTreemap.layout(mixed, in: bounds)
        XCTAssertEqual(single.count, 1)
        let tile = try XCTUnwrap(single.first)
        XCTAssertEqual(tile.id, "only")
        XCTAssertEqual(tile.rect, bounds)
        XCTAssertTrue(abs(tile.share - 1.0) < 1e-9)
    }

    func testDemoReportAppTreemapAndDrillDownHierarchy() throws {
        let report = DemoStorageReport.make()
        let appItems = SquarifiedTreemap.appItems(from: report)
        XCTAssertGreaterThan(appItems.count, 5)
        XCTAssertTrue(appItems.allSatisfy { $0.bytes > 0 })
        XCTAssertTrue(appItems.first?.isDrillable == true)

        let tiles = SquarifiedTreemap.layout(appItems, in: TreemapRect(x: 0, y: 0, width: 800, height: 240))
        XCTAssertEqual(tiles.count, appItems.count)
        let shareSum = tiles.reduce(0.0) { $0 + $1.share }
        XCTAssertTrue(abs(shareSum - 1.0) < 1e-9)

        let claude = try XCTUnwrap(report.apps.first(where: { $0.id == "claude-desktop" }))
        let drilled = SquarifiedTreemap.drillDownItems(for: claude)
        XCTAssertGreaterThan(drilled.count, 1)
        XCTAssertTrue(drilled.allSatisfy { !$0.isDrillable && $0.appID == "claude-desktop" })
        let drilledSum = drilled.reduce(Int64(0)) { $0 + $1.bytes }
        XCTAssertEqual(drilledSum, claude.allocatedBytes)
    }

    func testCategoryTreemapAggregatesAcrossApps() throws {
        let report = DemoStorageReport.make()
        let categoryItems = SquarifiedTreemap.categoryItems(from: report)
        XCTAssertGreaterThan(categoryItems.count, 2)
        let categorySum = categoryItems.reduce(Int64(0)) { $0 + $1.bytes }
        XCTAssertEqual(categorySum, report.totalAllocatedBytes)
    }

    func testDrillDownFallsBackToCategoriesWhenLocationsAbsent() throws {
        let legacyApp = AppUsage(
            id: "legacy-ai",
            name: "Legacy AI",
            version: "1.0",
            bytes: 3_000_000,
            allocatedBytes: 3_000_000,
            rootPaths: ["/tmp/legacy"],
            categories: [
                CategoryUsage(category: .models, bytes: 2_000_000, allocatedBytes: 2_000_000),
                CategoryUsage(category: .cache, bytes: 1_000_000, allocatedBytes: 1_000_000)
            ],
            issues: [],
            status: .complete,
            scannedRootCount: 1,
            hasSharedStorage: false,
            skippedSymbolicLinkCount: 0,
            locations: nil
        )
        let drilled = SquarifiedTreemap.drillDownItems(for: legacyApp)
        XCTAssertEqual(drilled.count, 2)
        XCTAssertEqual(drilled.first?.category, .models)
        XCTAssertEqual(drilled.first?.bytes, 2_000_000)
        XCTAssertEqual(drilled.last?.category, .cache)
    }
}
