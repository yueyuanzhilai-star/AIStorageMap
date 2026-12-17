import CryptoKit
import Darwin
import Foundation

public struct ArchiveReceipt: Sendable {
    public let url: URL
    public let fileNames: [String]
    public var fileName: String { fileNames.first ?? "" }
    public let groupedChildFolder: String?
    public var relativePaths: [String] {
        guard let groupedChildFolder, let main = fileNames.first else { return fileNames }
        return [main] + fileNames.dropFirst().map { groupedChildFolder + "/" + $0 }
    }
    public let bytes: Int64
    public let archivedAt: Date
}

public struct ArchiveTransferPlan: Sendable {
    public let receipt: ArchiveReceipt
    public let originalURLs: [URL]
    public var originalURL: URL { originalURLs[0] }
    public let allocatedBytes: Int64
    fileprivate let id: UUID
}

public struct ArchiveTransferRecovery: Identifiable, Sendable {
    public let originalURL: URL
    public let archiveURL: URL
    public let stagedURL: URL
    public let allocatedBytes: Int64
    public let bytes: Int64
    public let canRestore: Bool
    public let canRelease: Bool
    public let id: UUID
}

private enum TransferExportFormat: String {
    case zip, tar

    init?(url: URL) {
        self.init(rawValue: url.pathExtension.lowercased())
    }
}

private struct ArchiveTransferRecord: Codable {
    let id: UUID
    let originalURL: URL
    let archiveURL: URL
    let original: LiveFileVersion
    let parent: LiveFileVersion
    let entry: ArchiveEntry
    let archivedAt: Date

    var heldName: String { "Original-" + id.uuidString + "." + originalURL.pathExtension.lowercased() }

    static func allocatedBytes(_ version: LiveFileVersion) -> Int64 {
        let (allocated, overflow) = version.blocks.multipliedReportingOverflow(by: 512)
        return overflow ? .max : max(0, allocated)
    }

    func recovery(in directory: URL, current: LiveFileVersion) -> ArchiveTransferRecovery {
        let valid = current.sameFileAfterRename(as: original)
        return ArchiveTransferRecovery(
            originalURL: originalURL, archiveURL: archiveURL,
            stagedURL: directory.appendingPathComponent(heldName), allocatedBytes: Self.allocatedBytes(current),
            bytes: current.size, canRestore: valid, canRelease: valid, id: id
        )
    }
}

private struct ArchiveTransferBatch: Codable {
    static let fileName = "transfer-v1.json"
    static let vaultPath = ["Library", "Application Support", "AI Storage Map", "Archive Transfer Recovery"]
    static let maxBytes = 1_048_576
    static let maximumFiles = 32

    let id: UUID
    let archiveID: UUID?
    let records: [ArchiveTransferRecord]

    var archiveURL: URL { records[0].archiveURL }
}

private struct OpenTransferSource {
    let url: URL
    let parent: ArchiveDirectory
    let parentVersion: LiveFileVersion
    let file: ArchiveDescriptor
    let version: LiveFileVersion
}

private struct VerifiedTransferPayload {
    let name: String
    let file: ArchiveDescriptor
    let version: LiveFileVersion
}

private struct VerifiedTransferBackup {
    let url: URL
    let parent: ArchiveDirectory
    let folder: ArchiveDirectory
    let manifest: ArchiveDescriptor
    let payloads: [VerifiedTransferPayload]
    let manifestVersion: LiveFileVersion

    func checkAttached() throws {
        let reopened = try ArchiveDirectory(url.deletingLastPathComponent())
        guard try reopened.version().sameIdentity(as: parent.version()),
              try reopened.entry(url.lastPathComponent)?.sameIdentity(as: folder.version()) == true,
              try folder.entry("manifest.json") == manifestVersion,
              try manifest.version() == manifestVersion else { throw ArchiveError.archiveDamaged }
        for payload in payloads {
            guard try folder.entry(payload.name) == payload.version,
                  try payload.file.version() == payload.version else { throw ArchiveError.archiveDamaged }
        }
    }
}

