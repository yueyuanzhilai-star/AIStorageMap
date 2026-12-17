import Darwin
import Foundation

public enum SessionIndexSource: String, CaseIterable, Hashable, Identifiable, Sendable {
    case codex, claudeCode, geminiCLI

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .codex: "Codex"
        case .claudeCode: L10n.text("Claude Code")
        case .geminiCLI: L10n.text("Gemini CLI")
        }
    }

    public var hasLocalCLI: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return hasLocalCLI(home: home, shellPath: ProcessInfo.processInfo.environment["PATH", default: ""])
    }

    func hasLocalCLI(home: URL, shellPath: String) -> Bool {
        let command: String
        switch self {
        case .codex: command = "codex"
        case .claudeCode: command = "claude"
        case .geminiCLI: command = "gemini"
        }
        let shellPaths = shellPath.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        let searchPaths = shellPaths + ["/opt/homebrew/bin", "/usr/local/bin", home.appendingPathComponent(".local/bin").path]
        return searchPaths.contains { directory in
            let executable = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(command).resolvingSymlinksInPath()
            return (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                && FileManager.default.isExecutableFile(atPath: executable.path)
        }
    }
}

public enum SessionReview: Equatable, Sendable {
    case terminal(command: String)
    case codexArchive
    case geminiBrowser
}

public struct CodexSessionIDConflict: Equatable, Sendable {
    public let activeCandidates: Int
    public let archivedCandidates: Int
}

public struct SessionIndexRecord: Identifiable, Sendable {
    public let source: SessionIndexSource
    public let shortID: String
    public let projectFolder: String?
    public let lastModified: Date
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let isArchived: Bool
    public let parentSessionID: UUID?
    /// Distinct Codex rollout paths with this full UUID found in the same scan.
    public fileprivate(set) var codexIDConflict: CodexSessionIDConflict? = nil

    fileprivate let reference: SessionFileReference
    fileprivate let claudeParentReference: SessionFileReference?

    public var id: String { reference.relativeComponents.joined(separator: "/") }

    /// A Gemini main session filename exposes only an eight-character prefix.
    public var displaySessionID: String {
        fullSessionID?.uuidString.lowercased() ?? shortID
    }

    /// Resolves a selected entry again, comparing its identity and metadata without opening its contents.
    public func validatedURL() throws -> URL {
        try reference.validatedURL()
    }

    /// The action is available for primary JSONL records. Scanning never opens a Gemini transcript.
    public var canPrepareGeminiArchiveGroup: Bool {
        source == .geminiCLI && parentSessionID == nil && reference.relativeComponents.last?.hasSuffix(".jsonl") == true
    }

    /// Explicitly resolves the full primary UUID and validates its local subagent transcripts.
    public func prepareGeminiArchiveGroup() throws -> GeminiArchiveGroup {
        try Task.checkCancellation()
        guard canPrepareGeminiArchiveGroup else { throw SessionIndexError.changed }
        return try GeminiArchiveGroup(primary: reference)
    }

    /// Derives an official client entry point from the selected file's validated metadata only.
    public func validatedReview() throws -> SessionReview {
        _ = try validatedURL()
        guard codexIDConflict == nil else { throw SessionIndexError.ambiguousCodexID }
        switch source {
        case .codex where isArchived:
            return .codexArchive
        case .claudeCode where parentSessionID != nil:
            guard let claudeParentReference, let parent = try? claudeParentReference.validatedURL(),
                  !parent.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw SessionIndexError.parentUnavailable
            }
            let quoted = parent.path.replacingOccurrences(of: "'", with: "'\\''")
            return .terminal(command: "claude --resume '\(quoted)'")
        case .codex, .claudeCode:
            guard let fullSessionID else { throw SessionIndexError.changed }
            let arguments = source == .codex ? "codex resume" : "claude --resume"
            return .terminal(command: "\(arguments) \(fullSessionID.uuidString.lowercased())")
        case .geminiCLI:
            return .geminiBrowser
        }
    }

    fileprivate var fullSessionID: UUID? {
        guard source != .geminiCLI || parentSessionID != nil,
              source != .claudeCode || parentSessionID == nil,
              let name = reference.relativeComponents.last else { return nil }
        return UUID(uuidString: String(name.dropLast(".jsonl".count).suffix(36)))
    }

    /// This reader is reserved for the opt-in project attribution scan.
    func codexWorkingDirectory(isCancelled: () -> Bool) throws -> String {
        guard source == .codex, let name = reference.relativeComponents.last, let id = fullSessionID else {
            throw SessionIndexError.changed
        }
        let root = try SessionDirectory(home: reference.home)
        guard let directory = try root.descendant(Array(reference.relativeComponents.dropLast())) else {
            throw SessionIndexError.changed
        }
        let header = try directory.readFirstRecord(name, matching: reference.version, isCancelled: isCancelled)
        let metadata = try JSONDecoder().decode(CodexSessionHeader.self, from: header)
        guard metadata.payload.id == id else { throw SessionIndexError.changed }
        return metadata.payload.cwd
    }
}

