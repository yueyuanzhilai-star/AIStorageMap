import Darwin
import Foundation

/// Manages only reports produced by this app in its fixed local Reports folder.
public struct ReportStore: Sendable {
    public enum Mode: String, Sendable {
        case standard, anonymized
    }

    public struct ManagedReport: Identifiable, Sendable {
        public let name: String
        public let mode: Mode
        public let createdAt: Date

        fileprivate let file: ReportFileIdentity
        fileprivate let folder: ReportFileIdentity

        public var id: String { name }
    }

    private static let components = ["Library", "Application Support", "AI Storage Map", "Reports"]
    private let home: URL
    private let sendToTrash: @Sendable (URL) throws -> Void

    public init() {
        self.init(home: FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()) { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    init(home: URL, sendToTrash: @escaping @Sendable (URL) throws -> Void) {
        self.home = home
        self.sendToTrash = sendToTrash
    }

    public func save(_ text: String, mode: Mode, protectedPaths: [String]) throws -> URL {
        guard let folder = try directory(create: true, protectedPaths: protectedPaths) else {
            throw ReportStoreError.writeFailed
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "Storage-Report-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).txt"
        return try folder.exclusively {
            guard try directory(protectedPaths: protectedPaths)?.identity.sameEntry(as: folder.identity) == true else {
                throw ReportStoreError.writeFailed
            }
            try folder.publish(Data(text.utf8), mode: mode, as: name)
            return folder.url.appendingPathComponent(name)
        }
    }

    public func reports() throws -> [ManagedReport] {
        guard let folder = try directory() else { return [] }
        return try folder.exclusively {
            try folder.names().compactMap { try? folder.managedReport($0) }
                .sorted { lhs, rhs in lhs.createdAt == rhs.createdAt ? lhs.name > rhs.name : lhs.createdAt > rhs.createdAt }
        }
    }

    public func folderURL() throws -> URL? { try directory()?.url }

    public func reportURL(_ report: ManagedReport) throws -> URL {
        guard let folder = try directory() else { throw ReportStoreError.changed }
        return try folder.exclusively {
            try folder.validate(report)
            return folder.url.appendingPathComponent(report.name)
        }
    }

    public func moveToTrash(_ report: ManagedReport) throws {
        guard let folder = try directory() else { throw ReportStoreError.changed }
        try folder.exclusively {
            try folder.validate(report)
            let stagingName = ".report-trash-\(UUID().uuidString)"
            let stage = try folder.createStagingFolder(stagingName)
            defer { folder.removeEmptyChild(stagingName, matching: stage.identity) }
            try folder.move(report.name, to: stage)
            do {
                let moved = try stage.managedReport(report.name)
                guard moved.file.sameContents(as: report.file), moved.mode == report.mode,
                      try directory()?.identity.sameEntry(as: folder.identity) == true,
                      try folder.child(stagingName)?.identity.sameEntry(as: stage.identity) == true else {
                    throw ReportStoreError.changed
                }
                try sendToTrash(stage.url.appendingPathComponent(report.name))
            } catch {
                do {
                    try stage.move(report.name, to: folder)
                } catch {
                    // A conflicting entry is never overwritten. The staged copy stays inside Reports.
                    throw ReportStoreError.recoveryNeeded
                }
                throw ReportStoreError.trashFailed
            }
        }
    }

    private func directory(create: Bool = false, protectedPaths: [String] = []) throws -> ReportDirectory? {
        let protection = ReportProtection(paths: protectedPaths)
        var folder = try ReportDirectory(home: home)
        try protection.validateAncestors(of: home)
        for (index, name) in Self.components.enumerated() {
            try protection.validatePath(folder.url.appendingPathComponent(name))
            guard let child = try folder.child(name, create: create && index >= 2) else { return nil }
            try protection.validateIdentity(child.identity)
            folder = child
        }
        return folder
    }
}

private final class ReportDirectory {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let attribute = "io.aistoragemap.app.report-origin"
    private static let markerPrefix = "AIStorageMap.Reports.1/"
    private let fd: Int32
    let url: URL
    let identity: ReportFileIdentity

    convenience init(home: URL) throws {
        try self.init(fd: Darwin.open(home.path, Self.directoryFlags), url: home)
    }

    private init(fd: Int32, url: URL) throws {
        guard fd >= 0 else { throw ReportStoreError.unavailable }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_uid == geteuid(), metadata.st_mode & 0o022 == 0 else {
            close(fd)
            throw ReportStoreError.unavailable
        }
        self.fd = fd
        self.url = url
        identity = ReportFileIdentity(metadata)
    }

    deinit { close(fd) }

    func child(_ name: String, create: Bool = false) throws -> ReportDirectory? {
        var childFD = openat(fd, name, Self.directoryFlags)
        if childFD < 0, errno == ENOENT, create {
            guard mkdirat(fd, name, 0o700) == 0 || errno == EEXIST else { throw ReportStoreError.writeFailed }
            childFD = openat(fd, name, Self.directoryFlags)
        }
        if childFD < 0, errno == ENOENT { return nil }
        return try ReportDirectory(fd: childFD, url: url.appendingPathComponent(name, isDirectory: true))
    }

    func exclusively<Result>(_ work: () throws -> Result) throws -> Result {
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw ReportStoreError.unavailable }
        defer { flock(fd, LOCK_UN) }
        return try work()
    }

    func createStagingFolder(_ name: String) throws -> ReportDirectory {
        guard mkdirat(fd, name, 0o700) == 0, let stage = try child(name) else { throw ReportStoreError.trashFailed }
        return stage
    }

    func publish(_ data: Data, mode: ReportStore.Mode, as name: String) throws {
        let temporary = ".report-writing-\(UUID().uuidString)"
        let file = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw ReportStoreError.writeFailed }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer {
            if let current = try? metadata(temporary), let writing = try? Self.metadata(file),
               current.sameEntry(as: writing) {
                _ = unlinkat(fd, temporary, 0)
            }
            try? handle.close()
        }
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw ReportStoreError.writeFailed
        }
        let marker = Array((Self.markerPrefix + mode.rawValue).utf8)
        let result = marker.withUnsafeBytes { bytes in
            fsetxattr(file, Self.attribute, bytes.baseAddress, bytes.count, 0, 0)
        }
        guard result == 0, let staged = try metadata(temporary), staged.isPrivateRegularFile,
              staged.size == data.count, try staged == Self.metadata(file) else {
            throw ReportStoreError.writeFailed
        }
        do {
            try handle.synchronize()
        } catch {
            throw ReportStoreError.writeFailed
        }
        guard renameatx_np(fd, temporary, fd, name, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? ReportStoreError.fileExists : ReportStoreError.writeFailed
        }
    }