public actor ExternalArchive {
    private let isExternal: @Sendable (URL) -> Bool
    private let usesDifferentVolume: @Sendable (dev_t, dev_t) -> Bool
    private let usesPortableArchive: (@Sendable (URL) -> Bool)?
    private let transferHome: URL
    private var prepared: ArchiveTransferBatch?

    public init() {
        isExternal = { url in
            (try? url.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) == false
        }
        usesDifferentVolume = { $0 != $1 }
        usesPortableArchive = nil
        transferHome = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    }

    init(
        isExternal: @escaping @Sendable (URL) -> Bool,
        usesDifferentVolume: @escaping @Sendable (dev_t, dev_t) -> Bool,
        transferHome: URL? = nil,
        usesPortableArchive: (@Sendable (URL) -> Bool)? = nil
    ) {
        self.isExternal = isExternal
        self.usesDifferentVolume = usesDifferentVolume
        self.usesPortableArchive = usesPortableArchive
        self.transferHome = transferHome ?? FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    }

    /// Stores a verified copy on another volume. The selected source stays in place.
    public func create(from source: URL, in destination: URL) throws -> ArchiveReceipt {
        try create(from: [source], in: destination)
    }

    /// Publishes one archive only after every selected file is copied and verified.
    public func create(from sources: [URL], in destination: URL) throws -> ArchiveReceipt {
        try create(from: sources, in: destination, preservingPermissions: false)
    }

    /// Saves an exact Gemini main session and its verified children. The originals stay in place.
    public func create(from group: GeminiArchiveGroup, in destination: URL) throws -> ArchiveReceipt {
        try create(from: group.fileURLs, in: destination, preservingPermissions: false, geminiGroup: group)
    }

    private func create(
        from sources: [URL], in destination: URL, preservingPermissions: Bool, geminiGroup: GeminiArchiveGroup? = nil
    ) throws -> ArchiveReceipt {
        try Task.checkCancellation()
        let groupSources = try geminiGroup?.verifiedArchiveSources()
        if let groupSources {
            guard groupSources.map(\.url) == sources, (2...ArchiveTransferBatch.maximumFiles).contains(sources.count) else {
                throw ArchiveError.sourceChanged
            }
        }
        let names = sources.map(\.lastPathComponent)
        guard !names.isEmpty, names.allSatisfy(ArchiveEntry.isSafeName) else {
            throw ArchiveError.inaccessible
        }
        guard ArchiveEntry.namesAreDistinct(names) else { throw ArchiveError.duplicateNames }

        let volume = try ArchiveDirectory(destination)
        let volumeIdentity = try volume.version()
        guard isExternal(destination) else { throw ArchiveError.externalVolumeRequired }
        let selected = try sources.enumerated().map { index, url in
            try Task.checkCancellation()
            let source = try ArchiveSource(url)
            guard usesDifferentVolume(volumeIdentity.device, source.version.device) else {
                throw ArchiveError.externalVolumeRequired
            }
            if let member = groupSources?[index] { try source.verify(member) }
            return source
        }
        let parentID = geminiGroup?.parentID
        let verifyMembership = { _ = try geminiGroup?.verifiedArchiveSources() }

        let id = UUID()
        let archiveName = "Storage-" + id.uuidString + ".asmarchive"
        if try isPortableVolume(volume, at: destination) {
            guard !preservingPermissions else { throw ArchiveError.portableVolumeCopyOnly }
            guard try volume.isLocalVolume() else { throw ArchiveError.externalVolumeRequired }
            return try PortableArchive.create(
                from: selected, in: volume, url: destination.appendingPathComponent(archiveName),
                geminiParentID: parentID, verifyMembership: verifyMembership
            ) {
                guard try ArchiveDirectory(destination).version().sameIdentity(as: volumeIdentity),
                      isExternal(destination) else { throw ArchiveError.externalVolumeRequired }
            }
        }
        let stagingName = ".ai-storage-map-" + id.uuidString
        let isBatch = selected.count > 1
        let payloadNames = selected.indices.map { ArchiveManifest.payloadName($0, isBatch: isBatch) }
        let staging = try volume.createFolder(stagingName)
        var published = false
        var stagedFiles: [(name: String, version: LiveFileVersion)] = []
        defer {
            if !published {
                for file in stagedFiles { staging.discard(file.name, matching: file.version) }
                volume.discardFolder(stagingName, matching: staging)
            }
        }

        var entries: [ArchiveEntry] = []
        for (source, name) in zip(selected, payloadNames) {
            let copied = try source.copy(into: staging, name: name, preservingPermissions: preservingPermissions)
            stagedFiles.append((name, copied.version))
            entries.append(copied.entry)
        }
        for source in selected {
            try Task.checkCancellation()
            try source.verify()
        }

        let manifest = ArchiveManifest(entries: entries, id: isBatch ? id : nil, geminiParentID: parentID)
        let receipt = try manifest.receipt(url: destination.appendingPathComponent(archiveName, isDirectory: true))
        let json = try JSONEncoder().encode(manifest)
        guard json.count <= ArchiveManifest.maximumMetadataBytes else { throw ArchiveError.metadataTooLarge }
        let metadata = try staging.createFile(ArchiveManifest.metadataName)
        stagedFiles.append((ArchiveManifest.metadataName, try metadata.version()))
        try metadata.write(json)
        try metadata.sync()
        let metadataVersion = try metadata.version()
        var groupProof: GroupedDirectoryArchiveProof?
        if parentID != nil {
            let checksum = try staging.createFile(ArchiveManifest.checksumName)
            stagedFiles.append((ArchiveManifest.checksumName, try checksum.version()))
            try checksum.write(Data(SHA256.hash(data: json)))
            try checksum.sync()
            try staging.sync()
            let checksumVersion = try checksum.version()
            guard metadataVersion.links == 1, checksumVersion.links == 1 else { throw ArchiveError.archiveDamaged }
            groupProof = GroupedDirectoryArchiveProof(
                url: destination.appendingPathComponent(stagingName), directory: try staging.version(),
                metadata: metadataVersion, checksum: checksumVersion,
                payloads: stagedFiles.prefix(entries.count).map(\.version)
            )
        }
        try Task.checkCancellation()
        guard try ArchiveDirectory(destination).version().sameIdentity(as: volumeIdentity),
              isExternal(destination) else { throw ArchiveError.externalVolumeRequired }
        if let groupProof {
            guard Set(try staging.names()) == Set(stagedFiles.map(\.name)),
                  groupProof.payloads.allSatisfy({ $0.links == 1 }) else { throw ArchiveError.archiveDamaged }
            try groupProof.checkAttached(in: staging)
        }
        try verifyMembership()
        try Task.checkCancellation()
        try volume.publish(stagingName, as: archiveName, matching: staging.version())
        published = true
        if parentID != nil { try volume.sync() }
        return receipt
    }

    public func preview(_ archive: URL) throws -> ArchiveReceipt {
        try openArchive(archive).manifest.receipt(url: archive)
    }

    /// Validates the archive and restores a file or a new folder without replacing other data.
    public func restore(_ archive: URL, into destination: URL) throws -> URL {
        try Task.checkCancellation()
        let content = try openArchive(archive)
        let manifest = content.manifest
        let childName = manifest.groupedChildFolder
        let location = try restoreDirectory(destination, protectingGemini: childName != nil)
        let locationIdentity = try location.version()
        let name = manifest.id.map { "Restored-" + $0.uuidString } ?? manifest.entries[0].fileName
        let temporary = ".ai-storage-map-restore-" + UUID().uuidString
        guard try location.entry(name) == nil else { throw ArchiveError.nameTaken }

        if manifest.id != nil {
            let staging = try location.createFolder(temporary)
            var published = false
            var childFolder: ArchiveDirectory?
            var written: [(folder: ArchiveDirectory, name: String, version: LiveFileVersion)] = []
            defer {
                if !published {
                    for file in written { file.folder.discard(file.name, matching: file.version) }
                    if let childName, let childFolder { staging.discardFolder(childName, matching: childFolder) }
                    location.discardFolder(temporary, matching: staging)
                }
            }
            if let childName { childFolder = try staging.createFolder(childName) }
            for (index, item) in manifest.entries.enumerated() {
                let folder = index == 0 ? staging : childFolder ?? staging
                let output = try folder.createFile(item.fileName)
                written.append((folder, item.fileName, try output.version()))
                try item.restore(to: output, in: folder, name: item.fileName) {
                    try content.streamPayload(index, to: output)
                }
                written[written.count - 1].version = try output.version()
            }
            if let childName, let childFolder {
                guard Set(try staging.names()) == [manifest.entries[0].fileName, childName],
                      Set(try childFolder.names()) == Set(manifest.entries.dropFirst().map(\.fileName)),
                      try staging.entry(childName)?.sameIdentity(as: childFolder.version()) == true,
                      try written.allSatisfy({ try $0.folder.entry($0.name) == $0.version }) else {
                    throw ArchiveError.archiveDamaged
                }
                try childFolder.sync()
                try staging.sync()
            }
            try Task.checkCancellation()
            guard try restoreDirectory(destination, protectingGemini: childName != nil).version().sameIdentity(as: locationIdentity) else {
                throw ArchiveError.inaccessible
            }
            try content.checkAttached()
            try location.publish(temporary, as: name, matching: staging.version())
            published = true
            if childName != nil { try location.sync() }
        } else {
            var unpublished: LiveFileVersion?
            defer {
                if let unpublished { location.discard(temporary, matching: unpublished) }
            }
            let output = try location.createFile(temporary)
            unpublished = try output.version()
            try manifest.entries[0].restore(to: output, in: location, name: temporary) {
                try content.streamPayload(0, to: output)
            }
            try Task.checkCancellation()
            guard try ArchiveDirectory(destination).version().sameIdentity(as: locationIdentity) else {
                throw ArchiveError.inaccessible
            }
            try content.checkAttached()
            try location.publish(temporary, as: name, matching: output.version())
            unpublished = nil
        }
        return destination.appendingPathComponent(name, isDirectory: manifest.id != nil)
    }

    private func restoreDirectory(_ destination: URL, protectingGemini: Bool) throws -> ArchiveDirectory {
        guard protectingGemini else { return try ArchiveDirectory(destination) }
        let components = destination.pathComponents.map { $0.lowercased() }
        let home = transferHome.pathComponents.map { $0.lowercased() }
        let roots = SessionIndex.geminiRuntimeRoots
        guard !roots.contains(where: { components.starts(with: home + $0) }),
              !components.indices.dropLast(3).contains(where: {
                  components[$0] == ".gemini" && components[$0 + 1] == "tmp" && components[$0 + 3] == "chats"
              }) else { throw ArchiveError.inaccessible }
        let protected = roots.compactMap { components -> LiveFileVersion? in
            let root = components.reduce(transferHome) { $0.appendingPathComponent($1, isDirectory: true) }
            return try? ArchiveDirectory(root).version()
        }
        return try ArchiveDirectory(destination, rejectingAncestors: protected)
    }

    private func isPortableVolume(_ volume: ArchiveDirectory, at url: URL) throws -> Bool {
        if let usesPortableArchive { return usesPortableArchive(url) }
        return try volume.isExFAT()
    }

    private func openArchive(_ url: URL) throws -> ReadableArchive {
        guard url.isFileURL, url.pathExtension == "asmarchive" else { throw ArchiveError.archiveDamaged }
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        switch try parent.entry(url.lastPathComponent)?.kind {
        case mode_t(S_IFREG):
            return try .portable(PortableArchive.open(url))
        case mode_t(S_IFDIR):
            let (directory, manifest, proof) = try readArchive(url)
            return .directory(directory, manifest, proof)
        default:
            throw ArchiveError.archiveDamaged
        }
    }

    private func readArchive(_ url: URL) throws -> (ArchiveDirectory, ArchiveManifest, GroupedDirectoryArchiveProof?) {
        guard url.pathExtension == "asmarchive" else { throw ArchiveError.archiveDamaged }
        let directory = try ArchiveDirectory(url)
        let directoryIdentity = try directory.version()
        let metadata = try directory.readFile(ArchiveManifest.metadataName)
        let metadataVersion = try metadata.version()
        let data = try metadata.readSmall(maximumSize: ArchiveManifest.maximumMetadataBytes)
        guard let manifest = try? JSONDecoder().decode(ArchiveManifest.self, from: data) else {
            throw ArchiveError.archiveDamaged
        }
        _ = try manifest.validatedTotalBytes()
        let isGrouped = manifest.geminiParentID != nil
        var payloads: [LiveFileVersion] = []
        for (index, item) in manifest.entries.enumerated() {
            try Task.checkCancellation()
            let payload = try directory.readFile(ArchiveManifest.payloadName(index, isBatch: manifest.id != nil))
            let version = try payload.version()
            guard version.size == item.bytes, !isGrouped || version.links == 1 else { throw ArchiveError.archiveDamaged }
            if isGrouped { payloads.append(version) }
        }
        guard isGrouped else { return (directory, manifest, nil) }
        let digest = Data(SHA256.hash(data: data))
        guard metadataVersion.links == 1, try metadata.version() == metadataVersion,
              let checksum = try? directory.readFile(ArchiveManifest.checksumName),
              let checksumVersion = try? checksum.version(), checksumVersion.links == 1,
              let expectedDigest = try? checksum.readSmall(maximumSize: digest.count), expectedDigest == digest,
              try checksum.version() == checksumVersion else { throw ArchiveError.archiveDamaged }
        let proof = GroupedDirectoryArchiveProof(url: url, directory: directoryIdentity, metadata: metadataVersion,
                                                 checksum: checksumVersion, payloads: payloads)
        try proof.checkAttached(in: directory)
        return (directory, manifest, proof)
    }
}

extension ExternalArchive {
    public nonisolated static func isTransferSaveCopyOnlyError(_ error: Error) -> Bool {
        (error as? ArchiveError) == .portableVolumeCopyOnly
    }

    /// Prepares a one-shot plan by copying and verifying a standalone export. The original stays in place.
    public func createTransferArchive(from source: URL, in destination: URL) throws -> ArchiveTransferPlan {
        try createTransferArchive(from: [source], in: destination)
    }

    /// Publishes a verified archive of the exact selection before any original can be moved.
    public func createTransferArchive(from sources: [URL], in destination: URL) throws -> ArchiveTransferPlan {
        prepared = nil
        guard try pendingTransfers().isEmpty else { throw ArchiveError.transferOccupied }
        guard !sources.isEmpty else { throw ArchiveError.transferIneligible }
        guard sources.count <= ArchiveTransferBatch.maximumFiles else { throw ArchiveError.metadataTooLarge }
        guard ArchiveEntry.namesAreDistinct(sources.map(\.lastPathComponent)) else { throw ArchiveError.duplicateNames }
        let volume = try ArchiveDirectory(destination)
        guard isExternal(destination), try volume.isLocalVolume() else {
            throw ArchiveError.externalVolumeRequired
        }
        guard try !isPortableVolume(volume, at: destination) else { throw ArchiveError.portableVolumeCopyOnly }
        let homeDevice = try ArchiveDirectory(transferHome).version().device
        let selected = try sources.map { source in
            try Task.checkCancellation()
            try checkTransferPath(source)
            let parent = try ArchiveDirectory(source.deletingLastPathComponent())
            let opened = try openTransferSource(source, parent: parent)
            guard opened.parentVersion.isOwned, opened.version.device == homeDevice else {
                throw ArchiveError.transferIneligible
            }
            _ = try opened.file.checkPlainExport(at: source)
            return opened
        }
        let receipt = try create(from: sources, in: destination, preservingPermissions: true)
        let (_, manifest, _) = try readArchive(receipt.url)
        guard manifest.entries.map(\.fileName) == sources.map(\.lastPathComponent) else {
            throw ArchiveError.archiveDamaged
        }
        let records = zip(selected, manifest.entries).map { source, entry in
            ArchiveTransferRecord(
                id: UUID(), originalURL: source.url, archiveURL: receipt.url, original: source.version,
                parent: source.parentVersion, entry: entry, archivedAt: manifest.archivedAt
            )
        }
        let batch = ArchiveTransferBatch(
            id: records.count == 1 ? records[0].id : UUID(), archiveID: manifest.id, records: records
        )
        for (source, record) in zip(selected, batch.records) {
            _ = try checkedOriginal(source.file, record: record, afterMove: false)
        }
        _ = try verifyBackup(receipt.url, batch: batch)
        let allocated = selected.reduce(Int64(0)) { total, source in
            let (sum, overflow) = total.addingReportingOverflow(ArchiveTransferRecord.allocatedBytes(source.version))
            return overflow ? .max : sum
        }
        prepared = batch
        return ArchiveTransferPlan(receipt: receipt, originalURLs: sources, allocatedBytes: allocated, id: batch.id)
    }

