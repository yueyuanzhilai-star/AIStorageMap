import Darwin
import Foundation

public enum SampleCacheID: String, CaseIterable, Hashable, Sendable {
    case previewImages
    case renderThumbnails

    fileprivate var fileName: String {
        switch self {
        case .previewImages: "preview-images.cache"
        case .renderThumbnails: "render-thumbnails.cache"
        }
    }

    fileprivate var displayName: String {
        switch self {
        case .previewImages: L10n.text("Preview Image Cache")
        case .renderThumbnails: L10n.text("Thumbnail Cache")
        }
    }

    fileprivate var byteCount: Int {
        switch self {
        case .previewImages: 4 * 1_024 * 1_024
        case .renderThumbnails: 2 * 1_024 * 1_024
        }
    }

    fileprivate func regenerate() -> Data {
        // A fixed recipe generates reproducible, non-sparse sample bytes.
        var word: UInt64 = self == .previewImages ? 0x5AFD67E9285B09F9 : 0xEA231D74BC95168D
        var data = Data(count: byteCount)
        data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for index in stride(from: 0, to: bytes.count, by: 8) {
                word ^= word << 13
                word ^= word >> 7
                word ^= word << 17
                var value = word
                for offset in 0..<8 {
                    bytes[index + offset] = UInt8(truncatingIfNeeded: value)
                    value >>= 8
                }
            }
        }
        return data
    }
}

public struct SampleCacheCandidate: Identifiable, Sendable {
    public let id: SampleCacheID
    public let name: String
    public let allocatedBytes: Int64
}

public struct SampleCleanupPlan: Sendable {
    public let candidates: [SampleCacheCandidate]
    public let estimatedBytes: Int64
    fileprivate let token: UUID
}

public struct SampleCleanupResult: Sendable {
    public let removedCount: Int
    public let estimatedBytes: Int64
    public let remainingRestoreCount: Int
    public let notice: String?
}

public struct SampleRestoreResult: Sendable {
    public let restoredCount: Int
    public let remainingRestoreCount: Int
    public let notice: String?
}