public struct GeminiArchiveGroup: Sendable {
    public let parentID: UUID
    public var fileURLs: [URL] { selection.sources.map(\.url) }
    public var estimatedBytes: Int64 { selection.logicalBytes }

    private let primary: SessionFileReference
    private let selection: GeminiArchiveSelection

    fileprivate init(primary: SessionFileReference) throws {
        self.primary = primary
        selection = try GeminiArchiveSelection(primary: primary)
        parentID = selection.parentID
    }

    /// Resolves the exact same set before copying and again before publishing.
    func validatedSources() throws -> [GeminiArchiveSource] {
        let current = try GeminiArchiveSelection(primary: primary)
        guard current == selection else { throw SessionIndexError.changed }
        return current.sources
    }
}

struct GeminiArchiveSource: Equatable, Sendable {
    let url: URL
    fileprivate let version: SessionFileVersion

    func matches(device: dev_t, inode: ino_t, size: Int64, modification: timespec, statusChange: timespec) -> Bool {
        version.device == device && version.inode == inode && version.logicalBytes == size &&
            version.modifiedSeconds == modification.tv_sec && version.modifiedNanoseconds == modification.tv_nsec &&
            version.changedSeconds == statusChange.tv_sec && version.changedNanoseconds == statusChange.tv_nsec
    }
}

private struct CodexSessionHeader: Decodable {
    struct Payload: Decodable {
        let id: UUID
        let cwd: String
    }

    let payload: Payload
    private enum CodingKeys: String, CodingKey {
        case type, payload
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(String.self, forKey: .type) == "session_meta" else {
            throw SessionIndexError.changed
        }
        payload = try container.decode(Payload.self, forKey: .payload)
    }
}

public struct SessionIndexReport: Sendable {
    public let records: [SessionIndexRecord]
    public let incompleteSources: Set<SessionIndexSource>
    public let cancelled: Bool
    public let reachedLimit: Bool

    public var isPartial: Bool { cancelled || reachedLimit || !incompleteSources.isEmpty }
}

public struct SessionIndex: Sendable {
    static let geminiRuntimeRoots = [[".gemini"], [".cache", ".gemini"]]

    static func geminiMainSessionPrefix(_ filename: String) -> String? {
        Layout(source: .geminiCLI, root: [], steps: []).sessionID(filename)
    }

    private let recordLimit: Int
    private let entryLimit: Int

    public init() {
        self.init(recordLimit: 25_000, entryLimit: 250_000)
    }

    init(recordLimit: Int, entryLimit: Int) {
        self.recordLimit = recordLimit
        self.entryLimit = entryLimit
    }

    public func scan(isCancelled: () -> Bool = { false }) -> SessionIndexReport {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        return scan(home: home, isCancelled: isCancelled)
    }

    func scan(
        home: URL, sources: Set<SessionIndexSource> = Set(SessionIndexSource.allCases),
        isCancelled: () -> Bool = { false }
    ) -> SessionIndexReport {
        var state = IndexState(recordLimit: recordLimit, entryLimit: entryLimit)
        for layout in Self.layouts where sources.contains(layout.source) {
            guard state.shouldContinue(isCancelled) else { break }
            do {
                let homeDirectory = try SessionDirectory(home: home)
                guard let root = try homeDirectory.descendant(layout.root) else { continue }
                walk(root, layout: layout, path: layout.root, depth: 0, project: nil, home: home,
                     state: &state, isCancelled: isCancelled)
            } catch {
                state.incompleteSources.insert(layout.source)
            }
        }
        return state.report
    }