    /// Moves the authorized inode into local recovery. The move itself does not free disk space.
    public func confirmTransfer(_ plan: ArchiveTransferPlan) throws -> ArchiveTransferRecovery {
        guard plan.originalURLs.count == 1, let recovery = try confirmBatchTransfer(plan).first else {
            throw ArchiveError.transferExpired
        }
        return recovery
    }

    /// Verifies every backup first, then stages originals individually with a durable recovery intent.
    /// On interruption, pendingTransfers() lists the items that reached local recovery.
    public func confirmBatchTransfer(_ plan: ArchiveTransferPlan) throws -> [ArchiveTransferRecovery] {
        guard let batch = prepared, batch.id == plan.id else { throw ArchiveError.transferExpired }
        prepared = nil
        let backup = try verifyBackup(batch.archiveURL, batch: batch)
        let selected = try batch.records.map { record in
            let source = try openTransferSource(record.originalURL, parent: transferSourceParent(record))
            _ = try checkedOriginal(source.file, record: record, afterMove: false)
            return source
        }
        guard let vault = try transferVault(create: true) else { throw ArchiveError.inaccessible }
        return try vault.exclusively {
            if let previous = try readTransferBatch(vault) {
                guard try retireTransferIfEmpty(previous, in: vault) else { throw ArchiveError.transferOccupied }
            }
            // The complete intent is durable before the first rename. Held names record per-item progress.
            try writeTransferBatch(batch, in: vault)
            return try zip(selected, batch.records).map { source, record in
                try Task.checkCancellation()
                guard isExternal(batch.archiveURL) else { throw ArchiveError.externalVolumeRequired }
                try backup.checkAttached()
                return try stageTransfer(record, source: source, in: vault)
            }
        }
    }

    private func stageTransfer(
        _ record: ArchiveTransferRecord, source: OpenTransferSource, in vault: ArchiveDirectory
    ) throws -> ArchiveTransferRecovery {
        let name = record.originalURL.lastPathComponent
        guard try source.parent.entry(name) == record.original,
              try transferSourceParent(record).version().sameIdentity(as: source.parentVersion) else {
            throw ArchiveError.sourceChanged
        }
        try Task.checkCancellation()
        try source.parent.move(name, to: vault, as: record.heldName, matching: record.original)
        do {
            let current = try checkedOriginal(source.file, record: record, afterMove: true)
            guard try vault.entry(record.heldName) == current else { throw ArchiveError.sourceChanged }
            try source.parent.sync()
            try vault.sync()
            return record.recovery(in: transferVaultURL, current: current)
        } catch {
            // Only roll back the opened original, and keep it in recovery if the old name is occupied.
            if let held = try? vault.entry(record.heldName), held == (try? source.file.version()),
               (try? transferSourceParent(record).version().sameIdentity(as: source.parentVersion)) == true {
                try? vault.move(record.heldName, to: source.parent, as: name, matching: held)
                try? source.parent.sync()
                try? vault.sync()
            }
            throw error
        }
    }

    public func pendingTransfer() throws -> ArchiveTransferRecovery? {
        try pendingTransfers().first
    }

    public func pendingTransfers() throws -> [ArchiveTransferRecovery] {
        guard let vault = try transferVault() else { return [] }
        return try vault.exclusively {
            guard let batch = try readTransferBatch(vault) else { return [] }
            return try batch.records.compactMap { record in
                guard let current = try vault.entry(record.heldName) else { return nil }
                return record.recovery(in: transferVaultURL, current: current)
            }
        }
    }

    /// Opens only the existing private vault. Unknown items are left in place for inspection.
    public func recoveryFolderForInspection() throws -> URL? {
        guard try transferVault() != nil else { return nil }
        return transferVaultURL
    }

    public nonisolated static func isRecoveryInspectionError(_ error: Error) -> Bool {
        (error as? ArchiveError) == .transferRecoveryChanged
    }

    public func restoreTransfer(_ recovery: ArchiveTransferRecovery) throws {
        guard let vault = try transferVault() else { throw ArchiveError.transferExpired }
        try vault.exclusively {
            let (batch, record) = try transferRecord(for: recovery, in: vault)
            let file = try vault.readFile(record.heldName)
            try file.lock(exclusive: true)
            let original = try checkedOriginal(file, record: record, afterMove: true)
            let parent = try transferSourceParent(record)
            // A renamed or replacement directory must never receive the restored file.
            guard try transferSourceParent(record).version().sameIdentity(as: parent.version()) else {
                throw ArchiveError.sourceChanged
            }
            try Task.checkCancellation()
            let name = record.originalURL.lastPathComponent
            try vault.move(record.heldName, to: parent, as: name, matching: original)
            do {
                guard let restored = try parent.entry(name), restored.sameFileAfterRename(as: original),
                      try file.version() == restored,
                      try transferSourceParent(record).version().sameIdentity(as: parent.version()) else {
                    throw ArchiveError.transferRecoveryChanged
                }
                try parent.sync()
                try vault.sync()
            } catch {
                if let restored = try? parent.entry(name), restored == (try? file.version()) {
                    try? parent.move(name, to: vault, as: record.heldName, matching: restored)
                    try? parent.sync()
                    try? vault.sync()
                }
                throw error
            }
            _ = try retireTransferIfEmpty(batch, in: vault)
        }
    }

    /// Removes only the locally held original after explicitly re-verifying the selected external package.
    public func releaseTransferredOriginal(_ recovery: ArchiveTransferRecovery, archive: URL) throws -> Int64 {
        guard let vault = try transferVault() else { throw ArchiveError.transferExpired }
        return try vault.exclusively {
            let (batch, record) = try transferRecord(for: recovery, in: vault)
            let file = try vault.readFile(record.heldName)
            try file.lock(exclusive: true)
            let current = try checkedOriginal(file, record: record, afterMove: true)
            let backup = try verifyBackup(archive, batch: batch)
            try Task.checkCancellation()
            guard isExternal(archive) else { throw ArchiveError.externalVolumeRequired }
            try backup.checkAttached()
            try vault.remove(record.heldName, matching: current)
            try vault.sync()
            _ = try retireTransferIfEmpty(batch, in: vault)
            return ArchiveTransferRecord.allocatedBytes(current)
        }
    }

    private func openTransferSource(_ url: URL, parent: ArchiveDirectory) throws -> OpenTransferSource {
        let file = try parent.readFile(url.lastPathComponent)
        try file.lock(exclusive: true)
        return OpenTransferSource(url: url, parent: parent, parentVersion: try parent.version(),
                                  file: file, version: try file.version())
    }

    private func checkTransferPath(_ url: URL) throws {
        let home = transferHome.pathComponents
        let parts = url.pathComponents
        guard url.isFileURL, parts.starts(with: home), TransferExportFormat(url: url) != nil,
              ArchiveEntry.isSafeName(url.lastPathComponent) else { throw ArchiveError.transferIneligible }
        let relative = Array(parts.dropFirst(home.count))
        guard relative.allSatisfy({ ArchiveEntry.isSafeName($0) && !$0.hasPrefix(".") }),
              (relative.count == 2 && ["Desktop", "Downloads", "Documents"].contains(relative[0])) ||
                (relative.count == 3 && relative[0] == "Documents" && ["AI Storage Map Exports"].contains(relative[1])) else {
            throw ArchiveError.transferIneligible
        }
    }

