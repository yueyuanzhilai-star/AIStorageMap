import AppKit
import StorageCore
import SwiftUI

@MainActor
struct LocalModelsView: View {
    private let inventory = LocalModelInventory()
    @State private var removalService = OllamaLocalRemoval()
    @State private var catalogs: [LocalModelCatalog] = []
    @State private var checkTask: Task<Void, Never>?
    @State private var openingFailure: LocalModelProvider?
    @State private var removal: RemovalInstructions?
    @State private var removalPlan: OllamaRemovalPlan?
    @State private var removalError: OllamaRemovalError?
    @State private var removalPreviewAttempt = 0
    @State private var removalMessage: String?
    @State private var removing = false
    @State private var commandCopied = false

    private struct RemovalInstructions: Identifiable {
        let model: LocalModelEntry
        let command: String
        var id: String { model.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let removalMessage {
                    stateMessage(removalMessage, symbol: "checkmark.circle")
                        .accessibilityIdentifier("local-model-removal-result")
                }
                if checkTask != nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        Text(L10n.text("Checking Local Models"))
                    }
                    .accessibilityIdentifier("local-models-checking")
                } else if catalogs.contains(where: { !$0.models.isEmpty }) {
                    Text(L10n.text("Reported model sizes may share disk space."))
                        .font(.caption)
                        .foregroundStyle(StorageTheme.muted)
                }
                ForEach(LocalModelProvider.allCases) { provider in
                    catalogPanel(provider, catalog: checkTask == nil ? catalogs.first { $0.provider == provider } : nil)
                }
            }
            .padding(24)
            .frame(maxWidth: 830, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(StorageTheme.canvas)
        .foregroundStyle(StorageTheme.ink)
        .accessibilityIdentifier("local-models-workspace")
        .sheet(item: $removal, onDismiss: clearRemoval, content: removalSheet)
        .onDisappear {
            checkTask?.cancel()
            checkTask = nil
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.text("Local models"))
                .font(.system(size: 28, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Check the model services already running on this Mac."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: check) {
                Label(L10n.text("Check Local Models"), systemImage: "arrow.clockwise")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(StorageButtonStyle(.primary, compact: true))
            .disabled(checkTask != nil)
            .accessibilityIdentifier("local-models-check")
        }
    }

    private func catalogPanel(_ provider: LocalModelProvider, catalog: LocalModelCatalog?) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(provider.displayName, systemImage: "shippingbox")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            Text(provider == .ollama
                 ? L10n.text("Review an unloaded local model before removing its Ollama tag.")
                 : L10n.text("In LM Studio, open My Models and choose Delete from the model’s menu."))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if application(for: provider) != nil {
                Button(L10n.text("Open %@", provider.displayName)) { open(provider) }
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("local-models-open-\(provider.rawValue)")
            } else {
                Link(L10n.text("Model Management Help"), destination: helpURL(for: provider))
                    .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                    .accessibilityIdentifier("local-models-help-\(provider.rawValue)")
            }
            if openingFailure == provider {
                stateMessage(L10n.text("Could not open %@.", provider.displayName), symbol: "exclamationmark.circle")
            }

            if let catalog {
                switch catalog.status {
                case .available:
                    if catalog.models.isEmpty {
                        stateMessage(L10n.text("No installed models reported."), symbol: "tray")
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(catalog.models) { model in
                                Divider().overlay(StorageTheme.border)
                                modelRow(model, provider: provider)
                            }
                        }
                    }
                case .unavailable:
                    stateMessage(L10n.text("Local service unavailable."), symbol: "minus.circle")
                case .authorizationRequired:
                    stateMessage(L10n.text("LM Studio requires an API token to list models."), symbol: "lock")
                case .invalidResponse:
                    stateMessage(L10n.text("The local service returned an unreadable model list."), symbol: "exclamationmark.circle")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("local-models-\(provider.rawValue)")
    }

    private func stateMessage(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(StorageTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func modelRow(_ model: LocalModelEntry, provider: LocalModelProvider) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: model.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                Text(storageSize(model.size))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .fixedSize()
            }

            Text(modelDetails(model, provider: provider))
                .font(.caption)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if provider == .lmStudio, model.loadState == .loaded {
                lmStudioMemoryReview(model)
            }

            if let command = model.removalCommand {
                Button(L10n.text("Review Removal")) {
                    commandCopied = false
                    removalMessage = nil
                    removalPlan = nil
                    removalError = nil
                    removal = RemovalInstructions(model: model, command: command)
                }
                .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                .accessibilityIdentifier("local-model-removal-command")
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    private func lmStudioMemoryReview(_ model: LocalModelEntry) -> some View {
        DisclosureGroup(L10n.text("Loaded Instances")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.loadedLMStudioInstances) { instance in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: instance.id)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if let contextLength = instance.contextLength {
                            Text(L10n.text("Context length %@ tokens", contextLength.formatted()))
                                .font(.caption)
                                .foregroundStyle(StorageTheme.muted)
                        }
                    }
                }

                Text(L10n.text("Unload an instance to free memory and keep its downloaded files."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if application(for: .lmStudio) != nil {
                    Button(L10n.text("Open %@", LocalModelProvider.lmStudio.displayName)) { open(.lmStudio) }
                        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                } else {
                    Link(L10n.text("Unload Models Help"), destination: URL(string: "https://lmstudio.ai/docs/cli/local-models/load#unload-models")!)
                        .buttonStyle(StorageButtonStyle(.quiet, compact: true))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
        }
        .accessibilityIdentifier("lm-studio-loaded-instances")
    }

    private func removalSheet(_ instructions: RemovalInstructions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Remove Ollama Model"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: instructions.model.name)
                .font(.callout.weight(.semibold))
            Text(L10n.text("Reported size: %@", storageSize(removalPlan?.size ?? instructions.model.size)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(StorageTheme.muted)
            if let plan = removalPlan {
                reclaimPreview(plan)
                if let revision = plan.revision {
                    Text(L10n.text("Digest %@", revision))
                        .font(.caption.monospaced())
                        .foregroundStyle(StorageTheme.muted)
                }
                Text(L10n.text("Ollama will permanently remove this model tag."))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let removalError {
                stateMessage(
                    removalError.errorDescription ?? L10n.text("The local service returned an unreadable model list."),
                    symbol: "exclamationmark.circle"
                )
                .accessibilityIdentifier("local-model-removal-status")
                if removalError == .unverifiedService { commandFallback(instructions) }
            } else if removalPlan == nil {
                ProgressView(L10n.text("Checking Ollama Model"))
                    .controlSize(.small)
                    .accessibilityIdentifier("local-model-removal-checking")
            }
            HStack(spacing: 10) {
                if removing {
                    ProgressView(L10n.text("Removing Ollama Model"))
                        .controlSize(.small)
                }
                Spacer()
                Button(L10n.text("Cancel")) { removal = nil }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                    .disabled(removing)
                if let plan = removalPlan {
                    Button(L10n.text("Remove Model"), role: .destructive) { confirmRemoval(plan) }
                        .buttonStyle(StorageButtonStyle(.secondary, compact: true))
                        .disabled(removing)
                        .accessibilityIdentifier("local-model-confirm-removal")
                } else if removalError == .estimateChanged {
                    Button(L10n.text("Retry Preview")) {
                        removalError = nil
                        removalPreviewAttempt += 1
                    }
                    .buttonStyle(StorageButtonStyle(.primary, compact: true))
                    .accessibilityIdentifier("local-model-retry-preview")
                } else if removalError == .unverifiedService {
                    Button(commandCopied ? L10n.text("Command Copied") : L10n.text("Copy Command")) {
                        let clipboard = NSPasteboard.general
                        clipboard.clearContents()
                        commandCopied = clipboard.setString(instructions.command, forType: .string)
                    }
                    .buttonStyle(StorageButtonStyle(.primary, compact: true))
                    .accessibilityIdentifier("local-model-copy-command")
                }
            }
        }
        .padding(22)
        .frame(width: 480)
        .foregroundStyle(StorageTheme.ink)
        .background(StorageTheme.canvas)
        .accessibilityIdentifier("local-model-removal-sheet")
        .interactiveDismissDisabled(removing)
        .task(id: removalPreviewAttempt) {
            do {
                let plan = try await removalService.preview(instructions.model)
                guard !Task.isCancelled, removal?.id == instructions.id else {
                    await removalService.discard(plan)
                    return
                }
                removalPlan = plan
            } catch is CancellationError {
                return
            } catch {
                guard removal?.id == instructions.id else { return }
                removalError = error as? OllamaRemovalError ?? .changed
            }
        }
    }

    private func reclaimPreview(_ plan: OllamaRemovalPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let bytes = plan.estimatedReclaimableBytes {
                Text(L10n.text("Estimated Space to Free"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(StorageTheme.muted)
                Text(storageSize(bytes))
                    .font(.system(size: 25, weight: .semibold, design: .rounded).monospacedDigit())
                Text(L10n.text("This estimate excludes files shared with other tags. Actual space freed can be lower."))
                    .font(.caption)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L10n.text("Space to free could not be verified for this model."))
                    .font(.callout)
                    .foregroundStyle(StorageTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .storagePanel()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("local-model-reclaim-estimate")
    }

    private func commandFallback(_ instructions: RemovalInstructions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("Run this command in Terminal when you’re ready to remove this model from Ollama on this Mac."))
                .font(.callout)
                .foregroundStyle(StorageTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: instructions.command)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StorageTheme.panel, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("local-model-terminal-command")
        }
    }

    private func confirmRemoval(_ plan: OllamaRemovalPlan) {
        guard !removing else { return }
        removing = true
        Task {
            defer { removing = false }
            do {
                try await removalService.confirm(plan)
                removalMessage = L10n.text("Removed %@ from Ollama.", plan.name)
                removal = nil
            } catch {
                removalPlan = nil
                removalError = error as? OllamaRemovalError ?? .unconfirmed
            }
            check()
        }
    }

    private func clearRemoval() {
        let plan = removalPlan
        removalPlan = nil
        removalError = nil
        if let plan { Task { await removalService.discard(plan) } }
    }

    private func application(for provider: LocalModelProvider) -> URL? {
        provider.desktopApplicationURL { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    private func open(_ provider: LocalModelProvider) {
        openingFailure = nil
        guard let url = application(for: provider) else {
            openingFailure = provider
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } catch {
                openingFailure = provider
            }
        }
    }

    private func helpURL(for provider: LocalModelProvider) -> URL {
        switch provider {
        case .ollama: URL(string: "https://docs.ollama.com/cli#remove-a-model")!
        case .lmStudio: URL(string: "https://lmstudio.ai/docs/app/advanced/per-model")!
        }
    }

    private func modelDetails(_ model: LocalModelEntry, provider: LocalModelProvider) -> String {
        var fields: [String] = []
        switch model.loadState {
        case .loaded: fields.append(L10n.text("Loaded"))
        case .unloaded: fields.append(L10n.text("Not Loaded"))
        case .unknown: fields.append(L10n.text("Load Status Unknown"))
        }
        if let quantization = model.quantization { fields.append(quantization) }
        if let revision = model.revision, revision != model.name {
            fields.append(provider == .ollama ? L10n.text("Digest %@", revision) : revision)
        }
        return fields.joined(separator: " · ")
    }

    private func check() {
        guard checkTask == nil else { return }
        checkTask = Task {
            let result = await inventory.check()
            guard !Task.isCancelled else { return }
            catalogs = result
            checkTask = nil
        }
    }
}
