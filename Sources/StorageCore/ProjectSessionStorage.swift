import Darwin
import Foundation

public struct ProjectSessionStorageReport: Sendable {
    public let allocatedBytes: Int64
    public let matchedFiles: Int
    public let status: ScanCoverage
    public let cancelled: Bool
}

public struct ProjectSessionStorageAnalyzer: Sendable {
    public static let supportedSources: [SessionIndexSource] = [.codex, .geminiCLI]

    public init() {}

    /// Call only after the user asks to link sessions to a previously scanned folder.
    /// The result contains counts and storage estimates. It has no session names or paths.
    public func analyze(
        directory: URL,
        matching selection: ProjectStorageReport,
        source: SessionIndexSource = .codex,
        isCancelled: () -> Bool = { false },
        onProgress: (ProjectStorageProgress) -> Void = { _ in }
    ) -> ProjectSessionStorageReport {
        analyze(
            directory: directory, matching: selection, source: source,
            home: FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
            isCancelled: isCancelled, onProgress: onProgress
        )
    }

    func analyze(
        directory: URL, matching selection: ProjectStorageReport, source: SessionIndexSource = .codex, home: URL,
        isCancelled: () -> Bool = { false }, onProgress: (ProjectStorageProgress) -> Void = { _ in }
    ) -> ProjectSessionStorageReport {
        func unavailable() -> ProjectSessionStorageReport {
            ProjectSessionStorageReport(allocatedBytes: 0, matchedFiles: 0, status: .notScanned, cancelled: isCancelled())
        }

        guard Self.supportedSources.contains(source), !isCancelled(), selection.status != .notScanned,
              let identity = selection.directoryIdentity,
              directory.isFileURL, let project = ProjectSessionPath(directory.path),
              let descriptor = openProjectDirectory(project.url) else { return unavailable() }
        defer { close(descriptor) }
        guard ProjectDirectoryIdentity(descriptor)?.isSameDirectory(as: identity) == true else {
            return unavailable()
        }

        func matchesProject(_ path: String) throws -> Bool {
            guard let path = ProjectSessionPath(path) else { throw PathIssue.unavailable }
            guard let relative = path.relativeComponents(under: project, identity: identity) else { return false }
            try Self.verifySubdirectory(relative, anchoredAt: descriptor, device: identity.device)
            return true
        }

        let index: SessionIndexReport
        if source == .geminiCLI {
            index = SessionIndex().scanGeminiProject(home: home, matchesProject: matchesProject, isCancelled: isCancelled)
        } else {
            index = SessionIndex().scan(home: home, sources: [.codex], isCancelled: isCancelled)
        }
        var cancelled = index.cancelled
        var incomplete = index.isPartial
        var examined = 0
        var matched = 0
        var total: Int64 = 0
        var alreadyCountedParents: [URL: Bool] = [:]

        onProgress(ProjectStorageProgress(completed: 0, total: index.records.count))
        for (offset, record) in index.records.enumerated() {
            if isCancelled() {
                cancelled = true
                break
            }
            do {
                let file = try record.validatedURL()
                guard let filePath = ProjectSessionPath(file.path) else { throw PathIssue.unavailable }
                let parent = file.deletingLastPathComponent()
                let alreadyCounted: Bool
                if let cached = alreadyCountedParents[parent] {
                    alreadyCounted = cached
                } else {
                    alreadyCounted = try filePath.relativeComponents(under: project, identity: identity) != nil ||
                        Self.containsDirectory(identity, in: filePath.components.dropLast())
                    alreadyCountedParents[parent] = alreadyCounted
                }
                if !alreadyCounted {
                    if try (source == .geminiCLI || matchesProject(record.codexWorkingDirectory(isCancelled: isCancelled))) {
                        let (updated, overflow) = total.addingReportingOverflow(record.allocatedBytes)
                        guard !overflow else { throw PathIssue.unavailable }
                        matched += 1
                        total = updated
                    }
                }
                examined += 1
            } catch is CancellationError {
                cancelled = true
                break
            } catch {
                incomplete = true
            }
            if (offset + 1).isMultiple(of: 32) || offset + 1 == index.records.count {
                onProgress(ProjectStorageProgress(completed: offset + 1, total: index.records.count))
            }
        }

        guard ProjectDirectoryIdentity(at: project.url)?.isSameDirectory(as: identity) == true else {
            return unavailable()
        }
        cancelled = cancelled || isCancelled()
        let status: ScanCoverage = cancelled || incomplete ? (examined == 0 ? .notScanned : .partial) : .complete
        return ProjectSessionStorageReport(allocatedBytes: total, matchedFiles: matched, status: status, cancelled: cancelled)
    }