    private var transferVaultURL: URL {
        ArchiveTransferBatch.vaultPath.reduce(transferHome) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    private func transferVault(create: Bool = false) throws -> ArchiveDirectory? {
        var directory = try ArchiveDirectory(transferHome)
        let homeVersion = try directory.version()
        guard homeVersion.isOwned else { throw ArchiveError.inaccessible }
        for name in ArchiveTransferBatch.vaultPath {
            if let child = try directory.childFolder(name) {
                directory = child
            } else {
                guard create else { return nil }
                directory = try directory.createFolder(name)
            }
            let version = try directory.version()
            guard version.isOwned, version.device == homeVersion.device else { throw ArchiveError.inaccessible }
        }
        guard try directory.version().mode & 0o077 == 0 else { throw ArchiveError.inaccessible }
        return directory
    }

    private func transferSourceParent(_ record: ArchiveTransferRecord) throws -> ArchiveDirectory {
        try checkTransferPath(record.originalURL)
        let parent = try ArchiveDirectory(record.originalURL.deletingLastPathComponent())
        let current = try parent.version()
        guard current.isOwned, current.sameIdentity(as: record.parent),
              current.createdSeconds == record.parent.createdSeconds,
              current.createdNanoseconds == record.parent.createdNanoseconds else { throw ArchiveError.sourceChanged }
        return parent
    }

    private func readTransferBatch(_ vault: ArchiveDirectory) throws -> ArchiveTransferBatch? {
        let vaultVersion = try vault.version()
        let fileName = ArchiveTransferBatch.fileName
        guard let stamp = try vault.entry(fileName) else {
            try checkTrackedOriginals([], in: vault, matching: vaultVersion)
            return nil
        }
        guard stamp.isOwned, stamp.links == 1, stamp.mode & 0o077 == 0 else { throw ArchiveError.transferRecoveryChanged }
        let input = try vault.readFile(fileName)
        let data = try input.readSmall(maximumSize: ArchiveTransferBatch.maxBytes)
        guard try input.version() == stamp, try vault.entry(fileName) == stamp else {
            throw ArchiveError.transferRecoveryChanged
        }
        let decoder = JSONDecoder()
        let batch: ArchiveTransferBatch
        if let decoded = try? decoder.decode(ArchiveTransferBatch.self, from: data) {
            batch = decoded
        } else if let legacy = try? decoder.decode(ArchiveTransferRecord.self, from: data) {
            batch = ArchiveTransferBatch(id: legacy.id, archiveID: nil, records: [legacy])
        } else {
            throw ArchiveError.transferRecoveryChanged
        }
        let records = batch.records
        guard let first = records.first, records.count <= ArchiveTransferBatch.maximumFiles,
              (batch.archiveID != nil) == (records.count > 1),
              Set(records.map(\.id)).count == records.count,
              ArchiveEntry.namesAreDistinct(records.map(\.entry.fileName)),
              first.archiveURL.isFileURL, first.archiveURL.pathExtension == "asmarchive",
              first.archivedAt.timeIntervalSinceReferenceDate.isFinite else { throw ArchiveError.transferRecoveryChanged }
        for record in records {
            guard record.archiveURL == first.archiveURL, record.archivedAt == first.archivedAt,
                  record.entry.fileName == record.originalURL.lastPathComponent,
                  record.entry.bytes == record.original.size,
                  record.entry.permissions == (record.original.mode & 0o777) else { throw ArchiveError.transferRecoveryChanged }
            try checkTransferPath(record.originalURL)
            try record.entry.validate()
        }
        try checkTrackedOriginals(records, in: vault, matching: vaultVersion)
        guard try vault.entry(fileName) == stamp else { throw ArchiveError.transferRecoveryChanged }
        return batch
    }

    private func checkTrackedOriginals(
        _ records: [ArchiveTransferRecord], in vault: ArchiveDirectory, matching version: LiveFileVersion
    ) throws {
        let tracked = Set(records.map(\.heldName))
        let names = try vault.names()
        guard try vault.version() == version,
              names.allSatisfy({ !$0.lowercased().utf8.starts(with: "original-".utf8) || tracked.contains($0) }) else {
            throw ArchiveError.transferRecoveryChanged
        }
    }

    private func writeTransferBatch(_ batch: ArchiveTransferBatch, in vault: ArchiveDirectory) throws {
        let encoder = JSONEncoder()
        // Keep the previous on-disk layout for a single original, including existing pending receipts.
        let data = try batch.archiveID == nil ? encoder.encode(batch.records[0]) : encoder.encode(batch)
        guard data.count <= ArchiveTransferBatch.maxBytes else { throw ArchiveError.metadataTooLarge }
        let temporary = ".transfer-" + batch.id.uuidString
        let output = try vault.createFile(temporary)
        let initial = try output.version()
        defer { vault.discard(temporary, matching: initial) }
        try output.write(data)
        try output.sync()
        try vault.publish(temporary, as: ArchiveTransferBatch.fileName, matching: initial)
        try vault.sync()
        do {
            try output.fullSync()
        } catch ArchiveError.archiveNotDurable {
            throw ArchiveError.writeFailed
        }
    }

    private func retireTransferIfEmpty(_ batch: ArchiveTransferBatch, in vault: ArchiveDirectory) throws -> Bool {
        for record in batch.records where try vault.entry(record.heldName) != nil { return false }
        let fileName = ArchiveTransferBatch.fileName
        guard let stamp = try vault.entry(fileName), try readTransferBatch(vault)?.id == batch.id else {
            throw ArchiveError.transferRecoveryChanged
        }
        try vault.remove(fileName, matching: stamp)
        try vault.sync()
        return true
    }

    private func transferRecord(for recovery: ArchiveTransferRecovery, in vault: ArchiveDirectory) throws
        -> (ArchiveTransferBatch, ArchiveTransferRecord) {
        guard let batch = try readTransferBatch(vault), let record = batch.records.first(where: { $0.id == recovery.id }),
              try vault.entry(record.heldName) != nil else { throw ArchiveError.transferExpired }
        return (batch, record)
    }

    private func checkedOriginal(
        _ file: ArchiveDescriptor, record: ArchiveTransferRecord, afterMove: Bool
    ) throws -> LiveFileVersion {
        let before = try file.version()
        guard afterMove ? before.sameFileAfterRename(as: record.original) : before == record.original else {
            throw afterMove ? ArchiveError.transferRecoveryChanged : ArchiveError.sourceChanged
        }
        guard try file.checkPlainExport(at: record.originalURL) == record.entry.quarantine else {
            throw afterMove ? ArchiveError.transferRecoveryChanged : ArchiveError.sourceChanged
        }
        try file.checkDigest(record.entry, matching: before)
        return before
    }

    private func verifyBackup(_ url: URL, batch: ArchiveTransferBatch) throws -> VerifiedTransferBackup {
        guard url.lastPathComponent == batch.archiveURL.lastPathComponent, isExternal(url) else {
            throw ArchiveError.externalVolumeRequired
        }
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        guard let folder = try parent.childFolder(url.lastPathComponent),
              try folder.isLocalVolume() else { throw ArchiveError.externalVolumeRequired }
        let device = try folder.version().device
        guard batch.records.allSatisfy({ usesDifferentVolume(device, $0.original.device) }) else {
            throw ArchiveError.externalVolumeRequired
        }
        let metadata = try folder.readFile("manifest.json")
        try metadata.lock(exclusive: false)
        let metadataVersion = try metadata.version()
        guard metadataVersion.links == 1,
              let manifest = try? JSONDecoder().decode(
                ArchiveManifest.self, from: metadata.readSmall(maximumSize: ArchiveManifest.maximumMetadataBytes)
              ),
              manifest.geminiParentID == nil, manifest.id == batch.archiveID, manifest.entries == batch.records.map(\.entry),
              manifest.archivedAt == batch.records[0].archivedAt else {
            throw ArchiveError.archiveDamaged
        }
        let payloads = try manifest.entries.enumerated().map { index, entry in
            try Task.checkCancellation()
            let name = ArchiveManifest.payloadName(index, isBatch: manifest.id != nil)
            let file = try folder.readFile(name)
            try file.lock(exclusive: false)
            let version = try file.version()
            guard version.links == 1 else { throw ArchiveError.archiveDamaged }
            try file.checkDigest(entry, matching: version)
            return VerifiedTransferPayload(name: name, file: file, version: version)
        }
        try metadata.sync()
        try folder.sync()
        try parent.sync()
        for payload in payloads { try payload.file.fullSync() }
        let verified = VerifiedTransferBackup(
            url: url, parent: parent, folder: folder, manifest: metadata, payloads: payloads,
            manifestVersion: metadataVersion
        )
        try verified.checkAttached()
        return verified
    }
}

private struct ArchiveSource {
    let url: URL
    let version: LiveFileVersion

    init(_ url: URL) throws {
        guard url.isFileURL else { throw ArchiveError.inaccessible }
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        guard let version = try parent.entry(url.lastPathComponent), version.kind == mode_t(S_IFREG) else {
            throw ArchiveError.inaccessible
        }
        self.url = url
        self.version = version
    }

    func verify() throws {
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        guard try parent.entry(url.lastPathComponent) == version else { throw ArchiveError.sourceChanged }
    }

    func verify(_ member: GeminiArchiveSource) throws {
        guard member.url == url, version.isOwned, version.links == 1,
              member.matches(
                  device: version.device, inode: version.inode, size: version.size,
                  modification: timespec(tv_sec: version.modifiedSeconds, tv_nsec: version.modifiedNanoseconds),
                  statusChange: timespec(tv_sec: version.changedSeconds, tv_nsec: version.changedNanoseconds)
              ) else { throw ArchiveError.sourceChanged }
    }

    func copy(into folder: ArchiveDirectory, name: String, preservingPermissions: Bool) throws
        -> (entry: ArchiveEntry, version: LiveFileVersion) {
        try Task.checkCancellation()
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        let file = try parent.readFile(url.lastPathComponent)
        guard try file.version() == version else { throw ArchiveError.sourceChanged }
        let quarantine = preservingPermissions ? try file.checkPlainExport(at: url) : nil
        let output = try folder.createFile(name)
        let createdVersion = try output.version()
        var copied = false
        defer { if !copied { folder.discard(name, matching: createdVersion) } }
        let hash = try file.transfer(to: output)
        guard hash.bytes == version.size, try file.version() == version else { throw ArchiveError.sourceChanged }
        try output.sync()
        let saved = try folder.readFile(name)
        let savedVersion = try saved.version()
        guard savedVersion == (try output.version()),
              try saved.transfer().digest == hash.digest,
              try saved.version() == savedVersion, try folder.entry(name) == savedVersion else {
            throw ArchiveError.archiveDamaged
        }
        let entry = ArchiveEntry(
            fileName: url.lastPathComponent, bytes: version.size, digest: hash.digest,
            modifiedSeconds: Int64(version.modifiedSeconds),
            modifiedNanoseconds: Int64(version.modifiedNanoseconds),
            permissions: preservingPermissions ? version.mode & 0o777 : nil,
            createdSeconds: preservingPermissions ? Int64(version.createdSeconds) : nil,
            createdNanoseconds: preservingPermissions ? Int64(version.createdNanoseconds) : nil,
            quarantine: quarantine
        )
        copied = true
        return (entry, savedVersion)
    }
}

private extension GeminiArchiveGroup {
    func verifiedArchiveSources() throws -> [GeminiArchiveSource] {
        do {
            return try validatedSources()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ArchiveError.sourceChanged
        }
    }
}

private struct ArchiveEntry: Codable, Equatable {
    let fileName: String
    let bytes: Int64
    let digest: String
    let modifiedSeconds: Int64
    let modifiedNanoseconds: Int64
    let permissions: mode_t?
    let createdSeconds: Int64?
    let createdNanoseconds: Int64?
    let quarantine: Data?

