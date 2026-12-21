import Combine
import Darwin
import Foundation

public enum StorageHistoryPeriod: String, CaseIterable, Sendable {
    case day, week, month

    fileprivate var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
}

public struct StorageHistoryApp: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let allocatedBytes: Int64

    public init(id: String, allocatedBytes: Int64) {
        self.id = id
        self.allocatedBytes = allocatedBytes
    }
}

public struct StorageHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let recordedAt: Date
    public let apps: [StorageHistoryApp]

    public init(recordedAt: Date, apps: [StorageHistoryApp]) {
        self.recordedAt = recordedAt
        self.apps = apps
    }

    public var id: Date { recordedAt }
    public var totalAllocatedBytes: Int64 {
        apps.reduce(0) { total, app in
            let (next, overflow) = total.addingReportingOverflow(max(0, app.allocatedBytes))
            return overflow ? Int64.max : next
        }
    }
}

public struct StorageHistoryTrend: Equatable, Sendable {
    public let current: StorageHistoryEntry
    public let previous: StorageHistoryEntry?

    /// A change in the apps scanned makes the combined totals incomparable.
    public var deltaAllocatedBytes: Int64? {
        guard let previous, current.apps.map(\.id) == previous.apps.map(\.id) else { return nil }
        return current.totalAllocatedBytes - previous.totalAllocatedBytes
    }

    public func deltaAllocatedBytes(for appID: String) -> Int64? {
        guard let before = previous?.apps.first(where: { $0.id == appID }),
              let after = current.apps.first(where: { $0.id == appID }) else { return nil }
        return after.allocatedBytes - before.allocatedBytes
    }

    public var notableGrowthBytes: Int64? {
        guard let delta = deltaAllocatedBytes, delta >= 1_000_000_000,
              let previous, previous.totalAllocatedBytes > 0 else { return nil }
        let baseline = previous.totalAllocatedBytes
        let minimum = baseline / 10 + (baseline % 10 == 0 ? 0 : 1)
        guard delta >= minimum else { return nil }
        return delta
    }
}

public enum DiskGrowthPermission: Sendable {
    case notDetermined, denied, authorized, quiet, unavailable

    public var canNotify: Bool { self == .authorized || self == .quiet }
}

public enum DiskGrowthDelivery: String, Sendable {
    case scheduled, failed, unconfirmed
}

public struct DiskGrowthAlert: Equatable, Sendable {
    public let identifier: String
    public let growthBytes: Int64
    public let quiet: Bool
}

@MainActor
public final class DiskGrowthNotifications: ObservableObject {
    public struct Client {
        let checkPermission: @MainActor () async -> DiskGrowthPermission
        let requestPermission: @MainActor () async -> DiskGrowthPermission
        let schedule: @MainActor (DiskGrowthAlert) async -> DiskGrowthDelivery

        public init(
            checkPermission: @escaping @MainActor () async -> DiskGrowthPermission,
            requestPermission: @escaping @MainActor () async -> DiskGrowthPermission,
            schedule: @escaping @MainActor (DiskGrowthAlert) async -> DiskGrowthDelivery
        ) {
            self.checkPermission = checkPermission
            self.requestPermission = requestPermission
            self.schedule = schedule
        }
    }

    private static let allowedKey = "storageGrowthAlertsAllowed"
    private static let latestAlertKey = "storageGrowthLatestAlertTime"
    private static let latestAttemptKey = "storageGrowthLatestAttemptTime"
    private static let deliveryKey = "storageGrowthLatestAlertOutcome"

    @Published public private(set) var enabled: Bool
    @Published public private(set) var permission: DiskGrowthPermission?
    @Published public private(set) var requesting = false
    @Published public private(set) var delivery: DiskGrowthDelivery?
    @Published public private(set) var latestScheduled: Date?
    private let client: Client
    private let defaults: UserDefaults
    private let calendar: Calendar
    private var checking = false
    private var refreshing = false
    private var consentRevision = 0

