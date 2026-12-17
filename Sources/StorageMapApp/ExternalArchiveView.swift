import AppKit
import StorageCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ExternalArchiveView: View {
    private static let maximumTransferFiles = 32

    enum Source {
        case files([URL])
        case geminiGroup(GeminiArchiveGroup)

        var fileURLs: [URL] {
            switch self {
            case let .files(urls): urls
            case let .geminiGroup(group): group.fileURLs
            }
        }
    }

    private enum Mode: Hashable {
        case archive, restore, transfer
    }

    private enum Pick {
        case archivedFiles, archiveFolder, existingArchive, restoreFolder
        case transferSource, transferDestination, transferBackup

        var types: [UTType] {
            switch self {
            case .archivedFiles: [.data]
            case .transferSource: [.zip] + [UTType(filenameExtension: "tar")].compactMap { $0 }
            case .existingArchive: [.folder, UTType(filenameExtension: "asmarchive", conformingTo: .data) ?? .data]
            case .archiveFolder, .restoreFolder, .transferDestination, .transferBackup: [.folder]
            }
        }

        var allowsMultipleSelection: Bool { self == .archivedFiles || self == .transferSource }
    }

    private enum TransferActivity {
        case backup, hold, restore, release

        var title: String {
            switch self {
            case .backup: L10n.text("Checking and Copying")
            case .hold: L10n.text("Moving Files to Recovery")
            case .restore: L10n.text("Restoring Original")
            case .release: L10n.text("Verifying Backup and Freeing Space")
            }
        }

        var allowsCancellation: Bool { self == .backup || self == .hold }
    }

    private enum TransferConfirmation: Identifiable {
        case hold(ArchiveTransferPlan)
        case release(ArchiveTransferRecovery, URL)

        var id: String {
            switch self {
            case .hold: "hold"
            case .release: "release"
            }
        }
    }

    @State private var archiveSource: Source
    @State private var archiveDestination: URL?
    @State private var restoring: ArchiveReceipt?
    @State private var restoreDestination: URL?
    @State private var mode = Mode.archive
    @State private var pick = Pick.archivedFiles
    @State private var showingPicker = false
    @State private var result: URL?
    @State private var errorMessage: String?
    @State private var operation: Task<Void, Never>?
    @State private var service = ExternalArchive()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("externalArchiveLastReleasedBackup") private var lastReleasedBackupBookmark = Data()

    @State private var transferSources: [URL]
    @State private var transferDestination: URL?
    @State private var transferPlan: ArchiveTransferPlan?
    @State private var transferRecoveries: [ArchiveTransferRecovery] = []
    @State private var transferBackup: URL?
    @State private var transferBackupAvailable = false
    @State private var transferRecoveryChecked = false
    @State private var transferRecoveryError: String?
    @State private var inspectableRecovery: URL?
    @State private var transferActivity: TransferActivity?
    @State private var transferConfirmation: TransferConfirmation?
    @State private var transferResult: String?
    @State private var transferOffersSaveCopy = false
    @State private var interruptedBackup: ArchiveReceipt?
    @State private var lastReleasedBackup: URL?

    init(source: Source? = nil) {
        let initial = source ?? .files([])
        _archiveSource = State(initialValue: initial)
        var transferInputs: [URL] = []
        if case let .files(urls) = initial {
            transferInputs = urls.filter { $0.isFileURL && ["zip", "tar"].contains($0.pathExtension.lowercased()) }
        }
        _transferSources = State(initialValue: transferInputs)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.text("External Drive Archive"))
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Picker(L10n.text("Archive Actions"), selection: $mode) {
                    Text(L10n.text("Archive Files")).tag(Mode.archive)
                    Text(L10n.text("Restore Copy")).tag(Mode.restore)
                    Text(L10n.text("Transfer Export")).tag(Mode.transfer)
                        .accessibilityIdentifier("archive-mode-transfer")
                }
                .pickerStyle(.segmented)
                .disabled(operation != nil)
                .accessibilityIdentifier("archive-mode")
                .onChange(of: mode) { selected in
                    result = nil
                    errorMessage = nil
                    transferOffersSaveCopy = false
                    transferConfirmation = nil
                    if selected == .transfer { transferRecoveryChecked = false }
                }

                if mode != .transfer, !transferRecoveries.isEmpty {
                    Button(transferRecoveryTitle) { mode = .transfer }
                        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                        .disabled(operation != nil)
                        .accessibilityIdentifier("archive-transfer-show-pending")
                }

                switch mode {
                case .archive: archivePanel
                case .restore: restorePanel
                case .transfer: transferPanel
                }

                if hasLastReleasedBackup, mode != .restore || restoring == nil {
                    lastBackupPanel
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StorageTheme.warning)
                        .accessibilityIdentifier("archive-error")
                    if mode == .transfer, transferOffersSaveCopy {
                        Button(L10n.text("Save Copy Instead")) { reviewTransferAsArchiveCopy() }
                            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                            .disabled(operation != nil)
                            .accessibilityIdentifier("archive-transfer-save-copy-instead")
                    }
                    if mode == .transfer, transferRecoveryChecked, inspectableRecovery != nil {
                        showRecoveryButton
                    }
                }
                if let result {
                    resultPanel(result)
                }
                if operation != nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(transferActivity?.title ?? L10n.text("Checking and Copying"))
                            .foregroundStyle(StorageTheme.muted)
                        if transferActivity?.allowsCancellation ?? true {
                            Button(L10n.text("Cancel")) { operation?.cancel() }
                                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                        }
                    }
                    .accessibilityIdentifier("archive-progress")
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("external-archive")
        .task(id: mode) {
            if mode == .transfer || !transferRecoveryChecked {
                await refreshTransferRecovery()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshBackupAvailability() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            refreshBackupAvailability()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            refreshBackupAvailability()
        }
        .alert(item: $transferConfirmation, content: transferAlert)
        .fileImporter(
            isPresented: $showingPicker,
            allowedContentTypes: pick.types,
            allowsMultipleSelection: pick.allowsMultipleSelection
        ) { imported in
            switch imported {
            case let .success(urls): select(urls)
            case let .failure(error):
                if (error as NSError).code != NSUserCancelledError {
                    errorMessage = L10n.text("The file picker could not be opened.")
                    transferOffersSaveCopy = false
                }
            }
        }
        .onDisappear {
            if transferActivity?.allowsCancellation ?? true { operation?.cancel() }
        }
    }

    private var archivePanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L10n.text("Save verified copies on an external drive. Your original files stay in place."))
                .font(.subheadline)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            switch archiveSource {
            case let .files(urls):
                selection(
                    L10n.text("Choose Files"), url: urls.count == 1 ? urls.first : nil,
                    pick: .archivedFiles, identifier: "archive-choose-file"
                )
                if urls.count > 1 { fileList(urls.map(\.lastPathComponent)) }
            case let .geminiGroup(group):
                geminiGroupPreview(group)
                selection(L10n.text("Choose Files"), url: nil, pick: .archivedFiles, identifier: "archive-choose-file")
            }
            selection(L10n.text("Choose External Folder"), url: archiveDestination, pick: .archiveFolder, identifier: "archive-choose-drive")
            Button(L10n.text("Save Archive")) { createArchive() }
                .buttonStyle(StorageButtonStyle(.primary, compact: true))
                .disabled(archiveSource.fileURLs.isEmpty || archiveDestination == nil || operation != nil)
                .accessibilityIdentifier("archive-save")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
    }

    private func geminiGroupPreview(_ group: GeminiArchiveGroup) -> some View {
        let paths = group.fileURLs.enumerated().map { index, url in
            index == 0 ? url.lastPathComponent : "\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)"
        }
        return VStack(alignment: .leading, spacing: 8) {
            Label(L10n.text("Gemini Session Backup"), systemImage: "doc.on.doc")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Parent session · %@", group.parentID.uuidString.lowercased()))
                .font(.caption)
                .textSelection(.enabled)
            Text(L10n.text("Subagent files · %lld", Int64(paths.dropFirst().count)))
            Text(L10n.text("Estimated copy size · %@", storageSize(group.estimatedBytes)))
            Text(L10n.text("The archive contains the complete contents of these session files."))
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            groupFileList(paths)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("archive-gemini-group-preview")
    }

    private var restorePanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L10n.text("Restore a verified copy into a folder you choose. Existing files are kept."))
                .font(.subheadline)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            selection(L10n.text("Choose Archive"), url: restoring?.url, pick: .existingArchive, identifier: "archive-choose-archive")
            if let restoring {
                if restoring.groupedChildFolder != nil || restoring.fileNames.count > 1 {
                    Label(storageSize(restoring.bytes), systemImage: "doc.on.doc")
                    if restoring.groupedChildFolder != nil {
                        groupFileList(restoring.relativePaths)
                            .accessibilityIdentifier("archive-gemini-group-restore-preview")
                    } else {
                        fileList(restoring.fileNames)
                    }
                    Text(L10n.text("A batch is restored into a new folder at the selected location."))
                        .font(.subheadline)
                        .foregroundStyle(StorageTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("\(restoring.fileName) · \(storageSize(restoring.bytes))", systemImage: "doc")
                        .font(.callout)
                        .foregroundStyle(StorageTheme.ink)
                }
            }
            selection(L10n.text("Choose Restore Folder"), url: restoreDestination, pick: .restoreFolder, identifier: "archive-choose-restore")
            Button(L10n.text("Restore Copy")) { restoreCopy() }
                .buttonStyle(StorageButtonStyle(.primary, compact: true))
                .disabled(restoring == nil || restoreDestination == nil || operation != nil)
                .accessibilityIdentifier("archive-restore")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
    }

    private var transferPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let transferResult {
                Label(transferResult, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(StorageTheme.success)
                    .accessibilityIdentifier("archive-transfer-result")
            }
            if let interruptedBackup {
                interruptedTransferPanel(interruptedBackup)
            }
            if !transferRecoveryChecked {
                if let transferRecoveryError {
                    Label(transferRecoveryError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StorageTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.text("Check Recovery Again")) {
                        perform { await refreshTransferRecovery() }
                    }
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .disabled(operation != nil)
                    .accessibilityIdentifier("archive-transfer-recheck")
                    if inspectableRecovery != nil {
                        showRecoveryButton
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(L10n.text("Checking Recovery"))
                            .foregroundStyle(StorageTheme.muted)
                    }
                }
            } else if !transferRecoveries.isEmpty {
                transferRecoveryPanel
            } else if let transferPlan {
                transferPlanPanel(transferPlan)
            } else {
                Text(L10n.text("Choose up to %lld ZIP or uncompressed TAR (ustar) exports from Desktop, Downloads, Documents, or Documents/AI Storage Map Exports.", Int64(Self.maximumTransferFiles)))
                    .font(.subheadline)
                    .foregroundStyle(transferSources.count > Self.maximumTransferFiles ? StorageTheme.warning : StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                selection(L10n.text("Choose ZIP or TAR Exports"), url: transferSources.count == 1 ? transferSources.first : nil,
                          pick: .transferSource, identifier: "archive-transfer-choose-file")
                if transferSources.count > 1 {
                    fileList(transferSources.map(\.lastPathComponent))
                }
                selection(L10n.text("Choose External Folder"), url: transferDestination, pick: .transferDestination, identifier: "archive-transfer-choose-drive")
                Button(L10n.text("Verify and Save Backup")) { prepareTransfer() }
                    .buttonStyle(StorageButtonStyle(.primary, compact: true))
                    .disabled(transferSources.isEmpty || transferSources.count > Self.maximumTransferFiles ||
                              transferDestination == nil || operation != nil)
                    .accessibilityIdentifier("archive-transfer-backup")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .storagePanel()
        .accessibilityIdentifier("archive-transfer")
    }

    private func transferPlanPanel(_ plan: ArchiveTransferPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.text("Archive Verified and Saved"), systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(StorageTheme.success)
            Text(L10n.text("Backup Location"))
                .font(.subheadline)
            Text(plan.receipt.url.path)
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("archive-transfer-backup-location")
            if plan.originalURLs.count == 1 {
                transferFile(plan.originalURL, size: plan.receipt.bytes)
            } else {
                fileList(plan.receipt.fileNames)
            }
            Text(L10n.text("Estimated space freed: %@", storageSize(plan.allocatedBytes)))
                .accessibilityIdentifier("archive-transfer-estimate")
            Text(plan.originalURLs.count == 1
                 ? L10n.text("The original is still in place. Move it to Recovery if you want to review freeing space.")
                 : L10n.text("The originals are still in place. After moving them to Recovery, you can choose what to do with each file."))
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { transferPlanButtons(plan) }
                VStack(alignment: .leading, spacing: 10) { transferPlanButtons(plan) }
            }
            .disabled(operation != nil)
        }
        .font(.callout)
        .accessibilityIdentifier("archive-transfer-preview")
    }

    @ViewBuilder
    private func transferPlanButtons(_ plan: ArchiveTransferPlan) -> some View {
        Button(L10n.text("Move to Recovery…")) { transferConfirmation = .hold(plan) }
            .buttonStyle(StorageButtonStyle(.primary, compact: true))
            .accessibilityIdentifier("archive-transfer-stage")
        Button(L10n.text("Back to Selection")) {
            transferPlan = nil
            errorMessage = nil
        }
        .buttonStyle(StorageButtonStyle(.quiet, compact: true))
        .accessibilityIdentifier("archive-transfer-back")
    }

    private var transferRecoveryTitle: String {
        transferRecoveries.count == 1 ? L10n.text("Original in Recovery") : L10n.text("Originals in Recovery")
    }

    private var recoveryAllocatedBytes: Int64 {
        transferRecoveries.reduce(0) { sum, recovery in
            let (total, overflow) = sum.addingReportingOverflow(recovery.allocatedBytes)
            return overflow ? .max : total
        }
    }

    private var selectedTransferBackup: URL? {
        transferBackup ?? transferRecoveries.first?.archiveURL
    }

    private var transferRecoveryPanel: some View {
        let backup = selectedTransferBackup
        return VStack(alignment: .leading, spacing: 12) {
            Label(transferRecoveryTitle, systemImage: "clock.arrow.circlepath")
                .font(.headline)
                .foregroundStyle(StorageTheme.ink)
            Text(L10n.text("Estimated disk usage: %@", storageSize(recoveryAllocatedBytes)))
                .accessibilityIdentifier("archive-transfer-pending-size")
            if let backup, transferRecoveries.contains(where: \.canRelease) {
                Text(transferBackupAvailable
                     ? L10n.text("Connect the external drive before freeing space. If the backup moved, choose the same archive again.")
                     : L10n.text("External backup unavailable. Reconnect the drive or choose the same archive again."))
                    .foregroundStyle(transferBackupAvailable ? StorageTheme.muted : StorageTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("archive-transfer-backup-status")
                selection(L10n.text("Choose Backup Again"), url: backup, pick: .transferBackup, identifier: "archive-transfer-reconnect")
            }
            ForEach(transferRecoveries) { recovery in
                transferRecoveryRow(recovery, backup: backup ?? recovery.archiveURL)
            }
        }
        .font(.callout)
        .accessibilityIdentifier("archive-transfer-recovery")
    }

    private func transferRecoveryRow(_ recovery: ArchiveTransferRecovery, backup: URL) -> some View {
        let multiple = transferRecoveries.count > 1
        return VStack(alignment: .leading, spacing: 8) {
            if multiple { Divider() }
            transferFile(recovery.originalURL, size: multiple ? recovery.allocatedBytes : recovery.bytes)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { transferRecoveryButtons(recovery, backup: backup) }
                VStack(alignment: .leading, spacing: 10) { transferRecoveryButtons(recovery, backup: backup) }
            }
            .disabled(operation != nil)
            if !recovery.canRestore && !recovery.canRelease {
                Text(L10n.text("The saved original needs review. Open its location in Finder."))
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.text("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([recovery.stagedURL])
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier(transferItemIdentifier("archive-transfer-show-held", recovery: recovery))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("archive-transfer-item-\(recovery.id.uuidString)")
    }

    @ViewBuilder
    private func transferRecoveryButtons(_ recovery: ArchiveTransferRecovery, backup: URL) -> some View {
        if recovery.canRestore {
            Button(L10n.text("Restore Original")) { restoreTransfer(recovery) }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityHint(recovery.originalURL.lastPathComponent)
                .accessibilityIdentifier(transferItemIdentifier("archive-transfer-restore", recovery: recovery))
        }
        if recovery.canRelease {
            Button(L10n.text("Review Freeing Space…")) {
                refreshBackupAvailability()
                guard transferBackupAvailable else { return }
                transferConfirmation = .release(recovery, backup)
            }
                .buttonStyle(StorageButtonStyle(.primary, compact: true))
                .disabled(!transferBackupAvailable)
                .accessibilityHint(recovery.originalURL.lastPathComponent)
                .accessibilityIdentifier(transferItemIdentifier("archive-transfer-release", recovery: recovery))
        }
    }

    private func transferItemIdentifier(_ prefix: String, recovery: ArchiveTransferRecovery) -> String {
        transferRecoveries.count == 1 ? prefix : prefix + "-" + recovery.id.uuidString
    }

    private func interruptedTransferPanel(_ receipt: ArchiveReceipt) -> some View {
        let held = transferRecoveries.filter { $0.archiveURL == receipt.url }.count
        let archive = held > 0 ? transferBackup ?? receipt.url : receipt.url
        return VStack(alignment: .leading, spacing: 6) {
            if transferRecoveryChecked {
                Label(L10n.text("Transfer stopped. Recovery holds %1$lld of %2$lld originals.", Int64(held), Int64(receipt.fileNames.count)),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(StorageTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                transferFile(archive, size: receipt.bytes)
                Button(L10n.text("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([archive])
                }
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            }
        }
        .font(.callout)
        .accessibilityIdentifier("archive-transfer-interrupted")
    }

    private func transferFile(_ url: URL, size: Int64) -> some View {
        Label(L10n.text("%1$@ · %2$@", url.lastPathComponent, storageSize(size)), systemImage: "doc.zipper")
            .lineLimit(1)
            .truncationMode(.middle)
            .help(url.path)
    }

    private var hasLastReleasedBackup: Bool {
        lastReleasedBackup != nil || !lastReleasedBackupBookmark.isEmpty
    }

    private var lastBackupPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let backup = lastReleasedBackup {
                Text(backup.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(StorageTheme.muted)
                    .help(backup.path)
            }
            HStack(spacing: 10) {
                Button(L10n.text("Restore Last Backup")) { openLastBackupForRestore() }
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("archive-transfer-restore-last-backup")
                Button(L10n.text("Forget Backup Shortcut")) {
                    lastReleasedBackup = nil
                    lastReleasedBackupBookmark = Data()
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .accessibilityIdentifier("archive-transfer-forget-last-backup")
            }
            .disabled(operation != nil)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
    }

    private func openLastBackupForRestore() {
        mode = .restore
        restoreDestination = nil
        restoring = nil
        if let backup = resolvedLastBackup(), backupIsReachable(backup, requireExternalDirectory: false) {
            previewArchiveForRestore(backup)
        } else {
            pick = .existingArchive
            showingPicker = true
        }
    }

    private func resolvedLastBackup() -> URL? {
        guard !lastReleasedBackupBookmark.isEmpty else { return lastReleasedBackup }
        let options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        var stale = false
        return (try? URL(resolvingBookmarkData: lastReleasedBackupBookmark, options: options.union(.withSecurityScope),
                         relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: lastReleasedBackupBookmark, options: options,
                         relativeTo: nil, bookmarkDataIsStale: &stale))
            ?? lastReleasedBackup
    }

    private func rememberLastReleasedBackup(_ backup: URL) {
        lastReleasedBackup = backup
        lastReleasedBackupBookmark = (try? backup.bookmarkData(options: [.withSecurityScope]))
            ?? (try? backup.bookmarkData())
            ?? Data()
    }

    private func selection(_ title: String, url: URL?, pick: Pick, identifier: String) -> some View {
        HStack(spacing: 10) {
            Button(title) {
                self.pick = pick
                showingPicker = true
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .disabled(operation != nil)
            .accessibilityIdentifier(identifier)
            if let url {
                Text(url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(StorageTheme.muted)
                    .help(url.path)
            }
        }
    }

    private func resultPanel(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Label(resultTitle, systemImage: "checkmark.circle.fill")
                .foregroundStyle(StorageTheme.success)
            Spacer()
            Button(L10n.text("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
        }
        .padding(12)
        .storagePanel()
        .accessibilityIdentifier("archive-result")
    }

    private var resultTitle: String {
        if mode == .archive { return L10n.text("Archive Verified and Saved") }
        return restoring?.groupedChildFolder != nil || (restoring?.fileNames.count ?? 0) > 1
            ? L10n.text("Files Restored") : L10n.text("File Restored")
    }

    private func fileList(_ names: [String]) -> some View {
        DisclosureGroup(L10n.text("Files: %lld", Int64(names.count))) {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(.callout)
            .foregroundStyle(StorageTheme.muted)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func groupFileList(_ paths: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Files: %lld", Int64(paths.count)))
                .font(.callout.weight(.medium))
            ForEach(paths, id: \.self) { path in
                Text(verbatim: path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(StorageTheme.muted)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func select(_ urls: [URL]) {
        guard let url = urls.first else { return }
        errorMessage = nil
        result = nil
        transferOffersSaveCopy = false
        switch pick {
        case .archivedFiles: archiveSource = .files(urls)
        case .archiveFolder: archiveDestination = url
        case .restoreFolder: restoreDestination = url
        case .transferSource:
            transferSources = urls
            transferResult = nil
            interruptedBackup = nil
        case .transferDestination:
            transferDestination = url
            transferResult = nil
        case .transferBackup:
            transferBackup = url
            refreshBackupAvailability()
        case .existingArchive:
            previewArchiveForRestore(url)
        }
    }

    private func previewArchiveForRestore(_ url: URL) {
        restoring = nil
        perform {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            restoring = try await service.preview(url)
        }
    }

    private func createArchive() {
        let source = archiveSource
        let selected = source.fileURLs
        guard !selected.isEmpty, let archiveDestination else { return }
        perform {
            let fileAccess = selected.filter { $0.startAccessingSecurityScopedResource() }
            let folderAccess = archiveDestination.startAccessingSecurityScopedResource()
            defer {
                for file in fileAccess { file.stopAccessingSecurityScopedResource() }
                if folderAccess { archiveDestination.stopAccessingSecurityScopedResource() }
            }
            switch source {
            case .files:
                result = try await service.create(from: selected, in: archiveDestination).url
            case let .geminiGroup(group):
                result = try await service.create(from: group, in: archiveDestination).url
            }
        }
    }

    private func restoreCopy() {
        guard let restoring, let restoreDestination else { return }
        perform {
            let archiveAccess = restoring.url.startAccessingSecurityScopedResource()
            let folderAccess = restoreDestination.startAccessingSecurityScopedResource()
            defer {
                if archiveAccess { restoring.url.stopAccessingSecurityScopedResource() }
                if folderAccess { restoreDestination.stopAccessingSecurityScopedResource() }
            }
            result = try await service.restore(restoring.url, into: restoreDestination)
        }
    }

    private func refreshTransferRecovery() async {
        transferRecoveryChecked = false
        transferRecoveryError = nil
        inspectableRecovery = nil
        do {
            let recoveries = try await service.pendingTransfers()
            try Task.checkCancellation()
            showTransferRecoveries(recoveries)
            transferRecoveryChecked = true
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            transferRecoveryError = (error as? LocalizedError)?.errorDescription
                ?? L10n.text("Recovery Check Needed")
            await refreshInspectableRecovery()
        }
    }

    private func refreshInspectableRecovery() async {
        let folder = try? await service.recoveryFolderForInspection()
        guard !Task.isCancelled else { return }
        inspectableRecovery = folder
    }

    private var showRecoveryButton: some View {
        Button(L10n.text("Show in Finder")) { showRecoveryInFinder() }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .disabled(operation != nil)
            .accessibilityIdentifier("archive-transfer-show-recovery-folder")
    }

    private func showRecoveryInFinder() {
        perform {
            guard let folder = try await service.recoveryFolderForInspection() else {
                await refreshTransferRecovery()
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private func showTransferRecoveries(_ recoveries: [ArchiveTransferRecovery]) {
        if transferRecoveries.first?.archiveURL != recoveries.first?.archiveURL {
            transferBackup = nil
        }
        transferRecoveries = recoveries
        if !recoveries.isEmpty { transferPlan = nil }
        refreshBackupAvailability()
    }

    private func refreshBackupAvailability() {
        transferBackupAvailable = selectedTransferBackup.map { backupIsReachable($0) } ?? false
        if !transferBackupAvailable, case .release = transferConfirmation {
            transferConfirmation = nil
        }
    }

    private func backupIsReachable(_ url: URL, requireExternalDirectory: Bool = true) -> Bool {
        guard url.isFileURL, url.pathExtension == "asmarchive" else { return false }
        let folders = [url, transferDestination].compactMap { $0 }
        let accessed = folders.filter { $0.startAccessingSecurityScopedResource() }
        defer { for accessedURL in accessed { accessedURL.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        var currentURL = url
        currentURL.removeAllCachedResourceValues()
        if requireExternalDirectory {
            guard isDirectory.boolValue else { return false }
            let values = try? currentURL.resourceValues(forKeys: [.volumeIsInternalKey])
            return values?.volumeIsInternal == false
        }
        let values = try? currentURL.resourceValues(forKeys: [.isRegularFileKey])
        return isDirectory.boolValue || values?.isRegularFile == true
    }

    private func prepareTransfer() {
        let selected = transferSources
        guard transferRecoveryChecked, transferRecoveries.isEmpty, !selected.isEmpty,
              selected.count <= Self.maximumTransferFiles, let transferDestination else { return }
        transferResult = nil
        interruptedBackup = nil
        perform(.backup) {
            transferPlan = try await withTransferAccess(selected + [transferDestination]) {
                try await service.createTransferArchive(from: selected, in: transferDestination)
            }
        }
    }

    private func reviewTransferAsArchiveCopy() {
        guard operation == nil, transferOffersSaveCopy else { return }
        archiveSource = .files(transferSources)
        archiveDestination = transferDestination
        mode = .archive
    }

    private func stageTransfer(_ plan: ArchiveTransferPlan) {
        guard transferRecoveryChecked, transferRecoveries.isEmpty, let transferDestination else { return }
        perform(.hold) {
            transferPlan = nil
            do {
                let recoveries = try await withTransferAccess(plan.originalURLs + [transferDestination]) {
                    try await service.confirmBatchTransfer(plan)
                }
                showTransferRecoveries(recoveries)
            } catch {
                interruptedBackup = plan.receipt
                throw error
            }
        }
    }

    private func restoreTransfer(_ recovery: ArchiveTransferRecovery) {
        guard transferRecoveryChecked, transferRecoveries.contains(where: { $0.id == recovery.id && $0.canRestore }) else { return }
        let original = transferSources.first { $0 == recovery.originalURL } ?? recovery.originalURL
        perform(.restore) {
            transferResult = nil
            try await withTransferAccess([original]) { try await service.restoreTransfer(recovery) }
            showTransferRecoveries(transferRecoveries.filter { $0.id != recovery.id })
            transferResult = L10n.text("Restored %@.", recovery.originalURL.lastPathComponent)
        }
    }

    private func releaseTransfer(_ recovery: ArchiveTransferRecovery, backup: URL) {
        guard transferRecoveryChecked, transferRecoveries.contains(where: { $0.id == recovery.id && $0.canRelease }) else { return }
        refreshBackupAvailability()
        guard transferBackupAvailable, backup == selectedTransferBackup else { return }
        let folders = [backup, transferDestination].compactMap { $0 }
        perform(.release) {
            transferResult = nil
            let bytes = try await withTransferAccess(folders) {
                let released = try await service.releaseTransferredOriginal(recovery, archive: backup)
                rememberLastReleasedBackup(backup)
                return released
            }
            showTransferRecoveries(transferRecoveries.filter { $0.id != recovery.id })
            transferSources.removeAll { $0 == recovery.originalURL }
            transferResult = L10n.text("Removed %1$@. Estimated space freed: %2$@", recovery.originalURL.lastPathComponent, storageSize(bytes))
        }
    }

    private func withTransferAccess<Value>(_ urls: [URL], _ operation: () async throws -> Value) async rethrows -> Value {
        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in accessed { url.stopAccessingSecurityScopedResource() } }
        return try await operation()
    }

    private func transferAlert(_ confirmation: TransferConfirmation) -> Alert {
        switch confirmation {
        case let .hold(plan):
            let single = plan.originalURLs.count == 1
            return Alert(
                title: Text(single ? L10n.text("Move Original to Recovery?") : L10n.text("Move Exports to Recovery?")),
                message: Text(single
                              ? L10n.text("%@ moves to Recovery on this Mac. It still uses the same disk space and you can restore it.", plan.originalURL.lastPathComponent)
                              : L10n.text("%1$lld originals will move to Recovery and still use %2$@ on this Mac. You can restore them one at a time.", Int64(plan.originalURLs.count), storageSize(plan.allocatedBytes))),
                primaryButton: .default(Text(L10n.text("Move to Recovery"))) { stageTransfer(plan) },
                secondaryButton: .cancel(Text(L10n.text("Cancel")))
            )
        case let .release(recovery, backup):
            return Alert(
                title: Text(L10n.text("Permanently Remove Original?")),
                message: Text(L10n.text("After the external backup is verified again, %1$@ will be removed from this Mac. Only the external copy will remain. Estimated space freed: %2$@", recovery.originalURL.lastPathComponent, storageSize(recovery.allocatedBytes))),
                primaryButton: .destructive(Text(L10n.text("Permanently Remove Original"))) { releaseTransfer(recovery, backup: backup) },
                secondaryButton: .cancel(Text(L10n.text("Cancel")))
            )
        }
    }

    private func perform(_ activity: TransferActivity? = nil, _ operation: @escaping @MainActor () async throws -> Void) {
        guard self.operation == nil else { return }
        result = nil
        errorMessage = nil
        transferOffersSaveCopy = false
        transferActivity = activity
        self.operation = Task {
            defer {
                self.operation = nil
                transferActivity = nil
            }
            var recheckRecovery = activity != nil && activity != .backup
            var inspectAfterFailure = false
            do {
                try await operation()
            } catch is CancellationError {
                // An interrupted move can have staged earlier items. Recovery is checked after this task stops.
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? L10n.text("Archive action did not finish.")
                transferOffersSaveCopy = activity == .backup && ExternalArchive.isTransferSaveCopyOnlyError(error)
                recheckRecovery = activity != nil
                inspectAfterFailure = recheckRecovery && ExternalArchive.isRecoveryInspectionError(error)
            }
            if recheckRecovery {
                await Task {
                    await refreshTransferRecovery()
                    if inspectAfterFailure, transferRecoveryChecked { await refreshInspectableRecovery() }
                }.value
            }
        }
    }
}