/// Exercises cleanup only on fixtures this session generates in a new private temporary directory.
public actor SampleCleanupLab {
    // Exposed internally to let tests verify that operations touch only the expected sample files.
    nonisolated let sampleDirectory: URL
    private let directory: PrivateSampleDirectory
    private var originals: [SampleCacheID: SampleFileVersion]
    private var removed: Set<SampleCacheID> = []
    private var pending: Pending?

    public init() throws {
        let directory = try PrivateSampleDirectory()
        var originals: [SampleCacheID: SampleFileVersion] = [:]
        for id in SampleCacheID.allCases {
            originals[id] = try directory.createCache(id)
        }
        _ = try directory.writeNew(Data("受保护的演练资料。\n".utf8), as: "protected-note.txt")
        sampleDirectory = directory.url
        self.directory = directory
        self.originals = originals
    }

    public func candidates() throws -> [SampleCacheCandidate] {
        try directory.validate()
        return SampleCacheID.allCases.compactMap { id in
            guard let original = originals[id],
                  (try? directory.verify(id, matching: original)) != nil else { return nil }
            return candidate(id, with: original)
        }
    }

    public func preview(selected: Set<SampleCacheID>) throws -> SampleCleanupPlan {
        pending = nil
        try directory.validate()
        guard !selected.isEmpty else { throw SampleCleanupError.noSelection }
        let items = try SampleCacheID.allCases.filter(selected.contains).map { id in
            guard let original = originals[id] else { throw SampleCleanupError.sampleChanged }
            _ = try directory.verify(id, matching: original)
            return SelectedCache(id: id, version: original)
        }
        let token = UUID()
        pending = Pending(token: token, items: items)
        let candidates = items.map { candidate($0.id, with: $0.version) }
        return SampleCleanupPlan(
            candidates: candidates,
            estimatedBytes: candidates.reduce(0) { $0 + $1.allocatedBytes },
            token: token
        )
    }

    public func confirm(_ plan: SampleCleanupPlan) throws -> SampleCleanupResult {
        guard let pending, pending.token == plan.token else { throw SampleCleanupError.previewExpired }
        self.pending = nil
        try directory.validate()
        // Validate the whole selection before removing any file.
        for item in pending.items {
            _ = try directory.verify(item.id, matching: item.version)
        }

        var removedCount = 0
        var estimatedBytes: Int64 = 0
        var notice: String?
        for item in pending.items {
            do {
                try directory.remove(item.id, matching: item.version)
            } catch {
                guard removedCount > 0 else { throw error }
                notice = L10n.text("Practice paused. Cleared samples can still be restored. %@", error.localizedDescription)
                break
            }
            originals.removeValue(forKey: item.id)
            removed.insert(item.id)
            removedCount += 1
            estimatedBytes += item.version.allocatedBytes
        }

        return SampleCleanupResult(
            removedCount: removedCount,
            estimatedBytes: estimatedBytes,
            remainingRestoreCount: removed.count,
            notice: notice
        )
    }

    public func restore() throws -> SampleRestoreResult {
        pending = nil
        try directory.validate()
        var restoredCount = 0
        var notice: String?
        for id in SampleCacheID.allCases where removed.contains(id) {
            do {
                originals[id] = try directory.createCache(id)
                removed.remove(id)
                restoredCount += 1
            } catch {
                notice = error.localizedDescription
            }
        }
        return SampleRestoreResult(
            restoredCount: restoredCount,
            remainingRestoreCount: removed.count,
            notice: notice
        )
    }

    private func candidate(_ id: SampleCacheID, with version: SampleFileVersion) -> SampleCacheCandidate {
        SampleCacheCandidate(id: id, name: id.displayName, allocatedBytes: version.allocatedBytes)
    }

    private struct SelectedCache {
        let id: SampleCacheID
        let version: SampleFileVersion
    }

    private struct Pending {
        let token: UUID
        let items: [SelectedCache]
    }
}

private struct SampleFileVersion: Equatable {
    let device: dev_t
    let inode: ino_t
    let length: Int64
    let allocatedBytes: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init?(_ metadata: stat) {
        let (allocatedBytes, overflow) = metadata.st_blocks.multipliedReportingOverflow(by: 512)
        guard (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_nlink == 1, metadata.st_uid == geteuid(),
              !overflow, allocatedBytes >= 0 else { return nil }
        device = metadata.st_dev
        inode = metadata.st_ino
        length = metadata.st_size
        self.allocatedBytes = allocatedBytes
        modifiedSeconds = metadata.st_mtimespec.tv_sec
        modifiedNanoseconds = metadata.st_mtimespec.tv_nsec
        changedSeconds = metadata.st_ctimespec.tv_sec
        changedNanoseconds = metadata.st_ctimespec.tv_nsec
    }
}

private final class PrivateSampleDirectory: Sendable {
    let url: URL
    private let descriptor: Int32
    private let device: dev_t
    private let inode: ino_t

    init() throws {
        guard let temporary = realpath(FileManager.default.temporaryDirectory.path, nil) else {
            throw SampleCleanupError.directoryUnavailable
        }
        defer { free(temporary) }

        let parent = URL(fileURLWithPath: String(cString: temporary), isDirectory: true)
        var template = Array(parent.appendingPathComponent("AIStorageMap-Lab.XXXXXX").path.utf8CString)
        let path = template.withUnsafeMutableBufferPointer { name -> String? in
            guard let base = name.baseAddress, mkdtemp(base) != nil else { return nil }
            return String(cString: base)
        }
        guard let path else { throw SampleCleanupError.directoryUnavailable }
        let descriptor = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw SampleCleanupError.directoryUnavailable }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, Self.isPrivateDirectory(metadata) else {
            Darwin.close(descriptor)
            throw SampleCleanupError.directoryUnavailable
        }
        self.descriptor = descriptor
        url = URL(fileURLWithPath: path, isDirectory: true)
        device = metadata.st_dev
        inode = metadata.st_ino
    }

