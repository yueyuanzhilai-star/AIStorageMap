import Foundation
import StorageCore
import SwiftUI
import UserNotifications

enum DiskMonitorPreference {
    static let showsMenuBar = "showsStorageMenuBar"
}

struct DiskCapacity: Equatable {
    let total: Int64
    let available: Int64
    let availableForImportantUsage: Int64

    init(total: Int64, available: Int64, availableForImportantUsage: Int64? = nil) {
        self.total = total
        self.available = available
        let important = availableForImportantUsage ?? available
        self.availableForImportantUsage = min(total, max(available, important))
    }

    /// APFS purgeable space (local snapshots & evictable caches) that Finder counts as available.
    var purgeable: Int64 {
        max(0, availableForImportantUsage - available)
    }

    /// Show the APFS purgeable breakdown when purgeable space is at least 100 MiB.
    var hasSignificantPurgeable: Bool {
        purgeable >= 104_857_600
    }

    static func read() -> DiskCapacity? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let values = try? home.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity,
              total > 0, available >= 0, available <= total else { return nil }
        return DiskCapacity(
            total: Int64(total),
            available: Int64(available),
            availableForImportantUsage: values.volumeAvailableCapacityForImportantUsage
        )
    }
}

@MainActor
final class DiskGrowthAlerts {
    static let service = DiskGrowthNotifications(client: .init(
        checkPermission: { await SystemDiskGrowthNotifications.shared.permission() },
        requestPermission: { await SystemDiskGrowthNotifications.shared.requestPermission() },
        schedule: { await SystemDiskGrowthNotifications.shared.schedule($0) }
    ))

    func evaluate(history: StorageHistory, now: Date) async {
        let sampleDate = Date(timeIntervalSince1970: now.timeIntervalSince1970)
        await Self.service.evaluate(now: sampleDate) {
            guard let trend = try await history.trend(.day, relativeTo: sampleDate),
                  trend.current.recordedAt == sampleDate else { return nil }
            return trend
        }
    }
}

@MainActor
private final class SystemDiskGrowthNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SystemDiskGrowthNotifications()
    private let center: UNUserNotificationCenter?
    nonisolated private static let quietKey = "storageGrowthQuiet"

    override private init() {
        center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
        super.init()
        center?.delegate = self
    }

    func permission() async -> DiskGrowthPermission {
        guard let center else { return .unavailable }
        return await response(after: .seconds(8), fallback: .unavailable) { finish in
            center.getNotificationSettings { settings in
                switch settings.authorizationStatus {
                case .notDetermined: finish(.notDetermined)
                case .denied: finish(.denied)
                case .authorized: finish(.authorized)
                case .provisional, .ephemeral: finish(.quiet)
                @unknown default: finish(.unavailable)
                }
            }
        }
    }

    func requestPermission() async -> DiskGrowthPermission {
        guard let center else { return .unavailable }
        return await response(after: .seconds(60), fallback: .unavailable) { finish in
            center.requestAuthorization(options: [.alert]) { granted, error in
                finish(error == nil ? (granted ? .authorized : .denied) : .unavailable)
            }
        }
    }

    func schedule(_ alert: DiskGrowthAlert) async -> DiskGrowthDelivery {
        guard let center else { return .failed }
        let content = UNMutableNotificationContent()
        content.title = L10n.text("Storage Use Increased")
        content.body = L10n.text("Tracked apps use %@ more space than the previous day.", storageSize(alert.growthBytes))
        content.userInfo = [Self.quietKey: alert.quiet]
        let request = UNNotificationRequest(identifier: alert.identifier, content: content, trigger: nil)
        return await response(after: .seconds(8), fallback: .unconfirmed) { finish in
            center.add(request) { error in finish(error == nil ? .scheduled : .failed) }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard notification.request.identifier.hasPrefix("storage-growth-"),
              await DiskGrowthAlerts.service.enabled else { return [] }
        return notification.request.content.userInfo[Self.quietKey] as? Bool == true ? [.list] : [.banner, .list]
    }

    private func response<Value: Sendable>(
        after duration: Duration, fallback: Value, start: (@escaping @Sendable (Value) -> Void) -> Void
    ) async -> Value {
        await withCheckedContinuation { continuation in
            let reply = NotificationReply(continuation)
            reply.timeout = Task {
                do { try await Task.sleep(for: duration) } catch { return }
                reply.resolve(fallback)
            }
            start { value in Task { @MainActor in reply.resolve(value) } }
        }
    }
}

