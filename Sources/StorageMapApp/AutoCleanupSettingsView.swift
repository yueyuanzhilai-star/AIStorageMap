import CoreGraphics
import Foundation
import StorageCore
import SwiftUI

@MainActor
final class AutoCleanupController: ObservableObject {
    @Published private(set) var policy: AutoCleanupPolicy?
    @Published private(set) var isChecking = false
    let rules = LiveCleanup.automaticRules

    private static let preferenceKey = "automaticCleanupPolicy.v1"
    private let defaults = UserDefaults.standard
    private let consent = AutoCleanupConsentGate()
    private let executor = AutoCleanupExecutor()
    private var monitoring = false

    var isEnabled: Bool {
        guard let policy else { return false }
        return approvedRule != nil && policy.schedule.minimumBytes != nil
    }

    var approvedRule: AutoCleanupRule? {
        rules.first { $0.id == policy?.approvedRuleID }
    }

    init() {
        if let saved = defaults.data(forKey: Self.preferenceKey) {
            policy = try? JSONDecoder().decode(AutoCleanupPolicy.self, from: saved)
        }
        if isEnabled { consent.replace(with: policy?.id) }
    }

    func approve(_ schedule: AutoCleanupSchedule, ruleID: String) {
        guard schedule.minimumBytes != nil, rules.contains(where: { $0.id == ruleID }),
              !isEnabled || policy?.schedule != schedule || policy?.approvedRuleID != ruleID else { return }
        let new = AutoCleanupPolicy(approving: ruleID, schedule: schedule)
        persist(new)
    }

    func turnOff() {
        // Invalidate a pending worker before changing its visible settings or disk preferences.
        consent.replace(with: nil)
        defaults.removeObject(forKey: Self.preferenceKey)
        policy = nil
    }

    func monitor(
        shouldDefer: @escaping @MainActor () -> Bool,
        onStaged: @escaping @MainActor () -> Void
    ) async {
        guard !monitoring else { return }
        monitoring = true
        defer { monitoring = false }

        while !Task.isCancelled {
            if isEnabled, let policy, !shouldDefer(), Self.isIdle() {
                await check(policy, shouldDefer: shouldDefer, onStaged: onStaged)
            }
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
        }
    }

    private func check(
        _ previous: AutoCleanupPolicy,
        shouldDefer: @escaping @MainActor () -> Bool,
        onStaged: @MainActor () -> Void
    ) async {
        defer { isChecking = false }
        let date = Date()
        let consent = self.consent
        let id = previous.id
        let outcome = await executor.check(previous, at: date, authorized: {
            consent.allows(id) && Self.isIdle()
        }, reserve: { [weak self] in
            await self?.reserve(id, date: date, shouldDefer: shouldDefer) ?? false
        })

        if policy?.id == id, policy?.lastCheck == AutoCleanupCheck(date: date, outcome: .started) {
            var updated = previous
            if let outcome { updated.record(AutoCleanupCheck(date: date, outcome: outcome)) }
            persist(updated)
        }
        if case .held = outcome { onStaged() }
    }

    private func reserve(_ id: UUID, date: Date, shouldDefer: @MainActor () -> Bool) -> Bool {
        guard var policy, policy.id == id, isEnabled, !shouldDefer(), Self.isIdle(), !Task.isCancelled else {
            return false
        }
        policy.record(AutoCleanupCheck(date: date, outcome: .started))
        let saved = persist(policy)
        isChecking = saved
        return saved
    }

    @discardableResult
    private func persist(_ policy: AutoCleanupPolicy) -> Bool {
        guard let encoded = try? JSONEncoder().encode(policy) else { return false }
        consent.replace(with: policy.id)
        defaults.set(encoded, forKey: Self.preferenceKey)
        self.policy = policy
        return true
    }

    private nonisolated static func isIdle() -> Bool {
        // Core Graphics' all-input-events sentinel needs no access to the events themselves.
        guard let allInput = CGEventType(rawValue: UInt32.max) else { return false }
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: allInput)
        return seconds.isFinite && seconds >= 30
    }
}

private final class AutoCleanupConsentGate: @unchecked Sendable {
    private let lock = NSLock()
    private var policyID: UUID?

    func replace(with policyID: UUID?) {
        lock.withLock { self.policyID = policyID }
    }

    func allows(_ policyID: UUID) -> Bool {
        lock.withLock { self.policyID == policyID }
    }
}

@MainActor
struct AutoCleanupSettingsView: View {
    private struct Approval {
        let rule: AutoCleanupRule
        let schedule: AutoCleanupSchedule
    }

    @ObservedObject var controller: AutoCleanupController
    @State private var scheduledTime = Date()
    @State private var minimumMegabytes = ""
    @State private var selectedRuleID = LiveCleanup.automaticRuleID
    @State private var pendingApproval: Approval?
    @State private var reviewPresented = false

