import StorageCore
import SwiftUI

@MainActor
final class SampleCleanupModel: ObservableObject {
    enum Screen {
        case starting
        case choose
        case preview(SampleCleanupPlan)
        case cleaned(SampleCleanupResult)
        case restored(SampleRestoreResult)
    }

    enum Activity {
        case prepare
        case preview
        case clean
        case restore

        var title: String {
            switch self {
            case .prepare: L10n.text("Checking Samples")
            case .preview: L10n.text("Checking Selection")
            case .clean: L10n.text("Clearing Samples")
            case .restore: L10n.text("Restoring Samples")
            }
        }
    }

    @Published private(set) var screen: Screen = .starting
    @Published private(set) var candidates: [SampleCacheCandidate] = []
    @Published private(set) var selection: Set<SampleCacheID> = []
    @Published private(set) var activity: Activity?
    @Published private(set) var message: String?

    private var lab: SampleCleanupLab?

    var isBusy: Bool { activity != nil }

    func prepareIfNeeded() {
        if case .starting = screen, message == nil { prepare() }
    }

    func prepare() {
        perform(.prepare) {
            if self.lab == nil {
                self.lab = try await Task.detached(priority: .userInitiated) {
                    try SampleCleanupLab()
                }.value
            }
            guard let lab = self.lab else { return }
            self.candidates = try await lab.candidates()
            self.selection = Set(self.candidates.map(\.id))
            self.screen = .choose
        }
    }

    func select(_ id: SampleCacheID, isSelected: Bool) {
        guard !isBusy, candidates.contains(where: { $0.id == id }) else { return }
        if isSelected { selection.insert(id) } else { selection.remove(id) }
    }

    func preview() {
        guard case .choose = screen, let lab, !selection.isEmpty else { return }
        let selected = selection
        perform(.preview) {
            do {
                self.screen = .preview(try await lab.preview(selected: selected))
            } catch {
                await self.refreshSelection(in: lab)
                throw error
            }
        }
    }

    func returnToSelection() {
        guard case .preview = screen, !isBusy else { return }
        screen = .choose
    }

    func confirm() {
        guard case let .preview(plan) = screen, let lab else { return }
        perform(.clean) {
            do {
                self.screen = .cleaned(try await lab.confirm(plan))
            } catch {
                await self.refreshSelection(in: lab)
                throw error
            }
        }
    }

    func restore() {
        guard let lab else { return }
        perform(.restore) {
            self.screen = .restored(try await lab.restore())
        }
    }

    private func refreshSelection(in lab: SampleCleanupLab) async {
        candidates = (try? await lab.candidates()) ?? []
        selection.formIntersection(candidates.map(\.id))
        screen = .choose
    }

    private func perform(_ activity: Activity, operation: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        self.activity = activity
        message = nil
        Task {
            defer { self.activity = nil }
            do {
                try await operation()
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? L10n.text("Could not complete the practice. Try again.")
            }
        }
    }
}

