import Darwin
import Foundation

public struct ModelLayerGuidanceCommand: Equatable, Identifiable, Sendable {
    public let id: String
    public let command: String

    public init(id: String, command: String) {
        self.id = id
        self.command = command
    }
}

public struct ModelLayerBlobFinding: Codable, Equatable, Sendable {
    public let digest: String
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let referenceCount: Int
    public let referencedBy: [String]

    public init(
        digest: String,
        allocatedBytes: Int64,
        logicalBytes: Int64,
        referenceCount: Int,
        referencedBy: [String]
    ) {
        self.digest = digest
        self.allocatedBytes = allocatedBytes
        self.logicalBytes = logicalBytes
        self.referenceCount = referenceCount
        self.referencedBy = referencedBy
    }
}

public struct OllamaLayerAudit: Codable, Equatable, Sendable {
    public let present: Bool
    public let rootAbbreviatedPath: String?
    public let manifestCount: Int
    public let manifestV2Count: Int
    public let totalBlobCount: Int
    public let referencedBlobCount: Int
    public let sharedBlobCount: Int
    public let orphanedBlobCount: Int
    public let partialBlobCount: Int
    public let unreadableManifestCount: Int
    public let totalAllocatedBytes: Int64
    public let totalLogicalBytes: Int64
    public let referencedAllocatedBytes: Int64
    public let sharedAllocatedBytes: Int64
    public let orphanedAllocatedBytes: Int64
    public let partialAllocatedBytes: Int64
    public let topOrphanedBlobs: [ModelLayerBlobFinding]
    public let topSharedBlobs: [ModelLayerBlobFinding]

    public var hasAttentionFindings: Bool {
        orphanedBlobCount > 0 || partialBlobCount > 0
    }

    /// Official read-only/interactive CLI commands for user-initiated management (never auto-executed).
    public var officialGuidanceCommands: [ModelLayerGuidanceCommand] {
        var list = [ModelLayerGuidanceCommand(id: "ollama-list", command: "ollama list")]
        if hasAttentionFindings {
            list.append(ModelLayerGuidanceCommand(id: "ollama-ps", command: "ollama ps"))
        }
        return list
    }

    public static let empty = OllamaLayerAudit(
        present: false,
        rootAbbreviatedPath: nil,
        manifestCount: 0,
        manifestV2Count: 0,
        totalBlobCount: 0,
        referencedBlobCount: 0,
        sharedBlobCount: 0,
        orphanedBlobCount: 0,
        partialBlobCount: 0,
        unreadableManifestCount: 0,
        totalAllocatedBytes: 0,
        totalLogicalBytes: 0,
        referencedAllocatedBytes: 0,
        sharedAllocatedBytes: 0,
        orphanedAllocatedBytes: 0,
        partialAllocatedBytes: 0,
        topOrphanedBlobs: [],
        topSharedBlobs: []
    )

    public func anonymized() -> OllamaLayerAudit {
        let maskedOrphans = topOrphanedBlobs.enumerated().map { idx, item in
            ModelLayerBlobFinding(
                digest: "orphan-blob-\(idx + 1)",
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                referenceCount: item.referenceCount,
                referencedBy: []
            )
        }
        let maskedShared = topSharedBlobs.enumerated().map { idx, item in
            ModelLayerBlobFinding(
                digest: "shared-blob-\(idx + 1)",
                allocatedBytes: item.allocatedBytes,
                logicalBytes: item.logicalBytes,
                referenceCount: item.referenceCount,
                referencedBy: item.referencedBy.indices.map { "model-\($0 + 1)" }
            )
        }
        return OllamaLayerAudit(
            present: present,
            rootAbbreviatedPath: nil,
            manifestCount: manifestCount,
            manifestV2Count: manifestV2Count,
            totalBlobCount: totalBlobCount,
            referencedBlobCount: referencedBlobCount,
            sharedBlobCount: sharedBlobCount,
            orphanedBlobCount: orphanedBlobCount,
            partialBlobCount: partialBlobCount,
            unreadableManifestCount: unreadableManifestCount,
            totalAllocatedBytes: totalAllocatedBytes,
            totalLogicalBytes: totalLogicalBytes,
            referencedAllocatedBytes: referencedAllocatedBytes,
            sharedAllocatedBytes: sharedAllocatedBytes,
            orphanedAllocatedBytes: orphanedAllocatedBytes,
            partialAllocatedBytes: partialAllocatedBytes,
            topOrphanedBlobs: maskedOrphans,
            topSharedBlobs: maskedShared
        )
    }
}

public struct HuggingFaceRepoAudit: Codable, Equatable, Sendable {
    public let repoID: String
    public let repoType: String
    public let allocatedBytes: Int64
    public let logicalBytes: Int64
    public let referencedSnapshots: Int
    public let detachedSnapshots: Int
    public let sharedBlobCount: Int
    public let orphanedBlobCount: Int
    public let incompleteBlobCount: Int
    public let orphanedAllocatedBytes: Int64
    public let incompleteAllocatedBytes: Int64
    public let detachedOnlyAllocatedBytes: Int64
}

