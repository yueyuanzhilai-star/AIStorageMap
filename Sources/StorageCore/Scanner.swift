import Darwin
import Foundation

public enum StorageCategory: String, Codable, CaseIterable, Sendable {
    case cache, logs, sessions, appData, environment, models, unknown

    public var displayName: String {
        switch self {
        case .cache: L10n.text("Cache and temporary files")
        case .logs: L10n.text("Logs")
        case .sessions: L10n.text("Sessions and work history")
        case .appData: L10n.text("App data")
        case .environment: L10n.text("Runtime environment")
        case .models: L10n.text("Local models")
        case .unknown: L10n.text("Other data")
        }
    }
}

/// Identifies the declared role of a location for review. It does not grant cleanup permission.
public enum StorageRole: String, Codable, Sendable {
    case systemCache, componentCache, webResponseCache, temporary, diagnosticLog
    case workHistory, appState, runtime, localModels, unclassified
    case coworkRuntime, coworkTaskData
}

public struct ScanRoot: Sendable {
    public let url: URL
    public let category: StorageCategory
    public let role: StorageRole
    let isDesktopLeftoverRoot: Bool?
    let expectedFileType: mode_t?

    public init(url: URL, category: StorageCategory, role: StorageRole = .unclassified) {
        self.init(url: url, category: category, role: role, isDesktopLeftoverRoot: nil)
    }

    init(
        url: URL, category: StorageCategory, role: StorageRole,
        isDesktopLeftoverRoot: Bool?, expectedFileType: mode_t? = nil
    ) {
        self.url = url
        self.category = category
        self.role = role
        self.isDesktopLeftoverRoot = isDesktopLeftoverRoot
        self.expectedFileType = expectedFileType
    }
}

public enum DesktopInstallation: String, Codable, Sendable {
    case installed
    case bundleNotFoundInApplications
}

public struct ScanTarget: Sendable {
    public let id: String
    public let name: String
    public let version: String?
    public let roots: [ScanRoot]
    public let desktopInstallation: DesktopInstallation?

    public init(
        id: String, name: String, version: String? = nil, roots: [ScanRoot],
        desktopInstallation: DesktopInstallation? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.roots = roots
        self.desktopInstallation = desktopInstallation
    }
}

public enum ScanCoverage: String, Codable, Sendable {
    case complete, partial, notScanned
}

public struct ScanIssue: Codable, Sendable {
    public let path: String
    public let reason: String
}

public struct CategoryUsage: Codable, Sendable {
    public let category: StorageCategory
    public let bytes: Int64
    public let allocatedBytes: Int64

    public init(category: StorageCategory, bytes: Int64, allocatedBytes: Int64) {
        self.category = category
        self.bytes = bytes
        self.allocatedBytes = allocatedBytes
    }
}

public struct LocationUsage: Codable, Identifiable, Sendable {
    public let path: String
    public let category: StorageCategory
    public let role: StorageRole
    /// Measured bytes attributed to this location. Check status before displaying a value.
    public let bytes: Int64
    public let allocatedBytes: Int64
    public let status: ScanCoverage
    public let issues: [ScanIssue]
    public let hasCountedElsewhere: Bool
    public let skippedSymbolicLinkCount: Int
    /// Metadata-only result for a complete scan of the known Claude Wasm cache root.
    public let containsCompiledWasmEntries: Bool?
    /// A canonical, directly nested Chromium cache entry seen during a scoped metadata scan.
    public let containsCompiledCacheEntries: Bool?
    /// The scoped WebGPU ranking file has room for ranking records. Preview checks the live entries.
    public let hasIndexedShaderData: Bool?
    /// This location is in the exact desktop leftover rule. Bundle absence is a separate check.
    public let isDesktopLeftoverRoot: Bool?
    /// Duplicate hard-link directory entries skipped for this location to avoid double-counting.
    public let deduplicatedHardLinkCount: Int?
    /// Bytes avoided from double-counting across deduplicated hard-link entries in this location.
    public let deduplicatedHardLinkBytes: Int64?
    /// Read-only `mtime` age stratification across allocated disk blocks in this location.
    public let ageBreakdown: StorageAgeBreakdown?
    /// Cloud-only / dataless placeholders (`SF_DATALESS`) skipped without triggering downloads.
    public let cloudOnlyFileCount: Int?
    /// Logical size of skipped cloud-only placeholders (occupying 0 B locally).
    public let cloudOnlyLogicalBytes: Int64?

    public var id: String { path }

    /// Unallocated logical space (e.g. sparse VM disk images or APFS compression).
    public var sparseSavingsBytes: Int64 {
        max(0, bytes - allocatedBytes)
    }

