import StorageCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ProjectStorageView: View {
    @StateObject private var model = ProjectStorageModel()
    @State private var choosing = false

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
            if model.report != nil && !model.isScanning && !model.isScanningSessions {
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

    private var worker: Task<ProjectStorageReport, Never>?
    private var scanID: UUID?
    private var selectedDirectory: URL?
    private var sessionWorker: Task<[SessionResult], Never>?
    private var sessionScanID: UUID?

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
    }
}
