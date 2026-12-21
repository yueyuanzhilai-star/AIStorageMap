import Foundation

public enum HeadlessOutputFormat: String, Codable, CaseIterable, Sendable {
    case text
    case json
    case markdown
}

public enum HeadlessCLIError: LocalizedError, Equatable, Sendable {
    case unknownOption(String)
    case missingValue(String)
    case invalidFormat(String)
    case invalidTopLimit(String)
    case invalidBudgetLimit(String, String)

    public var errorDescription: String? {
        switch self {
        case let .unknownOption(flag):
            return "Unknown option '\(flag)'. Pass --help for usage."
        case let .missingValue(flag):
            return "Option '\(flag)' requires a value. Pass --help for usage."
        case let .invalidFormat(value):
            return "Unsupported format '\(value)'. Expected text, json, or markdown."
        case let .invalidTopLimit(value):
            return "Invalid --top value '\(value)'. Expected a positive integer."
        case let .invalidBudgetLimit(flag, value):
            return "Invalid \(flag) value '\(value)'. Expected a positive number of gigabytes (e.g. 50 or 12.5)."
        }
    }
}

public struct HeadlessCLIOptions: Equatable, Sendable {
    public var format: HeadlessOutputFormat
    public var isDemo: Bool
    public var isAnonymized: Bool
    public var includePaths: Bool
    public var includeModelLayers: Bool
    public var includeDiff: Bool
    public var includeLargestFiles: Bool
    public var includeDuplicates: Bool
    public var includeTimeMachineAudit: Bool
    public var includeWorktrees: Bool
    public var includeRuntimeVersions: Bool
    public var appFilter: [String]
    public var topLimit: Int?
    public var maxTotalGB: Double?
    public var maxPreviewableGB: Double?
    public var showHelp: Bool
    public var showVersion: Bool

    public init(
        format: HeadlessOutputFormat = .text,
        isDemo: Bool = false,
        isAnonymized: Bool = false,
        includePaths: Bool = false,
        includeModelLayers: Bool = false,
        includeDiff: Bool = false,
        includeLargestFiles: Bool = false,
        includeDuplicates: Bool = false,
        includeTimeMachineAudit: Bool = false,
        includeWorktrees: Bool = false,
        includeRuntimeVersions: Bool = false,
        appFilter: [String] = [],
        topLimit: Int? = nil,
        maxTotalGB: Double? = nil,
        maxPreviewableGB: Double? = nil,
        showHelp: Bool = false,
        showVersion: Bool = false
    ) {
        self.format = format
        self.isDemo = isDemo
        self.isAnonymized = isAnonymized
        self.includePaths = includePaths
        self.includeModelLayers = includeModelLayers
        self.includeDiff = includeDiff
        self.includeLargestFiles = includeLargestFiles
        self.includeDuplicates = includeDuplicates
        self.includeTimeMachineAudit = includeTimeMachineAudit
        self.includeWorktrees = includeWorktrees
        self.includeRuntimeVersions = includeRuntimeVersions
        self.appFilter = appFilter
        self.topLimit = topLimit
        self.maxTotalGB = maxTotalGB
        self.maxPreviewableGB = maxPreviewableGB
        self.showHelp = showHelp
        self.showVersion = showVersion
    }

    public var budgetPolicy: StorageBudgetPolicy {
        StorageBudgetPolicy(
            maxTotalBytes: maxTotalGB.map { StorageBudgetPolicy.gigabytes($0) },
            maxPreviewableBytes: maxPreviewableGB.map { StorageBudgetPolicy.gigabytes($0) }
        )
    }

    /// Returns true when arguments request headless CLI output rather than launching the desktop GUI.
    /// Note that passing `--demo` alone on `AIStorageMap` still launches the desktop GUI in Demo Mode.
    public static func shouldRunHeadless(arguments: [String]) -> Bool {
        let headlessPrefixes = [
            "--json", "--markdown", "--md", "--text", "--headless",
            "--format", "--anonymize", "--include-paths", "--model-layers", "--diff", "--largest-files", "--duplicates", "--tm-audit", "--worktrees", "--runtime-versions",
            "--app", "--top", "--max-gb", "--max-previewable-gb", "--help", "-h", "--version", "-V"
        ]
        for arg in arguments.dropFirst() {
            if headlessPrefixes.contains(arg) { return true }
            if arg.hasPrefix("--format=") || arg.hasPrefix("--app=") || arg.hasPrefix("--top=")
                || arg.hasPrefix("--max-gb=") || arg.hasPrefix("--max-previewable-gb=") {
                return true
            }
        }
        return false
    }

    public static func parse(_ arguments: [String]) throws -> HeadlessCLIOptions {
        var options = HeadlessCLIOptions()
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            // Ignore macOS Finder/LaunchServices process serial number flag if present.
            if arg.hasPrefix("-psn_") {
                index += 1
                continue
            }
            switch arg {
            case "-h", "--help":
                options.showHelp = true
            case "-V", "--version":
                options.showVersion = true
            case "--demo":
                options.isDemo = true
            case "--anonymize":
                options.isAnonymized = true
            case "--include-paths":
                options.includePaths = true
            case "--model-layers":
                options.includeModelLayers = true
            case "--diff":
                options.includeDiff = true
            case "--largest-files":
                options.includeLargestFiles = true
            case "--duplicates":
                options.includeDuplicates = true
            case "--tm-audit":
                options.includeTimeMachineAudit = true
            case "--worktrees":
                options.includeWorktrees = true
            case "--runtime-versions":
                options.includeRuntimeVersions = true
            case "--headless", "--text":
                options.format = .text
            case "--json":
                options.format = .json
            case "--markdown", "--md":
                options.format = .markdown
            case "--format":
                index += 1
                guard index < arguments.count else { throw HeadlessCLIError.missingValue("--format") }
                options.format = try parseFormat(arguments[index])
            case "--app":
                index += 1
                guard index < arguments.count else { throw HeadlessCLIError.missingValue("--app") }
                appendAppIDs(arguments[index], into: &options.appFilter)
            case "--top":
                index += 1
                guard index < arguments.count else { throw HeadlessCLIError.missingValue("--top") }
                options.topLimit = try parseTopLimit(arguments[index])
            case "--max-gb":
                index += 1
                guard index < arguments.count else { throw HeadlessCLIError.missingValue("--max-gb") }
                options.maxTotalGB = try parseBudgetLimit(arguments[index], flag: "--max-gb")
            case "--max-previewable-gb":
                index += 1
                guard index < arguments.count else { throw HeadlessCLIError.missingValue("--max-previewable-gb") }
                options.maxPreviewableGB = try parseBudgetLimit(arguments[index], flag: "--max-previewable-gb")
            default:
                if arg.hasPrefix("--format=") {
                    let value = String(arg.dropFirst("--format=".count))
                    options.format = try parseFormat(value)
                } else if arg.hasPrefix("--app=") {
                    let value = String(arg.dropFirst("--app=".count))
                    guard !value.trimmingCharacters(in: .whitespaces).isEmpty else {
                        throw HeadlessCLIError.missingValue("--app")
                    }
                    appendAppIDs(value, into: &options.appFilter)
                } else if arg.hasPrefix("--top=") {
                    let value = String(arg.dropFirst("--top=".count))
                    options.topLimit = try parseTopLimit(value)
                } else if arg.hasPrefix("--max-gb=") {
                    let value = String(arg.dropFirst("--max-gb=".count))
                    options.maxTotalGB = try parseBudgetLimit(value, flag: "--max-gb")
                } else if arg.hasPrefix("--max-previewable-gb=") {
                    let value = String(arg.dropFirst("--max-previewable-gb=".count))
                    options.maxPreviewableGB = try parseBudgetLimit(value, flag: "--max-previewable-gb")
                } else {
                    throw HeadlessCLIError.unknownOption(arg)
                }
            }
            index += 1
        }
        if options.isAnonymized {
            options.includePaths = false
        }
        return options
    }

    private static func parseFormat(_ raw: String) throws -> HeadlessOutputFormat {
        switch raw.lowercased() {
        case "text", "plain":
            return .text
        case "json":
            return .json
        case "markdown", "md":
            return .markdown
        default:
            throw HeadlessCLIError.invalidFormat(raw)
        }
    }

    private static func parseTopLimit(_ raw: String) throws -> Int {
        guard let value = Int(raw), value > 0 else {
            throw HeadlessCLIError.invalidTopLimit(raw)
        }
        return value
    }

    private static func parseBudgetLimit(_ raw: String, flag: String) throws -> Double {
        guard let value = Double(raw), value.isFinite, value > 0 else {
            throw HeadlessCLIError.invalidBudgetLimit(flag, raw)
        }
        return value
    }

    private static func appendAppIDs(_ raw: String, into list: inout [String]) {
        for token in raw.split(separator: ",") {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty, !list.contains(trimmed) {
                list.append(trimmed)
            }
        }
    }
}