    static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 255 && name != "." && name != ".." && !name.contains("/") &&
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func namesAreDistinct(_ names: [String]) -> Bool {
        // Allow restoring to a case-insensitive volume even when the originals were on a case-sensitive volume.
        let normalized = names.map {
            $0.precomposedStringWithCanonicalMapping.folding(
                options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")
            )
        }
        return Set(normalized).count == names.count
    }

    func validate() throws {
        guard Self.isSafeName(fileName), bytes >= 0, digest.count == 64,
              digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              (0..<1_000_000_000).contains(modifiedNanoseconds),
              (createdSeconds == nil) == (createdNanoseconds == nil),
              createdNanoseconds.map({ (0..<1_000_000_000).contains($0) }) != false,
              quarantine.map({ (1...4_096).contains($0.count) }) != false,
              permissions.map({ $0 == 0o600 || $0 == 0o644 }) != false else { throw ArchiveError.archiveDamaged }
    }

    func restore(
        to output: ArchiveDescriptor, in folder: ArchiveDirectory, name: String,
        copyPayload: () throws -> (digest: String, bytes: Int64)
    ) throws {
        let verified = try copyPayload()
        guard verified.digest == digest, verified.bytes == bytes else { throw ArchiveError.archiveDamaged }
        if let createdSeconds, let createdNanoseconds {
            try output.setCreatedTime(seconds: createdSeconds, nanoseconds: createdNanoseconds)
        }
        try output.setModifiedTime(seconds: modifiedSeconds, nanoseconds: modifiedNanoseconds)
        if let permissions { try output.setPermissions(permissions) }
        if let quarantine { try output.setQuarantine(quarantine) }
        try output.sync()
        let restoredCopy = try folder.readFile(name)
        guard try restoredCopy.version().sameIdentity(as: output.version()),
              try restoredCopy.transfer().digest == digest else { throw ArchiveError.archiveDamaged }
    }
}

private enum ReadableArchive {
    case directory(ArchiveDirectory, ArchiveManifest, GroupedDirectoryArchiveProof?)
    case portable(PortableArchive)

    var manifest: ArchiveManifest {
        switch self {
        case let .directory(_, manifest, _): manifest
        case let .portable(archive): archive.manifest
        }
    }

    func streamPayload(_ index: Int, to output: ArchiveDescriptor) throws -> (digest: String, bytes: Int64) {
        switch self {
        case let .directory(folder, manifest, proof):
            let payload = try folder.readFile(ArchiveManifest.payloadName(index, isBatch: manifest.id != nil))
            guard let proof else { return try payload.transfer(to: output) }
            let name = ArchiveManifest.payloadName(index, isBatch: true)
            let version = proof.payloads[index]
            guard try payload.version() == version else { throw ArchiveError.archiveDamaged }
            let copied = try payload.transfer(to: output)
            guard try payload.version() == version, try folder.entry(name) == version else {
                throw ArchiveError.archiveDamaged
            }
            return copied
        case let .portable(archive):
            return try archive.streamPayload(index, to: output)
        }
    }

    func checkAttached() throws {
        switch self {
        case let .directory(folder, _, proof): try proof?.checkAttached(in: folder)
        case let .portable(archive): try archive.checkAttached()
        }
    }
}

private struct GroupedDirectoryArchiveProof {
    let url: URL
    let directory: LiveFileVersion
    let metadata: LiveFileVersion
    let checksum: LiveFileVersion
    let payloads: [LiveFileVersion]

    func checkAttached(in folder: ArchiveDirectory) throws {
        guard try ArchiveDirectory(url).version().sameIdentity(as: directory),
              try folder.entry(ArchiveManifest.metadataName) == metadata,
              try folder.entry(ArchiveManifest.checksumName) == checksum else { throw ArchiveError.archiveDamaged }
        for (index, version) in payloads.enumerated() {
            guard try folder.entry(ArchiveManifest.payloadName(index, isBatch: true)) == version else {
                throw ArchiveError.archiveDamaged
            }
        }
    }
}

private struct ArchiveManifest: Codable {
    static let maximumMetadataBytes = 1_048_576
    static let metadataName = "manifest.json"
    static let checksumName = "manifest.sha256"
    let entries: [ArchiveEntry]
    let archivedAt: Date
    let id: UUID?
    let geminiParentID: UUID?
    var groupedChildFolder: String? { geminiParentID?.uuidString.lowercased() }

    init(entries: [ArchiveEntry], id: UUID?, geminiParentID: UUID? = nil) {
        self.entries = entries
        self.id = id
        self.geminiParentID = geminiParentID
        archivedAt = Date()
    }

    private enum CodingKeys: String, CodingKey { case version, archivedAt, id, entries, geminiParentID }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        archivedAt = try container.decode(Date.self, forKey: .archivedAt)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == 4 || !container.contains(.geminiParentID) else { throw ArchiveError.archiveDamaged }
        switch version {
        case 1:
            id = nil
            geminiParentID = nil
            entries = [try ArchiveEntry(from: decoder)]
        case 2, 4:
            id = try container.decode(UUID.self, forKey: .id)
            entries = try container.decode([ArchiveEntry].self, forKey: .entries)
            geminiParentID = version == 4 ? try container.decode(UUID.self, forKey: .geminiParentID) : nil
        default:
            throw ArchiveError.archiveDamaged
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(archivedAt, forKey: .archivedAt)
        if let id {
            try container.encode(geminiParentID == nil ? 2 : 4, forKey: .version)
            try container.encode(id, forKey: .id)
            try container.encode(entries, forKey: .entries)
            try container.encodeIfPresent(geminiParentID, forKey: .geminiParentID)
        } else {
            try container.encode(1, forKey: .version)
            try entries[0].encode(to: encoder)
        }
    }

    static func payloadName(_ index: Int, isBatch: Bool) -> String {
        isBatch ? "payload-\(index)" : "payload"
    }

    func validatedTotalBytes() throws -> Int64 {
        guard archivedAt.timeIntervalSinceReferenceDate.isFinite,
              id == nil ? entries.count == 1 : entries.count > 1,
              ArchiveEntry.namesAreDistinct(entries.map(\.fileName)) else { throw ArchiveError.archiveDamaged }
        if let groupedChildFolder {
            guard id != nil, entries.count <= ArchiveTransferBatch.maximumFiles,
                  let main = entries.first?.fileName, main.hasSuffix(".jsonl"),
                  SessionIndex.geminiMainSessionPrefix(main) == String(groupedChildFolder.prefix(8)),
                  entries.dropFirst().allSatisfy({ entry in
                      let name = entry.fileName
                      guard name.hasSuffix(".jsonl"), let id = UUID(uuidString: String(name.dropLast(6))) else { return false }
                      return id != geminiParentID && name == id.uuidString.lowercased() + ".jsonl"
                  }), entries.allSatisfy({ $0.permissions == nil && $0.createdSeconds == nil && $0.quarantine == nil }) else {
                throw ArchiveError.archiveDamaged
            }
        }
        return try entries.reduce(0) { total, entry in
            try entry.validate()
            let (combined, overflow) = total.addingReportingOverflow(entry.bytes)
            guard !overflow else { throw ArchiveError.archiveDamaged }
            return combined
        }
    }

    func receipt(url: URL) throws -> ArchiveReceipt {
        ArchiveReceipt(url: url, fileNames: entries.map(\.fileName), groupedChildFolder: groupedChildFolder,
                       bytes: try validatedTotalBytes(), archivedAt: archivedAt)
    }
}

private final class ArchiveDescriptor {
    let raw: Int32

    init(_ raw: Int32) throws {
        guard raw >= 0 else { throw ArchiveError.inaccessible }
        self.raw = raw
    }

    deinit { close(raw) }

    func version() throws -> LiveFileVersion {
        var metadata = stat()
        guard fstat(raw, &metadata) == 0 else { throw ArchiveError.inaccessible }
        return LiveFileVersion(metadata)
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var written = 0
            while written < buffer.count {
                let count = Darwin.write(raw, base.advanced(by: written), buffer.count - written)
                if count < 0, errno == EINTR { continue }
                if count < 0 { throw ArchiveError.writeFailure(errno) }
                guard count > 0 else { throw ArchiveError.writeFailed }
                written += count
            }
        }
    }

    func sync() throws {
        guard fsync(raw) == 0 else { throw ArchiveError.writeFailure(errno) }
    }

    func fullSync() throws {
        guard fcntl(raw, F_FULLFSYNC) == 0 else {
            throw ArchiveError.writeFailure(errno, fallback: .archiveNotDurable)
        }
    }

    func lock(exclusive: Bool) throws {
        var existing = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
        guard fcntl(raw, F_GETLK, &existing) == 0, existing.l_type == Int16(F_UNLCK),
              flock(raw, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else { throw ArchiveError.transferBusy }
    }

    func checkPlainExport(at url: URL) throws -> Data? {
        let info = try version()
        let permissions = info.mode & 0o7777
        guard let format = TransferExportFormat(url: url),
              info.kind == mode_t(S_IFREG), info.isOwned, info.links == 1, info.flags == 0,
              info.group == getegid(), permissions == 0o600 || permissions == 0o644 else {
            throw ArchiveError.transferIneligible
        }
        if let acl = acl_get_fd_np(raw, ACL_TYPE_EXTENDED) {
            defer { _ = acl_free(UnsafeMutableRawPointer(acl)) }
            var entry: acl_entry_t?
            guard acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry) != 0 else {
                throw ArchiveError.transferIneligible
            }
        } else if errno != ENOENT {
            throw ArchiveError.transferIneligible
        }
        switch format {
        case .zip: try checkZIPStructure(size: info.size)
        case .tar: try checkUSTARStructure(size: info.size)
        }
        return try exportQuarantine()
    }

