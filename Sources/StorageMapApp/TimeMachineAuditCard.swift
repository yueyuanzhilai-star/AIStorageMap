import AppKit
import StorageCore
import SwiftUI

struct TimeMachineAuditCard: View {
    let report: ScanReport
    let isDemoMode: Bool
    let compact: Bool
    let onSelectApp: (String) -> Void

    @State private var audit: TimeMachineAuditReport?
    @State private var isLoading = false
    @State private var showExposedList = false
    @State private var copiedTargetID: String?

    private var taskKey: String {
        "\(isDemoMode)-\(report.totalAllocatedBytes)-\(report.apps.count)-\(report.elapsed)"
    }

    var body: some View {
        Group {
            if let audit, !audit.items.isEmpty || audit.protectedSessionLocationCount > 0 {
                cardBody(audit)
            } else if isLoading {
                loadingBody
            }
        }
        .task(id: taskKey) {
            await loadAudit()
        }
    }

    private var loadingBody: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(StorageTheme.accent)
                .accessibilityHidden(true)
            Text(L10n.text("Checking Time Machine exclusions…"))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
    }

    private func cardBody(_ audit: TimeMachineAuditReport) -> some View {
        let hasExposed = !audit.exposedItems.isEmpty

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 9) {
                StorageGlyph(
                    symbol: "clock.arrow.circlepath",
                    tint: hasExposed ? StorageTheme.warning : StorageTheme.success,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Time Machine Backup Audit"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Checks if re-downloadable AI models & caches are included in Time Machine backups. Sessions stay protected."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Text(L10n.text("0 B freed · Read-only"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StorageTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StorageTheme.accentWash, in: Capsule())
            }

            kpiStrip(audit)

            if audit.exposedItems.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.success)
                        .accessibilityHidden(true)
                    Text(L10n.text("All large AI model and cache folders are already excluded from Time Machine backups."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                exposedDisclosure(audit)
                if let script = audit.recommendedCommandsScript {
                    batchCopyFooter(script: script)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-time-machine-audit")
    }

    @ViewBuilder
    private func kpiStrip(_ audit: TimeMachineAuditReport) -> some View {
        let cells = Group {
            metricCell(
                title: L10n.text("Exposed to Backup"),
                primary: storageSize(audit.exposedAllocatedBytes),
                secondary: L10n.text("%lld locations", Int64(audit.exposedLocationCount)),
                tint: audit.exposedLocationCount > 0 ? StorageTheme.warning : StorageTheme.success
            )
            metricCell(
                title: L10n.text("Already Excluded"),
                primary: storageSize(audit.excludedAllocatedBytes),
                secondary: L10n.text("%lld locations", Int64(audit.excludedLocationCount)),
                tint: StorageTheme.accent
            )
            metricCell(
                title: L10n.text("Sessions Protected"),
                primary: "\(audit.protectedSessionLocationCount)",
                secondary: L10n.text("Never recommended"),
                tint: StorageTheme.ink
            )
        }

        if compact {
            VStack(spacing: 8) { cells }
        } else {
            HStack(spacing: 10) { cells }
        }
    }

    private func metricCell(title: String, primary: String, secondary: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(StorageTheme.muted)
                .lineLimit(1)
            Text(primary)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(secondary)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(StorageTheme.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(StorageTheme.raised.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func exposedDisclosure(_ audit: TimeMachineAuditReport) -> some View {
        let visible = Array(audit.exposedItems.prefix(8))
        return DisclosureGroup(isExpanded: $showExposedList) {
            VStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            onSelectApp(item.appID)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(StorageTheme.appTint(item.appID))
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    Text(item.appName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StorageTheme.ink)
                                        .lineLimit(1)
                                    Text("·")
                                        .font(.caption2)
                                        .foregroundStyle(StorageTheme.muted.opacity(0.7))
                                    Text(item.category.displayName)
                                        .font(.caption2)
                                        .foregroundStyle(StorageTheme.muted)
                                        .lineLimit(1)
                                }
                                Text(verbatim: item.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(StorageTheme.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(L10n.text("Open storage details"))
                        .accessibilityIdentifier("overview-tm-item-\(index)")

                        Text(storageSize(item.allocatedBytes))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(StorageTheme.warning)
                            .fixedSize()

                        if let command = item.recommendedCommand {
                            Button {
                                copyText(command, id: item.id)
                            } label: {
                                Label(
                                    copiedTargetID == item.id ? L10n.text("Copied") : L10n.text("Copy"),
                                    systemImage: copiedTargetID == item.id ? "checkmark" : "doc.on.doc"
                                )
                            }
                            .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                            .help(command)
                            .accessibilityIdentifier("overview-tm-copy-\(index)")
                        }
                    }
                    .padding(.vertical, 6.5)
                    .padding(.horizontal, 8)

                    if index < visible.count - 1 {
                        Rectangle()
                            .fill(StorageTheme.border.opacity(0.55))
                            .frame(height: 1)
                            .padding(.horizontal, 8)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(.top, 6)
            .background(StorageTheme.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(StorageTheme.border.opacity(0.75), lineWidth: 0.85)
                    .allowsHitTesting(false)
            }
        } label: {
            Text(L10n.text("Exposed AI Folders (%lld)", Int64(audit.exposedItems.count)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(StorageTheme.warning)
        }
        .tint(StorageTheme.warning)
    }

    private func batchCopyFooter(script: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                footerCaption
                Spacer(minLength: 6)
                copyAllButton(script: script)
            }
            VStack(alignment: .leading, spacing: 8) {
                footerCaption
                copyAllButton(script: script)
            }
        }
    }

    private var footerCaption: some View {
        Text(L10n.text("Run in Terminal to exclude re-downloadable folders without touching files."))
            .font(.caption2)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func copyAllButton(script: String) -> some View {
        let isCopied = copiedTargetID == "all"
        return Button {
            copyText(script, id: "all")
        } label: {
            Label(
                isCopied ? L10n.text("Copied") : L10n.text("Copy All tmutil Commands"),
                systemImage: isCopied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        .fixedSize()
        .accessibilityIdentifier("overview-tm-copy-all")
    }

    private func copyText(_ text: String, id: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copiedTargetID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedTargetID == id {
                copiedTargetID = nil
            }
        }
    }

    private func loadAudit() async {
        if isDemoMode {
            audit = TimeMachineAuditReport.demo()
            isLoading = false
            return
        }
        isLoading = true
        let snapshot = report
        let fetched = await Task.detached(priority: .userInitiated) {
            TimeMachineAuditor().audit(report: snapshot)
        }.value
        audit = fetched
        isLoading = false
    }
}
