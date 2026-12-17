import Darwin
@testable import StorageCore
import XCTest

final class AppDiscoveryTests: XCTestCase {
    func testProtectsCLIHistoryAndKeepsItsAllocationOutOfMixedState() throws {
        try withHome { home in
            try write(11, to: ".claude/projects/project/session.jsonl", under: home)
            try write(13, to: ".claude/history.jsonl", under: home)
            try write(17, to: ".claude/file-history/operation/snapshot", under: home)
            try write(19, to: ".claude/settings.json", under: home)
            try write(23, to: ".claude/other-state.db", under: home)
            try write(29, to: ".gemini/tmp/project-a/chats/session.jsonl", under: home)
            try write(31, to: ".gemini/tmp/project-a/checkpoints/snapshot.json", under: home)
            try write(37, to: ".gemini/tmp/project-b/shell_history", under: home)
            try write(41, to: ".gemini/history/project-a/snapshot", under: home)
            try write(43, to: ".gemini/tmp/project-b/plans/plan.md", under: home)
            try write(47, to: ".gemini/settings.json", under: home)
            try write(53, to: ".gemini/antigravity/unrelated.db", under: home)
            try write(59, to: ".cache/.gemini/tmp/project-c/chats/session.jsonl", under: home)
            try write(61, to: ".cache/.gemini/other-tool/unrelated.db", under: home)

            let targets = discover(under: home).filter { $0.id != "antigravity" }
            XCTAssertEqual(targets.map(\.id), ["claude-code", "gemini-cli"])
            XCTAssertTrue(targets.allSatisfy { $0.version == nil })
            let report = StorageScanner().scan(targets)
            let claude = try XCTUnwrap(report.apps.first { $0.id == "claude-code" })
            let gemini = try XCTUnwrap(report.apps.first { $0.id == "gemini-cli" })
            XCTAssertEqual(report.apps.map(\.status), [.complete, .complete])
            XCTAssertEqual(claude.categories.first { $0.category == .sessions }?.bytes, 41)
            XCTAssertEqual(claude.categories.first { $0.category == .appData }?.bytes, 42)
            XCTAssertEqual(gemini.categories.first { $0.category == .sessions }?.bytes, 197)
            XCTAssertEqual(gemini.categories.first { $0.category == .appData }?.bytes, 90)
            XCTAssertTrue(report.apps.allSatisfy { app in
                StorageReview.items(for: app).allSatisfy { $0.group == .keep }
            })
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(".gemini/settings.json")).count, 47)
        }
    }

    func testDoesNotIdentifyUnrelatedOrLinkedDataAsACLI() throws {
        try withHome { home in
            try write(11, to: ".gemini/unrelated-tool/data.db", under: home)
            try write(13, to: "unrelated/claude/projects/session.jsonl", under: home)
            try write(17, to: "unrelated/project/chats/session.jsonl", under: home)
            try link(".claude", to: "unrelated/claude", under: home)
            try link(".gemini/tmp/linked", to: "unrelated/project", under: home)
            try link(".gemini/settings.json", to: ".gemini/unrelated-tool/data.db", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(19, to: ".gemini/tmp/real/state.db", under: home)
            try link(".gemini/tmp/real/chats", to: "unrelated/project/chats", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(23, to: ".gemini/tmp/actual/chats/session.jsonl", under: home)
            let target = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(target.id, "gemini-cli")
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)
            XCTAssertEqual(app.bytes, 42)
            XCTAssertEqual(app.status, .partial)
            XCTAssertFalse(app.rootPaths.contains { $0.contains("/linked/") })
        }
    }

    func testDesktopAndCLIProfilesRemainSeparate() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Claude", identifier: "com.anthropic.claudefordesktop", version: "4.23118.0", under: applications)
            try makeBundle("Gemini", identifier: "com.google.GeminiMacOS", version: "1.0", under: applications)
            try write(17, to: "Library/Application Support/Claude/Code Cache/js/file", under: home)
            try write(7, to: "Library/Application Support/Claude/Code Cache/wasm/file", under: home)
            try write(9, to: "Library/Application Support/Claude/Code Cache/electron-preload/file", under: home)
            try write(11, to: "Library/Application Support/Claude/GraphiteDawnCache/index", under: home)
            try write(13, to: "Library/Application Support/Claude/DawnGraphiteCache/index", under: home)
            try write(31, to: "Library/Application Support/Claude/local-agent-mode-sessions/sample/session", under: home)
            try write(37, to: "Library/Application Support/Claude/claude-code/version/cli", under: home)
            try write(19, to: ".claude/projects/project/session.jsonl", under: home)
            try write(23, to: ".gemini/tmp/project/chats/session.jsonl", under: home)
            let targets = discover(under: home)
            XCTAssertEqual(targets.map(\.id), ["claude-desktop", "gemini-desktop", "claude-code", "gemini-cli"])
            let claude = try XCTUnwrap(targets.first)
            XCTAssertEqual(claude.version, "4.23118.0")
            XCTAssertEqual(
                claude.roots.filter { $0.role == .componentCache }.map(\.url.lastPathComponent),
                ["js", "wasm", "GraphiteDawnCache"]
            )
            XCTAssertTrue(claude.roots.contains { $0.role == .unclassified && $0.url.lastPathComponent == "Code Cache" })
            XCTAssertTrue(claude.roots.contains { $0.role == .coworkTaskData && $0.url.lastPathComponent == "local-agent-mode-sessions" })
            XCTAssertTrue(claude.roots.contains { $0.role == .runtime && $0.url.lastPathComponent == "claude-code" })
            XCTAssertTrue(claude.roots.allSatisfy { !$0.url.path.contains("/.claude") })
            let locations = try XCTUnwrap(StorageScanner().scan([claude]).apps.only?.locations)
            XCTAssertEqual(locations.filter { $0.role == .componentCache }.map(\.bytes), [17, 7, 11])
            XCTAssertEqual(locations.first { $0.role == .unclassified }?.bytes, 9)
            XCTAssertEqual(locations.first { $0.role == .appState }?.bytes, 13)
        }
    }

    func testGeminiDesktopSeparatesOfflineWebStoresFromAppDataAndLogs() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Gemini", identifier: "com.google.GeminiMacOS", version: "1.150.3.1601", under: applications)
            let cache = "Library/Caches/com.google.GeminiMacOS"
            let webFiles = ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData/response", "WebKit/NetworkCache/Version 17/response"]
            for (index, name) in webFiles.enumerated() {
                try write(index + 1, to: cache + "/" + name, under: home)
            }
            try write(9, to: cache + "/Logs/diagnostic.log", under: home)
            try write(12, to: "Library/WebKit/com.google.GeminiMacOS/WebsiteData/state", under: home)
            try write(15, to: cache + "/unknown-cache", under: home)
            let target = try XCTUnwrap(discover(under: home).only)
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)
            let items = StorageReview.items(for: app)
            let web = items.filter { $0.location.role == .webResponseCache }
            XCTAssertEqual(app.id, "gemini-desktop")
            XCTAssertEqual(app.bytes, 51)
            XCTAssertEqual(web.map(\.location.bytes).sorted(), [1, 2, 3, 4, 5])
            XCTAssertTrue(web.allSatisfy { $0.group == .verify && $0.cleanupTarget == nil })
            XCTAssertEqual(items.first { $0.location.role == .diagnosticLog }?.location.bytes, 9)
            XCTAssertTrue(items.contains { $0.group == .keep && $0.location.bytes == 12 })
            XCTAssertTrue(items.contains { $0.location.role == .systemCache && $0.location.bytes == 15 })
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }
    }

    func testGrokBuildBundleUsesExistingCursorIdentityAndProfile() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Grok Build", identifier: "com.todesktop.230313mzl4w4u92", version: "3.32.25", under: applications)
            let detected = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(detected.id, "cursor")
            XCTAssertEqual(detected.name, L10n.text("Cursor / Grok Build"))
            XCTAssertEqual(detected.version, "3.32.25")

            try write(19, to: "Library/Application Support/Cursor/User/globalStorage/state.vscdb", under: home)
            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.bytes, 19)
            XCTAssertTrue(StorageReview.items(for: app).contains { $0.group == .keep && $0.location.bytes == 19 })
        }
    }

    func testGrokBuildOffersOnlyTheVerifiedVersionAndExactCacheComponents() throws {
        let verifiedVersion = "3.32.25"
        for version in [verifiedVersion, "3.32.26", "3.32.24", "4.0.0"] {
            let isSupported = version == verifiedVersion || version == "3.32.26"
            try withHome { home in
                let profile = "Library/Application Support/Cursor"
                let codeCache = profile + "/Code Cache"
                let javaScript = codeCache + "/js"
                let graphics = profile + "/GPUCache"
                try makeBundle("Grok Build", identifier: "com.todesktop.230313mzl4w4u92", version: version,
                               under: home.appendingPathComponent("Applications"))
                try write(11, to: javaScript + "/index", under: home)
                try write(13, to: javaScript + "/nested/0123456789abcdef_0", under: home)
                try write(17, to: graphics + "/index", under: home)
                try write(45_056, to: graphics + "/data_0", under: home)
                try write(19, to: codeCache + "/electron-preload/preserved", under: home)

                let initial = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
                let jsPath = home.appendingPathComponent(javaScript).path
                let initialJS = try XCTUnwrap(initial.locations?.first { $0.path == jsPath })
                XCTAssertEqual(initialJS.containsCompiledCacheEntries, false)
                let initialReview = try reportForReview(initial, fixtureHome: home)
                XCTAssertFalse(LiveCleanup.availableTargets(for: initialReview).contains(.cursorJavaScript))

                try write(23, to: javaScript + "/0123456789abcdef_0", under: home)
                let observed = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
                let review = try reportForReview(observed, fixtureHome: home)
                let expected: Set<LiveCleanupTarget> = isSupported ? [.cursorJavaScript, .cursorGraphicsShaders] : []
                XCTAssertEqual(Set(LiveCleanup.availableTargets(for: review)), expected)

                let items = StorageReview.items(for: review)
                let scripts = try XCTUnwrap(items.first { $0.location.path.hasSuffix("/" + javaScript) })
                XCTAssertEqual(scripts.location.role, .componentCache)
                XCTAssertEqual(scripts.location.containsCompiledCacheEntries, true)
                XCTAssertEqual(scripts.group, isSupported ? .candidate : .verify)
                let gpu = try XCTUnwrap(items.first { $0.location.path.hasSuffix("/" + graphics) })
                XCTAssertEqual(gpu.location.hasIndexedShaderData, true)
                XCTAssertEqual(gpu.group, isSupported ? .candidate : .verify)
                let parent = try XCTUnwrap(items.first { $0.location.path.hasSuffix("/" + codeCache) })
                XCTAssertEqual(parent.group, .keep)
                XCTAssertEqual(parent.location.bytes, 19)
                XCTAssertNil(parent.cleanupTarget)
            }
        }
    }

    private func reportForReview(_ report: AppUsage, fixtureHome: URL) throws -> AppUsage {
        // Review matches exact current-home paths. Only rebase the measured fixture metadata.
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let prefix = fixtureHome.path + "/"
        let locations = try XCTUnwrap(report.locations).map { location in
            XCTAssertTrue(location.path.hasPrefix(prefix))
            return LocationUsage(
                path: home.appendingPathComponent(String(location.path.dropFirst(prefix.count))).path,
                category: location.category, role: location.role, bytes: location.bytes,
                allocatedBytes: location.allocatedBytes, status: location.status, issues: location.issues,
                hasCountedElsewhere: location.hasCountedElsewhere, skippedSymbolicLinkCount: location.skippedSymbolicLinkCount,
                containsCompiledWasmEntries: location.containsCompiledWasmEntries,
                containsCompiledCacheEntries: location.containsCompiledCacheEntries,
                hasIndexedShaderData: location.hasIndexedShaderData, isDesktopLeftoverRoot: location.isDesktopLeftoverRoot
            )
        }
        return AppUsage(
            id: report.id, name: report.name, version: report.version, bytes: report.bytes,
            allocatedBytes: report.allocatedBytes, rootPaths: locations.map(\.path), categories: report.categories,
            issues: report.issues, status: report.status, scannedRootCount: report.scannedRootCount,
            hasSharedStorage: report.hasSharedStorage, skippedSymbolicLinkCount: report.skippedSymbolicLinkCount,
            locations: locations, desktopInstallation: report.desktopInstallation
        )
    }

    func testCursorSeparatesProtectedSessionStateAndReadOnlyDiagnostics() throws {
        try withHome { home in
            let profile = "Library/Application Support/Cursor"
            let transcripts = ".cursor/projects/fixture/agent-transcripts"
            let expected: [(path: String, file: String, bytes: Int, role: StorageRole, group: StorageReviewGroup)] = [
                (profile + "/User/globalStorage", "state.vscdb-wal", 11, .appState, .keep),
                (profile + "/User/workspaceStorage", "fixture/state.vscdb", 13, .appState, .keep),
                (transcripts, "session.jsonl", 17, .workHistory, .keep),
                (".cursor/projects", "fixture/project-state", 19, .appState, .keep),
                (profile, "User/settings.json", 23, .appState, .keep),
                (profile + "/Cache", "Cache_Data/file", 29, .webResponseCache, .verify),
                (profile + "/GPUCache", "index", 31, .componentCache, .verify),
                (profile + "/logs", "test/main.log", 37, .diagnosticLog, .verify),
                (profile + "/Code Cache/js", "index", 47, .componentCache, .verify),
                (profile + "/Code Cache", "wasm/preserved", 53, .appState, .keep)
            ]
            for fixture in expected { try write(fixture.bytes, to: fixture.path + "/" + fixture.file, under: home) }
            try write(41, to: "Library/Application Support/Code/User/workspaceStorage/state.vscdb", under: home)
            try write(43, to: "Library/Application Support/Cursor Nightly/User/globalStorage/state.vscdb", under: home)

            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.id, "cursor")
            XCTAssertEqual(app.bytes, 280)
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
            let items = StorageReview.items(for: app)
            for fixture in expected {
                let item = try XCTUnwrap(items.first { $0.location.path == home.appendingPathComponent(fixture.path).path })
                XCTAssertEqual(item.location.role, fixture.role)
                XCTAssertEqual(item.location.bytes, Int64(fixture.bytes))
                XCTAssertEqual(item.group, fixture.group)
                XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(fixture.path + "/" + fixture.file)),
                               Data(repeating: 1, count: fixture.bytes))
            }
        }
    }

    func testDevinAndWindsurfDesktopLocationsAreIndependentlyDiscoverable() throws {
        let markers = [
            "Library/Application Support/Windsurf/User/settings.json",
            "Library/Application Support/Devin/User/settings.json",
            ".codeium/windsurf/hooks.json", ".windsurf/extensions/fixture/extension", ".devin/extensions/fixture/extension"
        ]
        for marker in markers {
            try withHome { home in
                try write(11, to: ".codeium/hooks.json", under: home)
                try write(13, to: ".devin/rules/project.md", under: home)
                try write(17, to: ".local/bin/devin", under: home)
                try write(19, to: "Library/Application Support/Windsurf - Next/User/settings.json", under: home)
                XCTAssertTrue(discover(under: home).isEmpty)

                try write(23, to: marker, under: home)
                let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
                XCTAssertEqual(app.id, "windsurf")
                XCTAssertEqual(app.name, L10n.text("Devin Desktop / Windsurf"))
                XCTAssertNil(app.desktopInstallation)
                XCTAssertEqual(app.bytes, 23)
                XCTAssertTrue(StorageReview.items(for: app).allSatisfy { $0.group == .keep })
            }
        }
    }

    func testDevinAndWindsurfProfilesCountBothGenerationsOnceAndProtectHistory() throws {
        try withHome { home in
            let profiles = ["Library/Application Support/Windsurf", "Library/Application Support/Devin"]
            for profile in profiles {
                try write(11, to: profile + "/User/settings.json", under: home)
                try write(13, to: profile + "/User/History/project/revision", under: home)
                try write(17, to: profile + "/logs/sample", under: home)
                try write(19, to: profile + "/crashpad/sample", under: home)
            }
            try write(23, to: ".codeium/windsurf/hooks.json", under: home)
            try write(29, to: ".windsurf/extensions/old/fixture", under: home)
            try write(31, to: ".devin/extensions/new/fixture", under: home)

            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.id, "windsurf")
            XCTAssertEqual(app.bytes, 203)
            XCTAssertEqual(app.categories.first { $0.category == .sessions }?.bytes, 26)
            XCTAssertEqual(app.categories.first { $0.category == .logs }?.bytes, 72)
            XCTAssertEqual(app.categories.first { $0.category == .appData }?.bytes, 105)
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
            let items = StorageReview.items(for: app)
            for profile in profiles {
                let history = try XCTUnwrap(items.first { $0.location.path == home.appendingPathComponent(profile + "/User/History").path })
                XCTAssertEqual(history.group, .keep)
                for folder in ["logs", "crashpad"] {
                    let diagnostics = try XCTUnwrap(items.first { $0.location.path == home.appendingPathComponent(profile + "/" + folder).path })
                    XCTAssertEqual(diagnostics.location.role, .diagnosticLog)
                    XCTAssertEqual(diagnostics.group, .verify)
                }
            }
        }
    }

    func testCoworkRuntimeAndTaskDataUseSeparateProtectedLocationsAndAllocatedBytes() throws {
        try withHome { home in
            let claudeRoot = "Library/Application Support/Claude"
            let vm = claudeRoot + "/vm_bundles/claudevm.bundle"
            let runtime = vm + "/rootfs.img"
            let taskDisk = vm + "/sessiondata.img"
            let tasks = claudeRoot + "/local-agent-mode-sessions/account/org/sample.jsonl"
            let other = vm + "/unrecognized.img"
            try write(11, to: runtime, under: home)
            try write(13, to: taskDisk, under: home)
            try write(17, to: tasks, under: home)
            try write(19, to: other, under: home)

            let runtimeURL = home.appendingPathComponent(runtime)
            let file = try FileHandle(forWritingTo: runtimeURL)
            let logicalRuntimeSize: Int64 = 16 * 1_024 * 1_024
            try file.truncate(atOffset: UInt64(logicalRuntimeSize))
            try file.close()
            XCTAssertEqual(chmod(runtimeURL.path, 0), 0)
            let taskURL = home.appendingPathComponent(taskDisk)
            XCTAssertEqual(chmod(taskURL.path, 0), 0)
            var runtimeInfo = stat()
            XCTAssertEqual(lstat(runtimeURL.path, &runtimeInfo), 0)

            let target = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(target.id, "claude-desktop")
            XCTAssertNil(target.version)
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)
            XCTAssertEqual(app.status, .complete)
            XCTAssertEqual(app.bytes, logicalRuntimeSize + 49)
            XCTAssertEqual(app.categories.first { $0.category == .environment }?.allocatedBytes, runtimeInfo.st_blocks * 512)
            XCTAssertEqual(app.categories.first { $0.category == .sessions }?.bytes, 30)
            XCTAssertEqual(app.categories.first { $0.category == .appData }?.bytes, 19)
            let review = StorageReview.items(for: app).filter {
                $0.location.role == .coworkRuntime || $0.location.role == .coworkTaskData
            }
            XCTAssertEqual(review.map(\.group), [.keep, .keep, .keep])
            XCTAssertEqual(review.first { $0.location.role == .coworkRuntime }?.location.bytes, logicalRuntimeSize)
            XCTAssertTrue(review.allSatisfy { $0.cleanupTarget == nil })
            XCTAssertTrue(app.desktopLeftoverLocations.isEmpty)
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }
    }

    func testAntigravityIDEDoesNotShareTheOtherAntigravityProfile() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Antigravity 中文", identifier: "com.google.antigravity", version: "2.36.0", under: applications)
            try makeBundle("Antigravity IDE", identifier: "com.google.antigravity-ide", version: "2.9.0", under: applications)
            let standard = "Library/Application Support/Antigravity IDE"
            let variant = "Library/Application Support/Antigravity"
            try write(13, to: standard + "/GPUCache/index", under: home)
            try write(17, to: standard + "/Cache/Cache_Data/entry", under: home)
            try write(19, to: standard + "/Code Cache/js/entry", under: home)
            try write(23, to: ".gemini/antigravity-ide/brain/work/artifact", under: home)
            try write(29, to: ".antigravity-ide/extensions/extension", under: home)
            try write(31, to: variant + "/GPUCache/index", under: home)

            let targets = discover(under: home)
            XCTAssertEqual(targets.map(\.id), ["antigravity", "antigravity-ide"])
            XCTAssertEqual(targets.map(\.version), ["2.36.0", "2.9.0"])
            XCTAssertTrue(targets.allSatisfy { $0.desktopInstallation == .installed })
            let scanned = StorageScanner().scan(targets)
            let variantUsage = try XCTUnwrap(scanned.apps.first { $0.id == "antigravity" })
            let standardUsage = try XCTUnwrap(scanned.apps.first { $0.id == "antigravity-ide" })
            XCTAssertEqual(variantUsage.bytes, 31)
            XCTAssertEqual(standardUsage.bytes, 101)
            XCTAssertEqual(variantUsage.rootPaths, [
                home.appendingPathComponent(variant + "/GPUCache").path,
                home.appendingPathComponent(variant).path,
            ])
            XCTAssertTrue(LiveCleanup.availableTargets(for: variantUsage).isEmpty)
            let variantLocations = try XCTUnwrap(variantUsage.locations)
            XCTAssertEqual(variantLocations.first { $0.path.hasSuffix("/GPUCache") }?.role, .componentCache)
            XCTAssertEqual(variantLocations.first { $0.path.hasSuffix("/GPUCache") }?.bytes, 31)
            XCTAssertEqual(variantLocations.first { $0.path == home.appendingPathComponent(variant).path }?.bytes, 0)
            XCTAssertFalse(scanned.apps.contains(where: \.hasSharedStorage))
            let locations = try XCTUnwrap(standardUsage.locations)
            let shader = try XCTUnwrap(locations.first { $0.role == .componentCache })
            XCTAssertEqual(shader.path, home.appendingPathComponent(standard + "/GPUCache").path)
            XCTAssertEqual(shader.bytes, 13)
            XCTAssertEqual(locations.first { $0.role == .webResponseCache }?.bytes, 17)
            XCTAssertEqual(locations.first { $0.role == .workHistory }?.bytes, 23)
            let scriptCache = try XCTUnwrap(locations.first {
                $0.role == .componentCache && $0.path == home.appendingPathComponent(standard + "/Code Cache/js").path
            })
            XCTAssertEqual(scriptCache.bytes, 19)
            XCTAssertEqual(scriptCache.containsCompiledCacheEntries, false)
            let profile = try XCTUnwrap(locations.first { $0.path == home.appendingPathComponent(standard).path })
            XCTAssertEqual(profile.role, .appState)
            XCTAssertEqual(profile.bytes, 0)
        }
    }

    func testAntigravitySplitsReadOnlyCachesWithoutOfferingLiveCleanup() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Antigravity", identifier: "com.google.antigravity", version: "2.39.0", under: applications)
            let profile = "Library/Application Support/Antigravity"
            try write(11, to: profile + "/GPUCache/index", under: home)
            try write(13, to: profile + "/Code Cache/js/index", under: home)
            try write(17, to: profile + "/Code Cache/wasm/index", under: home)
            try write(19, to: profile + "/GraphiteDawnCache/index", under: home)
            try write(23, to: profile + "/Cache/Cache_Data/entry", under: home)
            try write(29, to: profile + "/User/settings.json", under: home)

            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.id, "antigravity")
            XCTAssertEqual(app.bytes, 11 + 13 + 17 + 19 + 23 + 29)
            let locations = try XCTUnwrap(app.locations)
            XCTAssertEqual(locations.first { $0.path.hasSuffix("/GPUCache") }?.role, .componentCache)
            XCTAssertEqual(locations.first { $0.path.hasSuffix("/Code Cache/js") }?.role, .componentCache)
            XCTAssertEqual(locations.first { $0.path.hasSuffix("/Code Cache/wasm") }?.role, .componentCache)
            XCTAssertEqual(locations.first { $0.path.hasSuffix("/GraphiteDawnCache") }?.role, .componentCache)
            XCTAssertEqual(locations.first { $0.path.hasSuffix("/Cache") }?.role, .webResponseCache)
            XCTAssertEqual(locations.first { $0.path == home.appendingPathComponent(profile).path }?.bytes, 29)
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
            XCTAssertFalse(StorageReview.items(for: app).contains { $0.group == .candidate })
        }
    }

    func testGeminiWebUsesOnlyExactFirstPartyIndexedDBDirectoriesInChromeDefault() throws {
        try withHome { home in
            let chrome = "Library/Application Support/Google/Chrome"
            let profile = chrome + "/Default"
            let site = "https_gemini.google.com_0"
            let indexedDB = profile + "/IndexedDB"
            try write(11, to: indexedDB + "/" + site + ".indexeddb.leveldb/000001.ldb", under: home)
            try write(13, to: indexedDB + "/" + site + ".indexeddb.blob/1/00/2", under: home)
            try write(17, to: indexedDB + "/" + site + "/synthetic-sqlite", under: home)
            try write(19, to: indexedDB + "/https_accounts.google.com_0.indexeddb.leveldb/000001.ldb", under: home)
            try write(23, to: indexedDB + "/https_gemini.google.com_8443.indexeddb.leveldb/000001.ldb", under: home)
            try write(29, to: indexedDB + "/" + site + ".indexeddb.leveldb.backup/000001.ldb", under: home)
            try write(31, to: chrome + "/Profile 1/IndexedDB/" + site + ".indexeddb.blob/1/00/2", under: home)
            try write(37, to: profile + "/WebStorage/1/IndexedDB/storage", under: home)
            try write(41, to: profile + "/Local Storage/leveldb/000001.ldb", under: home)
            try write(43, to: profile + "/Service Worker/CacheStorage/data", under: home)
            try write(47, to: profile + "/History", under: home)

            let target = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(target.id, "gemini-web-chrome")
            XCTAssertNil(target.desktopInstallation)
            XCTAssertEqual(target.roots.map(\.url.lastPathComponent), [site + ".indexeddb.leveldb", site + ".indexeddb.blob", site])
            XCTAssertTrue(target.roots.allSatisfy { $0.role == .appState })
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)
            XCTAssertEqual(app.bytes, 41)
            XCTAssertEqual(app.status, .complete)
            XCTAssertTrue(StorageReview.items(for: app).allSatisfy { $0.group == .keep })
        }
    }

    func testGeminiWebDoesNotInferAProfileOrFollowALinkedSiteRoot() throws {
        try withHome { home in
            let indexedDB = "Library/Application Support/Google/Chrome/Default/IndexedDB"
            let site = indexedDB + "/https_gemini.google.com_0"
            try write(19, to: indexedDB + "/https_other-site.example_0.indexeddb.leveldb/data", under: home)
            try write(23, to: site + ".indexeddb.blob.backup/data", under: home)
            try write(37, to: site, under: home)
            try write(41, to: "unrelated/source", under: home)
            try link(site + ".indexeddb.leveldb", to: "unrelated", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(17, to: site + ".indexeddb.blob/1/00/2", under: home)
            let target = try XCTUnwrap(discover(under: home).only)
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)

            XCTAssertEqual(app.bytes, 17)
            XCTAssertEqual(app.status, .partial)
            XCTAssertEqual(app.skippedSymbolicLinkCount, 1)
            XCTAssertEqual(app.locations?.map(\.status), [.notScanned, .complete])
        }
    }

    func testReportsOnlyNamespacedDesktopDataWhenBundlesAreMissing() throws {
        try withHome { home in
            try write(17, to: "Library/Caches/com.anthropic.claudefordesktop/entries", under: home)
            try write(19, to: "Library/WebKit/com.google.GeminiMacOS/state.db", under: home)
            try write(23, to: "Library/Application Support/Claude/ambiguous-data.db", under: home)
            try write(29, to: "Library/Caches/com.google.Chrome/Gemini/session.json", under: home)
            try write(31, to: ".claude/projects/project/session.jsonl", under: home)
            try write(37, to: ".codex/sessions/2026/12/03/session.jsonl", under: home)

            let report = StorageScanner().scan(discover(under: home))
            let leftovers = report.apps.filter(\.isMeasuredDesktopLeftover)
            XCTAssertEqual(leftovers.map(\.id), ["claude-desktop", "gemini-desktop"])
            XCTAssertEqual(leftovers.map(\.bytes), [17, 19])
            XCTAssertTrue(leftovers.allSatisfy { $0.desktopInstallation == .bundleNotFoundInApplications })
            XCTAssertTrue(leftovers.allSatisfy { app in
                StorageReview.items(for: app).allSatisfy { $0.group != .candidate }
            })
            XCTAssertNil(report.apps.first { $0.id == "claude-code" }?.desktopInstallation)
            XCTAssertNil(report.apps.first { $0.id == "openai-codex" }?.desktopInstallation)

            let observed = try XCTUnwrap(leftovers.first)
            let encoded = try JSONEncoder().encode(observed)
            let current = try JSONDecoder().decode(AppUsage.self, from: encoded)
            XCTAssertTrue(current.isMeasuredDesktopLeftover)
            var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            let oldLocations = try XCTUnwrap(legacy["locations"] as? [[String: Any]])
            legacy["locations"] = oldLocations.map { location in
                location.filter { $0.key != "isDesktopLeftoverRoot" }
            }
            let beforeScope = try JSONDecoder().decode(AppUsage.self, from: JSONSerialization.data(withJSONObject: legacy))
            XCTAssertEqual(beforeScope.desktopLeftoverAllocatedBytes, observed.allocatedBytes)
            legacy.removeValue(forKey: "desktopInstallation")
            let oldData = try JSONSerialization.data(withJSONObject: legacy)
            let oldUsage = try JSONDecoder().decode(AppUsage.self, from: oldData)
            XCTAssertNil(oldUsage.desktopInstallation)
            XCTAssertFalse(oldUsage.isMeasuredDesktopLeftover)
        }
    }

    func testAntigravityIDELeftoverScopeKeepsProtectedAndAdjacentDataOutOfItsTotal() throws {
        try withHome { home in
            let desktop = "Library/Application Support/Antigravity IDE"
            let other = "Library/Application Support/Antigravity"
            let protected = ".gemini/antigravity-ide/brain/work/artifact"
            let shader = desktop + "/GPUCache/index"
            let scripts = desktop + "/Code Cache/js/entry"
            try write(13, to: shader, under: home)
            try write(17, to: scripts, under: home)
            try write(19, to: desktop + "/Cache/Cache_Data/entry", under: home)
            try write(23, to: desktop + "/Code Cache/wasm/entry", under: home)
            try write(29, to: protected, under: home)
            try write(31, to: ".antigravity-ide/extensions/extension", under: home)
            try write(37, to: other + "/GPUCache/index", under: home)
            try write(41, to: ".gemini/tmp/project/chats/session.jsonl", under: home)

            let report = StorageScanner().scan(discover(under: home))
            let app = try XCTUnwrap(report.apps.filter(\.isMeasuredDesktopLeftover).only)
            XCTAssertEqual(app.id, "antigravity-ide")
            XCTAssertEqual(app.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertEqual(app.bytes, 132)
            XCTAssertEqual(app.desktopLeftoverLocations.map(\.path), [shader, scripts].map {
                home.appendingPathComponent($0).deletingLastPathComponent().path
            })
            XCTAssertEqual(app.desktopLeftoverLocations.map(\.bytes), [13, 17])
            XCTAssertEqual(app.desktopLeftoverAllocatedBytes, app.desktopLeftoverLocations.reduce(0) { $0 + $1.allocatedBytes })
            XCTAssertLessThan(app.desktopLeftoverAllocatedBytes, app.allocatedBytes)
            XCTAssertEqual(report.apps.first { $0.id == "antigravity" }?.bytes, 37)
            XCTAssertEqual(report.apps.first { $0.id == "gemini-cli" }?.bytes, 41)
            XCTAssertTrue(StorageReview.items(for: app).contains { $0.location.role == .workHistory && $0.group == .keep })
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
            let decoded = try JSONDecoder().decode(AppUsage.self, from: JSONEncoder().encode(app))
            XCTAssertEqual(decoded.desktopLeftoverAllocatedBytes, app.desktopLeftoverAllocatedBytes)
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(protected)), Data(repeating: 1, count: 29))
        }
    }

    func testCodexDesktopLeftoversOnlyMeasureKnownRootsWithoutALocalProfile() throws {
        try withHome { home in
            let profile = "Library/Application Support/Codex"
            let cache = "Library/Caches/com.openai.codex"
            let shaders = profile + "/Default/GPUCache"
            let http = "Library/HTTPStorages/com.openai.codex"
            try write(13, to: profile + "/Default/Local Storage/retained", under: home)
            try write(17, to: profile + "/Profile 1/GPUCache/index", under: home)
            try write(19, to: "Library/Application Support/com.openai.codex/retained", under: home)
            try write(23, to: cache + ".other/another-cache", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(29, to: cache + "/entry", under: home)
            try write(31, to: shaders + "/index", under: home)
            try write(37, to: http + "/state", under: home)
            let report = StorageScanner().scan(discover(under: home))
            let app = try XCTUnwrap(report.apps.only)
            XCTAssertEqual(app.id, "openai-codex")
            XCTAssertEqual(app.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertTrue(app.isMeasuredDesktopLeftover)
            XCTAssertEqual(app.rootPaths, [cache, shaders, http].map { home.appendingPathComponent($0).path })
            XCTAssertEqual(app.desktopLeftoverLocations.map(\.bytes), [29, 31, 37])
            XCTAssertEqual(report.totalBytes, 97)
            XCTAssertEqual(report.totalAllocatedBytes, app.desktopLeftoverAllocatedBytes)
            XCTAssertEqual(StorageReview.items(for: app).map(\.group), [.verify, .verify, .keep])
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }
    }

    func testClassicUpdateDownloadsRemainSeparateFromNewChatGPTAndProtectedData() throws {
        try withHome { home in
            let systemApplications = home.appendingPathComponent("System Applications")
            let userApplications = home.appendingPathComponent("Applications")
            let updater = "Library/Caches/com.openai.chat/org.sparkle-project.Sparkle"
            let downloads = updater + "/PersistentDownloads"
            let id = "openai-chatgpt-classic"
            try makeBundle("ChatGPT", identifier: "com.openai.codex", version: "26.1120.50957", under: systemApplications)
            try write(11, to: "Library/Caches/com.openai.codex/current-cache", under: home)
            try write(13, to: updater + "/Installation/active-install", under: home)
            try write(17, to: downloads + ".backup/other-update", under: home)
            try write(19, to: "Library/HTTPStorages/com.openai.chat/state", under: home)
            try write(23, to: "Library/Application Support/com.openai.chat/chat-data", under: home)
            XCTAssertEqual(discover(under: home).map(\.id), ["openai-codex"])

            try write(29, to: downloads + "/sample-token/update.dmg", under: home)
            let report = StorageScanner().scan(discover(under: home))
            let classic = try XCTUnwrap(report.apps.first { $0.id == id })
            XCTAssertEqual(classic.name, "ChatGPT Classic")
            XCTAssertEqual(classic.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertEqual(classic.desktopLeftoverLocations.map(\.path), [home.appendingPathComponent(downloads).path])
            XCTAssertEqual(classic.bytes, 29)
            XCTAssertEqual(classic.desktopLeftoverAllocatedBytes, classic.allocatedBytes)
            XCTAssertEqual(StorageReview.items(for: classic).map(\.group), [.verify])
            XCTAssertTrue(LiveCleanup.availableTargets(for: classic).isEmpty)
            XCTAssertEqual(report.apps.first { $0.id == "openai-codex" }?.bytes, 11)

            // The verified Classic disk image also names its bundle ChatGPT.app.
            try makeBundle("ChatGPT", identifier: "com.openai.chat", version: "1.2026.183", under: userApplications)
            let both = discover(under: home)
            XCTAssertEqual(both.map(\.id), ["openai-codex", id])
            XCTAssertEqual(both.map(\.version), ["26.1120.50957", "1.2026.183"])
            XCTAssertTrue(both.allSatisfy { $0.desktopInstallation == .installed })
            XCTAssertFalse(StorageScanner().scan(both).apps.contains(where: \.isMeasuredDesktopLeftover))
        }
    }

    func testClassicUpdateResidueRequiresARealDirectoryAndCompleteBundleInventory() throws {
        try withHome { home in
            let downloads = "Library/Caches/com.openai.chat/org.sparkle-project.Sparkle/PersistentDownloads"
            try write(11, to: "unrelated/update.dmg", under: home)
            try link(downloads, to: "unrelated", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try FileManager.default.removeItem(at: home.appendingPathComponent(downloads))
            try write(13, to: downloads + "/sample-token/update.dmg", under: home)
            try link("Applications", to: "Other Applications", under: home)
            let unclear = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(unclear.bytes, 13)
            XCTAssertNil(unclear.desktopInstallation)
            XCTAssertFalse(unclear.isMeasuredDesktopLeftover)
        }
    }

    func testCodexDesktopLeftoverScopeDoesNotCountCLIHistoryOrEnclosingProfileTwice() throws {
        try withHome { home in
            let profile = "Library/Application Support/Codex"
            let shaders = profile + "/Default/GPUCache"
            let active = ".codex/sessions/2026/12/03/active.jsonl"
            let archived = ".codex/archived_sessions/archived.jsonl"
            try write(13, to: shaders + "/index", under: home)
            try write(17, to: profile + "/Default/DawnWebGPUCache/index", under: home)
            try write(19, to: profile + "/Default/Local Storage/work-state", under: home)
            try write(23, to: active, under: home)
            try write(29, to: archived, under: home)
            try write(31, to: ".codex/other-state", under: home)

            let report = StorageScanner().scan(discover(under: home))
            let app = try XCTUnwrap(report.apps.only)
            XCTAssertEqual(app.id, "openai-codex")
            XCTAssertEqual(app.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertEqual(report.totalBytes, 132)
            let residual = try XCTUnwrap(app.desktopLeftoverLocations.only)
            XCTAssertEqual(residual.path, home.appendingPathComponent(shaders).path)
            XCTAssertEqual(residual.bytes, 13)
            XCTAssertEqual(app.desktopLeftoverAllocatedBytes, residual.allocatedBytes)
            XCTAssertLessThan(app.desktopLeftoverAllocatedBytes, app.allocatedBytes)
            let locations = try XCTUnwrap(app.locations)
            let enclosingProfile = try XCTUnwrap(locations.first { $0.path == home.appendingPathComponent(profile).path })
            XCTAssertEqual(enclosingProfile.bytes, 19)
            XCTAssertTrue(enclosingProfile.hasCountedElsewhere)
            let history = StorageReview.items(for: app).filter { $0.location.role == .workHistory }
            XCTAssertEqual(history.map { $0.location.bytes }, [23, 29])
            XCTAssertTrue(history.allSatisfy { $0.group == .keep && $0.location.isDesktopLeftoverRoot == false })
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(active)), Data(repeating: 1, count: 23))
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent(archived)), Data(repeating: 1, count: 29))
        }
    }

    func testCodexDesktopLeftoversAreSuppressedForIncompleteInventoryAndMultipleInstalls() throws {
        try withHome { home in
            let userApplications = home.appendingPathComponent("Applications")
            let systemApplications = home.appendingPathComponent("System Applications")
            try write(13, to: "Library/Caches/com.openai.codex/entry", under: home)
            try link("Applications", to: "Other Applications", under: home)

            let uncertain = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertNil(uncertain.desktopInstallation)
            XCTAssertEqual(uncertain.bytes, 13)
            XCTAssertTrue(uncertain.desktopLeftoverLocations.isEmpty)
            XCTAssertFalse(uncertain.isMeasuredDesktopLeftover)

            try FileManager.default.removeItem(at: userApplications)
            try makeBundle("Renamed Codex", identifier: "com.openai.codex", version: "26.1120.50957", under: userApplications)
            let renamed = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(renamed.desktopInstallation, .installed)
            XCTAssertFalse(renamed.isMeasuredDesktopLeftover)

            try makeBundle("ChatGPT", identifier: "com.openai.codex", version: "26.1120.50957", under: systemApplications)
            let installed = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(installed.id, "openai-codex")
            XCTAssertEqual(installed.desktopInstallation, .installed)
            XCTAssertEqual(installed.bytes, 13)
            XCTAssertTrue(installed.desktopLeftoverLocations.isEmpty)
            XCTAssertFalse(installed.isMeasuredDesktopLeftover)
        }
    }

    func testCodexDesktopLeftoversDoNotFollowLinkedRootsOrAncestors() throws {
        try withHome { home in
            let profile = "Library/Application Support/Codex"
            try write(19, to: "unrelated/GPUCache/index", under: home)
            try link("Library/Caches/com.openai.codex", to: "unrelated", under: home)
            try link(profile + "/Default", to: "unrelated", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(23, to: "Library/HTTPStorages/com.openai.codex/state", under: home)
            let report = StorageScanner().scan(discover(under: home))
            let app = try XCTUnwrap(report.apps.only)
            XCTAssertEqual(app.status, .partial)
            XCTAssertEqual(app.desktopLeftoverLocations.map(\.status), [.notScanned, .notScanned, .complete])
            XCTAssertEqual(app.desktopLeftoverLocations.map(\.bytes), [0, 0, 23])
            XCTAssertEqual(report.totalBytes, 23)
            XCTAssertEqual(app.desktopLeftoverAllocatedBytes, report.totalAllocatedBytes)
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent("unrelated/GPUCache/index")), Data(repeating: 1, count: 19))
        }
    }

    func testEmptyOrLinkedAntigravityIDERootsDoNotUseTheProtectedProfileBytes() throws {
        try withHome { home in
            let desktop = "Library/Application Support/Antigravity IDE"
            let shaders = home.appendingPathComponent(desktop + "/GPUCache")
            try FileManager.default.createDirectory(at: shaders, withIntermediateDirectories: true)
            try write(19, to: ".gemini/antigravity-ide/brain/work/artifact", under: home)
            try write(29, to: "unrelated/entries", under: home)
            try link(desktop + "/Code Cache/js", to: "unrelated", under: home)

            let initial = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(initial.bytes, 19)
            XCTAssertEqual(initial.desktopLeftoverLocations.map(\.status), [.complete, .notScanned])
            XCTAssertFalse(initial.isMeasuredDesktopLeftover)

            try write(17, to: desktop + "/GPUCache/index", under: home)
            let partial = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(partial.status, .partial)
            XCTAssertTrue(partial.isMeasuredDesktopLeftover)
            XCTAssertEqual(partial.desktopLeftoverLocations.map(\.bytes), [17, 0])
            XCTAssertEqual(partial.desktopLeftoverLocations.map(\.status), [.complete, .notScanned])
            XCTAssertEqual(partial.desktopLeftoverAllocatedBytes, partial.desktopLeftoverLocations.first?.allocatedBytes)
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent("unrelated/entries")), Data(repeating: 1, count: 29))
        }
    }

    func testAntigravityIDEIsRecognizedThroughAFinderAliasAndASymbolicLink() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            let alternate = home.appendingPathComponent("Alternate installation")
            try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
            try makeBundle("Alternate IDE", identifier: "com.google.antigravity-ide", version: "2.9.0", under: alternate)
            try write(17, to: "Library/Application Support/Antigravity IDE/GPUCache/index", under: home)
            let bundle = alternate.appendingPathComponent("Alternate IDE.app")
            let alias = applications.appendingPathComponent("Editor Shortcut")
            let bookmark = try bundle.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
            try URL.writeBookmarkData(bookmark, to: alias)

            let foundThroughAlias = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(foundThroughAlias.desktopInstallation, .installed)
            XCTAssertEqual(foundThroughAlias.version, "2.9.0")
            try FileManager.default.removeItem(at: alias)
            try link("Applications/Other Editor.app", to: "Alternate installation/Alternate IDE.app", under: home)

            let foundThroughLink = try XCTUnwrap(discover(under: home).only)
            XCTAssertEqual(foundThroughLink.desktopInstallation, .installed)
            XCTAssertFalse(try XCTUnwrap(StorageScanner().scan([foundThroughLink]).apps.only).isMeasuredDesktopLeftover)
        }
    }

    func testIncompleteApplicationInventoryDoesNotLabelAntigravityIDEDataAsALeftover() throws {
        try withHome { home in
            try write(17, to: "Library/Application Support/Antigravity IDE/GPUCache/index", under: home)
            try write(19, to: ".gemini/antigravity-ide/brain/work/artifact", under: home)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("Applications/Incomplete.app/Contents"), withIntermediateDirectories: true
            )

            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.id, "antigravity-ide")
            XCTAssertEqual(app.bytes, 36)
            XCTAssertNil(app.desktopInstallation)
            XCTAssertFalse(app.isMeasuredDesktopLeftover)
            XCTAssertTrue(app.desktopLeftoverLocations.isEmpty)
            XCTAssertTrue(app.locations?.contains { $0.isDesktopLeftoverRoot == true } == true)
        }
    }

    func testKnownScopeDoesNotFallBackToProfileBytesIfAnExpectedRootDisappeared() throws {
        try withHome { home in
            try write(19, to: ".gemini/antigravity-ide/brain/work/artifact", under: home)
            let remaining = ScanRoot(url: home.appendingPathComponent(".gemini/antigravity-ide/brain"),
                                     category: .sessions, role: .workHistory, isDesktopLeftoverRoot: false)
            let target = ScanTarget(id: "antigravity-ide", name: "Antigravity IDE", roots: [remaining],
                                    desktopInstallation: .bundleNotFoundInApplications)
            let app = try XCTUnwrap(StorageScanner().scan([target]).apps.only)
            XCTAssertGreaterThan(app.allocatedBytes, 0)
            XCTAssertTrue(app.desktopLeftoverLocations.isEmpty)
            XCTAssertFalse(app.isMeasuredDesktopLeftover)
        }
    }

    func testRenamedBundlesInEitherApplicationsFolderAreInstalled() throws {
        try withHome { home in
            let system = home.appendingPathComponent("System Applications")
            let personal = home.appendingPathComponent("Applications")
            try makeBundle("Claude Copy", identifier: "com.anthropic.claudefordesktop", version: "4.23118.0", under: system)
            try makeBundle("Gemini Renamed", identifier: "com.google.GeminiMacOS", version: "1.0", under: personal)
            try write(17, to: "Library/Caches/com.anthropic.claudefordesktop/entries", under: home)
            try write(19, to: "Library/WebKit/com.google.GeminiMacOS/state.db", under: home)

            let report = StorageScanner().scan(discover(under: home))
            XCTAssertEqual(report.apps.map(\.id), ["claude-desktop", "gemini-desktop"])
            XCTAssertTrue(report.apps.allSatisfy { $0.desktopInstallation == .installed })
            XCTAssertTrue(report.apps.filter(\.isMeasuredDesktopLeftover).isEmpty)
        }
    }

    func testEmptyAndBlockedRootsNeverCountAsMeasuredLeftovers() throws {
        try withHome { home in
            try write(17, to: "unrelated/entries", under: home)
            try link("Library/Caches/com.anthropic.claudefordesktop", to: "unrelated", under: home)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("Library/WebKit/com.google.GeminiMacOS"),
                withIntermediateDirectories: true
            )
            let initial = StorageScanner().scan(discover(under: home))
            let empty = try XCTUnwrap(initial.apps.only)
            XCTAssertEqual(empty.id, "gemini-desktop")
            XCTAssertEqual(empty.allocatedBytes, 0)
            XCTAssertFalse(empty.isMeasuredDesktopLeftover)

            try write(19, to: "Library/WebKit/com.google.GeminiMacOS/state.db", under: home)
            try link("Applications", to: "unrelated", under: home)
            let uncertain = StorageScanner().scan(discover(under: home))
            let gemini = try XCTUnwrap(uncertain.apps.only)
            XCTAssertEqual(gemini.id, "gemini-desktop")
            XCTAssertEqual(gemini.bytes, 19)
            XCTAssertNil(gemini.desktopInstallation)
            XCTAssertFalse(gemini.isMeasuredDesktopLeftover)
            XCTAssertEqual(try Data(contentsOf: home.appendingPathComponent("unrelated/entries")).count, 17)
        }
    }

    func testInventoryProtectsModelStoresAndKeepsEditorDataScoped() throws {
        try withHome { home in
            try write(11, to: ".cursor/projects/editor-a/agent-transcripts/session.jsonl", under: home)
            try write(13, to: ".cursor/projects/editor-a/state.db", under: home)
            try write(17, to: ".codeium/windsurf/hooks.json", under: home)
            try write(19, to: ".codeium/unrelated/index.db", under: home)
            try write(23, to: ".gemini/antigravity/brain/session/transcript.jsonl", under: home)
            try write(29, to: "Library/Application Support/Antigravity/data.db", under: home)
            try write(31, to: ".local/share/opencode/opencode.db", under: home)
            try write(37, to: ".local/share/opencode/log/opencode.log", under: home)
            try write(41, to: ".ollama/models/blobs/model", under: home)
            try write(43, to: ".ollama/private-key", under: home)
            try write(47, to: ".lmstudio/models/publisher/model/weights.gguf", under: home)
            try write(53, to: ".lmstudio/conversations/thread.json", under: home)

            let report = StorageScanner().scan(discover(under: home))
            XCTAssertEqual(report.apps.map(\.id), ["cursor", "windsurf", "antigravity", "opencode", "ollama", "lm-studio"])
            let apps = Dictionary(uniqueKeysWithValues: report.apps.map { ($0.id, $0) })
            XCTAssertEqual(apps["cursor"]?.categories.first { $0.category == .sessions }?.bytes, 11)
            XCTAssertEqual(apps["windsurf"]?.bytes, 17)
            XCTAssertEqual(apps["antigravity"]?.bytes, 52)
            XCTAssertEqual(apps["gemini-cli"]?.bytes, nil)
            XCTAssertEqual(apps["opencode"]?.categories.first { $0.category == .appData }?.bytes, 31)
            let ollama = try XCTUnwrap(apps["ollama"])
            let studio = try XCTUnwrap(apps["lm-studio"])
            XCTAssertEqual(ollama.bytes, 41)
            XCTAssertEqual(studio.categories.first { $0.category == .models }?.bytes, 47)
            XCTAssertTrue([ollama, studio].allSatisfy { app in
                StorageReview.items(for: app).contains { $0.location.role == .localModels && $0.group == .keep }
            })
            XCTAssertFalse(report.apps.contains { app in StorageReview.items(for: app).contains { $0.group == .candidate } })
        }
    }

    func testTraeAndZedSeparateProtectedHistoryFromReadOnlyCachesAndLeftovers() throws {
        try withHome { home in
            let applications = home.appendingPathComponent("Applications")
            try makeBundle("Trae", identifier: "com.trae.app", version: "1.3.0", under: applications)
            try makeBundle("Zed", identifier: "dev.zed.Zed", version: "0.178.5", under: applications)

            let traeProfile = "Library/Application Support/Trae"
            try write(11, to: traeProfile + "/GPUCache/index", under: home)
            try write(13, to: traeProfile + "/Code Cache/js/index", under: home)
            try write(17, to: traeProfile + "/Cache/Cache_Data/entry", under: home)
            try write(19, to: traeProfile + "/logs/main.log", under: home)
            try write(23, to: traeProfile + "/User/History/file/rev", under: home)
            try write(29, to: traeProfile + "/User/workspaceStorage/ws/state.vscdb", under: home)
            try write(31, to: ".trae/extensions/ext/package.json", under: home)

            let zedProfile = "Library/Application Support/Zed"
            try write(37, to: zedProfile + "/conversations/chat.json", under: home)
            try write(41, to: zedProfile + "/threads/thread.db", under: home)
            try write(43, to: zedProfile + "/copilot/agent", under: home)
            try write(47, to: zedProfile + "/extensions/installed/ext", under: home)
            try write(53, to: "Library/Caches/Zed/index", under: home)
            try write(59, to: "Library/Logs/Zed/Zed.log", under: home)

            let installedReport = StorageScanner().scan(discover(under: home))
            let trae = try XCTUnwrap(installedReport.apps.first { $0.id == "trae" })
            let zed = try XCTUnwrap(installedReport.apps.first { $0.id == "zed" })
            XCTAssertEqual(trae.desktopInstallation, .installed)
            XCTAssertEqual(zed.desktopInstallation, .installed)
            XCTAssertEqual(trae.bytes, 11 + 13 + 17 + 19 + 23 + 29 + 31)
            XCTAssertEqual(zed.bytes, 37 + 41 + 43 + 47 + 53 + 59)
            XCTAssertEqual(trae.categories.first { $0.category == .sessions }?.bytes, 23)
            XCTAssertEqual(zed.categories.first { $0.category == .sessions }?.bytes, 37 + 41)
            XCTAssertEqual(zed.categories.first { $0.category == .environment }?.bytes, 43)
            XCTAssertTrue(LiveCleanup.availableTargets(for: trae).isEmpty)
            XCTAssertTrue(LiveCleanup.availableTargets(for: zed).isEmpty)

            try FileManager.default.removeItem(at: applications.appendingPathComponent("Trae.app"))
            try FileManager.default.removeItem(at: applications.appendingPathComponent("Zed.app"))
            let leftoverReport = StorageScanner().scan(discover(under: home))
            let traeLeftover = try XCTUnwrap(leftoverReport.apps.first { $0.id == "trae" })
            let zedLeftover = try XCTUnwrap(leftoverReport.apps.first { $0.id == "zed" })
            XCTAssertEqual(traeLeftover.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertEqual(zedLeftover.desktopInstallation, .bundleNotFoundInApplications)
            XCTAssertEqual(traeLeftover.desktopLeftoverLocations.map(\.bytes), [11, 13])
            XCTAssertEqual(zedLeftover.desktopLeftoverLocations.map(\.bytes), [53, 59])
        }
    }

    func testContinueClineAndRooCodeStayScopedWithoutClaimingGenericVSCodeState() throws {
        try withHome { home in
            try write(61, to: "Library/Application Support/Code/User/workspaceStorage/state.vscdb", under: home)
            try write(67, to: "Library/Application Support/Code/User/globalStorage/other.publisher/state.db", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(11, to: ".continue/sessions/session-1.json", under: home)
            try write(13, to: ".continue/index/lancedb.sqlite", under: home)
            try write(17, to: ".continue/logs/core.log", under: home)
            try write(19, to: ".continue/config.yaml", under: home)

            let clineExt = "Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"
            try write(23, to: clineExt + "/tasks/t1/api_conversation_history.json", under: home)
            try write(29, to: clineExt + "/checkpoints/cp1/snapshot", under: home)
            try write(31, to: clineExt + "/cache/models.json", under: home)
            try write(37, to: ".cline/data/tasks/t2/history.json", under: home)

            let rooExt = "Library/Application Support/Code/User/globalStorage/rooveterinaryinc.roo-cline"
            try write(41, to: rooExt + "/tasks/r1/ui_messages.json", under: home)
            try write(43, to: rooExt + "/cache/providers.json", under: home)
            try write(47, to: rooExt + "/settings/mcp_settings.json", under: home)

            let report = StorageScanner().scan(discover(under: home))
            XCTAssertEqual(report.apps.map(\.id), ["continue-dev", "cline", "roo-code"])
            let apps = Dictionary(uniqueKeysWithValues: report.apps.map { ($0.id, $0) })

            let cont = try XCTUnwrap(apps["continue-dev"])
            XCTAssertEqual(cont.bytes, 11 + 13 + 17 + 19)
            XCTAssertEqual(cont.categories.first { $0.category == .sessions }?.bytes, 11)
            XCTAssertEqual(cont.categories.first { $0.category == .cache }?.bytes, 13)

            let cline = try XCTUnwrap(apps["cline"])
            XCTAssertEqual(cline.bytes, 23 + 29 + 31 + 37)
            XCTAssertEqual(cline.categories.first { $0.category == .sessions }?.bytes, 23 + 29 + 37)

            let roo = try XCTUnwrap(apps["roo-code"])
            XCTAssertEqual(roo.bytes, 41 + 43 + 47)
            XCTAssertEqual(roo.categories.first { $0.category == .sessions }?.bytes, 41)
            XCTAssertEqual(roo.categories.first { $0.category == .appData }?.bytes, 47)

            XCTAssertTrue(report.apps.allSatisfy { LiveCleanup.availableTargets(for: $0).isEmpty })
        }
    }

    func testHuggingFaceCacheProtectsModelsAndNeverTouchesTokenFile() throws {
        try withHome { home in
            try write(53, to: ".cache/huggingface/token", under: home)
            try write(59, to: ".cache/huggingface/stored_tokens", under: home)
            XCTAssertTrue(discover(under: home).isEmpty)

            try write(101, to: ".cache/huggingface/hub/models--org--demo/blobs/weights.safetensors", under: home)
            try write(103, to: ".cache/huggingface/datasets/org___data/arrow/part-0", under: home)
            try write(107, to: ".cache/huggingface/xet/chunk-cache/chunk-0", under: home)
            try write(109, to: ".cache/huggingface/assets/default/asset.bin", under: home)

            let app = try XCTUnwrap(StorageScanner().scan(discover(under: home)).apps.only)
            XCTAssertEqual(app.id, "huggingface-cache")
            XCTAssertEqual(app.bytes, 101 + 103 + 107 + 109)
            XCTAssertEqual(app.categories.first { $0.category == .models }?.bytes, 101 + 103)
            XCTAssertEqual(app.categories.first { $0.category == .cache }?.bytes, 107 + 109)
            XCTAssertFalse(app.rootPaths.contains { $0.hasSuffix("/token") || $0.hasSuffix("/huggingface") })
            let items = StorageReview.items(for: app)
            XCTAssertEqual(items.filter { $0.location.category == .models }.map(\.group), [.keep, .keep])
            XCTAssertEqual(items.filter { $0.location.category == .cache }.map(\.group), [.verify, .verify])
            XCTAssertTrue(LiveCleanup.availableTargets(for: app).isEmpty)
        }
    }

    private func withHome(_ body: (URL) throws -> Void) throws {
        let path = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(path) }
        let home = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("AIStorageMap-Discovery-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        try body(home)
    }

    private func discover(under home: URL) -> [ScanTarget] {
        AppDiscovery().discover(home: home, systemApplications: home.appendingPathComponent("System Applications"))
    }

    private func write(_ byteCount: Int, to path: String, under home: URL) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: byteCount).write(to: file)
    }

    private func link(_ name: String, to target: String, under home: URL) throws {
        let link = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent(target))
    }

    private func makeBundle(_ name: String, identifier: String, version: String, under applications: URL) throws {
        let contents = applications.appendingPathComponent(name + ".app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let values = [
            "CFBundleIdentifier": identifier,
            "CFBundleName": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version
        ]
        let info = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
