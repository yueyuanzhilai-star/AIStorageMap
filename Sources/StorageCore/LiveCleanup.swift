import AppKit
import Darwin
import Foundation
import Security

public enum LiveCleanupTarget: String, CaseIterable, Codable, Sendable {
    case javaScript, graphicsShaders, webAssembly, antigravityIDEShaders, antigravityIDEJavaScript
    case codexGraphicsShaders, codexGraphiteRendering, codexWebGPU, claudeGraphiteRendering
    case cursorJavaScript, cursorGraphicsShaders

    public var displayName: String {
        switch self {
        case .javaScript, .antigravityIDEJavaScript, .cursorJavaScript: L10n.text("JavaScript Code Cache")
        case .graphicsShaders, .antigravityIDEShaders, .codexGraphicsShaders, .cursorGraphicsShaders:
            L10n.text("Graphics Shader Cache")
        case .codexGraphiteRendering, .claudeGraphiteRendering: L10n.text("Graphite Rendering Cache")
        case .codexWebGPU: L10n.text("WebGPU Pipeline Cache")
        case .webAssembly: L10n.text("WebAssembly Code Cache")
        }
    }

    public var appName: String { application.displayName }

    fileprivate var application: LiveCleanupApplication {
        switch self {
        case .antigravityIDEShaders, .antigravityIDEJavaScript: .antigravityIDE
        case .codexGraphicsShaders, .codexGraphiteRendering, .codexWebGPU: .codex
        case .javaScript, .graphicsShaders, .webAssembly, .claudeGraphiteRendering: .claude
        case .cursorJavaScript, .cursorGraphicsShaders: .cursor
        }
    }

    fileprivate var sourceComponents: [String] {
        let base = ["Library", "Application Support", application.dataFolderName]
        switch self {
        case .javaScript, .antigravityIDEJavaScript, .cursorJavaScript: return base + ["Code Cache", "js"]
        case .webAssembly: return base + ["Code Cache", "wasm"]
        case .graphicsShaders, .antigravityIDEShaders, .cursorGraphicsShaders: return base + ["GPUCache"]
        case .codexGraphicsShaders: return base + ["Default", "GPUCache"]
        case .codexGraphiteRendering, .claudeGraphiteRendering: return base + ["GraphiteDawnCache"]
        case .codexWebGPU: return base + ["Default", "DawnWebGPUCache"]
        }
    }

    fileprivate var sourceName: String { sourceComponents[sourceComponents.count - 1] }

    fileprivate var recoveryStem: String {
        switch self {
        case .javaScript: "claude-js"
        case .graphicsShaders: "claude-shaders"
        case .webAssembly: "claude-wasm"
        case .antigravityIDEShaders: "antigravity-ide-shaders"
        case .antigravityIDEJavaScript: "antigravity-ide-js"
        case .codexGraphicsShaders: "codex-shaders"
        case .codexGraphiteRendering: "codex-graphite"
        case .codexWebGPU: "codex-webgpu"
        case .claudeGraphiteRendering: "claude-graphite"
        case .cursorJavaScript: "cursor-js"
        case .cursorGraphicsShaders: "cursor-shaders"
        }
    }

    fileprivate var layout: LiveCacheSnapshot.Layout {
        switch self {
        case .javaScript: .simple
        case .webAssembly, .antigravityIDEJavaScript, .cursorJavaScript: .primaryEntry
        case .graphicsShaders, .antigravityIDEShaders: .shaderBlocks
        case .codexGraphicsShaders, .codexGraphiteRendering, .codexWebGPU, .claudeGraphiteRendering, .cursorGraphicsShaders:
            .indexedShaders
        }
    }

    static func indexedScanTarget(appID: String, path: String) -> Self? {
        let target: Self
        switch appID {
        case LiveCleanupApplication.claude.rawValue: target = .claudeGraphiteRendering
        case LiveCleanupApplication.codex.rawValue: target = .codexWebGPU
        case LiveCleanupApplication.cursor.rawValue: target = .cursorGraphicsShaders
        default: return nil
        }
        let componentPath = "/" + target.sourceComponents.joined(separator: "/")
        return path.hasSuffix(componentPath) ? target : nil
    }

    fileprivate var automaticRule: AutoCleanupRule {
        let release = application.release
        return AutoCleanupRule(
            id: recoveryStem + "-v1:" + release.version + ":" + release.engineVersion,
            appName: appName, appVersion: release.version, cacheName: displayName, target: self
        )
    }

    fileprivate func hasRequiredScanEvidence(_ usage: LocationUsage) -> Bool {
        switch self {
        case .antigravityIDEJavaScript, .cursorJavaScript:
            usage.containsCompiledCacheEntries == true
        case .webAssembly:
            (usage.containsCompiledCacheEntries ?? usage.containsCompiledWasmEntries) == true
        case .codexWebGPU, .claudeGraphiteRendering, .cursorGraphicsShaders:
            usage.hasIndexedShaderData == true
        case .javaScript, .graphicsShaders, .antigravityIDEShaders, .codexGraphicsShaders, .codexGraphiteRendering:
            true
        }
    }
}

