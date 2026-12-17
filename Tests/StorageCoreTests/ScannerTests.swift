import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class ScannerTests: XCTestCase {
    func testCountsNestedCategoriesAndSharedFilesOnceWithoutChangingThem() throws {
        try withFixture { fixture in
            let first = try directory("First", in: fixture)
            let cache = try directory("Cache", in: first)
            let second = try directory("Second", in: fixture)
            let appData = try file("data", bytes: 13, in: first)
            let cacheFile = try file("chunk", bytes: 37, in: cache)
            let sharedFile = second.appendingPathComponent("shared")
            try FileManager.default.linkItem(at: cacheFile, to: sharedFile)
            let secondFile = try file("unique", bytes: 8, in: second)
            let files = [appData, cacheFile, sharedFile, secondFile]
            let before = try files.map(snapshot)

            let report = StorageScanner().scan([
                target("First", roots: [
                    ScanRoot(url: first, category: .appData, role: .appState),
                    ScanRoot(url: cache, category: .cache, role: .componentCache),
                    ScanRoot(url: cache, category: .unknown),
                ]),
                target("Second", roots: [
                    ScanRoot(url: first, category: .unknown),
                    ScanRoot(url: second, category: .sessions),
                ]),
            ])

            XCTAssertEqual(report.totalBytes, 58)
            XCTAssertEqual(report.apps[0].bytes, 50)
            XCTAssertEqual(report.apps[0].categories.first { $0.category == .cache }?.bytes, 37)
            XCTAssertEqual(report.apps[0].categories.first { $0.category == .appData }?.bytes, 13)
            XCTAssertEqual(report.apps[1].bytes, 8)
            XCTAssertTrue(report.apps[1].hasSharedStorage)
            XCTAssertFalse(report.hasIncompleteCoverage)

            let firstLocations = try XCTUnwrap(report.apps[0].locations)
            XCTAssertEqual(firstLocations.map(\.path), [first.path, cache.path])
            XCTAssertEqual(firstLocations.map(\.role), [.appState, .componentCache])
            XCTAssertEqual(firstLocations.map(\.bytes), [13, 37])
            XCTAssertEqual(firstLocations.map(\.hasCountedElsewhere), [true, false])
            XCTAssertEqual(firstLocations.map(\.status), [.complete, .complete])

            let secondLocations = try XCTUnwrap(report.apps[1].locations)
            XCTAssertEqual(secondLocations.map(\.path), [first.path, second.path])
            XCTAssertEqual(secondLocations.map(\.bytes), [0, 8])
            XCTAssertEqual(secondLocations.map(\.hasCountedElsewhere), [true, true])
            XCTAssertEqual(secondLocations.map(\.status), [.complete, .complete])
            for app in report.apps {
                let locations = try XCTUnwrap(app.locations)
                XCTAssertEqual(locations.map(\.path), app.rootPaths)
                XCTAssertEqual(locations.map(\.bytes).reduce(0, +), app.bytes)
                XCTAssertEqual(locations.map(\.allocatedBytes).reduce(0, +), app.allocatedBytes)
            }
            XCTAssertEqual(try files.map(snapshot), before)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: first.path)), ["Cache", "data"])
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: second.path)), ["shared", "unique"])
        }
    }

    func testSkipsLinkDescendantsAndRejectsLinkAncestors() throws {
        try withFixture { fixture in
            let app = try directory("App", in: fixture)
            let unrelated = try directory("Unrelated", in: fixture)
            let nested = try directory("Nested", in: unrelated)
            _ = try file("other-data", bytes: 987, in: nested)
            _ = try file("app-data", bytes: 12, in: app)
            let pointer = app.appendingPathComponent("outside")
            try FileManager.default.createSymbolicLink(at: pointer, withDestinationURL: unrelated)

            let report = StorageScanner().scan([
                target("App", roots: [ScanRoot(url: app, category: .appData)]),
                target("Link", roots: [ScanRoot(url: pointer, category: .unknown)]),
                target("Link ancestor", roots: [ScanRoot(url: pointer.appendingPathComponent("Nested"), category: .unknown)]),
            ])

            XCTAssertEqual(report.totalBytes, 12)
            XCTAssertEqual(report.apps[0].skippedSymbolicLinkCount, 1)
            XCTAssertEqual(report.apps[0].status, .complete)
            XCTAssertEqual(report.apps[1].status, .notScanned)
            XCTAssertEqual(report.apps[2].status, .notScanned)
            let appLocation = try XCTUnwrap(report.apps[0].locations?.first)
            let link = try XCTUnwrap(report.apps[1].locations?.first)
            let linkAncestor = try XCTUnwrap(report.apps[2].locations?.first)
            XCTAssertEqual(appLocation.skippedSymbolicLinkCount, 1)
            XCTAssertEqual(appLocation.status, .complete)
            XCTAssertEqual(link.skippedSymbolicLinkCount, 1)
            XCTAssertEqual(link.status, .notScanned)
            XCTAssertEqual(linkAncestor.status, .notScanned)
            XCTAssertEqual(link.issues.first?.path, pointer.path)
            XCTAssertEqual(linkAncestor.issues.first?.path, pointer.appendingPathComponent("Nested").path)
            XCTAssertFalse(link.hasCountedElsewhere)
            XCTAssertFalse(linkAncestor.hasCountedElsewhere)
            XCTAssertTrue(report.hasIncompleteCoverage)
        }
    }

    func testTypedRootsRejectReplacementsAndLeaveTheirBytesWithTheParent() throws {
        try withFixture { fixture in
            let app = try directory("App", in: fixture)
            let runtime = try directory("Runtime", in: app)
            let taskImage = try file("task.img", bytes: 41, in: app)
            let roots = [
                ScanRoot(url: app, category: .appData, role: .appState),
                ScanRoot(
                    url: runtime, category: .environment, role: .coworkRuntime,
                    isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)
                ),
                ScanRoot(
                    url: taskImage, category: .sessions, role: .coworkTaskData,
                    isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFREG)
                ),
            ]

            try FileManager.default.removeItem(at: runtime)
            let replacementFile = try file("Runtime", bytes: 13, in: app)
            try FileManager.default.removeItem(at: taskImage)
            let replacementDirectory = try directory("task.img", in: app)
            let nestedFile = try file("payload", bytes: 27, in: replacementDirectory)
            let files = [replacementFile, nestedFile]
            let before = try files.map(snapshot)

            let report = StorageScanner().scan([target("App", roots: roots)])
            let usage = try XCTUnwrap(report.apps.first)
            let locations = try XCTUnwrap(usage.locations)

            XCTAssertEqual(report.totalBytes, 40)
            XCTAssertEqual(usage.status, .partial)
            XCTAssertEqual(usage.scannedRootCount, 1)
            XCTAssertEqual(usage.categories.map(\.category), [.appData])
            XCTAssertEqual(locations.map(\.bytes), [40, 0, 0])
            XCTAssertEqual(locations.map(\.status), [.complete, .notScanned, .notScanned])
            for location in locations.dropFirst() {
                XCTAssertEqual(location.skippedSymbolicLinkCount, 0)
                XCTAssertEqual(location.issues.first?.path, location.path)
                XCTAssertEqual(location.issues.first?.reason, L10n.text("The location changed during the scan"))
            }
            XCTAssertEqual(try files.map(snapshot), before)
        }
    }

    func testCountsOverlappingSymbolicLinksOncePerAppAndKeepsLocationCounts() throws {
        try withFixture { fixture in
            let app = try directory("App", in: fixture)
            let outside = try file("outside", bytes: 987, in: fixture)
            let appData = try file("app-data", bytes: 12, in: app)
            let runtime = app.appendingPathComponent("runtime.img")
            let secondLink = app.appendingPathComponent("another-link")
            try FileManager.default.createSymbolicLink(at: runtime, withDestinationURL: outside)
            try FileManager.default.createSymbolicLink(at: secondLink, withDestinationURL: outside)
            let files = [appData, outside]
            let before = try files.map(snapshot)

            let report = StorageScanner().scan([target("App", roots: [
                ScanRoot(url: app, category: .appData, role: .appState),
                ScanRoot(
                    url: runtime, category: .environment, role: .coworkRuntime,
                    isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFREG)
                ),
            ])])
            let usage = try XCTUnwrap(report.apps.first)
            let locations = try XCTUnwrap(usage.locations)

            XCTAssertEqual(report.totalBytes, 12)
            XCTAssertEqual(usage.status, .partial)
            XCTAssertEqual(usage.skippedSymbolicLinkCount, 2)
            XCTAssertEqual(locations.map(\.skippedSymbolicLinkCount), [2, 1])
            XCTAssertEqual(locations.map(\.status), [.complete, .notScanned])
            XCTAssertEqual(locations.map(\.bytes), [12, 0])
            XCTAssertEqual(locations.last?.issues.first?.reason, L10n.text("The linked location was not scanned"))
            XCTAssertEqual(try files.map(snapshot), before)
        }
    }

    func testReportsMissingPermissionSeparatelyFromAReadableEmptyDirectory() throws {
        try XCTSkipIf(geteuid() == 0, "Root bypasses directory permission checks.")
        try withFixture { fixture in
            let parent = try directory("App", in: fixture)
            let blocked = try directory("Blocked", in: parent)
            let empty = try directory("Empty", in: fixture)
            _ = try file("hidden", bytes: 10, in: blocked)
            _ = try file("visible", bytes: 3, in: parent)
            XCTAssertEqual(chmod(blocked.path, 0o000), 0)
            defer { _ = chmod(blocked.path, 0o700) }

            let report = StorageScanner().scan([
                target("Blocked", roots: [ScanRoot(url: blocked, category: .appData)]),
                target("Empty", roots: [ScanRoot(url: empty, category: .appData)]),
                target("Partial", roots: [ScanRoot(url: parent, category: .appData)]),
                target("Partial overlap", roots: [ScanRoot(url: parent, category: .appData)]),
            ])

            XCTAssertEqual(report.apps[0].status, .notScanned)
            XCTAssertEqual(report.apps[0].scannedRootCount, 0)
            XCTAssertEqual(report.apps[0].issues.first?.reason, L10n.text("No permission to read"))
            XCTAssertEqual(report.apps[1].status, .complete)
            XCTAssertEqual(report.apps[1].bytes, 0)
            XCTAssertEqual(report.apps[2].status, .partial)
            XCTAssertEqual(report.apps[2].bytes, 3)
            let blockedRow = try XCTUnwrap(report.apps[0].locations?.first)
            let emptyRow = try XCTUnwrap(report.apps[1].locations?.first)
            let partialRow = try XCTUnwrap(report.apps[2].locations?.first)
            let overlapRow = try XCTUnwrap(report.apps[3].locations?.first)
            XCTAssertEqual(blockedRow.status, .notScanned)
            XCTAssertEqual(emptyRow.status, .complete)
            XCTAssertEqual(emptyRow.bytes, 0)
            XCTAssertFalse(emptyRow.hasCountedElsewhere)
            XCTAssertEqual(partialRow.status, .partial)
            XCTAssertEqual(partialRow.bytes, 3)
            XCTAssertEqual(partialRow.issues.first?.path, blocked.path)
            XCTAssertEqual(overlapRow.status, .partial)
            XCTAssertEqual(overlapRow.bytes, 0)
            XCTAssertTrue(overlapRow.hasCountedElsewhere)
            XCTAssertTrue(report.hasIncompleteCoverage)
        }
    }

    func testCancellationKeepsCompletedMeasurementsAndRetainsUnscannedRoots() throws {
        try withFixture { fixture in
            let first = try directory("Completed", in: fixture)
            let second = try directory("Cancelled", in: fixture)
            let third = try directory("Also cancelled", in: fixture)
            _ = try file("completed", bytes: 10, in: first)
            _ = try file("unscanned", bytes: 100, in: second)
            _ = try file("also unscanned", bytes: 200, in: third)
            var cancel = false
            var completedValues: [Int] = []
            let report = StorageScanner().scan([
                target("Completed", roots: [ScanRoot(url: first, category: .appData)]),
                target("Cancelled", roots: [
                    ScanRoot(url: second, category: .appData, role: .appState),
                    ScanRoot(url: third, category: .cache, role: .systemCache),
                ]),
            ], isCancelled: { cancel }, onProgress: { progress in
                completedValues.append(progress.completed)
                if progress.appName == "Cancelled" { cancel = true }
            })

            XCTAssertTrue(report.cancelled)
            XCTAssertTrue(report.hasIncompleteCoverage)
            XCTAssertEqual(completedValues, [0, 1])
            XCTAssertEqual(report.totalBytes, 10)
            XCTAssertEqual(report.apps[0].status, .complete)
            XCTAssertEqual(report.apps[1].status, .notScanned)
            XCTAssertEqual(report.apps[1].rootPaths, [second.path, third.path])
            let completed = try XCTUnwrap(report.apps[0].locations?.first)
            XCTAssertEqual(completed.status, .complete)
            XCTAssertEqual(completed.bytes, 10)
            let cancelled = try XCTUnwrap(report.apps[1].locations)
            XCTAssertEqual(cancelled.map(\.status), [.notScanned, .notScanned])
            XCTAssertEqual(cancelled.map(\.role), [.appState, .systemCache])
            XCTAssertEqual(cancelled.map { $0.issues.first?.reason }, [
                L10n.text("Scan Cancelled"), L10n.text("Scan Cancelled"),
            ])
        }
    }

    func testMeasuresSparseFileAllocationSeparatelyFromLogicalSize() throws {
        try withFixture { fixture in
            let sparse = try file("sparse", bytes: 1, in: fixture)
            let size = 8 * 1_024 * 1_024
            let handle = try FileHandle(forWritingTo: sparse)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
            let resourceValues = try sparse.resourceValues(forKeys: [.fileAllocatedSizeKey])
            let allocated = try XCTUnwrap(resourceValues.fileAllocatedSize)
            try XCTSkipIf(allocated >= size, "Fixture volume did not allocate this file sparsely.")

            let report = StorageScanner().scan([
                target("Sparse", roots: [ScanRoot(url: sparse, category: .environment)]),
            ])
            XCTAssertEqual(report.totalBytes, Int64(size))
            XCTAssertEqual(report.totalAllocatedBytes, Int64(allocated))
            XCTAssertEqual(report.apps[0].categories.first?.allocatedBytes, Int64(allocated))
            let location = try XCTUnwrap(report.apps[0].locations?.first)
            XCTAssertEqual(location.bytes, Int64(size))
            XCTAssertEqual(location.allocatedBytes, Int64(allocated))
        }
    }

    func testEarlierReportsDecodeWithoutLocationRows() throws {
        let report = StorageScanner().scan([target("App", roots: [])])
        XCTAssertEqual(report.apps[0].locations?.count, 0)
        let earlierApp = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(report.apps[0])) as? [String: Any]
        )
        let encodedVersionWithoutLocations = try JSONSerialization.data(
            withJSONObject: earlierApp.filter { $0.key != "locations" }
        )
        let decoded = try JSONDecoder().decode(AppUsage.self, from: encodedVersionWithoutLocations)
        XCTAssertEqual(decoded.rootPaths, [])
        XCTAssertEqual(decoded.status, .notScanned)
        XCTAssertNil(decoded.locations)
    }

    func testClaudeWasmSignalRequiresADirectRegularPayloadEntry() throws {
        try withFixture { fixture in
            let wasm = fixture.appendingPathComponent("Library/Application Support/Claude/Code Cache/wasm")
            try FileManager.default.createDirectory(at: wasm, withIntermediateDirectories: true)
            let index = try directory("index-dir", in: wasm)
            _ = try file("index", bytes: 64, in: wasm)
            _ = try file("the-real-index", bytes: 64, in: index)
            _ = try file("a123456789abcdef_0", bytes: 64, in: index)
            _ = try file("a123456789abcdef_1", bytes: 64, in: wasm)
            _ = try file("z123456789abcdef_0", bytes: 64, in: wasm)
            _ = try file("b123456789abcdef_0", bytes: 7, in: wasm)
            let referenced = try file("outside-data", bytes: 64, in: fixture)
            try FileManager.default.createSymbolicLink(
                at: wasm.appendingPathComponent("c123456789abcdef_0"), withDestinationURL: referenced
            )
            try FileManager.default.linkItem(at: referenced, to: wasm.appendingPathComponent("d123456789abcdef_0"))

            let root = ScanRoot(url: wasm, category: .cache, role: .componentCache)
            func scan(_ id: String, _ root: ScanRoot) throws -> LocationUsage {
                let report = StorageScanner().scan([ScanTarget(id: id, name: "Fixture", roots: [root])])
                return try XCTUnwrap(report.apps.first?.locations?.first)
            }

            XCTAssertEqual(try scan("claude-desktop", root).containsCompiledWasmEntries, false)
            let payload = try file("e123456789abcdef_0", bytes: 256, in: wasm)
            let before = try snapshot(payload)
            let observed = try scan("claude-desktop", root)
            XCTAssertEqual(observed.containsCompiledWasmEntries, true)
            XCTAssertEqual(observed.skippedSymbolicLinkCount, 1)
            XCTAssertEqual(try snapshot(payload), before)
            XCTAssertNil(try scan("other-desktop", root).containsCompiledWasmEntries)
            XCTAssertNil(try scan("claude-desktop", ScanRoot(url: wasm, category: .cache)).containsCompiledWasmEntries)

            let claude = ScanTarget(id: "claude-desktop", name: "Fixture", roots: [root])
            let seenElsewhere = StorageScanner().scan([target("Other", roots: [root]), claude])
            let overlapping = try XCTUnwrap(seenElsewhere.apps.last?.locations?.first)
            XCTAssertTrue(overlapping.hasCountedElsewhere)
            XCTAssertNil(overlapping.containsCompiledWasmEntries)
            let stopped = StorageScanner().scan([claude], isCancelled: { true })
            XCTAssertNil(stopped.apps.first?.locations?.first?.containsCompiledWasmEntries)

            let unrelated = try directory("wasm", in: fixture)
            _ = try file("e123456789abcdef_0", bytes: 256, in: unrelated)
            let unrelatedRoot = ScanRoot(url: unrelated, category: .cache, role: .componentCache)
            XCTAssertNil(try scan("claude-desktop", unrelatedRoot).containsCompiledWasmEntries)

            let encoded = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(observed)) as? [String: Any]
            )
            let previous = try JSONSerialization.data(withJSONObject: encoded.filter { $0.key != "containsCompiledWasmEntries" })
            let oldLocation = try JSONDecoder().decode(LocationUsage.self, from: previous)
            XCTAssertNil(oldLocation.containsCompiledWasmEntries)
            XCTAssertEqual(oldLocation.containsCompiledCacheEntries, true)
        }
    }

    func testAntigravityJavaScriptSignalIsScopedToItsExactProfile() throws {
        try withFixture { fixture in
            let js = fixture.appendingPathComponent("Library/Application Support/Antigravity IDE/Code Cache/js")
            try FileManager.default.createDirectory(at: js, withIntermediateDirectories: true)
            _ = try file("index", bytes: 64, in: js)
            let root = ScanRoot(url: js, category: .cache, role: .componentCache)
            let antigravity = ScanTarget(id: "antigravity-ide", name: "IDE", roots: [root])
            let before = StorageScanner().scan([antigravity])
            XCTAssertEqual(before.apps.first?.locations?.first?.containsCompiledCacheEntries, false)
            _ = try file("e123456789abcdef_0", bytes: 256, in: js)
            let after = StorageScanner().scan([antigravity])
            XCTAssertEqual(after.apps.first?.locations?.first?.containsCompiledCacheEntries, true)
            XCTAssertNil(after.apps.first?.locations?.first?.containsCompiledWasmEntries)

            let other = ScanTarget(id: "antigravity", name: "Different app", roots: [root])
            XCTAssertNil(StorageScanner().scan([other]).apps.first?.locations?.first?.containsCompiledCacheEntries)
        }
    }

    func testCodexWebGPUTracksRankingFileSizeWithoutRequiringExternalFiles() throws {
        try withFixture { fixture in
            let cache = fixture.appendingPathComponent("Library/Application Support/Codex/Default/DawnWebGPUCache")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let headerSize = Int(ChromiumShaderIndex.blockHeaderSize)
            let ranking = try file("data_0", bytes: headerSize, in: cache)
            let coreFiles = [
                try file("index", bytes: 262_512, in: cache),
                try file("data_1", bytes: 270_336, in: cache),
                try file("data_2", bytes: headerSize, in: cache),
                try file("data_3", bytes: headerSize, in: cache),
                ranking
            ]
            let codex = target("openai-codex", roots: [ScanRoot(url: cache, category: .cache, role: .componentCache)])
            func scan() throws -> LocationUsage {
                try XCTUnwrap(StorageScanner().scan([codex]).apps.first?.locations?.first)
            }

            let initialized = try scan()
            XCTAssertGreaterThan(initialized.allocatedBytes, 0)
            XCTAssertEqual(initialized.hasIndexedShaderData, false)

            let orphan = try file("f_000001", bytes: 32_768, in: cache)
            XCTAssertEqual(try scan().hasIndexedShaderData, false)
            try FileManager.default.removeItem(at: orphan)

            _ = try file("data_0", bytes: 45_056, in: cache)
            let before = try coreFiles.map(snapshot)
            let expanded = try scan()
            XCTAssertEqual(expanded.hasIndexedShaderData, true)
            XCTAssertEqual(try coreFiles.map(snapshot), before)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: cache.path)), Set(coreFiles.map(\.lastPathComponent)))

            let data = try JSONEncoder().encode(expanded)
            XCTAssertEqual(try JSONDecoder().decode(LocationUsage.self, from: data).hasIndexedShaderData, true)
            let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let oldData = try JSONSerialization.data(withJSONObject: encoded.filter { $0.key != "hasIndexedShaderData" })
            XCTAssertNil(try JSONDecoder().decode(LocationUsage.self, from: oldData).hasIndexedShaderData)
        }
    }

    func testCodexWebGPURankingSignalRequiresAnExactRootAndAnIndependentDirectFile() throws {
        try withFixture { fixture in
            let codex = fixture.appendingPathComponent("Library/Application Support/Codex")
            let cache = codex.appendingPathComponent("Default/DawnWebGPUCache")
            let otherProfile = codex.appendingPathComponent("Profile 1/DawnWebGPUCache")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: otherProfile, withIntermediateDirectories: true)
            let otherRanking = try file("data_0", bytes: 45_056, in: otherProfile)
            let deeperCache = try directory("nested", in: cache)
            _ = try file("data_0", bytes: 45_056, in: deeperCache)
            let direct = cache.appendingPathComponent("data_0")
            let root = ScanRoot(url: cache, category: .cache, role: .componentCache)
            func scan(_ root: ScanRoot, id: String = "openai-codex") throws -> LocationUsage {
                try XCTUnwrap(StorageScanner().scan([target(id, roots: [root])]).apps.first?.locations?.first)
            }

            XCTAssertEqual(try scan(root).hasIndexedShaderData, false)
            try FileManager.default.linkItem(at: otherRanking, to: direct)
            XCTAssertEqual(try scan(root).hasIndexedShaderData, false)
            try FileManager.default.removeItem(at: direct)
            try FileManager.default.createSymbolicLink(at: direct, withDestinationURL: otherRanking)
            let linked = try scan(root)
            XCTAssertEqual(linked.hasIndexedShaderData, false)
            XCTAssertEqual(linked.skippedSymbolicLinkCount, 1)
            try FileManager.default.removeItem(at: direct)
            _ = try file("data_0", bytes: 45_056, in: cache)

            XCTAssertNil(try scan(root, id: "another-app").hasIndexedShaderData)
            XCTAssertNil(try scan(ScanRoot(url: cache, category: .cache)).hasIndexedShaderData)
            XCTAssertNil(try scan(ScanRoot(url: otherProfile, category: .cache, role: .componentCache)).hasIndexedShaderData)

            let desktop = target("openai-codex", roots: [root])
            let cancelled = StorageScanner().scan([desktop], isCancelled: { true })
            XCTAssertNil(cancelled.apps.first?.locations?.first?.hasIndexedShaderData)
            let overlap = StorageScanner().scan([target("Another scanner", roots: [root]), desktop])
            let measuredElsewhere = try XCTUnwrap(overlap.apps.last?.locations?.first)
            XCTAssertTrue(measuredElsewhere.hasCountedElsewhere)
            XCTAssertNil(measuredElsewhere.hasIndexedShaderData)
        }
    }

    func testClaudeGraphiteRankingSignalAppliesOnlyToTheExactDesktopComponent() throws {
        try withFixture { fixture in
            let profile = fixture.appendingPathComponent("Library/Application Support/Claude")
            let cache = profile.appendingPathComponent("GraphiteDawnCache")
            let sibling = profile.appendingPathComponent("DawnGraphiteCache")
            for directory in [cache, sibling] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }

            let ranking = try file("data_0", bytes: Int(ChromiumShaderIndex.blockHeaderSize), in: cache)
            _ = try file("data_0", bytes: 45_056, in: sibling)
            let root = ScanRoot(url: cache, category: .cache, role: .componentCache)
            let neighboringRoot = ScanRoot(url: sibling, category: .cache, role: .componentCache)
            func scan(_ id: String, roots: [ScanRoot]) throws -> [LocationUsage] {
                try XCTUnwrap(StorageScanner().scan([target(id, roots: roots)]).apps.first?.locations)
            }

            XCTAssertEqual(try scan("claude-desktop", roots: [root, neighboringRoot]).map(\.hasIndexedShaderData), [false, nil])
            _ = try file("data_0", bytes: 45_056, in: cache)
            let before = try snapshot(ranking)
            XCTAssertEqual(try scan("claude-desktop", roots: [root, neighboringRoot]).map(\.hasIndexedShaderData), [true, nil])
            XCTAssertEqual(try snapshot(ranking), before)
            XCTAssertNil(try scan("claude-code", roots: [root]).first?.hasIndexedShaderData)
            XCTAssertNil(try scan("openai-codex", roots: [root]).first?.hasIndexedShaderData)
            XCTAssertNil(try scan("claude-desktop", roots: [ScanRoot(url: cache, category: .cache)]).first?.hasIndexedShaderData)
        }
    }

    private func withFixture(_ use: (URL) throws -> Void) throws {
        // Foundation keeps /var as a display path even though it is a symlink.
        let path = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(path) }
        let fixture = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("StorageScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: fixture) }
        try use(fixture)
    }

    private func target(_ name: String, roots: [ScanRoot]) -> ScanTarget {
        ScanTarget(id: name, name: name, roots: roots)
    }

    private func directory(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func file(_ name: String, bytes: Int, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name)
        try Data(repeating: 42, count: bytes).write(to: url)
        return url
    }

    private struct Snapshot: Equatable {
        let contents: Data
        let modificationDate: Date?
        let identifier: UInt64?
    }

    private func snapshot(_ url: URL) throws -> Snapshot {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return Snapshot(
            contents: try Data(contentsOf: url),
            modificationDate: attributes[.modificationDate] as? Date,
            identifier: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        )
    }
}