    var body: some View {
        Form {
            Section {
                Picker(L10n.text("Cache to Check"), selection: $selectedRuleID) {
                    ForEach(controller.rules) { rule in
                        Text(ruleName(rule)).tag(rule.id)
                    }
                }
                    .accessibilityIdentifier("automatic-cleanup-rule")
                Text(L10n.text("Checks once per day after the scheduled time while AI Storage Map is open and your Mac is idle."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.text("The selected app must be closed and Recovery must be empty. Moving a cache to Recovery keeps it available to restore."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                DatePicker(L10n.text("Daily After"), selection: $scheduledTime, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("automatic-cleanup-time")
                TextField(L10n.text("Minimum Size (MB)"), text: $minimumMegabytes)
                    .accessibilityIdentifier("automatic-cleanup-threshold")

                HStack {
                    Button(L10n.text("Review Schedule")) { review() }
                        .buttonStyle(StorageButtonStyle(.primary, compact: true))
                        .disabled(draft == nil || (controller.isEnabled && draft == controller.policy?.schedule &&
                            selectedRuleID == controller.policy?.approvedRuleID))
                        .accessibilityIdentifier("review-automatic-cleanup")
                    if controller.isEnabled {
                        Button(L10n.text("Turn Off")) { controller.turnOff() }
                            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                            .accessibilityIdentifier("turn-off-automatic-cleanup")
                    }
                }
            }
            Section {
                Label(
                    controller.isEnabled ? L10n.text("Automatic cleanup is on.") : L10n.text("Automatic cleanup is off."),
                    systemImage: controller.isEnabled ? "checkmark.circle" : "pause.circle"
                )
                .foregroundStyle(controller.isEnabled ? StorageTheme.success : StorageTheme.muted)
                .accessibilityIdentifier("automatic-cleanup-status")
                if let policy = controller.policy {
                    if controller.isEnabled, let rule = controller.approvedRule {
                        Text(ruleName(rule))
                            .font(.caption.weight(.semibold))
                        Text(scheduleText(policy.schedule))
                            .font(.caption)
                            .foregroundStyle(StorageTheme.muted)
                        if let check = policy.lastCheck {
                            Text(L10n.text(
                                "%1$@ · %2$@", check.date.formatted(date: .abbreviated, time: .shortened),
                                outcomeText(check.outcome, rule: rule)
                            ))
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(L10n.text("Review the current rule to enable the schedule again."))
                            .font(.caption)
                            .foregroundStyle(StorageTheme.warning)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 450)
        .onAppear {
            selectedRuleID = controller.approvedRule?.id ?? LiveCleanup.automaticRuleID
            loadDraft(controller.policy?.schedule ?? .suggested)
        }
        .accessibilityIdentifier("automatic-cleanup-settings")
        .alert(L10n.text("Approve Automatic Cleanup?"), isPresented: $reviewPresented, presenting: pendingApproval) { approval in
            Button(L10n.text("Approve Schedule")) {
                controller.approve(approval.schedule, ruleID: approval.rule.id)
                pendingApproval = nil
            }
            Button(L10n.text("Cancel"), role: .cancel) { pendingApproval = nil }
        } message: { approval in
            Text(L10n.text(
                "%1$@\n%2$@\nAllow this schedule to move the cache into Recovery automatically. You decide when to release the space.",
                ruleName(approval.rule), scheduleText(approval.schedule)
            ))
        }
    }

    private func ruleName(_ rule: AutoCleanupRule) -> String {
        L10n.text("%1$@ · %2$@", rule.appName + " " + rule.appVersion, rule.cacheName)
    }

    private var draft: AutoCleanupSchedule? {
        let input = minimumMegabytes.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = input.compactMap { $0.wholeNumberValue }.filter { (0...9).contains($0) }
        guard digits.count == input.count, let threshold = Int64(digits.map(String.init).joined()) else { return nil }
        let time = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: scheduledTime)
        guard let hour = time.hour, let minute = time.minute else { return nil }
        let schedule = AutoCleanupSchedule(hour: hour, minute: minute, minimumMegabytes: threshold)
        return schedule.minimumBytes == nil ? nil : schedule
    }

    private func loadDraft(_ schedule: AutoCleanupSchedule) {
        scheduledTime = date(for: schedule)
        minimumMegabytes = String(schedule.minimumMegabytes)
    }

    private func date(for schedule: AutoCleanupSchedule) -> Date {
        Calendar.autoupdatingCurrent.nextDate(
            after: .now, matching: DateComponents(hour: schedule.hour, minute: schedule.minute), matchingPolicy: .strict
        ) ?? .now
    }

    private func scheduleText(_ schedule: AutoCleanupSchedule) -> String {
        L10n.text("After %1$@ · At least %2$@", date(for: schedule).formatted(date: .omitted, time: .shortened), storageSize(schedule.minimumBytes ?? 0))
    }

    private func review() {
        guard let draft, let rule = controller.rules.first(where: { $0.id == selectedRuleID }) else { return }
        pendingApproval = Approval(rule: rule, schedule: draft)
        reviewPresented = true
    }

    private func outcomeText(_ outcome: AutoCleanupOutcome, rule: AutoCleanupRule) -> String {
        switch outcome {
        case .started: controller.isChecking ? L10n.text("Check started") : L10n.text("The previous check was interrupted.")
        case .held(let bytes): L10n.text("Moved %@ to Recovery", storageSize(bytes))
        case .belowMinimum: L10n.text("Cache was below the minimum size")
        case .recoveryOccupied: L10n.text("Recovery already holds a cache")
        case .claudeRunning, .applicationRunning: L10n.text("%@ was still open", rule.appName)
        case .noCache: L10n.text("No verified cache was found")
        case .unsupportedBuild: L10n.text("This version of %@ is outside the verified cleanup scope.", rule.appName)
        case .unavailable: L10n.text("The cache could not be moved")
        }
    }
}