enum LiveCleanupApplication: String, CaseIterable, Sendable {
    case claude = "claude-desktop"
    case antigravityIDE = "antigravity-ide"
    case codex = "openai-codex"
    case cursor = "cursor"

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .antigravityIDE: "Antigravity IDE"
        case .codex: "ChatGPT / Codex"
        case .cursor: L10n.text("Cursor / Grok Build")
        }
    }

    var dataFolderName: String {
        switch self {
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .claude, .antigravityIDE: displayName
        }
    }

    var bundleNames: [String] {
        switch self {
        case .codex: ["ChatGPT.app", "Codex.app"]
        case .cursor: ["Grok Build.app", "Cursor.app"]
        case .claude, .antigravityIDE: [displayName + ".app"]
        }
    }

    var release: (bundleID: String, version: String, build: String, engineVersion: String, team: String) {
        switch self {
        case .claude: ("com.anthropic.claudefordesktop", "4.23118.0", "4.23118.0", "44.9.3", "Q6L2SF6YDW")
        case .antigravityIDE: ("com.google.antigravity-ide", "2.9.0", "2.9.0", "39.2.3", "EQHXZ8M8AV")
        case .codex: ("com.openai.codex", "26.1120.50957", "30866", "158.0.8127.89", "2DC432GLL2")
        case .cursor: ("com.todesktop.230313mzl4w4u92", "3.32.25", "3.32.25", "43.8.9", "VDXQ22DGB9")
        }
    }

    var appVersionPolicy: VersionCompatibility {
        switch self {
        case .claude: VersionCompatibility(baseline: SemanticVersion(4, 23118, 0), maxMajorExclusive: 5)
        case .antigravityIDE: VersionCompatibility(baseline: SemanticVersion(2, 9, 0), maxMajorExclusive: 3)
        case .codex: VersionCompatibility(baseline: SemanticVersion(26, 1120, 50957), maxMajorExclusive: 27)
        case .cursor: VersionCompatibility(baseline: SemanticVersion(3, 32, 25), maxMajorExclusive: 4)
        }
    }

    var engineVersionPolicy: VersionCompatibility {
        switch self {
        case .claude: VersionCompatibility(baseline: SemanticVersion(44, 9, 3), maxMajorExclusive: 60)
        case .antigravityIDE: VersionCompatibility(baseline: SemanticVersion(39, 2, 3), maxMajorExclusive: 60)
        case .codex: VersionCompatibility(baseline: SemanticVersion(158, 0, 8127, 89), maxMajorExclusive: 200)
        case .cursor: VersionCompatibility(baseline: SemanticVersion(43, 8, 9), maxMajorExclusive: 60)
        }
    }

    func supportsAppVersion(_ version: String?) -> Bool {
        appVersionPolicy.matches(version)
    }

    func supportsEngineVersion(_ version: String?) -> Bool {
        engineVersionPolicy.matches(version)
    }
}

public struct LiveCleanupPlan: Identifiable, Sendable {
    public let appName: String
    public let itemName: String
    public let path: String
    public let estimatedBytes: Int64
    public var id: LiveCleanupTarget { target }

    fileprivate let token: UUID
    fileprivate let target: LiveCleanupTarget
}

public struct LiveCleanupBatchPlan: Sendable {
    public let items: [LiveCleanupPlan]
    public let estimatedBytes: Int64

    fileprivate init(items: [LiveCleanupPlan]) {
        self.items = items
        estimatedBytes = items.reduce(0) { total, item in
            let (sum, overflow) = total.addingReportingOverflow(item.estimatedBytes)
            return overflow ? .max : sum
        }
    }
}

public struct LiveCleanupCandidate: Identifiable, Sendable {
    public let id: LiveCleanupTarget
    public let scannedBytes: Int64
}

public struct LiveCleanupReview: Sendable {
    public struct Unavailable: Identifiable, Sendable {
        public let id: LiveCleanupTarget
        public let reason: String
        public let requiresAppQuit: Bool
    }

    public let plan: LiveCleanupBatchPlan?
    public let unavailable: [Unavailable]
}

public struct LiveCleanupRecovery: Identifiable, Sendable {
    public let appName: String
    public let itemName: String
    public let path: String
    public let estimatedBytes: Int64
    public let isReleasePending: Bool
    public var id: LiveCleanupTarget { target }

    fileprivate let snapshot: LiveCacheSnapshot
    fileprivate let target: LiveCleanupTarget
    fileprivate let location: RecoveryLocation
    fileprivate let receipt: StoredRecoveryReceipt
}

public struct LiveCleanupRecoveryIssue: Identifiable, Sendable {
    public let id: LiveCleanupTarget
    public let recoveryPath: String
    public let reason: String
}

public struct LiveCleanupRecoveryInspection: Sendable {
    public let verified: [LiveCleanupRecovery]
    public let issues: [LiveCleanupRecoveryIssue]
}

