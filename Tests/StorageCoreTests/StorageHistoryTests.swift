import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class StorageHistoryTests: XCTestCase {
    func testGrowthAlertRequiresBothThresholdsAndMatchingCoverage() {
        let date = Date(timeIntervalSince1970: 100_000)
        let baseline = StorageHistoryEntry(recordedAt: date, apps: [
            StorageHistoryApp(id: "claude-desktop", allocatedBytes: 12_000_000_000),
        ])
        let next = date.addingTimeInterval(86_400)
        for (id, bytes, expected) in [
            ("claude-desktop", 13_200_000_000, Int64?(1_200_000_000)),
            ("claude-desktop", 13_100_000_000, nil),
            ("claude-desktop", 11_000_000_000, nil),
            ("gemini-desktop", 20_000_000_000, nil),
        ] as [(String, Int64, Int64?)] {
            let current = StorageHistoryEntry(recordedAt: next, apps: [
                StorageHistoryApp(id: id, allocatedBytes: bytes),
            ])
            XCTAssertEqual(StorageHistoryTrend(current: current, previous: baseline).notableGrowthBytes, expected)
        }
    }

    func testGrowthThresholdRoundsTenPercentUpToAnExactByte() {
        let baseline: Int64 = 90_000_000_000_000_001
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let before = StorageHistoryEntry(recordedAt: date, apps: [
            StorageHistoryApp(id: "claude-desktop", allocatedBytes: baseline),
        ])
        for (increase, accepted) in [(baseline / 10, false), (baseline / 10 + 1, true)] {
            let current = StorageHistoryEntry(recordedAt: date.addingTimeInterval(86_400), apps: [
                StorageHistoryApp(id: "claude-desktop", allocatedBytes: baseline + increase),
            ])
            XCTAssertEqual(StorageHistoryTrend(current: current, previous: before).notableGrowthBytes, accepted ? increase : nil)
        }
    }

    func testAntigravityIDEIsRetainedAndContributesItsOwnGrowth() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let yesterday = fixture.date(2026, 11, 3, hour: 17)
        let today = fixture.date(2026, 11, 4, hour: 17)
        let store = fixture.makeStore()
        try await store.record(report: report([app("antigravity", 1_000_000_000), app("antigravity-ide", 2_000_000_000)]), date: yesterday)
        try await store.record(report: report([app("antigravity", 1_000_000_000), app("antigravity-ide", 3_200_000_000)]), date: today)

        let reopened = fixture.makeStore()
        let daily = try await reopened.trend(.day, relativeTo: today)
        let trend = try XCTUnwrap(daily)
        XCTAssertEqual(trend.current.apps.map(\.id), ["antigravity", "antigravity-ide"])
        XCTAssertEqual(trend.deltaAllocatedBytes(for: "antigravity"), 0)
        XCTAssertEqual(trend.deltaAllocatedBytes(for: "antigravity-ide"), 1_200_000_000)
        XCTAssertEqual(trend.notableGrowthBytes, 1_200_000_000)
    }

    func testPersistsOnlyAnonymousAggregateFieldsAndClearsOnlyHistoryFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let sampleDate = fixture.date(2026, 11, 3, hour: 17)
        let scan = report([
            app("openai-codex", 4_096), app("claude-code", 8_192), app("gemini-cli", 2_048),
            app("gemini-web-chrome", 16_384),
        ])

        try await store.record(report: scan, date: sampleDate)

        let newStore = fixture.makeStore()
        let snapshot = try await newStore.snapshot(.day, relativeTo: sampleDate)
        XCTAssertEqual(snapshot.entries.count, 1)
        XCTAssertEqual(snapshot.trend?.current.recordedAt, sampleDate)
        XCTAssertEqual(snapshot.trend?.current.totalAllocatedBytes, 30_720)
        XCTAssertNil(snapshot.trend?.previous)
        let content = try Data(contentsOf: fixture.historyFile)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: content) as? [[String: Any]])
        let item = try XCTUnwrap(archive.first)
        XCTAssertEqual(Set(item.keys), ["recordedAt", "apps"])
        let applications = try XCTUnwrap(item["apps"] as? [[String: Any]])
        XCTAssertEqual(applications.compactMap { $0["id"] as? String }, ["claude-code", "gemini-cli", "gemini-web-chrome", "openai-codex"])
        XCTAssertTrue(applications.allSatisfy { Set($0.keys) == ["id", "allocatedBytes"] })
        XCTAssertEqual(try fixture.historyFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, content.count)
        var metadata = stat()
        XCTAssertEqual(lstat(fixture.historyFile.path, &metadata), 0)
        XCTAssertEqual(metadata.st_mode & 0o777, 0o600)

        try fixture.writePrivateData(content, to: fixture.pendingFile)
        let note = fixture.appFolder.appendingPathComponent("protected.txt")
        let protected = Data("unrelated data".utf8)
        try fixture.writePrivateData(protected, to: note)
        try await newStore.clear()

        let remaining = try await newStore.entries()
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.historyFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.pendingFile.path))
        XCTAssertEqual(try Data(contentsOf: note), protected)
    }

    func testSkipsEmptyCancelledUnrecognizedAndPartialReports() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let sampleDate = fixture.date(2026, 11, 3, hour: 17)
        try await store.record(report: report([]), date: sampleDate)
        try await store.record(report: report([app("openai-codex", 0)], cancelled: true), date: sampleDate)
        try await store.record(report: report([app("claude-desktop", 10, status: .partial)]), date: sampleDate)
        try await store.record(report: report([app("excluded-project", 10)]), date: sampleDate)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.appFolder.path))

        try await store.record(report: report([app("claude-desktop", 4_096)]), date: sampleDate)
        let later = fixture.date(2026, 11, 3, hour: 19)
        try await store.record(report: report([app("claude-desktop", 0, status: .notScanned)]), date: later)

        let snapshot = try await store.snapshot(.day, relativeTo: later)
        XCTAssertEqual(snapshot.entries.map(\.recordedAt), [sampleDate])
        XCTAssertEqual(snapshot.trend?.current.totalAllocatedBytes, 4_096)
    }

    func testLocalCalendarDayWeekAndMonthComparisonsAndMissingBaselines() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let feb = fixture.date(2026, 2, 28, hour: 18)
        let saturday = fixture.date(2026, 3, 7, hour: 23, minute: 55)
        let sunday = fixture.date(2026, 3, 8, hour: 23, minute: 55)
        let monday = fixture.date(2026, 3, 9, hour: 7)
        let mondayEarlier = fixture.date(2026, 3, 9, hour: 1)
        // America/Los_Angeles advances its clocks between these consecutive local day boundaries.
        XCTAssertEqual(sunday.timeIntervalSince(saturday), 23 * 60 * 60)

        for (date, bytes) in [(feb, 1_000), (saturday, 2_000), (sunday, 3_000), (monday, 2_500), (mondayEarlier, 10_000)] {
            try await store.record(report: report([app("openai-codex", Int64(bytes))]), date: date)
        }

        let daily = try await store.snapshot(.day, relativeTo: monday)
        let weekly = try await store.trend(.week, relativeTo: monday)
        let monthly = try await store.trend(.month, relativeTo: monday)
        XCTAssertEqual(daily.entries.map(\.recordedAt), [feb, saturday, sunday, monday])
        XCTAssertEqual(daily.trend?.previous?.recordedAt, sunday)
        XCTAssertEqual(daily.trend?.deltaAllocatedBytes, -500)
        XCTAssertEqual(weekly?.previous?.recordedAt, sunday)
        XCTAssertEqual(weekly?.deltaAllocatedBytes, -500)
        XCTAssertEqual(monthly?.previous?.recordedAt, feb)
        XCTAssertEqual(monthly?.deltaAllocatedBytes, 1_500)

        let missingYesterday = try await store.trend(.day, relativeTo: saturday)
        let emptyToday = try await store.trend(.day, relativeTo: fixture.date(2026, 3, 10, hour: 12))
        XCTAssertEqual(missingYesterday?.current.recordedAt, saturday)
        XCTAssertNil(missingYesterday?.previous)
        XCTAssertNil(missingYesterday?.deltaAllocatedBytes)
        XCTAssertNil(emptyToday)
    }

    func testCombinedDeltaIsUnavailableWhenAppSetsDifferButMatchingAppsRemainComparable() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let yesterday = fixture.date(2026, 11, 3, hour: 17)
        let today = fixture.date(2026, 11, 4, hour: 17)
        try await store.record(report: report([app("claude-desktop", 10_000), app("gemini-desktop", 10_000)]), date: yesterday)
        try await store.record(report: report([app("claude-desktop", 9_000), app("openai-codex", 1_000)]), date: today)

        let daily = try await store.trend(.day, relativeTo: today)
        let trend = try XCTUnwrap(daily)
        XCTAssertNil(trend.deltaAllocatedBytes)
        XCTAssertEqual(trend.deltaAllocatedBytes(for: "claude-desktop"), -1_000)
        XCTAssertNil(trend.deltaAllocatedBytes(for: "openai-codex"))
        XCTAssertNil(trend.deltaAllocatedBytes(for: "gemini-desktop"))
    }

    func testDropsMeasurementsOutsideTheLast365CalendarDays() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let newest = fixture.date(2026, 12, 1, hour: 15)
        let oldest = try XCTUnwrap(fixture.calendar.date(byAdding: .day, value: -364, to: newest))
        let expired = try XCTUnwrap(fixture.calendar.date(byAdding: .day, value: -365, to: newest))
        let valid = report([app("claude-desktop", 4_096)])

        for date in [expired, oldest, newest, expired] {
            try await store.record(report: valid, date: date)
        }

        let entries = try await store.entries()
        XCTAssertEqual(entries.map(\.recordedAt), [oldest, newest])
    }

    func testDoesNotFollowDirectoryOrFileLinksOutsideHistory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.makeStore()
        let external = fixture.home.appendingPathComponent("unrelated", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
        let note = external.appendingPathComponent("protected.txt")
        let original = Data("unrelated protected data".utf8)
        try fixture.writePrivateData(original, to: note)
        let valid = report([app("claude-desktop", 4_096)])

        try FileManager.default.createSymbolicLink(at: fixture.appFolder, withDestinationURL: external)
        await assertRejected { try await store.record(report: valid) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: external.path), ["protected.txt"])

        try FileManager.default.removeItem(at: fixture.appFolder)
        try await store.record(report: valid)
        try FileManager.default.removeItem(at: fixture.historyFile)
        try FileManager.default.linkItem(at: note, to: fixture.historyFile)
        await assertRejected { try await store.entries() }
        await assertRejected { try await store.clear() }
        XCTAssertEqual(try Data(contentsOf: note), original)
        XCTAssertEqual(try Data(contentsOf: fixture.historyFile), original)
    }

    private func report(_ apps: [AppUsage], cancelled: Bool = false) -> ScanReport {
        ScanReport(apps: apps, totalBytes: 0, totalAllocatedBytes: 0, elapsed: 0, cancelled: cancelled)
    }

    private func app(_ id: String, _ bytes: Int64, status: ScanCoverage = .complete) -> AppUsage {
        AppUsage(
            id: id, name: "private workspace name", version: "private app metadata", bytes: bytes,
            allocatedBytes: bytes, rootPaths: ["/fixture/private/project"], categories: [], issues: [],
            status: status, scannedRootCount: 1, hasSharedStorage: false, skippedSymbolicLinkCount: 0, locations: nil
        )
    }

    private func assertRejected<T>(
        _ operation: () async throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected the history store to reject this location.", file: file, line: line)
        } catch {
            return
        }
    }

    private struct Fixture {
        let calendar: Calendar
        let home: URL
        let appFolder: URL
        let historyFile: URL
        let pendingFile: URL

        init() throws {
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
            self.calendar = calendar
            let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
                "StorageMap-HistoryTests-\(UUID().uuidString)", isDirectory: true
            )
            self.home = home
            let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            appFolder = support.appendingPathComponent("AI Storage Map", isDirectory: true)
            let directory = appFolder.appendingPathComponent("History", isDirectory: true)
            historyFile = directory.appendingPathComponent("storage-history.json")
            pendingFile = directory.appendingPathComponent(".pending-storage-history.json")
        }

        func makeStore() -> StorageHistory { StorageHistory(home: home, calendar: calendar) }

        func date(_ year: Int, _ month: Int, _ day: Int, hour: Int, minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }

        func writePrivateData(_ data: Data, to url: URL) throws {
            try data.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }
}
