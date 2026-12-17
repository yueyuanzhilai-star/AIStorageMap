import Foundation

public struct OllamaRemovalPlan: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let size: Int64
    public let revision: String?
    /// Allocated bytes attributed to uniquely referenced files, when the local store could be verified.
    public var estimatedReclaimableBytes: Int64? { reclaimEstimate?.allocatedBytes }
    fileprivate let reclaimEstimate: OllamaReclaimEstimator.Estimate?
    fileprivate let modelID: String
    fileprivate let daemon: OllamaDaemonIdentity
    fileprivate let verifiedVersion: String
}

public enum OllamaRemovalError: LocalizedError, Equatable {
    case unverifiedService, changed, estimateChanged, busy, unconfirmed

    public var errorDescription: String? {
        switch self {
        case .unverifiedService:
            L10n.text("Direct removal requires a verified local Ollama service.")
        case .changed:
            L10n.text("The Ollama model or its load status changed. Check the model list again.")
        case .estimateChanged:
            L10n.text("The space estimate changed. Check the preview again before removing this model.")
        case .busy:
            L10n.text("An Ollama removal is already being checked.")
        case .unconfirmed:
            L10n.text("Ollama did not confirm the removal. Check the model list before trying again.")
        }
    }
}

/// One preview authorizes one exact Ollama tag. All other model operations stay in the vendor app.
public actor OllamaLocalRemoval {
    private let inventory: LocalModelInventory
    private let verifyDaemon: @Sendable () async throws -> OllamaDaemonIdentity
    private let remove: @Sendable (String, OllamaDaemonIdentity) async throws -> Void
    private let estimate: @Sendable (OllamaReclaimEstimator.Tag, OllamaDaemonIdentity) async throws -> OllamaReclaimEstimator.Estimate?
    private let isSupportedVersion: @Sendable (String) -> Bool
    private var pending: UUID?
    private var checking = false

    public init() {
        let inventory = LocalModelInventory()
        self.init(
            inventory: inventory,
            isSupportedVersion: { OllamaDaemonIdentity.isSupportedVersion($0) },
            verifyDaemon: { try await OllamaDaemonIdentity.verifyLocalListener() },
            remove: { try await OllamaDaemonIdentity.remove(tag: $0, peer: $1) },
            estimate: { selected, daemon in
                try await OllamaReclaimProof.estimate(
                    selected: selected, inventory: inventory, modelsRoot: OllamaReclaimProof.defaultModelsRoot,
                    read: { try await OllamaDaemonIdentity.reclaimRead($0, peer: daemon) }
                )
            }
        )
    }

    init(
        inventory: LocalModelInventory,
        version: String,
        verifyDaemon: @escaping @Sendable () async throws -> OllamaDaemonIdentity,
        remove: @escaping @Sendable (String, OllamaDaemonIdentity) async throws -> Void,
        estimate: @escaping @Sendable (OllamaReclaimEstimator.Tag, OllamaDaemonIdentity) async throws
            -> OllamaReclaimEstimator.Estimate? = { _, _ in nil }
    ) {
        self.init(
            inventory: inventory,
            isSupportedVersion: { $0 == version },
            verifyDaemon: verifyDaemon,
            remove: remove,
            estimate: estimate
        )
    }

    init(
        inventory: LocalModelInventory,
        isSupportedVersion: @escaping @Sendable (String) -> Bool,
        verifyDaemon: @escaping @Sendable () async throws -> OllamaDaemonIdentity,
        remove: @escaping @Sendable (String, OllamaDaemonIdentity) async throws -> Void,
        estimate: @escaping @Sendable (OllamaReclaimEstimator.Tag, OllamaDaemonIdentity) async throws
            -> OllamaReclaimEstimator.Estimate? = { _, _ in nil }
    ) {
        self.inventory = inventory
        self.isSupportedVersion = isSupportedVersion
        self.verifyDaemon = verifyDaemon
        self.remove = remove
        self.estimate = estimate
    }

    public func preview(_ model: LocalModelEntry) async throws -> OllamaRemovalPlan {
        guard !checking else { throw OllamaRemovalError.busy }
        checking = true
        pending = nil
        defer { checking = false }
        guard model.canConfirmOllamaRemoval else { throw OllamaRemovalError.changed }
        let daemon = try await verifyDaemon()
        let daemonVersion = try await inventory.ollamaVersion()
        guard isSupportedVersion(daemonVersion) else { throw OllamaRemovalError.unverifiedService }
        let fresh = try await currentModel(id: model.id)
        guard fresh.identifier == model.identifier else { throw OllamaRemovalError.changed }
        let reclaimEstimate = try await currentEstimate(for: fresh, daemon: daemon)
        guard try await verifyDaemon() == daemon else { throw OllamaRemovalError.unverifiedService }
        try Task.checkCancellation()
        let id = UUID()
        pending = id
        return OllamaRemovalPlan(
            id: id, name: fresh.identifier, size: fresh.size, revision: fresh.revision,
            reclaimEstimate: reclaimEstimate, modelID: fresh.id, daemon: daemon, verifiedVersion: daemonVersion
        )
    }

    public func confirm(_ plan: OllamaRemovalPlan) async throws {
        guard !checking else { throw OllamaRemovalError.busy }
        guard pending == plan.id else { throw OllamaRemovalError.changed }
        checking = true
        pending = nil
        defer { checking = false }
        guard try await verifyDaemon() == plan.daemon,
              try await inventory.ollamaVersion() == plan.verifiedVersion else { throw OllamaRemovalError.unverifiedService }
        let fresh = try await currentModel(id: plan.modelID)
        guard fresh.identifier == plan.name, fresh.size == plan.size else { throw OllamaRemovalError.changed }
        if let estimate = plan.reclaimEstimate {
            guard try await currentEstimate(for: fresh, daemon: plan.daemon) == estimate else {
                throw OllamaRemovalError.estimateChanged
            }
            let current = try await currentModel(id: plan.modelID)
            guard current.identifier == plan.name, current.size == plan.size else {
                throw OllamaRemovalError.changed
            }
        }
        try Task.checkCancellation()
        do {
            try await remove(plan.name, plan.daemon)
            let removedKey = LocalModelInventory.ollamaModelKey(plan.name)
            guard try await verifyDaemon() == plan.daemon,
                  try await !inventory.ollamaModels().contains(where: {
                      LocalModelInventory.ollamaModelKey($0.identifier) == removedKey
                  }) else {
                throw OllamaRemovalError.unconfirmed
            }
        } catch let error as OllamaRemovalError {
            throw error
        } catch {
            // The request might have completed before the connection or check failed.
            throw OllamaRemovalError.unconfirmed
        }
    }

    public func discard(_ plan: OllamaRemovalPlan) {
        if pending == plan.id { pending = nil }
    }

    private func currentEstimate(
        for model: LocalModelEntry, daemon: OllamaDaemonIdentity
    ) async throws -> OllamaReclaimEstimator.Estimate? {
        guard let digest = model.ollamaManifestDigest else { return nil }
        let checked = try? await estimate(.init(name: model.identifier, digest: digest), daemon)
        try Task.checkCancellation()
        return checked
    }

    private func currentModel(id: String) async throws -> LocalModelEntry {
        guard let model = try await inventory.ollamaModels().first(where: { $0.id == id }),
              model.canConfirmOllamaRemoval else { throw OllamaRemovalError.changed }
        return model
    }
}
