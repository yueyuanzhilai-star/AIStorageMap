import Foundation
import StorageCore

@MainActor
enum ReportExport {
    typealias Mode = ReportStore.Mode
    static let store = ReportStore()

    static func save(_ report: ScanReport, mode: Mode = .standard) throws -> URL {
        try store.save(contents(report, mode: mode), mode: mode, protectedPaths: report.apps.flatMap(\.rootPaths))
    }

    static func contents(_ report: ScanReport, mode: Mode = .standard) -> String {
        var lines = [
            mode == .anonymized ? L10n.text("Anonymized Storage Report") : L10n.text("Storage Report"),
            L10n.text("Read-only scan · Duration: %@", scanDuration(report.elapsed))
        ]

        if report.apps.contains(where: { $0.status != .notScanned }) {
            lines.append(L10n.text("Estimated disk usage: %@", storageSize(report.totalAllocatedBytes)))
            lines.append(L10n.text("File size: %@", storageSize(report.totalBytes)))
        } else {
            lines.append(L10n.text("No storage measured."))
        }

        lines.append(L10n.text("Allocated space is estimated and may include shared disk blocks."))
        if report.cancelled {
            lines.append(L10n.text("Scan cancelled. Results may be incomplete."))
        } else if report.hasIncompleteCoverage {
            lines.append(L10n.text("Some locations were skipped. Totals reflect scanned locations only."))
        }

        for (offset, app) in sortedApps(report.apps).enumerated() {
            lines.append("")
            if mode == .anonymized {
                lines.append(L10n.text("App %lld", Int64(offset + 1)))
            } else {
                lines.append(printable(app.name))
            }
            if mode == .standard, let version = app.version {
                lines.append("  " + L10n.text("Version %@", printable(version)))
            }

            switch app.status {
            case .notScanned:
                lines.append("  " + L10n.text("Not Scanned"))
            case .partial:
                lines.append("  " + L10n.text("Partially Scanned"))
            case .complete:
                break
            }

            if app.status != .notScanned {
                lines.append("  " + L10n.text("Disk usage: %1$@ · File size: %2$@", storageSize(app.allocatedBytes), storageSize(app.bytes)))
                if app.hasSharedStorage { lines.append("  " + L10n.text("Shared files are counted once.")) }
                for usage in app.categories.sorted(by: { $0.allocatedBytes > $1.allocatedBytes }) {
                    lines.append("  " + L10n.text("%1$@ · Disk: %2$@ · File: %3$@", usage.category.displayName, storageSize(usage.allocatedBytes), storageSize(usage.bytes)))
                }
            }

            if mode == .standard {
                lines.append(contentsOf: reviewLines(for: app))
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func reviewLines(for app: AppUsage) -> [String] {
        let items = StorageReview.items(for: app)
        guard !items.isEmpty else { return [] }
        let cleanupAvailable = LiveCleanup.supports(app)
        var lines = [
            "  " + L10n.text("Location Review"),
            "  " + (cleanupAvailable ? L10n.text("Verified Cache Cleanup Available") : L10n.text("No verified cleanup items")),
            "  " + L10n.text("Sizes show measured disk usage. Reclaimable space is unverified.")
        ]
        for group in StorageReviewGroup.allCases {
            let members = items.filter { $0.group == group }
            guard !members.isEmpty else { continue }
            let heading: String
            switch group {
            case .candidate: heading = L10n.text("Ready to Preview")
            case .keep: heading = L10n.text("Recommended to Keep")
            case .verify: heading = L10n.text("Needs Verification")
            }
            lines.append("  " + heading)
            for item in members {
                let location = item.location
                if location.status == .notScanned {
                    lines.append("    " + printable(item.title) + " · " + L10n.text("Not Scanned"))
                } else if location.hasCountedElsewhere && location.allocatedBytes == 0 && location.bytes == 0 {
                    lines.append("    " + printable(item.title) + " · " + L10n.text("Shared files are counted once."))
                } else {
                    var summary = "    " + printable(item.title) + " · " + storageSize(location.allocatedBytes)
                    if location.status == .partial { summary += " · " + L10n.text("Partially Scanned") }
                    lines.append(summary)
                }
                lines.append("      " + item.reason)
                lines.append("      " + item.nextStep)
            }
        }
        return lines
    }

    private static func printable(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(scalars).prefix(120))
    }
}