    /// True when logical size significantly exceeds allocated disk blocks (>= 1 MiB and >= 10%).
    public var hasSignificantSparseSavings: Bool {
        guard bytes > 0 else { return false }
        return sparseSavingsBytes >= 1_048_576 && Double(sparseSavingsBytes) / Double(bytes) >= 0.10
    }

    /// Fraction of logical size currently backed by allocated disk blocks (0...1).
    public var allocatedRatio: Double {
        guard bytes > 0 else { return 1 }
        return min(max(Double(allocatedBytes) / Double(bytes), 0), 1)
    }

    public var effectiveDeduplicatedHardLinkCount: Int {
        deduplicatedHardLinkCount ?? 0
    }

    public var effectiveDeduplicatedHardLinkBytes: Int64 {
        deduplicatedHardLinkBytes ?? 0
    }

    public var effectiveCloudOnlyFileCount: Int {
        cloudOnlyFileCount ?? 0
    }

    public var effectiveCloudOnlyLogicalBytes: Int64 {
        cloudOnlyLogicalBytes ?? 0
    }

    init(
        path: String, category: StorageCategory, role: StorageRole, bytes: Int64,
        allocatedBytes: Int64, status: ScanCoverage, issues: [ScanIssue],
        hasCountedElsewhere: Bool, skippedSymbolicLinkCount: Int = 0,
        containsCompiledWasmEntries: Bool? = nil,
        containsCompiledCacheEntries: Bool? = nil, hasIndexedShaderData: Bool? = nil,
        isDesktopLeftoverRoot: Bool? = nil,
        deduplicatedHardLinkCount: Int? = nil,
        deduplicatedHardLinkBytes: Int64? = nil,
        ageBreakdown: StorageAgeBreakdown? = nil,
        cloudOnlyFileCount: Int? = nil,
        cloudOnlyLogicalBytes: Int64? = nil
    ) {
        self.path = path
        self.category = category
        self.role = role
        self.bytes = bytes
        self.allocatedBytes = allocatedBytes
        self.status = status
        self.issues = issues
        self.hasCountedElsewhere = hasCountedElsewhere
        self.skippedSymbolicLinkCount = skippedSymbolicLinkCount
        self.containsCompiledWasmEntries = containsCompiledWasmEntries
        self.containsCompiledCacheEntries = containsCompiledCacheEntries
        self.hasIndexedShaderData = hasIndexedShaderData
        self.isDesktopLeftoverRoot = isDesktopLeftoverRoot
        self.deduplicatedHardLinkCount = deduplicatedHardLinkCount
        self.deduplicatedHardLinkBytes = deduplicatedHardLinkBytes
        self.ageBreakdown = ageBreakdown
        self.cloudOnlyFileCount = cloudOnlyFileCount
        self.cloudOnlyLogicalBytes = cloudOnlyLogicalBytes
    }
}

public struct AppUsage: Codable, Sendable {
    public let id: String
    public let name: String
    public let version: String?
    /// Logical file bytes counted once across the scan.
    public let bytes: Int64
    /// An estimate from file allocation metadata. Cloned files may share blocks.
    public let allocatedBytes: Int64
    public let rootPaths: [String]
    public let categories: [CategoryUsage]
    public let issues: [ScanIssue]
    public let status: ScanCoverage
    public let scannedRootCount: Int
    public let hasSharedStorage: Bool
    public let skippedSymbolicLinkCount: Int
    /// Earlier report versions did not include per-location measurements.
    public let locations: [LocationUsage]?
    /// Absent in older reports and for profiles which are not confirmed desktop bundle data.
    public internal(set) var desktopInstallation: DesktopInstallation? = nil
    /// Duplicate hard-link directory entries skipped across this app's roots.
    public let deduplicatedHardLinkCount: Int?
    /// Bytes avoided from double-counting across deduplicated hard-link entries.
    public let deduplicatedHardLinkBytes: Int64?
    /// Read-only `max(mtime, atime)` age stratification across this app's allocated disk blocks.
    public let ageBreakdown: StorageAgeBreakdown?
    /// Read-only Top-K largest individual regular files observed during scanning (zero extra syscalls).
    public let largestFiles: [LargestFileEntry]?
    /// Cloud-only / dataless placeholders (`SF_DATALESS`) skipped across this app's roots.
    public let cloudOnlyFileCount: Int?
    /// Logical size of skipped cloud-only placeholders (occupying 0 B locally).
    public let cloudOnlyLogicalBytes: Int64?

