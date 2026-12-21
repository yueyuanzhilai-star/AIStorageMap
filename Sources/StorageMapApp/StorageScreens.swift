import AppKit
import StorageCore
import SwiftUI

struct StorageOverviewView: View {
    let report: ScanReport?
    let isScanning: Bool
    let isDemoMode: Bool
    let progress: ScanProgress?
    let isStopping: Bool
    let onScan: () -> Void
    let onLoadDemo: () -> Void
    let onExitDemo: () -> Void
    let onCancel: () -> Void
    let onExport: () -> Void
    let onPreviewCleanup: ([LiveCleanupTarget]) -> Void
    let onChooseCaches: () -> Void
    let onSelectApp: (String) -> Void
    var onHoverFocusTint: (Color?) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var overviewNamespace
    @State private var chartMode: ChartMode = .byApp
    @State private var selectedCategory: StorageCategory?
    @State private var hoveredSegmentID: String?
    @State private var hoveredAppID: String?
    @State private var barReveal: Double = 0
    @State private var rowsRevealed = false

    private enum ChartMode: String, CaseIterable {
        case byApp, byCategory, spaceMap
    }

    private enum Phase: Equatable {
        case welcome, scanning, report
    }

    private var phase: Phase {
        if isScanning { return .scanning }
        return report == nil ? .welcome : .report
    }