    private func exportQuarantine() throws -> Data? {
        let length = flistxattr(raw, nil, 0, 0)
        guard (0...8_192).contains(length) else { throw ArchiveError.transferIneligible }
        guard length > 0 else { return nil }
        var names = [UInt8](repeating: 0, count: length)
        let read = names.withUnsafeMutableBytes { flistxattr(raw, $0.baseAddress, length, 0) }
        guard read == length, names.last == 0 else { throw ArchiveError.transferIneligible }
        // macOS supplies provenance for the new file. Preserve existing download quarantine.
        let quarantine = "com.apple.quarantine"
        let attributes = names.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        guard attributes.allSatisfy({ $0 == "com.apple.provenance" || $0 == quarantine }) else {
            throw ArchiveError.transferIneligible
        }
        guard attributes.contains(quarantine) else { return nil }
        let size = fgetxattr(raw, quarantine, nil, 0, 0, 0)
        guard (1...4_096).contains(size) else { throw ArchiveError.transferIneligible }
        var data = Data(count: size)
        let copied = data.withUnsafeMutableBytes { fgetxattr(raw, quarantine, $0.baseAddress, size, 0, 0) }
        guard copied == size else { throw ArchiveError.transferIneligible }
        return data
    }

    func setQuarantine(_ value: Data) throws {
        let status = value.withUnsafeBytes {
            fsetxattr(raw, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
        }
        guard status == 0 else { throw ArchiveError.writeFailure(errno) }
    }

    func checkDigest(_ entry: ArchiveEntry, matching version: LiveFileVersion) throws {
        guard lseek(raw, 0, SEEK_SET) == 0 else { throw ArchiveError.inaccessible }
        let result = try transfer()
        guard result.digest == entry.digest, result.bytes == entry.bytes,
              try self.version() == version else { throw ArchiveError.archiveDamaged }
    }

    func setPermissions(_ permissions: mode_t) throws {
        guard fchown(raw, uid_t.max, getegid()) == 0, fchmod(raw, permissions) == 0 else {
            throw ArchiveError.writeFailure(errno)
        }
        let applied = try version()
        guard applied.isOwned, applied.group == getegid(), applied.mode & 0o7777 == permissions else {
            throw ArchiveError.permissionsNotPreserved
        }
    }

    private func checkZIPStructure(size: Int64) throws {
        let localSignature: [UInt8] = [0x50, 0x4b, 0x03, 0x04]
        let centralSignature: [UInt8] = [0x50, 0x4b, 0x01, 0x02]
        let endSignature: [UInt8] = [0x50, 0x4b, 0x05, 0x06]
        let endLength = 22
        guard size >= 30 + 46 + endLength,
              try readAt(offset: 0, count: 4) == localSignature else { throw ArchiveError.transferIneligible }
        let length = Int(min(size, 65_535 + Int64(endLength) + 20))
        let tailOffset = size - Int64(length)
        let tail = try readAt(offset: tailOffset, count: length)

        func unsigned(_ at: Int, width: Int) -> UInt32 {
            (0..<width).reduce(0) { $0 | (UInt32(tail[at + $1]) << ($1 * 8)) }
        }

        for end in stride(from: length - endLength, through: 0, by: -1) {
            guard tail[end..<end + 4].elementsEqual(endSignature),
                  end + endLength + Int(unsigned(end + 20, width: 2)) == length,
                  unsigned(end + 4, width: 4) == 0 else { continue }
            let entries = unsigned(end + 10, width: 2)
            guard entries > 0, unsigned(end + 8, width: 2) == entries else { continue }
            let directoryBytes = unsigned(end + 12, width: 4)
            let directoryOffset = unsigned(end + 16, width: 4)
            if directoryBytes == UInt32.max || directoryOffset == UInt32.max || entries == UInt16.max {
                guard end >= 20, tail[(end - 20)..<(end - 16)].elementsEqual([0x50, 0x4b, 0x06, 0x07]),
                      unsigned(end - 16, width: 4) == 0, unsigned(end - 4, width: 4) == 1 else { continue }
                return
            }
            guard directoryBytes >= 46, directoryOffset >= 30,
                  Int64(directoryOffset) + Int64(directoryBytes) <= tailOffset + Int64(end),
                  try readAt(offset: Int64(directoryOffset), count: 4) == centralSignature else { continue }
            return
        }
        throw ArchiveError.transferIneligible
    }

    private func checkUSTARStructure(size: Int64) throws {
        let recordSize = 512
        let recordBytes = Int64(recordSize)
        let maximumHeaders = 65_535
        let maximumEndPadding = 1_048_576 + 2 * recordBytes
        let magic = Array("ustar\u{0}00".utf8)
        guard size >= 3 * recordBytes, size.isMultiple(of: recordBytes) else {
            throw ArchiveError.transferIneligible
        }

        // Read headers only. The normal copy and digest verification treat every member as opaque bytes.
        var offset: Int64 = 0
        for index in 0...maximumHeaders {
            try Task.checkCancellation()
            guard size - offset >= 2 * recordBytes else { throw ArchiveError.transferIneligible }
            let header = try readAt(offset: offset, count: recordSize)
            if header.allSatisfy({ $0 == 0 }) {
                let remaining = size - offset
                guard index > 0, remaining <= maximumEndPadding,
                      try readAt(offset: offset + recordBytes, count: Int(remaining - recordBytes)).allSatisfy({ $0 == 0 }) else {
                    throw ArchiveError.transferIneligible
                }
                return
            }

            let kind = header[156]
            let isDirectory = kind == 53 // ASCII '5'
            let checksum = header[0..<148].reduce(8 * 32) { $0 + Int64($1) }
                + header[156...].reduce(0) { $0 + Int64($1) }
            guard index < maximumHeaders,
                  header[257..<265].elementsEqual(magic),
                  parseUSTAROctal(header[148..<156]) == checksum,
                  parseUSTAROctal(header[100..<108]) != nil,
                  parseUSTAROctal(header[108..<116]) != nil,
                  parseUSTAROctal(header[116..<124]) != nil,
                  let payloadBytes = parseUSTAROctal(header[124..<136]),
                  parseUSTAROctal(header[136..<148]) != nil,
                  kind == 0 || kind == 48 || (isDirectory && payloadBytes == 0),
                  header[157..<257].allSatisfy({ $0 == 0 }),
                  header[500...].allSatisfy({ $0 == 0 }),
                  hasPortableUSTARPath(in: header, directory: isDirectory) else {
                throw ArchiveError.transferIneligible
            }
            let paddedBytes = ((payloadBytes + recordBytes - 1) / recordBytes) * recordBytes
            guard paddedBytes <= size - offset - 3 * recordBytes else { throw ArchiveError.transferIneligible }
            offset += recordBytes + paddedBytes
        }
        throw ArchiveError.transferIneligible
    }

    private func parseUSTAROctal(_ field: ArraySlice<UInt8>) -> Int64? {
        let significant = field.drop(while: { $0 == 32 })
        let digits = significant.prefix(while: { (48...55).contains($0) })
        let termination = significant.dropFirst(digits.count)
        guard !digits.isEmpty, !termination.isEmpty,
              termination.allSatisfy({ $0 == 0 || $0 == 32 }) else { return nil }
        return digits.reduce(0) { $0 * 8 + Int64($1 - 48) }
    }

    private func hasPortableUSTARPath(in header: [UInt8], directory: Bool) -> Bool {
        func field(_ bytes: ArraySlice<UInt8>) -> String? {
            let characters = bytes.prefix(while: { $0 != 0 })
            guard bytes.dropFirst(characters.count).allSatisfy({ $0 == 0 }) else { return nil }
            return String(bytes: characters, encoding: .utf8)
        }

        guard let name = field(header[..<100]), !name.isEmpty,
              let prefix = field(header[345..<500]) else { return false }
        if directory, prefix.isEmpty, name == "." || name == "./" { return true }
        var path = prefix.isEmpty ? name : prefix + "/" + name
        if path.hasPrefix("./") { path.removeFirst(2) }
        if directory, path.hasSuffix("/") { path.removeLast() }
        return !path.isEmpty && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            ArchiveEntry.isSafeName(String($0)) && !$0.contains("\\") && !$0.contains(":")
        }
    }

    private func readAt(offset: Int64, count: Int) throws -> [UInt8] {
        var data = [UInt8](repeating: 0, count: count)
        let read = data.withUnsafeMutableBytes { pread(raw, $0.baseAddress, count, off_t(offset)) }
        guard read == count else { throw ArchiveError.transferIneligible }
        return data
    }

    func setModifiedTime(seconds: Int64, nanoseconds: Int64) throws {
        var times = [
            timespec(tv_sec: Int(seconds), tv_nsec: Int(nanoseconds)),
            timespec(tv_sec: Int(seconds), tv_nsec: Int(nanoseconds))
        ]
        guard futimens(raw, &times) == 0 else { throw ArchiveError.writeFailure(errno) }
    }

    func setCreatedTime(seconds: Int64, nanoseconds: Int64) throws {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
        var time = timespec(tv_sec: Int(seconds), tv_nsec: Int(nanoseconds))
        guard fsetattrlist(raw, &attributes, &time, MemoryLayout.size(ofValue: time), 0) == 0 else {
            throw ArchiveError.writeFailure(errno)
        }
    }