public struct HuggingFaceLayerAudit: Codable, Equatable, Sendable {
    public let present: Bool
    public let rootAbbreviatedPath: String?
    public let repoCount: Int
    public let referencedSnapshotCount: Int
    public let detachedSnapshotCount: Int
    public let totalBlobCount: Int
    public let sharedBlobCount: Int
    public let orphanedBlobCount: Int
    public let incompleteBlobCount: Int
    public let totalAllocatedBytes: Int64
    public let totalLogicalBytes: Int64
    public let sharedAllocatedBytes: Int64
    public let orphanedAllocatedBytes: Int64
    public let incompleteAllocatedBytes: Int64
    public let detachedOnlyAllocatedBytes: Int64
    public let repos: [HuggingFaceRepoAudit]

    public var hasAttentionFindings: Bool {
        detachedSnapshotCount > 0 || orphanedBlobCount > 0 || incompleteBlobCount > 0
    }

    /// Official Hugging Face Hub CLI commands for inspecting or interactively pruning cache revisions.
    public var officialGuidanceCommands: [ModelLayerGuidanceCommand] {
        var list = [ModelLayerGuidanceCommand(id: "hf-scan", command: "huggingface-cli scan-cache")]
        if hasAttentionFindings {
            list.append(ModelLayerGuidanceCommand(id: "hf-delete", command: "huggingface-cli delete-cache"))
        }
        return list
    }

    public static let empty = HuggingFaceLayerAudit(
        present: false,
        rootAbbreviatedPath: nil,
        repoCount: 0,
        referencedSnapshotCount: 0,
        detachedSnapshotCount: 0,
        totalBlobCount: 0,
        sharedBlobCount: 0,
        orphanedBlobCount: 0,
        incompleteBlobCount: 0,
        totalAllocatedBytes: 0,
        totalLogicalBytes: 0,
        sharedAllocatedBytes: 0,
        orphanedAllocatedBytes: 0,
        incompleteAllocatedBytes: 0,
        detachedOnlyAllocatedBytes: 0,
        repos: []
    )

    public func anonymized() -> HuggingFaceLayerAudit {
        let maskedRepos = repos.enumerated().map { idx, repo in
            HuggingFaceRepoAudit(
                repoID: "repo-\(idx + 1)",
                repoType: repo.repoType,
                allocatedBytes: repo.allocatedBytes,
                logicalBytes: repo.logicalBytes,
                referencedSnapshots: repo.referencedSnapshots,
                detachedSnapshots: repo.detachedSnapshots,
                sharedBlobCount: repo.sharedBlobCount,
                orphanedBlobCount: repo.orphanedBlobCount,
                incompleteBlobCount: repo.incompleteBlobCount,
                orphanedAllocatedBytes: repo.orphanedAllocatedBytes,
                incompleteAllocatedBytes: repo.incompleteAllocatedBytes,
                detachedOnlyAllocatedBytes: repo.detachedOnlyAllocatedBytes
            )
        }
        return HuggingFaceLayerAudit(
            present: present,
            rootAbbreviatedPath: nil,
            repoCount: repoCount,
            referencedSnapshotCount: referencedSnapshotCount,
            detachedSnapshotCount: detachedSnapshotCount,
            totalBlobCount: totalBlobCount,
            sharedBlobCount: sharedBlobCount,
            orphanedBlobCount: orphanedBlobCount,
            incompleteBlobCount: incompleteBlobCount,
            totalAllocatedBytes: totalAllocatedBytes,
            totalLogicalBytes: totalLogicalBytes,
            sharedAllocatedBytes: sharedAllocatedBytes,
            orphanedAllocatedBytes: orphanedAllocatedBytes,
            incompleteAllocatedBytes: incompleteAllocatedBytes,
            detachedOnlyAllocatedBytes: detachedOnlyAllocatedBytes,
            repos: maskedRepos
        )
    }
}

public struct ModelLayerAuditReport: Codable, Equatable, Sendable {
    public static let defaultAccountingContract =
        "Read-only model layer inspection. Orphaned blobs, partial downloads, and detached snapshots are diagnostic findings only and never represent freed disk space."

    public let accountingContract: String
    public let ollama: OllamaLayerAudit
    public let huggingFace: HuggingFaceLayerAudit
    public let totalAllocatedBytes: Int64
    public let totalLogicalBytes: Int64
    public let totalSharedAllocatedBytes: Int64
    public let totalOrphanedAllocatedBytes: Int64
    public let totalPartialAllocatedBytes: Int64
    public let totalDetachedOnlyAllocatedBytes: Int64
    public let freedBytes: Int64

    public init(
        accountingContract: String = ModelLayerAuditReport.defaultAccountingContract,
        ollama: OllamaLayerAudit,
        huggingFace: HuggingFaceLayerAudit
    ) {
        self.accountingContract = accountingContract
        self.ollama = ollama
        self.huggingFace = huggingFace
        self.totalAllocatedBytes = ModelLayerAuditor.safeAdd(ollama.totalAllocatedBytes, huggingFace.totalAllocatedBytes)
        self.totalLogicalBytes = ModelLayerAuditor.safeAdd(ollama.totalLogicalBytes, huggingFace.totalLogicalBytes)
        self.totalSharedAllocatedBytes = ModelLayerAuditor.safeAdd(ollama.sharedAllocatedBytes, huggingFace.sharedAllocatedBytes)
        self.totalOrphanedAllocatedBytes = ModelLayerAuditor.safeAdd(ollama.orphanedAllocatedBytes, huggingFace.orphanedAllocatedBytes)
        self.totalPartialAllocatedBytes = ModelLayerAuditor.safeAdd(ollama.partialAllocatedBytes, huggingFace.incompleteAllocatedBytes)
        self.totalDetachedOnlyAllocatedBytes = huggingFace.detachedOnlyAllocatedBytes
        self.freedBytes = 0
    }

