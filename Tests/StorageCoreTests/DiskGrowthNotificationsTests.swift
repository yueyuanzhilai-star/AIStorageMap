import Foundation
import XCTest
@testable import StorageCore

final class DiskGrowthNotificationsTests: XCTestCase {
    @MainActor
    func testBackgroundNeverRequestsPermissionAndDeniedOptInStaysOff() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let client = FakeClient()
        let service = fixture.service(client)

        await service.evaluate(now: fixture.today) {
            XCTFail("A disabled alert did not need to read history")
            return nil
        }
        XCTAssertEqual(client.checks, 0)
        XCTAssertEqual(client.requests, 0)

        client.status = .notDetermined
        client.consent = .denied
        await service.enable()
        XCTAssertEqual(service.permission, .denied)
        XCTAssertFalse(service.enabled)
        XCTAssertFalse(service.requesting)
        XCTAssertEqual(client.requests, 1)

        client.status = .denied
        await service.enable()
        XCTAssertEqual(client.requests, 1)
        XCTAssertTrue(client.alerts.isEmpty)
    }

    @MainActor
    func testAlertUsesQuietPresentationAndDeduplicatesAcrossRelaunchUntilNextDay() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let client = FakeClient()
        client.status = .quiet
        let service = fixture.service(client)
        await service.enable()
        XCTAssertTrue(service.enabled)
        XCTAssertEqual(client.requests, 0)

        await service.evaluate(now: fixture.today) { fixture.trend() }
        await service.evaluate(now: fixture.today.addingTimeInterval(600)) { fixture.trend() }
        XCTAssertEqual(client.alerts, [DiskGrowthAlert(
            identifier: "storage-growth-\(fixture.calendar.startOfDay(for: fixture.today).timeIntervalSince1970)",
            growthBytes: 2_000_000_000, quiet: true
        )])
        XCTAssertEqual(service.delivery, .scheduled)

        let reopened = fixture.service(client)
        XCTAssertTrue(reopened.enabled)
        XCTAssertEqual(reopened.latestScheduled, fixture.today)
        await reopened.evaluate(now: fixture.today.addingTimeInterval(1_200)) { fixture.trend() }
        XCTAssertEqual(client.alerts.count, 1)
        await reopened.evaluate(now: fixture.tomorrow) { fixture.trend(on: fixture.tomorrow) }
        XCTAssertEqual(client.alerts.count, 2)
        XCTAssertNotEqual(client.alerts.first?.identifier, client.alerts.last?.identifier)
        XCTAssertEqual(reopened.latestScheduled, fixture.tomorrow)
    }

    @MainActor
    func testFailureAndAmbiguousSubmissionDoNotRetryThatDayOrReportSuccess() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let client = FakeClient()
        let service = fixture.service(client)
        await service.enable()

        client.delivery = .failed
        await service.evaluate(now: fixture.today) { fixture.trend() }
        XCTAssertEqual(service.delivery, .failed)
        XCTAssertNil(service.latestScheduled)

        let reopened = fixture.service(client)
        XCTAssertEqual(reopened.delivery, .failed)
        await reopened.evaluate(now: fixture.today.addingTimeInterval(2_000)) { fixture.trend() }
        XCTAssertEqual(client.alerts.count, 1)

        client.delivery = .unconfirmed
        await reopened.evaluate(now: fixture.tomorrow) { fixture.trend(on: fixture.tomorrow) }
        XCTAssertEqual(reopened.delivery, .unconfirmed)
        XCTAssertNil(reopened.latestScheduled)

        let again = fixture.service(client)
        XCTAssertEqual(again.delivery, .unconfirmed)
        await again.evaluate(now: fixture.tomorrow.addingTimeInterval(2_000)) { fixture.trend(on: fixture.tomorrow) }
        XCTAssertEqual(client.alerts.count, 2)
    }

    @MainActor
    func testRevokedOrUnavailableAccessNeverPromptsAndDoesNotConsumeDailyAttempt() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let client = FakeClient()
        let service = fixture.service(client)
        await service.enable()

        for status in [DiskGrowthPermission.notDetermined, .denied, .unavailable] {
            client.status = status
            await service.evaluate(now: fixture.today) { fixture.trend() }
            XCTAssertEqual(service.permission, status)
            XCTAssertTrue(service.enabled)
            XCTAssertTrue(client.alerts.isEmpty)
        }
        XCTAssertEqual(client.requests, 0)

        client.status = .authorized
        await service.refreshPermission()
        XCTAssertEqual(service.permission, .authorized)
        await service.evaluate(now: fixture.today) { nil }
        XCTAssertTrue(client.alerts.isEmpty)
        await service.evaluate(now: fixture.today) { fixture.trend() }
        XCTAssertEqual(client.alerts.count, 1)
        XCTAssertEqual(client.alerts.first?.quiet, false)
    }

    @MainActor
    func testConcurrentScansAndWithdrawalWhileCheckingPermissionNeverSend() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let client = FakeClient()
        let service = fixture.service(client)
        await service.enable()
        let gate = PermissionGate()
        client.gate = gate
        let inFlight = Task { await service.evaluate(now: fixture.today) { fixture.trend() } }
        await gate.waitUntilStarted()

        await service.evaluate(now: fixture.today) {
            XCTFail("Only one scan should evaluate a notification at a time")
            return nil
        }
        service.disable()
        gate.complete(.authorized)
        await inFlight.value
        XCTAssertFalse(service.enabled)
        XCTAssertTrue(client.alerts.isEmpty)

        client.gate = nil
        await service.enable()
        await service.evaluate(now: fixture.today) { fixture.trend() }
        XCTAssertEqual(client.alerts.count, 1)
    }

    @MainActor
    func testPreviousVersionLastAlertStillPreventsAnotherAlertThatDay() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        fixture.defaults.set(true, forKey: "storageGrowthAlertsAllowed")
        fixture.defaults.set(fixture.today.timeIntervalSince1970, forKey: "storageGrowthLatestAlertTime")
        let client = FakeClient()
        let service = fixture.service(client)
        XCTAssertEqual(service.latestScheduled, fixture.today)
        XCTAssertEqual(service.delivery, .scheduled)

        await service.evaluate(now: fixture.today.addingTimeInterval(600)) { fixture.trend() }
        XCTAssertTrue(client.alerts.isEmpty)
        await service.evaluate(now: fixture.tomorrow) { fixture.trend(on: fixture.tomorrow) }
        XCTAssertEqual(client.alerts.count, 1)
    }

    @MainActor
    private final class FakeClient {
        var status = DiskGrowthPermission.authorized
        var consent = DiskGrowthPermission.authorized
        var delivery = DiskGrowthDelivery.scheduled
        var gate: PermissionGate?
        var checks = 0
        var requests = 0
        var alerts: [DiskGrowthAlert] = []

        var client: DiskGrowthNotifications.Client {
            DiskGrowthNotifications.Client(
                checkPermission: {
                    self.checks += 1
                    if let gate = self.gate { return await gate.read() }
                    return self.status
                },
                requestPermission: {
                    self.requests += 1
                    return self.consent
                },
                schedule: { alert in
                    self.alerts.append(alert)
                    return self.delivery
                }
            )
        }
    }

    @MainActor
    private final class PermissionGate {
        private var pending: CheckedContinuation<DiskGrowthPermission, Never>?
        private var started: CheckedContinuation<Void, Never>?

        func read() async -> DiskGrowthPermission {
            await withCheckedContinuation { continuation in
                pending = continuation
                started?.resume()
                started = nil
            }
        }

        func waitUntilStarted() async {
            guard pending == nil else { return }
            await withCheckedContinuation { started = $0 }
        }

        func complete(_ permission: DiskGrowthPermission) {
            pending?.resume(returning: permission)
            pending = nil
        }
    }

    private struct Fixture {
        let suite = "AIStorageMap.DiskGrowthNotificationsTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let calendar: Calendar
        let today = Date(timeIntervalSince1970: 1_800_000_000)
        var tomorrow: Date { today.addingTimeInterval(86_400) }

        init() throws {
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
            self.calendar = calendar
        }

        @MainActor
        func service(_ fake: FakeClient) -> DiskGrowthNotifications {
            DiskGrowthNotifications(client: fake.client, defaults: defaults, calendar: calendar)
        }

        func trend(on date: Date? = nil) -> StorageHistoryTrend {
            let now = date ?? today
            let before = StorageHistoryEntry(recordedAt: now.addingTimeInterval(-86_400), apps: [
                StorageHistoryApp(id: "openai-codex", allocatedBytes: 10_000_000_000),
            ])
            let current = StorageHistoryEntry(recordedAt: now, apps: [
                StorageHistoryApp(id: "openai-codex", allocatedBytes: 12_000_000_000),
            ])
            return StorageHistoryTrend(current: current, previous: before)
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
        }
    }
}
