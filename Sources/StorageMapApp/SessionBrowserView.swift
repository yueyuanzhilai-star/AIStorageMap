import AppKit
import StorageCore
import SwiftUI

@MainActor
struct SessionBrowserView: View {
    var onSelectForArchive: ((URL) -> Void)? = nil
    var onSelectGeminiArchiveGroup: ((GeminiArchiveGroup) -> Void)? = nil
    @StateObject private var model = SessionBrowserModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if model.scanning {
                    progress
                } else if let report = model.report {
                    if report.isPartial {
                        notice(partialMessage(report), symbol: "exclamationmark.triangle")
                    }
                    results(report)
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-browser")
        .onAppear(perform: model.startIfNeeded)
        .onDisappear(perform: model.cancel)
        .sheet(item: $model.review, content: reviewSheet)
        .alert(item: $model.groupConsent, content: groupConsentAlert)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    refresh.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 9) {
                    title
                    refresh
                }
            }
            Text(L10n.text("Only file information is shown. Conversation content stays unopened."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: some View {
        Text(L10n.text("Sessions"))
            .font(.system(size: 28, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var refresh: some View {
        Button(action: model.start) {
            Label(L10n.text("Scan Again"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        .disabled(model.scanning)
        .accessibilityIdentifier("session-index-refresh")
    }

    private var progress: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(L10n.text("Checking Session Files"))
                .font(.callout.weight(.medium))
            Spacer()
            Button(L10n.text("Cancel Scan"), action: model.cancel)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("session-index-cancel")
        }
        .padding(13)
        .storagePanel()
    }

    private func results(_ report: SessionIndexReport) -> some View {
        let matching = model.matchedRecords(in: report.records)
        return VStack(alignment: .leading, spacing: 12) {
            filters(showArchiveFilter: report.records.contains(where: \.isArchived))

            if matching.isEmpty {
                notice(report.records.isEmpty
                    ? L10n.text("No supported session files found.")
                    : L10n.text("No sessions match these filters."), symbol: "text.magnifyingglass")
            } else {
                Text(L10n.text("Matching sessions · %lld", Int64(matching.count)))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(StorageTheme.muted)
                    .accessibilityIdentifier("sessions-match-count")
                LazyVStack(spacing: 7) {
                    ForEach(matching.prefix(model.visibleLimit), content: row)
                }
                if matching.count > model.visibleLimit {
                    Button(L10n.text("Show More Sessions"), action: model.showMore)
                        .buttonStyle(StorageButtonStyle(.secondary))
                }
            }
        }
    }

    private func filters(showArchiveFilter: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { filterPickers }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { filterPickers }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { organizingPickers(showArchiveFilter: showArchiveFilter) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { organizingPickers(showArchiveFilter: showArchiveFilter) }
            }
            TextField(L10n.text("Filter by project or session ID"), text: $model.sessionQuery)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("sessions-project-filter")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
    }

    @ViewBuilder
    private var filterPickers: some View {
        Picker(L10n.text("App"), selection: $model.source) {
            Text(L10n.text("All Apps")).tag(nil as SessionIndexSource?)
            ForEach(SessionIndexSource.allCases) { source in
                Text(source.title).tag(Optional(source))
            }
        }
        .accessibilityIdentifier("sessions-app-filter")
        Picker(L10n.text("Last Modified"), selection: $model.dateRange) {
            ForEach(SessionBrowserModel.DateRange.allCases) { range in
                Text(range.title).tag(range)
            }
        }
        .accessibilityIdentifier("sessions-date-filter")
        Picker(L10n.text("Disk Usage"), selection: $model.sizeRange) {
            ForEach(SessionBrowserModel.SizeRange.allCases) { range in
                Text(range.title).tag(range)
            }
        }
        .accessibilityIdentifier("sessions-size-filter")
    }

    @ViewBuilder
    private func organizingPickers(showArchiveFilter: Bool) -> some View {
        Picker(L10n.text("Sort By"), selection: $model.order) {
            Text(L10n.text("Newest First")).tag(SessionBrowserModel.Order.newest)
            Text(L10n.text("Largest First")).tag(SessionBrowserModel.Order.largest)
        }
        .accessibilityIdentifier("sessions-order")
        if showArchiveFilter {
            Picker(L10n.text("Session Status"), selection: $model.status) {
                Text(L10n.text("All Sessions")).tag(SessionBrowserModel.Status.all)
                Text(L10n.text("Unarchived Sessions")).tag(SessionBrowserModel.Status.unarchived)
                Text(L10n.text("Archived Sessions")).tag(SessionBrowserModel.Status.archived)
            }
            .accessibilityIdentifier("sessions-archive-filter")
        }
    }

    private func row(_ record: SessionIndexRecord) -> some View {
        let selected = record.id == model.selectedID
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                model.select(record)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.parentSessionID == nil
                            ? L10n.text("Session %@", record.shortID)
                            : L10n.text("Subagent session %@", record.shortID))
                            .font(.callout.weight(.semibold))
                        Text(projectCaption(record))
                            .font(.caption)
                            .foregroundStyle(StorageTheme.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if record.codexIDConflict != nil {
                            Label(L10n.text("Duplicate Codex Session ID"), systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(StorageTheme.warning)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("session-index-id-conflict")
                        }
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(storageSize(record.allocatedBytes))
                            .font(.callout.weight(.semibold).monospacedDigit())
                        Text(record.lastModified, format: .dateTime.year().month().day())
                            .font(.caption)
                            .foregroundStyle(StorageTheme.muted)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: selected ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.muted)
                        .accessibilityHidden(true)
                }
                .padding(11)
                .contentShape(Rectangle())
            }
            .buttonStyle(StorageRowStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("session-index-record")

            if selected {
                VStack(alignment: .leading, spacing: 9) {
                    if let project = record.projectFolder {
                        detailLabel(L10n.text("Project folder · %@", project))
                    }
                    detailLabel(L10n.text("File size: %@", storageSize(record.logicalBytes)))
                    if let parent = record.parentSessionID {
                        detailLabel(L10n.text("Parent session · %@", parent.uuidString.lowercased()))
                    }
                    if record.isArchived {
                        detailLabel(L10n.text("Archived by Codex"))
                    }
                    if let conflict = record.codexIDConflict {
                        detailLabel(L10n.text("This scan found the same ID in %1$lld unarchived and %2$lld archived Codex files.",
                                              Int64(conflict.activeCandidates), Int64(conflict.archivedCandidates)))
                        detailLabel(L10n.text("Use Finder or save a copy to review this specific file."))
                        Text(verbatim: record.id)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("session-index-conflict-path")
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { rowActions(record) }
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 7) { rowActions(record) }
                    }
                    .disabled(model.preparingGroup)
                    if model.preparingGroup { groupPreparationProgress }
                    if let message = model.message {
                        detailLabel(message)
                    }
                }
                .padding(11)
            }
        }
        .storagePanel()
    }

    private func projectCaption(_ record: SessionIndexRecord) -> String {
        if let project = record.projectFolder { return "\(record.source.title) · \(project)" }
        if record.isArchived { return "\(record.source.title) · \(L10n.text("Archived Session"))" }
        return record.source.title
    }

    @ViewBuilder
    private func rowActions(_ record: SessionIndexRecord) -> some View {
        if record.codexIDConflict == nil {
            Button(record.source == .claudeCode && record.parentSessionID != nil
                   ? L10n.text("Review Parent Session…") : L10n.text("Review in Original Tool…")) {
                model.prepareReview(for: record)
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("session-index-native-review")
        }

        Button(L10n.text("Show in Finder")) {
            model.use(record) { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        .accessibilityIdentifier("session-index-reveal")

        if let onSelectForArchive {
            Button(L10n.text("Copy Session to Archive…")) {
                model.use(record, action: onSelectForArchive)
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("session-index-export")
        }
        if onSelectGeminiArchiveGroup != nil, record.canPrepareGeminiArchiveGroup {
            Button(L10n.text("Copy Session and Subagents…")) {
                model.requestArchiveGroupConsent(for: record)
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("session-index-export-gemini-group")
        }
    }

    private var groupPreparationProgress: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            detailLabel(L10n.text("Checking Session Files"))
            Button(L10n.text("Cancel"), action: model.cancelArchiveGroup)
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .accessibilityIdentifier("session-index-cancel-gemini-group")
        }
        .accessibilityIdentifier("session-index-checking-gemini-group")
    }

    private func groupConsentAlert(_ record: SessionIndexRecord) -> Alert {
        Alert(
            title: Text(L10n.text("Check Gemini Session Files?")),
            message: Text(L10n.text("The app reads the first record of the selected session and potentially related files. These records may contain conversation text. Only identity fields are used to match the files.")),
            primaryButton: .default(Text(L10n.text("Check Files"))) {
                guard let onSelectGeminiArchiveGroup else { return }
                model.prepareArchiveGroup(for: record, action: onSelectGeminiArchiveGroup)
            },
            secondaryButton: .cancel(Text(L10n.text("Cancel")))
        )
    }

    private func reviewSheet(_ selection: SessionBrowserModel.ReviewSelection) -> some View {
        let record = selection.record
        let sessionID = record.displaySessionID
        return VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Session Review"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(record.source.title)
                .font(.callout.weight(.semibold))
            Text(verbatim: sessionID)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            if let parentID = selection.parentID {
                Text(L10n.text("Parent session · %@", parentID))
                    .font(.caption)
                    .textSelection(.enabled)
            }
            if let project = record.projectFolder {
                detailLabel(L10n.text("Project folder · %@", project))
            }
            Text(record.lastModified, format: .dateTime.year().month().day().hour().minute())
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
            detailLabel(reviewInstructions(selection))
            if let command = selection.command {
                Text(verbatim: command)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StorageTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                if !selection.cliDetected {
                    detailLabel(L10n.text("Command not found in the usual locations. Use a terminal configured for %@.", record.source.title))
                }
            }
            if let message = model.message { detailLabel(message) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { reviewActions(selection) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 7) { reviewActions(selection) }
            }
        }
        .padding(22)
        .frame(width: 490, alignment: .leading)
        .foregroundStyle(StorageTheme.ink)
        .background(StorageTheme.canvas)
        .accessibilityIdentifier("session-index-review-sheet")
    }

    private func reviewInstructions(_ selection: SessionBrowserModel.ReviewSelection) -> String {
        switch selection.review {
        case .terminal:
            selection.parentID == nil
                ? L10n.text("In a terminal, run this command from the original project.")
                : L10n.text("Run this command from the original project to resume the parent session in Claude Code.")
        case .geminiBrowser:
            selection.parentID == nil
                ? L10n.text("In Gemini CLI, run this command from the original project. Match the ID and date in the Session Browser.")
                : L10n.text("Run this command from the original project and look for the parent session in Gemini CLI.")
        case .codexArchive:
            L10n.text("In Codex, open the archived chats list and match the session ID.")
        }
    }

    @ViewBuilder
    private func reviewActions(_ selection: SessionBrowserModel.ReviewSelection) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: selection.review == .codexArchive ? "com.openai.codex" : "com.apple.Terminal"
        ) {
            Button(selection.review == .codexArchive ? L10n.text("Open Codex") : L10n.text("Open Terminal")) {
                model.useReview(selection) {
                    if !NSWorkspace.shared.open(url) { model.showOpenError(url.deletingPathExtension().lastPathComponent) }
                }
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        }
        if let command = selection.command {
            Button(L10n.text("Copy Command")) {
                model.useReview(selection) {
                    model.copyToClipboard(command, success: L10n.text("Command Copied"))
                }
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        }
        Button(selection.parentID == nil ? L10n.text("Copy Session ID") : L10n.text("Copy Parent Session ID")) {
            let identifier = selection.parentID ?? selection.record.displaySessionID
            model.copy(identifier, success: L10n.text("Session ID Copied"), for: selection.record)
        }
        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        Button(L10n.text("Done")) { model.review = nil }
            .buttonStyle(StorageButtonStyle(.primary, compact: true))
            .keyboardShortcut(.cancelAction)
    }

    private func detailLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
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

    private func partialMessage(_ report: SessionIndexReport) -> String {
        if report.cancelled { return L10n.text("Session scan cancelled. Showing results found so far.") }
        if report.reachedLimit { return L10n.text("Session scan reached its limit. The list is incomplete.") }
        return L10n.text("Some session folders could not be read completely.")
    }
}

@MainActor
private final class SessionBrowserModel: ObservableObject {
    enum Order { case newest, largest }
    enum Status { case all, unarchived, archived }

    private struct GroupPreparation {
        let id: UUID
        let worker: Task<GeminiArchiveGroup, Error>
    }

    struct ReviewSelection: Identifiable {
        let record: SessionIndexRecord
        let review: SessionReview
        let cliDetected: Bool

        var id: String { record.id }
        var parentID: String? { record.parentSessionID?.uuidString.lowercased() }

        var command: String? {
            switch review {
            case let .terminal(command): command
            case .geminiBrowser: "/resume"
            case .codexArchive: nil
            }
        }
    }

    enum DateRange: Int, CaseIterable, Identifiable {
        case all = 0
        case week = 7
        case month = 30
        case quarter = 90

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .all: L10n.text("Any Date")
            case .week, .month, .quarter: L10n.text("Last %lld days", Int64(rawValue))
            }
        }

        func cutoff() -> Date? {
            guard self != .all else { return nil }
            let calendar = Calendar.current
            return calendar.date(byAdding: .day, value: 1 - rawValue, to: calendar.startOfDay(for: .now))
        }
    }

    enum SizeRange: Int64, CaseIterable, Identifiable {
        case any = 0
        case medium = 1_000_000
        case large = 10_000_000
        case veryLarge = 100_000_000

        var id: Int64 { rawValue }

        var title: String {
            self == .any ? L10n.text("Any Size") : L10n.text("At Least %@", storageSize(rawValue))
        }
    }

    @Published private(set) var report: SessionIndexReport?
    @Published private(set) var scanning = false
    @Published private(set) var selectedID: String?
    @Published private(set) var message: String?
    @Published private(set) var visibleLimit = 200
    @Published var review: ReviewSelection?
    @Published var groupConsent: SessionIndexRecord?
    @Published private var groupPreparation: GroupPreparation?
    @Published var source: SessionIndexSource? { didSet { resetDisplay() } }
    @Published var dateRange = DateRange.all { didSet { resetDisplay() } }
    @Published var sizeRange = SizeRange.any { didSet { resetDisplay() } }
    @Published var sessionQuery = "" { didSet { resetDisplay() } }
    @Published var order = Order.newest { didSet { resetDisplay() } }
    @Published var status = Status.all { didSet { resetDisplay() } }

    private var task: Task<SessionIndexReport, Never>?
    private var recordsBySize: [SessionIndexRecord] = []

    var preparingGroup: Bool { groupPreparation != nil }

    func startIfNeeded() {
        if report == nil { start() }
    }

    func start() {
        guard task == nil else { return }
        resetDisplay()
        scanning = true
        let worker = Task.detached(priority: .userInitiated) {
            SessionIndex().scan { Task.isCancelled }
        }
        task = worker
        Task { [weak self] in
            let result = await worker.value
            guard let self else { return }
            recordsBySize = result.records.sorted { $0.allocatedBytes > $1.allocatedBytes }
            if !result.records.contains(where: \.isArchived) { status = .all }
            report = result
            scanning = false
            task = nil
        }
    }

    func cancel() {
        task?.cancel()
        cancelArchiveGroup()
    }

    func matchedRecords(in records: [SessionIndexRecord]) -> [SessionIndexRecord] {
        let query = sessionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let cutoff = dateRange.cutoff()
        let ordered = order == .newest ? records : recordsBySize
        return ordered.filter { record in
            (source == nil || record.source == source) && record.allocatedBytes >= sizeRange.rawValue
                && (cutoff.map { record.lastModified >= $0 } ?? true)
                && (status == .all || record.isArchived == (status == .archived))
                && (query.isEmpty || record.displaySessionID.localizedCaseInsensitiveContains(query)
                    || record.parentSessionID?.uuidString.localizedCaseInsensitiveContains(query) == true
                    || record.projectFolder?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    func select(_ record: SessionIndexRecord) {
        cancelArchiveGroup()
        message = nil
        selectedID = selectedID == record.id ? nil : record.id
    }

    func use(_ record: SessionIndexRecord, action: (URL) -> Void) {
        message = nil
        do {
            try action(record.validatedURL())
        } catch {
            showChangedMessage()
        }
    }

    func requestArchiveGroupConsent(for record: SessionIndexRecord) {
        guard record.canPrepareGeminiArchiveGroup, selectedID == record.id, !scanning, !preparingGroup else { return }
        message = nil
        groupConsent = record
    }

    func prepareArchiveGroup(for record: SessionIndexRecord, action: @escaping (GeminiArchiveGroup) -> Void) {
        guard record.canPrepareGeminiArchiveGroup, selectedID == record.id, !scanning, !preparingGroup else { return }
        groupConsent = nil
        let id = UUID()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let group = try record.prepareGeminiArchiveGroup()
            try Task.checkCancellation()
            return group
        }
        groupPreparation = GroupPreparation(id: id, worker: worker)
        Task { [weak self] in
            let result = await worker.result
            guard let self, groupPreparation?.id == id else { return }
            groupPreparation = nil
            switch result {
            case let .success(group): action(group)
            case let .failure(error) where !(error is CancellationError): showReviewError(error)
            case .failure: break
            }
        }
    }

    func cancelArchiveGroup() {
        groupConsent = nil
        groupPreparation?.worker.cancel()
        groupPreparation = nil
    }

    func prepareReview(for record: SessionIndexRecord) {
        message = nil
        do {
            let result = try record.validatedReview()
            review = ReviewSelection(record: record, review: result, cliDetected: result != .codexArchive && record.source.hasLocalCLI)
        } catch {
            showReviewError(error)
        }
    }

    func useReview(_ selection: ReviewSelection, action: () -> Void) {
        message = nil
        do {
            guard try selection.record.validatedReview() == selection.review else {
                showChangedMessage()
                return
            }
            action()
        } catch {
            showReviewError(error)
        }
    }

    func copy(_ value: String, success: String, for record: SessionIndexRecord) {
        use(record) { _ in
            copyToClipboard(value, success: success)
        }
    }

    func copyToClipboard(_ value: String, success: String) {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        message = clipboard.setString(value, forType: .string) ? success : L10n.text("Could not copy to the clipboard.")
    }

    func showOpenError(_ name: String) {
        message = L10n.text("Could not open %@.", name)
    }

    private func showChangedMessage() {
        message = L10n.text("This session file changed. Scan again to find its current location.")
    }

    private func showReviewError(_ error: Error) {
        if let reason = (error as? LocalizedError)?.errorDescription {
            message = reason
        } else {
            showChangedMessage()
        }
    }

    func showMore() { visibleLimit += 200 }

    private func resetDisplay() {
        cancelArchiveGroup()
        visibleLimit = 200
        selectedID = nil
        message = nil
    }
}
