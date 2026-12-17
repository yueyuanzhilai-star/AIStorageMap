import Foundation
import StorageCore

let targets = AppDiscovery().discover()
let report = StorageScanner().scan(targets)

if report.apps.isEmpty {
    print(L10n.text("No supported apps found."))
}

for app in report.apps {
    let usage = app.scannedRootCount > 0
        ? L10n.text("%1$lld B on disk (estimate) / %2$lld B of file data", app.allocatedBytes, app.bytes)
        : L10n.text("Not Scanned")
    print(L10n.text(
        "%1$@ | %2$@ | %3$@ | %4$@ | Locations scanned: %5$lld | Notes: %6$lld",
        app.name, app.version ?? L10n.text("Version unknown"), usage, coverageLabel(app.status),
        Int64(app.scannedRootCount), Int64(app.issues.count)
    ))
}

print(L10n.text(
    "Totals: %1$lld B on disk (estimate) / %2$lld B of file data | %3$.3f s",
    report.totalAllocatedBytes, report.totalBytes, report.elapsed
))

private func coverageLabel(_ status: ScanCoverage) -> String {
    switch status {
    case .complete: L10n.text("Complete")
    case .partial: L10n.text("Partially Scanned")
    case .notScanned: L10n.text("Not Scanned")
    }
}