    public func anonymized() -> ModelLayerAuditReport {
        ModelLayerAuditReport(
            accountingContract: accountingContract,
            ollama: ollama.anonymized(),
            huggingFace: huggingFace.anonymized()
        )
    }

    /// Deterministic sanitized fixture with zero disk I/O for CI, screenshots, and agent pipeline tests.
    public static func demo() -> ModelLayerAuditReport {
        let mib: Int64 = 1024 * 1024
        let gib: Int64 = 1024 * mib

        let ollama = OllamaLayerAudit(
            present: true,
            rootAbbreviatedPath: "~/.ollama/models",
            manifestCount: 5,
            manifestV2Count: 1,
            totalBlobCount: 18,
            referencedBlobCount: 15,
            sharedBlobCount: 4,
            orphanedBlobCount: 2,
            partialBlobCount: 1,
            unreadableManifestCount: 0,
            totalAllocatedBytes: 24 * gib + 312 * mib,
            totalLogicalBytes: 24 * gib + 320 * mib,
            referencedAllocatedBytes: 17 * gib + 640 * mib,
            sharedAllocatedBytes: 4 * gib + 256 * mib,
            orphanedAllocatedBytes: 5 * gib + 896 * mib,
            partialAllocatedBytes: 800 * mib,
            topOrphanedBlobs: [
                ModelLayerBlobFinding(
                    digest: "sha256:9f4a2e8c1d7b...0a14",
                    allocatedBytes: 4 * gib + 768 * mib,
                    logicalBytes: 4 * gib + 768 * mib,
                    referenceCount: 0,
                    referencedBy: []
                ),
                ModelLayerBlobFinding(
                    digest: "sha256:3c7e11b08a55...f892",
                    allocatedBytes: 1 * gib + 128 * mib,
                    logicalBytes: 1 * gib + 128 * mib,
                    referenceCount: 0,
                    referencedBy: []
                )
            ],
            topSharedBlobs: [
                ModelLayerBlobFinding(
                    digest: "sha256:a1b2c3d4e5f6...7890",
                    allocatedBytes: 4 * gib + 200 * mib,
                    logicalBytes: 4 * gib + 200 * mib,
                    referenceCount: 2,
                    referencedBy: ["qwen2.5-coder:7b", "qwen2.5-coder:7b-instruct"]
                )
            ]
        )

        let hf = HuggingFaceLayerAudit(
            present: true,
            rootAbbreviatedPath: "~/.cache/huggingface/hub",
            repoCount: 3,
            referencedSnapshotCount: 3,
            detachedSnapshotCount: 2,
            totalBlobCount: 29,
            sharedBlobCount: 4,
            orphanedBlobCount: 1,
            incompleteBlobCount: 1,
            totalAllocatedBytes: 14 * gib + 192 * mib,
            totalLogicalBytes: 14 * gib + 200 * mib,
            sharedAllocatedBytes: 2 * gib + 512 * mib,
            orphanedAllocatedBytes: 1 * gib + 384 * mib,
            incompleteAllocatedBytes: 512 * mib,
            detachedOnlyAllocatedBytes: 3 * gib + 128 * mib,
            repos: [
                HuggingFaceRepoAudit(
                    repoID: "models/example-org/coder-8b-q4",
                    repoType: "model",
                    allocatedBytes: 8 * gib + 768 * mib,
                    logicalBytes: 8 * gib + 772 * mib,
                    referencedSnapshots: 1,
                    detachedSnapshots: 1,
                    sharedBlobCount: 3,
                    orphanedBlobCount: 1,
                    incompleteBlobCount: 0,
                    orphanedAllocatedBytes: 1 * gib + 384 * mib,
                    incompleteAllocatedBytes: 0,
                    detachedOnlyAllocatedBytes: 2 * gib + 512 * mib
                ),
                HuggingFaceRepoAudit(
                    repoID: "models/example-org/embed-v2",
                    repoType: "model",
                    allocatedBytes: 4 * gib + 128 * mib,
                    logicalBytes: 4 * gib + 130 * mib,
                    referencedSnapshots: 1,
                    detachedSnapshots: 1,
                    sharedBlobCount: 1,
                    orphanedBlobCount: 0,
                    incompleteBlobCount: 1,
                    orphanedAllocatedBytes: 0,
                    incompleteAllocatedBytes: 512 * mib,
                    detachedOnlyAllocatedBytes: 640 * mib
                ),
                HuggingFaceRepoAudit(
                    repoID: "datasets/example-org/eval-bench",
                    repoType: "dataset",
                    allocatedBytes: 1 * gib + 320 * mib,
                    logicalBytes: 1 * gib + 322 * mib,
                    referencedSnapshots: 1,
                    detachedSnapshots: 0,
                    sharedBlobCount: 0,
                    orphanedBlobCount: 0,
                    incompleteBlobCount: 0,
                    orphanedAllocatedBytes: 0,
                    incompleteAllocatedBytes: 0,
                    detachedOnlyAllocatedBytes: 0
                )
            ]
        )

        return ModelLayerAuditReport(ollama: ollama, huggingFace: hf)
    }
}