@MainActor
private final class NotificationReply<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?
    var timeout: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func resolve(_ value: Value) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        continuation.resume(returning: value)
    }
}

@MainActor
struct DiskMonitorMenu: View {
    @Environment(\.openWindow) private var openWindow
    let openTrends: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.text("Disk Monitor"), systemImage: "internaldrive")
                .font(.headline)
            if let capacity = DiskCapacity.read() {
                Text(L10n.text("%1$@ free of %2$@", storageSize(capacity.available), storageSize(capacity.total)))
                    .font(.subheadline)
                ProgressView(value: Double(capacity.total - capacity.available), total: Double(capacity.total))
                    .accessibilityLabel(L10n.text("Disk Usage"))
                if capacity.hasSignificantPurgeable {
                    Text(L10n.text("+%1$@ APFS purgeable (%2$@ Finder available)", storageSize(capacity.purgeable), storageSize(capacity.availableForImportantUsage)))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(L10n.text("Disk capacity is unavailable."))
                    .font(.subheadline)
            }

            Button(L10n.text("Storage Trends")) {
                openTrends()
                openWindow(id: "storage-map")
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("disk-menu-trends")
        }
        .padding(14)
        .frame(width: 250, alignment: .leading)
        .accessibilityIdentifier("disk-monitor-menu")
    }
}

@MainActor
struct DiskMonitorSettings: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(DiskMonitorPreference.showsMenuBar) private var showsMenuBar = false
    @ObservedObject private var alerts = DiskGrowthAlerts.service
    @State private var triedEnabling = false

    var body: some View {
        Form {
            Toggle(L10n.text("Show disk monitor in menu bar"), isOn: $showsMenuBar)
                .accessibilityIdentifier("settings-disk-menu")
            Toggle(L10n.text("Notify me about unusual storage growth"), isOn: Binding(
                get: { alerts.enabled },
                set: { updateAlerts($0) }
            ))
            .disabled(alerts.requesting)
            .accessibilityIdentifier("settings-growth-alerts")
            Text(L10n.text("Alerts require two comparable daily scans and at least 1 GB and 10% growth."))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let status { status.fixedSize(horizontal: false, vertical: true) }
        }
        .formStyle(.grouped)
        .frame(width: 450)
        .task { await alerts.refreshPermission() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await alerts.refreshPermission() } }
        }
    }

    private func updateAlerts(_ enabled: Bool) {
        triedEnabling = enabled
        if enabled {
            Task { await alerts.enable() }
        } else {
            alerts.disable()
        }
    }

    private var status: Text? {
        guard alerts.enabled || triedEnabling else { return nil }
        switch alerts.permission {
        case .denied:
            return feedback(L10n.text("Notifications are unavailable. Review notification access in System Settings."), warning: true)
        case .unavailable:
            return feedback(L10n.text("Notification access couldn’t be checked."), warning: true)
        case .notDetermined where alerts.enabled:
            return feedback(L10n.text("Turn alerts off and back on to request notification access."), warning: true)
        case .notDetermined, nil:
            return nil
        case .authorized, .quiet:
            switch alerts.delivery {
            case .failed:
                return feedback(L10n.text("The last storage alert couldn’t be scheduled."), warning: true)
            case .unconfirmed:
                return feedback(L10n.text("macOS hasn’t confirmed the last storage alert."), warning: true)
            case .scheduled, nil:
                if alerts.permission == .quiet {
                    return feedback(L10n.text("macOS delivers these alerts quietly to Notification Center."))
                }
                if let date = alerts.latestScheduled {
                    return feedback(L10n.text("Last alert scheduled %@.", date.formatted(date: .abbreviated, time: .shortened)))
                }
                return nil
            }
        }
    }

    private func feedback(_ message: String, warning: Bool = false) -> Text {
        Text(message).font(.caption).foregroundColor(warning ? StorageTheme.warning : StorageTheme.muted)
    }
}
