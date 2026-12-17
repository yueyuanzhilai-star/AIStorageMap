import StorageCore
import SwiftUI

@MainActor
final class LiveCleanupModel: ObservableObject {
    enum Activity {
        case checkRecovery, preview, move, restore, release

        var title: String {
            switch self {
            case .checkRecovery: L10n.text("Checking Recovery")
            case .preview: L10n.text("Checking Cache")
            case .move: L10n.text("Moving Cache")
            case .restore: L10n.text("Restoring Cache")
            case .release: L10n.text("Freeing Space")
            }
        }
    }

    enum Result {
        case moved, restored, released(Int64)
    }

    enum Confirmation: Identifiable {
        case move(LiveCleanupBatchPlan)
        case release(LiveCleanupRecovery)
        case releaseDirect(LiveCleanupBatchPlan)

        var id: String {
            switch self {
            case .move: "move"
            case .release(let recovery): "release-\(recovery.id.rawValue)"
            case .releaseDirect: "releaseDirect"
            }
        }
    }

    @Published private(set) var plan: LiveCleanupBatchPlan?
    @Published private(set) var unavailable: [LiveCleanupReview.Unavailable] = []
    @Published private(set) var recoveries: [LiveCleanupRecovery] = []
    @Published private(set) var recoveryIssues: [LiveCleanupRecoveryIssue] = []
    @Published var selectedRecovery: LiveCleanupTarget?
    @Published private(set) var recoveryChecked = false
    @Published private(set) var activity: Activity?
    @Published private(set) var result: Result?
    @Published private(set) var errorMessage: String?
    @Published private(set) var history: CleanupHistorySnapshot?
    @Published var confirmation: Confirmation?

    private let cleanup = LiveCleanup()
    private var submittedTargets: [LiveCleanupTarget] = []

    var isBusy: Bool { activity != nil }
    var recovery: LiveCleanupRecovery? {
        recoveries.first(where: { $0.id == selectedRecovery }) ?? recoveries.first
    }
    var recoveryTargets: Set<LiveCleanupTarget> {
        Set(recoveries.map(\.id)).union(recoveryIssues.map(\.id))
    }

    func refreshRecovery(previewOnOpen: [LiveCleanupTarget] = []) {
        perform(.checkRecovery, refreshHistory: true) { [self] in
            try await loadRecoveries()
            if !previewOnOpen.isEmpty {
                activity = .preview
                try await review(previewOnOpen)
            }
        }
    }

    func preview(_ targets: [LiveCleanupTarget]) {
        guard recoveryChecked, !isBusy, !targets.isEmpty else { return }
        discardPreview()
        perform(.preview) { [self] in
            try await review(targets)
        }
    }

    func retryPreview() {
        preview(submittedTargets)
    }

    func discardPreview() {
        guard !isBusy else { return }
        clearPreview()
        submittedTargets = []
        errorMessage = nil
    }

    func move(_ plan: LiveCleanupBatchPlan, onChanged: @escaping () -> Void) {
        guard recoveryChecked, self.plan != nil else { return }
        perform(.move, refreshHistory: true, recheckRecoveryOnFailure: true) { [self] in
            clearPreview()
            defer { onChanged() }
            let staged = try await cleanup.confirmBatch(plan)
            includeRecoveries(staged)
            selectedRecovery = staged.first?.id
            result = .moved
            try await loadRecoveries()
        }
    }

    func restore(_ recovery: LiveCleanupRecovery, onChanged: @escaping () -> Void) {
        guard recoveryChecked else { return }
        perform(.restore, refreshHistory: true, recheckRecoveryOnFailure: true) { [self] in
            clearPreview()
            try await cleanup.restore(recovery)
            removeRecovery(recovery)
            result = .restored
            onChanged()
            try await loadRecoveries()
        }
    }

    func release(_ recovery: LiveCleanupRecovery, onChanged: @escaping () -> Void) {
        guard recoveryChecked else { return }
        perform(.release, refreshHistory: true, recheckRecoveryOnFailure: true) { [self] in
            clearPreview()
            let bytes = try await cleanup.release(recovery)
            removeRecovery(recovery)
            result = .released(bytes)
            onChanged()
            try await loadRecoveries()
        }
    }