    public init(client: Client, defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent) {
        self.client = client
        self.defaults = defaults
        self.calendar = calendar
        enabled = defaults.bool(forKey: Self.allowedKey)
        latestScheduled = Self.timestamp(forKey: Self.latestAlertKey, in: defaults)
        delivery = defaults.string(forKey: Self.deliveryKey).flatMap(DiskGrowthDelivery.init(rawValue:))
            ?? (latestScheduled == nil ? nil : .scheduled)
    }

    public func refreshPermission() async {
        guard !refreshing, !requesting else { return }
        refreshing = true
        defer { refreshing = false }
        let revision = consentRevision
        let current = await client.checkPermission()
        guard revision == consentRevision, !Task.isCancelled else { return }
        permission = current
    }

    public func enable() async {
        guard !enabled, !requesting, !Task.isCancelled else { return }
        requesting = true
        defer { requesting = false }
        consentRevision += 1
        let revision = consentRevision
        var current = await client.checkPermission()
        guard revision == consentRevision, !Task.isCancelled else { return }
        if current == .notDetermined { current = await client.requestPermission() }
        guard revision == consentRevision, !Task.isCancelled else { return }
        permission = current
        if current.canNotify { setEnabled(true) }
    }

    public func disable() {
        consentRevision += 1
        setEnabled(false)
    }

    public func evaluate(now: Date, trend: () async throws -> StorageHistoryTrend?) async {
        guard enabled, !checking, !Task.isCancelled, now.timeIntervalSince1970.isFinite,
              !alreadyAttempted(on: now) else { return }
        checking = true
        defer { checking = false }
        let revision = consentRevision
        guard let current = try? await trend(), let growth = current.notableGrowthBytes,
              revision == consentRevision, !Task.isCancelled else { return }
        let status = await client.checkPermission()
        guard revision == consentRevision, !Task.isCancelled else { return }
        permission = status
        guard status.canNotify, !alreadyAttempted(on: now) else { return }

        let day = calendar.startOfDay(for: now).timeIntervalSince1970
        // Record the attempt before handing off to macOS, whose callback may time out after accepting it.
        defaults.set(now.timeIntervalSince1970, forKey: Self.latestAttemptKey)
        defaults.set(DiskGrowthDelivery.unconfirmed.rawValue, forKey: Self.deliveryKey)
        let alert = DiskGrowthAlert(identifier: "storage-growth-\(day)", growthBytes: growth, quiet: status == .quiet)
        let result = await client.schedule(alert)
        if result == .scheduled {
            defaults.set(now.timeIntervalSince1970, forKey: Self.latestAlertKey)
            latestScheduled = now
        }
        recordDelivery(result)
    }

    private func alreadyAttempted(on date: Date) -> Bool {
        let startOfDay = calendar.startOfDay(for: date)
        return [Self.latestAttemptKey, Self.latestAlertKey].contains { key in
            Self.timestamp(forKey: key, in: defaults).map { $0 >= startOfDay } ?? false
        }
    }

    private static func timestamp(forKey key: String, in defaults: UserDefaults) -> Date? {
        guard let seconds = (defaults.object(forKey: key) as? NSNumber)?.doubleValue, seconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.allowedKey)
        self.enabled = enabled
    }

    private func recordDelivery(_ result: DiskGrowthDelivery) {
        defaults.set(result.rawValue, forKey: Self.deliveryKey)
        delivery = result
    }
}

public struct StorageHistorySnapshot: Equatable, Sendable {
    public let entries: [StorageHistoryEntry]
    public let trend: StorageHistoryTrend?
}

