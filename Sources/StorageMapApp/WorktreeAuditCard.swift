import AppKit
import StorageCore
import SwiftUI

struct WorktreeAuditCard: View {
    let report: ScanReport
    let isDemoMode: Bool
    let compact: Bool

    @State private var audit: WorktreeAuditReport?
    @State private var isLoading = false
    @State private var showWorktrees = false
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
            Text(L10n.text("Auditing AI agent git worktrees…"))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
    }

    private func cardBody(_ audit: WorktreeAuditReport) -> some View {
        let hasActionable = !audit.actionableItems.isEmpty

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 9) {
                StorageGlyph(
                    symbol: "arrow.triangle.branch",
                    tint: hasActionable ? StorageTheme.warning : StorageTheme.success,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("AI Agent Git Worktree Audit"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Finds orphaned or stale linked git worktrees across Codex, Claude Code, Cursor, Conductor, and Windsurf."))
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
                    Text(L10n.text("%lld worktrees protected (unpushed, detached HEAD, or locked) — omitted from cleanup commands.", Int64(audit.protectedCount)))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if audit.actionableItems.isEmpty && audit.protectedCount == 0 {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.success)
                        .accessibilityHidden(true)
                    Text(L10n.text("All detected AI agent worktrees are active and linked to existing repositories."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            worktreeDisclosure(audit)

            if let script = audit.recommendedCommandsScript {
                batchCopyFooter(script: script)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-worktree-audit")
    }

    @ViewBuilder
    private func kpiStrip(_ audit: WorktreeAuditReport) -> some View {
        let activeBytes = max(0, audit.totalAllocatedBytes - audit.orphanedAllocatedBytes - audit.staleAllocatedBytes)
        let cells = Group {
            metricCell(
                title: L10n.text("Orphaned Worktrees"),
                primary: storageSize(audit.orphanedAllocatedBytes),
                secondary: L10n.text("%lld worktrees", Int64(audit.orphanedCount)),
                tint: audit.orphanedCount > 0 ? StorageTheme.warning : StorageTheme.success
            )
            metricCell(
                title: L10n.text("Stale (30d+)"),
                primary: storageSize(audit.staleAllocatedBytes),
                secondary: L10n.text("%lld worktrees", Int64(audit.staleCount)),
                tint: audit.staleCount > 0 ? StorageTheme.warning : StorageTheme.accent
            )
            metricCell(
                title: L10n.text("Active Worktrees"),
                primary: "\(audit.activeCount)",
                secondary: storageSize(activeBytes),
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

    private func worktreeDisclosure(_ audit: WorktreeAuditReport) -> some View {
        let visible = Array(audit.items.prefix(10))
        let hasActionable = !audit.actionableItems.isEmpty
        return DisclosureGroup(isExpanded: $showWorktrees) {
            VStack(spacing: 0) {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                    worktreeRow(item, index: index)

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
            Text(L10n.text("Detected Worktrees (%lld)", Int64(audit.items.count)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(hasActionable ? StorageTheme.warning : StorageTheme.accent)
        }
        .tint(hasActionable ? StorageTheme.warning : StorageTheme.accent)
    }

    private func worktreeRow(_ item: WorktreeAuditItem, index: Int) -> some View {
        let statusTint = tint(for: item.status)
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(statusLabel(for: item.status))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(statusTint.opacity(0.14), in: Capsule())
                    if let protectionBadge = protectionBadgeText(for: item) {
                        Label(protectionBadge, systemImage: "lock.shield.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(StorageTheme.accent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(StorageTheme.accentWash, in: Capsule())
                    }
                    Text(verbatim: item.tool.displayName)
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
                        Text(L10n.text("%lldd inactive", Int64(item.inactiveDays)))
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

                if !item.heavyArtifactDirs.isEmpty || item.branch != nil {
                    HStack(spacing: 5) {
                        if let branch = item.branch {
                            Text(verbatim: branch)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(StorageTheme.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        ForEach(item.heavyArtifactDirs.prefix(3), id: \.self) { dir in
                            Text(verbatim: dir)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(StorageTheme.muted)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(StorageTheme.panel.opacity(0.85), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(storageSize(item.allocatedBytes))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(item.status == .active || item.isProtectedFromCleanup ? StorageTheme.ink : StorageTheme.warning)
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
                .accessibilityIdentifier("overview-wt-copy-\(index)")
            }
        }
        .padding(.vertical, 6.5)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-wt-item-\(index)")
    }

    private func protectionBadgeText(for item: WorktreeAuditItem) -> String? {
        if item.isLocked {
            return L10n.text("Locked")
        }
        switch item.pushSafety {
        case .unpushed:
            return L10n.text("Unpushed")
        case .detachedHead:
            return L10n.text("Detached HEAD")
        case .pushed, .unknown:
            return nil
        }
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
        Text(L10n.text("Run in Terminal to prune or remove unused worktrees. AI Storage Map never runs git or deletes worktrees."))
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
                isCopied ? L10n.text("Copied") : L10n.text("Copy All Cleanup Commands"),
                systemImage: isCopied ? "checkmark" : "doc.on.doc"
            )
        }
        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        .fixedSize()
        .accessibilityIdentifier("overview-wt-copy-all")
    }

    private func statusLabel(for status: WorktreeStatus) -> String {
        switch status {
        case .orphaned: L10n.text("Orphaned")
        case .stale: L10n.text("Stale")
        case .active: L10n.text("Active")
        }
    }

    private func tint(for status: WorktreeStatus) -> Color {
        switch status {
        case .orphaned, .stale: StorageTheme.warning
        case .active: StorageTheme.success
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
            audit = WorktreeAuditReport.demo()
            isLoading = false
            return
        }
        isLoading = true
        let fetched = await Task.detached(priority: .userInitiated) {
            WorktreeAuditor().audit()
        }.value
        audit = fetched
        isLoading = false
    }
}