    /// Gemini owns a project through both a registry entry and a marker. Read these two
    /// records only after an explicit project check, and never open the matched chat files.
    func scanGeminiProject(
        home: URL, matchesProject: (String) throws -> Bool, isCancelled: () -> Bool
    ) -> SessionIndexReport {
        let layouts = [Layout(source: .geminiCLI, root: [], steps: []),
                       Layout(source: .geminiCLI, root: [], steps: [.sessionUUID], parentSessionOffset: 0)]
        var state = IndexState(recordLimit: recordLimit, entryLimit: entryLimit)
        for base in Self.geminiRuntimeRoots {
            guard state.shouldContinue(isCancelled) else { break }
            let rootStart = state.records.count
            do {
                let homeDirectory = try SessionDirectory(home: home)
                guard let runtime = try homeDirectory.descendant(base), let temporary = try runtime.child("tmp") else { continue }
                guard let registry = try runtime.readIdentityFile("projects.json", maximumBytes: 2 * 1024 * 1024) else {
                    throw SessionIndexError.unavailable
                }
                let mapping = try JSONDecoder().decode(GeminiProjectRegistry.self, from: registry.data).projects
                guard mapping.count <= 8192 else { throw SessionIndexError.unavailable }
                let registrations = Dictionary(grouping: mapping, by: \.value)
                for (owner, slug) in mapping.sorted(by: { $0.key < $1.key }) {
                    guard state.shouldContinue(isCancelled) else { break }
                    let slugStart = state.records.count
                    do {
                        guard try matchesProject(owner) else { continue }
                        guard Self.isGeminiSlug(slug), registrations[slug]?.count == 1 else { throw SessionIndexError.changed }
                        guard let directory = try temporary.child(slug), let chats = try directory.child("chats") else { continue }
                        guard let marker = try directory.readIdentityFile(".project_root", maximumBytes: 4096),
                              marker.data.elementsEqual(owner.utf8) else { throw SessionIndexError.changed }
                        for layout in layouts {
                            walk(chats, layout: layout, path: base + ["tmp", slug, "chats"], depth: 0,
                                 project: slug, home: home, state: &state, isCancelled: isCancelled)
                        }
                        try directory.verifyIdentityFile(".project_root", version: marker.version)
                    } catch {
                        state.records.removeSubrange(slugStart...)
                        state.incompleteSources.insert(.geminiCLI)
                    }
                }
                try runtime.verifyIdentityFile("projects.json", version: registry.version)
            } catch {
                state.records.removeSubrange(rootStart...)
                state.incompleteSources.insert(.geminiCLI)
            }
        }
        return state.report
    }