    public init(
        id: String,
        name: String,
        version: String?,
        bytes: Int64,
        allocatedBytes: Int64,
        rootPaths: [String],
        categories: [CategoryUsage],
        issues: [ScanIssue],
        status: ScanCoverage,
        scannedRootCount: Int,
        hasSharedStorage: Bool,
        skippedSymbolicLinkCount: Int,
        locations: [LocationUsage]?,
        desktopInstallation: DesktopInstallation? = nil,
        deduplicatedHardLinkCount: Int? = nil,
        deduplicatedHardLinkBytes: Int64? = nil,
        ageBreakdown: StorageAgeBreakdown? = nil,
        largestFiles: [LargestFileEntry]? = nil,
        cloudOnlyFileCount: Int? = nil,
        cloudOnlyLogicalBytes: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.bytes = bytes
        self.allocatedBytes = allocatedBytes
        self.rootPaths = rootPaths
        self.categories = categories
        self.issues = issues
        self.status = status
        self.scannedRootCount = scannedRootCount
        self.hasSharedStorage = hasSharedStorage
        self.skippedSymbolicLinkCount = skippedSymbolicLinkCount
        self.locations = locations
        self.desktopInstallation = desktopInstallation
        self.deduplicatedHardLinkCount = deduplicatedHardLinkCount
        self.deduplicatedHardLinkBytes = deduplicatedHardLinkBytes
        self.ageBreakdown = ageBreakdown
        self.largestFiles = largestFiles
        self.cloudOnlyFileCount = cloudOnlyFileCount
        self.cloudOnlyLogicalBytes = cloudOnlyLogicalBytes
    }

    public var effectiveLargestFiles: [LargestFileEntry] {
        largestFiles ?? []
    }

    public var effectiveAgeBreakdown: StorageAgeBreakdown {
        ageBreakdown ?? .empty
    }

    public var staleAllocatedBytes: Int64 {
        effectiveAgeBreakdown.staleBytes
    }

    /// True when immutable local model weights represent at least half of this tool's allocated disk blocks.
    public var isModelWeightDominated: Bool {
        guard allocatedBytes > 0 else { return false }
        let modelBytes = categories
            .filter { $0.category == .models }
            .reduce(Int64(0)) { saturatedSum($0, $1.allocatedBytes) }
        return Double(modelBytes) / Double(allocatedBytes) >= 0.50
    }

    /// Unallocated logical space (e.g. sparse VM disk images or APFS compression).
    public var sparseSavingsBytes: Int64 {
        max(0, bytes - allocatedBytes)
    }

    /// True when logical size significantly exceeds allocated disk blocks (>= 1 MiB and >= 10%).
    public var hasSignificantSparseSavings: Bool {
        guard bytes > 0 else { return false }
        return sparseSavingsBytes >= 1_048_576 && Double(sparseSavingsBytes) / Double(bytes) >= 0.10
    }

    /// Fraction of logical size currently backed by allocated disk blocks (0...1).
    public var allocatedRatio: Double {
        guard bytes > 0 else { return 1 }
        return min(max(Double(allocatedBytes) / Double(bytes), 0), 1)
    }

    public var effectiveDeduplicatedHardLinkCount: Int {
        deduplicatedHardLinkCount ?? 0
    }

    public var effectiveDeduplicatedHardLinkBytes: Int64 {
        deduplicatedHardLinkBytes ?? 0
    }

    public var effectiveCloudOnlyFileCount: Int {
        cloudOnlyFileCount ?? 0
    }

    public var effectiveCloudOnlyLogicalBytes: Int64 {
        cloudOnlyLogicalBytes ?? 0
    }

    public var desktopLeftoverLocations: [LocationUsage] {
        guard desktopInstallation == .bundleNotFoundInApplications, let locations else { return [] }
        // Reports from before per-location markers included only known desktop roots in this case.
        guard locations.contains(where: { $0.isDesktopLeftoverRoot != nil }) else { return locations }
        return locations.filter { $0.isDesktopLeftoverRoot == true }
    }

    public var desktopLeftoverAllocatedBytes: Int64 {
        guard desktopInstallation == .bundleNotFoundInApplications, status != .notScanned else { return 0 }
        guard locations != nil else { return allocatedBytes }
        return desktopLeftoverLocations.reduce(0) { sum, location in
            location.status == .notScanned ? sum : saturatedSum(sum, location.allocatedBytes)
        }
    }

    public var isMeasuredDesktopLeftover: Bool {
        desktopLeftoverAllocatedBytes > 0
    }
}

public struct ScanReport: Codable, Sendable {
    public let apps: [AppUsage]
    public let totalBytes: Int64
    public let totalAllocatedBytes: Int64
    public let elapsed: TimeInterval
    public let cancelled: Bool
    /// Read-only exact-size metadata duplicate candidates across distinct inodes (zero extra syscalls).
    public let duplicateCandidateGroups: [DuplicateCandidateGroup]?