/// Zero-dependency, 100% read-only POSIX inspector for Ollama (`~/.ollama/models`)
/// and Hugging Face Hub (`~/.cache/huggingface/hub`).
/// Never opens credential files (`~/.cache/huggingface/token`, `stored_tokens`, or `.ollama` private keys)
/// and never reads model weight payloads.
public struct ModelLayerAuditor: Sendable {
    private static let maxManifestBytes = 2 * 1024 * 1024
    private static let maxRefBytes = 4096
    private static let maxManifestDepth = 8
    private static let maxSnapshotDepth = 16
    private static let maxFindings = 10
    private static let maxRepos = 15

    private struct FileIdentity: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    private struct BlobStat {
        let name: String
        let identity: FileIdentity
        let allocatedBytes: Int64
        let logicalBytes: Int64
    }

    public static func supportsModelLayerInspector(appID: String) -> Bool {
        appID == "ollama" || appID == "huggingface-cache"
    }

    public init() {}

    public func audit(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        ollamaModelsRoot: URL? = nil,
        huggingFaceHubRoot: URL? = nil,
        environment: [String: String]? = nil
    ) -> ModelLayerAuditReport {
        let resolvedEnv = environment ?? (
            homeDirectory.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
                ? ProcessInfo.processInfo.environment
                : [:]
        )
        let env = EnvironmentPathResolver(environment: resolvedEnv, home: homeDirectory)
        let ollamaRoot = ollamaModelsRoot
            ?? env.ollamaModelsURL()
            ?? homeDirectory.appendingPathComponent(".ollama/models", isDirectory: true)
        let hfRoot = huggingFaceHubRoot
            ?? env.huggingFaceHubURL()
            ?? homeDirectory.appendingPathComponent(".cache/huggingface/hub", isDirectory: true)

        let ollama = auditOllama(modelsRoot: ollamaRoot)
        let hf = auditHuggingFace(hubRoot: hfRoot)
        return ModelLayerAuditReport(ollama: ollama, huggingFace: hf)
    }

    // MARK: - Ollama Manifest & Blob Inspector

