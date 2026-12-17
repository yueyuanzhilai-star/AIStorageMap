import Foundation
import XCTest
@testable import StorageCore

final class AutoCleanupPolicyTests: XCTestCase {
    private let ruleID = "fixture-claude-js-v1-build-1"
    private let calendar = Calendar(identifier: .iso8601)

    func testNoConsentAndUnapprovedRuleNeverReachPreviewOrReservation() async {
        let probe = Probe()
        let runner = executor(probe)
        let at = date(day: 1, hour: 10)
        let absent = await runner.check(nil, at: at, calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
        let obsolete = policy(approving: "fixture-claude-js-v1-build-0")
        let rejected = await runner.check(obsolete, at: at, calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })

        XCTAssertNil(absent)
        XCTAssertNil(rejected)
        let counts = await probe.counts()
        XCTAssertEqual(counts, Counts())
    }

    func testScheduledCheckRunsAtMostOncePerLocalDayAndWaitsUntilDue() async {
        let probe = Probe()
        let runner = executor(probe)
        var approval = policy()
        let before = date(day: 1, hour: 8)
        let due = date(day: 1, hour: 9)
        let tooEarly = await runner.check(approval, at: before, calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
        let staged = await runner.check(approval, at: due, calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
        approval.record(AutoCleanupCheck(date: due, outcome: .held(150_000_000)))

        let unchanged = await runner.check(approval, at: date(day: 1, hour: 19), calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
        let nextDay = await runner.check(approval, at: date(day: 2, hour: 9), calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })

        XCTAssertNil(tooEarly)
        XCTAssertEqual(staged, .held(150_000_000))
        XCTAssertNil(unchanged)
        XCTAssertEqual(nextDay, .held(150_000_000))
        let counts = await probe.counts()
        XCTAssertEqual(counts, Counts(reservations: 2, previews: 2, moves: 2))
    }

    func testThresholdAndExistingRecoveryBlockMoves() async {
        let tooSmall = Probe(allocatedBytes: 99_999_999)
        let occupied = Probe(previewError: .recoveryExists)
        let open = Probe(confirmError: .appRunning("Claude"))

        let result = await check(executor(tooSmall), probe: tooSmall)
        let blockedRecovery = await check(executor(occupied), probe: occupied)
        let blockedApplication = await check(executor(open), probe: open)

        XCTAssertEqual(result, .belowMinimum)
        XCTAssertEqual(blockedRecovery, .recoveryOccupied)
        XCTAssertEqual(blockedApplication, .applicationRunning)
        for probe in [tooSmall, occupied, open] {
            let counts = await probe.counts()
            XCTAssertEqual(counts, Counts(reservations: 1, previews: 1, moves: 0))
        }
    }

    func testExistingApprovalStillDecodesWithTheOriginalRuleAndOutcome() throws {
        let ruleID = "claude-js-v1:4.23118.0:44.9.3"
        XCTAssertEqual(LiveCleanup.automaticRuleID, ruleID)
        XCTAssertEqual(LiveCleanup.automaticRules.filter { $0.id == ruleID }.map(\.target), [.javaScript])
        XCTAssertEqual(Set(LiveCleanup.automaticRules.map(\.id)).count, LiveCleanup.automaticRules.count)

        var previous = policy(approving: ruleID)
        previous.record(AutoCleanupCheck(date: date(day: 1, hour: 12), outcome: .claudeRunning))
        let decoded = try JSONDecoder().decode(AutoCleanupPolicy.self, from: JSONEncoder().encode(previous))
        XCTAssertEqual(decoded, previous)
        XCTAssertEqual(decoded.lastCheck?.outcome, .claudeRunning)
    }

    func testActiveUserAndFailedDailyReservationBlockAnyPreview() async {
        let probe = Probe()
        let runner = executor(probe)
        let active = await runner.check(policy(), at: date(day: 1, hour: 12), calendar: calendar, authorized: { false }, reserve: { await probe.reserve() })
        let notReserved = await runner.check(policy(), at: date(day: 1, hour: 12), calendar: calendar, authorized: { true }, reserve: { false })

        XCTAssertNil(active)
        XCTAssertNil(notReserved)
        let counts = await probe.counts()
        XCTAssertEqual(counts, Counts())
    }

    func testRevokingConsentAtTheFinalAuthorizationPointLeavesSourceUntouched() async {
        let consent = Toggle()
        let probe = Probe(beforeMove: { consent.disable() })
        let runner = executor(probe)
        let result = await runner.check(policy(), at: date(day: 1, hour: 12), calendar: calendar, authorized: { consent.permits() }, reserve: { await probe.reserve() })

        XCTAssertNil(result)
        let counts = await probe.counts()
        XCTAssertEqual(counts, Counts(reservations: 1, previews: 1, moves: 0))
    }

    func testCancellationDuringMovePreparationNeverReachesMutation() async {
        let pause = Pause()
        let probe = Probe(beforeMove: { await pause.enter() })
        let runner = executor(probe)
        let approval = policy()
        let date = date(day: 1, hour: 12)
        let calendar = self.calendar
        let worker = Task {
            await runner.check(approval, at: date, calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
        }

        await pause.waitForEntry()
        worker.cancel()
        await pause.resume()
        let result = await worker.value

        XCTAssertNil(result)
        let counts = await probe.counts()
        XCTAssertEqual(counts, Counts(reservations: 1, previews: 1, moves: 0))
    }

    private func check(_ runner: AutoCleanupExecutor, probe: Probe) async -> AutoCleanupOutcome? {
        await runner.check(policy(), at: date(day: 1, hour: 12), calendar: calendar, authorized: { true }, reserve: { await probe.reserve() })
    }

    private func executor(_ probe: Probe) -> AutoCleanupExecutor {
        AutoCleanupExecutor(ruleID: ruleID) { try await probe.prepare() }
    }

    private func policy(approving approved: String? = nil) -> AutoCleanupPolicy {
        AutoCleanupPolicy(approving: approved ?? ruleID, schedule: .suggested, at: date(day: 1, hour: 0))
    }

    private func date(day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    private struct Counts: Equatable {
        var reservations = 0
        var previews = 0
        var moves = 0
    }

    private actor Probe {
        let allocatedBytes: Int64
        let previewError: LiveCleanupError?
        let confirmError: LiveCleanupError?
        let beforeMove: @Sendable () async -> Void
        var state = Counts()

        init(
            allocatedBytes: Int64 = 150_000_000,
            previewError: LiveCleanupError? = nil,
            confirmError: LiveCleanupError? = nil,
            beforeMove: @escaping @Sendable () async -> Void = {}
        ) {
            self.allocatedBytes = allocatedBytes
            self.previewError = previewError
            self.confirmError = confirmError
            self.beforeMove = beforeMove
        }

        func reserve() -> Bool {
            state.reservations += 1
            return true
        }

        func prepare() throws -> AutoCleanupExecutor.Candidate {
            state.previews += 1
            if let previewError { throw previewError }
            return AutoCleanupExecutor.Candidate(allocatedBytes: allocatedBytes) { authorized in
                try await self.move(authorized)
            }
        }

        private func move(_ authorized: AutoCleanupExecutor.Authorization) async throws -> Int64 {
            if let confirmError { throw confirmError }
            await beforeMove()
            guard authorized() else { throw CancellationError() }
            state.moves += 1
            return allocatedBytes
        }

        func counts() -> Counts { state }
    }

    private final class Toggle: @unchecked Sendable {
        private let lock = NSLock()
        private var enabled = true

        func disable() { lock.withLock { enabled = false } }
        func permits() -> Bool { lock.withLock { enabled } }
    }

    private actor Pause {
        private var continuation: CheckedContinuation<Void, Never>?
        private var arrival: CheckedContinuation<Void, Never>?

        func enter() async {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                arrival?.resume()
                arrival = nil
            }
        }

        func waitForEntry() async {
            if continuation == nil { await withCheckedContinuation { arrival = $0 } }
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }
}