    public init(
        apps: [AppUsage],
        totalBytes: Int64,
        totalAllocatedBytes: Int64,
        elapsed: TimeInterval,
        cancelled: Bool,
        duplicateCandidateGroups: [DuplicateCandidateGroup]? = nil
    ) {
        self.apps = apps
        self.totalBytes = totalBytes
        self.totalAllocatedBytes = totalAllocatedBytes
        self.elapsed = elapsed
        self.cancelled = cancelled
        self.duplicateCandidateGroups = duplicateCandidateGroups
    }

    public var hasIncompleteCoverage: Bool {
        cancelled || apps.contains { $0.status != .complete }
    }

    public var totalSparseSavingsBytes: Int64 {
        apps.reduce(0) { saturatedSum($0, $1.sparseSavingsBytes) }
    }

    public var hasSignificantSparseSavings: Bool {
        guard totalBytes > 0 else { return false }
        return totalSparseSavingsBytes >= 1_048_576 && Double(totalSparseSavingsBytes) / Double(totalBytes) >= 0.05
    }

    public var totalDeduplicatedHardLinkCount: Int {
        apps.reduce(0) { $0 + $1.effectiveDeduplicatedHardLinkCount }
    }

    public var totalDeduplicatedHardLinkBytes: Int64 {
        apps.reduce(0) { saturatedSum($0, $1.effectiveDeduplicatedHardLinkBytes) }
    }

    public var totalCloudOnlyFileCount: Int {
        apps.reduce(0) { $0 + $1.effectiveCloudOnlyFileCount }
    }

    public var totalCloudOnlyLogicalBytes: Int64 {
        apps.reduce(0) { saturatedSum($0, $1.effectiveCloudOnlyLogicalBytes) }
    }

    public var totalAgeBreakdown: StorageAgeBreakdown {
        apps.reduce(.empty) { $0 + $1.effectiveAgeBreakdown }
    }

    public var totalStaleAllocatedBytes: Int64 {
        totalAgeBreakdown.staleBytes
    }

    public var includesModelWeights: Bool {
        apps.contains { app in
            app.categories.contains { $0.category == .models && $0.allocatedBytes > 0 }
        }
    }

    public func topLargestFiles(limit: Int = LargestFilesCollector.defaultCLILimit) -> [LargestFileEntry] {
        LargestFilesCollector.merge(apps.map(\.effectiveLargestFiles), limit: limit)
    }

    public var effectiveDuplicateCandidateGroups: [DuplicateCandidateGroup] {
        duplicateCandidateGroups ?? []
    }

    public var totalPotentialRedundantAllocatedBytes: Int64 {
        effectiveDuplicateCandidateGroups.reduce(0) { saturatedSum($0, $1.potentialRedundantAllocatedBytes) }
    }

    public var crossAppDuplicateGroupCount: Int {
        effectiveDuplicateCandidateGroups.filter(\.isCrossApp).count
    }
}

public struct ScanProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let appName: String
}

public struct StorageScanner: Sendable {
    public init() {}

    /// Zero-syscall check for macOS iCloud / FileProvider dataless placeholders (`SF_DATALESS`).
    public static func isCloudOnlyDataless(flags: UInt32) -> Bool {
        (flags & UInt32(SF_DATALESS)) != 0
    }