    public func auditOllama(modelsRoot: URL) -> OllamaLayerAudit {
        let rootFD = open(modelsRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard rootFD >= 0 else { return .empty }
        defer { close(rootFD) }

        let blobsFD = openat(rootFD, "blobs", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard blobsFD >= 0 else {
            return OllamaLayerAudit(
                present: true,
                rootAbbreviatedPath: sanitizePath(modelsRoot.path),
                manifestCount: 0,
                manifestV2Count: 0,
                totalBlobCount: 0,
                referencedBlobCount: 0,
                sharedBlobCount: 0,
                orphanedBlobCount: 0,
                partialBlobCount: 0,
                unreadableManifestCount: 0,
                totalAllocatedBytes: 0,
                totalLogicalBytes: 0,
                referencedAllocatedBytes: 0,
                sharedAllocatedBytes: 0,
                orphanedAllocatedBytes: 0,
                partialAllocatedBytes: 0,
                topOrphanedBlobs: [],
                topSharedBlobs: []
            )
        }
        defer { close(blobsFD) }

        // 1. Collect all referenced blob filenames from manifests/ and manifests-v2/.
        var blobRefs: [String: Set<String>] = [:]
        var manifestCount = 0
        var manifestV2Count = 0
        var unreadableManifestCount = 0

        let classicManifestsFD = openat(rootFD, "manifests", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if classicManifestsFD >= 0 {
            defer { close(classicManifestsFD) }
            walkOllamaManifests(
                dirFD: classicManifestsFD,
                blobsFD: blobsFD,
                pathComponents: [],
                isV2: false,
                depth: 0,
                blobRefs: &blobRefs,
                manifestCount: &manifestCount,
                manifestV2Count: &manifestV2Count,
                unreadableManifestCount: &unreadableManifestCount
            )
        }

        let v2ManifestsFD = openat(rootFD, "manifests-v2", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if v2ManifestsFD >= 0 {
            defer { close(v2ManifestsFD) }
            walkOllamaManifests(
                dirFD: v2ManifestsFD,
                blobsFD: blobsFD,
                pathComponents: [],
                isV2: true,
                depth: 0,
                blobRefs: &blobRefs,
                manifestCount: &manifestCount,
                manifestV2Count: &manifestV2Count,
                unreadableManifestCount: &unreadableManifestCount
            )
        }

        // 2. Inspect blobs/ metadata only (fstatat AT_SYMLINK_NOFOLLOW, never reading weights).
        var seenIdentities: Set<FileIdentity> = []
        var totalBlobCount = 0
        var referencedBlobCount = 0
        var sharedBlobCount = 0
        var orphanedBlobCount = 0
        var partialBlobCount = 0
        var totalAllocated: Int64 = 0
        var totalLogical: Int64 = 0
        var referencedAllocated: Int64 = 0
        var sharedAllocated: Int64 = 0
        var orphanedAllocated: Int64 = 0
        var partialAllocated: Int64 = 0
        var orphanFindings: [ModelLayerBlobFinding] = []
        var sharedFindings: [ModelLayerBlobFinding] = []

        for entryName in listDirectoryNames(dirFD: blobsFD) {
            var st = stat()
            guard fstatat(blobsFD, entryName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            guard (st.st_mode & S_IFMT) == S_IFREG else { continue }

            let identity = FileIdentity(dev: st.st_dev, ino: st.st_ino)
            let isNewInode = seenIdentities.insert(identity).inserted
            let allocated = isNewInode ? allocatedBytes(from: st) : 0
            let logical = isNewInode ? max(0, Int64(st.st_size)) : 0

            totalBlobCount += 1
            totalAllocated = Self.safeAdd(totalAllocated, allocated)
            totalLogical = Self.safeAdd(totalLogical, logical)

            if isOllamaPartialBlob(entryName) {
                partialBlobCount += 1
                partialAllocated = Self.safeAdd(partialAllocated, allocated)
                continue
            }

            guard isValidOllamaBlobName(entryName) else { continue }

            let refs = blobRefs[entryName] ?? []
            if refs.isEmpty {
                orphanedBlobCount += 1
                orphanedAllocated = Self.safeAdd(orphanedAllocated, allocated)
                orphanFindings.append(
                    ModelLayerBlobFinding(
                        digest: formatShortDigest(entryName),
                        allocatedBytes: allocated,
                        logicalBytes: logical,
                        referenceCount: 0,
                        referencedBy: []
                    )
                )
            } else {
                referencedBlobCount += 1
                referencedAllocated = Self.safeAdd(referencedAllocated, allocated)
                if refs.count >= 2 {
                    sharedBlobCount += 1
                    sharedAllocated = Self.safeAdd(sharedAllocated, allocated)
                    sharedFindings.append(
                        ModelLayerBlobFinding(
                            digest: formatShortDigest(entryName),
                            allocatedBytes: allocated,
                            logicalBytes: logical,
                            referenceCount: refs.count,
                            referencedBy: Array(refs.sorted().prefix(6))
                        )
                    )
                }
            }
        }

        orphanFindings.sort {
            $0.allocatedBytes == $1.allocatedBytes ? $0.digest < $1.digest : $0.allocatedBytes > $1.allocatedBytes
        }
        sharedFindings.sort {
            $0.allocatedBytes == $1.allocatedBytes ? $0.digest < $1.digest : $0.allocatedBytes > $1.allocatedBytes
        }

        return OllamaLayerAudit(
            present: true,
            rootAbbreviatedPath: sanitizePath(modelsRoot.path),
            manifestCount: manifestCount,
            manifestV2Count: manifestV2Count,
            totalBlobCount: totalBlobCount,
            referencedBlobCount: referencedBlobCount,
            sharedBlobCount: sharedBlobCount,
            orphanedBlobCount: orphanedBlobCount,
            partialBlobCount: partialBlobCount,
            unreadableManifestCount: unreadableManifestCount,
            totalAllocatedBytes: totalAllocated,
            totalLogicalBytes: totalLogical,
            referencedAllocatedBytes: referencedAllocated,
            sharedAllocatedBytes: sharedAllocated,
            orphanedAllocatedBytes: orphanedAllocated,
            partialAllocatedBytes: partialAllocated,
            topOrphanedBlobs: Array(orphanFindings.prefix(Self.maxFindings)),
            topSharedBlobs: Array(sharedFindings.prefix(Self.maxFindings))
        )
    }

    private func walkOllamaManifests(
        dirFD: Int32,
        blobsFD: Int32,
        pathComponents: [String],
        isV2: Bool,
        depth: Int,
        blobRefs: inout [String: Set<String>],
        manifestCount: inout Int,
        manifestV2Count: inout Int,
        unreadableManifestCount: inout Int
    ) {
        guard depth <= Self.maxManifestDepth else { return }
        for entryName in listDirectoryNames(dirFD: dirFD) {
            var st = stat()
            guard fstatat(dirFD, entryName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let fileType = st.st_mode & S_IFMT
            let nextComponents = pathComponents + [entryName]

            if fileType == S_IFDIR {
                let childFD = openat(dirFD, entryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard childFD >= 0 else { continue }
                defer { close(childFD) }
                walkOllamaManifests(
                    dirFD: childFD,
                    blobsFD: blobsFD,
                    pathComponents: nextComponents,
                    isV2: isV2,
                    depth: depth + 1,
                    blobRefs: &blobRefs,
                    manifestCount: &manifestCount,
                    manifestV2Count: &manifestV2Count,
                    unreadableManifestCount: &unreadableManifestCount
                )
            } else if fileType == S_IFREG, !isV2 {
                let modelLabel = ollamaModelLabel(from: nextComponents)
                guard let data = readSmallRegularFile(dirFD: dirFD, name: entryName, maxBytes: Self.maxManifestBytes) else {
                    unreadableManifestCount += 1
                    continue
                }
                manifestCount += 1
                for blobName in parseOllamaManifestBlobs(data: data) {
                    blobRefs[blobName, default: []].insert(modelLabel)
                }
            } else if fileType == S_IFLNK, isV2 {
                let modelLabel = ollamaModelLabel(from: nextComponents)
                guard let linkTarget = readSymlinkTarget(dirFD: dirFD, name: entryName),
                      let manifestBlobName = extractOllamaBlobNameFromSymlink(linkTarget),
                      let data = readSmallRegularFile(dirFD: blobsFD, name: manifestBlobName, maxBytes: Self.maxManifestBytes) else {
                    unreadableManifestCount += 1
                    continue
                }
                manifestCount += 1
                manifestV2Count += 1
                // The manifest JSON blob itself is referenced by the v2 symlink.
                blobRefs[manifestBlobName, default: []].insert(modelLabel)
                for blobName in parseOllamaManifestBlobs(data: data) {
                    blobRefs[blobName, default: []].insert(modelLabel)
                }
            }
        }
    }

    private func parseOllamaManifestBlobs(data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        var results: [String] = []
        if let config = object["config"] as? [String: Any],
           let digest = config["digest"] as? String,
           let blobName = normalizedOllamaBlobName(fromDigest: digest) {
            results.append(blobName)
        }
        if let layers = object["layers"] as? [[String: Any]] {
            for layer in layers {
                if let digest = layer["digest"] as? String,
                   let blobName = normalizedOllamaBlobName(fromDigest: digest) {
                    results.append(blobName)
                }
            }
        }
        return results
    }

    private func normalizedOllamaBlobName(fromDigest digest: String) -> String? {
        guard digest.hasPrefix("sha256:") else { return nil }
        let hex = String(digest.dropFirst("sha256:".count)).lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "sha256-\(hex)"
    }

    private func isValidOllamaBlobName(_ name: String) -> Bool {
        guard name.hasPrefix("sha256-") else { return false }
        let hex = String(name.dropFirst("sha256-".count)).lowercased()
        return hex.count == 64 && hex.allSatisfy { $0.isHexDigit }
    }

    private func isOllamaPartialBlob(_ name: String) -> Bool {
        name.hasPrefix("sha256-") && name.contains("-partial")
    }

    private func extractOllamaBlobNameFromSymlink(_ target: String) -> String? {
        // Expect relative paths pointing strictly into blobs/sha256-<64-hex> (e.g. ../../../../blobs/sha256-...).
        guard !target.hasPrefix("/") else { return nil }
        let parts = target.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2,
              parts[parts.count - 2] == "blobs",
              parts.dropLast(2).allSatisfy({ $0 == ".." }) else {
            return nil
        }
        let blobName = parts[parts.count - 1]
        return isValidOllamaBlobName(blobName) ? blobName : nil
    }

    private func ollamaModelLabel(from components: [String]) -> String {
        if components.count >= 2 {
            let model = components[components.count - 2]
            let tag = components[components.count - 1]
            return "\(model):\(tag)"
        }
        return components.joined(separator: "/")
    }

    private func formatShortDigest(_ blobName: String) -> String {
        let normalized = blobName.replacingOccurrences(of: "sha256-", with: "sha256:")
        guard normalized.count > 26 else { return normalized }
        return "\(normalized.prefix(19))...\(normalized.suffix(4))"
    }

    // MARK: - Hugging Face Hub Inspector

    public func auditHuggingFace(hubRoot: URL) -> HuggingFaceLayerAudit {
        let rootFD = open(hubRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard rootFD >= 0 else { return .empty }
        defer { close(rootFD) }

        var globalSeenInodes: Set<FileIdentity> = []
        var repoAudits: [HuggingFaceRepoAudit] = []

        var totalRefSnapshots = 0
        var totalDetachedSnapshots = 0
        var totalBlobs = 0
        var totalSharedBlobs = 0
        var totalOrphanedBlobs = 0
        var totalIncompleteBlobs = 0
        var totalAllocated: Int64 = 0
        var totalLogical: Int64 = 0
        var totalSharedAllocated: Int64 = 0
        var totalOrphanedAllocated: Int64 = 0
        var totalIncompleteAllocated: Int64 = 0
        var totalDetachedOnlyAllocated: Int64 = 0

        for entryName in listDirectoryNames(dirFD: rootFD).sorted() {
            guard let (repoType, repoID) = parseHuggingFaceRepoDir(entryName) else { continue }
            var st = stat()
            guard fstatat(rootFD, entryName, &st, AT_SYMLINK_NOFOLLOW) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR else { continue }

            let repoFD = openat(rootFD, entryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard repoFD >= 0 else { continue }
            defer { close(repoFD) }

            let result = inspectHuggingFaceRepo(
                repoFD: repoFD,
                repoType: repoType,
                repoID: repoID,
                globalSeenInodes: &globalSeenInodes
            )
            repoAudits.append(result.audit)
            totalRefSnapshots += result.audit.referencedSnapshots
            totalDetachedSnapshots += result.audit.detachedSnapshots
            totalBlobs += result.totalBlobs
            totalSharedBlobs += result.audit.sharedBlobCount
            totalOrphanedBlobs += result.audit.orphanedBlobCount
            totalIncompleteBlobs += result.audit.incompleteBlobCount
            totalAllocated = Self.safeAdd(totalAllocated, result.audit.allocatedBytes)
            totalLogical = Self.safeAdd(totalLogical, result.audit.logicalBytes)
            totalSharedAllocated = Self.safeAdd(totalSharedAllocated, result.sharedAllocated)
            totalOrphanedAllocated = Self.safeAdd(totalOrphanedAllocated, result.audit.orphanedAllocatedBytes)
            totalIncompleteAllocated = Self.safeAdd(totalIncompleteAllocated, result.audit.incompleteAllocatedBytes)
            totalDetachedOnlyAllocated = Self.safeAdd(totalDetachedOnlyAllocated, result.audit.detachedOnlyAllocatedBytes)
        }

        repoAudits.sort {
            $0.allocatedBytes == $1.allocatedBytes ? $0.repoID < $1.repoID : $0.allocatedBytes > $1.allocatedBytes
        }

        return HuggingFaceLayerAudit(
            present: true,
            rootAbbreviatedPath: sanitizePath(hubRoot.path),
            repoCount: repoAudits.count,
            referencedSnapshotCount: totalRefSnapshots,
            detachedSnapshotCount: totalDetachedSnapshots,
            totalBlobCount: totalBlobs,
            sharedBlobCount: totalSharedBlobs,
            orphanedBlobCount: totalOrphanedBlobs,
            incompleteBlobCount: totalIncompleteBlobs,
            totalAllocatedBytes: totalAllocated,
            totalLogicalBytes: totalLogical,
            sharedAllocatedBytes: totalSharedAllocated,
            orphanedAllocatedBytes: totalOrphanedAllocated,
            incompleteAllocatedBytes: totalIncompleteAllocated,
            detachedOnlyAllocatedBytes: totalDetachedOnlyAllocated,
            repos: Array(repoAudits.prefix(Self.maxRepos))
        )
    }

    private func inspectHuggingFaceRepo(
        repoFD: Int32,
        repoType: String,
        repoID: String,
        globalSeenInodes: inout Set<FileIdentity>
    ) -> (audit: HuggingFaceRepoAudit, totalBlobs: Int, sharedAllocated: Int64) {
        // 1. Read active commit hashes from refs/.
        var activeRefs: Set<String> = []
        let refsFD = openat(repoFD, "refs", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if refsFD >= 0 {
            defer { close(refsFD) }
            collectHuggingFaceRefs(dirFD: refsFD, depth: 0, refs: &activeRefs)
        }

        // 2. Inventory blobs/ via fstatat(AT_SYMLINK_NOFOLLOW).
        var blobs: [String: (stat: BlobStat, isIncomplete: Bool, countedGlobally: Bool)] = [:]
        let blobsFD = openat(repoFD, "blobs", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if blobsFD >= 0 {
            defer { close(blobsFD) }
            for name in listDirectoryNames(dirFD: blobsFD) {
                var st = stat()
                guard fstatat(blobsFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0,
                      (st.st_mode & S_IFMT) == S_IFREG else { continue }
                let identity = FileIdentity(dev: st.st_dev, ino: st.st_ino)
                let isNew = globalSeenInodes.insert(identity).inserted
                let blobStat = BlobStat(
                    name: name,
                    identity: identity,
                    allocatedBytes: isNew ? allocatedBytes(from: st) : 0,
                    logicalBytes: isNew ? max(0, Int64(st.st_size)) : 0
                )
                blobs[name] = (blobStat, name.hasSuffix(".incomplete"), isNew)
            }
        }

        // 3. Walk snapshots/<rev>/ and resolve symlinks strictly bounded inside <repo>/blobs/<name>.
        var blobSnapshots: [String: Set<String>] = [:]
        var referencedSnapshotCount = 0
        var detachedSnapshotCount = 0

        let snapshotsFD = openat(repoFD, "snapshots", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if snapshotsFD >= 0 {
            defer { close(snapshotsFD) }
            for revName in listDirectoryNames(dirFD: snapshotsFD) {
                var st = stat()
                guard fstatat(snapshotsFD, revName, &st, AT_SYMLINK_NOFOLLOW) == 0,
                      (st.st_mode & S_IFMT) == S_IFDIR else { continue }

                if activeRefs.contains(revName) {
                    referencedSnapshotCount += 1
                } else {
                    detachedSnapshotCount += 1
                }

                let revFD = openat(snapshotsFD, revName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard revFD >= 0 else { continue }
                defer { close(revFD) }

                collectSnapshotBlobLinks(
                    dirFD: revFD,
                    revision: revName,
                    relativeDepthFromRepoRoot: 2, // snapshots/<rev>
                    depth: 0,
                    blobSnapshots: &blobSnapshots
                )
            }
        }

        // 4. Classify blobs within this repo.
        var repoAllocated: Int64 = 0
        var repoLogical: Int64 = 0
        var sharedBlobCount = 0
        var sharedAllocated: Int64 = 0
        var orphanedBlobCount = 0
        var orphanedAllocated: Int64 = 0
        var incompleteBlobCount = 0
        var incompleteAllocated: Int64 = 0
        var detachedOnlyAllocated: Int64 = 0

        for (blobName, entry) in blobs {
            let alloc = entry.stat.allocatedBytes
            let logical = entry.stat.logicalBytes
            repoAllocated = Self.safeAdd(repoAllocated, alloc)
            repoLogical = Self.safeAdd(repoLogical, logical)

            if entry.isIncomplete {
                incompleteBlobCount += 1
                incompleteAllocated = Self.safeAdd(incompleteAllocated, alloc)
                continue
            }

            let referencingRevs = blobSnapshots[blobName] ?? []
            if referencingRevs.isEmpty {
                orphanedBlobCount += 1
                orphanedAllocated = Self.safeAdd(orphanedAllocated, alloc)
            } else {
                if referencingRevs.count >= 2 {
                    sharedBlobCount += 1
                    sharedAllocated = Self.safeAdd(sharedAllocated, alloc)
                }
                let hasActiveRef = referencingRevs.contains { activeRefs.contains($0) }
                if !hasActiveRef {
                    detachedOnlyAllocated = Self.safeAdd(detachedOnlyAllocated, alloc)
                }
            }
        }

        let audit = HuggingFaceRepoAudit(
            repoID: repoID,
            repoType: repoType,
            allocatedBytes: repoAllocated,
            logicalBytes: repoLogical,
            referencedSnapshots: referencedSnapshotCount,
            detachedSnapshots: detachedSnapshotCount,
            sharedBlobCount: sharedBlobCount,
            orphanedBlobCount: orphanedBlobCount,
            incompleteBlobCount: incompleteBlobCount,
            orphanedAllocatedBytes: orphanedAllocated,
            incompleteAllocatedBytes: incompleteAllocated,
            detachedOnlyAllocatedBytes: detachedOnlyAllocated
        )
        return (audit, blobs.count, sharedAllocated)
    }

    private func collectHuggingFaceRefs(dirFD: Int32, depth: Int, refs: inout Set<String>) {
        guard depth <= 4 else { return }
        for name in listDirectoryNames(dirFD: dirFD) {
            var st = stat()
            guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFDIR {
                let childFD = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard childFD >= 0 else { continue }
                defer { close(childFD) }
                collectHuggingFaceRefs(dirFD: childFD, depth: depth + 1, refs: &refs)
            } else if fileType == S_IFREG {
                guard let data = readSmallRegularFile(dirFD: dirFD, name: name, maxBytes: Self.maxRefBytes),
                      let text = String(data: data, encoding: .utf8) else { continue }
                let hash = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !hash.isEmpty, !hash.contains("/"), hash != ".", hash != ".." {
                    refs.insert(hash)
                }
            }
        }
    }

    private func collectSnapshotBlobLinks(
        dirFD: Int32,
        revision: String,
        relativeDepthFromRepoRoot: Int,
        depth: Int,
        blobSnapshots: inout [String: Set<String>]
    ) {
        guard depth <= Self.maxSnapshotDepth else { return }
        for name in listDirectoryNames(dirFD: dirFD) {
            var st = stat()
            guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFDIR {
                let childFD = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard childFD >= 0 else { continue }
                defer { close(childFD) }
                collectSnapshotBlobLinks(
                    dirFD: childFD,
                    revision: revision,
                    relativeDepthFromRepoRoot: relativeDepthFromRepoRoot + 1,
                    depth: depth + 1,
                    blobSnapshots: &blobSnapshots
                )
            } else if fileType == S_IFLNK {
                guard let target = readSymlinkTarget(dirFD: dirFD, name: name),
                      let blobName = extractHuggingFaceBlobName(
                        fromSymlink: target,
                        expectedParentUps: relativeDepthFromRepoRoot
                      ) else { continue }
                blobSnapshots[blobName, default: []].insert(revision)
            }
        }
    }

    private func extractHuggingFaceBlobName(fromSymlink target: String, expectedParentUps: Int) -> String? {
        // Must be a relative symlink stepping up exactly to <repo>/blobs/<blobName> with zero escape.
        guard !target.hasPrefix("/") else { return nil }
        let parts = target.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == expectedParentUps + 2 else { return nil }
        for idx in 0..<expectedParentUps {
            if parts[idx] != ".." { return nil }
        }
        guard parts[expectedParentUps] == "blobs" else { return nil }
        let blobName = parts[expectedParentUps + 1]
        guard !blobName.isEmpty, blobName != ".", blobName != "..", !blobName.contains("/") else {
            return nil
        }
        return blobName
    }

    private func parseHuggingFaceRepoDir(_ dirName: String) -> (type: String, id: String)? {
        let prefixes: [(String, String, String)] = [
            ("models--", "model", "models"),
            ("datasets--", "dataset", "datasets"),
            ("spaces--", "space", "spaces")
        ]
        for (prefix, type, labelPrefix) in prefixes where dirName.hasPrefix(prefix) {
            let tail = String(dirName.dropFirst(prefix.count))
            guard !tail.isEmpty else { return nil }
            let formatted = tail.replacingOccurrences(of: "--", with: "/")
            return (type, "\(labelPrefix)/\(formatted)")
        }
        return nil
    }

    // MARK: - Safe POSIX Helpers

    private func listDirectoryNames(dirFD: Int32) -> [String] {
        let dupFD = dup(dirFD)
        guard dupFD >= 0 else { return [] }
        guard let dir = fdopendir(dupFD) else {
            close(dupFD)
            return []
        }
        defer { closedir(dir) }

        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            names.append(name)
        }
        return names
    }

    private func readSmallRegularFile(dirFD: Int32, name: String, maxBytes: Int) -> Data? {
        let fd = openat(dirFD, name, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= off_t(maxBytes) else {
            return nil
        }

        var data = Data()
        data.reserveCapacity(Int(st.st_size))
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            if data.count + count > maxBytes { return nil }
            data.append(buffer, count: count)
        }
        return data
    }

    private func readSymlinkTarget(dirFD: Int32, name: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = readlinkat(dirFD, name, &buffer, Int(PATH_MAX))
        guard length > 0 else { return nil }
        buffer[length] = 0
        return String(cString: buffer)
    }

    private func allocatedBytes(from st: stat) -> Int64 {
        let (product, overflow) = Int64(st.st_blocks).multipliedReportingOverflow(by: 512)
        if overflow { return Int64.max }
        return max(0, product)
    }

    private func sanitizePath(_ rawPath: String) -> String {
        let abbreviated = DemoStorageReport.abbreviatePath(rawPath)
        if abbreviated.hasPrefix("/Users/") {
            let parts = abbreviated.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 2, parts[0] == "Users" {
                let tail = parts.dropFirst(2).joined(separator: "/")
                return tail.isEmpty ? "~" : "~/" + tail
            }
        }
        return abbreviated
    }

    static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
