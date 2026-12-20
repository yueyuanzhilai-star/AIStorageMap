import AppKit
import StorageCore
import SwiftUI

struct RuntimeVersionAuditCard: View {
    let report: ScanReport
    let isDemoMode: Bool
    let compact: Bool

    @State private var audit: RuntimeVersionAuditReport?
    @State private var isLoading = false
    @State private var showItems = false
    @State private var showAllItems = false
    @State private var copiedTargetID: String?

    private var taskKey: String {
        "\(isDemoMode)-\(report.totalAllocatedBytes)-\(report.apps.count)-\(report.elapsed)"
    }

    var body: some View {
        Group {
            if let audit, !audit.items.isEmpty {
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
            Text(L10n.text("Auditing AI runtime & auto-updater versions…"))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
    }

    private func cardBody(_ audit: RuntimeVersionAuditReport) -> some View {
        let hasReviewable = audit.reviewableCount > 0

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 9) {
                StorageGlyph(
                    symbol: "arrow.triangle.2.circlepath",
                    tint: hasReviewable ? StorageTheme.warning : StorageTheme.success,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("AI Runtime & Auto-Updater Audit"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Finds accumulated Claude CLI binaries and Codex runtime/helper staging leftovers while protecting active processes and symlinks."))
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

            if audit.protectedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("%lld active, running, newest, or recent (<24h) runtime copies are protected and excluded from inspection commands.", Int64(audit.protectedCount)))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !hasReviewable {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.success)
                        .accessibilityHidden(true)
                    Text(L10n.text("No stale CLI binaries or expired staging leftovers detected."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            itemsDisclosure(audit)

            footerActions(audit)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-runtime-version-audit")
    }

    @ViewBuilder
    private func kpiStrip(_ audit: RuntimeVersionAuditReport) -> some View {
        let cells = Group {
            metricCell(
                title: L10n.text("Staging Leftovers"),
                primary: storageSize(audit.stagingLeftoverAllocatedBytes),
                secondary: L10n.text("%lld items", Int64(audit.stagingLeftoverCount)),
                tint: audit.stagingLeftoverCount > 0 ? StorageTheme.warning : StorageTheme.success
            )
            metricCell(
                title: L10n.text("Stale CLI Versions"),
                primary: storageSize(audit.staleVersionAllocatedBytes),
                secondary: L10n.text("%lld items", Int64(audit.staleVersionCount)),
                tint: audit.staleVersionCount > 0 ? StorageTheme.warning : StorageTheme.accent
            )
            metricCell(
                title: L10n.text("Protected Runtimes"),
                primary: "\(audit.protectedCount)",
                secondary: storageSize(audit.protectedAllocatedBytes),
                tint: StorageTheme.ink
            )
        }

        if compact {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) { cells }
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

    private func itemsDisclosure(_ audit: RuntimeVersionAuditReport) -> some View {
        let visibleItems = showAllItems ? audit.items : Array(audit.items.prefix(10))
        let hasReviewable = audit.reviewableCount > 0

        return DisclosureGroup(isExpanded: $showItems) {
            VStack(alignment: .leading, spacing: 8) {
                if audit.items.count > 10 {
                    HStack {
                        Spacer(minLength: 4)
                        Button {
                            showAllItems.toggle()
                        } label: {
                            Text(showAllItems ? L10n.text("Show Less") : L10n.text("Show All"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(StorageTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }

                VStack(spacing: 0) {
                    ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                        runtimeRow(item, index: index)

                        if index < visibleItems.count - 1 {
                            Rectangle()
                                .fill(StorageTheme.border.opacity(0.55))
                                .frame(height: 1)
                                .padding(.horizontal, 8)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .background(StorageTheme.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StorageTheme.border.opacity(0.75), lineWidth: 0.85)
                        .allowsHitTesting(false)
                }
                .padding(.top, 4)
            }
        } label: {
            Text(L10n.text("Detected Runtimes & Versions (%lld)", Int64(audit.items.count)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(hasReviewable ? StorageTheme.warning : StorageTheme.accent)
        }
        .tint(hasReviewable ? StorageTheme.warning : StorageTheme.accent)
    }

    private func runtimeRow(_ item: RuntimeVersionItem, index: Int) -> some View {
        let badgeTint = tint(for: item.status)
        let ageLabel = item.ageHours >= 48 ? "\(item.ageHours / 24)d" : "\(item.ageHours)h"

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if item.isProtected {
                        Label(statusLabel(for: item.status), systemImage: "lock.shield.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(badgeTint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(badgeTint.opacity(0.14), in: Capsule())
                    } else {
                        Text(statusLabel(for: item.status))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(badgeTint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(badgeTint.opacity(0.14), in: Capsule())
                    }
                    Text(verbatim: item.source.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .lineLimit(1)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(StorageTheme.muted.opacity(0.7))
                    Text(verbatim: item.name)
                        .font(.caption)
                        .foregroundStyle(StorageTheme.ink)
                        .lineLimit(1)
                    if !compact {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(StorageTheme.muted.opacity(0.7))
                        Text(verbatim: ageLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                            .lineLimit(1)
                    }
                }

                Text(verbatim: item.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(StorageTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(storageSize(item.allocatedBytes))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(item.isProtected ? StorageTheme.ink : StorageTheme.warning)
                .fixedSize()

            if !isDemoMode, !item.path.hasPrefix("~/…/") {
                Button {
                    let expanded = (item.path as NSString).expandingTildeInPath
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])
                } label: {
                    Image(systemName: "folder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                }
                .buttonStyle(.plain)
                .help(L10n.text("Show in Finder"))
                .accessibilityLabel(L10n.text("Show in Finder"))
                .accessibilityIdentifier("overview-runtime-reveal-\(index)")
            }

            if let command = item.inspectCommand {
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
                .accessibilityIdentifier("overview-runtime-copy-\(index)")
            }
        }
        .padding(.vertical, 6.5)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-runtime-item-\(index)")
    }

    private func footerActions(_ audit: RuntimeVersionAuditReport) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                footerCaption
                Spacer(minLength: 6)
                footerButtons(audit)
            }
            VStack(alignment: .leading, spacing: 8) {
                footerCaption
                footerButtons(audit)
            }
        }
    }

    private var footerCaption: some View {
        Text(L10n.text("Read-only audit — copy inspection commands or a Markdown summary for your coding agent. AI Storage Map never deletes runtimes."))
            .font(.caption2)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func footerButtons(_ audit: RuntimeVersionAuditReport) -> some View {
        HStack(spacing: 8) {
            if let script = audit.recommendedInspectScript {
                let isCopied = copiedTargetID == "inspect-all"
                Button {
                    copyText(script, id: "inspect-all")
                } label: {
                    Label(
                        isCopied ? L10n.text("Copied") : L10n.text("Copy Inspect Commands"),
                        systemImage: isCopied ? "checkmark" : "terminal"
                    )
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .fixedSize()
                .accessibilityIdentifier("overview-runtime-copy-inspect")
            }

            let isAgentCopied = copiedTargetID == "agent-markdown"
            Button {
                copyText(audit.agentMarkdownSummary, id: "agent-markdown")
            } label: {
                Label(
                    isAgentCopied ? L10n.text("Copied") : L10n.text("Copy Markdown for Agent"),
                    systemImage: isAgentCopied ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .fixedSize()
            .accessibilityIdentifier("overview-runtime-copy-agent-md")
        }
    }

    private func statusLabel(for status: RuntimeVersionStatus) -> String {
        switch status {
        case .activeSymlink: L10n.text("Active Symlink")
        case .inUse: L10n.text("In Use")
        case .latestVersion: L10n.text("Latest")
        case .recentStaging: L10n.text("Recent (<24h)")
        case .staleVersion: L10n.text("Stale Version")
        case .stagingLeftover: L10n.text("Staging Leftover")
        }
    }

    private func tint(for status: RuntimeVersionStatus) -> Color {
        switch status {
        case .activeSymlink, .inUse: StorageTheme.success
        case .latestVersion, .recentStaging: StorageTheme.accent
        case .staleVersion, .stagingLeftover: StorageTheme.warning
        }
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
            audit = RuntimeVersionAuditReport.demo()
            isLoading = false
            return
        }
        isLoading = true
        let fetched = await Task.detached(priority: .userInitiated) {
            RuntimeVersionAuditor().audit()
        }.value
        audit = fetched
        isLoading = false
    }
}
