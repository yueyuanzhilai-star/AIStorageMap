@testable import StorageCore
import XCTest

final class StorageReviewTests: XCTestCase {
    func testOnlyExactTestedCachesAppearInReadyToPreview() {
        let code = location("Code Cache/js", role: .componentCache, path: claudePath("Code Cache/js"))
        let graphics = location("GPUCache", role: .componentCache, path: claudePath("GPUCache"))
        let unverified = location(
            "generic Claude cache", role: .systemCache,
            path: home.appendingPathComponent("Library/Caches/com.anthropic.claudefordesktop").path
        )
        let outsideHome = location(
            "impostor cache", role: .componentCache,
            path: "/somewhere-else/Library/Application Support/Claude/GPUCache"
        )
        let app = app(
            [code, unverified, graphics, outsideHome], status: .partial,
            id: "claude-desktop", version: LiveCleanup.automaticRuleVersion
        )

        let items = StorageReview.items(for: app)

        XCTAssertEqual(items.map(\.group), [.candidate, .verify, .candidate, .verify])
        XCTAssertEqual(items.map(\.cleanupTarget), [.javaScript, nil, .graphicsShaders, nil])
        XCTAssertEqual(items[0].title, LiveCleanupTarget.javaScript.displayName)
        XCTAssertEqual(items[2].title, LiveCleanupTarget.graphicsShaders.displayName)
        XCTAssertEqual(LiveCleanup.availableTargets(for: app), [.javaScript, .graphicsShaders])
    }

    func testUnsupportedBuildAndIncompleteMeasurementsStayUnderVerification() {
        let code = location("Code Cache/js", role: .componentCache, path: claudePath("Code Cache/js"))
        let unsupported = app([code], id: "claude-desktop", version: "0")
        XCTAssertEqual(StorageReview.items(for: unsupported).map(\.group), [.verify])
        XCTAssertTrue(LiveCleanup.availableTargets(for: unsupported).isEmpty)

        let locations = [
            location("unreadable cache", role: .componentCache, status: .notScanned, path: claudePath("Code Cache/js")),
            location("partial cache", role: .componentCache, status: .partial, path: claudePath("GPUCache")),
            location("overlapping cache", role: .componentCache, countedElsewhere: true, path: claudePath("Code Cache/js")),
            location("cache with a link", role: .componentCache, skippedLinks: 1, path: claudePath("GPUCache")),
            location("zero allocation", role: .componentCache, allocatedBytes: 0, path: claudePath("Code Cache/js")),
            location("Cache", role: .unclassified),
        ]

        for location in locations {
            let app = app([location], status: .partial, id: "claude-desktop", version: LiveCleanup.automaticRuleVersion)
            XCTAssertEqual(StorageReview.items(for: app).map(\.group), [.verify])
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }
    }

    func testWasmCandidateRequiresCompiledEntryEvidence() {
        let path = claudePath("Code Cache/wasm")
        for signal in [nil, false, true] as [Bool?] {
            let wasm = location("Wasm", role: .componentCache, path: path, compiledWasm: signal)
            let source = app([wasm], id: "claude-desktop", version: LiveCleanup.automaticRuleVersion)
            XCTAssertEqual(LiveCleanup.availableTargets(for: source), signal == true ? [.webAssembly] : [])
        }
    }