public struct HeadlessDiagnosticPayload: Codable, Equatable, Sendable {
    public struct Summary: Codable, Equatable, Sendable {
        public let scannedAppCount: Int
        public let totalAllocatedBytes: Int64
        public let totalLogicalBytes: Int64
        public let sparseSavingsBytes: Int64
        public let deduplicatedHardLinkCount: Int
        public let deduplicatedHardLinkBytes: Int64
        public let cloudOnlyFileCount: Int
        public let cloudOnlyLogicalBytes: Int64
        public let staleAllocatedBytes: Int64
        public let ageSignal: String
        public let ageBreakdown: StorageAgeBreakdown?
        public let protectedAllocatedBytes: Int64
        public let needsVerificationAllocatedBytes: Int64
        public let previewableEstimateAllocatedBytes: Int64
        public let freedBytes: Int64
        public let hasIncompleteCoverage: Bool
        public let cancelled: Bool
        public let elapsedSeconds: Double
    }

    public struct CategorySummary: Codable, Equatable, Sendable {
        public let category: String
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let sharePercent: Double
    }

    public struct LocationSummary: Codable, Equatable, Sendable {
        public let abbreviatedPath: String
        public let category: String
        public let role: String
        public let reviewGroup: String
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let status: String
    }

    public struct AppSummary: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let version: String?
        public let status: String
        public let desktopInstallation: String?
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let sparseSavingsBytes: Int64
        public let cloudOnlyFileCount: Int
        public let cloudOnlyLogicalBytes: Int64
        public let staleAllocatedBytes: Int64
        public let ageBreakdown: StorageAgeBreakdown?
        public let protectedAllocatedBytes: Int64
        public let previewableEstimateAllocatedBytes: Int64
        public let needsVerificationAllocatedBytes: Int64
        public let desktopLeftoverAllocatedBytes: Int64
        public let verifiedCleanupTargets: [String]
        public let categories: [CategorySummary]
        public let locations: [LocationSummary]?
    }

    public struct LargestFileSummary: Codable, Equatable, Sendable {
        public let fileName: String
        public let abbreviatedPath: String
        public let appID: String
        public let appName: String
        public let category: String
        public let allocatedBytes: Int64
        public let logicalBytes: Int64
        public let sparseSavingsBytes: Int64
    }

    public struct DuplicateSummary: Codable, Equatable, Sendable {
        public let verificationMethod: String
        public let groupCount: Int
        public let crossAppGroupCount: Int
        public let potentialRedundantAllocatedBytes: Int64
        public let freedBytes: Int64
        public let accountingContract: String
        public let groups: [DuplicateCandidateGroup]
    }

    public let schemaVersion: String
    public let toolVersion: String
    public let mode: String
    public let isDemo: Bool
    public let isAnonymized: Bool
    public let accountingContract: String
    public let summary: Summary
    public let budget: StorageBudgetEvaluation?
    public let categories: [CategorySummary]
    public let apps: [AppSummary]
    public let largestFiles: [LargestFileSummary]?
    public let duplicateCandidates: DuplicateSummary?
    public let modelLayers: ModelLayerAuditReport?
    public let snapshotDiff: StorageSnapshotDiff?
    public let timeMachineAudit: TimeMachineAuditReport?
    public let worktreeAudit: WorktreeAuditReport?
    public let runtimeVersionAudit: RuntimeVersionAuditReport?
}

public enum HeadlessReportFormatter {
    public static let toolVersion = "0.95.0"
    public static let accountingContract =
        "Read-only metadata scan. previewableEstimateAllocatedBytes is an unfreed preview estimate and never represents freed disk space."

    public static func execute(
        arguments: [String],
        executableName: String,
        scanLive: () -> ScanReport = { StorageScanner().scan(AppDiscovery().discover()) },
        auditModelLayers: () -> ModelLayerAuditReport = { ModelLayerAuditor().audit() },
        loadSnapshotDiff: (ScanReport) -> StorageSnapshotDiff? = { StorageHistory.latestDiffSync(against: $0) },
        auditTimeMachine: (ScanReport) -> TimeMachineAuditReport = { TimeMachineAuditor().audit(report: $0) },
        auditWorktrees: () -> WorktreeAuditReport = { WorktreeAuditor().audit() },
        auditRuntimeVersions: () -> RuntimeVersionAuditReport = { RuntimeVersionAuditor().audit() }
    ) -> (exitCode: Int32, stdout: String, stderr: String) {
        let options: HeadlessCLIOptions
        do {
            options = try HeadlessCLIOptions.parse(arguments)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return (2, "", "Error: \(message)\n")
        }

        if options.showHelp {
            return (0, helpText(executableName: executableName), "")
        }
        if options.showVersion {
            return (0, "AI Storage Map \(toolVersion)\n", "")
        }

        let rawReport = options.isDemo ? DemoStorageReport.make() : scanLive()
        let modelLayers: ModelLayerAuditReport? = options.includeModelLayers
            ? (options.isDemo ? ModelLayerAuditReport.demo() : auditModelLayers())
            : nil
        let snapshotDiff: StorageSnapshotDiff? = options.includeDiff
            ? (options.isDemo ? StorageSnapshotDiff.demo() : loadSnapshotDiff(rawReport))
            : nil
        let timeMachineAudit: TimeMachineAuditReport? = options.includeTimeMachineAudit
            ? (options.isDemo ? TimeMachineAuditReport.demo() : auditTimeMachine(rawReport))
            : nil
        let worktreeAudit: WorktreeAuditReport? = options.includeWorktrees
            ? (options.isDemo ? WorktreeAuditReport.demo() : auditWorktrees())
            : nil
        let runtimeVersionAudit: RuntimeVersionAuditReport? = options.includeRuntimeVersions
            ? (options.isDemo ? RuntimeVersionAuditReport.demo() : auditRuntimeVersions())
            : nil
        let payload = buildPayload(
            from: rawReport,
            options: options,
            modelLayers: modelLayers,
            snapshotDiff: snapshotDiff,
            timeMachineAudit: timeMachineAudit,
            worktreeAudit: worktreeAudit,
            runtimeVersionAudit: runtimeVersionAudit
        )
        let exitCode: Int32 = payload.budget?.exceeded == true ? StorageBudgetEvaluator.exceededExitCode : 0
        do {
            let output = try format(
                rawReport,
                options: options,
                modelLayers: modelLayers,
                snapshotDiff: snapshotDiff,
                timeMachineAudit: timeMachineAudit,
                worktreeAudit: worktreeAudit,
                runtimeVersionAudit: runtimeVersionAudit
            )
            return (exitCode, output, "")
        } catch {
            return (1, "", "Error: Failed to encode diagnostic report (\(error.localizedDescription)).\n")
        }
    }

