import Darwin
import Foundation

struct LiveFileVersion: Codable, Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let mode: mode_t
    let owner: uid_t
    let group: gid_t
    let flags: UInt32
    let links: nlink_t
    let size: Int64
    let blocks: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    let createdSeconds: Int
    let createdNanoseconds: Int

    init(_ metadata: stat) {
        device = metadata.st_dev
        inode = metadata.st_ino
        mode = metadata.st_mode
        owner = metadata.st_uid
        group = metadata.st_gid
        flags = metadata.st_flags
        links = metadata.st_nlink
        size = metadata.st_size
        blocks = metadata.st_blocks
        modifiedSeconds = metadata.st_mtimespec.tv_sec
        modifiedNanoseconds = metadata.st_mtimespec.tv_nsec
        changedSeconds = metadata.st_ctimespec.tv_sec
        changedNanoseconds = metadata.st_ctimespec.tv_nsec
        createdSeconds = metadata.st_birthtimespec.tv_sec
        createdNanoseconds = metadata.st_birthtimespec.tv_nsec
    }

    var kind: mode_t { mode & mode_t(S_IFMT) }
    var isOwned: Bool { owner == geteuid() && mode & 0o022 == 0 }

    func sameIdentity(as other: LiveFileVersion) -> Bool {
        device == other.device && inode == other.inode && kind == other.kind
    }

    func sameFileAfterRename(as other: LiveFileVersion) -> Bool {
        sameOwnershipAndBirth(as: other) && links == other.links && size == other.size && blocks == other.blocks &&
            modifiedSeconds == other.modifiedSeconds && modifiedNanoseconds == other.modifiedNanoseconds
    }

    func sameOwnershipAndBirth(as other: LiveFileVersion) -> Bool {
        sameIdentity(as: other) && mode == other.mode && owner == other.owner && group == other.group && flags == other.flags &&
            createdSeconds == other.createdSeconds && createdNanoseconds == other.createdNanoseconds
    }
}

/// Each operation uses a descriptor for the actual directory, never a traced symlink.
final class LiveDirectory {
    private let descriptor: Int32