    private static func isGeminiSlug(_ slug: String) -> Bool {
        !slug.isEmpty && slug.utf8.count <= 255 && slug.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45
        }
    }

    private func walk(
        _ directory: SessionDirectory, layout: Layout, path: [String], depth: Int, project: String?, home: URL,
        state: inout IndexState, isCancelled: () -> Bool
    ) {
        guard state.shouldContinue(isCancelled) else { return }
        let step = depth < layout.steps.count ? layout.steps[depth] : nil
        if case let .literal(name) = step {
            do {
                if let child = try directory.child(name) {
                    walk(child, layout: layout, path: path + [name], depth: depth + 1, project: project, home: home,
                         state: &state, isCancelled: isCancelled)
                }
            } catch {
                state.incompleteSources.insert(layout.source)
            }
            return
        }

        do {
            try directory.forEachName { name in
                guard state.visit(isCancelled) else { return false }
                do {
                    if let step {
                        if step.accepts(name), let child = try directory.child(name, allowFiles: true) {
                            walk(child, layout: layout, path: path + [name], depth: depth + 1,
                                 project: step.isProject ? Self.visibleProjectFolder(name) : project, home: home,
                                 state: &state, isCancelled: isCancelled)
                        }
                    } else if let shortID = layout.sessionID(name), let entry = try directory.metadata(name) {
                        let candidate = try SessionFileVersion(entry, directoryDevice: directory.device)
                        let parentID = layout.parentSessionID(in: path)
                        let parent = layout.source == .claudeCode ? parentID.flatMap {
                            state.claudeParent(in: Array(path.prefix(Self.claudeProjects.count + 1)), id: $0, home: home)
                        } : nil
                        state.records.append(SessionIndexRecord(
                            source: layout.source, shortID: shortID, projectFolder: project,
                            lastModified: candidate.lastModified, logicalBytes: candidate.logicalBytes,
                            allocatedBytes: candidate.allocatedBytes, isArchived: layout.archived,
                            parentSessionID: parentID,
                            reference: SessionFileReference(home: home, relativeComponents: path + [name], version: candidate),
                            claudeParentReference: parent
                        ))
                    }
                } catch {
                    state.incompleteSources.insert(layout.source)
                }
                return state.shouldContinue(isCancelled)
            }
        } catch {
            state.incompleteSources.insert(layout.source)
        }
    }

    private static func visibleProjectFolder(_ name: String) -> String? {
        let displayable = name.unicodeScalars.filter { scalar in
            scalar.properties.generalCategory != .format && !CharacterSet.controlCharacters.contains(scalar)
        }
        let clean = String(String.UnicodeScalarView(displayable)).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    // Standard local session roots declared by AppDiscovery; nested shapes come from each vendor's format.
    private static let claudeProjects = [".claude", "projects"]
    private static let claudeSubagentSteps: [Step] = [.project, .sessionUUID, .literal("subagents")]
    private static let layouts = [
        Layout(source: .codex, root: [".codex", "sessions"], steps: [.year, .month, .day]),
        Layout(source: .codex, root: [".codex", "archived_sessions"], steps: [], archived: true),
        Layout(source: .claudeCode, root: claudeProjects, steps: [.project]),
        Layout(source: .claudeCode, root: claudeProjects, steps: claudeSubagentSteps, parentSessionOffset: 1),
        Layout(source: .claudeCode, root: claudeProjects,
               steps: claudeSubagentSteps + [.literal("workflows"), .workflowRun], parentSessionOffset: 3),
    ] + geminiRuntimeRoots.flatMap { root in
        let steps: [Step] = [.project, .literal("chats")]
        return [
            Layout(source: .geminiCLI, root: root + ["tmp"], steps: steps),
            Layout(source: .geminiCLI, root: root + ["tmp"], steps: steps + [.sessionUUID], parentSessionOffset: 0),
        ]
    }

    private enum Step {
        case year, month, day, project, sessionUUID, workflowRun, literal(String)

        var isProject: Bool {
            if case .project = self { return true }
            return false
        }

        func accepts(_ name: String) -> Bool {
            switch self {
            case .year: Self.number(name, width: 4, in: 1...9999)
            case .month: Self.number(name, width: 2, in: 1...12)
            case .day: Self.number(name, width: 2, in: 1...31)
            case .project: !name.hasPrefix(".")
            case .sessionUUID: Self.isSessionUUID(name)
            case .workflowRun: Self.isClaudeIdentifier(name)
            case let .literal(literal): name == literal
            }
        }

        private static func number(_ name: String, width: Int, in range: ClosedRange<Int>) -> Bool {
            name.utf8.count == width && name.utf8.allSatisfy { (48...57).contains($0) }
                && Int(name).map(range.contains) == true
        }

        static func isSessionUUID(_ name: String) -> Bool {
            name.utf8.count == 36 && UUID(uuidString: name) != nil
        }

        static func isClaudeIdentifier<S: StringProtocol>(_ name: S) -> Bool {
            (1...128).contains(name.utf8.count) && name.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }
        }
    }

    private struct Layout {
        let source: SessionIndexSource
        let root: [String]
        let steps: [Step]
        var archived = false
        var parentSessionOffset: Int? = nil

        func parentSessionID(in path: [String]) -> UUID? {
            guard let parentSessionOffset, path.count > parentSessionOffset else { return nil }
            return path.dropLast(parentSessionOffset).last.flatMap(UUID.init(uuidString:))
        }

        func sessionID(_ file: String) -> String? {
            let name = file as NSString
            let ext = name.pathExtension
            let stem = name.deletingPathExtension
            switch source {
            case .codex:
                guard ext == "jsonl", stem.hasPrefix("rollout-"), stem.utf8.count == 64,
                      Self.isTimestamp(stem.dropFirst(8).prefix(19), hasSeconds: true),
                      stem.dropLast(36).last == "-", let id = UUID(uuidString: String(stem.suffix(36))) else { return nil }
                return String(id.uuidString.suffix(8)).lowercased()
            case .claudeCode:
                guard ext == "jsonl" else { return nil }
                if parentSessionOffset != nil {
                    let id = stem.dropFirst("agent-".count)
                    guard stem.hasPrefix("agent-"), Step.isClaudeIdentifier(id) else { return nil }
                    return String(id)
                }
                guard Step.isSessionUUID(stem), let id = UUID(uuidString: stem) else { return nil }
                return String(id.uuidString.suffix(8)).lowercased()
            case .geminiCLI:
                if parentSessionOffset != nil {
                    guard ext == "jsonl", Step.isSessionUUID(stem) else { return nil }
                    return String(stem.suffix(8)).lowercased()
                }
                let sessionName = stem.dropFirst(8)
                let id = sessionName.suffix(8)
                guard ext == "jsonl" || ext == "json", stem.hasPrefix("session-"),
                      sessionName.dropLast(8).last == "-", id.utf8.count == 8,
                      id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                      Self.isGeminiTime(sessionName.dropLast(9)) else {
                    return nil
                }
                return String(id)
            }
        }

        private static func isGeminiTime(_ stamp: Substring) -> Bool {
            // Imported sessions use epoch milliseconds. Normal sessions may append a collision number.
            if stamp.utf8.count == 13, isDecimal(stamp) { return true }
            guard isTimestamp(stamp.prefix(16), hasSeconds: false) else { return false }
            let suffix = stamp.dropFirst(16)
            if suffix.isEmpty { return true }
            let collision = suffix.dropFirst()
            return suffix.first == "-" && !collision.isEmpty && isDecimal(collision)
        }

        private static func isTimestamp(_ stamp: Substring, hasSeconds: Bool) -> Bool {
            let bytes = Array(stamp.utf8)
            guard bytes.count == (hasSeconds ? 19 : 16), bytes[4] == 45, bytes[7] == 45,
                  bytes[10] == 84, bytes[13] == 45, !hasSeconds || bytes[16] == 45 else { return false }
            let digitStarts = hasSeconds ? [0, 2, 5, 8, 11, 14, 17] : [0, 2, 5, 8, 11, 14]
            return digitStarts.allSatisfy { start in bytes[start...start + 1].allSatisfy { (48...57).contains($0) } }
        }

        private static func isDecimal(_ value: Substring) -> Bool {
            value.utf8.allSatisfy { (48...57).contains($0) }
        }
    }

    private struct IndexState {
        let recordLimit: Int
        let entryLimit: Int
        var records: [SessionIndexRecord] = []
        var claudeParents: [[String]: SessionFileReference?] = [:]
        var incompleteSources: Set<SessionIndexSource> = []
        var cancelled = false
        var reachedLimit = false
        var visited = 0

        mutating func claudeParent(in project: [String], id: UUID, home: URL) -> SessionFileReference? {
            let filename = id.uuidString.lowercased() + ".jsonl"
            let path = project + [filename]
            if let cached = claudeParents[path] { return cached }
            let result: SessionFileReference?
            if let root = try? SessionDirectory(home: home), let directory = try? root.descendant(project),
               let entry = try? directory.metadata(filename),
               let version = try? SessionFileVersion(entry, directoryDevice: directory.device) {
                result = SessionFileReference(home: home, relativeComponents: path, version: version)
            } else {
                result = nil
            }
            claudeParents.updateValue(result, forKey: path)
            return result
        }

        var report: SessionIndexReport {
            var annotated = records
            let codexRecords = records.indices.filter { records[$0].source == .codex }
            let groups = Dictionary(grouping: codexRecords) { records[$0].fullSessionID }
            for (uuid, indices) in groups where uuid != nil && indices.count > 1 {
                let active = Set(indices.lazy.filter { !records[$0].isArchived }.map { records[$0].id })
                let archived = Set(indices.lazy.filter { records[$0].isArchived }.map { records[$0].id })
                guard active.count + archived.count > 1 else { continue }
                let conflict = CodexSessionIDConflict(activeCandidates: active.count, archivedCandidates: archived.count)
                for index in indices { annotated[index].codexIDConflict = conflict }
            }
            return SessionIndexReport(
                records: annotated.sorted { first, second in
                    first.lastModified == second.lastModified ? first.id < second.id : first.lastModified > second.lastModified
                },
                incompleteSources: incompleteSources, cancelled: cancelled, reachedLimit: reachedLimit
            )
        }

        mutating func shouldContinue(_ isCancelled: () -> Bool) -> Bool {
            cancelled = cancelled || isCancelled()
            return !cancelled && !reachedLimit
        }

        mutating func visit(_ isCancelled: () -> Bool) -> Bool {
            guard shouldContinue(isCancelled) else { return false }
            if visited >= entryLimit || records.count >= recordLimit {
                reachedLimit = true
                return false
            }
            visited += 1
            return true
        }
    }
}