    deinit {
        Darwin.close(descriptor)
    }

    func validate() throws {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0, Self.isPrivateDirectory(metadata),
              metadata.st_dev == device, metadata.st_ino == inode else {
            throw SampleCleanupError.directoryUnavailable
        }
    }

    func createCache(_ id: SampleCacheID) throws -> SampleFileVersion {
        let version = try writeNew(id.regenerate(), as: id.fileName)
        return try verify(id, matching: version)
    }

    func verify(_ id: SampleCacheID, matching version: SampleFileVersion) throws -> SampleFileVersion {
        guard version.length == id.byteCount,
              versionAtName(id.fileName) == version else { throw SampleCleanupError.sampleChanged }

        let file = openat(descriptor, id.fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw SampleCleanupError.sampleChanged }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fileVersion(file) == version,
              try handle.read(upToCount: id.byteCount + 1) == id.regenerate(),
              fileVersion(file) == version,
              versionAtName(id.fileName) == version else { throw SampleCleanupError.sampleChanged }
        return version
    }

    func remove(_ id: SampleCacheID, matching version: SampleFileVersion) throws {
        try validate()
        guard versionAtName(id.fileName) == version else { throw SampleCleanupError.sampleChanged }
        guard unlinkat(descriptor, id.fileName, 0) == 0 else { throw SampleCleanupError.removalFailed }
    }

    func writeNew(_ content: Data, as name: String) throws -> SampleFileVersion {
        try validate()
        let file = openat(
            descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600)
        )
        guard file >= 0 else {
            throw errno == EEXIST ? SampleCleanupError.nameOccupied : SampleCleanupError.writeFailed
        }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        let created = fileVersion(file)
        do {
            try handle.write(contentsOf: content)
            try handle.synchronize()
            guard let version = fileVersion(file), version.length == content.count,
                  versionAtName(name) == version else { throw SampleCleanupError.sampleChanged }
            try handle.close()
            return version
        } catch {
            try? handle.close()
            // Roll back only the newly created fixture if a write failed.
            if let created, let current = versionAtName(name),
               current.device == created.device, current.inode == created.inode {
                _ = unlinkat(descriptor, name, 0)
            }
            throw SampleCleanupError.writeFailed
        }
    }

    private func versionAtName(_ name: String) -> SampleFileVersion? {
        var metadata = stat()
        guard fstatat(descriptor, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return SampleFileVersion(metadata)
    }

    private func fileVersion(_ descriptor: Int32) -> SampleFileVersion? {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { return nil }
        return SampleFileVersion(metadata)
    }

    private static func isPrivateDirectory(_ metadata: stat) -> Bool {
        (metadata.st_mode & S_IFMT) == S_IFDIR &&
        (metadata.st_mode & 0o777) == 0o700 &&
        metadata.st_uid == geteuid()
    }
}

private enum SampleCleanupError: LocalizedError {
    case directoryUnavailable
    case noSelection
    case previewExpired
    case sampleChanged
    case nameOccupied
    case writeFailed
    case removalFailed

    var errorDescription: String? {
        switch self {
        case .directoryUnavailable: L10n.text("Cannot safely access the practice folder. Prepare the samples again.")
        case .noSelection: L10n.text("Select at least one sample cache.")
        case .previewExpired: L10n.text("This preview expired. Preview again before confirming.")
        case .sampleChanged: L10n.text("A sample changed. Check your selection and try again.")
        case .nameOccupied: L10n.text("A file already exists at the sample location. It was kept.")
        case .writeFailed: L10n.text("Could not write a sample. Check available storage and try again.")
        case .removalFailed: L10n.text("Could not clear the sample.")
        }
    }
}