    private init(_ descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    static func openPath(
        _ components: [String], under home: URL, createRecovery: Bool = false
    ) throws -> LiveDirectory? {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let fd = Darwin.open(home.path, flags)
        guard fd >= 0 else { throw LiveCleanupError.unavailable }
        var directory = LiveDirectory(fd)
        let homeVersion = try directory.version()
        guard homeVersion.isOwned else { throw LiveCleanupError.unavailable }

        for (index, name) in components.enumerated() {
            var child = try directory.childDirectory(name)
            if child == nil, createRecovery, index >= 2 {
                guard mkdirat(directory.descriptor, name, 0o700) == 0 || errno == EEXIST else {
                    throw LiveCleanupError.unavailable
                }
                child = try directory.childDirectory(name)
            }
            guard let child else { return nil }
            // The vault must remain reachable after a crash even on its first use.
            if createRecovery, index >= 2 { try directory.synchronizeDirectory() }
            directory = child
        }
        if components.last == "Cleanup Recovery" {
            guard try directory.version().mode & 0o077 == 0 else { throw LiveCleanupError.unavailable }
        }
        return directory
    }

    func version() throws -> LiveFileVersion {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { throw LiveCleanupError.unavailable }
        return LiveFileVersion(metadata)
    }

    func entry(_ name: String) throws -> LiveFileVersion? {
        var metadata = stat()
        guard fstatat(descriptor, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw LiveCleanupError.unavailable
        }
        return LiveFileVersion(metadata)
    }

    func childDirectory(_ name: String) throws -> LiveDirectory? {
        guard let expected = try entry(name) else { return nil }
        guard expected.kind == mode_t(S_IFDIR), expected.isOwned,
              expected.device == (try version().device) else { throw LiveCleanupError.unsafeContents }
        let fd = openat(descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw LiveCleanupError.changed }
        let child = LiveDirectory(fd)
        let opened = try child.version()
        guard opened.sameIdentity(as: expected), opened.isOwned else { throw LiveCleanupError.changed }
        return child
    }

    func names() throws -> [String] {
        let listing = openat(descriptor, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard listing >= 0 else { throw LiveCleanupError.unavailable }
        guard let stream = fdopendir(listing) else {
            close(listing)
            throw LiveCleanupError.unavailable
        }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw LiveCleanupError.unavailable }
                return names.sorted()
            }
            let count = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: count) {
                    String(bytes: UnsafeBufferPointer(start: $0, count: count), encoding: .utf8)
                }
            }
            guard let name else { throw LiveCleanupError.unsafeContents }
            if name == "." || name == ".." { continue }
            guard names.count < 40_000 else { throw LiveCleanupError.unsafeContents }
            names.append(name)
        }
    }

    func verifyHeader(
        _ name: String, matching expected: LiveFileVersion, bytes: [UInt8], offset: off_t, checkFileLocks: Bool
    ) throws {
        try withValidatedFile(name, matching: expected, checkFileLocks: checkFileLocks) { file in
            guard try Self.read(file, offset: offset, count: bytes.count).elementsEqual(bytes) else {
                throw LiveCleanupError.unsafeContents
            }
        }
    }

    func withValidatedFile<Result>(
        _ name: String, matching expected: LiveFileVersion, checkFileLocks: Bool,
        _ body: (Int32) throws -> Result
    ) throws -> Result {
        let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw LiveCleanupError.changed }
        defer { close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, LiveFileVersion(metadata) == expected else {
            throw LiveCleanupError.changed
        }
        if checkFileLocks {
            // Check both Unix advisory-lock APIs while holding the validated open file.
            var fileLock = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
            guard fcntl(fd, F_GETLK, &fileLock) == 0, fileLock.l_type == Int16(F_UNLCK) else {
                throw LiveCleanupError.cacheInUse
            }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw LiveCleanupError.cacheInUse }
        }
        let result = try body(fd)
        guard fstat(fd, &metadata) == 0, LiveFileVersion(metadata) == expected,
              try entry(name) == expected else { throw LiveCleanupError.changed }
        return result
    }

    static func read(_ file: Int32, offset: off_t, count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { buffer in
            var filled = 0
            while filled < buffer.count {
                let amount = pread(file, buffer.baseAddress?.advanced(by: filled), buffer.count - filled, offset + off_t(filled))
                if amount < 0, errno == EINTR { continue }
                guard amount > 0 else { throw LiveCleanupError.unsafeContents }
                filled += amount
            }
        }
        return data
    }

    func exclusively<Result>(_ body: () throws -> Result) throws -> Result {
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw LiveCleanupError.busy }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    func readHistoryFile(_ name: String, maxSize: Int) throws -> Data? {
        guard let expected = try historyFile(name) else { return nil }
        guard expected.size <= maxSize else { throw CleanupHistoryError.unavailable }
        let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw CleanupHistoryError.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, LiveFileVersion(metadata) == expected else {
            throw CleanupHistoryError.unavailable
        }
        let data = try handle.read(upToCount: maxSize + 1) ?? Data()
        guard data.count == expected.size, fstat(fd, &metadata) == 0, LiveFileVersion(metadata) == expected,
              try entry(name) == expected else {
            throw CleanupHistoryError.unavailable
        }
        return data
    }

    func replaceHistoryFile(_ name: String, with data: Data) throws {
        let expected = try historyFile(name)
        let temporary = ".cleanup-history-\(UUID().uuidString)"
        let fd = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CleanupHistoryError.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            var opened = stat()
            if fstat(fd, &opened) == 0,
               let current = try? entry(temporary), current.sameIdentity(as: LiveFileVersion(opened)) {
                _ = unlinkat(descriptor, temporary, 0)
            }
            try? handle.close()
        }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, try entry(temporary) == LiveFileVersion(metadata),
              try historyFile(name) == expected else {
            throw CleanupHistoryError.unavailable
        }
        let flags: UInt32 = expected == nil ? UInt32(RENAME_EXCL) : 0
        guard renameatx_np(descriptor, temporary, descriptor, name, flags) == 0 else {
            throw CleanupHistoryError.unavailable
        }
    }

    func synchronizeDirectory() throws {
        guard fsync(descriptor) == 0 else { throw LiveCleanupError.unavailable }
    }

    private func historyFile(_ name: String) throws -> LiveFileVersion? {
        guard let file = try entry(name) else { return nil }
        guard file.kind == mode_t(S_IFREG), file.mode & 0o077 == 0, file.isOwned,
              file.links == 1, file.size >= 0 else { throw CleanupHistoryError.unavailable }
        return file
    }

    func move(_ name: String, matching expected: LiveFileVersion, to target: LiveDirectory, as newName: String) throws {
        guard expected.device == (try target.version().device), try entry(name) == expected else {
            throw LiveCleanupError.changed
        }
        guard renameatx_np(descriptor, name, target.descriptor, newName, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw LiveCleanupError.changed }
            throw LiveCleanupError.unavailable
        }
        guard try target.entry(newName)?.sameIdentity(as: expected) == true else {
            // If the final directory entry raced the rename, put it back without replacing anything.
            _ = renameatx_np(target.descriptor, newName, descriptor, name, UInt32(RENAME_EXCL))
            throw LiveCleanupError.changed
        }
    }

    func removeFile(_ name: String, matching expected: LiveFileVersion) throws {
        guard try entry(name) == expected else { throw LiveCleanupError.changed }
        guard unlinkat(descriptor, name, 0) == 0 else { throw LiveCleanupError.unavailable }
    }

    func removeDirectory(_ name: String, matching expected: LiveFileVersion) throws {
        guard try entry(name)?.sameIdentity(as: expected) == true else { throw LiveCleanupError.changed }
        guard unlinkat(descriptor, name, AT_REMOVEDIR) == 0 else { throw LiveCleanupError.unavailable }
    }
}

