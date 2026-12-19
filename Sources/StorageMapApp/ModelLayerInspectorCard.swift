import AppKit
import StorageCore
import SwiftUI

struct ModelLayerInspectorCard: View {
    let appID: String
    let isDemoMode: Bool

    @State private var report: ModelLayerAuditReport?
    @State private var isLoading = false
    @State private var copiedCommandID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header

            if isLoading, report == nil {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(StorageTheme.accent)
                        .accessibilityHidden(true)
                    Text(L10n.text("Inspecting model layers…"))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
                .padding(.vertical, 4)
            } else if let report {
                if appID == "ollama" {
                    ollamaContent(report.ollama)
                } else if appID == "huggingface-cache" {
                    huggingFaceContent(report.huggingFace)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-model-layer-inspector")
        .task(id: "\(appID)-\(isDemoMode)") {
            await loadAudit()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 9) {
            StorageGlyph(symbol: "square.stack.3d.up", tint: StorageTheme.appTint(appID), size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text("Model Layer Audit (Read-Only)"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(StorageTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.text("Inspects manifests, refs, and blobs without reading weights, tokens, or private keys."))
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
    }

    @ViewBuilder
    private func ollamaContent(_ ollama: OllamaLayerAudit) -> some View {
        if !ollama.present {
            emptyState
        } else {
            HStack(spacing: 10) {
                metricCell(
                    title: L10n.text("Manifests"),
                    primary: "\(ollama.manifestCount)",
                    secondary: ollama.manifestV2Count > 0 ? "v2: \(ollama.manifestV2Count)" : "\(ollama.totalBlobCount) blobs",
                    tint: StorageTheme.ink
                )
                metricCell(
                    title: L10n.text("Shared Layers"),
                    primary: storageSize(ollama.sharedAllocatedBytes),
                    secondary: "\(ollama.sharedBlobCount) blobs",
                    tint: StorageTheme.accent
                )
                metricCell(
                    title: L10n.text("Orphaned Blobs"),
                    primary: storageSize(ollama.orphanedAllocatedBytes),
                    secondary: "\(ollama.orphanedBlobCount) blobs",
                    tint: ollama.orphanedBlobCount > 0 ? StorageTheme.warning : StorageTheme.muted
                )
                metricCell(
                    title: L10n.text("Partial Downloads"),
                    primary: storageSize(ollama.partialAllocatedBytes),
                    secondary: "\(ollama.partialBlobCount) blobs",
                    tint: ollama.partialBlobCount > 0 ? StorageTheme.warning : StorageTheme.muted
                )
            }

            if !ollama.topOrphanedBlobs.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(ollama.topOrphanedBlobs.prefix(5).enumerated()), id: \.offset) { _, blob in
                            HStack(spacing: 8) {
                                Text(verbatim: blob.digest)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(StorageTheme.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(storageSize(blob.allocatedBytes))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(StorageTheme.warning)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(L10n.text("Top Orphaned Blobs (%lld)", Int64(ollama.orphanedBlobCount)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.warning)
                }
                .tint(StorageTheme.warning)
            }

            guidanceSection(ollama.officialGuidanceCommands)
        }
    }

    @ViewBuilder
    private func huggingFaceContent(_ hf: HuggingFaceLayerAudit) -> some View {
        if !hf.present {
            emptyState
        } else {
            let issueBytes = hf.orphanedAllocatedBytes + hf.incompleteAllocatedBytes
            let issueCount = hf.orphanedBlobCount + hf.incompleteBlobCount

            HStack(spacing: 10) {
                metricCell(
                    title: L10n.text("Repositories"),
                    primary: "\(hf.repoCount)",
                    secondary: "\(hf.referencedSnapshotCount) active refs",
                    tint: StorageTheme.ink
                )
                metricCell(
                    title: L10n.text("Shared Blobs"),
                    primary: storageSize(hf.sharedAllocatedBytes),
                    secondary: "\(hf.sharedBlobCount) blobs",
                    tint: StorageTheme.accent
                )
                metricCell(
                    title: L10n.text("Detached Snapshots"),
                    primary: storageSize(hf.detachedOnlyAllocatedBytes),
                    secondary: "\(hf.detachedSnapshotCount) snapshots",
                    tint: hf.detachedSnapshotCount > 0 ? StorageTheme.warning : StorageTheme.muted
                )
                metricCell(
                    title: L10n.text("Orphaned / Incomplete"),
                    primary: storageSize(issueBytes),
                    secondary: "\(issueCount) blobs",
                    tint: issueCount > 0 ? StorageTheme.warning : StorageTheme.muted
                )
            }

            let notableRepos = hf.repos.filter {
                $0.detachedSnapshots > 0 || $0.orphanedBlobCount > 0 || $0.incompleteBlobCount > 0
            }
            if !notableRepos.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(notableRepos.prefix(5).enumerated()), id: \.offset) { _, repo in
                            HStack(spacing: 8) {
                                Text(verbatim: repo.repoID)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(StorageTheme.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                let reclaimable = repo.detachedOnlyAllocatedBytes + repo.orphanedAllocatedBytes + repo.incompleteAllocatedBytes
                                Text(storageSize(reclaimable))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(StorageTheme.warning)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(L10n.text("Repositories with Findings (%lld)", Int64(notableRepos.count)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StorageTheme.warning)
                }
                .tint(StorageTheme.warning)
            }

            guidanceSection(hf.officialGuidanceCommands)
        }
    }

    private var emptyState: some View {
        Text(L10n.text("No local model store found at default path."))
            .font(.caption)
            .foregroundStyle(StorageTheme.muted)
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

    private func guidanceSection(_ commands: [ModelLayerGuidanceCommand]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("Official CLI Guidance"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StorageTheme.muted)
            ForEach(commands) { item in
                HStack(spacing: 8) {
                    Text(verbatim: item.command)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(StorageTheme.ink)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button {
                        copyCommand(item)
                    } label: {
                        Label(
                            copiedCommandID == item.id ? L10n.text("Copied") : L10n.text("Copy"),
                            systemImage: copiedCommandID == item.id ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                    .accessibilityIdentifier("model-layer-copy-\(item.id)")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(StorageTheme.raised.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func copyCommand(_ item: ModelLayerGuidanceCommand) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.command, forType: .string)
        copiedCommandID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedCommandID == item.id {
                copiedCommandID = nil
            }
        }
    }

    private func loadAudit() async {
        if isDemoMode {
            report = ModelLayerAuditReport.demo()
            isLoading = false
            return
        }
        isLoading = true
        let fetched = await Task.detached(priority: .userInitiated) {
            ModelLayerAuditor().audit()
        }.value
        report = fetched
        isLoading = false
    }
}
