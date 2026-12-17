import AppKit
import StorageCore
import SwiftUI

@MainActor
struct ReportPrivacyView: View {
    let report: ScanReport?
    var isScanning = false
    let onScan: () -> Void

    @StateObject private var model = ReportPrivacyModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.text("Reports"))
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                exportCard
                if let feedback = model.feedback {
                    Label(feedback.text, systemImage: feedback.tone == .success ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(feedback.tone.foreground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(feedback.tone.fill, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityIdentifier("report-privacy-feedback")
                }
                historyCard
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("report-privacy-workspace")
        .onAppear(perform: model.reload)
        .alert(item: $model.pendingRemoval, content: removalAlert)
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.text("Export Report"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Reports include measured storage. Standard reports also show app names and versions."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(L10n.text("Hide app names and versions"), isOn: $model.anonymize)
                .font(.callout.weight(.medium))
                .accessibilityIdentifier("report-privacy-anonymize")
            if let report, !report.apps.isEmpty {
                Button(L10n.text("Save Report")) { model.save(report) }
                    .buttonStyle(StorageButtonStyle(.primary))
                    .disabled(isScanning)
                    .accessibilityIdentifier("report-privacy-save")
            } else {
                Button(L10n.text("Start Scan"), action: onScan)
                    .buttonStyle(StorageButtonStyle(.primary))
                    .disabled(isScanning)
                    .accessibilityIdentifier("report-privacy-scan")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel(emphasized: true)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    historyTitle.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    openFolderButton.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    historyTitle
                    openFolderButton
                }
            }

            if model.records.isEmpty {
                Text(L10n.text("Reports created with this version appear here."))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(model.records, content: row)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityIdentifier("report-privacy-list")
    }

    private var historyTitle: some View {
        Text(L10n.text("Saved Reports"))
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var openFolderButton: some View {
        if model.folderExists {
            Button(L10n.text("Open Reports Folder"), action: model.openFolder)
                .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                .accessibilityIdentifier("report-privacy-open-folder")
        }
    }

    private func row(_ record: ReportStore.ManagedReport) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                details(record).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                HStack(spacing: 6) { rowActions(record) }
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 9) {
                details(record)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { rowActions(record) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 6) { rowActions(record) }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StorageTheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private func details(_ record: ReportStore.ManagedReport) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(record.mode == .anonymized ? L10n.text("Anonymized Storage Report") : L10n.text("Storage Report"))
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(record.createdAt, format: .dateTime.year().month().day().hour().minute().second())
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
        }
        .help(record.name)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func rowActions(_ record: ReportStore.ManagedReport) -> some View {
        Button(L10n.text("Show in Finder")) { model.reveal(record) }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("report-privacy-reveal")
        Button(L10n.text("Move to Trash…")) { model.pendingRemoval = record }
            .buttonStyle(StorageButtonStyle(.secondary, compact: true))
            .accessibilityIdentifier("report-privacy-trash")
    }

    private func removalAlert(_ record: ReportStore.ManagedReport) -> Alert {
        Alert(
            title: Text(L10n.text("Move This Report to Trash?")),
            message: Text(record.name + "\n\n" + L10n.text("You can recover the report from Trash.")),
            primaryButton: .destructive(Text(L10n.text("Move to Trash"))) { model.trash(record) },
            secondaryButton: .cancel(Text(L10n.text("Cancel")))
        )
    }
}

@MainActor
private final class ReportPrivacyModel: ObservableObject {
    struct Feedback {
        let text: String
        let tone: StorageTone
    }

    @Published var anonymize = false
    @Published var pendingRemoval: ReportStore.ManagedReport?
    @Published private(set) var records: [ReportStore.ManagedReport] = []
    @Published private(set) var folderExists = false
    @Published private(set) var feedback: Feedback?

    func reload() {
        do {
            folderExists = try ReportExport.store.folderURL() != nil
            records = try ReportExport.store.reports()
        } catch {
            records = []
            showError(error)
        }
    }

    func save(_ report: ScanReport) {
        do {
            _ = try ReportExport.save(report, mode: anonymize ? .anonymized : .standard)
            feedback = Feedback(text: L10n.text("Report saved"), tone: .success)
            reload()
        } catch {
            showError(error)
        }
    }

    func reveal(_ record: ReportStore.ManagedReport) {
        do {
            let url = try ReportExport.store.reportURL(record)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            showError(error)
            reload()
        }
    }

    func openFolder() {
        do {
            guard let url = try ReportExport.store.folderURL() else {
                reload()
                return
            }
            NSWorkspace.shared.open(url)
        } catch {
            showError(error)
        }
    }

    func trash(_ record: ReportStore.ManagedReport) {
        do {
            try ReportExport.store.moveToTrash(record)
            feedback = Feedback(text: L10n.text("Report moved to Trash"), tone: .success)
        } catch {
            showError(error)
        }
        reload()
    }

    private func showError(_ error: Error) {
        feedback = Feedback(
            text: (error as? LocalizedError)?.errorDescription ?? L10n.text("Report not saved"),
            tone: .warning
        )
    }
}