struct LiveCacheSnapshot: Equatable, Sendable {
    enum Layout: Equatable {
        case simple, primaryEntry, shaderBlocks, indexedShaders
    }

    private struct File: Equatable, Sendable {
        let name: String
        let version: LiveFileVersion
    }

    struct RecoveryReceipt: Codable, Sendable {
        static let maximumBytes = 24 * 1_048_576
        static let legacyMaximumBytes = 1_048_576
        let version: Int?
        let target: LiveCleanupTarget?
        let root: LiveFileVersion
        let files: [String: LiveFileVersion]
        let indexDirectory: LiveFileVersion?
        let indexFiles: [String: LiveFileVersion]?
    }

    private static let entryMagic: [UInt8] = [0x30, 0x5c, 0x72, 0xa7, 0x1b, 0x6d, 0xfb, 0xfc]
    private static let fakeIndexHeader = entryMagic + [0x09, 0x00, 0x00, 0x00]
    private static let realIndexMagic: [UInt8] = [0x6f, 0x79, 0x20, 0x72, 0x65, 0x74, 0x6e, 0x65]
    private static let shaderHeaders: [String: [UInt8]] = [
        "index": [0xc3, 0xca, 0x03, 0xc1, 0, 0, 3, 0],
        "data_0": [0xc3, 0xca, 0x04, 0xc1, 0, 0, 2, 0, 0, 0, 0, 0],
        "data_1": [0xc3, 0xca, 0x04, 0xc1, 0, 0, 2, 0, 1, 0, 0, 0],
        "data_2": [0xc3, 0xca, 0x04, 0xc1, 0, 0, 2, 0, 2, 0, 0, 0],
        "data_3": [0xc3, 0xca, 0x04, 0xc1, 0, 0, 2, 0, 3, 0, 0, 0],
    ]

    let root: LiveFileVersion
    let estimatedBytes: Int64
    let isCompleteCache: Bool
    private let files: [File]
    private let indexDirectory: LiveFileVersion?
    private let indexFiles: [File]

    func recoveryReceipt(for target: LiveCleanupTarget) -> RecoveryReceipt {
        RecoveryReceipt(
            version: 2, target: target, root: root, files: Self.versions(of: files),
            indexDirectory: indexDirectory, indexFiles: Self.versions(of: indexFiles)
        )
    }