@MainActor
struct SampleCleanupView: View {
    @ObservedObject var model: SampleCleanupModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOverview: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header.id("cleanup-page-start")
                        progress
                        ZStack(alignment: .topLeading) {
                            content
                                .id(phase)
                                .transition(phaseTransition)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(StorageMotion.settle(reduceMotion), value: phase)

                        if let message = model.message {
                            notice(message, symbol: "exclamationmark.triangle")
                                .accessibilityIdentifier("cleanup-error")
                        }
                    }
                    .frame(maxWidth: 740, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 24)
                }
                .onChange(of: phase) { _ in
                    scroll.scrollTo("cleanup-page-start", anchor: .top)
                }
            }

            Rectangle()
                .fill(StorageTheme.border)
                .frame(height: 1)
                .accessibilityHidden(true)
            footer
                .padding(.horizontal, 26)
                .padding(.vertical, 13)
                .background(StorageTheme.raised)
        }
        .foregroundStyle(StorageTheme.ink)
        .background(StorageTheme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cleanup-workspace")
        .onAppear(perform: model.prepareIfNeeded)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(L10n.text("Cleanup Practice"))
                .font(.system(size: 30, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            StorageTag(L10n.text("Test samples only"), symbol: "flask", tone: .accent)
        }
    }

    private enum Phase: Hashable {
        case starting, choose, preview, cleaned, restored
    }

    private enum Step: Int, CaseIterable {
        case select, review, result

        var title: String {
            switch self {
            case .select: L10n.text("Select Samples")
            case .review: L10n.text("Review List")
            case .result: L10n.text("Results")
            }
        }
    }

    private var phase: Phase {
        switch model.screen {
        case .starting: .starting
        case .choose: .choose
        case .preview: .preview
        case .cleaned: .cleaned
        case .restored: .restored
        }
    }

    private var currentStep: Step {
        switch phase {
        case .starting, .choose: .select
        case .preview: .review
        case .cleaned, .restored: .result
        }
    }

    private var phaseTransition: AnyTransition {
        if !reduceMotion && (phase == .cleaned || phase == .restored) {
            return .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)),
                removal: .opacity
            )
        }
        return StorageMotion.entry(reduceMotion)
    }

    private var progress: some View {
        HStack(spacing: 3) {
            ForEach(Step.allCases, id: \.self) { step in
                if step != .select {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(StorageTheme.muted)
                }
                progressItem(step)
            }
        }
        .padding(5)
        .storagePanel()
        .animation(StorageMotion.quick(reduceMotion), value: currentStep)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Practice Progress"))
        .accessibilityValue(L10n.text("Step %lld of %lld: %@", Int64(currentStep.rawValue + 1), Int64(Step.allCases.count), currentStep.title))
    }

    private func progressItem(_ step: Step) -> some View {
        let current = step == currentStep
        let complete = step.rawValue < currentStep.rawValue
        return HStack(spacing: 7) {
            Group {
                if complete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                } else {
                    Text("\(step.rawValue + 1)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                }
            }
            .frame(width: 20, height: 20)
            .foregroundStyle(current ? StorageTheme.onAccent : complete ? StorageTheme.success : StorageTheme.muted)
            .background(
                current ? StorageTheme.accent : complete ? StorageTheme.successWash : StorageTheme.raised,
                in: Circle()
            )
            Text(step.title)
                .font(.system(size: 12, weight: current ? .semibold : .medium))
                .foregroundStyle(current ? StorageTheme.ink : StorageTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(current ? StorageTheme.accentWash : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var content: some View {
        switch model.screen {
        case .starting:
            if model.isBusy || model.message == nil {
                statePanel(L10n.text("Checking Samples"), glyph: "hourglass", pending: true)
            } else {
                statePanel(L10n.text("Could Not Prepare Samples"), glyph: "exclamationmark.circle")
            }
        case .choose:
            if model.candidates.isEmpty {
                statePanel(L10n.text("No Verified Sample Caches"), glyph: "tray")
            } else {
                selectionContent
            }
        case let .preview(plan):
            previewContent(plan)
        case let .cleaned(result):
            cleanupResult(result)
        case let .restored(result):
            restoreResult(result)
        }
    }

    private var selectionContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading(L10n.text("Verified Sample Caches"), count: L10n.text("Selected: %lld", Int64(model.selection.count)))
            cacheList(model.candidates, selectable: true)
            contextNote(L10n.text("Work records are kept."), symbol: "lock.fill")
        }
    }

    private func previewContent(_ plan: SampleCleanupPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            estimate(plan)
            sectionHeading(L10n.text("Caches to Clear"), count: L10n.text("Samples: %lld", Int64(plan.candidates.count)))
            cacheList(plan.candidates, selectable: false)
            contextNote(L10n.text("Restore available during this session."), symbol: "arrow.uturn.backward")
        }
    }

    private func sectionHeading(_ title: String, count: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Text(count)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(StorageTheme.muted)
        }
    }

    private func contextNote(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func statePanel(_ title: String, glyph: String, pending: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if pending && !reduceMotion {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: glyph)
                        .font(.system(size: 18, weight: .medium))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 44, height: 44)
            .foregroundStyle(StorageTheme.accent)
            .background(StorageTheme.accentWash, in: RoundedRectangle(cornerRadius: 12))
            Text(title).font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .combine)
    }

    private func estimate(_ plan: SampleCleanupPlan) -> some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: "internaldrive")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(StorageTheme.accent)
                .frame(width: 46, height: 46)
                .background(StorageTheme.accentWash, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.text("Estimated Space Freed"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(StorageTheme.muted)
                Text(storageSize(plan.estimatedBytes))
                    .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(L10n.text("Selected sample disk usage"))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cleanup-estimate")
    }

    private func cleanupResult(_ result: SampleCleanupResult) -> some View {
        resultPanel(
            title: result.removedCount > 0
                ? L10n.text("Samples cleared: %lld", Int64(result.removedCount))
                : L10n.text("No Samples Cleared"),
            symbol: result.notice == nil && result.removedCount > 0 ? "checkmark" : "info",
            success: result.removedCount > 0 && result.notice == nil,
            noticeText: result.notice
        ) {
            if result.removedCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L10n.text("Estimated Space Freed"))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                    Text(storageSize(result.estimatedBytes))
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                }
            }
            if result.remainingRestoreCount > 0 {
                contextNote(L10n.text("Restorable this session: %lld", Int64(result.remainingRestoreCount)), symbol: "arrow.uturn.backward")
            }
        }
    }

    private func restoreResult(_ result: SampleRestoreResult) -> some View {
        resultPanel(
            title: result.restoredCount > 0
                ? L10n.text("Samples restored: %lld", Int64(result.restoredCount))
                : L10n.text("No Samples Restored"),
            symbol: result.remainingRestoreCount == 0 && result.restoredCount > 0 ? "checkmark" : "arrow.uturn.backward",
            success: result.restoredCount > 0 && result.remainingRestoreCount == 0 && result.notice == nil,
            noticeText: result.notice
        ) {
            if result.restoredCount > 0 {
                contextNote(L10n.text("Restored content verified."), symbol: "checkmark.shield")
            }
            if result.remainingRestoreCount > 0 {
                contextNote(L10n.text("Still to restore: %lld", Int64(result.remainingRestoreCount)), symbol: "arrow.uturn.backward")
            }
        }
    }

    private func resultPanel<Detail: View>(
        title: String,
        symbol: String,
        success: Bool,
        noticeText: String?,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        let tone: StorageTone = success ? .success : noticeText == nil ? .accent : .warning
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tone.foreground)
                    .frame(width: 48, height: 48)
                    .background(tone.fill, in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(tone.foreground.opacity(0.18), lineWidth: 1)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    detail()
                }
                Spacer(minLength: 0)
            }
            if let noticeText {
                notice(noticeText, symbol: "exclamationmark.triangle")
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cleanup-result")
    }

    private func notice(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(StorageTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(StorageTheme.warningWash, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .combine)
    }

    private func cacheList(_ candidates: [SampleCacheCandidate], selectable: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(candidates) { cache in
                if selectable {
                    SampleCacheChoice(
                        cache: cache,
                        isOn: Binding(
                            get: { model.selection.contains(cache.id) },
                            set: { model.select(cache.id, isSelected: $0) }
                        )
                    )
                } else {
                    SampleCacheLabel(cache: cache)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .combine)
                }

                if cache.id != candidates.last?.id {
                    Rectangle()
                        .fill(StorageTheme.border)
                        .frame(height: 1)
                        .padding(.horizontal, 10)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(4)
        .storagePanel()
        .disabled(model.isBusy)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if phase == .preview {
                Button(action: model.returnToSelection) {
                    Label(L10n.text("Back to Selection"), systemImage: "chevron.left")
                }
                .buttonStyle(StorageButtonStyle(.quiet))
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("cleanup-back")
                .disabled(model.isBusy)
            } else {
                Button(action: onOverview) {
                    Label(L10n.text("Back to Overview"), systemImage: "chevron.left")
                }
                .buttonStyle(StorageButtonStyle(.quiet))
                .accessibilityIdentifier("cleanup-close")
                .disabled(model.isBusy)
            }

            Spacer(minLength: 4)
            if let activity = model.activity, phase != .starting {
                busyIndicator(activity)
            } else if case .choose = model.screen, !model.selection.isEmpty {
                let selectedBytes = model.candidates.lazy
                    .filter { model.selection.contains($0.id) }
                    .reduce(Int64(0)) { $0 + $1.allocatedBytes }
                Text(L10n.text("Selected: %@", storageSize(selectedBytes)))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(StorageTheme.muted)
                    .lineLimit(1)
            }

            primaryAction
                .disabled(model.isBusy)
        }
    }

    private func busyIndicator(_ activity: SampleCleanupModel.Activity) -> some View {
        HStack(spacing: 6) {
            if reduceMotion {
                Image(systemName: "hourglass")
                    .font(.system(size: 11, weight: .semibold))
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(activity.title)
                .font(.system(size: 12))
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        }
        .foregroundStyle(StorageTheme.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .accessibilityIdentifier("cleanup-busy")
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch model.screen {
        case .starting:
            if model.message != nil {
                replayButton(L10n.text("Prepare Again"))
            }
        case .choose:
            if model.candidates.isEmpty {
                replayButton(L10n.text("Check Again"))
            } else {
                Button(action: model.preview) {
                    HStack(spacing: 7) {
                        Text(model.message == nil ? L10n.text("Preview Cleanup") : L10n.text("Preview Again"))
                        Image(systemName: "arrow.right").accessibilityHidden(true)
                    }
                }
                .buttonStyle(StorageButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("cleanup-preview")
                .disabled(model.selection.isEmpty)
            }
        case .preview:
            Button(L10n.text("Confirm Sample Cleanup"), role: .destructive, action: model.confirm)
                .buttonStyle(StorageButtonStyle(.danger))
                .accessibilityIdentifier("cleanup-confirm")
        case let .cleaned(result):
            restoreOrReplay(remaining: result.remainingRestoreCount)
        case let .restored(result):
            restoreOrReplay(remaining: result.remainingRestoreCount)
        }
    }

    @ViewBuilder
    private func restoreOrReplay(remaining: Int) -> some View {
        if remaining > 0 {
            Button(action: model.restore) {
                Label(L10n.text("Restore Samples"), systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(StorageButtonStyle(.primary))
            .accessibilityIdentifier("cleanup-restore")
        } else {
            replayButton(L10n.text("Practice Again"))
        }
    }

    private func replayButton(_ title: String) -> some View {
        Button(action: model.prepare) {
            Label(title, systemImage: "arrow.clockwise")
        }
        .buttonStyle(StorageButtonStyle(.primary))
        .accessibilityIdentifier("cleanup-recheck")
    }
}

private struct SampleCacheChoice: View {
    let cache: SampleCacheCandidate
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @StateObject private var interaction = SampleCacheInteraction()

    var body: some View {
        Toggle(isOn: $isOn) {
            SampleCacheLabel(cache: cache)
        }
        .toggleStyle(.checkbox)
        .tint(StorageTheme.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            interaction.hovered && isEnabled ? StorageTheme.accentWash : isOn ? StorageTheme.raised : .clear,
            in: RoundedRectangle(cornerRadius: 9)
        )
        .onHover { interaction.hovered = $0 }
        .animation(StorageMotion.quick(reduceMotion), value: interaction.hovered)
        .animation(StorageMotion.quick(reduceMotion), value: isOn)
        .accessibilityIdentifier("cleanup-sample-\(cache.id)")
    }
}

private final class SampleCacheInteraction: ObservableObject {
    @Published var hovered = false
}

private struct SampleCacheLabel: View {
    let cache: SampleCacheCandidate

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: cache.id == .previewImages ? "photo" : "square.grid.2x2")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(StorageTheme.accent)
                .frame(width: 30, height: 30)
                .background(StorageTheme.accentWash, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            Text(cache.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(StorageTheme.ink)
            Spacer(minLength: 8)
            Text(storageSize(cache.allocatedBytes))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(StorageTheme.muted)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
