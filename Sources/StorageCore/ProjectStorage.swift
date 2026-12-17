import Darwin
import Foundation

public enum ProjectStorageItemKind: Sendable {
    case git, dependencies, build, folder, topLevelFiles, remainingItems
}

public struct ProjectStorageItem: Identifiable, Sendable {
    public let id: Int
    /// A folder or marker name. The remainder rows never carry a pathname.
    public let name: String?
    public let kind: ProjectStorageItemKind
    public let allocatedBytes: Int64
    public let status: ScanCoverage
}

public struct ProjectStorageReport: Sendable {
    public let folderName: String
    public let allocatedBytes: Int64
    public let items: [ProjectStorageItem]
    public let status: ScanCoverage
    public let cancelled: Bool
    public let skippedSymbolicLinkCount: Int
    let directoryIdentity: ProjectDirectoryIdentity?
}

public struct ProjectStorageProgress: Sendable {
    public let completed: Int
    public let total: Int
}

public struct ProjectStorageAnalyzer: Sendable {
    public init() {}

    /// Reads directory entries and file metadata only after a directory has been chosen.
    public func analyze(
        directory: URL,
        isCancelled: () -> Bool = { false },
        onProgress: (ProjectStorageProgress) -> Void = { _ in }
    ) -> ProjectStorageReport {
        let folderName = directory.lastPathComponent
        let directory = macOSDirectoryURL(directory)
        func unavailable(cancelled: Bool = false) -> ProjectStorageReport {
            ProjectStorageReport(
                folderName: folderName, allocatedBytes: 0, items: [], status: .notScanned,
                cancelled: cancelled, skippedSymbolicLinkCount: 0, directoryIdentity: nil
            )
        }

        guard !isCancelled() else { return unavailable(cancelled: true) }
        guard let listing = try? ProjectDirectoryListing(directory, isCancelled: isCancelled) else {
            return unavailable(cancelled: isCancelled())
        }
        guard !isCancelled() else { return unavailable(cancelled: true) }

        let roots = listing.children.map { child in
            directory.appendingPathComponent(child.name)
        } + [directory]
        let targets = roots.enumerated().map { index, url in
            ScanTarget(id: String(index), name: "", roots: [ScanRoot(url: url, category: .unknown)])
        }
        var replaced = false
        var latestIdentity = listing.identity
        let scan = StorageScanner().scan(targets, isCancelled: { replaced || isCancelled() }) { progress in
            if let identity = ProjectDirectoryIdentity(at: directory), identity.isSameDirectory(as: listing.identity) {
                latestIdentity = identity
                onProgress(ProjectStorageProgress(completed: progress.completed, total: progress.total))
            } else {
                replaced = true
            }
        }
        guard !replaced, let finalIdentity = ProjectDirectoryIdentity(at: directory),
              finalIdentity.isSameDirectory(as: listing.identity) else {
            return unavailable(cancelled: isCancelled())
        }
        let layoutChanged = listing.identity != latestIdentity || listing.identity != finalIdentity
        let hasRemainingItems = listing.hasRemainingFolders || layoutChanged || !listing.isComplete

        let breakdown = scan.apps.enumerated().compactMap { index, app -> ProjectStorageItem? in
            if listing.children.indices.contains(index) {
                let child = listing.children[index]
                return ProjectStorageItem(
                    id: index, name: child.name, kind: child.kind,
                    allocatedBytes: app.allocatedBytes, status: app.status
                )
            }
            // Scanning the parent last attributes direct files and any unlisted folders
            // to this row. The scanner has already counted the listed child directories.
            guard app.allocatedBytes > 0 || app.status != .complete else { return nil }
            return ProjectStorageItem(
                id: index, name: nil, kind: hasRemainingItems ? .remainingItems : .topLevelFiles,
                allocatedBytes: app.allocatedBytes, status: app.status
            )
        }.sorted {
            $0.allocatedBytes == $1.allocatedBytes ? $0.id < $1.id : $0.allocatedBytes > $1.allocatedBytes
        }

        let measuredAny = scan.apps.contains { $0.status != .notScanned }
        let status: ScanCoverage
        if !measuredAny {
            status = .notScanned
        } else if scan.hasIncompleteCoverage || layoutChanged || !listing.isComplete {
            status = .partial
        } else {
            status = .complete
        }
        return ProjectStorageReport(
            folderName: folderName, allocatedBytes: scan.totalAllocatedBytes, items: breakdown, status: status,
            cancelled: scan.cancelled,
            skippedSymbolicLinkCount: scan.apps.reduce(0) { $0 + $1.skippedSymbolicLinkCount },
            directoryIdentity: finalIdentity
        )
    }
}