    /// Call on a background executor. Only directory entries and file metadata are read.
    public func scan(
        _ targets: [ScanTarget],
        duplicateMinimumBytes: Int64 = DuplicateCandidateCollector.defaultMinimumBytes,
        isCancelled: () -> Bool = { false },
        onProgress: (ScanProgress) -> Void = { _ in }
    ) -> ScanReport {
        let start = ProcessInfo.processInfo.systemUptime
        var context = ScanContext(duplicateMinimumBytes: duplicateMinimumBytes)
        var apps: [AppUsage] = []

        for (index, target) in targets.enumerated() {
            if !context.shouldStop(isCancelled) {
                onProgress(ScanProgress(completed: index, total: targets.count, appName: target.name))
            }
            var usage = AppMeasurement()
            var declaredPaths: Set<String> = []
            let roots = target.roots.filter { declaredPaths.insert($0.url.path).inserted }
            if roots.isEmpty && !context.shouldStop(isCancelled) {
                usage.issues.add(path: "", reason: L10n.text("No known app data locations found"))
            }
            // Attribute specific roots to their categories before scanning an enclosing root.
            let depths = roots.map { $0.url.pathComponents.count }
            let order = roots.indices.sorted {
                depths[$0] == depths[$1] ? $0 < $1 : depths[$0] > depths[$1]
            }
            var locations = [LocationUsage?](repeating: nil, count: roots.count)
            for rootIndex in order {
                let root = roots[rootIndex]
                let tracksCompiledEntries = root.role == .componentCache && (
                    (target.id == "claude-desktop" && root.url.path.hasSuffix("/Library/Application Support/Claude/Code Cache/wasm")) ||
                    (target.id == "antigravity-ide" && root.url.path.hasSuffix("/Library/Application Support/Antigravity IDE/Code Cache/js")) ||
                    (target.id == "cursor" && root.url.path.hasSuffix("/Library/Application Support/Cursor/Code Cache/js"))
                )
                let tracksIndexedShaderData = root.role == .componentCache &&
                    LiveCleanupTarget.indexedScanTarget(appID: target.id, path: root.url.path) != nil
                var measurement = LocationMeasurement(
                    appID: target.id,
                    appName: target.name,
                    category: root.category,
                    containsCompiledCacheEntries: tracksCompiledEntries ? false : nil,
                    hasIndexedShaderData: tracksIndexedShaderData ? false : nil
                )
                var scanned = false
                if !context.shouldStop(isCancelled) {
                    scanned = context.measure(
                        root, owner: RootOwner(app: index, location: rootIndex),
                        usage: &measurement, isCancelled: isCancelled
                    )
                }
                usage.add(measurement, category: root.category, scanned: scanned)
                if context.cancelled {
                    measurement.issues.add(path: root.url.path, reason: L10n.text("Scan Cancelled"))
                }
                locations[rootIndex] = measurement.result(for: root, scanned: scanned)
            }
            if context.cancelled {
                usage.issues.add(path: "", reason: L10n.text("Scan Cancelled"))
            }
            apps.append(usage.result(for: target, locations: locations.compactMap { $0 }))
        }

        if !context.cancelled {
            onProgress(ScanProgress(completed: targets.count, total: targets.count, appName: ""))
        }
        let duplicateGroups = context.duplicateCollector.buildGroups()
        return ScanReport(
            apps: apps,
            totalBytes: apps.reduce(0) { saturatedSum($0, $1.bytes) },
            totalAllocatedBytes: apps.reduce(0) { saturatedSum($0, $1.allocatedBytes) },
            elapsed: ProcessInfo.processInfo.systemUptime - start,
            cancelled: context.cancelled,
            duplicateCandidateGroups: duplicateGroups.isEmpty ? nil : duplicateGroups
        )
    }
}

private let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

private struct FileIdentity: Hashable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }
}

private struct FileBytes {
    var logical: Int64 = 0
    var allocated: Int64 = 0

    mutating func add(_ info: stat) {
        logical = saturatedSum(logical, max(0, info.st_size))
        let (bytes, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
        allocated = saturatedSum(allocated, overflow ? Int64.max : bytes)
    }

    mutating func add(_ other: FileBytes) {
        logical = saturatedSum(logical, other.logical)
        allocated = saturatedSum(allocated, other.allocated)
    }
}

private struct IssueLog {
    private static let limit = 24
    private var entries: [ScanIssue] = []
    private var omittedCount = 0

    var count: Int { entries.count + omittedCount }

    mutating func add(path: String, reason: String) {
        append(ScanIssue(path: path, reason: reason))
    }

    mutating func add(_ other: IssueLog) {
        for issue in other.entries {
            append(issue)
        }
        omittedCount += other.omittedCount
    }

    var reported: [ScanIssue] {
        guard omittedCount > 0 else { return entries }
        return entries + [ScanIssue(
            path: "", reason: L10n.text("Additional locations not scanned: %lld", Int64(omittedCount))
        )]
    }

    private mutating func append(_ issue: ScanIssue) {
        if entries.count < Self.limit {
            entries.append(issue)
        } else {
            omittedCount += 1
        }
    }
}

private struct LocationMeasurement {
    let appID: String
    let appName: String
    let category: StorageCategory
    var bytes: FileBytes?
    var issues = IssueLog()
    var hasCountedElsewhere = false
    var hasSharedStorage = false
    var skippedSymbolicLinkCount = 0
    var skippedSymbolicLinkIdentities: Set<FileIdentity> = []
    var deduplicatedHardLinkCount = 0
    var deduplicatedHardLinkBytes: Int64 = 0
    var cloudOnlyFileCount = 0
    var cloudOnlyLogicalBytes: Int64 = 0
    var ageBreakdown = StorageAgeBreakdown.empty
    var largestFiles = LargestFilesCollector()
    var containsCompiledCacheEntries: Bool?
    var hasIndexedShaderData: Bool?