    func readSmall(maximumSize: Int) throws -> Data {
        let expected = try version()
        guard (0...Int64(maximumSize)).contains(expected.size) else { throw ArchiveError.archiveDamaged }
        var contents = Data()
        while contents.count < expected.size {
            let chunk = try readChunk(capacity: Int(expected.size) - contents.count)
            guard !chunk.isEmpty else { throw ArchiveError.archiveDamaged }
            contents.append(chunk)
        }
        guard try version() == expected else { throw ArchiveError.archiveDamaged }
        return contents
    }

    func transfer(to destination: ArchiveDescriptor? = nil) throws -> (digest: String, bytes: Int64) {
        var hash = SHA256()
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            let chunk = try readChunk(capacity: 256 * 1_024)
            if chunk.isEmpty { break }
            hash.update(data: chunk)
            try destination?.write(chunk)
            let (progress, overflow) = total.addingReportingOverflow(Int64(chunk.count))
            guard !overflow else { throw ArchiveError.archiveDamaged }
            total = progress
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, total)
    }

    private func readChunk(capacity: Int) throws -> Data {
        var buffer = Data(count: capacity)
        let count = buffer.withUnsafeMutableBytes { ptr -> Int in
            var count: Int
            repeat { count = Darwin.read(raw, ptr.baseAddress, ptr.count) } while count < 0 && errno == EINTR
            return count
        }
        guard count >= 0 else { throw ArchiveError.inaccessible }
        buffer.count = count
        return buffer
    }
}

private struct ArchiveDirectory {
    private static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private let file: ArchiveDescriptor

    init(_ url: URL, rejectingAncestors: [LiveFileVersion] = []) throws {
        let names = Array(url.pathComponents.dropFirst())
        guard url.isFileURL, url.path.hasPrefix("/"),
              !names.contains("..") else { throw ArchiveError.inaccessible }
        // macOS may return its standard temporary directory as /var or /tmp.
        let components = names.first == "var" || names.first == "tmp" ? ["private"] + names : names
        var parent = try ArchiveDescriptor(Darwin.open("/", Self.flags))
        for component in components {
            parent = try ArchiveDescriptor(openat(parent.raw, component, Self.flags))
            if !rejectingAncestors.isEmpty {
                let version = try parent.version()
                guard !rejectingAncestors.contains(where: { version.sameIdentity(as: $0) }) else {
                    throw ArchiveError.inaccessible
                }
            }
        }
        file = parent
    }

    private init(_ file: ArchiveDescriptor) { self.file = file }

    func version() throws -> LiveFileVersion { try file.version() }

    func entry(_ name: String) throws -> LiveFileVersion? {
        var metadata = stat()
        guard fstatat(file.raw, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw ArchiveError.inaccessible
        }
        return LiveFileVersion(metadata)
    }