    private var effectiveHoveredSegmentID: String? {
        if let hoveredSegmentID { return hoveredSegmentID }
        if chartMode == .byApp, let hoveredAppID {
            return "app-\(hoveredAppID)"
        }
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 620
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 16 : 20) {
                    header
                    if isDemoMode {
                        DemoModeBanner(onScanRealMac: onScan, onExitDemo: onExitDemo)
                            .transition(StorageMotion.entry(reduceMotion))
                    }
                    Group {
                        if isScanning {
                            scanningCard
                        } else if let report {
                            results(report, compact: compact)
                        } else {
                            welcomeCard(compact: compact)
                        }
                    }
                    .transition(StorageMotion.entry(reduceMotion))
                }
                .padding(compact ? 20 : 26)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
                .animation(StorageMotion.settle(reduceMotion), value: phase)
                .animation(StorageMotion.expressive(reduceMotion), value: isDemoMode)
            }
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if !isScanning, let report {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    headerTitle.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 12)
                    reportActions(includeExport: !report.apps.isEmpty && !isDemoMode)
                }
                VStack(alignment: .leading, spacing: 10) {
                    headerTitle
                    reportActions(includeExport: !report.apps.isEmpty && !isDemoMode)
                }
            }
        } else {
            headerTitle
        }
    }

    private var headerTitle: some View {
        Text(L10n.text("Storage Overview"))
            .font(.system(size: 28, weight: .semibold, design: .rounded))
            .tracking(-0.3)
            .foregroundStyle(StorageTheme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func reportActions(includeExport: Bool) -> some View {
        HStack(spacing: 10) {
            if includeExport {
                Button(action: onExport) {
                    Label(L10n.text("Export Report"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("export-report")
            }
            if !isDemoMode {
                Button(action: onLoadDemo) {
                    Label(L10n.text("Load Demo Data"), systemImage: "sparkles.tv")
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("load-demo-report")
            }
            Button(action: onScan) {
                Label(isDemoMode ? L10n.text("Scan This Mac") : L10n.text("Scan Again"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("rescan")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func welcomeCard(compact: Bool) -> some View {
        HStack(spacing: compact ? 14 : 22) {
            welcomeCopy(compact: compact)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            WelcomeHeroShowcase(compact: compact)
                .frame(width: compact ? 124 : 244, height: compact ? 126 : 212)
        }
        .padding(compact ? 20 : 26)
        .frame(maxWidth: .infinity, minHeight: compact ? 218 : 266, alignment: .leading)
        .storagePanel(emphasized: true)
    }

    private func welcomeCopy(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 13) {
            Text(L10n.text("Free up space used by AI apps"))
                .font(.system(size: compact ? 23 : 30, weight: .semibold, design: .rounded))
                .tracking(-0.4)
                .foregroundStyle(StorageTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Check for rebuildable caches, or scan apps to see their full storage breakdown."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { welcomeActions }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 9) { welcomeActions }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: 500, alignment: .leading)
    }

    @ViewBuilder
    private var welcomeActions: some View {
        Button { onPreviewCleanup([]) } label: {
            Label(L10n.text("Check Cleanable Caches"), systemImage: "sparkles")
        }
        .buttonStyle(StorageButtonStyle(.primary))
        .accessibilityIdentifier("start-cleanup-check")

        Button(action: onScan) {
            Label(L10n.text("Start Scan"), systemImage: "magnifyingglass")
        }
        .buttonStyle(StorageButtonStyle(.secondary))
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("start-scan")

        Button(action: onLoadDemo) {
            Label(L10n.text("Load Demo Data"), systemImage: "sparkles.tv")
        }
        .buttonStyle(StorageButtonStyle(.quiet))
        .accessibilityIdentifier("welcome-load-demo")
    }

    private var scanningCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                ScanningRadarGlyph(isActive: !isStopping && !reduceMotion, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isStopping ? L10n.text("Stopping Scan") : L10n.text("Scanning Apps"))
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(isStopping
                         ? L10n.text("Results collected so far are kept.")
                         : L10n.text("Scanning only accessible locations."))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                }
            }

            if let progress, progress.total > 0 {
                let completed = min(progress.completed, progress.total)
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        Text(completed == progress.total ? L10n.text("Finishing Scan") : progress.appName)
                            .foregroundStyle(StorageTheme.ink)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(L10n.text("Apps scanned: %1$lld / %2$lld", Int64(completed), Int64(progress.total)))
                            .foregroundStyle(StorageTheme.muted)
                            .font(.caption)
                            .monospacedDigit()
                    }
                    StorageTrack(
                        fraction: Double(completed) / Double(progress.total),
                        tint: StorageTheme.accent,
                        height: 9,
                        shimmering: !isStopping && !reduceMotion
                    )
                    .animation(StorageMotion.expressive(reduceMotion), value: completed)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 9) {
                    if !reduceMotion && !isStopping {
                        ProgressView()
                            .controlSize(.small)
                            .tint(StorageTheme.accent)
                            .accessibilityHidden(true)
                    }
                    Text(isStopping ? L10n.text("Preparing Partial Results") : L10n.text("Finding Apps"))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                }
            }

            Button(L10n.text("Cancel Scan"), action: onCancel)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .keyboardShortcut(.cancelAction)
                .disabled(isStopping)
                .accessibilityIdentifier("cancel-scan")
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scan-progress")
    }

    private func results(_ report: ScanReport, compact: Bool) -> some View {
        let apps = sortedApps(report.apps)
        let candidates = apps.flatMap(LiveCleanup.candidates)
        let filteredApps = apps.filter { app in
            guard let selectedCategory else { return true }
            return app.categories.contains { $0.category == selectedCategory && $0.allocatedBytes > 0 }
        }

        return VStack(alignment: .leading, spacing: compact ? 17 : 22) {
            cleanupSummary(candidates)
            if apps.isEmpty {
                StorageNotice(
                    title: report.cancelled
                        ? L10n.text("Scan Cancelled")
                        : L10n.text("No supported apps found"),
                    message: report.cancelled
                        ? L10n.text("Scan again to see app storage.")
                        : L10n.text("Install a supported app, then scan again."),
                    symbol: report.cancelled ? "pause.circle" : "magnifyingglass",
                    tone: report.cancelled ? .warning : .neutral
                )
            } else {
                summary(report, apps: apps, candidates: candidates, compact: compact)

                let topFiles = report.topLargestFiles(limit: LargestFilesCollector.defaultOverviewLimit)
                if !topFiles.isEmpty {
                    LargestFilesOverviewCard(
                        files: topFiles,
                        compact: compact,
                        onSelectApp: onSelectApp
                    )
                }

                let duplicateGroups = Array(report.effectiveDuplicateCandidateGroups.prefix(DuplicateCandidateCollector.defaultOverviewLimit))
                if !duplicateGroups.isEmpty {
                    DuplicateCandidatesOverviewCard(
                        groups: duplicateGroups,
                        totalPotentialRedundantBytes: report.totalPotentialRedundantAllocatedBytes,
                        isDemoMode: isDemoMode,
                        compact: compact,
                        onSelectApp: onSelectApp
                    )
                }

                TimeMachineAuditCard(
                    report: report,
                    isDemoMode: isDemoMode,
                    compact: compact,
                    onSelectApp: onSelectApp
                )

                WorktreeAuditCard(
                    report: report,
                    isDemoMode: isDemoMode,
                    compact: compact
                )

                RuntimeVersionAuditCard(
                    report: report,
                    isDemoMode: isDemoMode,
                    compact: compact
                )

                VStack(alignment: .leading, spacing: compact ? 8 : 11) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(L10n.text("By App"))
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundStyle(StorageTheme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Text(L10n.text("Estimated Usage"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(StorageTheme.muted)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 2)

                    categoryFilterBar(apps)

                    VStack(spacing: 0) {
                        ForEach(Array(filteredApps.enumerated()), id: \.element.id) { index, app in
                            OverviewAppRow(
                                app: app,
                                index: index,
                                totalAllocated: max(report.totalAllocatedBytes, 1),
                                compact: compact,
                                rowsRevealed: rowsRevealed || reduceMotion,
                                isChartHighlighted: effectiveHoveredSegmentID == "app-\(app.id)",
                                shareText: sharePercentage(app.allocatedBytes, of: max(report.totalAllocatedBytes, 1)),
                                contextText: overviewContext(for: app),
                                onSelect: { onSelectApp(app.id) },
                                onHoverChange: { hovering in
                                    withAnimation(StorageMotion.quick(reduceMotion)) {
                                        if hovering {
                                            hoveredAppID = app.id
                                            onHoverFocusTint(StorageTheme.appTint(app.id))
                                        } else if hoveredAppID == app.id {
                                            hoveredAppID = nil
                                            if hoveredSegmentID == nil {
                                                onHoverFocusTint(nil)
                                            }
                                        }
                                    }
                                }
                            )
                            if app.id != filteredApps.last?.id {
                                Rectangle()
                                    .fill(StorageTheme.border.opacity(0.65))
                                    .frame(height: 1)
                                    .padding(.leading, compact ? 54 : 61)
                                    .padding(.trailing, 14)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .storagePanel()
                    .animation(StorageMotion.expressive(reduceMotion), value: selectedCategory)
                }
            }
        }
        .onAppear {
            triggerReportEntrance()
        }
        .onChange(of: report.totalAllocatedBytes) { _ in
            triggerReportEntrance()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scan-result")
    }

    private func triggerReportEntrance() {
        if reduceMotion {
            barReveal = 1
            rowsRevealed = true
        } else {
            barReveal = 0.08
            rowsRevealed = false
            withAnimation(StorageMotion.rollout(false)) {
                barReveal = 1
            }
            withAnimation(StorageMotion.expressive(false)) {
                rowsRevealed = true
            }
        }
    }

    @ViewBuilder
    private func categoryFilterBar(_ apps: [AppUsage]) -> some View {
        let activeCategories = StorageCategory.allCases.filter { category in
            apps.contains { app in app.categories.contains { $0.category == category && $0.allocatedBytes > 0 } }
        }
        if activeCategories.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    filterPill(
                        id: "all",
                        title: L10n.text("All"),
                        symbol: "square.grid.2x2",
                        tint: StorageTheme.accent,
                        isSelected: selectedCategory == nil
                    ) {
                        withAnimation(StorageMotion.expressive(reduceMotion)) {
                            selectedCategory = nil
                        }
                    }
                    ForEach(activeCategories, id: \.self) { category in
                        filterPill(
                            id: category.rawValue,
                            title: category.displayName,
                            symbol: categorySymbol(category),
                            tint: StorageTheme.categoryTint(category),
                            isSelected: selectedCategory == category
                        ) {
                            withAnimation(StorageMotion.expressive(reduceMotion)) {
                                selectedCategory = (selectedCategory == category) ? nil : category
                            }
                        }
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 1)
            }
        }
    }

    private func filterPill(
        id: String,
        title: String,
        symbol: String,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5.5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isSelected ? StorageTheme.onAccent : tint)
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? StorageTheme.onAccent : StorageTheme.ink)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background {
                if isSelected {
                    Capsule()
                        .fill(StorageTheme.accent)
                        .overlay {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.18), .clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                        }
                        .shadow(color: StorageTheme.accent.opacity(0.24), radius: 6, x: 0, y: 2)
                        .matchedGeometryEffect(id: "active-category-filter", in: overviewNamespace)
                } else {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(StorageTheme.panel.opacity(0.72))
                    }
                }
            }
            .overlay {
                if !isSelected {
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [StorageTheme.specularTop.opacity(0.45), StorageTheme.border.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func cleanupSummary(_ candidates: [LiveCleanupCandidate]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                cleanupSummaryCopy(candidates).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                cleanupActions(candidates)
            }
            VStack(alignment: .leading, spacing: 12) {
                cleanupSummaryCopy(candidates)
                ViewThatFits(in: .horizontal) {
                    cleanupActions(candidates)
                    VStack(alignment: .leading, spacing: 8) { cleanupButtons(candidates) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: !candidates.isEmpty, glow: !candidates.isEmpty ? StorageTheme.success : nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-cleanup-summary")
    }

    private func cleanupSummaryCopy(_ candidates: [LiveCleanupCandidate]) -> some View {
        HStack(spacing: 12) {
            StorageGlyph(symbol: "sparkles", tint: !candidates.isEmpty ? StorageTheme.success : StorageTheme.accent, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(candidates.isEmpty ? L10n.text("Cache Cleanup") : L10n.text("Cleanup Candidates"))
                    .font(.system(.headline, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text(candidates.isEmpty
                    ? L10n.text("No verified cleanup items")
                    : L10n.text("Scanned cache size: %@", storageSize(scannedCacheBytes(candidates))))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cleanupActions(_ candidates: [LiveCleanupCandidate]) -> some View {
        HStack(spacing: 8) { cleanupButtons(candidates) }
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func cleanupButtons(_ candidates: [LiveCleanupCandidate]) -> some View {
        Button { onPreviewCleanup(candidates.map(\.id)) } label: {
            Label(
                isDemoMode
                    ? L10n.text("Open Cleanup Practice")
                    : (candidates.isEmpty ? L10n.text("Check Cleanable Caches") : L10n.text("Preview Cleanup")),
                systemImage: isDemoMode ? "flask" : "sparkles"
            )
        }
        .buttonStyle(StorageButtonStyle(.primary, compact: true))
        .accessibilityIdentifier("overview-open-cleanup")

        if !candidates.isEmpty, !isDemoMode {
            Button(L10n.text("Choose Caches"), action: onChooseCaches)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("overview-choose-cleanup")
        }
    }

    private func summary(_ report: ScanReport, apps: [AppUsage], candidates: [LiveCleanupCandidate], compact: Bool) -> some View {
        let measured = apps.filter { $0.status != .notScanned }
        let positive = measured.filter { $0.allocatedBytes > 0 }
        let previewableBytes = scannedCacheBytes(candidates)
        let protectedBytes = protectedAllocatedBytes(in: measured)
        let categoryTotals = aggregatedCategories(in: measured)
        let segments = chartMode == .byApp
            ? positive.map { ChartSegment(id: "app-\($0.id)", title: $0.name, bytes: $0.allocatedBytes, tint: StorageTheme.appTint($0.id), appID: $0.id, category: nil) }
            : categoryTotals.map { ChartSegment(id: "cat-\($0.category.rawValue)", title: $0.category.displayName, bytes: $0.allocatedBytes, tint: StorageTheme.categoryTint($0.category), appID: nil, category: $0.category) }
        let activeSegmentGlow = effectiveHoveredSegmentID.flatMap { id in
            segments.first(where: { $0.id == id })?.tint
        }

        return VStack(alignment: .leading, spacing: compact ? 13 : 17) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    total(report, hasMeasurement: !measured.isEmpty, compact: compact)
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 9) {
                        summaryTag(report, measured: measured.count)
                        if positive.count > 1 || categoryTotals.count > 1 {
                            chartModePicker
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    total(report, hasMeasurement: !measured.isEmpty, compact: compact)
                    HStack(spacing: 10) {
                        summaryTag(report, measured: measured.count)
                        if positive.count > 1 || categoryTotals.count > 1 {
                            chartModePicker
                        }
                    }
                }
            }

            if !measured.isEmpty {
                kpiStrip(
                    protectedBytes: protectedBytes,
                    previewableBytes: previewableBytes,
                    candidates: candidates,
                    compact: compact
                )
                if report.hasSignificantSparseSavings || report.totalDeduplicatedHardLinkCount > 0 || report.totalCloudOnlyFileCount > 0 {
                    SparseDiskAccountingStrip(
                        allocatedBytes: report.totalAllocatedBytes,
                        logicalBytes: report.totalBytes,
                        sparseSavingsBytes: report.totalSparseSavingsBytes,
                        deduplicatedHardLinkCount: report.totalDeduplicatedHardLinkCount,
                        deduplicatedHardLinkBytes: report.totalDeduplicatedHardLinkBytes,
                        cloudOnlyFileCount: report.totalCloudOnlyFileCount,
                        cloudOnlyLogicalBytes: report.totalCloudOnlyLogicalBytes,
                        compact: compact
                    )
                }
                if !report.totalAgeBreakdown.isEmpty {
                    StorageAgeBreakdownStrip(
                        breakdown: report.totalAgeBreakdown,
                        compact: compact
                    )
                }
                StorageBudgetStrip(
                    totalAllocatedBytes: report.totalAllocatedBytes,
                    previewableAllocatedBytes: previewableBytes,
                    isDemoMode: isDemoMode,
                    compact: compact
                )
            }

            if let largest = positive.first {
                if chartMode == .spaceMap {
                    StorageTreemapView(
                        report: report,
                        compact: compact,
                        onSelectApp: onSelectApp,
                        onHoverFocusTint: onHoverFocusTint
                    )
                    .transition(StorageMotion.entry(reduceMotion))
                } else {
                    composition(segments: segments, compact: compact)
                    segmentInspector(segments: segments, largestApp: largest)

                    if chartMode == .byCategory, !categoryTotals.isEmpty {
                        categoryLegendGrid(categoryTotals, totalBytes: max(report.totalAllocatedBytes, 1), compact: compact)
                            .transition(StorageMotion.entry(reduceMotion))
                    }
                }
            }

            if report.cancelled {
                summaryNote(
                    measured.isEmpty
                        ? L10n.text("No data was collected. Try scanning again.")
                        : L10n.text("Only files read before cancellation are shown."),
                    symbol: "info.circle"
                )
            } else if report.hasIncompleteCoverage {
                summaryNote(
                    measured.isEmpty
                        ? L10n.text("No apps could be scanned. Open an app for details.")
                        : L10n.text("Only scanned locations are included. Open an app for details."),
                    symbol: "info.circle"
                )
                if report.apps.contains(where: { hasPermissionIssue(in: $0.issues) }) {
                    PermissionAccessGuidance()
                }
            }

            if !measured.isEmpty {
                Rectangle()
                    .fill(StorageTheme.border.opacity(0.7))
                    .frame(height: 1)
                    .accessibilityHidden(true)
                summaryNote(
                    L10n.text("Estimated from allocated space · %@ elapsed", scanDuration(report.elapsed)),
                    symbol: "clock"
                )
                .help(L10n.text("Shared disk blocks can affect the estimate."))
            }
        }
        .padding(compact ? 18 : 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: true, glow: activeSegmentGlow)
    }

    private var chartModePicker: some View {
        HStack(spacing: 3) {
            chartModeButton(.byApp, title: L10n.text("By App"))
            chartModeButton(.byCategory, title: L10n.text("By Category"))
            chartModeButton(.spaceMap, title: L10n.text("Space Map"))
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StorageTheme.raised.opacity(0.88))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StorageTheme.border.opacity(0.85), lineWidth: 0.9)
                .allowsHitTesting(false)
        }
    }

    private func chartModeButton(_ mode: ChartMode, title: String) -> some View {
        let selected = chartMode == mode
        let pillShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button {
            guard chartMode != mode else { return }
            withAnimation(StorageMotion.expressive(reduceMotion)) {
                chartMode = mode
                hoveredSegmentID = nil
                onHoverFocusTint(nil)
            }
            if !reduceMotion {
                barReveal = 0.22
                withAnimation(StorageMotion.rollout(false)) {
                    barReveal = 1
                }
            }
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? StorageTheme.ink : StorageTheme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background {
                    if selected {
                        ZStack {
                            pillShape.fill(StorageTheme.panel)
                            pillShape.strokeBorder(StorageTheme.specularTop.opacity(0.65), lineWidth: 0.75)
                        }
                        .shadow(color: StorageTheme.glassShadow.opacity(0.08), radius: 4, x: 0, y: 1.5)
                        .matchedGeometryEffect(id: "chart-mode-pill", in: overviewNamespace)
                    }
                }
                .contentShape(pillShape)
        }
        .buttonStyle(.plain)
    }

    private func kpiStrip(
        protectedBytes: Int64,
        previewableBytes: Int64,
        candidates: [LiveCleanupCandidate],
        compact: Bool
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                StorageKPITile(
                    title: L10n.text("Protected Data"),
                    bytes: protectedBytes,
                    subtitle: L10n.text("Sessions, models, and app state"),
                    symbol: "lock.shield",
                    tint: StorageTheme.accent,
                    action: nil
                )
                StorageKPITile(
                    title: L10n.text("Previewable Estimate"),
                    bytes: previewableBytes,
                    subtitle: L10n.text("Preview estimate · not freed yet"),
                    symbol: "sparkles",
                    tint: previewableBytes > 0 ? StorageTheme.success : StorageTheme.muted,
                    action: previewableBytes > 0 ? { onPreviewCleanup(candidates.map(\.id)) } : nil
                )
            }
            VStack(spacing: 9) {
                StorageKPITile(
                    title: L10n.text("Protected Data"),
                    bytes: protectedBytes,
                    subtitle: L10n.text("Sessions, models, and app state"),
                    symbol: "lock.shield",
                    tint: StorageTheme.accent,
                    action: nil
                )
                StorageKPITile(
                    title: L10n.text("Previewable Estimate"),
                    bytes: previewableBytes,
                    subtitle: L10n.text("Preview estimate · not freed yet"),
                    symbol: "sparkles",
                    tint: previewableBytes > 0 ? StorageTheme.success : StorageTheme.muted,
                    action: previewableBytes > 0 ? { onPreviewCleanup(candidates.map(\.id)) } : nil
                )
            }
        }
    }

    private func protectedAllocatedBytes(in apps: [AppUsage]) -> Int64 {
        apps.reduce(Int64(0)) { sum, app in
            if let locations = app.locations, !locations.isEmpty {
                let keepBytes = StorageReview.items(for: app)
                    .filter { $0.group == .keep && $0.location.status != .notScanned }
                    .reduce(Int64(0)) { acc, item in
                        let (next, overflow) = acc.addingReportingOverflow(item.location.allocatedBytes)
                        return overflow ? .max : next
                    }
                let (total, overflow) = sum.addingReportingOverflow(keepBytes)
                return overflow ? .max : total
            }
            let fallback = app.categories
                .filter { $0.category == .models || $0.category == .sessions || $0.category == .appData }
                .reduce(Int64(0)) { $0 + $1.allocatedBytes }
            let (total, overflow) = sum.addingReportingOverflow(fallback)
            return overflow ? .max : total
        }
    }

    private func aggregatedCategories(in apps: [AppUsage]) -> [CategoryUsage] {
        var totals: [StorageCategory: (bytes: Int64, allocated: Int64)] = [:]
        for app in apps {
            for usage in app.categories where usage.allocatedBytes > 0 {
                let current = totals[usage.category] ?? (0, 0)
                totals[usage.category] = (current.bytes + usage.bytes, current.allocated + usage.allocatedBytes)
            }
        }
        return StorageCategory.allCases.compactMap { category -> CategoryUsage? in
            guard let pair = totals[category] else { return nil }
            return CategoryUsage(category: category, bytes: pair.bytes, allocatedBytes: pair.allocated)
        }.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }

    private func total(_ report: ScanReport, hasMeasurement: Bool, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text("Disk Usage"))
                .font(.callout.weight(.medium))
                .foregroundStyle(StorageTheme.muted)
            Group {
                if hasMeasurement {
                    StorageRollingBytes(bytes: report.totalAllocatedBytes)
                } else {
                    Text(L10n.text("No Results"))
                }
            }
            .font(.system(size: hasMeasurement ? (compact ? 42 : 50) : 33, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .tracking(-1.0)
            .foregroundStyle(StorageTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .accessibilityIdentifier("scan-total")
        }
    }

    @ViewBuilder
    private func summaryTag(_ report: ScanReport, measured: Int) -> some View {
        if report.cancelled {
            StorageTag(L10n.text("Cancelled"), symbol: "pause.circle", tone: .warning)
        } else if report.hasIncompleteCoverage {
            StorageTag(
                measured == 0 ? L10n.text("Nothing Scanned") : L10n.text("Scan Incomplete"),
                symbol: "info.circle",
                tone: .warning
            )
        } else {
            StorageTag(
                L10n.text("Apps scanned: %lld", Int64(measured)),
                symbol: "checkmark.circle",
                tone: .success
            )
        }
    }

    private struct ChartSegment: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let tint: Color
        let appID: String?
        let category: StorageCategory?
    }

    private func composition(segments: [ChartSegment], compact: Bool) -> some View {
        let totalBytes = max(segments.reduce(Int64(0)) { $0 + $1.bytes }, 1)
        let total = Double(totalBytes)
        let activeID = effectiveHoveredSegmentID
        let baseHeight: CGFloat = compact ? 19 : 23
        let expandedHeight: CGFloat = compact ? 23 : 28

        return GeometryReader { geometry in
            let spacing: CGFloat = 2
            let totalSpacing = spacing * CGFloat(max(segments.count - 1, 0))
            let revealFactor: CGFloat = reduceMotion ? 1.0 : CGFloat(barReveal)
            let usableWidth = max(geometry.size.width - totalSpacing, 1) * revealFactor

            HStack(alignment: .center, spacing: spacing) {
                ForEach(segments) { segment in
                    compositionSegmentButton(
                        segment: segment,
                        usableWidth: usableWidth,
                        total: total,
                        totalBytes: totalBytes,
                        activeID: activeID,
                        baseHeight: baseHeight,
                        expandedHeight: expandedHeight
                    )
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: expandedHeight + 4)
        .padding(.horizontal, 3)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StorageTheme.raised.opacity(0.75))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StorageTheme.border.opacity(0.6), lineWidth: 0.8)
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Storage by app"))
    }

    private func compositionSegmentButton(
        segment: ChartSegment,
        usableWidth: CGFloat,
        total: Double,
        totalBytes: Int64,
        activeID: String?,
        baseHeight: CGFloat,
        expandedHeight: CGFloat
    ) -> some View {
        let isHovered = activeID == segment.id
        let dimOthers = activeID != nil && !isHovered
        let segWidth = max(3.5, usableWidth * CGFloat(Double(segment.bytes) / total))
        let segHeight = (isHovered && !reduceMotion) ? expandedHeight : baseHeight
        let segShape = RoundedRectangle(cornerRadius: isHovered ? 6 : 4, style: .continuous)
        let helpText: String = segment.appID != nil
            ? L10n.text("%1$@ · %2$@ · Open storage details", segment.title, storageSize(segment.bytes))
            : L10n.text("%1$@ · %2$@ (%3$@)", segment.title, storageSize(segment.bytes), sharePercentage(segment.bytes, of: totalBytes))
        let identifier: String = segment.appID.map { "chart-app-\($0)" } ?? "chart-\(segment.id)"

        return Button {
            if let appID = segment.appID {
                onSelectApp(appID)
            } else if let category = segment.category {
                withAnimation(StorageMotion.expressive(reduceMotion)) {
                    selectedCategory = (selectedCategory == category) ? nil : category
                }
            }
        } label: {
            ZStack {
                segShape
                    .fill(segment.tint)
                segShape
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(isHovered ? 0.30 : 0.16), .clear, .black.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                if isHovered {
                    segShape
                        .strokeBorder(.white.opacity(0.45), lineWidth: 1)
                }
            }
            .opacity(dimOthers ? 0.36 : 1.0)
            .frame(width: segWidth, height: segHeight)
            .shadow(
                color: isHovered ? segment.tint.opacity(0.38) : .clear,
                radius: 7,
                x: 0,
                y: 2
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(StorageSegmentStyle())
        .onHover { inside in
            withAnimation(StorageMotion.quick(reduceMotion)) {
                if inside {
                    hoveredSegmentID = segment.id
                    onHoverFocusTint(segment.tint)
                } else if hoveredSegmentID == segment.id {
                    hoveredSegmentID = nil
                    if hoveredAppID == nil {
                        onHoverFocusTint(nil)
                    }
                }
            }
        }
        .help(helpText)
        .accessibilityLabel(L10n.text("%1$@, %2$@", segment.title, storageSize(segment.bytes)))
        .accessibilityHint(L10n.text("Open storage details"))
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func segmentInspector(segments: [ChartSegment], largestApp: AppUsage) -> some View {
        let totalBytes = max(segments.reduce(Int64(0)) { $0 + $1.bytes }, 1)
        Group {
            if let activeID = effectiveHoveredSegmentID,
               let active = segments.first(where: { $0.id == activeID }) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(active.tint)
                        .frame(width: 9, height: 9)
                        .shadow(color: active.tint.opacity(0.5), radius: 3)
                        .accessibilityHidden(true)
                    Text(L10n.text("%1$@ · %2$@ (%3$@)", active.title, storageSize(active.bytes), sharePercentage(active.bytes, of: totalBytes)))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active.tint.opacity(0.11), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(active.tint.opacity(0.24), lineWidth: 0.8)
                }
            } else if chartMode == .byCategory, let topCategory = segments.first {
                HStack(spacing: 7) {
                    Circle()
                        .fill(topCategory.tint)
                        .frame(width: 7.5, height: 7.5)
                        .accessibilityHidden(true)
                    Text(L10n.text("%1$@ · %2$@ (%3$@)", topCategory.title, storageSize(topCategory.bytes), sharePercentage(topCategory.bytes, of: totalBytes)))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(StorageTheme.ink)
                        .monospacedDigit()
                }
                .padding(.vertical, 4)
            } else {
                HStack(spacing: 7) {
                    Circle()
                        .fill(StorageTheme.appTint(largestApp.id))
                        .frame(width: 7.5, height: 7.5)
                        .accessibilityHidden(true)
                    Text(L10n.text("%@ uses the most space", largestApp.name))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(StorageTheme.ink)
                }
                .padding(.vertical, 4)
            }
        }
        .animation(StorageMotion.quick(reduceMotion), value: effectiveHoveredSegmentID)
    }

    private func categoryLegendGrid(_ categories: [CategoryUsage], totalBytes: Int64, compact: Bool) -> some View {
        let columns = [
            GridItem(.flexible(minimum: 180), spacing: 10),
            GridItem(.flexible(minimum: 180), spacing: 10)
        ]
        return LazyVGrid(columns: compact ? [GridItem(.flexible())] : columns, alignment: .leading, spacing: 8) {
            ForEach(categories, id: \.category) { usage in
                let isSelected = selectedCategory == usage.category
                let tint = StorageTheme.categoryTint(usage.category)
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

                Button {
                    withAnimation(StorageMotion.expressive(reduceMotion)) {
                        selectedCategory = isSelected ? nil : usage.category
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(tint)
                            .frame(width: 8.5, height: 8.5)
                            .shadow(color: tint.opacity(0.35), radius: 2)
                        Text(usage.category.displayName)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(StorageTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(storageSize(usage.allocatedBytes))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(StorageTheme.ink)
                        Text(sharePercentage(usage.allocatedBytes, of: totalBytes))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7.5)
                    .background(
                        isSelected ? tint.opacity(0.14) : StorageTheme.panel.opacity(0.68),
                        in: shape
                    )
                    .overlay {
                        shape
                            .strokeBorder(
                                isSelected ? tint.opacity(0.55) : StorageTheme.border.opacity(0.8),
                                lineWidth: isSelected ? 1.1 : 0.85
                            )
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(StorageMotion.quick(reduceMotion)) {
                        let id = "cat-\(usage.category.rawValue)"
                        if hovering {
                            hoveredSegmentID = id
                            onHoverFocusTint(tint)
                        } else if hoveredSegmentID == id {
                            hoveredSegmentID = nil
                            onHoverFocusTint(nil)
                        }
                    }
                }
            }
        }
    }

    private func sharePercentage(_ part: Int64, of total: Int64) -> String {
        guard total > 0, part > 0 else { return "0%" }
        let pct = (Double(part) / Double(total)) * 100.0
        if pct < 0.1 { return "<0.1%" }
        if pct >= 10 {
            return pct.formatted(.number.precision(.fractionLength(0))) + "%"
        }
        return pct.formatted(.number.precision(.fractionLength(1))) + "%"
    }

    private func overviewContext(for app: AppUsage) -> String? {
        switch app.status {
        case .notScanned:
            return L10n.text("Not Scanned")
        case .partial:
            return L10n.text("Scan Incomplete")
        case .complete:
            if let primary = app.categories.max(by: { $0.allocatedBytes < $1.allocatedBytes }),
               primary.allocatedBytes > 0 {
                return primary.category.displayName
            }
            return app.hasSharedStorage ? L10n.text("Shared files counted under another app") : nil
        }
    }
}

private struct StorageKPITile: View {
    let title: String
    let bytes: Int64
    let subtitle: String
    let symbol: String
    let tint: Color
    let action: (() -> Void)?

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let action {
                Button(action: action) { tileBody }
                    .buttonStyle(.plain)
            } else {
                tileBody
            }
        }
        .onHover { hovered = $0 }
        .animation(StorageMotion.quick(reduceMotion), value: hovered)
    }

    private var tileBody: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return HStack(alignment: .center, spacing: 11) {
            StorageGlyph(symbol: symbol, tint: tint, size: 34)
                .scaleEffect(hovered && !reduceMotion && action != nil ? 1.05 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(StorageTheme.muted)
                StorageRollingBytes(bytes: bytes)
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(StorageTheme.ink)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(StorageTheme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if action != nil {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint.opacity(hovered ? 1 : 0.65))
                    .offset(x: hovered && !reduceMotion ? 1.5 : 0, y: hovered && !reduceMotion ? -1.5 : 0)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(StorageTheme.panel.opacity(0.76))
                if hovered {
                    shape.fill(tint.opacity(0.06))
                }
            }
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        hovered ? tint.opacity(0.45) : StorageTheme.specularTop.opacity(0.55),
                        StorageTheme.border.opacity(0.85)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
        }
        .shadow(
            color: StorageTheme.glassShadow.opacity(hovered ? 0.08 : 0.03),
            radius: hovered ? 9 : 4,
            x: 0,
            y: hovered ? 3 : 1
        )
        .offset(y: hovered && !reduceMotion && action != nil ? -1 : 0)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

private struct OverviewAppRow: View {
    let app: AppUsage
    let index: Int
    let totalAllocated: Int64
    let compact: Bool
    let rowsRevealed: Bool
    let isChartHighlighted: Bool
    let shareText: String
    let contextText: String?
    let onSelect: () -> Void
    let onHoverChange: (Bool) -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hasPreviewable = LiveCleanup.supports(app)
        let fraction = app.status == .notScanned ? 0 : Double(app.allocatedBytes) / Double(max(totalAllocated, 1))
        let highlighted = hovered || isChartHighlighted
        let appTint = StorageTheme.appTint(app.id)

        Button(action: onSelect) {
            HStack(spacing: 12) {
                AppStorageGlyph(appID: app.id, size: compact ? 33 : 37)
                    .scaleEffect(highlighted && !reduceMotion ? 1.06 : 1)
                    .shadow(
                        color: highlighted ? appTint.opacity(0.28) : .clear,
                        radius: 6,
                        x: 0,
                        y: 2
                    )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(app.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(StorageTheme.ink)
                            .lineLimit(1)
                        if !compact, let version = app.version {
                            Text(verbatim: version)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(StorageTheme.muted)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(StorageTheme.raised.opacity(0.9), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                        }
                        if hasPreviewable {
                            Text(L10n.text("Previewable"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(StorageTheme.accent)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(StorageTheme.accentWash, in: Capsule())
                        }
                        if !compact, app.hasSignificantSparseSavings {
                            Text(L10n.text("Sparse"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(StorageTheme.warning)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(StorageTheme.warning.opacity(0.14), in: Capsule())
                                .help(L10n.text("%1$@ on disk · %2$@ logical", storageSize(app.allocatedBytes), storageSize(app.bytes)))
                        }
                    }
                    if let contextText {
                        Text(contextText)
                            .font(.caption)
                            .foregroundStyle(app.status == .complete ? StorageTheme.muted : StorageTheme.warning)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if app.status != .notScanned, app.allocatedBytes > 0 {
                            Text(shareText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(highlighted ? StorageTheme.ink : StorageTheme.muted)
                        }
                        Text(app.status == .notScanned ? "—" : storageSize(app.allocatedBytes))
                            .font(.system(.callout, design: .rounded).weight(.semibold))
                            .foregroundStyle(app.status == .notScanned ? StorageTheme.muted : StorageTheme.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .accessibilityHidden(app.status == .notScanned)
                    }
                    if !compact, app.status != .notScanned, app.allocatedBytes > 0 {
                        StorageTrack(
                            fraction: rowsRevealed ? fraction : 0,
                            tint: appTint,
                            height: highlighted ? 5 : 4
                        )
                        .frame(width: 88)
                        .animation(StorageMotion.cascade(reduceMotion, index: index), value: rowsRevealed)
                        .accessibilityHidden(true)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(highlighted ? appTint : StorageTheme.muted)
                    .offset(x: highlighted && !reduceMotion ? 2.5 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compact ? 8.5 : 10.5)
            .background(alignment: .leading) {
                if highlighted {
                    Capsule()
                        .fill(appTint)
                        .frame(width: 3, height: compact ? 22 : 26)
                        .padding(.leading, 4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(StorageRowStyle(selected: isChartHighlighted && !hovered))
        .opacity(rowsRevealed ? 1 : 0)
        .offset(y: rowsRevealed ? 0 : 8)
        .animation(StorageMotion.cascade(reduceMotion, index: index), value: rowsRevealed)
        .animation(StorageMotion.quick(reduceMotion), value: highlighted)
        .onHover { inside in
            hovered = inside
            onHoverChange(inside)
        }
        .accessibilityIdentifier("overview-app-\(app.id)")
        .accessibilityHint(L10n.text("Open storage details"))
    }
}

struct DemoModeBanner: View {
    let onScanRealMac: () -> Void
    let onExitDemo: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                bannerCopy
                Spacer(minLength: 8)
                bannerActions
            }
            VStack(alignment: .leading, spacing: 10) {
                bannerCopy
                bannerActions
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(StorageTheme.accentWash.opacity(0.75))
                shape.fill(
                    LinearGradient(
                        colors: [StorageTheme.specularTop.opacity(0.24), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
        }
        .overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [StorageTheme.accent.opacity(0.42), StorageTheme.accent.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        }
        .shadow(color: StorageTheme.glassShadow.opacity(0.06), radius: 8, x: 0, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("demo-mode-banner")
    }

    private var bannerCopy: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles.tv")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(StorageTheme.accent)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text("Demo Mode · Synthetic Sample Data"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                Text(L10n.text("Showing sanitized sample metrics only. Your real files and storage trends are untouched."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var bannerActions: some View {
        HStack(spacing: 8) {
            Button(L10n.text("Scan This Mac"), action: onScanRealMac)
                .buttonStyle(StorageButtonStyle(.primary, compact: true))
                .accessibilityIdentifier("demo-scan-real")
            Button(L10n.text("Exit Demo"), action: onExitDemo)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("demo-exit")
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct AppStorageDetailView: View {
    let app: AppUsage
    var isDemoMode: Bool = false
    let onOverview: () -> Void
    var onScanRealMac: () -> Void = {}
    var onExitDemo: () -> Void = {}
    let onCleanup: (LiveCleanupTarget?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var expansion = StorageReviewExpansion()

    var body: some View {
        let items = StorageReview.items(for: app)

        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                header
                if isDemoMode {
                    DemoModeBanner(onScanRealMac: onScanRealMac, onExitDemo: onExitDemo)
                }
                safetyNotice
                if app.status != .notScanned, (app.hasSignificantSparseSavings || app.effectiveDeduplicatedHardLinkCount > 0 || app.effectiveCloudOnlyFileCount > 0) {
                    DiskBlockAccountingCard(app: app)
                }
                if app.status != .notScanned, !app.effectiveAgeBreakdown.isEmpty {
                    StorageAgeBreakdownCard(
                        breakdown: app.effectiveAgeBreakdown,
                        isModelWeightDominated: app.isModelWeightDominated
                    )
                }
                if app.status != .notScanned, ModelLayerAuditor.supportsModelLayerInspector(appID: app.id) {
                    ModelLayerInspectorCard(appID: app.id, isDemoMode: isDemoMode)
                }
                if app.status != .notScanned, !app.effectiveLargestFiles.isEmpty {
                    AppLargestFilesCard(files: app.effectiveLargestFiles, isDemoMode: isDemoMode)
                }
                reviewWorkspace(items)
                coworkStorage(items)
                scanSummary(showLegacyPaths: items.isEmpty)
            }
            .padding(22)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: onOverview) {
                Label(L10n.text("Storage Overview"), systemImage: "chevron.left")
            }
            .buttonStyle(StorageButtonStyle(.quiet, compact: true))
            .accessibilityIdentifier("back-overview")

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    identity.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 10)
                    usageTotal(alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 12) {
                    identity
                    usageTotal(alignment: .leading)
                }
            }
            if app.id == "openai-codex", app.desktopInstallation == .installed {
                Text(L10n.text("The desktop app’s known folders are counted together. Work’s local disk usage cannot be measured separately."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("codex-work-storage-scope")
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 13) {
            AppStorageGlyph(appID: app.id, size: 46)
                .shadow(color: StorageTheme.appTint(app.id).opacity(0.24), radius: 7, x: 0, y: 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(StorageTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let version = app.version {
                    Text(L10n.text("Version %@", version))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
            }
        }
    }

    private func usageTotal(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(L10n.text("Estimated Disk Usage"))
                .font(.caption.weight(.medium))
                .foregroundStyle(StorageTheme.muted)
            Group {
                if app.status == .notScanned {
                    Text(L10n.text("Not Scanned"))
                } else {
                    StorageRollingBytes(bytes: app.allocatedBytes)
                }
            }
            .font(.system(size: 25, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(StorageTheme.ink)
            .accessibilityIdentifier("app-estimated-usage")
        }
        .accessibilityElement(children: .combine)
    }

    private var safetyNotice: some View {
        let candidates = LiveCleanup.candidates(for: app)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                safetyCopy(candidates: candidates)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                safetyButton(hasCandidates: !candidates.isEmpty)
            }
            VStack(alignment: .leading, spacing: 10) {
                safetyCopy(candidates: candidates)
                safetyButton(hasCandidates: !candidates.isEmpty)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: !candidates.isEmpty, glow: StorageTheme.appTint(app.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-safety")
    }

    private func safetyButton(hasCandidates: Bool) -> some View {
        Button { onCleanup(nil) } label: {
            Label(
                isDemoMode
                    ? L10n.text("Open Cleanup Practice")
                    : (hasCandidates ? L10n.text("Preview Cleanup") : L10n.text("View Cleanup")),
                systemImage: isDemoMode ? "flask" : "sparkles"
            )
        }
        .buttonStyle(StorageButtonStyle(hasCandidates ? .primary : .secondary, compact: true))
        .accessibilityIdentifier("review-open-cleanup")
    }

    private func safetyCopy(candidates: [LiveCleanupCandidate]) -> some View {
        let cleanupAvailable = !candidates.isEmpty
        return HStack(alignment: .top, spacing: 11) {
            StorageGlyph(symbol: cleanupAvailable ? "checkmark.shield" : "lock.shield", tint: StorageTheme.accent, size: 35)
            VStack(alignment: .leading, spacing: 4) {
                Text(cleanupAvailable ? L10n.text("Cleanup Candidates") : L10n.text("No verified cleanup items"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(cleanupAvailable
                    ? L10n.text("Scanned cache size: %@", storageSize(scannedCacheBytes(candidates)))
                    : LiveCleanup.noCandidateReason(for: app))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if app.status == .partial {
                    summaryNote(
                        L10n.text("Only scanned locations are included."),
                        symbol: "info.circle",
                        tone: .warning
                    )
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func coworkStorage(_ items: [StorageReviewItem]) -> some View {
        let runtime = items.filter { $0.location.role == .coworkRuntime }
        let tasks = items.filter { $0.location.role == .coworkTaskData }
        if !runtime.isEmpty || !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Label(L10n.text("Cowork on This Mac"), systemImage: "desktopcomputer")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                coworkAmount(runtime)
                coworkAmount(tasks)
                Text(L10n.text("Recommended to Keep"))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .storagePanel()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cowork-storage")
        }
    }

    @ViewBuilder
    private func coworkAmount(_ items: [StorageReviewItem]) -> some View {
        if let first = items.first {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(first.title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(groupAmount(items))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.callout)
            .accessibilityElement(children: .combine)
        }
    }

    private func reviewWorkspace(_ items: [StorageReviewItem]) -> some View {
        let groups: [StorageReviewGroup] = [.candidate, .keep, .verify]
        let grouped = Dictionary(grouping: items, by: \.group)

        return VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Location Review"))
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(StorageTheme.ink)
                .accessibilityAddTraits(.isHeader)

            if items.isEmpty {
                StorageNotice(
                    title: L10n.text("No location details available"),
                    message: L10n.text("Scan again to review individual locations."),
                    symbol: "folder", tone: .neutral
                )
            } else {
                VStack(spacing: 10) {
                    ForEach(groups, id: \.self) { group in
                        reviewSection(group, items: grouped[group] ?? [])
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.text("Review groups"))
                .accessibilityIdentifier("review-locations")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-review")
    }

    private func reviewSection(_ group: StorageReviewGroup, items: [StorageReviewItem]) -> some View {
        let style = StorageReviewPresentation(group)
        let isExpanded = expansion.groups.contains(group)
        let sortedItems = items.sorted { lhs, rhs in
            let lhsMeasured = lhs.location.status != .notScanned
            let rhsMeasured = rhs.location.status != .notScanned
            if lhsMeasured != rhsMeasured { return lhsMeasured }
            if lhs.location.allocatedBytes != rhs.location.allocatedBytes {
                return lhs.location.allocatedBytes > rhs.location.allocatedBytes
            }
            return lhs.location.path.localizedStandardCompare(rhs.location.path) == .orderedAscending
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(style.title, systemImage: style.symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(style.tint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(items.count, format: .number)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(StorageTheme.muted)
                    .monospacedDigit()
                    .accessibilityLabel(L10n.text("Locations: %lld", Int64(items.count)))
                Spacer(minLength: 3)
                if !items.isEmpty {
                    Text(groupAmount(items))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(StorageTheme.muted)
                }
                if items.count > 1 {
                    Button {
                        withAnimation(StorageMotion.expressive(reduceMotion)) {
                            if isExpanded {
                                expansion.groups.remove(group)
                            } else {
                                expansion.groups.insert(group)
                            }
                        }
                    } label: {
                        Label(
                            isExpanded ? L10n.text("Show Less") : L10n.text("Show All"),
                            systemImage: isExpanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(style.tint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(style.title)
                    .accessibilityIdentifier("review-more-\(group.rawValue)")
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(style.tint.opacity(0.08))

            if let first = sortedItems.first {
                reviewRow(first, style: style, index: 0)
                if isExpanded {
                    ForEach(Array(sortedItems.dropFirst().enumerated()), id: \.element.id) { index, item in
                        Rectangle()
                            .fill(StorageTheme.border.opacity(0.65))
                            .frame(height: 1)
                            .padding(.horizontal, 13)
                            .accessibilityHidden(true)
                        reviewRow(item, style: style, index: index + 1)
                    }
                }
            } else {
                Text(L10n.text("No locations in this group."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-group-\(group.rawValue)")
    }

    private func groupAmount(_ items: [StorageReviewItem]) -> String {
        let measured = items.filter { $0.location.status != .notScanned }
        guard !measured.isEmpty else {
            return items.isEmpty ? "—" : L10n.text("Unknown Size")
        }
        let total = measured.reduce(Int64(0)) { sum, item in
            let (next, overflow) = sum.addingReportingOverflow(item.location.allocatedBytes)
            return overflow ? Int64.max : next
        }
        if total == 0 {
            if measured.count < items.count { return L10n.text("Unknown Size") }
            if measured.allSatisfy({ isCountedElsewhere($0.location) }) {
                return L10n.text("Counted Elsewhere")
            }
        }
        return storageSize(total)
    }

    private func reviewRow(_ item: StorageReviewItem, style: StorageReviewPresentation, index: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            reviewDetails(item, style: style, index: index)
            if let target = item.cleanupTarget {
                Button(isDemoMode ? L10n.text("Open Cleanup Practice") : L10n.text("Preview Cleanup")) {
                    onCleanup(target)
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("review-open-cleanup-\(target.rawValue)")
                .fixedSize()
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func reviewDetails(_ item: StorageReviewItem, style: StorageReviewPresentation, index: Int) -> some View {
        let location = item.location
        let path = DemoStorageReport.abbreviatePath(location.path)

        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                reviewFact(L10n.text("Next Step"), item.nextStep)

                if location.status != .notScanned, (location.hasSignificantSparseSavings || location.effectiveDeduplicatedHardLinkCount > 0 || location.effectiveCloudOnlyFileCount > 0) {
                    SparseLocationComparisonBar(location: location)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Exact Path"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Text(verbatim: path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(StorageTheme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                if location.hasCountedElsewhere {
                    summaryNote(L10n.text("Shared files are counted only once."), symbol: "link")
                }
                if location.skippedSymbolicLinkCount > 0 {
                    summaryNote(
                        L10n.text("Symbolic links skipped: %lld", Int64(location.skippedSymbolicLinkCount)),
                        symbol: "link"
                    )
                }
                ForEach(Array(Set(location.issues.map(\.reason))).sorted(), id: \.self) { reason in
                    summaryNote(reason, symbol: "exclamationmark.circle", tone: .warning)
                }
            }
            .padding(.top, 11)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                StorageGlyph(symbol: categorySymbol(location.category), tint: style.tint, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.reason)
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
                Spacer(minLength: 1)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(locationAmount(location))
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .monospacedDigit()
                    Text(coverage(location.status))
                        .font(.caption2)
                        .foregroundStyle(location.status == .complete ? StorageTheme.muted : StorageTheme.warning)
                }
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
            }
        }
        .tint(style.tint)
        .accessibilityIdentifier("review-location-\(item.group.rawValue)-\(index)")
    }

    private func locationAmount(_ location: LocationUsage) -> String {
        if location.status == .notScanned { return L10n.text("Unknown Size") }
        if isCountedElsewhere(location) {
            return L10n.text("Counted Elsewhere")
        }
        return storageSize(location.allocatedBytes)
    }

    private func isCountedElsewhere(_ location: LocationUsage) -> Bool {
        location.allocatedBytes == 0 && location.bytes == 0 && location.hasCountedElsewhere
    }

    private func coverage(_ status: ScanCoverage) -> String {
        switch status {
        case .complete: L10n.text("Scanned")
        case .partial: L10n.text("Scan Incomplete")
        case .notScanned: L10n.text("Not Scanned")
        }
    }

    private func reviewFact(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StorageTheme.ink)
            Text(detail)
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func scanSummary(showLegacyPaths: Bool) -> some View {
        let categories = app.categories.sorted {
            if $0.allocatedBytes != $1.allocatedBytes { return $0.allocatedBytes > $1.allocatedBytes }
            return $0.category.rawValue < $1.category.rawValue
        }

        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 11) {
                if app.status != .notScanned {
                    LabeledContent(L10n.text("File Size"), value: storageSize(app.bytes))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.ink)
                        .help(L10n.text("File size can differ from allocated disk space."))
                }

                if !categories.isEmpty {
                    breakdown(categories)
                }

                if app.hasSharedStorage {
                    summaryNote(L10n.text("Shared files are counted only once."), symbol: "link")
                }
                if app.skippedSymbolicLinkCount > 0 {
                    summaryNote(
                        L10n.text("Symbolic links skipped: %lld", Int64(location.skippedCountPlaceholder(app))),
                        symbol: "link"
                    )
                }

                ForEach(Array(Set(app.issues.map(\.reason))).sorted(), id: \.self) { reason in
                    summaryNote(reason, symbol: "exclamationmark.circle", tone: .warning)
                }

                if hasPermissionIssue(in: app.issues) {
                    PermissionAccessGuidance()
                }

                if showLegacyPaths, !app.rootPaths.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Scan Locations"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StorageTheme.ink)
                        ForEach(app.rootPaths, id: \.self) { path in
                            Text(verbatim: DemoStorageReport.abbreviatePath(path))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(StorageTheme.muted)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.top, 11)
        } label: {
            HStack(spacing: 8) {
                Label(L10n.text("Scan Summary"), systemImage: "chart.bar.doc.horizontal")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                Spacer(minLength: 7)
                if app.status == .partial {
                    Text(L10n.text("Scan Incomplete"))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.warning)
                }
            }
        }
        .padding(14)
        .tint(StorageTheme.accent)
        .storagePanel()
        .accessibilityIdentifier("scan-summary")
    }

    private func breakdown(_ categories: [CategoryUsage]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("Data Categories"))
                .font(.callout.weight(.semibold))
                .foregroundStyle(StorageTheme.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(categories, id: \.category) { usage in
                let fraction = Double(usage.allocatedBytes) / max(Double(app.allocatedBytes), 1)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(usage.category.displayName)
                            .foregroundStyle(StorageTheme.ink)
                        Spacer(minLength: 8)
                        Text(storageSize(usage.allocatedBytes))
                            .monospacedDigit()
                            .foregroundStyle(StorageTheme.muted)
                    }
                    .font(.caption)
                    StorageTrack(fraction: fraction, tint: StorageTheme.categoryTint(usage.category), height: 5)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-breakdown")
    }
}

private extension AppStorageDetailView {
    enum location {
        static func skippedCountPlaceholder(_ app: AppUsage) -> Int {
            app.skippedSymbolicLinkCount
        }
    }
}

private final class StorageReviewExpansion: ObservableObject {
    @Published var groups: Set<StorageReviewGroup> = []
}

private struct StorageReviewPresentation {
    let title: String
    let symbol: String
    let tint: Color

    init(_ group: StorageReviewGroup) {
        switch group {
        case .candidate:
            title = L10n.text("Ready to Preview")
            symbol = "magnifyingglass"
            tint = StorageTheme.accent
        case .keep:
            title = L10n.text("Recommended to Keep")
            symbol = "lock.shield"
            tint = StorageTheme.muted
        case .verify:
            title = L10n.text("Needs Verification")
            symbol = "questionmark.circle"
            tint = StorageTheme.warning
        }
    }
}

struct AppStorageGlyph: View {
    let appID: String
    let size: CGFloat

    var body: some View {
        StorageGlyph(symbol: storageSymbol(appID), tint: StorageTheme.appTint(appID), size: size)
    }

    private func storageSymbol(_ id: String) -> String {
        switch id {
        case "openai-codex": "terminal"
        case "openai-chatgpt-classic": "bubble.left.and.bubble.right"
        case "claude-desktop": "asterisk"
        case "claude-code": "chevron.left.forwardslash.chevron.right"
        case "gemini-desktop": "diamond"
        case "gemini-cli": "apple.terminal"
        case "gemini-web-chrome": "globe"
        case "cursor": "cursorarrow.rays"
        case "windsurf": "wind"
        case "antigravity": "atom"
        case "antigravity-ide": "curlybraces.square"
        case "trae": "bolt.horizontal.circle"
        case "zed": "bolt"
        case "continue-dev": "arrow.triangle.2.circlepath"
        case "cline": "gearshape.2"
        case "roo-code": "sparkles.rectangle.stack"
        case "opencode": "shippingbox"
        case "ollama": "cube.transparent"
        case "lm-studio": "cpu"
        case "huggingface-cache": "square.stack.3d.up"
        case "goose": "paperplane"
        case "playwright-mcp": "safari"
        case "uv-cache": "bolt.circle"
        case "aider": "chevron.right.square"
        case "openhands": "hands.sparkles"
        case "llama-cpp": "memorychip"
        case "comfyui": "photo.stack"
        case "jan": "bubble.left.and.text.bubble.right"
        case "kilo-code": "curlybraces"
        case "pytorch-cache": "flame"
        case "kiro-ide": "sparkles.square.filled.on.square"
        case "amp": "waveform.path.ecg"
        case "qwen-code": "chevron.left.slash.chevron.right"
        case "warp": "terminal.fill"
        case "claude-mem": "brain.head.profile"
        case "embedding-cache": "cylinder.split.1x2"
        case "omlx": "cpu.fill"
        case "openclaw": "network"
        case "modelscope-cache": "shippingbox.fill"
        case "draw-things": "paintbrush.pointed.fill"
        case "docker-models": "shippingbox.and.arrow.backward.fill"
        case "anythingllm": "books.vertical.fill"
        case "cherry-studio": "sparkles.rectangle.stack.fill"
        case "macwhisper": "waveform.badge.mic"
        case "gpt4all": "text.bubble.fill"
        case "pinokio": "pin.square.fill"
        case "kagglehub-cache": "square.grid.3x3.topleft.filled"
        case "superwhisper": "waveform.circle.fill"
        case "vllm-cache": "cpu.fill"
        case "msty-studio": "bubble.left.and.text.bubble.right.fill"
        case "diffusionbee": "wand.and.stars.inverse"
        case "exo": "network"
        case "triton-cache": "bolt.horizontal.circle.fill"
        case "invokeai": "paintbrush.pointed.fill"
        case "pixi-cache": "shippingbox.fill"
        case "keras-cache": "square.stack.3d.up.fill"
        case "perplexity-desktop": "magnifyingglass.circle.fill"
        case "conda-cache": "archivebox.fill"
        case "paddle-cache": "doc.text.viewfinder"
        case "ocr-vision-cache": "eye.circle.fill"
        case "pip-cache": "shippingbox.circle.fill"
        case "nltk-data": "books.vertical.fill"
        case "ml-compiler-cache": "flame.circle.fill"
        case "wandb-cache": "chart.xyaxis.line"
        case "flashinfer-jax-cache": "bolt.shield.fill"
        case "nlp-models": "text.book.closed.fill"
        case "poetry-cache": "shippingbox.and.arrow.backward"
        case "tts-models": "waveform.and.mic"
        case "bentoml-store": "cube.transparent.fill"
        case "tabby-ml": "terminal.fill"
        case "cupy-numba-cache": "cpu.fill"
        case "flair-allennlp": "text.book.closed"
        case "docling-models": "doc.viewfinder.fill"
        case "rembg-deepface-models": "person.crop.rectangle.stack"
        case "cuda-torch-extensions": "memorychip.fill"
        case "sglang-cache": "bolt.horizontal.circle.fill"
        case "dspy-cache": "sparkles.rectangle.stack"
        case "fvcore-detectron2": "viewfinder.rectangular"
        case "llamaindex-cache": "books.vertical.fill"
        case "crawl4ai-cache": "globe.americas.fill"
        case "sklearn-data": "chart.bar.doc.horizontal.fill"
        case "fiftyone-zoo": "photo.stack.fill"
        case "argos-translate": "character.book.closed.fill"
        case "fastai-cache": "hare.fill"
        case "tfds-data": "cylinder.split.1x2.fill"
        case "onnx-pyg-cache": "point.3.connected.trianglepath.dotted"
        case "clearml-cache": "tray.full.fill"
        case "voiceink": "waveform.and.mic"
        case "crewai-storage": "person.3.sequence.fill"
        case "gradio-cache": "square.grid.2x2.fill"
        case "stability-matrix": "photo.stack.fill"
        case "n8n-local": "point.3.connected.trianglepath.dotted"
        case "langflow": "flowchart.fill"
        case "flowise": "point.3.connected.trianglepath.dotted"
        case "letta": "brain.head.profile.fill"
        case "open-webui": "bubble.left.and.text.bubble.right.fill"
        case "foundry-local": "cube.transparent.fill"
        case "ramalama": "shippingbox.fill"
        case "krita-ai-diffusion": "paintbrush.pointed.fill"
        case "podman-ai-lab": "shippingbox.and.arrow.backward.fill"
        case "github-copilot-cli": "terminal.fill"
        case "mistral-vibe": "wind"
        case "factory-droid": "cpu.fill"
        case "localai": "server.rack"
        case "crush": "sparkles.rectangle.stack.fill"
        case "auggie": "bolt.horizontal.circle.fill"
        case "jetbrains-junie": "sparkles"
        case "pi-agent": "chevron.left.forwardslash.chevron.right"
        case "chatbox": "bubble.left.and.bubble.right.fill"
        case "hermes-agent": "brain.head.profile.fill"
        case "promptfoo": "checkmark.shield.fill"
        case "rovo-dev": "terminal.fill"
        case "kimi-code": "moon.stars.fill"
        case "open-interpreter": "applescript.fill"
        case "grok-cli": "bolt.fill"
        case "inspect-ai": "magnifyingglass.circle.fill"
        case "codebuddy": "person.2.wave.2.fill"
        case "arize-phoenix": "flame.fill"
        case "fabric-cli": "square.grid.3x3.topleft.filled"
        case "forgecode": "hammer.fill"
        case "pearai": "leaf.fill"
        case "void-editor": "circle.lefthalf.filled"
        case "oh-my-pi": "terminal.fill"
        case "zcode-cli": "chevron.left.forwardslash.chevron.right"
        case "amazon-q": "cloud.fill"
        case "qoder-ide": "sparkles"
        case "browser-use": "globe"
        case "codebuff": "bolt.horizontal.fill"
        case "tabnine": "text.cursor"
        case "mem0": "brain.head.profile"
        case "devin-cli": "cpu.fill"
        case "sourcegraph-cody": "magnifyingglass.circle.fill"
        case "plandex": "list.bullet.rectangle.portrait.fill"
        case "aichat": "terminal.fill"
        case "gptme": "bubble.left.and.text.bubble.right.fill"
        case "llm-cli": "command.square.fill"
        case "mempalace": "building.columns.fill"
        case "agentmemory": "memorychip.fill"
        case "shell-gpt": "chevron.left.forwardslash.chevron.right"
        case "deepseek-harness": "sparkles.rectangle.stack.fill"
        case "chromadb-cache": "cube.transparent.fill"
        case "litellm-cache": "arrow.triangle.branch"
        case "composio": "puzzlepiece.extension.fill"
        case "dvc-cache": "externaldrive.badge.timemachine"
        case "mlflow": "chart.xyaxis.line"
        case "label-studio": "tag.square.fill"
        case "zenml": "point.3.connected.trianglepath.dotted"
        case "weaviate-embedded": "cylinder.split.1x2.fill"
        default: "app"
        }
    }
}

struct StorageGlyph: View {
    let symbol: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background {
                ZStack {
                    shape.fill(tint.opacity(0.13))
                    shape.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [tint.opacity(0.32), tint.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }
}

/// Emits concentric Liquid Glass radar pulse rings during active scanning.
private struct ScanningRadarGlyph: View {
    let isActive: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            if isActive {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    ForEach(0..<2, id: \.self) { ring in
                        let phase = (t * 0.65 + Double(ring) * 0.5).truncatingRemainder(dividingBy: 1.0)
                        RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                            .strokeBorder(StorageTheme.accent.opacity((1.0 - phase) * 0.42), lineWidth: 1.6)
                            .frame(width: size + CGFloat(phase) * 24, height: size + CGFloat(phase) * 24)
                    }
                }
            }
            StorageGlyph(symbol: "waveform.path", tint: StorageTheme.accent, size: size)
        }
        .frame(width: size + 16, height: size + 16)
        .accessibilityHidden(true)
    }
}

private struct StorageNotice: View {
    let title: String
    let message: String
    let symbol: String
    let tone: StorageTone

    var body: some View {
        HStack(alignment: .center, spacing: 13) {
            StorageGlyph(
                symbol: symbol,
                tint: tone == .warning ? StorageTheme.warning : StorageTheme.accent,
                size: 44
            )
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .storagePanel()
    }
}

private struct StorageTrack: View {
    let fraction: Double
    let tint: Color
    let height: CGFloat
    var shimmering = false

    var body: some View {
        GeometryReader { geometry in
            let clamped = min(max(fraction, 0), 1)
            let width = geometry.size.width * clamped

            Capsule()
                .fill(StorageTheme.border.opacity(0.68))
                .overlay(alignment: .leading) {
                    if width > 0 {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [tint.opacity(0.88), tint],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.24), .clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            if shimmering {
                                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                                    let phase = (timeline.date.timeIntervalSinceReferenceDate * 0.85)
                                        .truncatingRemainder(dividingBy: 1.0)
                                    let bandWidth = max(width * 0.38, 28)
                                    let xOffset = -bandWidth + (width + bandWidth * 1.6) * CGFloat(phase)
                                    LinearGradient(
                                        colors: [.clear, .white.opacity(0.42), .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                    .frame(width: bandWidth, height: height)
                                    .offset(x: xOffset)
                                }
                                .clipShape(Capsule())
                            }
                        }
                        .frame(width: width)
                    }
                }
        }
        .frame(height: height)
    }
}

private struct StorageSegmentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Segment(configuration: configuration)
    }

    private struct Segment: View {
        let configuration: Configuration

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isFocused) private var isFocused
        @StateObject private var pointer = StoragePointerState()

        var body: some View {
            configuration.label
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.black.opacity(configuration.isPressed ? 0.16 : 0))
                        .allowsHitTesting(false)
                    if isFocused {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(StorageTheme.ink, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .onHover { pointer.isInside = $0 }
                .animation(StorageMotion.quick(reduceMotion), value: pointer.isInside)
                .animation(StorageMotion.quick(reduceMotion), value: configuration.isPressed)
        }
    }
}

private final class StoragePointerState: ObservableObject {
    @Published var isInside = false
}

/// Displays the bundled 3D Liquid Glass sculpture with levitation & hover tilt, falling back to vector layers when unbundled.
private struct WelcomeHeroShowcase: View {
    let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let stageShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        ZStack {
            stageShape
                .fill(
                    RadialGradient(
                        colors: [
                            StorageTheme.ambientPrimary.opacity(hovered ? 0.24 : 0.17),
                            StorageTheme.accentWash.opacity(0.45),
                            .clear
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: compact ? 84 : 138
                    )
                )

            if let hero = StorageBrand.welcomeHero {
                if reduceMotion {
                    heroArtwork(hero, floatOffset: 0, shadowScale: 1)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        let wave = sin(t * 1.55)
                        let floatOffset = CGFloat(wave) * (compact ? 2.5 : 4.8)
                        let shadowScale = 1.0 - CGFloat(wave) * 0.06
                        heroArtwork(hero, floatOffset: floatOffset, shadowScale: shadowScale)
                    }
                }
            } else {
                StorageLayersArtwork()
            }
        }
        .rotation3DEffect(
            .degrees(hovered && !reduceMotion ? 4.5 : 0),
            axis: (x: -0.4, y: 1.0, z: 0.0),
            perspective: 0.65
        )
        .scaleEffect(hovered && !reduceMotion ? 1.035 : 1)
        .onHover { hovered = $0 }
        .animation(StorageMotion.expressive(reduceMotion), value: hovered)
        .accessibilityHidden(true)
    }

    private func heroArtwork(_ image: NSImage, floatOffset: CGFloat, shadowScale: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [StorageTheme.glassShadow.opacity(0.20), .clear],
                        center: .center,
                        startRadius: 2,
                        endRadius: compact ? 42 : 76
                    )
                )
                .frame(width: compact ? 82 : 148, height: compact ? 14 : 22)
                .scaleEffect(shadowScale)
                .padding(.bottom, compact ? 4 : 6)

            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(compact ? 4 : 6)
                .offset(y: floatOffset - (compact ? 3 : 6))
                .shadow(color: StorageTheme.accent.opacity(0.18), radius: 12, x: 0, y: 6)
        }
    }
}

private struct StorageLayersArtwork: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 226, size.height / 188)
            var artwork = context
            artwork.translateBy(x: (size.width - 226 * scale) / 2, y: (size.height - 188 * scale) / 2)
            artwork.scaleBy(x: scale, y: scale)

            let background = Path(roundedRect: CGRect(x: 2, y: 2, width: 222, height: 184), cornerRadius: 22)
            artwork.fill(background, with: .linearGradient(
                Gradient(colors: [StorageTheme.accentWash, StorageTheme.panel.opacity(0.58)]),
                startPoint: CGPoint(x: 20, y: 8),
                endPoint: CGPoint(x: 205, y: 174)
            ))
            artwork.stroke(background, with: .color(StorageTheme.accent.opacity(0.18)), lineWidth: 1)

            for x in stride(from: 18.0, through: 210.0, by: 16.0) {
                for y in stride(from: 19.0, through: 171.0, by: 16.0) {
                    let tick = Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                    artwork.fill(tick, with: .color(StorageTheme.accent.opacity(0.25)))
                }
            }

            for layer in 0..<3 {
                let rect = CGRect(
                    x: 28 + Double(layer) * 9,
                    y: 41 + Double(layer) * 42,
                    width: 161,
                    height: 30
                )
                drawLayer(rect, in: artwork, tint: StorageTheme.accent.opacity(1 - Double(layer) * 0.15))
            }
        }
        .accessibilityHidden(true)
    }

    private func drawLayer(_ rect: CGRect, in context: GraphicsContext, tint: Color) {
        let tile = Path(roundedRect: rect, cornerRadius: 8)
        let shadow = Path(roundedRect: rect.offsetBy(dx: 2, dy: 4), cornerRadius: 8)
        context.fill(shadow, with: .color(tint.opacity(0.10)))
        context.fill(tile, with: .linearGradient(
            Gradient(colors: [StorageTheme.raised, StorageTheme.panel]),
            startPoint: CGPoint(x: rect.minX, y: rect.minY),
            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))
        context.stroke(tile, with: .color(tint.opacity(0.38)), lineWidth: 1)

        let light = Path(ellipseIn: CGRect(x: rect.minX + 12, y: rect.midY - 3, width: 6, height: 6))
        context.fill(light, with: .color(tint))
        let slot = Path(
            roundedRect: CGRect(x: rect.minX + 26, y: rect.midY - 2, width: 55, height: 4),
            cornerRadius: 2
        )
        context.fill(slot, with: .color(tint.opacity(0.24)))

        for index in 0..<3 {
            let trace = Path(
                roundedRect: CGRect(
                    x: rect.maxX - 39 + Double(index) * 8,
                    y: rect.midY - 4,
                    width: 3,
                    height: 8
                ),
                cornerRadius: 1.5
            )
            context.fill(trace, with: .color(tint.opacity(0.48)))
        }
    }
}

private func hasPermissionIssue(in issues: [ScanIssue]) -> Bool {
    let message = L10n.text("No permission to read")
    return issues.contains { $0.reason == message }
}

private struct PermissionAccessGuidance: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Full Disk Access is optional. Grant it in System Settings only if you want to scan protected app folders."))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.text("Open Privacy Settings")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("open-privacy-settings")
        }
        .padding(.top, 2)
    }
}

private func summaryNote(_ text: String, symbol: String, tone: StorageTone = .neutral) -> some View {
    Label(text, systemImage: symbol)
        .font(.caption)
        .foregroundStyle(tone == .warning ? StorageTheme.warning : StorageTheme.muted)
        .fixedSize(horizontal: false, vertical: true)
}

private struct SparseDiskAccountingStrip: View {
    let allocatedBytes: Int64
    let logicalBytes: Int64
    let sparseSavingsBytes: Int64
    let deduplicatedHardLinkCount: Int
    let deduplicatedHardLinkBytes: Int64
    let cloudOnlyFileCount: Int
    let cloudOnlyLogicalBytes: Int64
    let compact: Bool

    var body: some View {
        let ratio = logicalBytes > 0 ? min(max(Double(allocatedBytes) / Double(logicalBytes), 0), 1) : 1
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StorageTheme.warning)
                    .accessibilityHidden(true)
                Text(L10n.text("Disk Blocks vs. Logical Size"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                Spacer(minLength: 6)
                if sparseSavingsBytes > 0 {
                    Text(L10n.text("%1$@ sparse", storageSize(sparseSavingsBytes)))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(StorageTheme.warning)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(StorageTheme.warning.opacity(0.13), in: Capsule())
                }
            }

            if sparseSavingsBytes > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    StorageTrack(fraction: ratio, tint: StorageTheme.accent, height: 6)
                        .accessibilityHidden(true)
                    HStack(spacing: 8) {
                        Text(L10n.text("%1$@ on disk · %2$@ logical", storageSize(allocatedBytes), storageSize(logicalBytes)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                        Spacer(minLength: 4)
                        if !compact, deduplicatedHardLinkCount > 0 {
                            Text(L10n.text("%1$lld files · %2$@ avoided double-count", Int64(deduplicatedHardLinkCount), storageSize(deduplicatedHardLinkBytes)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(StorageTheme.muted)
                        }
                    }
                }
            }

            if (compact || sparseSavingsBytes == 0), deduplicatedHardLinkCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Hard-Links Deduplicated"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ avoided double-count", Int64(deduplicatedHardLinkCount), storageSize(deduplicatedHardLinkBytes)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
            }

            if cloudOnlyFileCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Cloud-Only Files Skipped"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ in cloud (0 B local)", Int64(cloudOnlyFileCount), storageSize(cloudOnlyLogicalBytes)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised.opacity(0.72), in: shape)
        .overlay {
            shape.strokeBorder(StorageTheme.border.opacity(0.8), lineWidth: 0.9)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("overview-sparse-accounting")
    }
}

private struct DiskBlockAccountingCard: View {
    let app: AppUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StorageGlyph(symbol: "internaldrive", tint: StorageTheme.warning, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Disk Blocks vs. Logical Size"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Sparse VM images and hard-linked files can look larger in Finder than the actual blocks allocated on disk."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if app.hasSignificantSparseSavings {
                VStack(alignment: .leading, spacing: 6) {
                    StorageTrack(fraction: app.allocatedRatio, tint: StorageTheme.accent, height: 7)
                        .accessibilityHidden(true)
                    HStack(spacing: 12) {
                        accountingStat(L10n.text("Allocated on Disk"), value: storageSize(app.allocatedBytes), tint: StorageTheme.accent)
                        accountingStat(L10n.text("Logical File Size"), value: storageSize(app.bytes), tint: StorageTheme.ink)
                        accountingStat(L10n.text("Unallocated Sparse Space"), value: storageSize(app.sparseSavingsBytes), tint: StorageTheme.warning)
                    }
                }
            }

            if app.effectiveDeduplicatedHardLinkCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Hard-Links Deduplicated"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ avoided double-count", Int64(app.effectiveDeduplicatedHardLinkCount), storageSize(app.effectiveDeduplicatedHardLinkBytes)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
                .padding(.top, app.hasSignificantSparseSavings ? 2 : 0)
            }

            if app.effectiveCloudOnlyFileCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Cloud-Only Files Skipped"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ in cloud (0 B local)", Int64(app.effectiveCloudOnlyFileCount), storageSize(app.effectiveCloudOnlyLogicalBytes)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
                .padding(.top, (app.hasSignificantSparseSavings || app.effectiveDeduplicatedHardLinkCount > 0) ? 2 : 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-disk-block-accounting")
    }

    private func accountingStat(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(StorageTheme.muted)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SparseLocationComparisonBar: View {
    let location: LocationUsage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            if location.hasSignificantSparseSavings {
                HStack(spacing: 6) {
                    Text(L10n.text("Disk Blocks vs. Logical Size"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$@ sparse", storageSize(location.sparseSavingsBytes)))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(StorageTheme.warning)
                }
                StorageTrack(fraction: location.allocatedRatio, tint: StorageTheme.accent, height: 5)
                    .accessibilityHidden(true)
                Text(L10n.text("%1$@ on disk · %2$@ logical", storageSize(location.allocatedBytes), storageSize(location.bytes)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(StorageTheme.muted)
            }
            if location.effectiveDeduplicatedHardLinkCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Hard-Links Deduplicated"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ avoided double-count", Int64(location.effectiveDeduplicatedHardLinkCount), storageSize(location.effectiveDeduplicatedHardLinkBytes)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
            }
            if location.effectiveCloudOnlyFileCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Cloud-Only Files Skipped"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                    Spacer(minLength: 4)
                    Text(L10n.text("%1$lld files · %2$@ in cloud (0 B local)", Int64(location.effectiveCloudOnlyFileCount), storageSize(location.effectiveCloudOnlyLogicalBytes)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised, in: shape)
        .accessibilityElement(children: .combine)
    }
}


private func ageBucketTint(_ bucket: StorageAgeBucket) -> Color {
    switch bucket {
    case .recent: StorageTheme.accent
    case .warm: StorageTheme.success
    case .cool: StorageTheme.warning
    case .cold: StorageTheme.muted
    }
}

private func ageBucketShortLabel(_ bucket: StorageAgeBucket) -> String {
    switch bucket {
    case .recent: L10n.text("< 7d")
    case .warm: L10n.text("7–30d")
    case .cool: L10n.text("30–90d")
    case .cold: L10n.text("> 90d")
    }
}

private func ageBucketLongLabel(_ bucket: StorageAgeBucket) -> String {
    switch bucket {
    case .recent: L10n.text("Recent (< 7d)")
    case .warm: L10n.text("Warm (7–30d)")
    case .cool: L10n.text("Cool (30–90d)")
    case .cold: L10n.text("Cold (> 90d)")
    }
}

private struct StorageAgeSegmentedBar: View {
    let breakdown: StorageAgeBreakdown
    let height: CGFloat

    var body: some View {
        let active = StorageAgeBucket.allCases.filter { breakdown.bytes(for: $0) > 0 }
        let total = max(Double(breakdown.totalBytes), 1)
        GeometryReader { geometry in
            let spacing: CGFloat = active.count > 1 ? 2 : 0
            let usable = max(geometry.size.width - spacing * CGFloat(max(active.count - 1, 0)), 1)
            HStack(spacing: spacing) {
                ForEach(active, id: \.self) { bucket in
                    let fraction = Double(breakdown.bytes(for: bucket)) / total
                    Capsule()
                        .fill(ageBucketTint(bucket))
                        .frame(width: max(3, usable * CGFloat(fraction)), height: height)
                }
            }
        }
        .frame(height: height)
        .background(StorageTheme.border.opacity(0.45), in: Capsule())
        .accessibilityHidden(true)
    }
}

private struct StorageAgeBreakdownStrip: View {
    let breakdown: StorageAgeBreakdown
    let compact: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StorageTheme.accent)
                    .accessibilityHidden(true)
                Text(L10n.text("Data Age (Last Activity)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                Spacer(minLength: 6)
                if breakdown.staleBytes > 0 {
                    Text(L10n.text("30d+ Inactive: %@", storageSize(breakdown.staleBytes)))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(StorageTheme.warning)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(StorageTheme.warning.opacity(0.13), in: Capsule())
                }
            }

            StorageAgeSegmentedBar(breakdown: breakdown, height: 6)

            let columns = compact
                ? [GridItem(.flexible()), GridItem(.flexible())]
                : [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                ForEach(StorageAgeBucket.allCases, id: \.self) { bucket in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(ageBucketTint(bucket))
                            .frame(width: 6.5, height: 6.5)
                            .accessibilityHidden(true)
                        Text(ageBucketShortLabel(bucket))
                            .font(.caption2)
                            .foregroundStyle(StorageTheme.muted)
                        Spacer(minLength: 2)
                        Text(storageSize(breakdown.bytes(for: bucket)))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(StorageTheme.ink)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised.opacity(0.72), in: shape)
        .overlay {
            shape.strokeBorder(StorageTheme.border.opacity(0.8), lineWidth: 0.9)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("overview-age-breakdown")
    }
}

private struct StorageBudgetStrip: View {
    let totalAllocatedBytes: Int64
    let previewableAllocatedBytes: Int64
    let isDemoMode: Bool
    let compact: Bool

    @AppStorage("aiStorageMap.budgetMaxGB") private var savedBudgetMaxGB: Int = 0
    @State private var demoBudgetMaxGB: Int = 50

    private var activeLimitGB: Int {
        isDemoMode ? demoBudgetMaxGB : savedBudgetMaxGB
    }

    private func setLimitGB(_ gb: Int) {
        if isDemoMode {
            demoBudgetMaxGB = gb
        } else {
            savedBudgetMaxGB = gb
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let policy = StorageBudgetPolicy(
            maxTotalBytes: activeLimitGB > 0 ? StorageBudgetPolicy.gigabytes(Double(activeLimitGB)) : nil
        )
        let evaluation = StorageBudgetEvaluator.evaluate(
            totalAllocatedBytes: totalAllocatedBytes,
            previewableAllocatedBytes: previewableAllocatedBytes,
            policy: policy
        )
        let tint: Color = {
            guard let evaluation else { return StorageTheme.muted }
            switch evaluation.status {
            case .withinBudget: return StorageTheme.success
            case .approaching, .exceeded: return StorageTheme.warning
            }
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "gauge.medium")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(evaluation == nil ? StorageTheme.accent : tint)
                    .accessibilityHidden(true)
                Text(L10n.text("Storage Budget"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                if let evaluation {
                    Text(statusTitle(evaluation.status))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.13), in: Capsule())
                }
                Spacer(minLength: 6)
                Menu {
                    Button(L10n.text("Budget Off")) { setLimitGB(0) }
                    Divider()
                    ForEach(StorageBudgetPolicy.presetGigabytes, id: \.self) { preset in
                        Button(L10n.text("%lld GB", Int64(preset))) { setLimitGB(preset) }
                    }
                } label: {
                    Text(activeLimitGB > 0 ? L10n.text("%lld GB", Int64(activeLimitGB)) : L10n.text("Budget Off"))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(StorageTheme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(StorageTheme.panel.opacity(0.85), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(StorageTheme.border.opacity(0.85), lineWidth: 0.8)
                        }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("overview-budget-picker")
            }

            if let evaluation, let limit = evaluation.totalLimitBytes, let pct = evaluation.totalUtilizationPercent {
                let ratio = limit > 0 ? min(max(Double(evaluation.totalUsedBytes) / Double(limit), 0), 1) : 0
                let pctString = String(format: "%.0f%%", pct)
                VStack(alignment: .leading, spacing: 5) {
                    StorageTrack(fraction: ratio, tint: tint, height: 6)
                        .accessibilityHidden(true)
                    HStack(spacing: 8) {
                        Text(L10n.text("%1$@ of %2$@ (%3$@)", storageSize(evaluation.totalUsedBytes), storageSize(limit), pctString))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                        Spacer(minLength: 4)
                        if !compact {
                            Text(evaluation.totalExceeded
                                 ? L10n.text("%@ over budget · read-only", storageSize(evaluation.totalOverageBytes))
                                 : L10n.text("%@ remaining · read-only", storageSize(evaluation.totalHeadroomBytes ?? 0)))
                                .font(.caption2.monospacedDigit().weight(evaluation.totalExceeded ? .semibold : .regular))
                                .foregroundStyle(evaluation.totalExceeded ? StorageTheme.warning : StorageTheme.muted)
                        }
                    }
                }
            } else {
                Text(L10n.text("Set an optional read-only disk cap (or use --max-gb in CLI). Never deletes files."))
                    .font(.caption2)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised.opacity(0.72), in: shape)
        .overlay {
            shape.strokeBorder(
                evaluation?.exceeded == true ? StorageTheme.warning.opacity(0.45) : StorageTheme.border.opacity(0.8),
                lineWidth: 0.9
            )
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-storage-budget")
    }

    private func statusTitle(_ status: StorageBudgetStatus) -> String {
        switch status {
        case .withinBudget: L10n.text("Within Budget")
        case .approaching: L10n.text("Approaching Limit")
        case .exceeded: L10n.text("Budget Exceeded")
        }
    }
}

private struct StorageAgeBreakdownCard: View {
    let breakdown: StorageAgeBreakdown
    let isModelWeightDominated: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StorageGlyph(symbol: "clock.arrow.circlepath", tint: StorageTheme.accent, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isModelWeightDominated
                         ? L10n.text("Data Age on Disk (Read-Only)")
                         : L10n.text("Data Age & Activity (Read-Only)"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(isModelWeightDominated
                         ? L10n.text("Uses latest file activity (max of mtime/atime). Model weights are write-once and APFS updates access time lazily — a daily-used model may still show its download age. Informational only.")
                         : L10n.text("Grouped by latest file activity (max of mtime/atime) on disk blocks. Informational only — never changes protection rules."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if breakdown.staleBytes > 0 {
                    Text(isModelWeightDominated
                         ? L10n.text("30d+ On Disk: %@", storageSize(breakdown.staleBytes))
                         : L10n.text("30d+ Inactive: %@", storageSize(breakdown.staleBytes)))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(StorageTheme.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(StorageTheme.warning.opacity(0.13), in: Capsule())
                }
            }

            StorageAgeSegmentedBar(breakdown: breakdown, height: 7)

            HStack(spacing: 12) {
                ForEach(StorageAgeBucket.allCases, id: \.self) { bucket in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(ageBucketTint(bucket))
                                .frame(width: 6.5, height: 6.5)
                                .accessibilityHidden(true)
                            Text(ageBucketLongLabel(bucket))
                                .font(.caption2)
                                .foregroundStyle(StorageTheme.muted)
                                .lineLimit(1)
                        }
                        Text(storageSize(breakdown.bytes(for: bucket)))
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(StorageTheme.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-age-breakdown")
    }
}

private struct LargestFilesOverviewCard: View {
    let files: [LargestFileEntry]
    let compact: Bool
    let onSelectApp: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StorageGlyph(symbol: "doc.badge.gearshape", tint: StorageTheme.accent, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Largest Individual Files"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Top %lld files by allocated disk space (read-only · zero extra disk reads)", Int64(files.count)))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            VStack(spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    Button {
                        onSelectApp(file.appID)
                    } label: {
                        HStack(spacing: 10) {
                            Text("#\(index + 1)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(StorageTheme.muted)
                                .frame(width: 20, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(verbatim: file.fileName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StorageTheme.ink)
                                        .lineLimit(1)
                                    if file.hasSignificantSparseSavings {
                                        Text(L10n.text("Sparse"))
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(StorageTheme.warning)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(StorageTheme.warning.opacity(0.14), in: Capsule())
                                            .help(L10n.text("%1$@ on disk · %2$@ logical", storageSize(file.allocatedBytes), storageSize(file.logicalBytes)))
                                    }
                                }
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(StorageTheme.appTint(file.appID))
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    Text(file.appName)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(StorageTheme.muted)
                                        .lineLimit(1)
                                    if !compact {
                                        Text("·")
                                            .font(.caption2)
                                            .foregroundStyle(StorageTheme.muted.opacity(0.7))
                                        Text(file.category.displayName)
                                            .font(.caption2)
                                            .foregroundStyle(StorageTheme.muted)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 6)
                            Text(storageSize(file.allocatedBytes))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(StorageTheme.ink)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(StorageTheme.muted)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StorageRowStyle())
                    .accessibilityIdentifier("overview-largest-file-\(index)")
                    .accessibilityHint(L10n.text("Open storage details"))

                    if index < files.count - 1 {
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
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-largest-files")
    }
}

private struct DuplicateCandidatesOverviewCard: View {
    let groups: [DuplicateCandidateGroup]
    let totalPotentialRedundantBytes: Int64
    let isDemoMode: Bool
    let compact: Bool
    let onSelectApp: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                StorageGlyph(symbol: "square.on.square", tint: StorageTheme.warning, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(L10n.text("Potential Duplicate Candidates"))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(StorageTheme.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(L10n.text("~%@ potential redundant", storageSize(totalPotentialRedundantBytes)))
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(StorageTheme.warning)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(StorageTheme.warning.opacity(0.13), in: Capsule())
                    }
                    Text(L10n.text("Exact-size metadata matches only — file contents are never read or hashed. Verify before removing (0 B freed)."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(verbatim: group.files.first?.fileName ?? "—")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StorageTheme.ink)
                                .lineLimit(1)
                            if group.isCrossApp {
                                Text(L10n.text("Cross-App"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(StorageTheme.accent)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(StorageTheme.accentWash, in: Capsule())
                            }
                            Text(L10n.text("%lld copies", Int64(group.files.count)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(StorageTheme.muted)
                            Spacer(minLength: 4)
                            Text(L10n.text("%@ each", storageSize(group.logicalBytes)))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(StorageTheme.ink)
                        }

                        VStack(spacing: 4) {
                            ForEach(Array(group.files.prefix(3).enumerated()), id: \.element.id) { fileIndex, file in
                                HStack(spacing: 6) {
                                    Button {
                                        onSelectApp(file.appID)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(StorageTheme.appTint(file.appID))
                                                .frame(width: 6, height: 6)
                                                .accessibilityHidden(true)
                                            Text(file.appName)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(StorageTheme.ink)
                                                .lineLimit(1)
                                            if !compact {
                                                Text(verbatim: DemoStorageReport.abbreviatePath(file.path))
                                                    .font(.system(.caption2, design: .monospaced))
                                                    .foregroundStyle(StorageTheme.muted)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("overview-duplicate-\(index)-file-\(fileIndex)")
                                    .accessibilityHint(L10n.text("Open storage details"))

                                    Spacer(minLength: 4)

                                    if !isDemoMode {
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(StorageTheme.accent)
                                        }
                                        .buttonStyle(.plain)
                                        .help(L10n.text("Show in Finder"))
                                        .accessibilityLabel(L10n.text("Show in Finder"))
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 9)

                    if index < groups.count - 1 {
                        Rectangle()
                            .fill(StorageTheme.border.opacity(0.55))
                            .frame(height: 1)
                            .padding(.horizontal, 9)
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
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview-duplicate-candidates")
    }
}

private struct AppLargestFilesCard: View {
    let files: [LargestFileEntry]
    let isDemoMode: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StorageGlyph(symbol: "doc.badge.gearshape", tint: StorageTheme.accent, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Largest Files (Read-Only)"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(StorageTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("Read-only metadata view of the biggest individual files in this tool. Never deletes or modifies files."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            VStack(spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: file.fileName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StorageTheme.ink)
                                    .lineLimit(1)
                                if file.hasSignificantSparseSavings {
                                    Text(L10n.text("Sparse"))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(StorageTheme.warning)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(StorageTheme.warning.opacity(0.14), in: Capsule())
                                        .help(L10n.text("%1$@ on disk · %2$@ logical", storageSize(file.allocatedBytes), storageSize(file.logicalBytes)))
                                }
                            }
                            Text(verbatim: DemoStorageReport.abbreviatePath(file.path))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(StorageTheme.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 6)
                        Text(storageSize(file.allocatedBytes))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(StorageTheme.ink)
                        if !isDemoMode {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StorageTheme.accent)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.text("Show in Finder"))
                            .accessibilityLabel(L10n.text("Show in Finder"))
                            .accessibilityIdentifier("app-largest-file-reveal-\(index)")
                        }
                    }
                    .padding(.vertical, 7.5)
                    .padding(.horizontal, 9)

                    if index < files.count - 1 {
                        Rectangle()
                            .fill(StorageTheme.border.opacity(0.55))
                            .frame(height: 1)
                            .padding(.horizontal, 9)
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
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-largest-files")
    }
}

private func categorySymbol(_ category: StorageCategory) -> String {
    switch category {
    case .cache: "tray"
    case .logs: "doc.text"
    case .sessions: "text.bubble"
    case .appData: "folder"
    case .environment: "cpu"
    case .models: "cube.box"
    case .unknown: "questionmark.circle"
    }
}