fileprivate struct RecoveryLocation: Equatable, Sendable {
    let target: LiveCleanupTarget
    let isLegacy: Bool
    var isReleasing = false

    var baseName: String { target.recoveryStem + (isLegacy ? "-v1" : "-v2") }
    var name: String { baseName + (isReleasing ? "-releasing" : "") }
    var receiptName: String { baseName + ".receipt" }
}

fileprivate struct StoredRecoveryReceipt: Sendable {
    let contents: LiveCacheSnapshot.RecoveryReceipt
    let version: LiveFileVersion
}

/// Cleans verified, independently rebuildable cache units from allowlisted builds.
public actor LiveCleanup {
    private static let recoveryParent = ["Library", "Application Support", "AI Storage Map", "Cleanup Recovery"]

    public nonisolated static var automaticRuleID: String {
        LiveCleanupTarget.javaScript.automaticRule.id
    }
    public nonisolated static var automaticRuleVersion: String { LiveCleanupApplication.claude.release.version }
    public nonisolated static var automaticRules: [AutoCleanupRule] {
        LiveCleanupTarget.allCases.filter { target in
            switch target {
            case .codexWebGPU, .claudeGraphiteRendering, .cursorJavaScript, .cursorGraphicsShaders: false
            default: true
            }
        }.map(\.automaticRule)
    }

    private let home: URL
    private let isVerifiedInstall: @Sendable (LiveCleanupApplication) -> Bool
    private let isAppRunning: @Sendable (LiveCleanupApplication) async -> Bool
    private var previewed: (token: UUID, items: [PreviewedCache])?
    private var historyWriteFailed = false

    private struct PreviewedCache {
        let target: LiveCleanupTarget
        let parent: LiveFileVersion
        let snapshot: LiveCacheSnapshot
    }

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        self.init(
            home: home, verifyApplication: { Self.hasVerifiedInstall($0, home: home) },
            applicationIsRunning: { await Self.applicationIsRunning($0, home: home) }
        )
    }

    init(
        home: URL,
        isVerifiedInstall: @escaping @Sendable () -> Bool,
        isAppRunning: @escaping @Sendable () async -> Bool
    ) {
        self.init(home: home, verifyApplication: { _ in isVerifiedInstall() }, applicationIsRunning: { _ in await isAppRunning() })
    }

    init(
        home: URL,
        verifyApplication: @escaping @Sendable (LiveCleanupApplication) -> Bool,
        applicationIsRunning: @escaping @Sendable (LiveCleanupApplication) async -> Bool
    ) {
        self.home = home
        isVerifiedInstall = verifyApplication
        isAppRunning = applicationIsRunning
    }

    public nonisolated static func supports(_ app: AppUsage) -> Bool {
        !availableTargets(for: app).isEmpty
    }

    public nonisolated static func availableTargets(for app: AppUsage) -> [LiveCleanupTarget] {
        candidates(for: app).map(\.id)
    }

    /// Offers a quick preview for recognized app paths. Review verifies the app and cache.
    public nonisolated static func installedRuleTargets() -> [LiveCleanupTarget] {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        return installedRuleTargets(home: home)
    }

    nonisolated static func installedRuleTargets(home: URL) -> [LiveCleanupTarget] {
        let installed = Set(LiveCleanupApplication.allCases.filter { !installedAppPaths($0, home: home).isEmpty })
        return LiveCleanupTarget.allCases.filter { target in
            guard installed.contains(target.application) else { return false }
            switch target {
            case .codexWebGPU, .claudeGraphiteRendering, .cursorGraphicsShaders:
                return hasIndexedCacheData(for: target, home: home)
            default:
                return true
            }
        }
    }

    private nonisolated static func hasIndexedCacheData(for target: LiveCleanupTarget, home: URL) -> Bool {
        guard let directory = try? LiveDirectory.openPath(target.sourceComponents, under: home),
              let rankings = try? directory.entry("data_0"), rankings.kind == mode_t(S_IFREG),
              rankings.isOwned, rankings.links == 1 else {
            return false
        }
        return rankings.size > ChromiumShaderIndex.blockHeaderSize
    }

    public nonisolated static func candidates(for app: AppUsage) -> [LiveCleanupCandidate] {
        matchedTargets(for: app).map { LiveCleanupCandidate(id: $0.target, scannedBytes: $0.location.allocatedBytes) }
    }

    public nonisolated static func noCandidateReason(for app: AppUsage) -> String {
        guard let application = LiveCleanupApplication(rawValue: app.id) else {
            return L10n.text("No verified cleanup rule for this app.")
        }
        guard application.supportsAppVersion(app.version) else {
            return L10n.text("This version of %@ is outside the verified cleanup scope.", app.name)
        }
        if app.status != .complete {
            return L10n.text("Some contents were not scanned.") + " " + L10n.text("Check the scan status and try again.")
        }
        return L10n.text("No verified cache was found")
    }

    nonisolated static func matchedTargets(for app: AppUsage) -> [(location: LocationUsage, target: LiveCleanupTarget)] {
        guard let application = LiveCleanupApplication(rawValue: app.id), application.supportsAppVersion(app.version),
              let locations = app.locations else { return [] }
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        return LiveCleanupTarget.allCases.compactMap { target in
            guard target.application == application else { return nil }
            let suffix = target.sourceComponents.joined(separator: "/")
            let validPaths: Set<String> = [
                home.appendingPathComponent(suffix).path,
                DemoStorageReport.demoHomePath + "/" + suffix
            ]
            guard let location = locations.first(where: {
                validPaths.contains($0.path) && $0.role == .componentCache && $0.status == .complete &&
                    $0.allocatedBytes > 0 && $0.issues.isEmpty &&
                    !$0.hasCountedElsewhere && $0.skippedSymbolicLinkCount == 0 &&
                    target.hasRequiredScanEvidence($0)
            }) else { return nil }
            return (location, target)
        }
    }

    public func preview(
        _ target: LiveCleanupTarget = .javaScript, requiresEmptyRecovery: Bool = false
    ) throws -> LiveCleanupPlan {
        guard let item = try previewBatch([target], requiresEmptyRecovery: requiresEmptyRecovery).items.first else {
            throw LiveCleanupError.nothingToClean
        }
        return item
    }

    public func previewBatch(
        _ selection: [LiveCleanupTarget], requiresEmptyRecovery: Bool = false
    ) throws -> LiveCleanupBatchPlan {
        previewed = nil
        let targets = LiveCleanupTarget.allCases.filter(Set(selection).contains)
        guard !targets.isEmpty else { throw LiveCleanupError.nothingToClean }
        try checkRecoveryAvailability(occupiedRecoveryTargets(), for: targets, requiresEmptyRecovery: requiresEmptyRecovery)
        for application in applications(for: targets) {
            guard isVerifiedInstall(application) else { throw LiveCleanupError.unsupportedBuild(application.displayName) }
        }
        return makePlan(try targets.map(checkCandidate))
    }

    public func review(_ selection: [LiveCleanupTarget]) async throws -> LiveCleanupReview {
        let targets = LiveCleanupTarget.allCases.filter(Set(selection).contains)
        let verifiedApps = Set(applications(for: targets).filter(isVerifiedInstall))
        var runningApps = Set<LiveCleanupApplication>()
        for application in LiveCleanupApplication.allCases where verifiedApps.contains(application) {
            if await isAppRunning(application) { runningApps.insert(application) }
        }
        try Task.checkCancellation()
        previewed = nil
        guard !targets.isEmpty else { throw LiveCleanupError.nothingToClean }
        let inRecovery = try occupiedRecoveryTargets()

        var items: [PreviewedCache] = []
        var unavailable: [LiveCleanupReview.Unavailable] = []
        for target in targets {
            try Task.checkCancellation()
            do {
                guard !inRecovery.contains(target) else { throw LiveCleanupError.targetInRecovery }
                guard verifiedApps.contains(target.application) else {
                    throw LiveCleanupError.unsupportedBuild(target.appName)
                }
                guard !runningApps.contains(target.application) else {
                    throw LiveCleanupError.appRunning(target.appName)
                }
                items.append(try checkCandidate(target))
            } catch let error as CancellationError {
                throw error
            } catch {
                let failure = error as? LiveCleanupError
                let requiresAppQuit: Bool
                if case .appRunning? = failure { requiresAppQuit = true } else { requiresAppQuit = false }
                unavailable.append(.init(
                    id: target,
                    reason: failure?.errorDescription ?? L10n.text("This cache location is unavailable."),
                    requiresAppQuit: requiresAppQuit
                ))
            }
        }
        return LiveCleanupReview(plan: items.isEmpty ? nil : makePlan(items), unavailable: unavailable)
    }

    private func checkRecoveryAvailability(
        _ occupied: Set<LiveCleanupTarget>, for targets: [LiveCleanupTarget], requiresEmptyRecovery: Bool
    ) throws {
        if requiresEmptyRecovery && !occupied.isEmpty { throw LiveCleanupError.recoveryExists }
        if !occupied.isDisjoint(with: targets) { throw LiveCleanupError.targetInRecovery }
    }

    private func checkCandidate(_ target: LiveCleanupTarget) throws -> PreviewedCache {
        guard let source = try sourceDirectory(for: target),
              let cache = try source.childDirectory(target.sourceName) else {
            throw LiveCleanupError.nothingToClean
        }
        let snapshot = try LiveCacheSnapshot(cache, layout: target.layout)
        guard snapshot.isCompleteCache, snapshot.estimatedBytes > 0 else { throw LiveCleanupError.nothingToClean }
        return PreviewedCache(target: target, parent: try source.version(), snapshot: snapshot)
    }

    private func makePlan(_ items: [PreviewedCache]) -> LiveCleanupBatchPlan {
        let token = UUID()
        previewed = (token, items)
        return LiveCleanupBatchPlan(items: items.map { item in
            let target = item.target
            return LiveCleanupPlan(
                appName: target.appName, itemName: target.displayName, path: sourcePath(for: target),
                estimatedBytes: item.snapshot.estimatedBytes, token: token, target: target
            )
        })
    }

    public func confirm(
        _ plan: LiveCleanupPlan, requiresEmptyRecovery: Bool = false, authorization: @Sendable () -> Bool = { true }
    ) async throws -> LiveCleanupRecovery {
        let saved = try await confirmBatch(
            LiveCleanupBatchPlan(items: [plan]), requiresEmptyRecovery: requiresEmptyRecovery, authorization: authorization
        )
        guard let cache = saved.first else { throw LiveCleanupError.changed }
        return cache
    }

    public func confirmBatch(
        _ plan: LiveCleanupBatchPlan, requiresEmptyRecovery: Bool = false, authorization: @Sendable () -> Bool = { true }
    ) async throws -> [LiveCleanupRecovery] {
        guard let token = plan.items.first?.token, previewed?.token == token else {
            throw LiveCleanupError.previewExpired
        }
        try await verifyForMutation(applications(for: plan.items.map(\.target)))
        guard let current = previewed, current.token == token,
              current.items.map(\.target) == plan.items.map(\.target) else {
            throw LiveCleanupError.previewExpired
        }
        previewed = nil

        // Validate the whole selection before creating Recovery or moving any item.
        for item in current.items { _ = try checkedSource(item) }
        let targets = current.items.map(\.target)
        guard let holding = try recoveryDirectory(create: true) else { throw LiveCleanupError.unavailable }
        return try holding.exclusively {
            try checkRecoveryAvailability(
                occupiedRecoveryTargets(in: holding), for: targets, requiresEmptyRecovery: requiresEmptyRecovery
            )
            // Each successful move remains recoverable if a later item changes or fails.
            return try current.items.map { item in
                let target = item.target
                let location = RecoveryLocation(target: target, isLegacy: false)
                guard authorization() else { throw CancellationError() }
                try Task.checkCancellation()
                return try recordHistory(.moveToRecovery, target: target, estimatedBytes: item.snapshot.estimatedBytes, in: holding) {
                    try saveReceipt(for: item, at: location, in: holding)
                    let source = try checkedSource(item)
                    guard authorization() else { throw CancellationError() }
                    try Task.checkCancellation()
                    try source.move(target.sourceName, matching: item.snapshot.root, to: holding, as: location.name)
                    try holding.synchronizeDirectory()
                    try source.synchronizeDirectory()
                    return try readRecovery(at: location, in: holding)
                }
            }
        }
    }

    public func recovery() throws -> LiveCleanupRecovery? {
        try recoveryEntries().first
    }

    public func recoveryEntries() throws -> [LiveCleanupRecovery] {
        guard let holding = try recoveryDirectory() else { return [] }
        return try holding.exclusively {
            try LiveCleanupTarget.allCases.compactMap { try readRecovery(for: $0, in: holding) }
        }
    }

    public func recoveryInspection() throws -> LiveCleanupRecoveryInspection {
        guard let holding = try recoveryDirectory() else { return .init(verified: [], issues: []) }
        return try holding.exclusively {
            var verified: [LiveCleanupRecovery] = []
            var issues: [LiveCleanupRecoveryIssue] = []
            for target in LiveCleanupTarget.allCases {
                let locations = try occupiedLocations(for: target, in: holding)
                guard !locations.isEmpty else { continue }
                if locations.count == 1, let location = locations.first {
                    do {
                        verified.append(try readRecovery(at: location, in: holding))
                    } catch {
                        let reason: String
                        if case LiveCleanupError.legacyRecoveryUnverified = error {
                            reason = L10n.text("This older cache has no saved verification record. Its files were kept.")
                        } else {
                            reason = L10n.text("This saved cache could not be verified. Its files were kept.")
                        }
                        issues.append(.init(id: target, recoveryPath: recoveryURL.appendingPathComponent(location.name).path, reason: reason))
                    }
                } else {
                    let reason = L10n.text("Multiple copies of this cache are in Recovery. Its files were kept.")
                    issues.append(.init(id: target, recoveryPath: recoveryURL.path, reason: reason))
                }
            }
            return .init(verified: verified, issues: issues)
        }
    }

    public func history() throws -> CleanupHistorySnapshot {
        guard let holding = try recoveryDirectory() else {
            return CleanupHistorySnapshot(entries: [], mightBeIncomplete: historyWriteFailed)
        }
        return try holding.exclusively {
            let ledger = try CleanupHistoryLedger.read(in: holding)
            return CleanupHistorySnapshot(entries: ledger.entries, mightBeIncomplete: historyWriteFailed)
        }
    }

    public func restore(_ recovery: LiveCleanupRecovery) async throws {
        guard !recovery.isReleasePending else { throw LiveCleanupError.releaseStarted }
        let target = recovery.target
        try await verifyForMutation([target.application])
        previewed = nil
        guard let source = try sourceDirectory(for: target), let holding = try recoveryDirectory() else {
            throw LiveCleanupError.unavailable
        }
        try holding.exclusively {
            let current = try validatedRecovery(recovery, in: holding)
            guard try source.entry(target.sourceName) == nil else { throw LiveCleanupError.rebuilt }
            try recordHistory(.restore, target: target, estimatedBytes: current.estimatedBytes, in: holding) {
                try holding.move(current.location.name, matching: current.snapshot.root, to: source, as: target.sourceName)
                do {
                    guard let restored = try source.childDirectory(target.sourceName),
                          try restored.version().sameOwnershipAndBirth(as: current.snapshot.root) else {
                        throw LiveCleanupError.changed
                    }
                    _ = try LiveCacheSnapshot(restored, layout: target.layout, receipt: current.receipt.contents)
                } catch {
                    if let restored = try? source.entry(target.sourceName),
                       restored.sameOwnershipAndBirth(as: current.snapshot.root) {
                        try? source.move(target.sourceName, matching: restored, to: holding, as: current.location.name)
                    }
                    throw error
                }
                try source.synchronizeDirectory()
                try holding.synchronizeDirectory()
                clearReceipt(current.receipt, at: current.location, in: holding)
            }
        }
    }

    public func release(_ recovery: LiveCleanupRecovery) throws -> Int64 {
        previewed = nil
        guard let holding = try recoveryDirectory() else { throw LiveCleanupError.changed }
        return try holding.exclusively {
            let current = try validatedRecovery(recovery, in: holding)
            let target = current.target
            return try recordHistory(.release, target: target, estimatedBytes: current.estimatedBytes, in: holding) {
                var destination = current.location
                destination.isReleasing = true
                if !current.isReleasePending {
                    // Commit the decision before unlinking so a partial release cannot be restored accidentally.
                    try holding.move(current.location.name, matching: current.snapshot.root, to: holding, as: destination.name)
                }
                try holding.synchronizeDirectory()
                guard let cache = try holding.childDirectory(destination.name),
                      try cache.version().sameOwnershipAndBirth(as: current.snapshot.root) else {
                    throw LiveCleanupError.changed
                }
                let snapshot = try LiveCacheSnapshot(cache, layout: target.layout, checkFileLocks: true,
                                                     receipt: current.receipt.contents, isReleasing: current.isReleasePending)
                guard snapshot.estimatedBytes == current.estimatedBytes else { throw LiveCleanupError.changed }
                try snapshot.removeContents(from: cache)
                try holding.removeDirectory(destination.name, matching: snapshot.root)
                try holding.synchronizeDirectory()
                clearReceipt(current.receipt, at: destination, in: holding)
                return current.estimatedBytes
            }
        }
    }

    private func recordHistory<Result>(
        _ action: CleanupHistoryEntry.Action,
        target: LiveCleanupTarget,
        estimatedBytes: Int64,
        in holding: LiveDirectory,
        perform: () throws -> Result
    ) rethrows -> Result {
        var started: CleanupHistoryLedger?
        do {
            var ledger = try CleanupHistoryLedger.read(in: holding)
            try ledger.begin(action, target: target, in: holding)
            started = ledger
        } catch {
            historyWriteFailed = true
        }

        var completed = false
        defer {
            if var ledger = started {
                do {
                    try ledger.finish(estimatedBytes: completed ? estimatedBytes : nil, in: holding)
                } catch {
                    historyWriteFailed = true
                }
            }
        }
        let result = try perform()
        completed = true
        return result
    }

    private func sourcePath(for target: LiveCleanupTarget) -> String {
        target.sourceComponents.reduce(home) { $0.appendingPathComponent($1) }.path
    }

    private func sourceDirectory(for target: LiveCleanupTarget) throws -> LiveDirectory? {
        try LiveDirectory.openPath(Array(target.sourceComponents.dropLast()), under: home)
    }

    private func checkedSource(_ item: PreviewedCache) throws -> LiveDirectory {
        let target = item.target
        guard let source = try sourceDirectory(for: target), try source.version().sameIdentity(as: item.parent),
              let cache = try source.childDirectory(target.sourceName),
              try LiveCacheSnapshot(cache, layout: target.layout, checkFileLocks: true) == item.snapshot else {
            throw LiveCleanupError.changed
        }
        return source
    }

    private func recoveryDirectory(create: Bool = false) throws -> LiveDirectory? {
        try LiveDirectory.openPath(Self.recoveryParent, under: home, createRecovery: create)
    }

    private var recoveryURL: URL {
        Self.recoveryParent.reduce(home) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    private func saveReceipt(for item: PreviewedCache, at location: RecoveryLocation, in holding: LiveDirectory) throws {
        let receipt = try JSONEncoder().encode(item.snapshot.recoveryReceipt(for: item.target))
        guard receipt.count <= LiveCacheSnapshot.RecoveryReceipt.maximumBytes else { throw LiveCleanupError.unavailable }
        try holding.replaceHistoryFile(location.receiptName, with: receipt)
        try holding.synchronizeDirectory()
    }

    private func readReceipt(at location: RecoveryLocation, in holding: LiveDirectory) throws -> StoredRecoveryReceipt {
        typealias Receipt = LiveCacheSnapshot.RecoveryReceipt
        if location.isLegacy, location.target != .codexGraphicsShaders, location.target != .codexGraphiteRendering {
            throw LiveCleanupError.legacyRecoveryUnverified
        }
        let sizeLimit = location.isLegacy ? Receipt.legacyMaximumBytes : Receipt.maximumBytes
        guard let version = try holding.entry(location.receiptName),
              let data = try holding.readHistoryFile(location.receiptName, maxSize: sizeLimit),
              try holding.entry(location.receiptName) == version,
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data) else {
            throw LiveCleanupError.changed
        }
        if location.isLegacy {
            guard receipt.version == nil, receipt.target == nil, receipt.indexDirectory == nil, receipt.indexFiles == nil else {
                throw LiveCleanupError.changed
            }
        } else {
            guard receipt.version == 2, receipt.target == location.target, let indexFiles = receipt.indexFiles,
                  receipt.indexDirectory != nil || indexFiles.isEmpty else { throw LiveCleanupError.changed }
        }
        return StoredRecoveryReceipt(contents: receipt, version: version)
    }

    private func clearReceipt(_ receipt: StoredRecoveryReceipt, at location: RecoveryLocation, in holding: LiveDirectory) {
        try? holding.removeFile(location.receiptName, matching: receipt.version)
    }

    private func occupiedRecoveryTargets() throws -> Set<LiveCleanupTarget> {
        guard let holding = try recoveryDirectory() else { return [] }
        return try holding.exclusively { try occupiedRecoveryTargets(in: holding) }
    }

    private func occupiedRecoveryTargets(in holding: LiveDirectory) throws -> Set<LiveCleanupTarget> {
        Set(try LiveCleanupTarget.allCases.filter { try !occupiedLocations(for: $0, in: holding).isEmpty })
    }

    private func occupiedLocations(for target: LiveCleanupTarget, in holding: LiveDirectory) throws -> [RecoveryLocation] {
        let locations = [
            RecoveryLocation(target: target, isLegacy: false),
            RecoveryLocation(target: target, isLegacy: false, isReleasing: true),
            RecoveryLocation(target: target, isLegacy: true),
            RecoveryLocation(target: target, isLegacy: true, isReleasing: true)
        ]
        return try locations.filter { try holding.entry($0.name) != nil }
    }

    private func readRecovery(
        for target: LiveCleanupTarget, in holding: LiveDirectory, checkFileLocks: Bool = false
    ) throws -> LiveCleanupRecovery? {
        let locations = try occupiedLocations(for: target, in: holding)
        guard locations.count <= 1 else { throw LiveCleanupError.changed }
        guard let location = locations.first else { return nil }
        return try readRecovery(at: location, in: holding, checkFileLocks: checkFileLocks)
    }

    private func readRecovery(
        at location: RecoveryLocation, in holding: LiveDirectory, checkFileLocks: Bool = false
    ) throws -> LiveCleanupRecovery {
        guard let cache = try holding.childDirectory(location.name) else { throw LiveCleanupError.changed }
        let target = location.target
        let receipt = try readReceipt(at: location, in: holding)
        let snapshot = try LiveCacheSnapshot(cache, layout: target.layout, checkFileLocks: checkFileLocks,
                                             receipt: receipt.contents, isReleasing: location.isReleasing)
        guard location.isReleasing || snapshot.isCompleteCache else { throw LiveCleanupError.changed }
        return LiveCleanupRecovery(
            appName: target.appName, itemName: target.displayName, path: sourcePath(for: target),
            estimatedBytes: snapshot.estimatedBytes, isReleasePending: location.isReleasing,
            snapshot: snapshot, target: target, location: location, receipt: receipt
        )
    }

    private func validatedRecovery(_ recovery: LiveCleanupRecovery, in holding: LiveDirectory) throws -> LiveCleanupRecovery {
        guard let current = try readRecovery(for: recovery.target, in: holding, checkFileLocks: true),
              current.location == recovery.location, current.snapshot == recovery.snapshot,
              current.receipt.version == recovery.receipt.version else {
            throw LiveCleanupError.changed
        }
        return current
    }

    private func applications(for targets: [LiveCleanupTarget]) -> [LiveCleanupApplication] {
        let applications = Set(targets.map(\.application))
        return LiveCleanupApplication.allCases.filter(applications.contains)
    }

    private func verifyForMutation(_ applications: [LiveCleanupApplication]) async throws {
        for application in applications {
            guard !(await isAppRunning(application)) else { throw LiveCleanupError.appRunning(application.displayName) }
        }
        for application in applications {
            guard isVerifiedInstall(application) else { throw LiveCleanupError.unsupportedBuild(application.displayName) }
        }
        for application in applications {
            guard !(await isAppRunning(application)) else { throw LiveCleanupError.appRunning(application.displayName) }
        }
    }

    private nonisolated static func appPaths(_ application: LiveCleanupApplication, home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ].flatMap { directory in
            application.bundleNames.map { directory.appendingPathComponent($0, isDirectory: true) }
        }
    }

    private nonisolated static func installedAppPaths(_ application: LiveCleanupApplication, home: URL) -> [URL] {
        appPaths(application, home: home).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated static func hasVerifiedInstall(_ application: LiveCleanupApplication, home: URL) -> Bool {
        let release = application.release
        let installed = installedAppPaths(application, home: home)
        // Multiple copies could share the profile with different versions.
        guard installed.count == 1, let url = installed.first,
              let bundle = Bundle(url: url), bundle.bundleIdentifier == release.bundleID,
              let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              application.supportsAppVersion(info["CFBundleShortVersionString"] as? String),
              let build = info["CFBundleVersion"] as? String, !build.isEmpty else { return false }

        let frameworks = url.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        if application == .codex {
            let framework = frameworks.appendingPathComponent("Codex Framework.framework", isDirectory: true)
            let frameworkID = "com.openai.codex.framework"
            guard let engine = NSDictionary(contentsOf: framework.appendingPathComponent("Resources/Info.plist")),
                  engine["CFBundleIdentifier"] as? String == frameworkID,
                  application.supportsEngineVersion(engine["CFBundleShortVersionString"] as? String),
                  let engineBuild = engine["CFBundleVersion"] as? String, !engineBuild.isEmpty,
                  hasSignature(framework, identifier: frameworkID, team: release.team, strict: true) else { return false }
        } else {
            let framework = frameworks.appendingPathComponent("Electron Framework.framework", isDirectory: true)
            guard let electron = NSDictionary(contentsOf: framework.appendingPathComponent("Resources/Info.plist")),
                  application.supportsEngineVersion(
                      (electron["CFBundleVersion"] as? String) ?? (electron["CFBundleShortVersionString"] as? String)
                  ) else { return false }
            if application == .cursor {
                let frameworkID = "com.github.Electron.framework"
                guard electron["CFBundleIdentifier"] as? String == frameworkID,
                      hasSignature(framework, identifier: frameworkID, team: release.team, strict: true) else { return false }
            }
        }
        return hasSignature(url, identifier: release.bundleID, team: release.team, strict: application == .codex || application == .cursor)
    }

    private nonisolated static func hasSignature(_ url: URL, identifier: String, team: String, strict: Bool) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let identity = #"anchor apple generic and identifier "\#(identifier)" and certificate leaf[subject.OU] = "\#(team)""#
        let flags = SecCSFlags(rawValue: strict ? UInt32(kSecCSStrictValidate) : 0)
        return SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess &&
            SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess &&
            code.map { SecStaticCodeCheckValidity($0, flags, requirement) == errSecSuccess } == true
    }

    private nonisolated static func applicationIsRunning(_ application: LiveCleanupApplication, home: URL) async -> Bool {
        let bundleID = application.release.bundleID
        let visible = await MainActor.run {
            NSWorkspace.shared.runningApplications.contains { application in
                guard !application.isTerminated, let identifier = application.bundleIdentifier else { return false }
                return identifier == bundleID || identifier.hasPrefix(bundleID + ".")
            }
        }
        if visible { return true }

        // Include Electron helpers and detached children that Launch Services may omit.
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return true }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 64)
        let length = pids.withUnsafeMutableBytes { proc_listpids(UInt32(PROC_ALL_PIDS), 0, $0.baseAddress, Int32($0.count)) }
        guard length > 0, Int(length) < pids.count * MemoryLayout<pid_t>.stride else { return true }
        let paths = appPaths(application, home: home).map { $0.resolvingSymlinksInPath().path + "/Contents/" }
        let bundleComponents = application.bundleNames.map { "/\($0)/Contents/" }
        var executable = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(length) / MemoryLayout<pid_t>.stride) where pid > 0 {
            let count = executable.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            if count > 0 {
                let path = String(cString: executable)
                if paths.contains(where: path.hasPrefix) || bundleComponents.contains(where: path.contains) {
                    return true
                }
            }
        }
        return false
    }
}