/// Keeps one complete measurement per local calendar day in the app's own history folder.
public actor StorageHistory {
    // Persist only stable identifiers from all 148 built-in macOS discovery rules.
    public static let supportedIDs: Set<String> = [
        "openai-codex", "openai-chatgpt-classic", "claude-desktop", "claude-code", "gemini-desktop", "gemini-cli", "gemini-web-chrome",
        "cursor", "windsurf", "antigravity", "antigravity-ide", "opencode", "ollama", "lm-studio",
        "trae", "zed", "continue-dev", "cline", "roo-code", "huggingface-cache",
        "goose", "playwright-mcp", "uv-cache", "aider", "openhands",
        "llama-cpp", "comfyui", "jan", "kilo-code", "pytorch-cache",
        "kiro-ide", "amp", "qwen-code", "warp", "claude-mem", "embedding-cache",
        "omlx", "openclaw", "modelscope-cache",
        "draw-things", "docker-models", "anythingllm",
        "cherry-studio", "macwhisper", "gpt4all",
        "pinokio", "kagglehub-cache", "superwhisper", "vllm-cache", "msty-studio", "diffusionbee", "exo", "triton-cache", "invokeai", "pixi-cache", "keras-cache", "perplexity-desktop", "conda-cache", "paddle-cache", "ocr-vision-cache", "pip-cache", "nltk-data", "ml-compiler-cache", "wandb-cache", "flashinfer-jax-cache", "nlp-models", "poetry-cache", "tts-models", "bentoml-store", "tabby-ml", "cupy-numba-cache", "flair-allennlp", "docling-models", "rembg-deepface-models", "cuda-torch-extensions", "sglang-cache", "dspy-cache", "fvcore-detectron2", "llamaindex-cache", "crawl4ai-cache", "sklearn-data", "fiftyone-zoo", "argos-translate", "fastai-cache", "tfds-data", "onnx-pyg-cache", "clearml-cache", "voiceink", "crewai-storage", "gradio-cache", "stability-matrix", "n8n-local", "langflow", "flowise", "letta", "open-webui", "foundry-local", "ramalama", "krita-ai-diffusion", "podman-ai-lab", "github-copilot-cli", "mistral-vibe", "factory-droid", "localai", "crush", "auggie", "jetbrains-junie", "pi-agent", "chatbox", "hermes-agent", "promptfoo", "rovo-dev", "kimi-code", "open-interpreter", "grok-cli", "inspect-ai", "codebuddy", "arize-phoenix", "fabric-cli", "forgecode", "pearai", "void-editor", "oh-my-pi", "zcode-cli", "amazon-q", "qoder-ide", "browser-use", "codebuff", "tabnine", "mem0", "devin-cli", "sourcegraph-cody", "plandex", "aichat", "gptme", "llm-cli", "mempalace", "agentmemory", "shell-gpt", "deepseek-harness", "chromadb-cache", "litellm-cache", "composio", "dvc-cache", "mlflow", "label-studio", "zenml", "weaviate-embedded",
    ]
    private static let retentionDays = 365
    private let calendar: Calendar
    private let file: StorageHistoryFile

    public init() {
        self.init(
            home: FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
            calendar: .autoupdatingCurrent
        )
    }

    init(home: URL, calendar: Calendar) {
        self.calendar = calendar
        file = StorageHistoryFile(home: home)
    }

    public func record(report: ScanReport, date: Date = Date()) throws {
        guard !report.hasIncompleteCoverage, !report.apps.isEmpty,
              report.apps.allSatisfy({ $0.issues.isEmpty }) else { return }
        let entry = StorageHistoryEntry(
            recordedAt: date,
            apps: report.apps.map {
                StorageHistoryApp(id: $0.id, allocatedBytes: $0.allocatedBytes)
            }.sorted { $0.id < $1.id }
        )
        guard Self.isValid(entry) else { return }

        _ = try file.withDirectory(create: true) { directory in
            let existing = try load(from: directory)
            let updated = dailyEntries(existing + [entry])
            if updated != existing {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                encoder.outputFormatting = [.sortedKeys]
                try file.write(encoder.encode(updated), to: directory)
            }
        }
    }

    public func entries() throws -> [StorageHistoryEntry] {
        try file.withDirectory { directory in dailyEntries(try load(from: directory)) } ?? []
    }

    public func trend(_ period: StorageHistoryPeriod, relativeTo date: Date = Date()) throws -> StorageHistoryTrend? {
        try snapshot(period, relativeTo: date).trend
    }

    public func snapshot(_ period: StorageHistoryPeriod, relativeTo date: Date = Date()) throws -> StorageHistorySnapshot {
        let all = try entries()
        return StorageHistorySnapshot(entries: all, trend: trend(in: all, period: period, date: date))
    }

    public func clear() throws {
        _ = try file.withDirectory { directory in try file.clear(from: directory) }
    }

    /// Read-only synchronous snapshot lookup for headless CLI `--diff` without mutating history.
    public static func readEntriesSync(
        home: URL = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    ) -> [StorageHistoryEntry] {
        let file = StorageHistoryFile(home: home)
        guard let data = (try? file.withDirectory { directory in try file.read(from: directory) }) ?? nil else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let entries = try? decoder.decode([StorageHistoryEntry].self, from: data),
              entries.count <= Self.retentionDays,
              entries.allSatisfy(Self.isValid) else {
            return []
        }
        return entries.sorted { $0.recordedAt < $1.recordedAt }
    }

    /// Compares a live `ScanReport` against the best prior saved snapshot (default ~7 days ago).
    public static func latestDiffSync(
        against report: ScanReport,
        now: Date = Date(),
        preferredLookbackDays: Int = 7,
        home: URL = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    ) -> StorageSnapshotDiff? {
        guard !report.apps.isEmpty else { return nil }
        let existing = readEntriesSync(home: home)
        let current = StorageHistoryEntry(
            recordedAt: now,
            apps: report.apps
                .map { StorageHistoryApp(id: $0.id, allocatedBytes: $0.allocatedBytes) }
                .sorted { $0.id < $1.id }
        )
        guard let baseline = StorageSnapshotDiff.defaultBaseline(
            in: existing,
            for: current,
            preferredLookbackDays: preferredLookbackDays
        ) else {
            return nil
        }
        return StorageSnapshotDiff.compare(baseline: baseline, current: current)
    }

    private func trend(in entries: [StorageHistoryEntry], period: StorageHistoryPeriod, date: Date) -> StorageHistoryTrend? {
        let component = period.component
        guard let interval = calendar.dateInterval(of: component, for: date),
              let current = entries.last(where: { $0.recordedAt >= interval.start && $0.recordedAt <= date }) else {
            return nil
        }
        let previousStart = calendar.date(byAdding: component, value: -1, to: interval.start)
        let previous = previousStart.flatMap { start in
            entries.last { $0.recordedAt >= start && $0.recordedAt < interval.start }
        }
        return StorageHistoryTrend(current: current, previous: previous)
    }

    private func dailyEntries(_ entries: [StorageHistoryEntry]) -> [StorageHistoryEntry] {
        let ordered = entries.sorted { $0.recordedAt < $1.recordedAt }
        guard let last = ordered.last,
              let earliest = calendar.date(
                  byAdding: .day, value: 1 - Self.retentionDays, to: calendar.startOfDay(for: last.recordedAt)
              ) else { return [] }

        var byDay: [Date: StorageHistoryEntry] = [:]
        for entry in ordered where entry.recordedAt >= earliest {
            byDay[calendar.startOfDay(for: entry.recordedAt)] = entry
        }
        return byDay.values.sorted { $0.recordedAt < $1.recordedAt }
    }

    private func load(from directory: Int32) throws -> [StorageHistoryEntry] {
        guard let contents = try file.read(from: directory) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let entries = try decoder.decode([StorageHistoryEntry].self, from: contents)
        guard entries.count <= Self.retentionDays, entries.allSatisfy(Self.isValid) else {
            throw StorageHistoryError.invalidContents
        }
        return entries
    }

    private static func isValid(_ entry: StorageHistoryEntry) -> Bool {
        guard entry.recordedAt.timeIntervalSince1970.isFinite, !entry.apps.isEmpty else { return false }
        var previousID: String?
        var total: Int64 = 0
        for app in entry.apps {
            let (next, overflow) = total.addingReportingOverflow(app.allocatedBytes)
            guard supportedIDs.contains(app.id), app.allocatedBytes >= 0, !overflow,
                  previousID.map({ $0 < app.id }) ?? true else { return false }
            previousID = app.id
            total = next
        }
        return true
    }
}