    func testAntigravityIDECacheUsesItsOwnAppAndVersion() {
        let cache = location(
            "IDE shaders", role: .componentCache,
            path: home.appendingPathComponent("Library/Application Support/Antigravity IDE/GPUCache").path
        )
        for compatible in ["2.9.0", "2.9.1"] {
            let source = app([cache], id: "antigravity-ide", version: compatible)
            XCTAssertEqual(LiveCleanup.availableTargets(for: source), [.antigravityIDEShaders])
            XCTAssertEqual(StorageReview.items(for: source).map(\.group), [.candidate])
        }
        for unsupported in ["2.8.9", "3.0.0", "2.9.0-beta"] {
            XCTAssertTrue(LiveCleanup.availableTargets(for: app([cache], id: "antigravity-ide", version: unsupported)).isEmpty)
        }
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([cache], id: "antigravity", version: "2.9.0")).isEmpty)
    }

    func testCodexOnlyOffersTheVerifiedDesktopGraphicsCaches() {
        let profile = home.appendingPathComponent("Library/Application Support/Codex", isDirectory: true)
        let gpu = location("GPU shaders", role: .componentCache, path: profile.appendingPathComponent("Default/GPUCache").path)
        let other = location("Graphite", role: .componentCache, path: profile.appendingPathComponent("GraphiteDawnCache").path)
        let spareProfile = location("Extra profile", role: .componentCache, path: profile.appendingPathComponent("Profile 1/GPUCache").path)
        let otherDawn = location("WebGPU", role: .componentCache, path: profile.appendingPathComponent("Default/DawnWebGPUCache").path)
        let history = location("Work history", role: .workHistory)
        for compatible in ["26.1120.50957", "26.1201.41126"] {
            let source = app([gpu, other, spareProfile, otherDawn, history], id: "openai-codex", version: compatible)
            XCTAssertEqual(LiveCleanup.availableTargets(for: source), [.codexGraphicsShaders, .codexGraphiteRendering])
            XCTAssertEqual(StorageReview.items(for: source).map(\.group), [.candidate, .candidate, .verify, .verify, .keep])
        }
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([gpu], id: "openai-codex", version: "26.1119.99999")).isEmpty)
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([gpu], id: "openai-codex", version: "27.0.0")).isEmpty)
    }

    func testCodexWebGPUCandidateRequiresRankingStorageAtTheExactLocation() {
        let profile = home.appendingPathComponent("Library/Application Support/Codex", isDirectory: true)
        let path = profile.appendingPathComponent("Default/DawnWebGPUCache").path
        let version = "26.1120.50957"
        for compatible in [version, "26.1201.41126"] {
            for signal in [nil, false, true] as [Bool?] {
                let cache = location("WebGPU", role: .componentCache, path: path, indexedShaderData: signal)
                let source = app([cache], id: "openai-codex", version: compatible)
                let items = StorageReview.items(for: source)
                XCTAssertEqual(LiveCleanup.availableTargets(for: source), signal == true ? [.codexWebGPU] : [])
                XCTAssertEqual(items.map(\.group), signal == true ? [.candidate] : [.verify])
                if signal == false {
                    XCTAssertEqual(items.first?.title, LiveCleanupTarget.codexWebGPU.displayName)
                    XCTAssertEqual(items.first?.reason, L10n.text("No graphics cache entries were detected."))
                }
            }
        }

        let otherProfile = location(
            "Other profile", role: .componentCache,
            path: profile.appendingPathComponent("Profile 1/DawnWebGPUCache").path, indexedShaderData: true
        )
        let sibling = location(
            "DawnGraphite", role: .componentCache,
            path: profile.appendingPathComponent("Default/DawnGraphiteCache").path, indexedShaderData: true
        )
        let cache = location("WebGPU", role: .componentCache, path: path, indexedShaderData: true)
        let linked = location("Linked WebGPU", role: .componentCache, skippedLinks: 1, path: path, indexedShaderData: true)
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([otherProfile, sibling], id: "openai-codex", version: version)).isEmpty)
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([linked], id: "openai-codex", version: version)).isEmpty)
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([cache], id: "openai-codex", version: "26.1119.0")).isEmpty)
        XCTAssertTrue(LiveCleanup.availableTargets(for: app([cache], id: "openai-codex", version: "27.0.0")).isEmpty)
    }

    func testClaudeGraphiteRequiresAnExactVerifiedProfileAndRankingStorage() throws {
        let path = claudePath("GraphiteDawnCache")
        let version = LiveCleanup.automaticRuleVersion
        for signal in [nil, false, true] as [Bool?] {
            let graphite = location("Graphite", role: .componentCache, path: path, indexedShaderData: signal)
            let source = app([graphite], id: "claude-desktop", version: version)
            let item = try XCTUnwrap(StorageReview.items(for: source).first)
            let target: LiveCleanupTarget? = signal == true ? .claudeGraphiteRendering : nil
            XCTAssertEqual(LiveCleanup.availableTargets(for: source), target.map { [$0] } ?? [])
            XCTAssertEqual(item.cleanupTarget, target)
            XCTAssertEqual(item.group, signal == true ? .candidate : .verify)

            if signal == nil {
                XCTAssertEqual(item.title, L10n.text("Component Cache"))
                XCTAssertEqual(item.reason, L10n.text("No verified cleanup rule matches this location."))
            } else {
                XCTAssertEqual(item.title, L10n.text("Graphite Rendering Cache"))
            }
            if signal == false {
                XCTAssertEqual(item.reason, L10n.text("No graphics cache entries were detected."))
            }
        }

        let sibling = location("DawnGraphite", role: .componentCache,
                               path: claudePath("DawnGraphiteCache"), indexedShaderData: true)
        let unrelated = app([sibling], id: "claude-desktop", version: version)
        XCTAssertTrue(LiveCleanup.availableTargets(for: unrelated).isEmpty)
        XCTAssertEqual(StorageReview.items(for: unrelated).first?.title, L10n.text("Component Cache"))

        let graphite = location("Graphite", role: .componentCache, path: path, indexedShaderData: true)
        let compatible = app([graphite], id: "claude-desktop", version: "4.23119.0")
        XCTAssertEqual(LiveCleanup.availableTargets(for: compatible), [.claudeGraphiteRendering])
        for invalidVersion in [version + ".unsupported", "4.23117.0", "5.0.0"] {
            let unsupported = app([graphite], id: "claude-desktop", version: invalidVersion)
            XCTAssertTrue(LiveCleanup.availableTargets(for: unsupported).isEmpty)
            XCTAssertEqual(StorageReview.items(for: unsupported).first?.group, .verify)
        }
    }

    func testAntigravityJavaScriptPreviewRequiresCompiledEntries() {
        let path = home.appendingPathComponent("Library/Application Support/Antigravity IDE/Code Cache/js").path
        for signal in [nil, false, true] as [Bool?] {
            let code = location("IDE JavaScript", role: .componentCache, path: path, compiledCache: signal)
            let source = app([code], id: "antigravity-ide", version: "2.9.0")
            XCTAssertEqual(LiveCleanup.availableTargets(for: source), signal == true ? [.antigravityIDEJavaScript] : [])
            XCTAssertEqual(StorageReview.items(for: source).map(\.group), signal == true ? [.candidate] : [.verify])
        }
    }

    func testProtectedRolesTakePrecedenceOverMeasurementCaveats() {
        let histories = location(
            "sessions",
            role: .workHistory,
            status: .notScanned,
            countedElsewhere: true
        )
        let state = location(
            "credentials",
            role: .appState,
            status: .partial,
            skippedLinks: 1
        )

        let items = StorageReview.items(for: app([histories, state], status: .partial))

        XCTAssertEqual(items.map(\.group), [.keep, .keep])
        XCTAssertNotEqual(items[0].reason, items[1].reason)
    }

    func testFullyMeasuredTemporaryLogsAndRuntimeStillNeedVerification() {
        let locations = [
            location("temporary", role: .temporary),
            location("diagnostics", role: .diagnosticLog),
            location("runtime", role: .runtime),
            location("HTTP Cache", role: .webResponseCache),
        ]

        let items = StorageReview.items(for: app(locations))

        XCTAssertEqual(items.map(\.group), [.verify, .verify, .verify, .verify])
        XCTAssertEqual(Set(items.map(\.nextStep)).count, locations.count)
    }

    func testMissingLocationBreakdownDoesNotInferCacheCandidatesFromTotals() {
        XCTAssertTrue(StorageReview.items(for: app(nil)).isEmpty)
    }

    private func location(
        _ name: String,
        role: StorageRole,
        status: ScanCoverage = .complete,
        allocatedBytes: Int64 = 4_096,
        countedElsewhere: Bool = false,
        skippedLinks: Int = 0,
        path: String? = nil,
        compiledWasm: Bool? = nil,
        compiledCache: Bool? = nil,
        indexedShaderData: Bool? = nil
    ) -> LocationUsage {
        LocationUsage(
            path: path ?? "/fixture/\(name)",
            category: .cache,
            role: role,
            bytes: 1_000,
            allocatedBytes: allocatedBytes,
            status: status,
            issues: [],
            hasCountedElsewhere: countedElsewhere,
            skippedSymbolicLinkCount: skippedLinks,
            containsCompiledWasmEntries: compiledWasm,
            containsCompiledCacheEntries: compiledCache,
            hasIndexedShaderData: indexedShaderData
        )
    }

    private var home: URL { FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath() }

    private func claudePath(_ folder: String) -> String {
        home.appendingPathComponent("Library/Application Support/Claude/\(folder)").path
    }

    private func app(
        _ locations: [LocationUsage]?, status: ScanCoverage = .complete,
        id: String = "fixture", version: String? = nil
    ) -> AppUsage {
        AppUsage(
            id: id,
            name: "Fixture",
            version: version,
            bytes: 1_000,
            allocatedBytes: 4_096,
            rootPaths: locations?.map(\.path) ?? ["/fixture/Cache"],
            categories: [],
            issues: [],
            status: status,
            scannedRootCount: 1,
            hasSharedStorage: false,
            skippedSymbolicLinkCount: 0,
            locations: locations
        )
    }
}