    mutating func add(_ info: stat, path: String, nowSeconds: Int64) {
        var measured = bytes ?? FileBytes()
        measured.add(info)
        bytes = measured
        let (blockBytes, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
        let allocated = overflow ? Int64.max : blockBytes
        if allocated > 0 {
            let bucket = StorageAgeBreakdown.classify(
                mtimeSeconds: Int64(info.st_mtimespec.tv_sec),
                atimeSeconds: Int64(info.st_atimespec.tv_sec),
                nowSeconds: nowSeconds
            )
            ageBreakdown = ageBreakdown.adding(allocated, bucket: bucket)
            largestFiles.consider(
                LargestFileEntry(
                    path: path,
                    appID: appID,
                    appName: appName,
                    category: category,
                    allocatedBytes: allocated,
                    logicalBytes: max(0, info.st_size)
                )
            )
        }
    }

    func result(for root: ScanRoot, scanned: Bool) -> LocationUsage {
        let status = coverage(scanned: scanned, issues: issues)
        return LocationUsage(
            path: root.url.path,
            category: root.category,
            role: root.role,
            bytes: bytes?.logical ?? 0,
            allocatedBytes: bytes?.allocated ?? 0,
            status: status,
            issues: issues.reported,
            hasCountedElsewhere: hasCountedElsewhere,
            skippedSymbolicLinkCount: skippedSymbolicLinkCount,
            containsCompiledWasmEntries: root.url.lastPathComponent == "wasm" && status == .complete && !hasCountedElsewhere
                ? containsCompiledCacheEntries : nil,
            containsCompiledCacheEntries: status == .complete && !hasCountedElsewhere ? containsCompiledCacheEntries : nil,
            hasIndexedShaderData: status == .complete && !hasCountedElsewhere ? hasIndexedShaderData : nil,
            isDesktopLeftoverRoot: root.isDesktopLeftoverRoot,
            deduplicatedHardLinkCount: deduplicatedHardLinkCount > 0 ? deduplicatedHardLinkCount : nil,
            deduplicatedHardLinkBytes: deduplicatedHardLinkBytes > 0 ? deduplicatedHardLinkBytes : nil,
            ageBreakdown: ageBreakdown.isEmpty ? nil : ageBreakdown,
            cloudOnlyFileCount: cloudOnlyFileCount > 0 ? cloudOnlyFileCount : nil,
            cloudOnlyLogicalBytes: cloudOnlyLogicalBytes > 0 ? cloudOnlyLogicalBytes : nil
        )
    }
}

private struct AppMeasurement {
    var bytesByCategory: [StorageCategory: FileBytes] = [:]
    var issues = IssueLog()
    var scannedRootCount = 0
    var hasSharedStorage = false
    var deduplicatedHardLinkCount = 0
    var deduplicatedHardLinkBytes: Int64 = 0
    var cloudOnlyFileCount = 0
    var cloudOnlyLogicalBytes: Int64 = 0
    var ageBreakdown = StorageAgeBreakdown.empty
    var largestFiles = LargestFilesCollector()
    private var skippedSymbolicLinkIdentities: Set<FileIdentity> = []

    mutating func add(_ measurement: LocationMeasurement, category: StorageCategory, scanned: Bool) {
        if let bytes = measurement.bytes {
            bytesByCategory[category, default: FileBytes()].add(bytes)
        }
        issues.add(measurement.issues)
        if scanned { scannedRootCount += 1 }
        hasSharedStorage = hasSharedStorage || measurement.hasSharedStorage
        deduplicatedHardLinkCount += measurement.deduplicatedHardLinkCount
        deduplicatedHardLinkBytes = saturatedSum(deduplicatedHardLinkBytes, measurement.deduplicatedHardLinkBytes)
        cloudOnlyFileCount += measurement.cloudOnlyFileCount
        cloudOnlyLogicalBytes = saturatedSum(cloudOnlyLogicalBytes, measurement.cloudOnlyLogicalBytes)
        ageBreakdown = ageBreakdown + measurement.ageBreakdown
        largestFiles.merge(measurement.largestFiles)
        skippedSymbolicLinkIdentities.formUnion(measurement.skippedSymbolicLinkIdentities)
    }

    func result(for target: ScanTarget, locations: [LocationUsage]) -> AppUsage {
        let categories = StorageCategory.allCases.compactMap { category in
            bytesByCategory[category].map {
                CategoryUsage(category: category, bytes: $0.logical, allocatedBytes: $0.allocated)
            }
        }.sorted { $0.allocatedBytes > $1.allocatedBytes }

        return AppUsage(
            id: target.id,
            name: target.name,
            version: target.version,
            bytes: categories.reduce(0) { saturatedSum($0, $1.bytes) },
            allocatedBytes: categories.reduce(0) { saturatedSum($0, $1.allocatedBytes) },
            rootPaths: locations.map(\.path),
            categories: categories,
            issues: issues.reported,
            status: coverage(scanned: scannedRootCount > 0, issues: issues),
            scannedRootCount: scannedRootCount,
            hasSharedStorage: hasSharedStorage,
            skippedSymbolicLinkCount: skippedSymbolicLinkIdentities.count,
            locations: locations,
            desktopInstallation: target.desktopInstallation,
            deduplicatedHardLinkCount: deduplicatedHardLinkCount > 0 ? deduplicatedHardLinkCount : nil,
            deduplicatedHardLinkBytes: deduplicatedHardLinkBytes > 0 ? deduplicatedHardLinkBytes : nil,
            ageBreakdown: ageBreakdown.isEmpty ? nil : ageBreakdown,
            largestFiles: largestFiles.isEmpty ? nil : largestFiles.sortedEntries,
            cloudOnlyFileCount: cloudOnlyFileCount > 0 ? cloudOnlyFileCount : nil,
            cloudOnlyLogicalBytes: cloudOnlyLogicalBytes > 0 ? cloudOnlyLogicalBytes : nil
        )
    }
}

private func coverage(scanned: Bool, issues: IssueLog) -> ScanCoverage {
    guard scanned else { return .notScanned }
    return issues.count == 0 ? .complete : .partial
}

private struct RootOwner: Equatable {
    let app: Int
    let location: Int
}

private struct ScanContext {
    private var seen: [FileIdentity: RootOwner] = [:]
    private var incompleteDirectories: Set<FileIdentity> = []
    private let nowSeconds = Int64(Date().timeIntervalSince1970)
    var duplicateCollector: DuplicateCandidateCollector
    private(set) var cancelled = false