private struct GeminiProjectRegistry: Decodable {
    let projects: [String: String]
}

/// Reads only the first JSONL record of each relevant candidate. Migrated primary
/// recordings can omit `kind`. A local child explicitly records kind `subagent`.
private struct GeminiRecordingIdentity: Decodable {
    let sessionId: String
    let projectHash: String
    let kind: String?
    let startTime: String
    let lastUpdated: String

    var uuid: UUID? {
        guard let id = UUID(uuidString: sessionId), id.uuidString.lowercased() == sessionId else { return nil }
        return id
    }

    static func read(_ name: String, in directory: SessionDirectory, version: SessionFileVersion) throws -> Self {
        let header = try directory.readFirstRecord(name, matching: version, maximumHeaderBytes: 32 * 1024,
                                                  isCancelled: { Task.isCancelled })
        guard Self.hasUniqueMetadataKeys(header), let identity = try? JSONDecoder().decode(Self.self, from: header),
              identity.projectHash.utf8.count == 64,
              identity.projectHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              (20...32).contains(identity.startTime.utf8.count), (20...32).contains(identity.lastUpdated.utf8.count),
              identity.uuid != nil else { throw SessionIndexError.changed }
        return identity
    }

    /// JSON decoders can disagree about repeated keys. The vendor emits ordinary
    /// ASCII keys at the top level. Ignore the contents of strings and nested values.
    private static func hasUniqueMetadataKeys(_ record: Data) -> Bool {
        let bytes = [UInt8](record)
        var keys = Set<String>()
        var depth = 0
        var nextTopLevelKey = false
        var quoted = false
        var escaped = false
        var keyStart: Int?
        for (offset, byte) in bytes.enumerated() {
            if quoted {
                if escaped {
                    escaped = false
                    continue
                }
                if byte == 0x5C {
                    escaped = true
                    continue
                }
                guard byte == 0x22 else { continue }
                quoted = false
                if let start = keyStart {
                    let key = bytes[start..<offset]
                    guard !key.isEmpty, key.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                        (97...122).contains($0) || $0 == 0x5F || $0 == 0x24 }),
                        keys.insert(String(decoding: key, as: UTF8.self)).inserted else { return false }
                    keyStart = nil
                }
                continue
            }
            switch byte {
            case 0x7B, 0x5B: // { [
                depth += 1
                if depth == 1 { nextTopLevelKey = true }
            case 0x7D, 0x5D: depth -= 1 // } ]
            case 0x2C where depth == 1: nextTopLevelKey = true // ,
            case 0x22: // "
                if depth == 1 && nextTopLevelKey {
                    keyStart = offset + 1
                    nextTopLevelKey = false
                }
                quoted = true
            default: break
            }
        }
        return !keys.contains("messages") && !keys.contains("$set") && !keys.contains("$rewindTo")
    }
}

