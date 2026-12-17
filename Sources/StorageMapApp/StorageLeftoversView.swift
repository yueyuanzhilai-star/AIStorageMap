import AppKit
import Darwin
import StorageCore
import SwiftUI

struct StorageLeftoversView: View {
    let report: ScanReport?
    var isScanning = false
    let onScan: () -> Void
    let onSelectApp: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Text(L10n.text("This read-only review measures known folders. It checks apps and aliases in /Applications and ~/Applications."))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if isScanning {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                        Text(L10n.text("Scanning only accessible locations."))
                            .font(.callout)
                            .foregroundStyle(StorageTheme.muted)
                    }
                } else if let report {
                    results(report)
                } else {
                    notice(L10n.text("Scan to review possible leftovers."), symbol: "magnifyingglass")
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("storage-leftovers")
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                title.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                scanButton.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 10) {
                title
                scanButton
            }
        }
    }

    private var title: some View {
        Text(L10n.text("Possible Leftovers"))
            .font(.system(size: 28, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var scanButton: some View {
        Button(action: onScan) {
            if isScanning {
                Label(L10n.text("Scanning Apps"), systemImage: "magnifyingglass")
            } else if report == nil {
                Label(L10n.text("Start Scan"), systemImage: "magnifyingglass")
            } else {
                Label(L10n.text("Scan Again"), systemImage: "arrow.clockwise")
            }
        }
        .buttonStyle(StorageButtonStyle(.primary, compact: true))
        .disabled(isScanning)
        .accessibilityIdentifier("storage-leftovers-scan")
    }

    private func results(_ report: ScanReport) -> some View {
        let possible = report.apps.filter { $0.desktopInstallation == .bundleNotFoundInApplications }
        let measured = possible.filter(\.isMeasuredDesktopLeftover).sorted {
            if $0.desktopLeftoverAllocatedBytes != $1.desktopLeftoverAllocatedBytes {
                return $0.desktopLeftoverAllocatedBytes > $1.desktopLeftoverAllocatedBytes
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let unverified = report.apps.filter { app in
            app.desktopInstallation == nil && app.locations?.contains { $0.isDesktopLeftoverRoot == true } == true
        }
        return VStack(alignment: .leading, spacing: 10) {
            if report.cancelled || possible.contains(where: { app in
                app.desktopLeftoverLocations.isEmpty ? app.status != .complete :
                    app.desktopLeftoverLocations.contains { $0.status != .complete }
            }) {
                notice(L10n.text("Only scanned locations are included."), symbol: "exclamationmark.triangle")
            }
            if measured.isEmpty && unverified.isEmpty {
                notice(L10n.text("No possible leftovers with measured disk use."), symbol: "archivebox")
            } else if !measured.isEmpty {
                Text(L10n.text("Desktop data without a matching bundle"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                ForEach(measured, id: \.id, content: row)
            }
            if !unverified.isEmpty {
                notice(L10n.text("Some installations could not be checked. Open storage details to review measured data."), symbol: "exclamationmark.triangle")
                    .accessibilityIdentifier("storage-leftovers-bundles-unverified")
                ForEach(sortedApps(unverified), id: \.id) { app in
                    Button(app.name) { onSelectApp(app.id) }
                        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                        .accessibilityHint(L10n.text("Open storage details"))
                        .accessibilityIdentifier("storage-leftovers-unverified-\(app.id)")
                }
            }
        }
    }

    private func row(_ app: AppUsage) -> some View {
        let folders = app.desktopLeftoverLocations
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                onSelectApp(app.id)
            } label: {
                HStack(spacing: 10) {
                    AppStorageGlyph(appID: app.id, size: 34)
                    Text(app.name)
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(storageSize(app.desktopLeftoverAllocatedBytes))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .fixedSize()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.muted)
                        .accessibilityHidden(true)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StorageRowStyle())
            .help(L10n.text("Open storage details"))
            .accessibilityHint(L10n.text("Open storage details"))
            .accessibilityIdentifier("storage-leftovers-app-\(app.id)")

            if !folders.isEmpty {
                Divider().padding(.horizontal, 13)
                DisclosureGroup(L10n.text("Known folders")) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(folders, content: folder)
                    }
                    .padding(.top, 10)
                }
                .font(.callout)
                .padding(13)
                .accessibilityIdentifier("storage-leftovers-folders-\(app.id)")
            }
        }
        .storagePanel()
    }

    private func folder(_ location: LocationUsage) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(location.category.displayName)
                Text(location.path)
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if location.role == .appState {
                    Text(L10n.text("Keep this location."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
                Button(L10n.text("Show in Finder")) {
                    revealInFinder(location.path)
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .accessibilityIdentifier("storage-leftovers-reveal-\(location.path)")
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                if location.status == .notScanned {
                    Text(L10n.text("Not Scanned"))
                        .foregroundStyle(StorageTheme.warning)
                } else {
                    Text(storageSize(location.allocatedBytes)).monospacedDigit()
                    if location.status == .partial {
                        Text(L10n.text("Scan Incomplete"))
                            .foregroundStyle(StorageTheme.warning)
                    }
                    if location.hasCountedElsewhere {
                        Text(L10n.text("Counted Elsewhere"))
                            .foregroundStyle(StorageTheme.muted)
                    }
                }
            }
            .font(.caption)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func revealInFinder(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) != mode_t(S_IFLNK) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func notice(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .storagePanel()
    }
}