    private static func verifySubdirectory(_ names: ArraySlice<String>, anchoredAt root: Int32, device: dev_t) throws {
        guard !names.isEmpty else { return }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var descriptor = dup(root)
        guard descriptor >= 0 else { throw PathIssue.unavailable }
        defer { close(descriptor) }
        for name in names {
            let next = openat(descriptor, name, flags)
            guard next >= 0 else { throw PathIssue.unavailable }
            close(descriptor)
            descriptor = next
            var metadata = stat()
            guard fstat(descriptor, &metadata) == 0, metadata.st_dev == device else {
                throw PathIssue.unavailable
            }
        }
    }

    private static func containsDirectory(_ identity: ProjectDirectoryIdentity, in components: ArraySlice<String>) throws -> Bool {
        // The same filesystem can have more than one visible mount path on macOS.
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var descriptor = Darwin.open("/", flags)
        guard descriptor >= 0 else { throw PathIssue.unavailable }
        defer { close(descriptor) }
        for name in components {
            let next = openat(descriptor, name, flags)
            guard next >= 0 else { throw PathIssue.unavailable }
            close(descriptor)
            descriptor = next
            guard let current = ProjectDirectoryIdentity(descriptor) else { throw PathIssue.unavailable }
            if current.isSameDirectory(as: identity) { return true }
        }
        return false
    }

    private enum PathIssue: Error {
        case unavailable
    }
}

private struct ProjectSessionPath {
    private static let dataVolumePrefix = ["System", "Volumes", "Data"]
    let url: URL
    let components: [String]

    private var dataVolumePrefixLength: Int {
        components.starts(with: Self.dataVolumePrefix) ? Self.dataVolumePrefix.count : 0
    }

    init?(_ path: String) {
        guard path.hasPrefix("/"), !path.hasPrefix("//"), path.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let components = path.split(separator: "/")
        guard !components.isEmpty, !components.contains("."), !components.contains("..") else { return nil }
        url = macOSDirectoryURL(URL(fileURLWithPath: path, isDirectory: true))
        self.components = url.path.split(separator: "/").map(String.init)
    }

    func relativeComponents(under project: ProjectSessionPath, identity: ProjectDirectoryIdentity) -> ArraySlice<String>? {
        let prefixLength = dataVolumePrefixLength
        let expectedRoot = project.components.dropFirst(project.dataVolumePrefixLength)
        let length = prefixLength + expectedRoot.count
        guard components.count >= length else { return nil }
        let root = components.prefix(length)
        let relative = components.dropFirst(length)
        if root.elementsEqual(project.components, by: { $0.utf8.elementsEqual($1.utf8) }) { return relative }

        // A case difference or Darwin Data-volume prefix can name the same directory.
        // Open only the alternate ancestor, without following links, and verify its identity.
        guard root.dropFirst(prefixLength).elementsEqual(expectedRoot, by: { $0.caseInsensitiveCompare($1) == .orderedSame }),
              let alternateRoot = openProjectDirectory(URL(fileURLWithPath: "/" + root.joined(separator: "/"), isDirectory: true))
        else { return nil }
        defer { close(alternateRoot) }
        guard ProjectDirectoryIdentity(alternateRoot)?.isSameDirectory(as: identity) == true else { return nil }
        return relative
    }
}