    func releaseDirect(_ plan: LiveCleanupBatchPlan, onChanged: @escaping () -> Void) {
        guard recoveryChecked, self.plan != nil else { return }
        perform(.release, refreshHistory: true, recheckRecoveryOnFailure: true) { [self] in
            clearPreview()
            defer { onChanged() }
            let targets = Set(plan.items.map(\.id))
            let staged = try await cleanup.confirmBatch(plan).filter { targets.contains($0.id) }
            includeRecoveries(staged)
            var releasedBytes: Int64 = 0
            for cache in staged {
                let bytes = try await cleanup.release(cache)
                removeRecovery(cache)
                let (sum, overflow) = releasedBytes.addingReportingOverflow(bytes)
                releasedBytes = overflow ? .max : sum
                result = .released(releasedBytes)
            }
            try await loadRecoveries()
        }
    }

    private func review(_ targets: [LiveCleanupTarget]) async throws {
        submittedTargets = targets
        result = nil
        clearPreview()
        let review = try await cleanup.review(targets)
        unavailable = review.unavailable
        plan = review.plan
    }

    private func loadRecoveries() async throws {
        do {
            let inspection = try await cleanup.recoveryInspection()
            recoveries = inspection.verified
            recoveryIssues = inspection.issues
            let occupied = recoveryTargets
            if let plan, plan.items.contains(where: { occupied.contains($0.id) }) {
                clearPreview()
            }
            recoveryChecked = true
        } catch {
            recoveryChecked = false
            throw error
        }
    }

    private func clearPreview() {
        plan = nil
        unavailable = []
        confirmation = nil
    }

    private func includeRecoveries(_ staged: [LiveCleanupRecovery]) {
        let targets = Set(staged.map(\.id))
        recoveries.removeAll { targets.contains($0.id) }
        recoveries.append(contentsOf: staged)
    }

    private func removeRecovery(_ recovery: LiveCleanupRecovery) {
        recoveries.removeAll { $0.id == recovery.id }
    }

    private func perform(
        _ activity: Activity,
        refreshHistory: Bool = false,
        recheckRecoveryOnFailure: Bool = false,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        guard !isBusy else { return }
        self.activity = activity
        errorMessage = nil
        switch activity {
        case .move, .restore, .release: result = nil
        case .checkRecovery, .preview: break
        }
        Task {
            defer { self.activity = nil }
            do {
                try await operation()
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? L10n.text("Cache cleanup paused. Check the details and try again.")
                if recheckRecoveryOnFailure {
                    try? await loadRecoveries()
                }
            }
            if refreshHistory {
                history = try? await cleanup.history()
            }
        }
    }
}

@MainActor
struct LiveCleanupView: View {
    private enum ScrollAnchor { case cleanup, recovery }

    @ObservedObject var model: LiveCleanupModel
    let apps: [AppUsage]
    let quickTargets: [LiveCleanupTarget]
    let hasScan: Bool
    let onScan: () -> Void
    let onChanged: () -> Void
    let onSelectApp: (String) -> Void
    @State private var excludedTargets: Set<LiveCleanupTarget> = []