enum LiveCleanupError: LocalizedError {
    case unavailable, unsupportedBuild(String), appRunning(String), nothingToClean, previewExpired, changed
    case recoveryExists, targetInRecovery, legacyRecoveryUnverified, rebuilt, releaseStarted, unsafeContents, busy, cacheInUse

    var errorDescription: String? {
        switch self {
        case .unavailable: L10n.text("This cache location is unavailable.")
        case let .unsupportedBuild(app): L10n.text("This version of %@ is outside the verified cleanup scope.", app)
        case let .appRunning(app): L10n.text("Quit %@ completely, then try again.", app)
        case .nothingToClean: L10n.text("There is no verified cache to clean.")
        case .previewExpired: L10n.text("This cleanup preview has expired. Preview again.")
        case .changed: L10n.text("The cache has changed. Check the current state before trying again.")
        case .recoveryExists: L10n.text("Restore or release the caches already in Recovery first.")
        case .targetInRecovery: L10n.text("Restore or release this cache in Recovery first.")
        case .legacyRecoveryUnverified: L10n.text("This older cache has no saved verification record. Its files were kept.")
        case .rebuilt: L10n.text("The app has already created a new cache. The new cache was kept.")
        case .releaseStarted: L10n.text("Space release has started. The remaining cache can only be released.")
        case .unsafeContents: L10n.text("The cache contains unexpected files. It was left untouched.")
        case .busy: L10n.text("Another cleanup is in progress. Try again shortly.")
        case .cacheInUse: L10n.text("A cache file is in use. Close the app using it, then try again.")
        }
    }
}