    func managedReport(_ name: String) throws -> ReportStore.ManagedReport {
        guard Self.isGeneratedName(name), let entry = try metadata(name), entry.isPrivateRegularFile else {
            throw ReportStoreError.changed
        }
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw ReportStoreError.changed }
        defer { close(file) }

        var buffer = [UInt8](repeating: 0, count: 64)
        let count = buffer.withUnsafeMutableBytes { bytes in
            fgetxattr(file, Self.attribute, bytes.baseAddress, bytes.count, 0, 0)
        }
        guard count > 0,
              let marker = String(bytes: buffer.prefix(count), encoding: .utf8), marker.hasPrefix(Self.markerPrefix),
              let mode = ReportStore.Mode(rawValue: String(marker.dropFirst(Self.markerPrefix.count))),
              try Self.metadata(file) == entry else { throw ReportStoreError.changed }
        return ReportStore.ManagedReport(name: name, mode: mode, createdAt: entry.createdAt, file: entry, folder: identity)
    }

    func validate(_ report: ReportStore.ManagedReport) throws {
        let current = try managedReport(report.name)
        guard current.folder.sameEntry(as: report.folder), current.file == report.file, current.mode == report.mode else {
            throw ReportStoreError.changed
        }
    }

    func move(_ name: String, to destination: ReportDirectory) throws {
        guard renameatx_np(fd, name, destination.fd, name, UInt32(RENAME_EXCL)) == 0 else {
            throw ReportStoreError.trashFailed
        }
    }

    func removeEmptyChild(_ name: String, matching expected: ReportFileIdentity) {
        if let entry = try? metadata(name), entry.sameEntry(as: expected) {
            _ = unlinkat(fd, name, AT_REMOVEDIR)
        }
    }

    func names() throws -> [String] {
        let listing = openat(fd, ".", Self.directoryFlags)
        guard listing >= 0 else { throw ReportStoreError.unavailable }
        guard let stream = fdopendir(listing) else {
            close(listing)
            throw ReportStoreError.unavailable
        }
        defer { closedir(stream) }
        var result: [String] = []
        while true {
            errno = 0
            guard let item = readdir(stream) else {
                if errno != 0 { throw ReportStoreError.unavailable }
                return result
            }
            let length = Int(item.pointee.d_namlen)
            let name = withUnsafePointer(to: &item.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: length) {
                    String(bytes: UnsafeBufferPointer(start: $0, count: length), encoding: .utf8)
                }
            }
            if let name, Self.isGeneratedName(name) { result.append(name) }
        }
    }

    private func metadata(_ name: String) throws -> ReportFileIdentity? {
        var metadata = stat()
        if fstatat(fd, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 { return ReportFileIdentity(metadata) }
        if errno == ENOENT { return nil }
        throw ReportStoreError.unavailable
    }

    private static func metadata(_ fd: Int32) throws -> ReportFileIdentity {
        var metadata = stat()
        guard fstat(fd, &metadata) == 0 else { throw ReportStoreError.unavailable }
        return ReportFileIdentity(metadata)
    }

    private static func isGeneratedName(_ name: String) -> Bool {
        guard name.hasPrefix("Storage-Report-"), name.hasSuffix(".txt") else { return false }
        let parts = name.dropFirst(15).dropLast(4).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 8, parts[1].utf8.count == 6, parts[2].utf8.count == 8 else {
            return false
        }
        return parts[0].utf8.allSatisfy { (48...57).contains($0) } && parts[1].utf8.allSatisfy { (48...57).contains($0) }
            && parts[2].utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) }
    }
}