    init(
        _ directory: LiveDirectory, layout: Layout = .simple, checkFileLocks: Bool = false,
        receipt: RecoveryReceipt? = nil, isReleasing: Bool = false
    ) throws {
        let root = try directory.version()
        if let receipt {
            let matches = isReleasing
                ? root.sameOwnershipAndBirth(as: receipt.root)
                : root.sameFileAfterRename(as: receipt.root)
            guard matches else { throw LiveCleanupError.changed }
        }
        if layout == .indexedShaders {
            let files = try Self.inspectIndexedShaders(
                directory, root: root, checkFileLocks: checkFileLocks, receipt: receipt, isReleasing: isReleasing
            )
            self.root = root
            self.files = files
            indexDirectory = nil
            indexFiles = []
            estimatedBytes = try files.reduce(0) { try Self.addAllocation($1.version, to: $0) }
            isCompleteCache = !isReleasing
            return
        }
        var files: [File] = []
        var indexFiles: [File] = []
        var indexVersion: LiveFileVersion?
        var bytes: Int64 = 0

        for name in try directory.names() {
            if layout == .shaderBlocks {
                // Additional Chromium block files can contain raw data without a header.
                // Restrict this rule to the exact five independently verified files.
                guard let magic = Self.shaderHeaders[name] else { throw LiveCleanupError.unsafeContents }
                files.append(try Self.inspect(name, in: directory, device: root.device, magic: magic, checkFileLocks: checkFileLocks, bytes: &bytes))
            } else if name == "index-dir" {
                guard let index = try directory.childDirectory(name) else { throw LiveCleanupError.changed }
                let version = try index.version()
                for name in try index.names() {
                    guard name == "the-real-index" || name == "temp-index" else {
                        throw LiveCleanupError.unsafeContents
                    }
                    indexFiles.append(try Self.inspect(name, in: index, device: root.device, magic: Self.realIndexMagic, offset: 8, checkFileLocks: checkFileLocks, bytes: &bytes))
                }
                guard try index.version() == version else { throw LiveCleanupError.changed }
                indexVersion = version
            } else if name == "index" {
                files.append(try Self.inspect(name, in: directory, device: root.device, magic: Self.fakeIndexHeader, checkFileLocks: checkFileLocks, bytes: &bytes))
            } else if Self.isEntryName(name) {
                files.append(try Self.inspect(name, in: directory, device: root.device, magic: Self.entryMagic, checkFileLocks: checkFileLocks, bytes: &bytes))
            } else {
                throw LiveCleanupError.unsafeContents
            }
        }

        if let receipt {
            guard Self.matches(files, recorded: receipt.files, isReleasing: isReleasing),
                  Self.matches(indexFiles, recorded: receipt.indexFiles ?? [:], isReleasing: isReleasing) else {
                throw LiveCleanupError.changed
            }
            if let indexVersion {
                guard let expected = receipt.indexDirectory,
                      isReleasing ? indexVersion.sameOwnershipAndBirth(as: expected) : indexVersion == expected else {
                    throw LiveCleanupError.changed
                }
            } else if !isReleasing, receipt.indexDirectory != nil {
                throw LiveCleanupError.changed
            }
        }
        guard try directory.version() == root,
              try files.allSatisfy({ try directory.entry($0.name) == $0.version }),
              try directory.entry("index-dir") == indexVersion else { throw LiveCleanupError.changed }
        self.root = root
        self.files = files
        indexDirectory = indexVersion
        self.indexFiles = indexFiles
        estimatedBytes = bytes
        switch layout {
        case .simple, .primaryEntry:
            isCompleteCache = files.contains(where: { $0.name == "index" }) &&
                files.contains { Self.isEntryName($0.name) && (layout != .primaryEntry || $0.name.hasSuffix("_0")) }
        case .shaderBlocks, .indexedShaders:
            isCompleteCache = files.count == Self.shaderHeaders.count
        }
    }

    func removeContents(from directory: LiveDirectory) throws {
        if let indexDirectory {
            guard let index = try directory.childDirectory("index-dir"),
                  try index.version() == indexDirectory else { throw LiveCleanupError.changed }
            for file in indexFiles {
                try index.removeFile(file.name, matching: file.version)
            }
            try directory.removeDirectory("index-dir", matching: indexDirectory)
        }
        for file in files {
            try directory.removeFile(file.name, matching: file.version)
        }
    }