private struct GeminiArchiveSelection: Equatable, Sendable {
    private static let maximumChatsEntries = 25_000
    private static let maximumSamePrefix = 64
    private static let maximumMembers = 32

    let parentID: UUID
    let sources: [GeminiArchiveSource]
    let logicalBytes: Int64
    private let chatsIdentity: SessionDirectoryIdentity
    private let childrenIdentity: SessionDirectoryIdentity

    init(primary: SessionFileReference) throws {
        try Task.checkCancellation()
        let chatsPath = Array(primary.relativeComponents.dropLast())
        guard let primaryName = primary.relativeComponents.last, primaryName.hasSuffix(".jsonl"),
              let prefix = SessionIndex.geminiMainSessionPrefix(primaryName), chatsPath.last == "chats",
              SessionIndex.geminiRuntimeRoots.contains(where: { chatsPath.count == $0.count + 3 && chatsPath.starts(with: $0 + ["tmp"]) }),
              let chats = try SessionDirectory(home: primary.home).descendant(chatsPath) else {
            throw SessionIndexError.changed
        }
        let chatsBefore = try chats.stamp()
        let primaryIdentity = try GeminiRecordingIdentity.read(primaryName, in: chats, version: primary.version)
        guard let parent = primaryIdentity.uuid, primaryIdentity.sessionId.hasPrefix(prefix),
              primaryIdentity.kind == nil || primaryIdentity.kind == "main" else { throw SessionIndexError.changed }
        let parentName = primaryIdentity.sessionId
        let candidates = try Self.primaryCandidates(in: chats, primaryName: primaryName, primaryVersion: primary.version,
                                                    prefix: prefix, parent: parent, parentName: parentName)
        guard let childDirectory = try chats.child(parentName) else { throw SessionIndexError.geminiArchiveNoSubagents }
        let childrenBefore = try childDirectory.stamp()
        let chatsURL = chatsPath.reduce(primary.home) { $0.appendingPathComponent($1, isDirectory: true) }
        let members = try Self.subagents(in: childDirectory, under: chatsURL.appendingPathComponent(parentName, isDirectory: true),
                                        parent: primaryIdentity)
        guard !members.isEmpty else { throw SessionIndexError.geminiArchiveNoSubagents }
        let all = [GeminiArchiveSource(url: chatsURL.appendingPathComponent(primaryName), version: primary.version)] + members
        var bytes: Int64 = 0
        for source in all {
            let (sum, overflow) = bytes.addingReportingOverflow(source.version.logicalBytes)
            guard !overflow else { throw SessionIndexError.unavailable }
            bytes = sum
        }

        for (name, version) in candidates { try chats.verifyIdentityFile(name, version: version) }
        for member in members { try childDirectory.verifyIdentityFile(member.url.lastPathComponent, version: member.version) }
        try Task.checkCancellation()
        guard let namedChats = try SessionDirectory(home: primary.home).descendant(chatsPath),
              try namedChats.stamp() == chatsBefore,
              let namedChildren = try namedChats.child(parentName), try namedChildren.stamp() == childrenBefore else {
            throw SessionIndexError.changed
        }
        parentID = parent
        sources = all
        logicalBytes = bytes
        chatsIdentity = chatsBefore.identity
        childrenIdentity = childrenBefore.identity
    }

    private static func primaryCandidates(
        in chats: SessionDirectory, primaryName: String, primaryVersion: SessionFileVersion,
        prefix: String, parent: UUID, parentName: String
    ) throws -> [String: SessionFileVersion] {
        var visited = 0
        var parentDirectorySeen = false
        var seen = Set([parent])
        var candidates: [String: SessionFileVersion] = [primaryName: primaryVersion]
        try chats.forEachName(requiresUTF8: true) { name in
            try Task.checkCancellation()
            visited += 1
            guard visited <= maximumChatsEntries else { throw SessionIndexError.unavailable }
            if UUID(uuidString: name) == parent {
                guard name == parentName, !parentDirectorySeen else { throw SessionIndexError.changed }
                parentDirectorySeen = true
            }
            guard name != primaryName, SessionIndex.geminiMainSessionPrefix(name) == prefix else { return true }
            // A legacy file can be a second copy left by migration. It cannot be
            // disambiguated by one JSONL metadata record, so decline the group.
            guard name.hasSuffix(".jsonl"), candidates.count < maximumSamePrefix,
                  let metadata = try chats.metadata(name) else { throw SessionIndexError.changed }
            let version = try SessionFileVersion(metadata, directoryDevice: chats.device)
            let identity = try GeminiRecordingIdentity.read(name, in: chats, version: version)
            guard let aliasID = identity.uuid, identity.sessionId.hasPrefix(prefix),
                  (identity.kind == nil || identity.kind == "main"), seen.insert(aliasID).inserted else {
                throw SessionIndexError.changed
            }
            candidates[name] = version
            return true
        }
        guard parentDirectorySeen else { throw SessionIndexError.geminiArchiveNoSubagents }
        return candidates
    }