fileprivate struct ReportFileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let owner: uid_t
    let links: nlink_t
    let mode: mode_t
    let size: Int64
    private let modified: FileTimestamp
    private let changed: FileTimestamp
    private let created: FileTimestamp

    var createdAt: Date { created.date }

    init(_ metadata: stat) {
        device = metadata.st_dev
        inode = metadata.st_ino
        owner = metadata.st_uid
        links = metadata.st_nlink
        mode = metadata.st_mode
        size = metadata.st_size
        modified = FileTimestamp(metadata.st_mtimespec)
        changed = FileTimestamp(metadata.st_ctimespec)
        created = FileTimestamp(metadata.st_birthtimespec)
    }

    var isPrivateRegularFile: Bool {
        mode & mode_t(S_IFMT) == mode_t(S_IFREG) && owner == geteuid() && links == 1 && mode & 0o077 == 0
    }

    func sameEntry(as other: Self) -> Bool { inode == other.inode && device == other.device }

    func sameContents(as other: Self) -> Bool {
        sameEntry(as: other) && modified == other.modified && size == other.size
    }

    private struct FileTimestamp: Equatable, Sendable {
        let seconds: Int
        let nanoseconds: Int

        var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1_000_000_000) }

        init(_ value: timespec) {
            seconds = value.tv_sec
            nanoseconds = value.tv_nsec
        }
    }
}

private struct ReportProtection {
    private let paths: Set<String>
    private let identities: [(device: dev_t, inode: ino_t)]

    init(paths: [String]) {
        let resolved = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() }
        self.paths = Set(resolved.map { Self.normalizedPath($0) })
        identities = resolved.compactMap { url in
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            return (info.st_dev, info.st_ino)
        }
    }

    func validateAncestors(of location: URL) throws {
        var ancestor = location
        while true {
            try validatePath(ancestor)
            var metadata = stat()
            guard lstat(ancestor.path, &metadata) == 0 else { throw ReportStoreError.unavailable }
            try validateIdentity(ReportFileIdentity(metadata))
            if ancestor.path == "/" { return }
            ancestor.deleteLastPathComponent()
        }
    }

    func validatePath(_ url: URL) throws {
        if paths.contains(Self.normalizedPath(url)) { throw ReportStoreError.protectedFolder }
    }

    func validateIdentity(_ file: ReportFileIdentity) throws {
        if identities.contains(where: { $0.device == file.device && $0.inode == file.inode }) {
            throw ReportStoreError.protectedFolder
        }
    }

    private static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }
}

private enum ReportStoreError: LocalizedError {
    case unavailable, protectedFolder, fileExists, writeFailed, changed, trashFailed, recoveryNeeded

    var errorDescription: String? {
        switch self {
        case .unavailable: L10n.text("Saved reports could not be checked.")
        case .protectedFolder: L10n.text("The report cannot be saved in a scanned location.")
        case .fileExists: L10n.text("The report already exists. Export it again.")
        case .writeFailed: L10n.text("The report folder could not be written to.")
        case .changed: L10n.text("This report changed. Refresh the list and try again.")
        case .trashFailed: L10n.text("Could not move the report to Trash.")
        case .recoveryNeeded: L10n.text("The report could not be put back automatically. Its copy is still in the Reports folder.")
        }
    }
}