/// The panel can display the system's `/tmp` and `/var` aliases as folder paths.
/// Recognize those exact Darwin aliases without following any project symlink.
func macOSDirectoryURL(_ directory: URL) -> URL {
    let path = directory.path
    guard directory.isFileURL,
          let name = path.split(separator: "/").first, name == "tmp" || name == "var",
          let link = try? FileManager.default.destinationOfSymbolicLink(atPath: "/\(name)"),
          link == "private/\(name)" || link == "/private/\(name)" else { return directory }
    return URL(fileURLWithPath: "/private" + path, isDirectory: true)
}

struct ProjectDirectoryIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    let birthSeconds: Int
    let birthNanoseconds: Int

    init?(_ descriptor: Int32) {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { return nil }
        device = metadata.st_dev
        inode = metadata.st_ino
        modifiedSeconds = metadata.st_mtimespec.tv_sec
        modifiedNanoseconds = metadata.st_mtimespec.tv_nsec
        changedSeconds = metadata.st_ctimespec.tv_sec
        changedNanoseconds = metadata.st_ctimespec.tv_nsec
        birthSeconds = metadata.st_birthtimespec.tv_sec
        birthNanoseconds = metadata.st_birthtimespec.tv_nsec
    }

    init?(at directory: URL) {
        guard let descriptor = openProjectDirectory(directory) else { return nil }
        defer { close(descriptor) }
        self.init(descriptor)
    }

    func isSameDirectory(as other: ProjectDirectoryIdentity) -> Bool {
        device == other.device && inode == other.inode && birthSeconds == other.birthSeconds &&
            birthNanoseconds == other.birthNanoseconds
    }
}

private struct ProjectDirectoryListing {
    struct Child {
        let name: String
        let kind: ProjectStorageItemKind
    }

    private static let normalRowLimit = 200
    private static let dependencyNames: Set<String> = ["node_modules", "vendor", ".venv", "venv", "pods", ".bundle"]
    private static let buildNames: Set<String> = [
        ".build", "build", "dist", "target", "deriveddata", ".next", ".nuxt", ".svelte-kit", "out",
    ]

    let identity: ProjectDirectoryIdentity
    let children: [Child]
    let hasRemainingFolders: Bool
    let isComplete: Bool

    init(_ directory: URL, isCancelled: () -> Bool) throws {
        guard let descriptor = openProjectDirectory(directory) else { throw CocoaError(.fileReadNoPermission) }
        guard let identity = ProjectDirectoryIdentity(descriptor), let stream = fdopendir(descriptor) else {
            close(descriptor)
            throw CocoaError(.fileReadUnknown)
        }
        defer { closedir(stream) }
        var normal: [Child] = []
        var known: [Child] = []
        var omittedFolders = false
        var complete = true

        while !isCancelled() {
            errno = 0
            guard let entry = readdir(stream) else {
                complete = complete && errno == 0
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: UInt8.self, capacity: length) {
                    String(bytes: UnsafeBufferPointer(start: $0, count: length), encoding: .utf8)
                }
            }
            guard let name else {
                omittedFolders = true
                continue
            }
            if name == "." || name == ".." { continue }

            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                complete = false
                continue
            }
            let fileKind = info.st_mode & mode_t(S_IFMT)
            if name == ".git" && (fileKind == S_IFDIR || fileKind == S_IFREG) {
                known.append(Child(name: name, kind: .git))
            } else if fileKind == S_IFDIR {
                if Self.dependencyNames.contains(name.lowercased()) {
                    known.append(Child(name: name, kind: .dependencies))
                } else if Self.buildNames.contains(name.lowercased()) {
                    known.append(Child(name: name, kind: .build))
                } else if normal.count < Self.normalRowLimit {
                    normal.append(Child(name: name, kind: .folder))
                } else {
                    omittedFolders = true
                }
            }
        }

        self.identity = identity
        children = (known + normal).sorted { $0.name < $1.name }
        hasRemainingFolders = omittedFolders
        isComplete = complete && !isCancelled()
    }
}

func openProjectDirectory(_ url: URL) -> Int32? {
    let path = url.path
    let components = path.split(separator: "/")
    guard url.isFileURL, path.hasPrefix("/"), !components.isEmpty,
          !components.contains("."), !components.contains("..") else { return nil }

    let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    var directory = Darwin.open("/", flags)
    guard directory >= 0 else { return nil }
    for component in components {
        let next = component.withCString { openat(directory, $0, flags) }
        close(directory)
        guard next >= 0 else { return nil }
        directory = next
    }
    return directory
}