    init(duplicateMinimumBytes: Int64 = DuplicateCandidateCollector.defaultMinimumBytes) {
        self.duplicateCollector = DuplicateCandidateCollector(minimumBytes: duplicateMinimumBytes)
    }

    mutating func shouldStop(_ isCancelled: () -> Bool) -> Bool {
        if !cancelled {
            cancelled = isCancelled()
        }
        return cancelled
    }

    mutating func measure(
        _ root: ScanRoot,
        owner: RootOwner,
        usage: inout LocationMeasurement,
        isCancelled: () -> Bool
    ) -> Bool {
        let path = root.url.path
        let components = path.split(separator: "/")
        guard root.url.isFileURL, path.hasPrefix("/"), let name = components.last,
              !components.contains("."), !components.contains("..") else {
            usage.issues.add(path: path, reason: L10n.text("Could not verify the scan location"))
            return false
        }

        // Resolve each path component through a directory descriptor so no ancestor can
        // redirect the scan through a symbolic link, even if it changes after discovery.
        var parent = Darwin.open("/", directoryFlags)
        guard parent >= 0 else {
            usage.issues.add(path: path, reason: readError(errno))
            return false
        }
        defer { _ = Darwin.close(parent) }
        for component in components.dropLast() {
            guard !shouldStop(isCancelled) else { return false }
            let next = component.withCString { openat(parent, $0, directoryFlags) }
            guard next >= 0 else {
                usage.issues.add(path: path, reason: readError(errno))
                return false
            }
            _ = Darwin.close(parent)
            parent = next
        }

        return name.withCString {
            measureEntry(
                $0, parent: parent, path: path,
                owner: owner, depth: 0, expectedFileType: root.expectedFileType,
                usage: &usage, isCancelled: isCancelled
            )
        }
    }

    private mutating func measureEntry(
        _ name: UnsafePointer<CChar>,
        parent: Int32,
        path: String,
        owner: RootOwner,
        depth: Int,
        expectedFileType: mode_t? = nil,
        usage: inout LocationMeasurement,
        isCancelled: () -> Bool
    ) -> Bool {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            usage.issues.add(path: path, reason: readError(errno))
            return false
        }
        let kind = info.st_mode & mode_t(S_IFMT)
        if kind != mode_t(S_IFLNK), let expectedFileType, kind != expectedFileType {
            usage.issues.add(path: path, reason: L10n.text("The location changed during the scan"))
            return false
        }
        let identity = FileIdentity(info)
        switch kind {
        case mode_t(S_IFREG):
            guard claim(identity, info: info, owner: owner, usage: &usage) else { return true }
            if StorageScanner.isCloudOnlyDataless(flags: info.st_flags) {
                usage.cloudOnlyFileCount += 1
                usage.cloudOnlyLogicalBytes = saturatedSum(usage.cloudOnlyLogicalBytes, max(0, info.st_size))
                return true
            }
            usage.add(info, path: path, nowSeconds: nowSeconds)
            let (blockBytes, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
            let allocated = overflow ? Int64.max : blockBytes
            if allocated > 0 {
                duplicateCollector.consider(
                    DuplicateCandidateFile(
                        path: path,
                        appID: usage.appID,
                        appName: usage.appName,
                        category: usage.category,
                        allocatedBytes: allocated,
                        logicalBytes: max(0, info.st_size)
                    ),
                    device: UInt64(bitPattern: Int64(info.st_dev)),
                    inode: UInt64(info.st_ino)
                )
            }
            if depth == 1, usage.containsCompiledCacheEntries == false, info.st_nlink == 1,
               info.st_size >= 8, isCompiledCacheEntryName(String(cString: name)) {
                usage.containsCompiledCacheEntries = true
            }
            if depth == 1, usage.hasIndexedShaderData == false, info.st_nlink == 1,
               info.st_size > ChromiumShaderIndex.blockHeaderSize, String(cString: name) == "data_0" {
                // Chromium uses the first block file for the ranking node of each live entry.
                usage.hasIndexedShaderData = true
            }
            return true
        case mode_t(S_IFDIR):
            return measureDirectory(
                name, parent: parent, path: path, identity: identity,
                owner: owner, depth: depth, usage: &usage, isCancelled: isCancelled
            )
        case mode_t(S_IFLNK):
            usage.skippedSymbolicLinkCount += 1
            usage.skippedSymbolicLinkIdentities.insert(identity)
            if depth == 0 {
                usage.issues.add(path: path, reason: L10n.text("The linked location was not scanned"))
            }
        default:
            if depth == 0 {
                usage.issues.add(path: path, reason: L10n.text("No regular file or folder to scan here"))
            }
        }
        return false
    }

