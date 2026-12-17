import Charts
import StorageCore
import SwiftUI

@MainActor
struct StorageTrendsView: View {
    let history: StorageHistory
    let revision: Int
    let historySaveFailed: Bool
    let onScan: () -> Void
    let onClear: () -> Void

    @State private var period = StorageHistoryPeriod.day
    @State private var snapshot: StorageHistorySnapshot?
    @State private var errorMessage: String?
    @State private var showClearConfirmation = false
    @State private var clearing = false

    private struct Query: Equatable {
        let revision: Int
        let period: StorageHistoryPeriod
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(StorageTheme.warning)
                        .accessibilityIdentifier("trends-error")
                }
                if historySaveFailed {
                    Text(L10n.text("The last scan could not be saved to history."))
                        .foregroundStyle(StorageTheme.warning)
                }
                if let snapshot {
                    if let latest = snapshot.entries.last {
                        summary(latest, comparison: snapshot.trend)
                        if snapshot.entries.count > 1 {
                            timeline(Array(snapshot.entries.suffix(30)))
                        }
                        applicationList(latest, comparison: snapshot.trend)
                        footer
                    } else {
                        emptyState
                    }
                } else if errorMessage == nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L10n.text("Loading Storage Trends"))
                }
            }
            .padding(24)
            .frame(maxWidth: 850, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("storage-trends")
        .task(id: Query(revision: revision, period: period)) { await load() }
        .alert(L10n.text("Clear storage history?"), isPresented: $showClearConfirmation) {
            Button(L10n.text("Clear History"), role: .destructive) { clear() }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("This clears only the storage snapshots saved by AI Storage Map."))
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Storage Trends"))
                .font(.system(size: 28, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Complete scans save one local storage summary per day, without file paths."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.text("No storage history yet"), systemImage: "chart.xyaxis.line")
                .font(.headline)
            Text(L10n.text("Run a complete scan to start tracking storage over time."))
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.text("Start Scan"), action: onScan)
                .buttonStyle(StorageButtonStyle(.primary, compact: true))
                .accessibilityIdentifier("trends-start-scan")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
    }

    private func summary(_ latest: StorageHistoryEntry, comparison: StorageHistoryTrend?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text("Latest Complete Scan")).font(.subheadline.weight(.medium))
                    Text(formatDate(latest.recordedAt))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
                Spacer()
                Text(storageSize(latest.totalAllocatedBytes))
                    .font(.title2.weight(.semibold).monospacedDigit())
            }
            Picker(L10n.text("Compare Periods"), selection: $period) {
                Text(L10n.text("Day")).tag(StorageHistoryPeriod.day)
                Text(L10n.text("Week")).tag(StorageHistoryPeriod.week)
                Text(L10n.text("Month")).tag(StorageHistoryPeriod.month)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("trends-period")

            if let comparison, let delta = comparison.deltaAllocatedBytes {
                Label(formattedChange(delta), systemImage: changeSymbol(delta))
                    .foregroundStyle(changeColor(delta))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("trends-change")
            } else {
                Text(L10n.text("No comparable scans for these periods."))
                    .font(.subheadline)
                    .foregroundStyle(StorageTheme.muted)
            }
        }
        .padding(16)
        .storagePanel()
    }

    private func timeline(_ entries: [StorageHistoryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Recent Complete Scans"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Chart(entries, id: \.recordedAt) { entry in
                BarMark(
                    x: .value(L10n.text("Scan Date"), entry.recordedAt, unit: .day),
                    y: .value(L10n.text("Disk Usage"), entry.totalAllocatedBytes)
                )
                .foregroundStyle(StorageTheme.accent)
                .cornerRadius(3)
                .accessibilityLabel(formatDate(entry.recordedAt))
                .accessibilityValue(storageSize(entry.totalAllocatedBytes))
            }
            .chartYAxis {
                AxisMarks { mark in
                    AxisGridLine()
                    if let bytes = mark.as(Int64.self) {
                        AxisValueLabel { Text(storageSize(bytes)) }
                    }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 155)
            .accessibilityIdentifier("trends-timeline")
        }
        .padding(16)
        .storagePanel()
    }

    private func applicationList(_ latest: StorageHistoryEntry, comparison: StorageHistoryTrend?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("By App"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(latest.apps.sorted(by: { $0.allocatedBytes > $1.allocatedBytes }), id: \.id) { app in
                HStack(alignment: .center, spacing: 10) {
                    AppStorageGlyph(appID: app.id, size: 26)
                        .accessibilityHidden(true)
                    Text(appLabel(app.id)).font(.callout.weight(.medium))
                    Spacer(minLength: 6)
                    if let comparison, let delta = comparison.deltaAllocatedBytes(for: app.id) {
                        Text(formattedChange(delta))
                            .font(.caption)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(changeColor(delta))
                    }
                    Text(storageSize(app.allocatedBytes))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(StorageTheme.muted)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
    }

    private var footer: some View {
        Button(L10n.text("Clear History…")) { showClearConfirmation = true }
            .buttonStyle(StorageButtonStyle(.quiet, compact: true))
            .disabled(clearing)
            .accessibilityIdentifier("trends-clear")
    }

    private func load() async {
        do {
            let loaded = try await history.snapshot(period)
            guard !Task.isCancelled else { return }
            snapshot = loaded
            errorMessage = nil
        } catch {
            guard !Task.isCancelled else { return }
            snapshot = nil
            errorMessage = L10n.text("Storage history could not be loaded.")
        }
    }

    private func clear() {
        guard !clearing else { return }
        clearing = true
        Task {
            defer { clearing = false }
            do {
                try await history.clear()
                snapshot = nil
                onClear()
            } catch {
                errorMessage = L10n.text("Storage history could not be cleared.")
            }
        }
    }

    private func appLabel(_ id: String) -> String {
        AppDiscovery.displayName(for: id)
    }

    private func formattedChange(_ bytes: Int64) -> String {
        if bytes > 0 { return L10n.text("%@ more", storageSize(bytes)) }
        if bytes < 0 { return L10n.text("%@ less", storageSize(-bytes)) }
        return L10n.text("No change")
    }

    private func changeSymbol(_ bytes: Int64) -> String {
        if bytes > 0 { return "arrow.up.right" }
        if bytes < 0 { return "arrow.down.right" }
        return "equal"
    }

    private func changeColor(_ bytes: Int64) -> Color {
        if bytes > 0 { return StorageTheme.warning }
        if bytes < 0 { return StorageTheme.success }
        return StorageTheme.muted
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
