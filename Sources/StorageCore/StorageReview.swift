public enum StorageReviewGroup: String, CaseIterable, Sendable {
    /// A measured location matching a tested rule. The preview checks the exact cache.
    case candidate
    case keep
    case verify
}

public struct StorageReviewItem: Identifiable, Sendable {
    public var id: String { location.path }
    public let location: LocationUsage
    public let group: StorageReviewGroup
    public let cleanupTarget: LiveCleanupTarget?
    public let title: String
    public let reason: String
    public let nextStep: String
}

public enum StorageReview {
    public static func items(for app: AppUsage) -> [StorageReviewItem] {
        let targets = Dictionary(uniqueKeysWithValues: LiveCleanup.matchedTargets(for: app).map { ($0.location.path, $0.target) })
        return (app.locations ?? []).map { location in
            let target = targets[location.path]
            let advice = guidance(for: location, target: target)
            let cleanupTarget = advice.group == .candidate ? target : nil
            let indexedTarget = LiveCleanupTarget.indexedScanTarget(appID: app.id, path: location.path)
            let knownCacheName = location.hasIndexedShaderData == nil ? nil : indexedTarget?.displayName
            return StorageReviewItem(
                location: location,
                group: advice.group,
                cleanupTarget: cleanupTarget,
                title: cleanupTarget?.displayName ?? knownCacheName ?? title(for: location.role),
                reason: advice.reason,
                nextStep: advice.nextStep
            )
        }
    }

    private typealias Guidance = (group: StorageReviewGroup, reason: String, nextStep: String)

    private static func guidance(for location: LocationUsage, target: LiveCleanupTarget?) -> Guidance {
        // Protection takes precedence over scan coverage and overlap.
        switch location.role {
        case .workHistory, .coworkTaskData:
            return (
                .keep,
                L10n.text("May hold conversations, sessions, or work records."),
                L10n.text("Keep this location. Use the app's export option if available.")
            )
        case .coworkRuntime:
            return (
                .keep,
                L10n.text("Claude may need these virtual machine files to run local Cowork tasks."),
                L10n.text("Keep this location.")
            )
        case .appState:
            return (
                .keep,
                L10n.text("May hold credentials, settings, or other app data."),
                L10n.text("Keep this location.")
            )
        case .localModels:
            return (
                .keep,
                L10n.text("Local models may be needed for offline inference."),
                L10n.text("Keep models or manage them in the app.")
            )
        default:
            break
        }

        if location.status == .notScanned {
            return (
                .verify,
                L10n.text("This location was not scanned."),
                L10n.text("Check the scan status and try again.")
            )
        }
        if location.status != .complete || !location.issues.isEmpty {
            return (
                .verify,
                L10n.text("Some contents were not scanned."),
                L10n.text("Check the scan status and try again.")
            )
        }
        if location.skippedSymbolicLinkCount > 0 {
            return (
                .verify,
                L10n.text("Linked locations were skipped."),
                L10n.text("Keep this location until the links are understood.")
            )
        }
        if location.hasCountedElsewhere {
            return (
                .verify,
                L10n.text("Some storage was counted under another location."),
                L10n.text("Keep until the overlap is clear.")
            )
        }

        switch location.role {
        case .webResponseCache:
            return (
                .verify,
                L10n.text("Some saved web resources may be unavailable if the original source cannot be reached."),
                L10n.text("Keep this cache if you need to open resources offline.")
            )
        case .systemCache, .componentCache:
            if location.hasIndexedShaderData == false {
                return (
                    .verify,
                    L10n.text("No graphics cache entries were detected."),
                    L10n.text("Check again if usage changes.")
                )
            }
            guard location.allocatedBytes > 0 else {
                return (
                    .verify,
                    L10n.text("No allocated space was measured here."),
                    L10n.text("Check again if usage changes.")
                )
            }
            switch target {
            case .some:
                return (
                    .candidate,
                    L10n.text("Matches a tested cleanup rule for this cache."),
                    L10n.text("Open Cleanup Preview to check the exact cache before confirming.")
                )
            case nil:
                return (
                    .verify,
                    L10n.text("No verified cleanup rule matches this location."),
                    L10n.text("Check the app's settings or help for cache guidance.")
                )
            }
        case .temporary:
            return (
                .verify,
                L10n.text("Temporary files can still be used by active tasks."),
                L10n.text("Check whether the app still uses this location.")
            )
        case .diagnosticLog:
            return (
                .verify,
                L10n.text("Logs may help diagnose app problems."),
                L10n.text("Check the app's log retention options.")
            )
        case .runtime:
            return (
                .verify,
                L10n.text("The app may need these files to run."),
                L10n.text("Check the app's runtime requirements.")
            )
        default:
            return (
                .verify,
                L10n.text("The purpose of this location is not confirmed."),
                L10n.text("Keep until its use is verified.")
            )
        }
    }

    private static func title(for role: StorageRole) -> String {
        switch role {
        case .systemCache: L10n.text("App Cache")
        case .componentCache: L10n.text("Component Cache")
        case .webResponseCache: L10n.text("Web Resource Cache")
        case .temporary: L10n.text("Temporary Files")
        case .diagnosticLog: L10n.text("Logs")
        case .workHistory: L10n.text("Sessions and work history")
        case .appState: L10n.text("App data")
        case .runtime: L10n.text("Runtime environment")
        case .coworkRuntime: L10n.text("Cowork Runtime")
        case .coworkTaskData: L10n.text("Cowork Task Data")
        case .localModels: L10n.text("Local models")
        case .unclassified: L10n.text("Other data")
        }
    }
}