    func names() throws -> [String] {
        let listing = openat(file.raw, ".", Self.flags)
        guard listing >= 0 else { throw ArchiveError.transferRecoveryChanged }
        guard let stream = fdopendir(listing) else {
            close(listing)
            throw ArchiveError.transferRecoveryChanged
        }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw ArchiveError.transferRecoveryChanged }
                return names
            }
            let count = Int(entry.pointee.d_namlen)
            guard (1...Int(NAME_MAX)).contains(count), let name = withUnsafePointer(to: &entry.pointee.d_name, {
                $0.withMemoryRebound(to: UInt8.self, capacity: count) {
                    String(bytes: UnsafeBufferPointer(start: $0, count: count), encoding: .utf8)
                }
            }) else { throw ArchiveError.transferRecoveryChanged }
            if name == "." || name == ".." { continue }
            guard names.count < 4_096 else { throw ArchiveError.transferRecoveryChanged }
            names.append(name)
        }
    }

    func readFile(_ name: String) throws -> ArchiveDescriptor {
        guard let expected = try entry(name), expected.kind == mode_t(S_IFREG) else {
            throw ArchiveError.inaccessible
        }
        let source = try ArchiveDescriptor(openat(file.raw, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
        guard try source.version() == expected else { throw ArchiveError.sourceChanged }
        return source
    }

    func createFile(_ name: String) throws -> ArchiveDescriptor {
        let descriptor = openat(file.raw, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            if errno == EEXIST { throw ArchiveError.nameTaken }
            throw ArchiveError.writeFailure(errno, fallback: .inaccessible)
        }
        return try ArchiveDescriptor(descriptor)
    }

    func createFolder(_ name: String) throws -> ArchiveDirectory {
        guard mkdirat(file.raw, name, 0o700) == 0 else { throw ArchiveError.writeFailure(errno) }
        return ArchiveDirectory(try ArchiveDescriptor(openat(file.raw, name, Self.flags)))
    }

    func childFolder(_ name: String) throws -> ArchiveDirectory? {
        guard let expected = try entry(name) else { return nil }
        guard expected.kind == mode_t(S_IFDIR) else { throw ArchiveError.inaccessible }
        let child = try ArchiveDirectory(ArchiveDescriptor(openat(file.raw, name, Self.flags)))
        guard try child.version().sameIdentity(as: expected) else { throw ArchiveError.inaccessible }
        return child
    }

    func isLocalVolume() throws -> Bool {
        var metadata = statfs()
        guard fstatfs(file.raw, &metadata) == 0 else { throw ArchiveError.inaccessible }
        return metadata.f_flags & UInt32(MNT_LOCAL) != 0
    }

    func isExFAT() throws -> Bool {
        var metadata = statfs()
        guard fstatfs(file.raw, &metadata) == 0 else { throw ArchiveError.inaccessible }
        return withUnsafeBytes(of: &metadata.f_fstypename) {
            $0.prefix(while: { $0 != 0 }).elementsEqual("exfat".utf8)
        }
    }

    func exclusively<Value>(_ operation: () throws -> Value) throws -> Value {
        guard flock(file.raw, LOCK_EX | LOCK_NB) == 0 else { throw ArchiveError.transferBusy }
        defer { _ = flock(file.raw, LOCK_UN) }
        return try operation()
    }

    func sync() throws { try file.sync() }

    func publish(_ temporary: String, as name: String, matching version: LiveFileVersion) throws {
        guard try entry(temporary)?.sameIdentity(as: version) == true else { throw ArchiveError.writeFailed }
        guard renameatx_np(file.raw, temporary, file.raw, name, UInt32(RENAME_EXCL)) == 0 else {
            throw ArchiveError.moveFailure(errno)
        }
    }

    func move(_ name: String, to destination: ArchiveDirectory, as newName: String, matching version: LiveFileVersion) throws {
        guard try entry(name) == version else { throw ArchiveError.sourceChanged }
        guard renameatx_np(file.raw, name, destination.file.raw, newName, UInt32(RENAME_EXCL)) == 0 else {
            throw ArchiveError.moveFailure(errno)
        }
    }

    func remove(_ name: String, matching version: LiveFileVersion? = nil) throws {
        if let version, try entry(name) != version { throw ArchiveError.transferRecoveryChanged }
        guard unlinkat(file.raw, name, 0) == 0 else { throw ArchiveError.writeFailure(errno) }
    }

    func discard(_ name: String, matching version: LiveFileVersion? = nil) {
        if let version, (try? entry(name)?.sameIdentity(as: version)) != true { return }
        _ = unlinkat(file.raw, name, 0)
    }

    func discardFolder(_ name: String, matching directory: ArchiveDirectory) {
        guard let expected = try? directory.version(),
              (try? entry(name)?.sameIdentity(as: expected)) == true else { return }
        _ = unlinkat(file.raw, name, AT_REMOVEDIR)
    }
}

enum ArchiveError: LocalizedError, Equatable {
    case inaccessible, externalVolumeRequired, sourceChanged, archiveDamaged, writeFailed, nameTaken
    case insufficientSpace, readOnlyDisk, safeMoveUnsupported, permissionsNotPreserved
    case duplicateNames, metadataTooLarge
    case transferIneligible, portableVolumeCopyOnly, transferOccupied, transferExpired, transferBusy, transferRecoveryChanged
    case archiveNotDurable

    static func writeFailure(_ code: Int32, fallback: ArchiveError = .writeFailed) -> ArchiveError {
        switch code {
        case ENOSPC, EDQUOT: .insufficientSpace
        case EROFS: .readOnlyDisk
        default: fallback
        }
    }

    static func moveFailure(_ code: Int32) -> ArchiveError {
        if code == EEXIST { return .nameTaken }
        if [ENOTSUP, EOPNOTSUPP, ENOSYS].contains(code) { return .safeMoveUnsupported }
        return writeFailure(code)
    }

    var errorDescription: String? {
        switch self {
        case .inaccessible: L10n.text("The selected file or folder could not be opened safely.")
        case .externalVolumeRequired: L10n.text("Choose a folder on a different external drive.")
        case .sourceChanged: L10n.text("The original file changed before the archive could be verified.")
        case .archiveDamaged: L10n.text("This archive is incomplete, unsupported, or damaged.")
        case .writeFailed: L10n.text("The copy could not be saved. Check the available space and permissions.")
        case .insufficientSpace: L10n.text("The disk ran out of space. Free some space or choose another destination.")
        case .readOnlyDisk: L10n.text("The disk is read-only. Choose a destination that allows writing.")
        case .safeMoveUnsupported: L10n.text("This disk cannot save files without risking an overwrite. Choose another destination.")
        case .permissionsNotPreserved: L10n.text("This destination cannot preserve the original file permissions. Choose another folder.")
        case .nameTaken: L10n.text("That destination already exists. Its contents were kept.")
        case .duplicateNames: L10n.text("Some selected files have the same name. Archive them separately.")
        case .metadataTooLarge: L10n.text("This selection has too many file details. Choose fewer files.")
        case .transferIneligible, .portableVolumeCopyOnly: L10n.text("This file or location supports saving a copy only.")
        case .transferOccupied: L10n.text("Resolve the transfer already in Recovery before starting another.")
        case .transferExpired: L10n.text("This transfer preview is no longer available.")
        case .transferBusy: L10n.text("A selected file or Recovery is busy. Close the file and try again.")
        case .transferRecoveryChanged: L10n.text("The original in Recovery has changed and needs review.")
        case .archiveNotDurable: L10n.text("The external drive could not verify the archive was written to disk.")
        }
    }
}

/// The regular-file format keeps the existing manifest fields, while replacing a directory's
/// publish step with an exclusive file creation and a checked end-of-file record.
private struct PortableArchive {
    private static let headerMagic = Data("ASMARC3\n".utf8)
    private static let footerMagic = Data("ASMEND3\n".utf8)
    private static let nonceLength = 16
    private static let digestLength = 32
    private static let headerLength = 24
    private static let footerLength = 72
    private static let readSize = 256 * 1_024

    let manifest: ArchiveManifest
    private let url: URL
    private let parentStamp: LiveFileVersion
    private let file: ArchiveDescriptor
    private let stamp: LiveFileVersion
    private let payloadOffsets: [Int64]

    static func create(
        from sources: [ArchiveSource], in destination: ArchiveDirectory, url: URL,
        geminiParentID: UUID?, verifyMembership: () throws -> Void, recheckDestination: () throws -> Void
    ) throws -> ArchiveReceipt {
        guard !sources.isEmpty, sources.count <= ArchiveTransferBatch.maximumFiles else {
            throw ArchiveError.metadataTooLarge
        }
        try Task.checkCancellation()
        try recheckDestination()
        let id = UUID()
        let nonce = nonceBytes(id)
        // The exclusive open binds writes to a newly created inode. A partial file may be
        // visible, but a missing or invalid footer never counts as a restorable archive.
        let output = try destination.createFile(url.lastPathComponent)
        var footerWritten = false
        defer {
            // Release pre-commit space on the inode we created, even if its name was replaced.
            if !footerWritten { _ = ftruncate(output.raw, 0) }
        }
        try output.write(headerMagic + nonce)
        let entries = try sources.map { source in
            try Task.checkCancellation()
            let parent = try ArchiveDirectory(source.url.deletingLastPathComponent())
            let input = try parent.readFile(source.url.lastPathComponent)
            guard source.version.size >= 0, try input.version() == source.version else { throw ArchiveError.sourceChanged }
            let copied = try stream(input, from: 0, length: source.version.size, to: output)
            guard copied.bytes == source.version.size, try input.version() == source.version else {
                throw ArchiveError.sourceChanged
            }
            return ArchiveEntry(
                fileName: source.url.lastPathComponent, bytes: copied.bytes, digest: copied.digest,
                modifiedSeconds: Int64(source.version.modifiedSeconds),
                modifiedNanoseconds: Int64(source.version.modifiedNanoseconds),
                permissions: nil, createdSeconds: nil, createdNanoseconds: nil, quarantine: nil
            )
        }
        let manifest = ArchiveManifest(entries: entries, id: entries.count > 1 ? id : nil, geminiParentID: geminiParentID)
        let payloadLength = try manifest.validatedTotalBytes()
        let metadata = try JSONEncoder().encode(manifest)
        guard metadata.count <= ArchiveManifest.maximumMetadataBytes else { throw ArchiveError.metadataTooLarge }
        let (manifestOffset, offsetOverflow) = Int64(headerLength).addingReportingOverflow(payloadLength)
        let (fileLength, lengthOverflow) = manifestOffset.addingReportingOverflow(Int64(metadata.count + footerLength))
        guard !offsetOverflow, !lengthOverflow else { throw ArchiveError.metadataTooLarge }

        try output.write(metadata)
        try output.sync()
        for source in sources {
            try Task.checkCancellation()
            try source.verify()
        }
        try recheckDestination()
        try verifyMembership()
        try Task.checkCancellation()
        var footer = footerMagic + nonce
        appendWord(UInt64(manifestOffset), to: &footer)
        appendWord(UInt64(metadata.count), to: &footer)
        footer.append(contentsOf: SHA256.hash(data: metadata))
        // No rename, replacement or removal is used for the final name. If
        // verification cannot finish, a subsequent open can assess the file independently.
        try output.write(footer)
        footerWritten = true
        try output.sync()
        try destination.sync()
        try output.fullSync()
        let written = try output.version()
        guard written.size == fileLength else { throw ArchiveError.archiveDamaged }

        try recheckDestination()
        let reopened = try open(url)
        guard reopened.stamp == written, reopened.manifest.entries == manifest.entries,
              reopened.manifest.id == manifest.id, reopened.manifest.archivedAt == manifest.archivedAt,
              reopened.manifest.geminiParentID == manifest.geminiParentID else {
            throw ArchiveError.archiveDamaged
        }
        try reopened.verify()
        try recheckDestination()
        try reopened.checkAttached()
        return try reopened.manifest.receipt(url: url)
    }

    static func open(_ url: URL) throws -> PortableArchive {
        guard url.pathExtension == "asmarchive" else { throw ArchiveError.archiveDamaged }
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        let parentStamp = try parent.version()
        let file = try parent.readFile(url.lastPathComponent)
        let stamp = try file.version()
        guard stamp.links == 1, stamp.size > Int64(headerLength + footerLength) else { throw ArchiveError.archiveDamaged }
        let footerOffset = stamp.size - Int64(footerLength)
        let header = try read(file, offset: 0, count: headerLength)
        let footer = try read(file, offset: footerOffset, count: footerLength)
        let nonce = header.suffix(nonceLength)
        let nonceOffset = footerMagic.count
        let lengthsOffset = nonceOffset + nonceLength
        guard header.starts(with: headerMagic), footer.starts(with: footerMagic),
              footer[nonceOffset..<lengthsOffset].elementsEqual(nonce),
              let manifestOffset = Int64(exactly: word(footer, at: lengthsOffset)),
              manifestOffset >= Int64(headerLength), manifestOffset < footerOffset,
              let manifestLength = Int(exactly: word(footer, at: lengthsOffset + 8)),
              (1...ArchiveManifest.maximumMetadataBytes).contains(manifestLength),
              Int64(manifestLength) == footerOffset - manifestOffset else { throw ArchiveError.archiveDamaged }

        let metadata = try read(file, offset: manifestOffset, count: manifestLength)
        guard footer.suffix(digestLength).elementsEqual(SHA256.hash(data: metadata)),
              let manifest = try? JSONDecoder().decode(ArchiveManifest.self, from: metadata),
              manifest.entries.count <= ArchiveTransferBatch.maximumFiles,
              manifest.entries.allSatisfy({ entry in
                  entry.permissions == nil && entry.createdSeconds == nil && entry.createdNanoseconds == nil && entry.quarantine == nil
              }),
              try manifest.validatedTotalBytes() == manifestOffset - Int64(headerLength),
              manifest.id.map({ nonce.elementsEqual(nonceBytes($0)) }) != false else { throw ArchiveError.archiveDamaged }

        // The validated nonnegative sizes sum exactly to the manifest boundary.
        var offset = Int64(headerLength)
        let offsets = manifest.entries.map { entry in
            let start = offset
            offset += entry.bytes
            return start
        }
        let archive = PortableArchive(manifest: manifest, url: url, parentStamp: parentStamp,
                                      file: file, stamp: stamp, payloadOffsets: offsets)
        try archive.checkAttached()
        return archive
    }

    func verify() throws {
        for index in manifest.entries.indices {
            _ = try streamPayload(index, to: nil)
        }
        try checkAttached()
    }

    func streamPayload(_ index: Int, to output: ArchiveDescriptor?) throws -> (digest: String, bytes: Int64) {
        try Task.checkCancellation()
        guard manifest.entries.indices.contains(index), try file.version() == stamp else {
            throw ArchiveError.archiveDamaged
        }
        let entry = manifest.entries[index]
        let result = try Self.stream(file, from: payloadOffsets[index], length: entry.bytes, to: output)
        guard result.digest == entry.digest, try file.version() == stamp else { throw ArchiveError.archiveDamaged }
        return result
    }

    private static func stream(
        _ file: ArchiveDescriptor, from offset: Int64, length: Int64, to output: ArchiveDescriptor?
    ) throws -> (digest: String, bytes: Int64) {
        var transferred: Int64 = 0
        var hash = SHA256()
        while transferred < length {
            try Task.checkCancellation()
            let count = Int(min(Int64(readSize), length - transferred))
            let data = try read(file, offset: offset + transferred, count: count)
            hash.update(data: data)
            try output?.write(data)
            transferred += Int64(count)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, transferred)
    }

    func checkAttached() throws {
        let parent = try ArchiveDirectory(url.deletingLastPathComponent())
        guard try parent.version().sameIdentity(as: parentStamp),
              try parent.entry(url.lastPathComponent) == stamp, try file.version() == stamp else {
            throw ArchiveError.archiveDamaged
        }
    }

    private static func read(_ file: ArchiveDescriptor, offset: Int64, count: Int) throws -> Data {
        var buffer = Data(count: count)
        try buffer.withUnsafeMutableBytes { bytes in
            var completed = 0
            while completed < count {
                try Task.checkCancellation()
                let read = pread(file.raw, bytes.baseAddress?.advanced(by: completed), count - completed,
                                 offset + Int64(completed))
                if read < 0, errno == EINTR { continue }
                guard read > 0 else { throw ArchiveError.archiveDamaged }
                completed += read
            }
        }
        return buffer
    }

    private static func nonceBytes(_ id: UUID) -> Data {
        var bytes = id.uuid
        return withUnsafeBytes(of: &bytes) { Data($0) }
    }

    private static func appendWord(_ value: UInt64, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func word(_ data: Data, at offset: Int) -> UInt64 {
        data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    }
}