    private static func isEntryName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count == 18, bytes[16] == 95, bytes[17] == 48 || bytes[17] == 49 else { return false }
        return bytes.prefix(16).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func versions(of files: [File]) -> [String: LiveFileVersion] {
        Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.version) })
    }

    private static func matches(
        _ files: [File], recorded: [String: LiveFileVersion], isReleasing: Bool
    ) -> Bool {
        if isReleasing { return files.allSatisfy { recorded[$0.name] == $0.version } }
        return recorded == versions(of: files)
    }

    private static func inspectIndexedShaders(
        _ directory: LiveDirectory, root: LiveFileVersion, checkFileLocks: Bool,
        receipt: RecoveryReceipt?, isReleasing: Bool
    ) throws -> [File] {
        let names = try directory.names()
        guard names.count <= 2_048 else { throw LiveCleanupError.unsafeContents }
        let files = try names.map { name in
            File(name: name, version: try checkedFile(name, in: directory, device: root.device))
        }
        if let receipt {
            guard receipt.indexDirectory == nil, receipt.indexFiles?.isEmpty != false,
                  matches(files, recorded: receipt.files, isReleasing: isReleasing) else {
                throw LiveCleanupError.changed
            }
            if checkFileLocks {
                for file in files {
                    try directory.withValidatedFile(file.name, matching: file.version, checkFileLocks: true) { _ in }
                }
            }
        } else {
            let versions = versions(of: files)
            guard !isReleasing, let index = versions["index"], let entryFile = versions["data_1"],
                  index.size > 0, index.size <= ChromiumShaderIndex.maximumIndexSize,
                  shaderHeaders.keys.allSatisfy({ versions[$0] != nil }) else { throw LiveCleanupError.unsafeContents }
            let indexData = try directory.withValidatedFile("index", matching: index, checkFileLocks: checkFileLocks) { descriptor in
                try LiveDirectory.read(descriptor, offset: 0, count: Int(index.size))
            }
            guard indexData.count >= 36 else { throw LiveCleanupError.unsafeContents }
            if indexData[32..<36].contains(where: { $0 != 0 }) { throw LiveCleanupError.cacheInUse }
            if indexData[8..<12].allSatisfy({ $0 == 0 }) { throw LiveCleanupError.nothingToClean }
            let blockFileNames = ChromiumShaderIndex.blockFileNames
            var blockCounts = Array(repeating: 0, count: blockFileNames.count)
            for file in files where file.name != "index" {
                try directory.withValidatedFile(file.name, matching: file.version, checkFileLocks: checkFileLocks) { descriptor in
                    guard let fileIndex = blockFileNames.firstIndex(of: file.name) else { return }
                    let header = try LiveDirectory.read(descriptor, offset: 0, count: ChromiumShaderIndex.blockHeaderPrefixSize)
                    blockCounts[fileIndex] = try ChromiumShaderIndex.physicalBlockCount(
                        header: header, fileIndex: fileIndex, fileSize: file.version.size
                    )
                }
            }
            let referenced = try directory.withValidatedFile("data_1", matching: entryFile, checkFileLocks: checkFileLocks) { descriptor in
                try ChromiumShaderIndex.externalFiles(index: indexData, blockCounts: blockCounts) { offset in
                    try LiveDirectory.read(descriptor, offset: offset, count: ChromiumShaderIndex.entryPrefixSize)
                }
            }
            let extraFiles = versions.filter { shaderHeaders[$0.key] == nil }.mapValues(\.size)
            guard referenced == extraFiles else { throw LiveCleanupError.unsafeContents }
        }

        guard try directory.version() == root, try files.allSatisfy({ try directory.entry($0.name) == $0.version }) else {
            throw LiveCleanupError.changed
        }
        return files
    }

    private static func inspect(
        _ name: String, in directory: LiveDirectory, device: dev_t, magic: [UInt8],
        offset: off_t = 0, checkFileLocks: Bool, bytes: inout Int64
    ) throws -> File {
        let file = try checkedFile(name, in: directory, device: device)
        try directory.verifyHeader(name, matching: file, bytes: magic, offset: offset, checkFileLocks: checkFileLocks)
        bytes = try addAllocation(file, to: bytes)
        return File(name: name, version: file)
    }

    private static func checkedFile(_ name: String, in directory: LiveDirectory, device: dev_t) throws -> LiveFileVersion {
        guard let file = try directory.entry(name), file.kind == mode_t(S_IFREG),
              file.device == device, file.isOwned, file.links == 1 else { throw LiveCleanupError.unsafeContents }
        return file
    }

    private static func addAllocation(_ file: LiveFileVersion, to bytes: Int64) throws -> Int64 {
        let (allocation, overflow) = file.blocks.multipliedReportingOverflow(by: 512)
        let (total, totalOverflow) = bytes.addingReportingOverflow(allocation)
        guard !overflow, !totalOverflow, allocation >= 0 else { throw LiveCleanupError.unsafeContents }
        return total
    }
}