    public static func helpText(executableName: String) -> String {
        """
        AI Storage Map \(toolVersion) — Read-Only AI Storage & Verified Cache Diagnostics

        Usage:
          \(executableName) [options]

        Options:
          --json                 Emit structured read-only JSON for CLI pipelines & coding agents
          --markdown, --md       Emit Markdown tables (KPI summary, categories, per-app review tiers)
          --text, --headless     Emit compact single-line terminal text summary (default)
          --format <fmt>         Select output format: text | json | markdown
          --demo                 Use built-in sanitized 10-app synthetic dataset (zero disk reads)
          --model-layers         Include read-only Ollama & Hugging Face layer/orphaned-blob audit
          --diff                 Compare current usage against the best prior saved daily snapshot (~7d)
          --largest-files        Include read-only Top-10 largest individual files leaderboard (zero extra syscalls)
          --duplicates           Include read-only exact-size metadata duplicate candidates (no payload reads; 0 B freed)
          --tm-audit             Include read-only Time Machine xattr exclusion audit with copyable tmutil commands (0 B freed)
          --worktrees            Include read-only AI agent linked git worktree audit (Codex/Claude/Cursor/Conductor/Windsurf; 0 B freed)
          --runtime-versions     Include read-only Claude Code CLI old versions & Codex helper/runtime staging audit (0 B freed)
          --mcp, --mcp-server    Start a 100% read-only Model Context Protocol (MCP) stdio JSON-RPC 2.0 server for coding agents
          --max-gb <N>           Read-only total AI storage budget in GiB (exits 3 if exceeded; still emits report)
          --max-previewable-gb <N> Read-only previewable cache budget in GiB (exits 3 if exceeded)
          --anonymize            Mask app identifiers, names, versions, cleanup targets, and paths
          --include-paths        Include tilde-abbreviated (~/) location breakdown (disabled with --anonymize)
          --app <id[,id2]>       Filter to specific tool IDs (repeatable, e.g. --app ollama,claude-desktop)
          --top <N>              Show only the top N tools ordered by allocated disk bytes
          -V, --version          Print version and exit
          -h, --help             Show this help message and exit

        Safety Contract:
          100% read-only metadata scan (`lstat` / `openat(O_NOFOLLOW)`). Never reads chat databases,
          never touches `~/.cache/huggingface/token` or `.ollama` private keys, and never reports
          previewable cache estimates as already-freed disk space (`freedBytes` is always 0).
        """ + "\n"
    }

    public static func filteredReport(_ report: ScanReport, options: HeadlessCLIOptions) -> ScanReport {
        var selected = report.apps
        if !options.appFilter.isEmpty {
            let filterSet = Set(options.appFilter.map { $0.lowercased() })
            selected = selected.filter { filterSet.contains($0.id.lowercased()) }
        }
        selected.sort { lhs, rhs in
            let leftScanned = lhs.status != .notScanned
            let rightScanned = rhs.status != .notScanned
            if leftScanned != rightScanned { return leftScanned }
            if lhs.allocatedBytes != rhs.allocatedBytes { return lhs.allocatedBytes > rhs.allocatedBytes }
            return lhs.id < rhs.id
        }
        if let limit = options.topLimit, selected.count > limit {
            selected = Array(selected.prefix(limit))
        }
        if selected.count == report.apps.count, options.appFilter.isEmpty, options.topLimit == nil {
            return ScanReport(
                apps: selected,
                totalBytes: report.totalBytes,
                totalAllocatedBytes: report.totalAllocatedBytes,
                elapsed: report.elapsed,
                cancelled: report.cancelled,
                duplicateCandidateGroups: report.duplicateCandidateGroups
            )
        }
        let logical = selected.reduce(Int64(0)) { sum, app in
            let (next, overflow) = sum.addingReportingOverflow(app.bytes)
            return overflow ? Int64.max : next
        }
        let allocated = selected.reduce(Int64(0)) { sum, app in
            let (next, overflow) = sum.addingReportingOverflow(app.allocatedBytes)
            return overflow ? Int64.max : next
        }
        let selectedIDs = Set(selected.map { $0.id.lowercased() })
        let filteredDuplicates = DuplicateCandidateCollector.filterGroups(report.effectiveDuplicateCandidateGroups, appIDs: selectedIDs)
        return ScanReport(
            apps: selected,
            totalBytes: logical,
            totalAllocatedBytes: allocated,
            elapsed: report.elapsed,
            cancelled: report.cancelled,
            duplicateCandidateGroups: filteredDuplicates.isEmpty ? nil : filteredDuplicates
        )
    }

