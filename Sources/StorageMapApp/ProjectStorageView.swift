import AppKit
import StorageCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ProjectStorageView: View {
    @StateObject private var model = ProjectStorageModel()
    @State private var choosing = false
    @State private var copiedWorktreeCommandID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading
                if model.isScanning {
                    scanProgress
                } else if let report = model.report {
                    result(report)
                } else {
                    emptyState
                }
                if model.selectionFailed {
                    Label(L10n.text("The folder could not be opened."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StorageTheme.warning)
                }
            }
            .padding(24)
            .frame(maxWidth: 850, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("project-storage")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) {
            model.handleSelection($0)
        }
        .onDisappear { model.leave() }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("Project Storage"))
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.text("See which folders use space in a project you choose."))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if model.report != nil && !model.isScanning && !model.isScanningSessions && !model.isScanningWorktrees {
                chooseButton
            }
        }
    }

    private var chooseButton: some View {
        Button {
            choosing = true
        } label: {
            Label(L10n.text("Choose Project Folder"), systemImage: "folder.badge.plus")
        }
        .buttonStyle(StorageButtonStyle(.primary, compact: true))
        .accessibilityIdentifier("choose-project-folder")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.text("No project selected"), systemImage: "folder")
                .font(.headline)
            Text(L10n.text("Scanning is read-only. Your project paths are kept out of saved reports."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            chooseButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
    }

    private var scanProgress: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let progress = model.progress, progress.total > 0 {
                    ProgressView(value: Double(progress.completed), total: Double(progress.total))
                        .accessibilityLabel(L10n.text("Scanning Project Folder"))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L10n.text("Scanning Project Folder"))
                }
                Text(model.stopping ? L10n.text("Stopping Scan") : L10n.text("Scanning Project Folder"))
            }
            Button(L10n.text("Cancel Scan"), action: model.cancel)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .disabled(model.stopping)
                .accessibilityIdentifier("cancel-project-scan")
        }
        .padding(16)
        .storagePanel()
    }

    private func result(_ report: ProjectStorageReport) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            summary(report)
            if !report.items.isEmpty {
                breakdown(report.items)
            }
            if report.status != .notScanned {
                sessionStorage
                linkedWorktreeStorage
            }
        }
        .accessibilityIdentifier("project-storage-result")
    }

    private var sessionStorage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Project Session Storage"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Check Codex session metadata and the Gemini CLI project registry. Only session files outside this folder are counted."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if model.isScanningSessions {
                HStack(spacing: 12) {
                    if let progress = model.sessionProgress, progress.total > 0 {
                        ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    if model.stoppingSessions {
                        Text(L10n.text("Stopping Scan"))
                    } else if let source = model.sessionSource {
                        Text(L10n.text("Checking %@ Sessions", source.title))
                    }
                }
                Button(L10n.text("Cancel Scan"), action: model.cancelSessionScan)
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .disabled(model.stoppingSessions)
                    .accessibilityIdentifier("cancel-project-session-scan")
            } else {
                ForEach(model.sessionReports) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.id.title)
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        sessionResult(entry.report)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("project-session-result-\(entry.id.rawValue)")
                }
                Button(L10n.text("Check Session Storage"), action: model.startSessionScan)
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("start-project-session-scan")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
        .accessibilityIdentifier("project-session-storage")
    }

    private var linkedWorktreeStorage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(L10n.text("Project Linked Git Worktrees"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                Text(L10n.text("0 B freed · Read-only"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StorageTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StorageTheme.accentWash, in: Capsule())
            }
            Text(L10n.text("Check linked git worktrees attached to this repository (including external Codex, Claude Code, Cursor, Conductor, and Windsurf worktrees)."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if model.isScanningWorktrees {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("Auditing AI agent git worktrees…"))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                }
            } else if let wtReport = model.worktreeReport {
                if wtReport.items.isEmpty && wtReport.danglingMetadataCount == 0 {
                    Text(L10n.text("No linked git worktrees found for this repository."))
                        .font(.callout)
                        .foregroundStyle(StorageTheme.muted)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(L10n.text("%lld worktrees", Int64(wtReport.totalWorktreeCount)))
                            .font(.callout.weight(.semibold))
                        if wtReport.totalHeavyArtifactAllocatedBytes > 0 {
                            Text(L10n.text("%@ build/deps", storageSize(wtReport.totalHeavyArtifactAllocatedBytes)))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StorageTheme.warning)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(StorageTheme.warning.opacity(0.13), in: Capsule())
                        }
                        Spacer(minLength: 0)
                        Text(storageSize(wtReport.totalAllocatedBytes))
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }

                    if wtReport.protectedCount > 0 {
                        Label(
                            L10n.text("%lld worktrees protected (in use, uncommitted, local .env, unpushed, or locked) — omitted from cleanup commands.", Int64(wtReport.protectedCount)),
                            systemImage: "lock.shield.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(StorageTheme.accent)
                    }

                    if wtReport.danglingMetadataCount > 0 {
                        Label(
                            L10n.text("%lld deleted worktree records can be cleaned with git worktree prune.", Int64(wtReport.danglingMetadataCount)),
                            systemImage: "tray.full"
                        )
                        .font(.caption)
                        .foregroundStyle(StorageTheme.warning)
                    }

                    if !wtReport.items.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(wtReport.items.enumerated()), id: \.element.id) { index, item in
                                projectWorktreeRow(item, index: index)
                                if index < wtReport.items.count - 1 {
                                    Divider().overlay(StorageTheme.border)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                Button(L10n.text("Check Linked Worktrees"), action: model.startWorktreeScan)
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("start-project-worktree-scan")
            } else {
                Button(L10n.text("Check Linked Worktrees"), action: model.startWorktreeScan)
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("start-project-worktree-scan")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
        .accessibilityIdentifier("project-linked-worktrees")
    }

    private func projectWorktreeRow(_ item: WorktreeAuditItem, index: Int) -> some View {
        let statusTint: Color = item.status == .active ? StorageTheme.success : StorageTheme.warning
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(worktreeStatusLabel(item.status))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(statusTint.opacity(0.14), in: Capsule())
                    if let shield = worktreeProtectionLabel(item) {
                        Label(shield, systemImage: "lock.shield.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(StorageTheme.accent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(StorageTheme.accentWash, in: Capsule())
                    }
                    Text(verbatim: item.tool.displayName)
                        .font(.caption.weight(.semibold))
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(StorageTheme.muted)
                    Text(verbatim: item.name)
                        .font(.caption)
                        .lineLimit(1)
                }
                Text(verbatim: item.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(StorageTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.branch != nil || item.heavyArtifactAllocatedBytes > 0 {
                    HStack(spacing: 6) {
                        if let branch = item.branch {
                            Text(verbatim: branch)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(StorageTheme.muted)
                                .lineLimit(1)
                        }
                        if item.heavyArtifactAllocatedBytes > 0 {
                            Text(L10n.text("%@ build/deps", storageSize(item.heavyArtifactAllocatedBytes)))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(StorageTheme.warning)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(storageSize(item.allocatedBytes))
                .font(.caption.monospacedDigit().weight(.semibold))
                .fixedSize()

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

            if let command = item.recommendedCommand {
                Button {
                    copyWorktreeCommand(command, id: item.id)
                } label: {
                    Label(
                        copiedWorktreeCommandID == item.id ? L10n.text("Copied") : L10n.text("Copy"),
                        systemImage: copiedWorktreeCommandID == item.id ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .help(command)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-worktree-item-\(index)")
    }

    private func worktreeStatusLabel(_ status: WorktreeStatus) -> String {
        switch status {
        case .orphaned: L10n.text("Orphaned")
        case .stale: L10n.text("Stale")
        case .active: L10n.text("Active")
        }
    }

    private func worktreeProtectionLabel(_ item: WorktreeAuditItem) -> String? {
        if item.isInUseByProcess { return L10n.text("In Use") }
        if item.workingTreeSafety == .uncommittedChanges { return L10n.text("Uncommitted") }
        if item.hasLocalSecrets { return L10n.text("Local .env") }
        if item.isLocked { return L10n.text("Locked") }
        if item.isRecentlyActiveOrphan { return L10n.text("Recent Orphan") }
        switch item.pushSafety {
        case .unpushed: return L10n.text("Unpushed")
        case .detachedHead: return L10n.text("Detached HEAD")
        case .pushed, .unknown: return nil
        }
    }

    private func copyWorktreeCommand(_ command: String, id: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)
        copiedWorktreeCommandID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedWorktreeCommandID == id {
                copiedWorktreeCommandID = nil
            }
        }
    }

    @ViewBuilder
    private func sessionResult(_ report: ProjectSessionStorageReport) -> some View {
        if report.status != .notScanned {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(L10n.text("Matching files outside the project: %lld", Int64(report.matchedFiles)))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(storageSize(report.allocatedBytes))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityIdentifier("project-session-result")
        }
        if report.cancelled {
            coverageNote(L10n.text("Scan Cancelled"), symbol: "stop.circle", tone: StorageTheme.warning)
        } else if report.status == .notScanned {
            coverageNote(L10n.text("This source could not be checked."), symbol: "exclamationmark.triangle", tone: StorageTheme.warning)
        }
        if report.status == .partial {
            coverageNote(L10n.text("Some locations were skipped. Totals reflect scanned locations only."), symbol: "circle.lefthalf.filled", tone: StorageTheme.warning)
        }
    }

    private func summary(_ report: ProjectStorageReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Label {
                    Text(verbatim: safeName(report.folderName))
                        .font(.headline)
                        .lineLimit(2)
                } icon: {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(StorageTheme.accent)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(L10n.text("Estimated Disk Usage"))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                    Text(report.status == .notScanned ? L10n.text("Not Scanned") : storageSize(report.allocatedBytes))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .accessibilityIdentifier("project-total")
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            if report.cancelled {
                coverageNote(L10n.text("Scan Cancelled"), symbol: "stop.circle", tone: StorageTheme.warning)
            } else if report.status == .notScanned {
                coverageNote(L10n.text("The selected folder could not be scanned."), symbol: "exclamationmark.triangle", tone: StorageTheme.warning)
            }
            if report.status == .partial {
                coverageNote(L10n.text("Some locations were skipped. Totals reflect scanned locations only."), symbol: "circle.lefthalf.filled", tone: StorageTheme.warning)
            }
            if report.skippedSymbolicLinkCount > 0 {
                coverageNote(L10n.text("Symbolic links skipped: %lld", Int64(report.skippedSymbolicLinkCount)), symbol: "link", tone: StorageTheme.muted)
            }
            if report.status != .notScanned {
                Text(L10n.text("Shared files are counted once."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
            }
        }
        .padding(16)
        .storagePanel(emphasized: true)
    }

    private func coverageNote(_ text: String, symbol: String, tone: Color) -> some View {
        Label(text, systemImage: symbol)
            .foregroundStyle(tone)
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func breakdown(_ items: [ProjectStorageItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Project Breakdown"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    itemRow(item)
                    if item.id != items.last?.id {
                        Divider().overlay(StorageTheme.border)
                    }
                }
            }
            .padding(.horizontal, 12)
            .storagePanel()
        }
    }

    private func itemRow(_ item: ProjectStorageItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol(for: item.kind))
                .foregroundStyle(StorageTheme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.name.map(safeName) ?? label(for: item.kind))
                    .lineLimit(2)
                    .font(.subheadline.weight(.medium))
                if item.kind == .git || item.kind == .dependencies || item.kind == .build {
                    Text(label(for: item.kind))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
            }
            Spacer(minLength: 8)
            Text(itemSize(item))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(item.status == .complete ? StorageTheme.ink : StorageTheme.warning)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("project-storage-item-\(item.id)")
    }

    private func itemSize(_ item: ProjectStorageItem) -> String {
        switch item.status {
        case .notScanned: L10n.text("Not Scanned")
        case .partial: L10n.text("%@ · Partial", storageSize(item.allocatedBytes))
        case .complete: storageSize(item.allocatedBytes)
        }
    }

    private func symbol(for kind: ProjectStorageItemKind) -> String {
        switch kind {
        case .git: "point.3.connected.trianglepath.dotted"
        case .dependencies: "shippingbox"
        case .build: "hammer"
        case .folder: "folder"
        case .topLevelFiles, .remainingItems: "doc.on.doc"
        }
    }

    private func label(for kind: ProjectStorageItemKind) -> String {
        switch kind {
        case .git: L10n.text("Git Data")
        case .dependencies: L10n.text("Dependencies")
        case .build: L10n.text("Build Output")
        case .folder: L10n.text("Project Folder")
        case .topLevelFiles: L10n.text("Top-Level Files")
        case .remainingItems: L10n.text("Top-Level Files and Other Folders")
        }
    }

    private func safeName(_ name: String) -> String {
        let printable = String(String.UnicodeScalarView(name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }))
        return printable.isEmpty ? L10n.text("Project Folder") : printable
    }
}

@MainActor
private final class ProjectStorageModel: ObservableObject {
    struct SessionResult: Identifiable, Sendable {
        let id: SessionIndexSource
        let report: ProjectSessionStorageReport
    }

    @Published private(set) var report: ProjectStorageReport?
    @Published private(set) var progress: ProjectStorageProgress?
    @Published private(set) var selectionFailed = false
    @Published private(set) var stopping = false
    @Published private(set) var isScanning = false
    @Published private(set) var sessionReports: [SessionResult] = []
    @Published private(set) var sessionSource: SessionIndexSource?
    @Published private(set) var sessionProgress: ProjectStorageProgress?
    @Published private(set) var stoppingSessions = false
    @Published private(set) var isScanningSessions = false
    @Published private(set) var worktreeReport: WorktreeAuditReport?
    @Published private(set) var isScanningWorktrees = false

    private var worker: Task<ProjectStorageReport, Never>?
    private var scanID: UUID?
    private var selectedDirectory: URL?
    private var sessionWorker: Task<[SessionResult], Never>?
    private var sessionScanID: UUID?
    private var worktreeWorker: Task<WorktreeAuditReport, Never>?
    private var worktreeScanID: UUID?

    func handleSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if let directory = urls.first { start(directory) }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled { selectionFailed = true }
        }
    }

    private func start(_ directory: URL) {
        leave()
        selectedDirectory = directory
        let id = UUID()
        scanID = id
        isScanning = true
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let holdsScope = directory.startAccessingSecurityScopedResource()
            defer { if holdsScope { directory.stopAccessingSecurityScopedResource() } }
            return ProjectStorageAnalyzer().analyze(directory: directory, isCancelled: { Task.isCancelled }) { progress in
                Task { @MainActor [weak self] in
                    guard let self, self.scanID == id, !self.stopping else { return }
                    self.progress = progress
                }
            }
        }
        worker = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.scanID == id else { return }
            self.worker = nil
            self.scanID = nil
            self.isScanning = false
            self.stopping = false
            self.report = result
        }
    }

    func cancel() {
        guard let worker, !stopping else { return }
        stopping = true
        worker.cancel()
    }

    func startSessionScan() {
        guard let directory = selectedDirectory, let report, report.status != .notScanned,
              !isScanning, !isScanningSessions else { return }
        let id = UUID()
        sessionScanID = id
        isScanningSessions = true
        sessionProgress = nil
        sessionReports = []
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let holdsScope = directory.startAccessingSecurityScopedResource()
            defer { if holdsScope { directory.stopAccessingSecurityScopedResource() } }
            var results: [SessionResult] = []
            for source in ProjectSessionStorageAnalyzer.supportedSources {
                guard !Task.isCancelled else { break }
                await self?.setSessionSource(source, id: id)
                let result = ProjectSessionStorageAnalyzer().analyze(
                    directory: directory, matching: report, source: source, isCancelled: { Task.isCancelled }
                ) { progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.sessionScanID == id, self.sessionSource == source, !self.stoppingSessions else { return }
                        self.sessionProgress = progress
                    }
                }
                results.append(SessionResult(id: source, report: result))
            }
            return results
        }
        sessionWorker = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.sessionScanID == id else { return }
            self.sessionWorker = nil
            self.sessionScanID = nil
            self.isScanningSessions = false
            self.stoppingSessions = false
            self.sessionSource = nil
            self.sessionReports = result
        }
    }

    func startWorktreeScan() {
        guard let directory = selectedDirectory, let report, report.status != .notScanned,
              !isScanning, !isScanningWorktrees else { return }
        let id = UUID()
        worktreeScanID = id
        isScanningWorktrees = true
        let task = Task.detached(priority: .userInitiated) {
            let holdsScope = directory.startAccessingSecurityScopedResource()
            defer { if holdsScope { directory.stopAccessingSecurityScopedResource() } }
            return WorktreeAuditor().auditRepository(at: directory)
        }
        worktreeWorker = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.worktreeScanID == id else { return }
            self.worktreeWorker = nil
            self.worktreeScanID = nil
            self.isScanningWorktrees = false
            self.worktreeReport = result
        }
    }

    private func setSessionSource(_ source: SessionIndexSource, id: UUID) {
        guard sessionScanID == id, !stoppingSessions else { return }
        sessionSource = source
        sessionProgress = nil
    }

    func cancelSessionScan() {
        guard let sessionWorker, !stoppingSessions else { return }
        stoppingSessions = true
        sessionWorker.cancel()
    }

    func leave() {
        worker?.cancel()
        worker = nil
        scanID = nil
        isScanning = false
        stopping = false
        selectionFailed = false
        progress = nil
        report = nil
        sessionWorker?.cancel()
        sessionWorker = nil
        sessionScanID = nil
        selectedDirectory = nil
        isScanningSessions = false
        stoppingSessions = false
        sessionProgress = nil
        sessionSource = nil
        sessionReports = []
        worktreeWorker?.cancel()
        worktreeWorker = nil
        worktreeScanID = nil
        isScanningWorktrees = false
        worktreeReport = nil
    }
}