    private var candidates: [LiveCleanupCandidate] { apps.flatMap(LiveCleanup.candidates) }
    private var offeredTargets: [LiveCleanupTarget] { quickTargets.isEmpty ? candidates.map(\.id) : quickTargets }
    private var hasRecovery: Bool { model.recovery != nil || !model.recoveryIssues.isEmpty }
    private var selectedTargets: [LiveCleanupTarget] {
        let excluded = excludedTargets.union(model.recoveryTargets)
        return offeredTargets.filter { !excluded.contains($0) }
    }
    private var hasBatch: Bool { (model.plan?.items.count ?? 0) > 1 }
    private var waitingForAppQuit: Bool {
        !model.unavailable.isEmpty && model.unavailable.allSatisfy(\.requiresAppQuit)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 12) {
                            Text(L10n.text("Cache Cleanup"))
                                .font(.system(size: 28, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 0)
                            if model.recoveryChecked, hasRecovery {
                                Button {
                                    scroll.scrollTo(ScrollAnchor.recovery, anchor: .top)
                                } label: {
                                    Label(L10n.text("View Recovery"), systemImage: "archivebox")
                                }
                                .buttonStyle(StorageButtonStyle(.secondary))
                                .accessibilityIdentifier("live-cleanup-view-recovery")
                            }
                        }
                        .id(ScrollAnchor.cleanup)
                        if let result = model.result { resultCard(result) }
                        content
                        if model.plan != nil, !model.unavailable.isEmpty { unavailableCard }
                        if model.recoveryChecked, hasRecovery {
                            VStack(alignment: .leading, spacing: 18) {
                                if !model.recoveryIssues.isEmpty { recoveryIssuesCard }
                                if let recovery = model.recovery { recoveryCard(recovery) }
                            }
                            .id(ScrollAnchor.recovery)
                        }
                        if let message = model.errorMessage {
                            feedback(message, symbol: "exclamationmark.triangle", tone: .warning)
                                .accessibilityIdentifier("live-cleanup-error")
                        }
                        if model.history != nil || !model.isBusy {
                            historySection
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 780, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: model.activity) { activity in
                    if activity == .preview {
                        scroll.scrollTo(ScrollAnchor.cleanup, anchor: .top)
                    }
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(StorageTheme.ink)
        .background(StorageTheme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-cleanup-workspace")
        .alert(item: $model.confirmation, content: alert)
    }

    @ViewBuilder
    private var content: some View {
        if !model.recoveryChecked {
            infoCard(
                model.isBusy ? L10n.text("Checking Recovery") : L10n.text("Recovery Check Needed"),
                L10n.text("Check for a saved cache before starting another cleanup."),
                symbol: "clock.arrow.circlepath"
            )
        } else if model.activity == .preview {
            infoCard(
                L10n.text("Checking Cache"),
                L10n.text("Scanning is read-only. Each change in Cleanup needs your confirmation."),
                symbol: "magnifyingglass"
            )
        } else if let plan = model.plan {
            VStack(alignment: .leading, spacing: 16) {
                cardHeading(
                    L10n.text("Cleanup Preview"),
                    L10n.text("Free space now, or move the cache to Recovery for a possible restore. Recovery still uses disk space."),
                    symbol: "eye"
                )
                amount(L10n.text("Total Estimated Space to Free"), size: plan.estimatedBytes, alignment: .leading)
                if !model.unavailable.isEmpty {
                    Label(L10n.text("Some selected caches were skipped."), systemImage: "lock.shield")
                        .font(.callout)
                        .foregroundStyle(StorageTheme.warning)
                }
                ForEach(plan.items) { item in
                    cacheDetails(
                        appName: item.appName, itemName: item.itemName, path: item.path,
                        amountLabel: L10n.text("Estimated Space to Free"), size: hasBatch ? item.estimatedBytes : nil
                    )
                }
            }
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .storagePanel(emphasized: true)
        } else if !model.unavailable.isEmpty {
            unavailableCard
        } else {
            if !offeredTargets.isEmpty {
                infoCard(
                    L10n.text("Cleanup Candidates"),
                    L10n.text("Select caches to preview their exact locations and estimated size."),
                    symbol: "checkmark.shield"
                )
                VStack(alignment: .leading, spacing: 10) {
                    let groups = Dictionary(grouping: offeredTargets, by: \.appName)
                    let selected = Set(selectedTargets)
                    ForEach(groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { appName in
                        Text(appName)
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(groups[appName, default: []], id: \.self) { target in
                            let held = model.recoveryTargets.contains(target)
                            HStack(spacing: 10) {
                                Toggle(target.displayName, isOn: targetSelection(target))
                                    .toggleStyle(.checkbox)
                                    .disabled(held || model.isBusy)
                                    .accessibilityIdentifier("live-cleanup-target-\(target.rawValue)")
                                Spacer(minLength: 4)
                                if held {
                                    Text(L10n.text("Resolve Recovery First"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(StorageTheme.muted)
                                } else if let candidate = candidates.first(where: { $0.id == target }) {
                                    Text(storageSize(candidate.scannedBytes))
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(StorageTheme.muted)
                                        .fixedSize()
                                }
                            }
                        }
                    }
                    if hasScan, !selected.isEmpty {
                        let selectedBytes = scannedCacheBytes(candidates.filter { selected.contains($0.id) })
                        Text(L10n.text("Scanned cache size: %@", storageSize(selectedBytes)))
                            .font(.callout.weight(.semibold))
                            .accessibilityIdentifier("live-cleanup-selected-size")
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .storagePanel()
            } else {
                infoCard(
                    hasScan ? L10n.text("No verified cleanup items") : L10n.text("Scan to Find Verified Caches"),
                    hasScan
                        ? L10n.text("Cleanup is available when this Mac has a supported cache with verified rebuild behavior.")
                        : L10n.text("Scanning is read-only. Each change in Cleanup needs your confirmation."),
                    symbol: "magnifyingglass"
                )
                ForEach(apps, id: \.id) { app in
                    Button { onSelectApp(app.id) } label: {
                        HStack(spacing: 12) {
                            AppStorageGlyph(appID: app.id, size: 32)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(app.name).font(.callout.weight(.semibold))
                                Text(LiveCleanup.noCandidateReason(for: app))
                                    .font(.caption)
                                    .foregroundStyle(StorageTheme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .accessibilityHidden(true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .storagePanel()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live-cleanup-app-\(app.id)")
                }
            }
        }
    }

    private var unavailableCard: some View {
        let title = if waitingForAppQuit {
            L10n.text("Quit Apps to Continue")
        } else if model.plan == nil {
            L10n.text("Cleanup Is Paused")
        } else {
            L10n.text("Caches That Did Not Pass Verification")
        }
        let scanned = candidates
        return VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "lock.shield")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.unavailable) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("%1$@ · %2$@", entry.id.appName, entry.id.displayName))
                        .font(.callout.weight(.semibold))
                    Text(entry.reason)
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if entry.requiresAppQuit, let candidate = scanned.first(where: { $0.id == entry.id }) {
                        Text(L10n.text("Scanned cache size: %@", storageSize(candidate.scannedBytes)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(StorageTheme.muted)
                            .accessibilityIdentifier("live-cleanup-paused-size-\(entry.id.rawValue)")
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if model.plan != nil { retryPreviewButton(.secondary) }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-cleanup-unavailable")
    }

    private func targetSelection(_ target: LiveCleanupTarget) -> Binding<Bool> {
        Binding(
            get: { !model.recoveryTargets.contains(target) && !excludedTargets.contains(target) },
            set: { selected in
                if selected { excludedTargets.remove(target) }
                else { excludedTargets.insert(target) }
            }
        )
    }

    private var recoverySelection: Binding<LiveCleanupTarget?> {
        Binding(get: { model.recovery?.id }, set: { model.selectedRecovery = $0 })
    }

    private var recoveryIssuesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.text("Saved Caches Need Attention"), systemImage: "exclamationmark.triangle")
                .font(.headline)
                .foregroundStyle(StorageTheme.warning)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.recoveryIssues) { issue in
                VStack(alignment: .leading, spacing: 6) {
                    itemIdentity(issue.id.appName, issue.id.displayName)
                    Text(issue.reason)
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    cachePath(issue.recoveryPath, accessibilityID: "live-cleanup-recovery-issue-path")
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live-cleanup-recovery-issue-\(issue.id.rawValue)")
            }
            Button(L10n.text("Check Again")) { model.refreshRecovery() }
                .buttonStyle(StorageButtonStyle(.secondary))
                .disabled(model.isBusy)
                .accessibilityIdentifier("live-cleanup-recheck-recovery")
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-cleanup-recovery-issues")
    }

    private func recoveryCard(_ recovery: LiveCleanupRecovery) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            cardHeading(
                recovery.isReleasePending ? L10n.text("Cache Removal Incomplete") : L10n.text("Cache in Recovery"),
                recovery.isReleasePending
                    ? L10n.text("Retry to remove any remaining cache files. The cache can no longer be restored.")
                    : L10n.text("The cache still uses disk space. Restore it or permanently remove only this saved cache to free space."),
                symbol: "archivebox"
            )
            if model.recoveries.count > 1 {
                Picker(L10n.text("Saved Cache"), selection: recoverySelection) {
                    ForEach(model.recoveries) { saved in
                        Text(L10n.text("%1$@ · %2$@", saved.appName, saved.itemName)).tag(Optional(saved.id))
                    }
                }
                .disabled(model.isBusy)
                .accessibilityIdentifier("live-cleanup-recovery-target")
            }
            cacheDetails(
                appName: recovery.appName,
                itemName: recovery.itemName,
                path: recovery.path,
                amountLabel: L10n.text("Space Still in Use"),
                size: recovery.isReleasePending ? nil : recovery.estimatedBytes
            )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { recoveryActions(recovery) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { recoveryActions(recovery) }
            }
            .disabled(model.isBusy)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-cleanup-recovery")
    }

    @ViewBuilder
    private func recoveryActions(_ recovery: LiveCleanupRecovery) -> some View {
        if !recovery.isReleasePending {
            Button(L10n.text("Restore Cache")) { model.restore(recovery, onChanged: onChanged) }
                .buttonStyle(StorageButtonStyle(.primary))
                .accessibilityIdentifier("live-cleanup-restore")
        }
        Button(recovery.isReleasePending ? L10n.text("Retry Freeing Space…") : L10n.text("Free Space…")) {
            model.confirmation = .release(recovery)
        }
        .buttonStyle(StorageButtonStyle(recovery.isReleasePending ? .primary : .secondary))
        .accessibilityIdentifier("live-cleanup-release")
    }

    private func cacheDetails(
        appName: String,
        itemName: String,
        path: String,
        amountLabel: String,
        size: Int64?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    itemIdentity(appName, itemName)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    if let size {
                        amount(amountLabel, size: size, alignment: .trailing)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    itemIdentity(appName, itemName)
                    if let size {
                        amount(amountLabel, size: size, alignment: .leading)
                    }
                }
            }
            cachePath(path)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func cachePath(_ path: String, accessibilityID: String = "live-cleanup-path") -> some View {
        Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityIdentifier(accessibilityID)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Cleanup History"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if let history = model.history {
                if history.mightBeIncomplete {
                    historyNote(L10n.text("Some cleanup actions may be missing from history."))
                }
                if history.entries.isEmpty {
                    historyNote(L10n.text("No cleanup actions recorded yet."))
                } else {
                    ForEach(history.entries.prefix(3), content: historyRow)
                    if history.entries.count > 3 {
                        DisclosureGroup(L10n.text("Older Cleanup Actions")) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(history.entries.dropFirst(3), content: historyRow)
                            }
                            .padding(.top, 8)
                        }
                        .font(.callout)
                        .accessibilityIdentifier("live-cleanup-history-older")
                    }
                }
            } else {
                historyNote(L10n.text("Cleanup history is unavailable."))
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-cleanup-history")
    }

    private func historyRow(_ entry: CleanupHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    historyTitle(entry).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    historyDate(entry).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 4) {
                    historyTitle(entry)
                    historyDate(entry)
                }
            }
            historyNote(historyResult(entry))
            historyNote(L10n.text("%1$@ · %2$@", entry.appName, entry.cacheName))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func historyTitle(_ entry: CleanupHistoryEntry) -> some View {
        let title: String = switch entry.action {
        case .moveToRecovery: entry.completed ? L10n.text("Moved to Recovery") : L10n.text("Move Cache")
        case .restore: entry.completed ? L10n.text("Cache Restored") : L10n.text("Restore Cache")
        case .release: entry.completed ? L10n.text("Cache Removed") : L10n.text("Permanently Remove")
        }
        return Text(title)
            .font(.callout.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func historyDate(_ entry: CleanupHistoryEntry) -> some View {
        Text(entry.date, format: .dateTime.year().month().day().hour().minute())
            .font(.caption)
            .foregroundStyle(StorageTheme.muted)
    }

    private func historyResult(_ entry: CleanupHistoryEntry) -> String {
        guard let bytes = entry.estimatedBytes else { return L10n.text("Result could not be verified.") }
        if entry.action == .release { return L10n.text("Estimated space freed: %@", storageSize(bytes)) }
        return L10n.text("Estimated cache size · %@", storageSize(bytes))
    }

    private func historyNote(_ note: String) -> some View {
        Text(note)
            .font(.caption)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func itemIdentity(_ appName: String, _ itemName: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(appName)
                .font(.caption.weight(.medium))
                .foregroundStyle(StorageTheme.muted)
            Text(itemName)
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func amount(_ label: String, size: Int64, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(StorageTheme.muted)
            Text(storageSize(size))
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(StorageTheme.accent)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("live-cleanup-amount")
    }

    private func infoCard(_ title: String, _ description: String, symbol: String) -> some View {
        cardHeading(title, description, symbol: symbol)
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .storagePanel(emphasized: true)
    }

    private func cardHeading(_ title: String, _ description: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(StorageTheme.accent)
                .frame(width: 38, height: 38)
                .background(StorageTheme.accentWash, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func resultCard(_ result: LiveCleanupModel.Result) -> some View {
        let message: String = switch result {
        case .moved: L10n.text("Moved to Recovery")
        case .restored: L10n.text("Cache Restored")
        case let .released(bytes): L10n.text("Estimated space freed: %@", storageSize(bytes))
        }
        return feedback(message, symbol: "checkmark.circle.fill", tone: .success)
            .accessibilityIdentifier("live-cleanup-result")
    }

    private func feedback(_ message: String, symbol: String, tone: StorageTone) -> some View {
        Label(message, systemImage: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(tone.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: 10))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(StorageTheme.border)
                .frame(height: 1)
                .accessibilityHidden(true)
            HStack(spacing: 10) {
                if let activity = model.activity {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                    Text(activity.title)
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) { actions }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .trailing, spacing: 8) { actions }
                }
                .disabled(model.isBusy)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .background(StorageTheme.raised)
    }

    @ViewBuilder
    private var actions: some View {
        if !model.recoveryChecked {
            Button(L10n.text("Check Recovery")) { model.refreshRecovery() }
                .buttonStyle(StorageButtonStyle(.secondary))
                .accessibilityIdentifier("live-cleanup-check-recovery")
        } else if let plan = model.plan {
            Button(L10n.text("Change Selection"), action: model.discardPreview)
                .buttonStyle(StorageButtonStyle(.secondary))
                .accessibilityIdentifier("live-cleanup-cancel-preview")
            Button(L10n.text("Move to Recovery…")) { model.confirmation = .move(plan) }
                .buttonStyle(StorageButtonStyle(.secondary))
                .accessibilityIdentifier("live-cleanup-move")
            Button(L10n.text("Free Space Now…")) { model.confirmation = .releaseDirect(plan) }
                .buttonStyle(StorageButtonStyle(.primary))
                .accessibilityIdentifier("live-cleanup-release-direct")
        } else if !model.unavailable.isEmpty {
            Button(L10n.text("Change Selection"), action: model.discardPreview)
                .buttonStyle(StorageButtonStyle(.secondary))
                .accessibilityIdentifier("live-cleanup-cancel-preview")
            retryPreviewButton(.primary)
        } else if !offeredTargets.isEmpty {
            Button(L10n.text("Preview Cleanup")) { model.preview(selectedTargets) }
                .buttonStyle(StorageButtonStyle(.primary))
                .disabled(selectedTargets.isEmpty)
                .accessibilityIdentifier("live-cleanup-preview")
        } else {
            Button(hasScan ? L10n.text("Scan Again") : L10n.text("Start Scan"), action: onScan)
                .buttonStyle(StorageButtonStyle(.primary))
                .accessibilityIdentifier("live-cleanup-scan")
        }
    }

    private func retryPreviewButton(_ kind: StorageButtonStyle.Kind) -> some View {
        Button(L10n.text("Check Again"), action: model.retryPreview)
            .buttonStyle(StorageButtonStyle(kind))
            .disabled(model.isBusy)
            .accessibilityIdentifier("live-cleanup-retry-preview")
    }

    private func alert(_ action: LiveCleanupModel.Confirmation) -> Alert {
        let title: String
        let message: String
        let button: String
        let commit: () -> Void
        switch action {
        case .move(let plan):
            let hasBatch = plan.items.count > 1
            title = hasBatch ? L10n.text("Move Selected Caches to Recovery?") : L10n.text("Move This Cache to Recovery?")
            message = hasBatch
                ? L10n.text("The selected caches can be restored individually and will still use disk space in Recovery.")
                : L10n.text("This moves only the cache in the preview. It can be restored and will still use disk space in Recovery.")
            button = hasBatch ? L10n.text("Move Selected Caches") : L10n.text("Move Cache")
            commit = { model.move(plan, onChanged: onChanged) }
        case .release(let recovery):
            title = L10n.text("Permanently Remove This Cache?")
            message = L10n.text("This permanently removes the saved cache to free space. Recovery will end.")
            button = L10n.text("Permanently Remove")
            commit = { model.release(recovery, onChanged: onChanged) }
        case .releaseDirect(let plan):
            let hasBatch = plan.items.count > 1
            title = hasBatch ? L10n.text("Permanently Remove Selected Caches?") : L10n.text("Permanently Remove This Cache?")
            message = hasBatch
                ? L10n.text("The selected caches in the preview will be permanently removed to free space.")
                : L10n.text("Only the cache in the preview will be removed to free space. You cannot restore this copy.")
            button = L10n.text("Permanently Remove")
            commit = { model.releaseDirect(plan, onChanged: onChanged) }
        }
        return Alert(
            title: Text(title),
            message: Text(message),
            primaryButton: .destructive(Text(button), action: commit),
            secondaryButton: .cancel(Text(L10n.text("Cancel")))
        )
    }
}