    public static func buildPayload(
        from rawReport: ScanReport,
        options: HeadlessCLIOptions,
        modelLayers: ModelLayerAuditReport? = nil,
        snapshotDiff: StorageSnapshotDiff? = nil,
        timeMachineAudit: TimeMachineAuditReport? = nil,
        worktreeAudit: WorktreeAuditReport? = nil,
        runtimeVersionAudit: RuntimeVersionAuditReport? = nil
    ) -> HeadlessDiagnosticPayload {
        let report = filteredReport(rawReport, options: options)
        var totalProtected: Int64 = 0
        var totalPreviewable: Int64 = 0
        var totalVerify: Int64 = 0
        var categoryMap: [StorageCategory: (allocated: Int64, logical: Int64)] = [:]

        var appSummaries: [HeadlessDiagnosticPayload.AppSummary] = []
        for (index, app) in report.apps.enumerated() {
            for usage in app.categories {
                let current = categoryMap[usage.category] ?? (0, 0)
                categoryMap[usage.category] = (
                    safeAdd(current.allocated, usage.allocatedBytes),
                    safeAdd(current.logical, usage.bytes)
                )
            }

            let reviewItems = StorageReview.items(for: app)
            var appProtected: Int64 = 0
            var appPreviewable: Int64 = 0
            var appVerify: Int64 = 0

            if reviewItems.isEmpty {
                switch app.status {
                case .complete:
                    appProtected = app.allocatedBytes
                case .partial, .notScanned:
                    appVerify = app.allocatedBytes
                }
            } else {
                for item in reviewItems {
                    switch item.group {
                    case .keep:
                        appProtected = safeAdd(appProtected, item.location.allocatedBytes)
                    case .candidate:
                        appPreviewable = safeAdd(appPreviewable, item.location.allocatedBytes)
                    case .verify:
                        appVerify = safeAdd(appVerify, item.location.allocatedBytes)
                    }
                }
            }

            totalProtected = safeAdd(totalProtected, appProtected)
            totalPreviewable = safeAdd(totalPreviewable, appPreviewable)
            totalVerify = safeAdd(totalVerify, appVerify)

            let appCategories = app.categories
                .sorted { $0.allocatedBytes == $1.allocatedBytes ? $0.category.rawValue < $1.category.rawValue : $0.allocatedBytes > $1.allocatedBytes }
                .map { usage in
                    HeadlessDiagnosticPayload.CategorySummary(
                        category: usage.category.rawValue,
                        allocatedBytes: usage.allocatedBytes,
                        logicalBytes: usage.bytes,
                        sharePercent: sharePercent(part: usage.allocatedBytes, whole: app.allocatedBytes)
                    )
                }

            let includeLocations = options.includePaths && !options.isAnonymized
            let locationSummaries: [HeadlessDiagnosticPayload.LocationSummary]? = includeLocations
                ? reviewItems.map { item in
                    HeadlessDiagnosticPayload.LocationSummary(
                        abbreviatedPath: sanitizeAbbreviatedPath(item.location.path),
                        category: item.location.category.rawValue,
                        role: item.location.role.rawValue,
                        reviewGroup: item.group.rawValue,
                        allocatedBytes: item.location.allocatedBytes,
                        logicalBytes: item.location.bytes,
                        status: item.location.status.rawValue
                    )
                }
                : nil

            let verifiedTargets = options.isAnonymized
                ? []
                : LiveCleanup.availableTargets(for: app).map(\.rawValue).sorted()

            let sparseDelta = app.sparseSavingsBytes
            let displayID = options.isAnonymized ? "app-\(index + 1)" : app.id
            let displayName = options.isAnonymized ? "App \(index + 1)" : app.name
            let displayVersion = options.isAnonymized ? nil : app.version
            let installation = options.isAnonymized ? nil : app.desktopInstallation?.rawValue

            appSummaries.append(
                HeadlessDiagnosticPayload.AppSummary(
                    id: displayID,
                    name: displayName,
                    version: displayVersion,
                    status: app.status.rawValue,
                    desktopInstallation: installation,
                    allocatedBytes: app.allocatedBytes,
                    logicalBytes: app.bytes,
                    sparseSavingsBytes: sparseDelta,
                    cloudOnlyFileCount: app.effectiveCloudOnlyFileCount,
                    cloudOnlyLogicalBytes: app.effectiveCloudOnlyLogicalBytes,
                    staleAllocatedBytes: app.staleAllocatedBytes,
                    ageBreakdown: app.effectiveAgeBreakdown.isEmpty ? nil : app.effectiveAgeBreakdown,
                    protectedAllocatedBytes: appProtected,
                    previewableEstimateAllocatedBytes: appPreviewable,
                    needsVerificationAllocatedBytes: appVerify,
                    desktopLeftoverAllocatedBytes: app.desktopLeftoverAllocatedBytes,
                    verifiedCleanupTargets: verifiedTargets,
                    categories: appCategories,
                    locations: locationSummaries
                )
            )
        }

        let categories = StorageCategory.allCases.compactMap { category -> HeadlessDiagnosticPayload.CategorySummary? in
            guard let totals = categoryMap[category], (totals.allocated > 0 || totals.logical > 0) else { return nil }
            return HeadlessDiagnosticPayload.CategorySummary(
                category: category.rawValue,
                allocatedBytes: totals.allocated,
                logicalBytes: totals.logical,
                sharePercent: sharePercent(part: totals.allocated, whole: report.totalAllocatedBytes)
            )
        }.sorted {
            $0.allocatedBytes == $1.allocatedBytes ? $0.category < $1.category : $0.allocatedBytes > $1.allocatedBytes
        }

        let totalSparse = appSummaries.reduce(Int64(0)) { safeAdd($0, $1.sparseSavingsBytes) }
        let roundedElapsed = (report.elapsed * 1000).rounded() / 1000

        let largestFileSummaries: [HeadlessDiagnosticPayload.LargestFileSummary]? = options.includeLargestFiles
            ? {
                var appLabelByID: [String: (id: String, name: String)] = [:]
                for (index, app) in report.apps.enumerated() {
                    appLabelByID[app.id] = options.isAnonymized
                        ? ("app-\(index + 1)", "App \(index + 1)")
                        : (app.id, app.name)
                }
                let rawTop = report.topLargestFiles(limit: LargestFilesCollector.defaultCLILimit)
                return rawTop.enumerated().map { offset, entry in
                    let mapped = appLabelByID[entry.appID] ?? (
                        options.isAnonymized ? "app-\(offset + 1)" : entry.appID,
                        options.isAnonymized ? "App \(offset + 1)" : entry.appName
                    )
                    let displayPath = options.isAnonymized
                        ? "~/…/file-\(offset + 1)"
                        : sanitizeAbbreviatedPath(entry.path)
                    let displayFileName = options.isAnonymized
                        ? "file-\(offset + 1)"
                        : entry.fileName
                    return HeadlessDiagnosticPayload.LargestFileSummary(
                        fileName: displayFileName,
                        abbreviatedPath: displayPath,
                        appID: mapped.id,
                        appName: mapped.name,
                        category: entry.category.rawValue,
                        allocatedBytes: entry.allocatedBytes,
                        logicalBytes: entry.logicalBytes,
                        sparseSavingsBytes: entry.sparseSavingsBytes
                    )
                }
            }()
            : nil

        let duplicateSummary: HeadlessDiagnosticPayload.DuplicateSummary? = options.includeDuplicates
            ? {
                var appLabelByID: [String: (id: String, name: String)] = [:]
                for (index, app) in report.apps.enumerated() {
                    appLabelByID[app.id] = options.isAnonymized
                        ? ("app-\(index + 1)", "App \(index + 1)")
                        : (app.id, app.name)
                }
                let rawGroups = Array(report.effectiveDuplicateCandidateGroups.prefix(DuplicateCandidateCollector.defaultCLILimit))
                let transformedGroups: [DuplicateCandidateGroup] = rawGroups.enumerated().map { idx, group in
                    if options.isAnonymized {
                        return group.anonymized(groupIndex: idx + 1, appLabelByID: appLabelByID)
                    }
                    return group.withSanitizedPaths(sanitizeAbbreviatedPath)
                }
                let redundantTotal = transformedGroups.reduce(Int64(0)) { safeAdd($0, $1.potentialRedundantAllocatedBytes) }
                let crossAppCount = transformedGroups.filter(\.isCrossApp).count
                return HeadlessDiagnosticPayload.DuplicateSummary(
                    verificationMethod: DuplicateCandidateCollector.verificationMethod,
                    groupCount: transformedGroups.count,
                    crossAppGroupCount: crossAppCount,
                    potentialRedundantAllocatedBytes: redundantTotal,
                    freedBytes: 0,
                    accountingContract: DuplicateCandidateCollector.accountingContract,
                    groups: transformedGroups
                )
            }()
            : nil

        let budgetEvaluation = StorageBudgetEvaluator.evaluate(
            totalAllocatedBytes: report.totalAllocatedBytes,
            previewableAllocatedBytes: totalPreviewable,
            policy: options.budgetPolicy
        )

        return HeadlessDiagnosticPayload(
            schemaVersion: "1.0",
            toolVersion: toolVersion,
            mode: "read-only",
            isDemo: options.isDemo,
            isAnonymized: options.isAnonymized,
            accountingContract: accountingContract,
            summary: HeadlessDiagnosticPayload.Summary(
                scannedAppCount: appSummaries.filter { $0.status != ScanCoverage.notScanned.rawValue }.count,
                totalAllocatedBytes: report.totalAllocatedBytes,
                totalLogicalBytes: report.totalBytes,
                sparseSavingsBytes: totalSparse,
                deduplicatedHardLinkCount: report.totalDeduplicatedHardLinkCount,
                deduplicatedHardLinkBytes: report.totalDeduplicatedHardLinkBytes,
                cloudOnlyFileCount: report.totalCloudOnlyFileCount,
                cloudOnlyLogicalBytes: report.totalCloudOnlyLogicalBytes,
                staleAllocatedBytes: report.totalStaleAllocatedBytes,
                ageSignal: StorageAgeBreakdown.ageSignalDescription,
                ageBreakdown: report.totalAgeBreakdown.isEmpty ? nil : report.totalAgeBreakdown,
                protectedAllocatedBytes: totalProtected,
                needsVerificationAllocatedBytes: totalVerify,
                previewableEstimateAllocatedBytes: totalPreviewable,
                freedBytes: 0,
                hasIncompleteCoverage: report.hasIncompleteCoverage,
                cancelled: report.cancelled,
                elapsedSeconds: roundedElapsed
            ),
            budget: budgetEvaluation,
            categories: categories,
            apps: appSummaries,
            largestFiles: largestFileSummaries,
            duplicateCandidates: duplicateSummary,
            modelLayers: options.isAnonymized ? modelLayers?.anonymized() : modelLayers,
            snapshotDiff: options.isAnonymized ? snapshotDiff?.anonymized() : snapshotDiff,
            timeMachineAudit: options.isAnonymized ? timeMachineAudit?.anonymized() : timeMachineAudit,
            worktreeAudit: options.isAnonymized ? worktreeAudit?.anonymized() : worktreeAudit,
            runtimeVersionAudit: options.isAnonymized ? runtimeVersionAudit?.anonymized() : runtimeVersionAudit
        )
    }