    private static func subagents(
        in directory: SessionDirectory, under url: URL, parent: GeminiRecordingIdentity
    ) throws -> [GeminiArchiveSource] {
        var members: [GeminiArchiveSource] = []
        try directory.forEachName(requiresUTF8: true) { name in
            try Task.checkCancellation()
            guard members.count < maximumMembers - 1 else { throw SessionIndexError.geminiArchiveTooLarge }
            let childName = String(name.dropLast(".jsonl".count))
            guard name.hasSuffix(".jsonl"), let id = UUID(uuidString: childName), id.uuidString.lowercased() == childName,
                  childName != parent.sessionId, let info = try directory.metadata(name) else { throw SessionIndexError.changed }
            let version = try SessionFileVersion(info, directoryDevice: directory.device)
            let identity = try GeminiRecordingIdentity.read(name, in: directory, version: version)
            guard identity.kind == "subagent", identity.sessionId == childName, identity.projectHash == parent.projectHash else {
                throw SessionIndexError.changed
            }
            members.append(GeminiArchiveSource(url: url.appendingPathComponent(name), version: version))
            return true
        }
        return members.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }
}

fileprivate struct SessionFileReference: Sendable {
    let home: URL
    let relativeComponents: [String]
    let version: SessionFileVersion

    func validatedURL() throws -> URL {
        let root = try SessionDirectory(home: home)
        guard let parent = try root.descendant(Array(relativeComponents.dropLast())),
              let name = relativeComponents.last, let metadata = try parent.metadata(name),
              try SessionFileVersion(metadata, directoryDevice: parent.device) == version else {
            throw SessionIndexError.changed
        }
        return relativeComponents.reduce(home) { $0.appendingPathComponent($1) }
    }
}

fileprivate struct SessionFileVersion: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    let logicalBytes: Int64
    let allocatedBytes: Int64

    var lastModified: Date {
        Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1_000_000_000)
    }

    init(_ metadata: stat, directoryDevice: dev_t) throws {
        let (allocated, overflow) = metadata.st_blocks.multipliedReportingOverflow(by: 512)
        guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), metadata.st_uid == geteuid(),
              metadata.st_nlink == 1, metadata.st_dev == directoryDevice, metadata.st_size >= 0,
              !overflow, allocated >= 0 else { throw SessionIndexError.changed }
        device = metadata.st_dev
        inode = metadata.st_ino
        modifiedSeconds = metadata.st_mtimespec.tv_sec
        modifiedNanoseconds = metadata.st_mtimespec.tv_nsec
        changedSeconds = metadata.st_ctimespec.tv_sec
        changedNanoseconds = metadata.st_ctimespec.tv_nsec
        logicalBytes = metadata.st_size
        allocatedBytes = allocated
    }
}

private struct SessionDirectoryIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let birthNanoseconds: Int

    init(_ metadata: stat) {
        device = metadata.st_dev
        inode = metadata.st_ino
        birthSeconds = metadata.st_birthtimespec.tv_sec
        birthNanoseconds = metadata.st_birthtimespec.tv_nsec
    }
}

private struct SessionDirectoryStamp: Equatable {
    let identity: SessionDirectoryIdentity
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ metadata: stat) {
        identity = SessionDirectoryIdentity(metadata)
        modifiedSeconds = metadata.st_mtimespec.tv_sec
        modifiedNanoseconds = metadata.st_mtimespec.tv_nsec
        changedSeconds = metadata.st_ctimespec.tv_sec
        changedNanoseconds = metadata.st_ctimespec.tv_nsec
    }
}