    private mutating func measureDirectory(
        _ name: UnsafePointer<CChar>,
        parent: Int32,
        path: String,
        identity: FileIdentity,
        owner: RootOwner,
        depth: Int,
        usage: inout LocationMeasurement,
        isCancelled: () -> Bool
    ) -> Bool {
        if let previousOwner = seen[identity] {
            recordOverlap(from: previousOwner, in: owner, usage: &usage)
            if incompleteDirectories.contains(identity) {
                usage.issues.add(path: path, reason: L10n.text("Could not read this location"))
            }
            return true
        }
        let descriptor = openat(parent, name, directoryFlags)
        guard descriptor >= 0 else {
            usage.issues.add(path: path, reason: readError(errno))
            return false
        }
        // Check identity after opening so a directory replaced during scanning is skipped.
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, FileIdentity(opened) == identity else {
            _ = Darwin.close(descriptor)
            usage.issues.add(path: path, reason: L10n.text("The location changed during the scan"))
            return false
        }
        guard let directory = fdopendir(descriptor) else {
            let error = errno
            _ = Darwin.close(descriptor)
            usage.issues.add(path: path, reason: readError(error))
            return false
        }
        defer { _ = closedir(directory) }
        seen[identity] = owner

        let initialIssueCount = usage.issues.count
        while !shouldStop(isCancelled) {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 {
                    usage.issues.add(path: path, reason: readError(errno))
                }
                break
            }
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: capacity) { child in
                    let component = String(cString: child)
                    guard component != ".", component != ".." else { return }
                    _ = measureEntry(
                        child, parent: descriptor, path: path + "/" + component,
                        owner: owner, depth: depth + 1,
                        usage: &usage, isCancelled: isCancelled
                    )
                }
            }
        }
        if usage.issues.count > initialIssueCount {
            incompleteDirectories.insert(identity)
        }
        return true
    }

    private mutating func claim(_ identity: FileIdentity, info: stat, owner: RootOwner, usage: inout LocationMeasurement) -> Bool {
        if let previousOwner = seen[identity] {
            recordOverlap(from: previousOwner, in: owner, usage: &usage)
            if info.st_nlink > 1 {
                usage.deduplicatedHardLinkCount += 1
                let (allocated, overflow) = max(0, info.st_blocks).multipliedReportingOverflow(by: 512)
                let blockBytes = overflow ? Int64.max : allocated
                let avoided = blockBytes > 0 ? blockBytes : max(0, info.st_size)
                usage.deduplicatedHardLinkBytes = saturatedSum(usage.deduplicatedHardLinkBytes, avoided)
            }
            return false
        }
        seen[identity] = owner
        return true
    }

    private func recordOverlap(from previous: RootOwner, in current: RootOwner, usage: inout LocationMeasurement) {
        usage.hasCountedElsewhere = usage.hasCountedElsewhere || previous != current
        usage.hasSharedStorage = usage.hasSharedStorage || previous.app != current.app
    }
}

private func isCompiledCacheEntryName(_ name: String) -> Bool {
    // The verified engine persists Wasm payloads as simple-cache primary entries.
    let bytes = name.utf8
    guard bytes.count == 18, name.hasSuffix("_0") else { return false }
    return bytes.prefix(16).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

private func readError(_ error: Int32) -> String {
    switch error {
    case EACCES, EPERM: L10n.text("No permission to read")
    case ENOENT: L10n.text("The scan location no longer exists")
    case ENOTDIR, ELOOP: L10n.text("The path is unavailable or contains a link")
    default: L10n.text("Could not read this location")
    }
}

private func saturatedSum(_ lhs: Int64, _ rhs: Int64) -> Int64 {
    let (value, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? Int64.max : value
}
