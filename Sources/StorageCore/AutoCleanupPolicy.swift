import Foundation

public struct AutoCleanupRule: Identifiable, Equatable, Sendable {
    public let id: String
    public let appName: String
    public let appVersion: String
    public let cacheName: String
    let target: LiveCleanupTarget
}

public struct AutoCleanupSchedule: Codable, Equatable, Sendable {
    public static let suggested = AutoCleanupSchedule(hour: 9, minute: 0, minimumMegabytes: 100)

    public let hour: Int
    public let minute: Int
    public let minimumMegabytes: Int64

    public init(hour: Int, minute: Int, minimumMegabytes: Int64) {
        self.hour = hour
        self.minute = minute
        self.minimumMegabytes = minimumMegabytes
    }

    public var minimumBytes: Int64? {
        guard (0...23).contains(hour), (0...59).contains(minute), minimumMegabytes > 0 else { return nil }
        let (bytes, overflow) = minimumMegabytes.multipliedReportingOverflow(by: 1_000_000)
        return overflow ? nil : bytes
    }
}

public struct AutoCleanupPolicy: Codable, Equatable, Sendable {
    public let id: UUID
    public let approvedRuleID: String
    public let schedule: AutoCleanupSchedule
    public let approvedAt: Date
    public private(set) var lastCheck: AutoCleanupCheck?

    public init(approving ruleID: String, schedule: AutoCleanupSchedule, at date: Date = Date()) {
        id = UUID()
        approvedRuleID = ruleID
        self.schedule = schedule
        approvedAt = date
    }

    public func isDue(at date: Date, calendar: Calendar, matching ruleID: String) -> Bool {
        guard ruleID == approvedRuleID, schedule.minimumBytes != nil, date >= approvedAt,
              lastCheck.map({ date > $0.date && !calendar.isDate($0.date, inSameDayAs: date) }) ?? true else {
            return false
        }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = time.hour, let minute = time.minute else { return false }
        return hour * 60 + minute >= schedule.hour * 60 + schedule.minute
    }

    public mutating func record(_ check: AutoCleanupCheck) {
        lastCheck = check
    }
}

public struct AutoCleanupCheck: Codable, Equatable, Sendable {
    public let date: Date
    public let outcome: AutoCleanupOutcome

    public init(date: Date, outcome: AutoCleanupOutcome) {
        self.date = date
        self.outcome = outcome
    }
}

public enum AutoCleanupOutcome: Codable, Equatable, Sendable {
    case started, held(Int64), belowMinimum, recoveryOccupied, claudeRunning, applicationRunning, noCache, unsupportedBuild, unavailable
}

public actor AutoCleanupExecutor {
    public typealias Authorization = @Sendable () -> Bool

    struct Candidate: Sendable {
        let allocatedBytes: Int64
        let moveToRecovery: @Sendable (@escaping Authorization) async throws -> Int64
    }

    private let ruleIDs: Set<String>
    private let prepare: @Sendable (String) async throws -> Candidate
    private var running = false

    public init() {
        self.init(cleanup: LiveCleanup())
    }

    init(cleanup: LiveCleanup) {
        let rules = Dictionary(uniqueKeysWithValues: LiveCleanup.automaticRules.map { ($0.id, $0.target) })
        self.init(ruleIDs: Set(rules.keys)) { ruleID in
            guard let target = rules[ruleID] else { throw LiveCleanupError.previewExpired }
            let plan = try await cleanup.preview(target, requiresEmptyRecovery: true)
            return Candidate(allocatedBytes: plan.estimatedBytes) { authorized in
                let recovery = try await cleanup.confirm(plan, requiresEmptyRecovery: true, authorization: authorized)
                return recovery.estimatedBytes
            }
        }
    }

    init(ruleID: String, prepare: @escaping @Sendable () async throws -> Candidate) {
        self.init(ruleIDs: [ruleID]) { _ in try await prepare() }
    }

    private init(ruleIDs: Set<String>, prepare: @escaping @Sendable (String) async throws -> Candidate) {
        self.ruleIDs = ruleIDs
        self.prepare = prepare
    }

    /// Runs the consented check and only stages the current verified snapshot. The owner
    /// reserves and persists the daily check before this can reach a filesystem operation.
    public func check(
        _ policy: AutoCleanupPolicy?,
        at date: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        authorized: @escaping Authorization,
        reserve: @Sendable () async -> Bool
    ) async -> AutoCleanupOutcome? {
        guard !running, let policy, ruleIDs.contains(policy.approvedRuleID) else { return nil }
        let ruleID = policy.approvedRuleID
        guard policy.isDue(at: date, calendar: calendar, matching: ruleID),
              let minimumBytes = policy.schedule.minimumBytes, authorized(), !Task.isCancelled else { return nil }
        running = true
        defer { running = false }
        let isStillAuthorized: Authorization = { authorized() && !Task.isCancelled }
        guard await reserve(), isStillAuthorized() else { return nil }

        do {
            let candidate = try await prepare(ruleID)
            guard isStillAuthorized() else { return nil }
            guard candidate.allocatedBytes >= minimumBytes else { return .belowMinimum }
            return .held(try await candidate.moveToRecovery(isStillAuthorized))
        } catch is CancellationError {
            return nil
        } catch let error as LiveCleanupError {
            guard isStillAuthorized() else { return nil }
            switch error {
            case .unsupportedBuild: return .unsupportedBuild
            case .appRunning: return .applicationRunning
            case .recoveryExists, .releaseStarted: return .recoveryOccupied
            case .nothingToClean: return .noCache
            default: return .unavailable
            }
        } catch {
            return isStillAuthorized() ? .unavailable : nil
        }
    }
}