fileprivate final class SessionDirectory {
    private static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private let descriptor: Int32
    let device: dev_t

    convenience init(home: URL) throws {
        try self.init(descriptor: Darwin.open(home.path, Self.flags), expected: nil)
    }

    private init(descriptor: Int32, expected: stat?) throws {
        guard descriptor >= 0 else { throw SessionIndexError.unavailable }
        var current = stat()
        guard fstat(descriptor, &current) == 0, current.st_uid == geteuid(),
              expected.map({ current.st_ino == $0.st_ino && current.st_dev == $0.st_dev }) != false else {
            close(descriptor)
            throw SessionIndexError.changed
        }
        self.descriptor = descriptor
        device = current.st_dev
    }

    deinit { close(descriptor) }

    func descendant(_ components: [String]) throws -> SessionDirectory? {
        var directory = self
        for name in components {
            guard let child = try directory.child(name) else { return nil }
            directory = child
        }
        return directory
    }

    func child(_ name: String, allowFiles: Bool = false) throws -> SessionDirectory? {
        guard let expected = try metadata(name) else { return nil }
        if allowFiles, expected.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) { return nil }
        guard expected.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), expected.st_dev == device else {
            throw SessionIndexError.changed
        }
        return try SessionDirectory(descriptor: openat(descriptor, name, Self.flags), expected: expected)
    }

    func metadata(_ name: String) throws -> stat? {
        var info = stat()
        if fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
        if errno == ENOENT { return nil }
        throw SessionIndexError.unavailable
    }

    fileprivate func stamp() throws -> SessionDirectoryStamp {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == geteuid() else { throw SessionIndexError.changed }
        return SessionDirectoryStamp(info)
    }

    func readFirstRecord(
        _ name: String, matching version: SessionFileVersion, maximumHeaderBytes: Int = 256 * 1024,
        isCancelled: () -> Bool
    ) throws -> Data {
        let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw SessionIndexError.unavailable }
        defer { close(file) }
        var current = stat()
        guard fstat(file, &current) == 0, try SessionFileVersion(current, directoryDevice: device) == version else {
            throw SessionIndexError.changed
        }

        // Some Codex headers include setup instructions. Decode only the first terminated record
        // within a fixed cap, and discard any bytes from a later record in the final buffer.
        var record = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while record.count <= maximumHeaderBytes {
            if isCancelled() { throw CancellationError() }
            let requested = min(buffer.count, maximumHeaderBytes + 1 - record.count)
            let count = buffer.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, requested) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            let bytes = buffer.prefix(count)
            if let newline = bytes.firstIndex(of: 0x0A) {
                record.append(contentsOf: bytes[..<newline])
                guard fstat(file, &current) == 0, try SessionFileVersion(current, directoryDevice: device) == version,
                      let named = try metadata(name),
                      try SessionFileVersion(named, directoryDevice: device) == version else {
                    throw SessionIndexError.changed
                }
                return record
            }
            record.append(contentsOf: bytes)
        }
        throw SessionIndexError.changed
    }

    func readIdentityFile(_ name: String, maximumBytes: Int) throws -> (data: Data, version: SessionFileVersion)? {
        guard let named = try metadata(name) else { return nil }
        let version = try SessionFileVersion(named, directoryDevice: device)
        guard version.logicalBytes > 0, version.logicalBytes <= maximumBytes else { throw SessionIndexError.unavailable }
        let file = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw SessionIndexError.unavailable }
        defer { close(file) }
        var current = stat()
        guard fstat(file, &current) == 0, try SessionFileVersion(current, directoryDevice: device) == version else {
            throw SessionIndexError.changed
        }
        var data = Data(count: Int(version.logicalBytes))
        try data.withUnsafeMutableBytes { buffer in
            var total = 0
            while total < buffer.count {
                let count = Darwin.read(file, buffer.baseAddress?.advanced(by: total), buffer.count - total)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw SessionIndexError.changed }
                total += count
            }
        }
        guard fstat(file, &current) == 0,
              try SessionFileVersion(current, directoryDevice: device) == version else { throw SessionIndexError.changed }
        try verifyIdentityFile(name, version: version)
        return (data, version)
    }

    func verifyIdentityFile(_ name: String, version: SessionFileVersion) throws {
        guard let named = try metadata(name), try SessionFileVersion(named, directoryDevice: device) == version else {
            throw SessionIndexError.changed
        }
    }

    func forEachName(requiresUTF8: Bool = false, _ body: (String) throws -> Bool) throws {
        let listing = openat(descriptor, ".", Self.flags)
        guard listing >= 0 else { throw SessionIndexError.unavailable }
        guard let stream = fdopendir(listing) else {
            close(listing)
            throw SessionIndexError.unavailable
        }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw SessionIndexError.unavailable }
                return
            }
            let count = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: count) {
                    String(bytes: UnsafeBufferPointer(start: $0, count: count), encoding: .utf8)
                }
            }
            guard let name else {
                if requiresUTF8 { throw SessionIndexError.changed }
                continue
            }
            guard name != ".", name != ".." else { continue }
            if try !body(name) { return }
        }
    }
}

enum SessionIndexError: LocalizedError, Equatable {
    case changed, unavailable, ambiguousCodexID, parentUnavailable
    case geminiArchiveNoSubagents, geminiArchiveTooLarge

    var errorDescription: String? {
        switch self {
        case .parentUnavailable: L10n.text("The Claude Code parent session is unavailable in this project.")
        case .geminiArchiveNoSubagents: L10n.text("No local Gemini subagent transcripts were found for this session.")
        case .geminiArchiveTooLarge: L10n.text("This Gemini session has too many local subagent transcripts to archive together.")
        default: nil
        }
    }
}