    public static func format(
        _ rawReport: ScanReport,
        options: HeadlessCLIOptions,
        modelLayers: ModelLayerAuditReport? = nil,
        snapshotDiff: StorageSnapshotDiff? = nil,
        timeMachineAudit: TimeMachineAuditReport? = nil,
        worktreeAudit: WorktreeAuditReport? = nil,
        runtimeVersionAudit: RuntimeVersionAuditReport? = nil
    ) throws -> String {
        let effectiveLayers = options.isAnonymized ? modelLayers?.anonymized() : modelLayers
        let effectiveDiff = options.isAnonymized ? snapshotDiff?.anonymized() : snapshotDiff
        let effectiveTM = options.isAnonymized ? timeMachineAudit?.anonymized() : timeMachineAudit
        let effectiveWorktrees = options.isAnonymized ? worktreeAudit?.anonymized() : worktreeAudit
        let effectiveRuntimeVersions = options.isAnonymized ? runtimeVersionAudit?.anonymized() : runtimeVersionAudit
        switch options.format {
        case .text:
            return formatText(
                rawReport,
                options: options,
                modelLayers: effectiveLayers,
                snapshotDiff: effectiveDiff,
                timeMachineAudit: effectiveTM,
                worktreeAudit: effectiveWorktrees,
                runtimeVersionAudit: effectiveRuntimeVersions
            )
        case .json:
            let payload = buildPayload(
                from: rawReport,
                options: options,
                modelLayers: effectiveLayers,
                snapshotDiff: effectiveDiff,
                timeMachineAudit: effectiveTM,
                worktreeAudit: effectiveWorktrees,
                runtimeVersionAudit: effectiveRuntimeVersions
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            return (String(data: data, encoding: .utf8) ?? "{}") + "\n"
        case .markdown:
            let payload = buildPayload(
                from: rawReport,
                options: options,
                modelLayers: effectiveLayers,
                snapshotDiff: effectiveDiff,
                timeMachineAudit: effectiveTM,
                worktreeAudit: effectiveWorktrees,
                runtimeVersionAudit: effectiveRuntimeVersions
            )
            return formatMarkdown(payload)
        }
    }

    private static func formatText(
        _ rawReport: ScanReport,
        options: HeadlessCLIOptions,
        modelLayers: ModelLayerAuditReport?,
        snapshotDiff: StorageSnapshotDiff?,
        timeMachineAudit: TimeMachineAuditReport?,
        worktreeAudit: WorktreeAuditReport?,
        runtimeVersionAudit: RuntimeVersionAuditReport?
    ) -> String {
        let report = filteredReport(rawReport, options: options)
        var lines: [String] = []
        if report.apps.isEmpty {
            lines.append(L10n.text("No supported apps found."))
        }

        for (offset, app) in report.apps.enumerated() {
            let usage = app.scannedRootCount > 0
                ? L10n.text("%1$lld B on disk (estimate) / %2$lld B of file data", app.allocatedBytes, app.bytes)
                : L10n.text("Not Scanned")
            let name = options.isAnonymized ? "App \(offset + 1)" : app.name
            let version = options.isAnonymized ? L10n.text("Version unknown") : (app.version ?? L10n.text("Version unknown"))
            lines.append(L10n.text(
                "%1$@ | %2$@ | %3$@ | %4$@ | Locations scanned: %5$lld | Notes: %6$lld",
                name, version, usage, coverageLabel(app.status),
                Int64(app.scannedRootCount), Int64(app.issues.count)
            ))
        }

        lines.append(L10n.text(
            "Totals: %1$lld B on disk (estimate) / %2$lld B of file data | %3$.3f s",
            report.totalAllocatedBytes, report.totalBytes, report.elapsed
        ))
        if report.totalCloudOnlyFileCount > 0 {
            lines.append(
                "Cloud-Only / Dataless Skipped (0 B local, zero downloads) | Files: \(report.totalCloudOnlyFileCount) | Cloud Logical Size: \(humanBytes(report.totalCloudOnlyLogicalBytes))"
            )
        }
        if let layers = modelLayers {
            lines.append(
                "Model Layers (Read-Only, 0 B freed) | Ollama: \(layers.ollama.manifestCount) manifests, \(layers.ollama.orphanedBlobCount) orphaned (\(humanBytes(layers.ollama.orphanedAllocatedBytes))), \(layers.ollama.sharedBlobCount) shared (\(humanBytes(layers.ollama.sharedAllocatedBytes))) | Hugging Face: \(layers.huggingFace.repoCount) repos, \(layers.huggingFace.detachedSnapshotCount) detached snapshots (\(humanBytes(layers.huggingFace.detachedOnlyAllocatedBytes))), \(layers.huggingFace.orphanedBlobCount) orphaned blobs (\(humanBytes(layers.huggingFace.orphanedAllocatedBytes)))"
            )
        }
        if let diff = snapshotDiff {
            let topText = diff.biggestGrower.map { "\($0.name) (\(signedHumanBytes($0.deltaBytes)))" } ?? "none"
            lines.append(
                "Snapshot Diff (\(diff.elapsedDays)d, Read-Only, 0 B freed) | Net: \(signedHumanBytes(diff.totalDeltaBytes)) | Top Grower: \(topText) | Added: \(diff.addedAppCount) | Removed: \(diff.removedAppCount)"
            )
        }
        if options.includeLargestFiles {
            let topFiles = report.topLargestFiles(limit: LargestFilesCollector.defaultCLILimit)
            if let biggest = topFiles.first {
                let biggestLabel = options.isAnonymized ? "file-1" : biggest.fileName
                lines.append(
                    "Largest Files (Read-Only, 0 B freed) | Count: \(topFiles.count) | #1: \(biggestLabel) (\(humanBytes(biggest.allocatedBytes)))"
                )
            } else {
                lines.append("Largest Files (Read-Only, 0 B freed) | Count: 0")
            }
        }
        if options.includeDuplicates {
            let groups = Array(report.effectiveDuplicateCandidateGroups.prefix(DuplicateCandidateCollector.defaultCLILimit))
            let redundant = groups.reduce(Int64(0)) { safeAdd($0, $1.potentialRedundantAllocatedBytes) }
            let crossApp = groups.filter(\.isCrossApp).count
            lines.append(
                "Duplicate Candidates (Metadata-Only, 0 B freed) | Groups: \(groups.count) (\(crossApp) cross-app) | Potential Redundant: \(humanBytes(redundant))"
            )
        }
        if let tm = timeMachineAudit {
            lines.append(
                "Time Machine Audit (Read-Only, 0 B freed) | Exposed: \(humanBytes(tm.exposedAllocatedBytes)) (\(tm.exposedLocationCount) locations) | Excluded: \(humanBytes(tm.excludedAllocatedBytes)) (\(tm.excludedLocationCount) locations) | Sessions Kept Backed Up: \(tm.protectedSessionLocationCount)"
            )
        }
        if let wt = worktreeAudit {
            lines.append(
                "AI Agent Worktrees (Read-Only, 0 B freed) | Total: \(wt.totalWorktreeCount) (\(humanBytes(wt.totalAllocatedBytes))) across \(wt.repositories.count) repos | Build/Deps Bloat: \(humanBytes(wt.totalHeavyArtifactAllocatedBytes)) (\(wt.heavyArtifactSharePercent)%) | Orphaned: \(wt.orphanedCount) (\(humanBytes(wt.orphanedAllocatedBytes))) | Stale (\(wt.staleThresholdDays)d+): \(wt.staleCount) (\(humanBytes(wt.staleAllocatedBytes))) | Protected (In-Use/Dirty/Unpushed/Locked): \(wt.protectedCount) (\(humanBytes(wt.protectedAllocatedBytes))) [dirty: \(wt.dirtyCount), in-use: \(wt.inUseCount)] | Active: \(wt.activeCount)"
            )
        }
        if let rv = runtimeVersionAudit {
            lines.append(
                "AI Runtime & Updater Versions (Read-Only, 0 B freed) | Total: \(rv.totalCount) (\(humanBytes(rv.totalAllocatedBytes))) | Stale CLI Versions: \(rv.staleVersionCount) (\(humanBytes(rv.staleVersionAllocatedBytes))) | Staging Leftovers: \(rv.stagingLeftoverCount) (\(humanBytes(rv.stagingLeftoverAllocatedBytes))) | Protected (Active/In-Use/Latest/Recent): \(rv.protectedCount) (\(humanBytes(rv.protectedAllocatedBytes))) [in-use: \(rv.inUseCount)]"
            )
        }
        if options.budgetPolicy.isEnabled {
            let payload = buildPayload(from: rawReport, options: options, modelLayers: modelLayers, snapshotDiff: snapshotDiff)
            if let budget = payload.budget {
                var parts: [String] = ["Status: \(budget.status.rawValue)"]
                if let limit = budget.totalLimitBytes, let pct = budget.totalUtilizationPercent {
                    let overage = budget.totalExceeded ? " (over by \(humanBytes(budget.totalOverageBytes)))" : ""
                    parts.append("Total: \(humanBytes(budget.totalUsedBytes)) / \(humanBytes(limit)) (\(String(format: "%.1f%%", pct)))\(overage)")
                }
                if let limit = budget.previewableLimitBytes, let pct = budget.previewableUtilizationPercent {
                    let overage = budget.previewableExceeded ? " (over by \(humanBytes(budget.previewableOverageBytes)))" : ""
                    parts.append("Previewable: \(humanBytes(budget.previewableUsedBytes)) / \(humanBytes(limit)) (\(String(format: "%.1f%%", pct)))\(overage)")
                }
                lines.append("Storage Budget (Read-Only, 0 B freed) | " + parts.joined(separator: " | "))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func coverageLabel(_ status: ScanCoverage) -> String {
        switch status {
        case .complete: L10n.text("Complete")
        case .partial: L10n.text("Partially Scanned")
        case .notScanned: L10n.text("Not Scanned")
        }
    }

    private static func formatMarkdown(_ payload: HeadlessDiagnosticPayload) -> String {
        var tags = ["Read-Only"]
        if payload.isDemo { tags.append("Demo Dataset") }
        if payload.isAnonymized { tags.append("Anonymized") }
        let titleSuffix = " (" + tags.joined(separator: " · ") + ")"

        var lines: [String] = [
            "# AI Storage Map Report\(titleSuffix)",
            "",
            "> **Accounting Contract**: \(payload.accountingContract)",
            "",
            "## Summary",
            "",
            "| Metric | Value |",
            "| --- | --- |",
            "| Tools Measured | \(payload.summary.scannedAppCount) / \(payload.apps.count) |",
            "| Allocated on Disk (Estimate) | \(humanBytes(payload.summary.totalAllocatedBytes)) (\(payload.summary.totalAllocatedBytes) B) |",
            "| Logical File Size | \(humanBytes(payload.summary.totalLogicalBytes)) (\(payload.summary.totalLogicalBytes) B) |",
            "| Sparse / Compression Delta | \(humanBytes(payload.summary.sparseSavingsBytes)) |",
            "| Hard-Links Deduplicated | \(payload.summary.deduplicatedHardLinkCount) (\(humanBytes(payload.summary.deduplicatedHardLinkBytes))) |",
            "| 30d+ Inactive (Read-Only · max mtime/atime) | \(humanBytes(payload.summary.staleAllocatedBytes)) |",
            "| Protected Data (Keep) | \(humanBytes(payload.summary.protectedAllocatedBytes)) |",
            "| Needs Verification | \(humanBytes(payload.summary.needsVerificationAllocatedBytes)) |",
            "| Previewable Estimate (Not Freed Yet) | \(humanBytes(payload.summary.previewableEstimateAllocatedBytes)) |",
            "| Freed Disk Space | 0 B (read-only scan) |",
            "| Scan Duration | \(String(format: "%.3f s", payload.summary.elapsedSeconds)) |"
        ]
        if payload.summary.cloudOnlyFileCount > 0 {
            lines.append(
                "| Cloud-Only / Dataless Skipped (0 B Local) | \(payload.summary.cloudOnlyFileCount) files (\(humanBytes(payload.summary.cloudOnlyLogicalBytes)) in cloud) |"
            )
        }

        if let budget = payload.budget {
            lines.append("")
            lines.append("## Storage Budget Evaluation (Read-Only)")
            lines.append("")
            lines.append("| Scope | Measured | Budget Limit | Utilization | Status | Overage / Headroom |")
            lines.append("| --- | --- | --- | --- | --- | --- |")
            if let limit = budget.totalLimitBytes, let pct = budget.totalUtilizationPercent {
                let delta = budget.totalExceeded
                    ? "+\(humanBytes(budget.totalOverageBytes)) over"
                    : "\(humanBytes(budget.totalHeadroomBytes ?? 0)) remaining"
                let rowStatus = budget.totalExceeded ? "exceeded" : budget.status.rawValue
                lines.append(
                    "| Total AI Storage | \(humanBytes(budget.totalUsedBytes)) | \(humanBytes(limit)) | \(String(format: "%.1f%%", pct)) | `\(rowStatus)` | \(delta) |"
                )
            }
            if let limit = budget.previewableLimitBytes, let pct = budget.previewableUtilizationPercent {
                let delta = budget.previewableExceeded
                    ? "+\(humanBytes(budget.previewableOverageBytes)) over"
                    : "\(humanBytes(budget.previewableHeadroomBytes ?? 0)) remaining"
                let rowStatus = budget.previewableExceeded ? "exceeded" : budget.status.rawValue
                lines.append(
                    "| Previewable Cache | \(humanBytes(budget.previewableUsedBytes)) | \(humanBytes(limit)) | \(String(format: "%.1f%%", pct)) | `\(rowStatus)` | \(delta) |"
                )
            }
            lines.append("")
            lines.append("> **Budget Contract**: \(budget.accountingContract)")
        }

        if let age = payload.summary.ageBreakdown, !age.isEmpty {
            lines.append("")
            lines.append("## Data Age Stratification (Read-Only · max mtime/atime)")
            lines.append("")
            lines.append("| Age Bucket | Allocated on Disk | Share |")
            lines.append("| --- | --- | --- |")
            let bucketRows: [(String, Int64)] = [
                ("Recent (< 7d)", age.recentBytes),
                ("Warm (7–30d)", age.warmBytes),
                ("Cool (30–90d)", age.coolBytes),
                ("Cold (> 90d)", age.coldBytes)
            ]
            for (label, bytes) in bucketRows {
                lines.append(
                    "| \(label) | \(humanBytes(bytes)) | \(String(format: "%.1f%%", sharePercent(part: bytes, whole: age.totalBytes))) |"
                )
            }
            if payload.categories.contains(where: { $0.category == StorageCategory.models.rawValue && $0.allocatedBytes > 0 }) {
                lines.append("")
                lines.append("> **Note**: Uses `max(mtime, atime)` from `fstatat`. Immutable model weights are write-once and APFS updates `atime` lazily, so older daily-used models may still reflect download age.")
            }
        }

        if !payload.categories.isEmpty {
            lines.append("")
            lines.append("## By Category")
            lines.append("")
            lines.append("| Category | Allocated on Disk | Logical Size | Share |")
            lines.append("| --- | --- | --- | --- |")
            for cat in payload.categories {
                lines.append(
                    "| `\(escapeCell(cat.category))` | \(humanBytes(cat.allocatedBytes)) | \(humanBytes(cat.logicalBytes)) | \(String(format: "%.1f%%", cat.sharePercent)) |"
                )
            }
        }

        lines.append("")
        lines.append("## By AI Tool")
        lines.append("")
        if payload.apps.isEmpty {
            lines.append("_No matching AI tools found._")
        } else {
            lines.append("| Tool | Version | Allocated on Disk | Protected (Keep) | Previewable Estimate | Needs Verification | Status |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- |")
            for app in payload.apps {
                let ver = app.version.map(escapeCell) ?? "—"
                lines.append(
                    "| \(escapeCell(app.name)) | \(ver) | \(humanBytes(app.allocatedBytes)) | \(humanBytes(app.protectedAllocatedBytes)) | \(humanBytes(app.previewableEstimateAllocatedBytes)) | \(humanBytes(app.needsVerificationAllocatedBytes)) | `\(app.status)` |"
                )
            }
        }

        if payload.apps.contains(where: { ($0.locations?.isEmpty == false) }) {
            lines.append("")
            lines.append("## Scoped Locations (`~/...`)")
            lines.append("")
            lines.append("| Tool | Location | Category | Review Tier | Allocated on Disk |")
            lines.append("| --- | --- | --- | --- | --- |")
            for app in payload.apps {
                for loc in app.locations ?? [] {
                    lines.append(
                        "| \(escapeCell(app.name)) | `\(escapeCell(loc.abbreviatedPath))` | `\(loc.category)` | `\(loc.reviewGroup)` | \(humanBytes(loc.allocatedBytes)) |"
                    )
                }
            }
        }

        if let largestFiles = payload.largestFiles, !largestFiles.isEmpty {
            lines.append("")
            lines.append("## Largest Individual Files (Read-Only · Top \(largestFiles.count))")
            lines.append("")
            lines.append("| File | Tool | Category | Allocated on Disk | Logical Size | Path |")
            lines.append("| --- | --- | --- | --- | --- | --- |")
            for file in largestFiles {
                lines.append(
                    "| `\(escapeCell(file.fileName))` | \(escapeCell(file.appName)) | `\(file.category)` | \(humanBytes(file.allocatedBytes)) | \(humanBytes(file.logicalBytes)) | `\(escapeCell(file.abbreviatedPath))` |"
                )
            }
        }

        if let dupes = payload.duplicateCandidates {
            lines.append("")
            lines.append("## Potential Duplicate Candidates (Read-Only · Exact Size Metadata Only)")
            lines.append("")
            lines.append("> **Verification Notice**: \(dupes.accountingContract)")
            lines.append("")
            if dupes.groups.isEmpty {
                lines.append("_No exact-size duplicate candidates found (>= 10 MiB)._")
            } else {
                lines.append("| Group Size (Logical) | Copies | Scope | Potential Redundant | Tools | Sample Paths |")
                lines.append("| --- | --- | --- | --- | --- | --- |")
                for group in dupes.groups {
                    let scope = group.isCrossApp ? "`cross-app`" : "`same-app`"
                    let tools = escapeCell(group.distinctAppNames.joined(separator: ", "))
                    let paths = group.files.prefix(3).map { "`\(escapeCell($0.path))`" }.joined(separator: " · ")
                    lines.append(
                        "| \(humanBytes(group.logicalBytes)) | \(group.files.count) | \(scope) | ~\(humanBytes(group.potentialRedundantAllocatedBytes)) | \(tools) | \(paths) |"
                    )
                }
            }
        }

        if let layers = payload.modelLayers {
            lines.append("")
            lines.append("## Model Layer Audit (Read-Only)")
            lines.append("")
            lines.append("> **Layer Contract**: \(layers.accountingContract)")
            lines.append("")
            lines.append("| Runtime | Manifests / Repos | Shared Layers | Orphaned Blobs | Partial / Incomplete | Detached Snapshots (Exclusive) | Freed |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- |")
            let ollamaScope = layers.ollama.present
                ? "\(layers.ollama.manifestCount) manifests (\(layers.ollama.manifestV2Count) v2)"
                : "Not present"
            lines.append(
                "| Ollama | \(ollamaScope) | \(layers.ollama.sharedBlobCount) (\(humanBytes(layers.ollama.sharedAllocatedBytes))) | \(layers.ollama.orphanedBlobCount) (\(humanBytes(layers.ollama.orphanedAllocatedBytes))) | \(layers.ollama.partialBlobCount) (\(humanBytes(layers.ollama.partialAllocatedBytes))) | — | 0 B |"
            )
            let hfScope = layers.huggingFace.present
                ? "\(layers.huggingFace.repoCount) repos (\(layers.huggingFace.referencedSnapshotCount) active refs)"
                : "Not present"
            lines.append(
                "| Hugging Face Hub | \(hfScope) | \(layers.huggingFace.sharedBlobCount) (\(humanBytes(layers.huggingFace.sharedAllocatedBytes))) | \(layers.huggingFace.orphanedBlobCount) (\(humanBytes(layers.huggingFace.orphanedAllocatedBytes))) | \(layers.huggingFace.incompleteBlobCount) (\(humanBytes(layers.huggingFace.incompleteAllocatedBytes))) | \(layers.huggingFace.detachedSnapshotCount) (\(humanBytes(layers.huggingFace.detachedOnlyAllocatedBytes))) | 0 B |"
            )

            if !layers.ollama.topOrphanedBlobs.isEmpty {
                lines.append("")
                lines.append("### Ollama Unreferenced (Orphaned) Blobs")
                lines.append("")
                lines.append("| Digest | Allocated on Disk | Logical Size | References |")
                lines.append("| --- | --- | --- | --- |")
                for blob in layers.ollama.topOrphanedBlobs {
                    lines.append(
                        "| `\(escapeCell(blob.digest))` | \(humanBytes(blob.allocatedBytes)) | \(humanBytes(blob.logicalBytes)) | 0 |"
                    )
                }
            }

            if !layers.huggingFace.repos.isEmpty {
                lines.append("")
                lines.append("### Hugging Face Hub Repositories")
                lines.append("")
                lines.append("| Repository | Type | Allocated | Active Refs | Detached Snapshots | Detached-Only Bytes | Orphaned Blobs |")
                lines.append("| --- | --- | --- | --- | --- | --- | --- |")
                for repo in layers.huggingFace.repos {
                    lines.append(
                        "| `\(escapeCell(repo.repoID))` | `\(repo.repoType)` | \(humanBytes(repo.allocatedBytes)) | \(repo.referencedSnapshots) | \(repo.detachedSnapshots) | \(humanBytes(repo.detachedOnlyAllocatedBytes)) | \(repo.orphanedBlobCount) (\(humanBytes(repo.orphanedAllocatedBytes))) |"
                    )
                }
            }
        }

        if let diff = payload.snapshotDiff {
            lines.append("")
            lines.append("## Snapshot Diff (Read-Only · \(diff.elapsedDays)d)")
            lines.append("")
            lines.append("| Metric | Value |")
            lines.append("| --- | --- |")
            lines.append("| Net Change | \(signedHumanBytes(diff.totalDeltaBytes)) |")
            lines.append("| Total Growth | +\(humanBytes(diff.totalGrowthBytes)) |")
            lines.append("| Total Reduction | -\(humanBytes(diff.totalReductionBytes)) |")
            if let daily = diff.averageDailyDeltaBytes {
                lines.append("| Average Daily Delta | \(signedHumanBytes(daily))/day |")
            }
            if let top = diff.biggestGrower {
                lines.append("| Biggest Grower | \(escapeCell(top.name)) (\(signedHumanBytes(top.deltaBytes))) |")
            }
            lines.append("| Tools Added / Removed | \(diff.addedAppCount) added · \(diff.removedAppCount) removed |")
            lines.append("| Freed Disk Space | 0 B (read-only diff) |")
            lines.append("")
            lines.append("| Tool | Baseline | Current | Delta | Change | Status |")
            lines.append("| --- | --- | --- | --- | --- | --- |")
            for item in diff.apps {
                let pct = item.changePercent.map { String(format: "%+.1f%%", $0) } ?? "—"
                lines.append(
                    "| \(escapeCell(item.name)) | \(humanBytes(item.baselineBytes)) | \(humanBytes(item.currentBytes)) | \(signedHumanBytes(item.deltaBytes)) | \(pct) | `\(item.status.rawValue)` |"
                )
            }
        }

        if let tm = payload.timeMachineAudit {
            lines.append("")
            lines.append("## Time Machine Backup Exclusion Audit (Read-Only)")
            lines.append("")
            lines.append("> **Audit Contract**: \(tm.accountingContract)")
            lines.append("")
            lines.append("| Metric | Value |")
            lines.append("| --- | --- |")
            lines.append("| Exposed to Time Machine (Re-Downloadable) | \(humanBytes(tm.exposedAllocatedBytes)) (\(tm.exposedLocationCount) locations) |")
            lines.append("| Already Excluded via xattr | \(humanBytes(tm.excludedAllocatedBytes)) (\(tm.excludedLocationCount) locations) |")
            lines.append("| Protected Sessions / App State Kept Backed Up | \(tm.protectedSessionLocationCount) locations |")
            lines.append("| Freed Disk Space | 0 B (read-only xattr audit) |")
            if !tm.items.isEmpty {
                lines.append("")
                lines.append("| Tool | Category | Allocated on Disk | Exclusion Status | Path | Suggested Manual Command |")
                lines.append("| --- | --- | --- | --- | --- | --- |")
                for item in tm.items {
                    let cmd = item.recommendedCommand.map { "`\(escapeCell($0))`" } ?? "—"
                    lines.append(
                        "| \(escapeCell(item.appName)) | `\(item.category.rawValue)` | \(humanBytes(item.allocatedBytes)) | `\(item.status.rawValue)` | \(escapeCell(item.path)) | \(cmd) |"
                    )
                }
            }
        }

        if let wt = payload.worktreeAudit {
            lines.append("")
            lines.append("## AI Agent Git Worktree Audit (Read-Only)")
            lines.append("")
            lines.append("> **Worktree Contract**: \(wt.accountingContract)")
            lines.append("")
            lines.append("| Metric | Value |")
            lines.append("| --- | --- |")
            lines.append("| Linked Worktrees Found | \(wt.totalWorktreeCount) (\(humanBytes(wt.totalAllocatedBytes))) across \(wt.repositories.count) repos |")
            lines.append("| Duplicated Build / Deps Bloat | \(humanBytes(wt.totalHeavyArtifactAllocatedBytes)) (\(wt.heavyArtifactSharePercent)%) |")
            lines.append("| Orphaned (Broken `.git` Pointer) | \(wt.orphanedCount) (\(humanBytes(wt.orphanedAllocatedBytes))) |")
            lines.append("| Stale (\(wt.staleThresholdDays)d+ Inactive) | \(wt.staleCount) (\(humanBytes(wt.staleAllocatedBytes))) |")
            lines.append("| Protected (In-Use / Uncommitted / Local .env / Unpushed / Locked) | \(wt.protectedCount) (\(humanBytes(wt.protectedAllocatedBytes))) · dirty: \(wt.dirtyCount) · in-use: \(wt.inUseCount) |")
            lines.append("| Active (< \(wt.staleThresholdDays)d) | \(wt.activeCount) |")
            if wt.danglingMetadataCount > 0 {
                lines.append("| Prunable Deleted Worktree Records | \(wt.danglingMetadataCount) |")
            }
            lines.append("| Freed Disk Space | 0 B (read-only worktree audit) |")
            if !wt.repositories.isEmpty {
                lines.append("")
                lines.append("### Parallel Worktrees by Repository")
                lines.append("")
                lines.append("| Repository | Linked Worktrees | Tools | Allocated on Disk | Build / Deps Bloat |")
                lines.append("| --- | --- | --- | --- | --- |")
                for repo in wt.repositories {
                    let tools = escapeCell(repo.tools.map(\.displayName).joined(separator: ", "))
                    lines.append(
                        "| `\(escapeCell(repo.repoName))` | \(repo.worktreeCount) | \(tools) | \(humanBytes(repo.totalAllocatedBytes)) | \(humanBytes(repo.heavyArtifactAllocatedBytes)) |"
                    )
                }
            }
            if !wt.items.isEmpty {
                lines.append("")
                lines.append("### Individual Linked Worktrees")
                lines.append("")
                lines.append("| Tool | Worktree | Branch | Status | Safety | Inactive | Allocated on Disk | Build / Deps Bloat | Heavy Artifacts | Path | Suggested Manual Command |")
                lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
                for item in wt.items {
                    let branch = item.branch.map { "`\(escapeCell($0))`" } ?? "—"
                    var safetyTags: [String] = []
                    if item.isInUseByProcess { safetyTags.append("in-use(\(item.activeProcessCount))") }
                    if item.workingTreeSafety == .uncommittedChanges { safetyTags.append("uncommitted(\(item.uncommittedChangeCount))") }
                    if item.hasLocalSecrets { safetyTags.append("local-env") }
                    if item.isLocked { safetyTags.append("locked") }
                    if item.isRecentlyActiveOrphan { safetyTags.append("recent-orphan") }
                    if safetyTags.isEmpty || item.pushSafety == .unpushed || item.pushSafety == .detachedHead {
                        safetyTags.append(item.pushSafety.rawValue)
                    }
                    let safety = safetyTags.joined(separator: ", ")
                    let bloat = item.heavyArtifactAllocatedBytes > 0 ? humanBytes(item.heavyArtifactAllocatedBytes) : "—"
                    let artifacts = item.heavyArtifactDirs.isEmpty ? "—" : item.heavyArtifactDirs.map { "`\(escapeCell($0))`" }.joined(separator: ", ")
                    let cmd = item.recommendedCommand.map { "`\(escapeCell($0))`" } ?? "—"
                    lines.append(
                        "| \(escapeCell(item.tool.displayName)) | `\(escapeCell(item.name))` | \(branch) | `\(item.status.rawValue)` | `\(safety)` | \(item.inactiveDays)d | \(humanBytes(item.allocatedBytes)) | \(bloat) | \(artifacts) | `\(escapeCell(item.path))` | \(cmd) |"
                    )
                }
            }
        }

        if let rv = payload.runtimeVersionAudit {
            lines.append("")
            lines.append("## AI Runtime & Auto-Updater Version Audit (Read-Only)")
            lines.append("")
            lines.append("> **Runtime Audit Contract**: \(rv.accountingContract)")
            lines.append("")
            lines.append("| Metric | Value |")
            lines.append("| --- | --- |")
            lines.append("| Versions / Staging Entries Found | \(rv.totalCount) (\(humanBytes(rv.totalAllocatedBytes))) |")
            lines.append("| Stale CLI Auto-Updater Versions | \(rv.staleVersionCount) (\(humanBytes(rv.staleVersionAllocatedBytes))) |")
            lines.append("| Inactive Helper / Runtime Staging Leftovers | \(rv.stagingLeftoverCount) (\(humanBytes(rv.stagingLeftoverAllocatedBytes))) |")
            lines.append("| Protected (Active Symlink / In-Use / Latest / <\(rv.stagingGraceHours)h) | \(rv.protectedCount) (\(humanBytes(rv.protectedAllocatedBytes))) · in-use: \(rv.inUseCount) |")
            lines.append("| Freed Disk Space | 0 B (read-only runtime audit) |")
            if !rv.items.isEmpty {
                lines.append("")
                lines.append("| Source | Version / Entry | Status | Age | Allocated on Disk | Path | Inspect Command |")
                lines.append("| --- | --- | --- | --- | --- | --- | --- |")
                for item in rv.items {
                    let cmd = item.inspectCommand.map { "`\(escapeCell($0))`" } ?? "—"
                    lines.append(
                        "| \(escapeCell(item.source.displayName)) | `\(escapeCell(item.name))` | `\(item.status.rawValue)` | \(item.ageHours)h | \(humanBytes(item.allocatedBytes)) | `\(escapeCell(item.path))` | \(cmd) |"
                    )
                }
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func signedHumanBytes(_ bytes: Int64) -> String {
        if bytes > 0 { return "+" + humanBytes(bytes) }
        if bytes < 0 { return "-" + humanBytes(-bytes) }
        return "0 B"
    }

    private static func sanitizeAbbreviatedPath(_ rawPath: String) -> String {
        let abbreviated = DemoStorageReport.abbreviatePath(rawPath)
        // Defense-in-depth: never emit a raw /Users/<username> prefix even for synthetic or custom roots.
        if abbreviated.hasPrefix("/Users/") {
            let parts = abbreviated.split(separator: "/", omittingEmptySubsequences: true)
            if parts.count >= 2, parts[0] == "Users" {
                let tail = parts.dropFirst(2).joined(separator: "/")
                return tail.isEmpty ? "~" : "~/" + tail
            }
        }
        return abbreviated
    }

    private static func humanBytes(_ bytes: Int64) -> String {
        let units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var value = Double(max(0, bytes))
        var unitIndex = 0
        while value >= 1024.0, unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        if unitIndex == 0 {
            return "\(max(0, bytes)) B"
        }
        return String(format: "%.2f %@", value, units[unitIndex])
    }

    private static func sharePercent(part: Int64, whole: Int64) -> Double {
        guard whole > 0, part > 0 else { return 0 }
        let raw = (Double(part) / Double(whole)) * 100.0
        return (raw * 10).rounded() / 10
    }

    private static func escapeCell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func safeAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