private enum StorageHistoryError: Error {
    case unavailable, unsafeLocation, invalidContents, busy
}

private struct StorageHistoryFile: Sendable {
    private static let name = "storage-history.json"
    private static let pendingName = ".pending-storage-history.json"
    private static let maximumBytes = 256 * 1024
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    let home: URL

    func withDirectory<Result>(create: Bool = false, operation: (Int32) throws -> Result) throws -> Result? {
        var directory = Darwin.open(home.path, Self.directoryFlags)
        guard directory >= 0 else { throw StorageHistoryError.unavailable }
        defer { close(directory) }
        let device = try directoryMetadata(directory).st_dev

        let path = ["Library", "Application Support", "AI Storage Map", "History"]
        for (index, name) in path.enumerated() {
            var child = openat(directory, name, Self.directoryFlags)
            if child < 0 && errno == ENOENT && create && index >= 2 {
                guard mkdirat(directory, name, 0o700) == 0 || errno == EEXIST else {
                    throw StorageHistoryError.unavailable
                }
                child = openat(directory, name, Self.directoryFlags)
            }
            if child < 0 && errno == ENOENT { return nil }
            guard child >= 0 else { throw StorageHistoryError.unsafeLocation }
            close(directory)
            directory = child
            let metadata = try directoryMetadata(directory)
            guard metadata.st_dev == device, index < path.count - 1 || metadata.st_mode & 0o077 == 0 else {
                throw StorageHistoryError.unsafeLocation
            }
        }

        guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw StorageHistoryError.busy }
        defer { flock(directory, LOCK_UN) }
        return try operation(directory)
    }

    func read(from directory: Int32) throws -> Data? {
        let descriptor = openat(directory, Self.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if descriptor < 0 && errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw StorageHistoryError.unsafeLocation }
        defer { close(descriptor) }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, isOwnedFile(metadata) else {
            throw StorageHistoryError.unsafeLocation
        }
        guard (0...Int64(Self.maximumBytes)).contains(metadata.st_size) else {
            throw StorageHistoryError.invalidContents
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let contents = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
        guard contents.count == metadata.st_size, contents.count <= Self.maximumBytes else {
            throw StorageHistoryError.invalidContents
        }
        return contents
    }

    func write(_ contents: Data, to directory: Int32) throws {
        guard contents.count <= Self.maximumBytes else { throw StorageHistoryError.invalidContents }
        let name = Self.pendingName
        try remove(name, from: directory)
        let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
        let descriptor = openat(directory, name, flags, 0o600)
        guard descriptor >= 0 else { throw StorageHistoryError.unavailable }
        defer {
            close(descriptor)
            unlinkat(directory, name, 0)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try handle.write(contentsOf: contents)
        guard fsync(descriptor) == 0 else { throw StorageHistoryError.unavailable }
        _ = try knownFile(Self.name, in: directory)
        guard renameat(directory, name, directory, Self.name) == 0 else {
            throw StorageHistoryError.unavailable
        }
    }

    func clear(from directory: Int32) throws {
        try remove(Self.pendingName, from: directory)
        try remove(Self.name, from: directory)
    }

    private func remove(_ name: String, from directory: Int32) throws {
        guard try knownFile(name, in: directory) else { return }
        guard unlinkat(directory, name, 0) == 0 else { throw StorageHistoryError.unavailable }
    }

    private func knownFile(_ name: String, in directory: Int32) throws -> Bool {
        var metadata = stat()
        guard fstatat(directory, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw StorageHistoryError.unavailable
        }
        guard isOwnedFile(metadata) else { throw StorageHistoryError.unsafeLocation }
        return true
    }

    private func isOwnedFile(_ metadata: stat) -> Bool {
        metadata.st_mode & mode_t(S_IFMT) == S_IFREG && metadata.st_mode & 0o077 == 0 &&
            metadata.st_uid == geteuid() && metadata.st_nlink == 1
    }

    private func directoryMetadata(_ descriptor: Int32) throws -> stat {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_uid == geteuid(),
              metadata.st_mode & mode_t(S_IFMT) == S_IFDIR, metadata.st_mode & 0o022 == 0 else {
            throw StorageHistoryError.unsafeLocation
        }
        return metadata
    }
}
