import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class LiveCleanupTests: XCTestCase {
    func testReviewPreviewsVerifiedSubsetAndLeavesSkippedCachesUntouched() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        try fixture.createGraphicsCache(at: fixture.antigravityGraphics)
        let unexpected = fixture.graphicsCache.appendingPathComponent("unrecognized-data")
        try Data("keep me".utf8).write(to: unexpected)
        let protected = try (fixture.graphicsFiles + [unexpected] + fixture.protectedFiles).map(CapturedFile.init)
        let cleanup = LiveCleanup(
            home: fixture.home, verifyApplication: { $0 == .claude }, applicationIsRunning: { _ in false }
        )

        let review = try await cleanup.review([.antigravityIDEShaders, .graphicsShaders, .javaScript, .javaScript])
        let plan = try XCTUnwrap(review.plan)
        XCTAssertEqual(plan.items.map(\.id), [.javaScript])
        XCTAssertEqual(review.unavailable.map(\.id), [.graphicsShaders, .antigravityIDEShaders])
        XCTAssertTrue(review.unavailable.allSatisfy { !$0.reason.isEmpty })
        XCTAssertFalse(review.unavailable.contains(where: \.requiresAppQuit))
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
        XCTAssertTrue(fixture.exists(fixture.cache))

        let saved = try await cleanup.confirmBatch(plan)
        XCTAssertEqual(saved.map(\.id), [.javaScript])
        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))
        XCTAssertEqual(try (fixture.graphicsFiles + [unexpected] + fixture.protectedFiles).map(CapturedFile.init), protected)
    }

    func testReviewWithNoVerifiedItemsInvalidatesEarlierPreviewWithoutMutation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let earlier = try await cleanup.previewBatch([.javaScript])
        let empty = try await cleanup.review([.graphicsShaders])

        XCTAssertNil(empty.plan)
        XCTAssertEqual(empty.unavailable.map(\.id), [.graphicsShaders])
        await assertRejected { try await cleanup.confirmBatch(earlier) }
        XCTAssertTrue(fixture.exists(fixture.cache))
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
    }

    func testReviewNamesTheRunningAppAndRetriesTheSameSelectionWithoutMutation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let files = fixture.cacheFiles + fixture.codexShaderFiles(under: fixture.codexShaderCache) + fixture.protectedFiles
        let original = try files.map(CapturedFile.init)
        let vault = fixture.codexShaderHolding.deletingLastPathComponent()
        let codex = RunningApp()
        await codex.setRunning(true)
        let cleanup = LiveCleanup(
            home: fixture.home,
            verifyApplication: { $0 == .claude || $0 == .codex },
            applicationIsRunning: { application in
                guard application == .codex else { return false }
                return await codex.isRunning()
            }
        )
        let selection: [LiveCleanupTarget] = [.codexGraphicsShaders, .javaScript]

        let firstReview = try await cleanup.review(selection)
        let claudeOnly = try XCTUnwrap(firstReview.plan)
        XCTAssertEqual(claudeOnly.items.map(\.id), [.javaScript])
        XCTAssertEqual(firstReview.unavailable.map(\.id), [.codexGraphicsShaders])
        XCTAssertEqual(firstReview.unavailable.first?.requiresAppQuit, true)
        XCTAssertEqual(
            firstReview.unavailable.first?.reason,
            L10n.text("Quit %@ completely, then try again.", LiveCleanupTarget.codexGraphicsShaders.appName)
        )
        XCTAssertFalse(fixture.exists(vault))
        XCTAssertEqual(try files.map(CapturedFile.init), original)

        await codex.setRunning(false)
        let secondReview = try await cleanup.review(selection)
        let both = try XCTUnwrap(secondReview.plan)
        XCTAssertEqual(both.items.map(\.id), [.javaScript, .codexGraphicsShaders])
        XCTAssertEqual(both.items.map(\.path), [fixture.cache.path, fixture.codexShaderCache.path])
        XCTAssertTrue(secondReview.unavailable.isEmpty)
        do {
            _ = try await cleanup.confirmBatch(claudeOnly)
            XCTFail("A successful review must replace the earlier preview.")
        } catch LiveCleanupError.previewExpired {
            // Reject a stale selection before making any changes.
        }
        XCTAssertFalse(fixture.exists(vault))
        XCTAssertEqual(try files.map(CapturedFile.init), original)
    }

    func testBatchPreviewsBothCachesAndSupportsIndependentRecoveryAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let javaScript = try fixture.cacheFiles.map(CapturedFile.init)
        let graphics = try fixture.graphicsFiles.map(CapturedFile.init)
        let protected = try fixture.protectedFiles.map(CapturedFile.init)
        let cleanup = fixture.makeCleanup()

        let plan = try await cleanup.previewBatch([.graphicsShaders, .javaScript, .graphicsShaders])
        XCTAssertEqual(plan.items.map(\.id), [.javaScript, .graphicsShaders])
        XCTAssertEqual(plan.items.map(\.path), [fixture.cache.path, fixture.graphicsCache.path])
        XCTAssertEqual(plan.estimatedBytes, (javaScript + graphics).reduce(0) { $0 + $1.allocatedBytes })
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), javaScript)
        XCTAssertEqual(try fixture.graphicsFiles.map(CapturedFile.init), graphics)
        let firstItem = try XCTUnwrap(plan.items.first)
        await assertRejected { try await cleanup.confirm(firstItem) }

        let saved = try await cleanup.confirmBatch(plan)
        XCTAssertEqual(saved.map(\.id), [.javaScript, .graphicsShaders])
        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertFalse(fixture.exists(fixture.graphicsCache))
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)

        let relaunched = fixture.makeCleanup()
        let recoveries = try await relaunched.recoveryEntries()
        let javascriptRecovery = try XCTUnwrap(recoveries.first { $0.id == .javaScript })
        let graphicsRecovery = try XCTUnwrap(recoveries.first { $0.id == .graphicsShaders })
        try await relaunched.restore(javascriptRecovery)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), javaScript)
        XCTAssertFalse(fixture.exists(fixture.graphicsCache))
        let released = try await relaunched.release(graphicsRecovery)
        XCTAssertEqual(released, graphics.reduce(0) { $0 + $1.allocatedBytes })
        let finished = try await relaunched.recoveryEntries()
        XCTAssertTrue(finished.isEmpty)
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        let history = try await relaunched.history()
        XCTAssertEqual(history.entries.map(\.action), [.release, .restore, .moveToRecovery, .moveToRecovery])
    }

    func testNewCleanupAndReleaseLeavePreviouslyHeldCacheUntouched() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let cleanup = fixture.makeCleanup()
        let originalPlan = try await cleanup.preview(.javaScript)
        let priorRecovery = try await cleanup.confirm(originalPlan)
        let heldFiles = fixture.cacheFiles(under: fixture.recoveryFolder)
        let heldContents = try heldFiles.map(CapturedFile.init)
        try fixture.createCache(payload: 0x5C)
        let rebuilt = try fixture.cacheFiles.map(CapturedFile.init)
        let graphics = try fixture.graphicsFiles.map(CapturedFile.init)

        do {
            _ = try await cleanup.previewBatch([.javaScript, .graphicsShaders])
            XCTFail("A strict preview must reject a selection containing an occupied recovery slot.")
        } catch LiveCleanupError.targetInRecovery {}

        let review = try await cleanup.review([.javaScript, .graphicsShaders])
        let newPlan = try XCTUnwrap(review.plan)
        XCTAssertEqual(newPlan.items.map(\.id), [.graphicsShaders])
        XCTAssertEqual(review.unavailable.map(\.id), [.javaScript])
        XCTAssertEqual(review.unavailable.first?.reason, L10n.text("Restore or release this cache in Recovery first."))
        XCTAssertEqual(try fixture.graphicsFiles.map(CapturedFile.init), graphics)
        XCTAssertEqual(try heldFiles.map(CapturedFile.init), heldContents)

        let newlyStaged = try await cleanup.confirmBatch(newPlan)
        XCTAssertEqual(newlyStaged.map(\.id), [.graphicsShaders])
        for saved in newlyStaged {
            let bytes = try await cleanup.release(saved)
            XCTAssertEqual(bytes, graphics.reduce(0) { $0 + $1.allocatedBytes })
        }
        XCTAssertFalse(fixture.exists(fixture.graphicsCache))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), rebuilt)
        XCTAssertEqual(try heldFiles.map(CapturedFile.init), heldContents)

        let restarted = fixture.makeCleanup()
        let remaining = try await restarted.recoveryEntries()
        XCTAssertEqual(remaining.map(\.id), [priorRecovery.id])
        await assertRejected { try await restarted.restore(priorRecovery) }
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), rebuilt)
        XCTAssertEqual(try heldFiles.map(CapturedFile.init), heldContents)
    }

    func testAutomaticCleanupRefusesAnUnrelatedRecoveryCreatedAfterPreview() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let automatic = fixture.makeCleanup()
        let plan = try await automatic.preview(.graphicsShaders, requiresEmptyRecovery: true)
        let manual = fixture.makeCleanup()
        let manualPlan = try await manual.preview(.javaScript)
        _ = try await manual.confirm(manualPlan)
        let heldFiles = fixture.cacheFiles(under: fixture.recoveryFolder)
        let heldContents = try heldFiles.map(CapturedFile.init)
        let graphics = try fixture.graphicsFiles.map(CapturedFile.init)

        do {
            _ = try await automatic.confirm(plan, requiresEmptyRecovery: true)
            XCTFail("Automatic cleanup must recheck for any occupied recovery slot at confirmation.")
        } catch LiveCleanupError.recoveryExists {}
        do {
            _ = try await automatic.preview(.graphicsShaders, requiresEmptyRecovery: true)
            XCTFail("Automatic cleanup must reject any occupied recovery slot at preview.")
        } catch LiveCleanupError.recoveryExists {}

        let manualGraphics = try await manual.preview(.graphicsShaders)
        XCTAssertEqual(manualGraphics.id, .graphicsShaders)
        XCTAssertEqual(try fixture.graphicsFiles.map(CapturedFile.init), graphics)
        XCTAssertEqual(try heldFiles.map(CapturedFile.init), heldContents)
    }

    func testBatchRejectsChangedSecondCacheBeforeMovingFirst() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let cleanup = fixture.makeCleanup()
        let expected = try fixture.cacheFiles.map(CapturedFile.init)
        let plan = try await cleanup.previewBatch([.javaScript, .graphicsShaders])
        let unrelated = fixture.graphicsCache.appendingPathComponent("keep-me")
        try Data("never move".utf8).write(to: unrelated)

        await assertRejected { try await cleanup.confirmBatch(plan) }

        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("never move".utf8))
    }

    func testBatchKeepsFirstCacheRecoverableIfAuthorizationStopsBeforeSecondMove() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let cleanup = fixture.makeCleanup()
        let graphics = try fixture.graphicsFiles.map(CapturedFile.init)
        let javaScript = try fixture.cacheFiles.map(CapturedFile.init)
        let plan = try await cleanup.previewBatch([.javaScript, .graphicsShaders])
        let gate = LimitedAuthorization(allowedChecks: 2)

        await assertRejected { try await cleanup.confirmBatch(plan, authorization: { gate.check() }) }

        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertEqual(try fixture.graphicsFiles.map(CapturedFile.init), graphics)
        let relaunched = fixture.makeCleanup()
        let recoveries = try await relaunched.recoveryEntries()
        XCTAssertEqual(recoveries.map(\.id), [.javaScript])
        try await relaunched.restore(try XCTUnwrap(recoveries.first))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), javaScript)
    }

    func testCrossApplicationCleanupRequiresEachAppToBeClosedAndKeepsReceiptsDistinct() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache(at: fixture.antigravityGraphics)
        let protected = try fixture.protectedFiles.map(CapturedFile.init)
        let blocked = LiveCleanup(
            home: fixture.home, verifyApplication: { _ in true },
            applicationIsRunning: { $0 == .antigravityIDE }
        )
        let running = try await blocked.previewBatch([.antigravityIDEShaders, .javaScript])
        await assertRejected { try await blocked.confirmBatch(running) }
        XCTAssertTrue(fixture.exists(fixture.cache))
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))

        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.previewBatch([.antigravityIDEShaders, .javaScript])
        XCTAssertEqual(plan.items.map(\.appName), ["Claude", "Antigravity IDE"])
        let saved = try await cleanup.confirmBatch(plan)
        XCTAssertEqual(saved.map(\.path), [fixture.cache.path, fixture.antigravityGraphics.path])
        let ideReceipt = try XCTUnwrap(saved.first { $0.id == .antigravityIDEShaders })
        try await cleanup.restore(ideReceipt)
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))
        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        let history = try await cleanup.history()
        XCTAssertEqual(history.entries.map(\.appName), ["Antigravity IDE", "Antigravity IDE", "Claude"])
    }

    func testScheduledRuleStagesOnlyApprovedCacheAfterItsDueTime() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache(at: fixture.antigravityGraphics, payloadBytes: 300_000)
        try fixture.createGraphicsCache()
        let claude = try fixture.cacheFiles.map(CapturedFile.init) + fixture.graphicsFiles.map(CapturedFile.init)
        let rule = try XCTUnwrap(LiveCleanup.automaticRules.first { $0.target == .antigravityIDEShaders })
        let runner = AutoCleanupExecutor(cleanup: fixture.makeCleanup())
        let calendar = Calendar(identifier: .iso8601)
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 12)))
        let policy = AutoCleanupPolicy(
            approving: rule.id, schedule: AutoCleanupSchedule(hour: 12, minute: 0, minimumMegabytes: 1),
            at: noon.addingTimeInterval(-3_600)
        )
        let tooEarly = await runner.check(
            policy, at: noon.addingTimeInterval(-1), calendar: calendar, authorized: { true }, reserve: { true }
        )
        XCTAssertNil(tooEarly)
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))

        let outdated = AutoCleanupPolicy(approving: rule.id + "-replaced", schedule: policy.schedule, at: policy.approvedAt)
        let ignored = await runner.check(outdated, at: noon, calendar: calendar, authorized: { true }, reserve: { true })
        XCTAssertNil(ignored)
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))

        let due = await runner.check(policy, at: noon, calendar: calendar, authorized: { true }, reserve: { true })
        let reopened = fixture.makeCleanup()
        let recovered = try await reopened.recoveryEntries()
        let cache = try XCTUnwrap(recovered.first)
        XCTAssertEqual(recovered.map(\.id), [.antigravityIDEShaders])
        XCTAssertEqual(due, .held(cache.estimatedBytes))
        XCTAssertFalse(fixture.exists(fixture.antigravityGraphics))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init) + fixture.graphicsFiles.map(CapturedFile.init), claude)

        try await reopened.restore(cache)
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))
        var checked = policy
        checked.record(AutoCleanupCheck(date: noon, outcome: .held(cache.estimatedBytes)))
        let repeated = await runner.check(
            checked, at: noon.addingTimeInterval(30), calendar: calendar, authorized: { true }, reserve: { true }
        )
        XCTAssertNil(repeated)
        XCTAssertTrue(fixture.exists(fixture.antigravityGraphics))
    }

    func testWasmRequiresPrimaryChunkAndPreservesJavaScript() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let manager = FileManager.default
        let wasm = fixture.cache.deletingLastPathComponent().appendingPathComponent("wasm", isDirectory: true)
        let wasmIndex = wasm.appendingPathComponent("index")
        try manager.removeItem(at: wasmIndex)
        try manager.copyItem(at: fixture.index, to: wasmIndex)
        let cleanup = fixture.makeCleanup()
        await assertRejected { try await cleanup.preview(.webAssembly) }
        let secondary = wasm.appendingPathComponent("0123456789abcdef_1")
        try manager.copyItem(at: fixture.entry, to: secondary)
        await assertRejected { try await cleanup.preview(.webAssembly) }
        try manager.moveItem(at: secondary, to: wasm.appendingPathComponent("0123456789abcdef_0"))

        let js = try fixture.cacheFiles.map(CapturedFile.init)
        let preview = try await cleanup.preview(.webAssembly)
        XCTAssertEqual(preview.path, wasm.path)
        let staged = try await cleanup.confirm(preview)
        XCTAssertEqual(staged.id, .webAssembly)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), js)
        try await cleanup.restore(staged)
        XCTAssertTrue(fixture.exists(wasmIndex))
    }

    func testSelectedGraphicsCacheCanBeRestoredAndReleasedWithoutTouchingJavaScript() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let graphicsPath = fixture.graphicsCache
        let original = try fixture.graphicsFiles.map(CapturedFile.init)
        let javaScript = try fixture.cacheFiles.map(CapturedFile.init)
        let cleanup = fixture.makeCleanup()
        let javaScriptPlan = try await cleanup.preview(.javaScript)
        let graphicsPlan = try await cleanup.preview(.graphicsShaders)
        XCTAssertEqual(graphicsPlan.path, graphicsPath.path)
        XCTAssertEqual(graphicsPlan.estimatedBytes, original.reduce(0) { $0 + $1.allocatedBytes })
        await assertRejected { try await cleanup.confirm(javaScriptPlan) }
        let held = try await cleanup.confirm(graphicsPlan)
        XCTAssertFalse(fixture.exists(graphicsPath))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), javaScript)
        await assertRejected { try await cleanup.preview(.graphicsShaders) }
        let separatePlan = try await cleanup.preview(.javaScript)
        XCTAssertEqual(separatePlan.path, fixture.cache.path)

        let restarted = fixture.makeCleanup()
        let available = try await restarted.recovery()
        let receipt = try XCTUnwrap(available)
        XCTAssertEqual(receipt.path, graphicsPath.path)
        XCTAssertEqual(receipt.estimatedBytes, held.estimatedBytes)
        try await restarted.restore(receipt)
        XCTAssertEqual(try fixture.graphicsFiles.map(CapturedFile.init), original)

        let next = try await restarted.preview(.graphicsShaders)
        let nextReceipt = try await restarted.confirm(next)
        let released = try await restarted.release(nextReceipt)
        XCTAssertEqual(released, graphicsPlan.estimatedBytes)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), javaScript)
        let history = try await restarted.history()
        XCTAssertEqual(history.entries.map(\.cacheName), Array(repeating: graphicsPlan.itemName, count: 4))
    }

    func testGraphicsCacheRejectsUnknownDataAndIncorrectBlockNumber() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createGraphicsCache()
        let cleanup = fixture.makeCleanup()
        let extra = fixture.graphicsCache.appendingPathComponent("f_000001")
        try Data("Unknown disk cache content".utf8).write(to: extra)
        await assertRejected { try await cleanup.preview(.graphicsShaders) }
        try FileManager.default.removeItem(at: extra)
        let data0 = fixture.graphicsCache.appendingPathComponent("data_0")
        let data1 = fixture.graphicsCache.appendingPathComponent("data_1")
        try Data(contentsOf: data0).write(to: data1)
        await assertRejected { try await cleanup.preview(.graphicsShaders) }
        XCTAssertTrue(fixture.exists(data0))
        XCTAssertTrue(fixture.exists(data1))
    }

    func testCodexShaderPreviewIsReadOnlyAndCanRestoreAndReleaseAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let protectedURLs = try fixture.createCodexProtectedFiles()
        let protected = try protectedURLs.map(CapturedFile.init)
        let original = try fixture.codexShaderFiles(under: fixture.codexShaderCache).map(CapturedFile.init)
        let allocated = original.reduce(0) { $0 + $1.allocatedBytes }
        let cleanup = fixture.makeCodexCleanup()

        let plan = try await cleanup.preview(.codexGraphicsShaders)
        XCTAssertEqual(plan.id, .codexGraphicsShaders)
        XCTAssertEqual(plan.path, fixture.codexShaderCache.path)
        XCTAssertEqual(plan.estimatedBytes, allocated)
        XCTAssertFalse(fixture.exists(fixture.codexShaderHolding.deletingLastPathComponent()))
        XCTAssertEqual(try fixture.codexShaderFiles(under: fixture.codexShaderCache).map(CapturedFile.init), original)
        XCTAssertEqual(try protectedURLs.map(CapturedFile.init), protected)

        let held = try await cleanup.confirm(plan)
        XCTAssertEqual(held.estimatedBytes, allocated)
        XCTAssertFalse(fixture.exists(fixture.codexShaderCache))
        XCTAssertTrue(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertEqual(try fixture.codexShaderFiles(under: fixture.codexShaderHolding).map(CapturedFile.init), original)
        XCTAssertEqual(try protectedURLs.map(CapturedFile.init), protected)

        let restarted = fixture.makeCodexCleanup()
        let available = try await restarted.recovery()
        let recovery = try XCTUnwrap(available)
        XCTAssertEqual(recovery.id, .codexGraphicsShaders)
        XCTAssertEqual(recovery.estimatedBytes, allocated)
        try await restarted.restore(recovery)
        XCTAssertFalse(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertEqual(try fixture.codexShaderFiles(under: fixture.codexShaderCache).map(CapturedFile.init), original)

        let nextPlan = try await restarted.preview(.codexGraphicsShaders)
        _ = try await restarted.confirm(nextPlan)
        try fixture.createCodexShaderCache(payload: 0xB3)
        let rebuilt = try fixture.codexShaderFiles(under: fixture.codexShaderCache).map(CapturedFile.init)
        let restartedForRelease = fixture.makeCodexCleanup()
        let ready = try await restartedForRelease.recovery()
        let released = try await restartedForRelease.release(try XCTUnwrap(ready))
        XCTAssertEqual(released, allocated)
        XCTAssertFalse(fixture.exists(fixture.codexShaderHolding))
        XCTAssertFalse(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertEqual(try fixture.codexShaderFiles(under: fixture.codexShaderCache).map(CapturedFile.init), rebuilt)
        XCTAssertEqual(try protectedURLs.map(CapturedFile.init), protected)
    }

    func testClaudeGraphiteCanRestoreAndReleaseWithoutTouchingProtectedData() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let profile = fixture.graphicsCache.deletingLastPathComponent()
        let graphite = profile.appendingPathComponent("GraphiteDawnCache", isDirectory: true)
        let otherDawn = profile.appendingPathComponent("DawnGraphiteCache", isDirectory: true)
        try fixture.createCodexShaderCache(at: graphite)
        try fixture.createCodexShaderCache(at: otherDawn)
        try fixture.createGraphicsCache()
        let cowork = profile.appendingPathComponent("local-agent-mode-sessions/sample.jsonl")
        try FileManager.default.createDirectory(at: cowork.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("protected Cowork fixture".utf8).write(to: cowork, options: .withoutOverwriting)
        let protectedFiles = fixture.protectedFiles + fixture.graphicsFiles + fixture.codexShaderFiles(under: otherDawn) + [cowork]
        let protected = try protectedFiles.map(CapturedFile.init)
        let originals = fixture.codexShaderFiles(under: graphite)
        let before = try originals.map(CapturedFile.init)

        let running = fixture.makeCleanup(isAppRunning: { true })
        let blocked = try await running.review([.claudeGraphiteRendering])
        XCTAssertNil(blocked.plan)
        XCTAssertEqual(blocked.unavailable.map(\.id), [.claudeGraphiteRendering])
        XCTAssertFalse(fixture.exists(fixture.recoveryVault))

        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview(.claudeGraphiteRendering)
        XCTAssertEqual(plan.path, graphite.path)
        XCTAssertEqual(plan.estimatedBytes, before.reduce(0) { $0 + $1.allocatedBytes })
        _ = try await cleanup.confirm(plan)
        XCTAssertFalse(fixture.exists(graphite))

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.issues.isEmpty)
        let saved = try XCTUnwrap(inspection.verified.first)
        XCTAssertEqual(saved.id, .claudeGraphiteRendering)
        try await relaunched.restore(saved)
        XCTAssertEqual(try originals.map(CapturedFile.init), before)

        let releasePlan = try await relaunched.preview(.claudeGraphiteRendering)
        let staged = try await relaunched.confirm(releasePlan)
        let released = try await relaunched.release(staged)
        XCTAssertEqual(released, releasePlan.estimatedBytes)
        XCTAssertFalse(fixture.exists(graphite))
        XCTAssertEqual(try protectedFiles.map(CapturedFile.init), protected)
        XCTAssertFalse(LiveCleanup.automaticRules.contains { $0.target == .claudeGraphiteRendering })
    }

    func testGrokBuildCachesCanBeProcessedIndependentlyOfSessionAndAppState() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let profile = fixture.home.appendingPathComponent("Library/Application Support/Cursor", isDirectory: true)
        let graphics = profile.appendingPathComponent("GPUCache", isDirectory: true)
        let codeParent = profile.appendingPathComponent("Code Cache", isDirectory: true)
        let javaScript = codeParent.appendingPathComponent("js", isDirectory: true)
        try fixture.createCodexShaderCache(at: graphics)
        try FileManager.default.createDirectory(at: codeParent, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture.cache, to: javaScript)
        let protectedPaths = [
            profile.appendingPathComponent("User/globalStorage/state.vscdb"),
            profile.appendingPathComponent("User/workspaceStorage/project/state.vscdb-wal"),
            profile.appendingPathComponent("Code Cache/electron-preload/item"),
            profile.appendingPathComponent("Cache/response"),
            fixture.home.appendingPathComponent(".cursor/projects/project/agent-transcripts/sample.jsonl")
        ]
        for path in protectedPaths {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("synthetic protected state".utf8).write(to: path, options: .withoutOverwriting)
        }
        let protected = try (protectedPaths + fixture.cacheFiles).map(CapturedFile.init)
        let jsFiles = fixture.cacheFiles(under: javaScript)
        let originalJS = try jsFiles.map(CapturedFile.init)
        let cleanup = LiveCleanup(home: fixture.home, verifyApplication: { $0 == .cursor }, applicationIsRunning: { _ in false })
        let selection: [LiveCleanupTarget] = [.cursorJavaScript, .cursorGraphicsShaders]
        let review = try await cleanup.review(selection)
        let plan = try XCTUnwrap(review.plan)
        XCTAssertEqual(plan.items.map(\.id), selection)
        XCTAssertEqual(plan.items.map(\.path), [javaScript.path, graphics.path])
        XCTAssertTrue(review.unavailable.isEmpty)
        XCTAssertFalse(fixture.exists(fixture.recoveryVault))
        _ = try await cleanup.confirmBatch(plan)
        XCTAssertFalse(fixture.exists(graphics))
        XCTAssertFalse(fixture.exists(javaScript))

        let relaunched = LiveCleanup(home: fixture.home, verifyApplication: { $0 == .cursor }, applicationIsRunning: { _ in false })
        let inspection = try await relaunched.recoveryInspection()
        let js = try XCTUnwrap(inspection.verified.first { $0.id == .cursorJavaScript })
        let gpu = try XCTUnwrap(inspection.verified.first { $0.id == .cursorGraphicsShaders })
        try await relaunched.restore(js)
        XCTAssertEqual(try jsFiles.map(CapturedFile.init), originalJS)
        let released = try await relaunched.release(gpu)
        XCTAssertEqual(released, plan.items[1].estimatedBytes)
        XCTAssertEqual(try (protectedPaths + fixture.cacheFiles).map(CapturedFile.init), protected)
        XCTAssertFalse(LiveCleanup.automaticRules.contains { selection.contains($0.target) })
    }

    func testCodexWebGPUCanRestoreAnInternalOnlyCacheWithoutTouchingNeighboringProfiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache(at: fixture.codexWebGPUCache, payloadSize: 4_096)
        let alternateProfile = fixture.home.appendingPathComponent(
            "Library/Application Support/Codex/Profile 1/DawnWebGPUCache", isDirectory: true
        )
        let graphite = fixture.codexWebGPUCache.deletingLastPathComponent().appendingPathComponent("DawnGraphiteCache")
        try fixture.createCodexShaderCache(at: alternateProfile)
        try fixture.createCodexShaderCache(at: graphite)
        let protected = fixture.codexShaderFiles(under: alternateProfile) + fixture.codexShaderFiles(under: graphite)
        let protectedBefore = try protected.map(CapturedFile.init)
        let sources = fixture.codexShaderFiles(under: fixture.codexWebGPUCache, spill: false)
        let before = try sources.map(CapturedFile.init)

        let cleanup = fixture.makeCodexCleanup()
        let review = try await cleanup.review([.codexWebGPU])
        let plan = try XCTUnwrap(review.plan)
        XCTAssertEqual(plan.items.map(\.path), [fixture.codexWebGPUCache.path])
        XCTAssertEqual(plan.estimatedBytes, before.reduce(0) { $0 + $1.allocatedBytes })
        XCTAssertFalse(fixture.exists(fixture.recoveryVault))
        _ = try await cleanup.confirmBatch(plan)
        XCTAssertFalse(fixture.exists(fixture.codexWebGPUCache))

        let relaunched = fixture.makeCodexCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.issues.isEmpty)
        let saved = try XCTUnwrap(inspection.verified.first)
        XCTAssertEqual(saved.id, .codexWebGPU)
        try await relaunched.restore(saved)
        XCTAssertEqual(try sources.map(CapturedFile.init), before)
        XCTAssertEqual(try protected.map(CapturedFile.init), protectedBefore)
    }

    func testCodexWebGPUCanReleaseSpillsWithProtectedDataUnchanged() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let protected = try fixture.createCodexProtectedFiles(includeWebGPUPlaceholder: false)
        let protectedBefore = try protected.map(CapturedFile.init)
        try fixture.createCodexShaderCache(at: fixture.codexWebGPUCache, payloadSize: 58_786)
        let cleanup = fixture.makeCodexCleanup()
        let plan = try await cleanup.preview(.codexWebGPU)
        _ = try await cleanup.confirm(plan)

        let relaunched = fixture.makeCodexCleanup()
        let available = try await relaunched.recoveryEntries()
        let saved = try XCTUnwrap(available.first)
        let released = try await relaunched.release(saved)
        XCTAssertEqual(released, plan.estimatedBytes)
        XCTAssertFalse(fixture.exists(fixture.codexWebGPUCache))
        XCTAssertEqual(try protected.map(CapturedFile.init), protectedBefore)
        XCTAssertFalse(LiveCleanup.automaticRules.contains { $0.target == .codexWebGPU })
    }

    func testCodexWebGPUEmptyCacheIsNotOfferedBeforeOrAfterPreview() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let install = fixture.home.appendingPathComponent("Applications/ChatGPT.app", isDirectory: true)
        try FileManager.default.createDirectory(at: install, withIntermediateDirectories: true)
        try fixture.createCodexShaderCache(at: fixture.codexWebGPUCache, empty: true)
        XCTAssertFalse(LiveCleanup.installedRuleTargets(home: fixture.home).contains(.codexWebGPU))
        let cleanup = fixture.makeCodexCleanup()
        let review = try await cleanup.review([.codexWebGPU])
        XCTAssertNil(review.plan)
        XCTAssertEqual(review.unavailable.map(\.id), [.codexWebGPU])
        XCTAssertEqual(review.unavailable.first?.reason, LiveCleanupError.nothingToClean.errorDescription)
        XCTAssertFalse(fixture.exists(fixture.recoveryVault))

        try FileManager.default.removeItem(at: fixture.codexWebGPUCache)
        try fixture.createCodexShaderCache(at: fixture.codexWebGPUCache, payloadSize: 4_096)
        XCTAssertTrue(LiveCleanup.installedRuleTargets(home: fixture.home).contains(.codexWebGPU))
    }

    func testTruncatedCodexBlockNeverAppearsInCleanupPreview() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let rankings = fixture.codexShaderCache.appendingPathComponent("data_0")
        let shortened = Data(try Data(contentsOf: rankings).prefix(60))
        try shortened.write(to: rankings)
        await assertRejected { try await fixture.makeCodexCleanup().preview(.codexGraphicsShaders) }
        XCTAssertFalse(fixture.exists(fixture.recoveryVault))
        XCTAssertEqual(try Data(contentsOf: rankings), shortened)
    }

    func testCodexGPUAndGraphiteCachesHaveIndependentReceiptsAndRecoveryAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let graphite = fixture.home.appendingPathComponent(
            "Library/Application Support/Codex/GraphiteDawnCache", isDirectory: true
        )
        let neighboringCache = fixture.codexShaderCache.deletingLastPathComponent()
            .appendingPathComponent("DawnGraphiteCache", isDirectory: true)
        let vault = fixture.codexShaderHolding.deletingLastPathComponent()
        let graphiteHolding = vault.appendingPathComponent("codex-graphite-v2", isDirectory: true)
        let graphiteReceipt = graphiteHolding.appendingPathExtension("receipt")
        try fixture.createCodexShaderCache()
        try fixture.createCodexShaderCache(at: graphite, payload: 0xB3, payloadSize: 28_672)
        try fixture.createCodexShaderCache(at: neighboringCache, payload: 0xC5)
        let gpuFiles = fixture.codexShaderFiles(under: fixture.codexShaderCache)
        let graphiteFiles = fixture.codexShaderFiles(under: graphite)
        let protectedFiles = fixture.codexShaderFiles(under: neighboringCache) + (try fixture.createCodexProtectedFiles())
        let gpu = try gpuFiles.map(CapturedFile.init)
        let rendering = try graphiteFiles.map(CapturedFile.init)
        let protected = try protectedFiles.map(CapturedFile.init)
        XCTAssertEqual(Set((gpu + rendering).map(\.inode)).count, gpu.count + rendering.count)
        let gpuAllocation = gpu.reduce(0) { $0 + $1.allocatedBytes }
        let graphiteAllocation = rendering.reduce(0) { $0 + $1.allocatedBytes }
        XCTAssertNotEqual(gpuAllocation, graphiteAllocation)

        let cleanup = fixture.makeCodexCleanup()
        let plan = try await cleanup.previewBatch([.codexGraphiteRendering, .codexGraphicsShaders])
        XCTAssertEqual(plan.items.map(\.id), [.codexGraphicsShaders, .codexGraphiteRendering])
        XCTAssertEqual(plan.items.map(\.path), [fixture.codexShaderCache.path, graphite.path])
        XCTAssertEqual(plan.items.map(\.estimatedBytes), [gpuAllocation, graphiteAllocation])
        XCTAssertFalse(fixture.exists(vault))
        XCTAssertEqual(try gpuFiles.map(CapturedFile.init), gpu)
        XCTAssertEqual(try graphiteFiles.map(CapturedFile.init), rendering)

        let held = try await cleanup.confirmBatch(plan)
        XCTAssertEqual(held.map(\.id), plan.items.map(\.id))
        XCTAssertFalse(fixture.exists(fixture.codexShaderCache))
        XCTAssertFalse(fixture.exists(graphite))
        let persistedGPU = try CapturedFile(fixture.codexShaderReceipt)
        let persistedGraphite = try CapturedFile(graphiteReceipt)
        XCTAssertNotEqual(persistedGPU.inode, persistedGraphite.inode)
        XCTAssertEqual(try fixture.codexShaderFiles(under: fixture.codexShaderHolding).map(CapturedFile.init), gpu)
        XCTAssertEqual(try fixture.codexShaderFiles(under: graphiteHolding).map(CapturedFile.init), rendering)
        XCTAssertEqual(try protectedFiles.map(CapturedFile.init), protected)

        let restarted = fixture.makeCodexCleanup()
        let recoveries = try await restarted.recoveryEntries()
        XCTAssertEqual(recoveries.map(\.id), plan.items.map(\.id))
        XCTAssertEqual(recoveries.map(\.path), plan.items.map(\.path))
        let gpuRecovery = try XCTUnwrap(recoveries.first { $0.id == .codexGraphicsShaders })
        try await restarted.restore(gpuRecovery)
        XCTAssertFalse(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertEqual(try CapturedFile(graphiteReceipt), persistedGraphite)
        XCTAssertEqual(try gpuFiles.map(CapturedFile.init), gpu)
        XCTAssertFalse(fixture.exists(graphite))

        try fixture.createCodexShaderCache(at: graphite, payload: 0xD4, payloadSize: 32_768)
        let rebuilt = try graphiteFiles.map(CapturedFile.init)
        let restartedForRelease = fixture.makeCodexCleanup()
        let remaining = try await restartedForRelease.recoveryEntries()
        let graphiteRecovery = try XCTUnwrap(remaining.first)
        XCTAssertEqual(remaining.map(\.id), [.codexGraphiteRendering])
        await assertRejected { try await restartedForRelease.restore(graphiteRecovery) }
        let released = try await restartedForRelease.release(graphiteRecovery)
        XCTAssertEqual(released, graphiteAllocation)
        let finished = try await restartedForRelease.recoveryEntries()
        XCTAssertTrue(finished.isEmpty)
        XCTAssertFalse(fixture.exists(graphiteReceipt))
        XCTAssertFalse(fixture.exists(graphiteHolding))
        XCTAssertEqual(try gpuFiles.map(CapturedFile.init), gpu)
        XCTAssertEqual(try graphiteFiles.map(CapturedFile.init), rebuilt)
        XCTAssertEqual(try protectedFiles.map(CapturedFile.init), protected)
    }

    func testCodexShaderPreviewRejectsUnreferencedPayloadWrongLengthAndDirtyIndex() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let cleanup = fixture.makeCodexCleanup()
        _ = try await cleanup.preview(.codexGraphicsShaders)

        let raw = fixture.codexShaderCache.appendingPathComponent("f_000010")
        let extra = fixture.codexShaderCache.appendingPathComponent("f_000011")
        let original = try Data(contentsOf: raw)
        try original.write(to: extra)
        await assertRejected { try await cleanup.preview(.codexGraphicsShaders) }
        XCTAssertEqual(try Data(contentsOf: extra), original)
        try FileManager.default.removeItem(at: extra)

        try original.dropLast().write(to: raw)
        await assertRejected { try await cleanup.preview(.codexGraphicsShaders) }
        XCTAssertEqual(try Data(contentsOf: raw), original.dropLast())
        try original.write(to: raw)

        _ = try await cleanup.preview(.codexGraphicsShaders)
        let index = fixture.codexShaderCache.appendingPathComponent("index")
        var dirty = try Data(contentsOf: index)
        dirty[32] = 1 // Chromium IndexHeader.crash
        try dirty.write(to: index)
        await assertRejected { try await cleanup.preview(.codexGraphicsShaders) }
        XCTAssertEqual(try Data(contentsOf: index), dirty)
        XCTAssertEqual(try Data(contentsOf: raw), original)
        XCTAssertFalse(fixture.exists(fixture.codexShaderHolding.deletingLastPathComponent()))
    }

    func testCodexShaderRecoveryRejectsSameLengthPayloadMutationAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let cleanup = fixture.makeCodexCleanup()
        let plan = try await cleanup.preview(.codexGraphicsShaders)
        _ = try await cleanup.confirm(plan)
        let restarted = fixture.makeCodexCleanup()
        let available = try await restarted.recovery()
        let recovery = try XCTUnwrap(available)
        let payload = fixture.codexShaderHolding.appendingPathComponent("f_000010")
        let original = try CapturedFile(payload)
        let handle = try FileHandle(forWritingTo: payload)
        try handle.write(contentsOf: Data([0xB3]))
        try handle.close()
        let mutated = try CapturedFile(payload)
        XCTAssertEqual(mutated.inode, original.inode)
        XCTAssertEqual(mutated.contents.count, original.contents.count)
        XCTAssertNotEqual(mutated.contents, original.contents)

        let restartedAfterMutation = fixture.makeCodexCleanup()
        await assertRejected { try await restartedAfterMutation.recoveryEntries() }
        await assertRejected { try await restarted.restore(recovery) }
        await assertRejected { try await restarted.release(recovery) }
        XCTAssertFalse(fixture.exists(fixture.codexShaderCache))
        XCTAssertTrue(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertEqual(try CapturedFile(payload), mutated)
    }

    func testCodexShaderRecoveryRequiresDurableReceiptAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let cleanup = fixture.makeCodexCleanup()
        let plan = try await cleanup.preview(.codexGraphicsShaders)
        let recovery = try await cleanup.confirm(plan)
        let heldFiles = fixture.codexShaderFiles(under: fixture.codexShaderHolding)
        let held = try heldFiles.map(CapturedFile.init)
        try FileManager.default.removeItem(at: fixture.codexShaderReceipt)

        let restarted = fixture.makeCodexCleanup()
        await assertRejected { try await restarted.recoveryEntries() }
        await assertRejected { try await restarted.restore(recovery) }
        await assertRejected { try await restarted.release(recovery) }
        XCTAssertEqual(try heldFiles.map(CapturedFile.init), held)
        XCTAssertFalse(fixture.exists(fixture.codexShaderCache))
    }

    func testCodexShaderPartialReleaseResumesOnlyPersistedFilesAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let cleanup = fixture.makeCodexCleanup()
        let plan = try await cleanup.preview(.codexGraphicsShaders)
        _ = try await cleanup.confirm(plan)
        let releasing = fixture.codexShaderHolding.deletingLastPathComponent().appendingPathComponent(
            "codex-shaders-v2-releasing", isDirectory: true
        )
        try FileManager.default.moveItem(at: fixture.codexShaderHolding, to: releasing)
        for file in fixture.codexShaderFiles(under: releasing) where file.lastPathComponent != "f_000010" {
            try FileManager.default.removeItem(at: file)
        }
        let payload = releasing.appendingPathComponent("f_000010")
        let remaining = try CapturedFile(payload)
        let unexpected = releasing.appendingPathComponent("f_000011")
        try remaining.contents.write(to: unexpected)

        let restartedWithUnexpectedPayload = fixture.makeCodexCleanup()
        await assertRejected { try await restartedWithUnexpectedPayload.recoveryEntries() }
        XCTAssertEqual(try CapturedFile(payload), remaining)
        XCTAssertEqual(try Data(contentsOf: unexpected), remaining.contents)
        try FileManager.default.removeItem(at: unexpected)

        let restarted = fixture.makeCodexCleanup()
        let pending = try await restarted.recovery()
        let recovery = try XCTUnwrap(pending)
        XCTAssertTrue(recovery.isReleasePending)
        XCTAssertEqual(recovery.estimatedBytes, remaining.allocatedBytes)
        await assertRejected { try await restarted.restore(recovery) }
        let released = try await restarted.release(recovery)
        XCTAssertEqual(released, remaining.allocatedBytes)
        XCTAssertFalse(fixture.exists(releasing))
        XCTAssertFalse(fixture.exists(fixture.codexShaderReceipt))
        XCTAssertFalse(fixture.exists(fixture.codexShaderCache))
    }

    func testLockedCacheFileBlocksConfirmation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let original = try fixture.cacheFiles.map(CapturedFile.init)
        let plan = try await cleanup.preview()
        let selected = try XCTUnwrap(fixture.cacheFiles.first)
        let handle = open(selected.path, O_RDONLY | O_CLOEXEC)
        guard handle >= 0 else { return XCTFail("Could not open the test cache") }
        defer { close(handle) }
        XCTAssertEqual(flock(handle, LOCK_EX | LOCK_NB), 0)

        await assertRejected { try await cleanup.confirm(plan) }
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), original)
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))

        XCTAssertEqual(flock(handle, LOCK_UN), 0)
        let fresh = try await cleanup.preview()
        let moved = try await cleanup.confirm(fresh)
        XCTAssertEqual(moved.estimatedBytes, plan.estimatedBytes)
    }

    func testAuthorizationRevokedDuringJournalCannotMoveCache() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let expected = try fixture.cacheFiles.map(CapturedFile.init)
        let plan = try await cleanup.preview()
        let gate = LimitedAuthorization(allowedChecks: 1)

        await assertRejected { try await cleanup.confirm(plan, authorization: { gate.check() }) }

        XCTAssertEqual(gate.checks, 2)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
        let recovery = try await cleanup.recovery()
        XCTAssertNil(recovery)
    }

    private final class LimitedAuthorization: @unchecked Sendable {
        let lock = NSLock()
        private let allowedChecks: Int
        private var count = 0

        init(allowedChecks: Int) {
            self.allowedChecks = allowedChecks
        }

        var checks: Int { lock.withLock { count } }

        func check() -> Bool {
            lock.withLock {
                count += 1
                return count <= allowedChecks
            }
        }
    }

    func testPreviewDoesNotWriteAndConfirmedMoveCanBeRestoredAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let expected = try fixture.cacheFiles.map(CapturedFile.init)
        let protected = try fixture.protectedFiles.map(CapturedFile.init)
        let initialHistory = try await cleanup.history()
        XCTAssertTrue(initialHistory.entries.isEmpty)
        XCTAssertFalse(initialHistory.mightBeIncomplete)

        let plan = try await cleanup.preview()
        XCTAssertEqual(plan.appName, "Claude")
        XCTAssertEqual(plan.path, fixture.cache.path)
        XCTAssertEqual(plan.estimatedBytes, expected.reduce(0) { $0 + $1.allocatedBytes })
        XCTAssertGreaterThan(plan.estimatedBytes, 0)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
        XCTAssertFalse(fixture.exists(fixture.recoveryReceipt))
        XCTAssertFalse(fixture.exists(fixture.historyFile))

        let staged = try await cleanup.confirm(plan)
        XCTAssertEqual(staged.estimatedBytes, plan.estimatedBytes)
        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertTrue(fixture.exists(fixture.recoveryFolder))
        XCTAssertTrue(fixture.exists(fixture.recoveryReceipt))
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        await assertRejected { try await cleanup.confirm(plan) }

        let relaunched = fixture.makeCleanup()
        let recovered = try await relaunched.recovery()
        let recovery = try XCTUnwrap(recovered)
        XCTAssertEqual(recovery.estimatedBytes, plan.estimatedBytes)
        try await relaunched.restore(recovery)

        let empty = try await relaunched.recovery()
        XCTAssertNil(empty)
        XCTAssertFalse(fixture.exists(fixture.recoveryReceipt))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        await assertRejected { try await cleanup.confirm(plan) }

        let history = try await fixture.makeCleanup().history()
        XCTAssertEqual(history.entries.map(\.action), [.restore, .moveToRecovery])
        XCTAssertEqual(history.entries.map(\.estimatedBytes), [plan.estimatedBytes, plan.estimatedBytes])
        XCTAssertEqual(Set(history.entries.map(\.id)).count, 2)
        let rawHistory = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.historyFile))
        let payload = try XCTUnwrap(rawHistory as? [String: Any])
        let records = try XCTUnwrap(payload["latest"] as? [[String: Any]])
        XCTAssertEqual(Set(payload.keys), ["latest"])
        for record in records {
            XCTAssertEqual(Set(record.keys), ["id", "action", "date", "estimatedBytes"])
        }
    }

    func testJavaScriptRecoveryWithoutReceiptCannotFallBackToLegacyAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        let prior = try await cleanup.confirm(plan)
        let files = fixture.cacheFiles(under: fixture.recoveryFolder)
        let before = try files.map(CapturedFile.init)
        try FileManager.default.removeItem(at: fixture.recoveryReceipt)

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertEqual(inspection.issues.map(\.id), [.javaScript])
        XCTAssertEqual(inspection.issues.map(\.recoveryPath), [fixture.recoveryFolder.path])
        await assertRejected { try await relaunched.recoveryEntries() }
        await assertRejected { try await relaunched.restore(prior) }
        await assertRejected { try await relaunched.release(prior) }
        XCTAssertEqual(try files.map(CapturedFile.init), before)
        XCTAssertFalse(fixture.exists(fixture.cache))
    }

    func testJavaScriptRecoveryRejectsSameShapeReplacementAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        let prior = try await cleanup.confirm(plan)
        let file = fixture.recoveryFolder.appendingPathComponent(fixture.entry.lastPathComponent)
        let original = try CapturedFile(file)
        let preserved = fixture.home.appendingPathComponent("original-test-entry")
        try FileManager.default.moveItem(at: file, to: preserved)
        try FileManager.default.copyItem(at: preserved, to: file)
        let replacement = try CapturedFile(file)
        XCTAssertEqual(replacement.contents, original.contents)
        XCTAssertNotEqual(replacement.inode, original.inode)

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertEqual(inspection.issues.map(\.id), [.javaScript])
        await assertRejected { try await relaunched.restore(prior) }
        await assertRejected { try await relaunched.release(prior) }
        XCTAssertEqual(try CapturedFile(preserved), original)
        XCTAssertEqual(try CapturedFile(file), replacement)
        XCTAssertTrue(fixture.exists(fixture.recoveryReceipt))
        XCTAssertFalse(fixture.exists(fixture.cache))
    }

    func testLegacyUnverifiedCacheRemainsVisibleAndIndependentCleanupStillWorks() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try LiveDirectory.openPath(Fixture.vaultPath, under: fixture.home, createRecovery: true)
        try FileManager.default.moveItem(at: fixture.cache, to: fixture.legacyJavaScriptHolding)
        let legacyFiles = fixture.cacheFiles(under: fixture.legacyJavaScriptHolding)
        let legacyContents = try legacyFiles.map(CapturedFile.init)
        try fixture.createCache(payload: 0xB3)
        let rebuilt = try fixture.cacheFiles.map(CapturedFile.init)
        try fixture.createGraphicsCache()

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertEqual(inspection.issues.map(\.id), [.javaScript])
        XCTAssertEqual(inspection.issues.map(\.recoveryPath), [fixture.legacyJavaScriptHolding.path])
        XCTAssertFalse(try XCTUnwrap(inspection.issues.first?.reason).isEmpty)
        await assertRejected { try await relaunched.recoveryEntries() }
        await assertRejected { try await relaunched.preview(.graphicsShaders, requiresEmptyRecovery: true) }

        let review = try await relaunched.review([.javaScript, .graphicsShaders])
        XCTAssertEqual(review.unavailable.map(\.id), [.javaScript])
        let plan = try XCTUnwrap(review.plan)
        XCTAssertEqual(plan.items.map(\.id), [.graphicsShaders])
        let staged = try await relaunched.confirmBatch(plan)
        XCTAssertEqual(staged.map(\.id), [.graphicsShaders])
        let afterStaging = try await relaunched.recoveryInspection()
        XCTAssertEqual(afterStaging.verified.map(\.id), [.graphicsShaders])
        XCTAssertEqual(afterStaging.issues.map(\.id), [.javaScript])
        _ = try await relaunched.release(XCTUnwrap(staged.first))
        XCTAssertFalse(fixture.exists(fixture.graphicsCache))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), rebuilt)
        XCTAssertEqual(try legacyFiles.map(CapturedFile.init), legacyContents)
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
    }

    func testLegacyIndexedReceiptStillRestoresAfterRelaunch() async throws {
        struct LegacyShaderReceipt: Encodable {
            let root: LiveFileVersion
            let files: [String: LiveFileVersion]
        }

        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.createCodexShaderCache()
        let components = ["Library", "Application Support", "Codex", "Default", "GPUCache"]
        let source = try XCTUnwrap(LiveDirectory.openPath(components, under: fixture.home))
        let originalFiles = fixture.codexShaderFiles(under: fixture.codexShaderCache)
        let before = try originalFiles.map(CapturedFile.init)
        let versions = try originalFiles.map { file in
            let name = file.lastPathComponent
            return (name, try XCTUnwrap(source.entry(name)))
        }
        let receipt = LegacyShaderReceipt(root: try source.version(), files: Dictionary(uniqueKeysWithValues: versions))
        let holding = try XCTUnwrap(LiveDirectory.openPath(Fixture.vaultPath, under: fixture.home, createRecovery: true))
        let legacyReceiptName = fixture.legacyCodexShaderHolding.lastPathComponent + ".receipt"
        try holding.replaceHistoryFile(legacyReceiptName, with: JSONEncoder().encode(receipt))
        try FileManager.default.moveItem(at: fixture.codexShaderCache, to: fixture.legacyCodexShaderHolding)

        let relaunched = fixture.makeCodexCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.issues.isEmpty)
        XCTAssertEqual(inspection.verified.map(\.id), [.codexGraphicsShaders])
        try await relaunched.restore(XCTUnwrap(inspection.verified.first))
        XCTAssertEqual(try originalFiles.map(CapturedFile.init), before)
        XCTAssertFalse(fixture.exists(fixture.legacyCodexShaderHolding))
        XCTAssertFalse(fixture.exists(fixture.recoveryVault.appendingPathComponent(legacyReceiptName)))
    }

    func testDuplicateLegacyAndCurrentSlotsCannotAuthorizeMutation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        let prior = try await cleanup.confirm(plan)
        try fixture.createCache(payload: 0xB3)
        try FileManager.default.moveItem(at: fixture.cache, to: fixture.legacyJavaScriptHolding)
        let files = fixture.cacheFiles(under: fixture.recoveryFolder) + fixture.cacheFiles(under: fixture.legacyJavaScriptHolding)
        let before = try files.map(CapturedFile.init)

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertEqual(inspection.issues.map(\.id), [.javaScript])
        XCTAssertEqual(inspection.issues.map(\.recoveryPath), [fixture.recoveryVault.path])
        await assertRejected { try await relaunched.restore(prior) }
        await assertRejected { try await relaunched.release(prior) }
        XCTAssertEqual(try files.map(CapturedFile.init), before)
        XCTAssertFalse(fixture.exists(fixture.cache))
    }

    func testReceiptWithoutARecoverySlotDoesNotBlockAConfirmedStage() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let firstPlan = try await cleanup.preview()
        _ = try await cleanup.confirm(firstPlan)
        let staleReceipt = try CapturedFile(fixture.recoveryReceipt)
        try FileManager.default.moveItem(at: fixture.recoveryFolder, to: fixture.cache)
        let source = try fixture.cacheFiles.map(CapturedFile.init)

        let relaunched = fixture.makeCleanup()
        let inspection = try await relaunched.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertTrue(inspection.issues.isEmpty)
        let plan = try await relaunched.preview()
        XCTAssertEqual(try CapturedFile(fixture.recoveryReceipt), staleReceipt)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), source)

        let staged = try await relaunched.confirm(plan)
        XCTAssertNotEqual(try CapturedFile(fixture.recoveryReceipt).inode, staleReceipt.inode)
        try await relaunched.restore(staged)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), source)
        XCTAssertFalse(fixture.exists(fixture.recoveryReceipt))
    }

    func testReleaseOnlyRemovesStagedCacheAndLeavesRegeneratedCacheAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let protected = try fixture.protectedFiles.map(CapturedFile.init)
        let plan = try await cleanup.preview()
        let staged = try await cleanup.confirm(plan)
        try fixture.createCache(payload: 0xD3)
        let regenerated = try fixture.cacheFiles.map(CapturedFile.init)

        await assertRejected { try await cleanup.restore(staged) }
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), regenerated)
        let beforeRelease = try await cleanup.recovery()
        let recovery = try XCTUnwrap(beforeRelease)
        let released = try await cleanup.release(recovery)

        XCTAssertEqual(released, plan.estimatedBytes)
        let remaining = try await cleanup.recovery()
        XCTAssertNil(remaining)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), regenerated)
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
        await assertRejected { try await cleanup.release(recovery) }

        let history = try await cleanup.history()
        XCTAssertEqual(history.entries.map(\.action), [.release, .moveToRecovery])
        XCTAssertEqual(history.entries.first?.estimatedBytes, released)
    }

    func testInterruptedHistoryCannotReportFreedBytesOrAuthorizeAnAction() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        _ = try await cleanup.confirm(plan)

        let vault = try XCTUnwrap(LiveDirectory.openPath(Fixture.vaultPath, under: fixture.home))
        try vault.exclusively {
            var ledger = try CleanupHistoryLedger.read(in: vault)
            try ledger.begin(.release, in: vault)
        }

        let relaunched = fixture.makeCleanup()
        let interrupted = try await relaunched.history()
        XCTAssertEqual(interrupted.entries.map(\.action), [.release, .moveToRecovery])
        XCTAssertNil(interrupted.entries.first?.estimatedBytes)
        XCTAssertTrue(fixture.exists(fixture.recoveryFolder))

        let recovered = try await relaunched.recovery()
        try await relaunched.restore(XCTUnwrap(recovered))
        let finished = try await relaunched.history()
        XCTAssertEqual(finished.entries.map(\.action), [.restore, .release, .moveToRecovery])
        XCTAssertEqual(finished.entries[1].id, interrupted.entries.first?.id)
        XCTAssertNil(finished.entries[1].estimatedBytes)
        XCTAssertTrue(fixture.exists(fixture.cache))
    }

    func testSymlinkInHistoryDoesNotChangeOrBlockAuthorizedCleanup() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let target = fixture.protectedFiles[0]
        let original = try CapturedFile(target)
        _ = try LiveDirectory.openPath(Fixture.vaultPath, under: fixture.home, createRecovery: true)
        try FileManager.default.createSymbolicLink(at: fixture.historyFile, withDestinationURL: target)

        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        let receipt = try await cleanup.confirm(plan)
        XCTAssertFalse(fixture.exists(fixture.cache))
        await assertRejected { try await cleanup.history() }

        try await cleanup.restore(receipt)
        XCTAssertTrue(fixture.exists(fixture.cache))
        XCTAssertEqual(try CapturedFile(target), original)
    }

    func testInterruptedReleaseCanResumeAfterRelaunchWithoutRestoringPartialCache() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let protected = try fixture.protectedFiles.map(CapturedFile.init)
        let plan = try await cleanup.preview()
        _ = try await cleanup.confirm(plan)

        let releasing = fixture.recoveryFolder.deletingLastPathComponent().appendingPathComponent(
            "claude-js-v2-releasing", isDirectory: true
        )
        try FileManager.default.moveItem(at: fixture.recoveryFolder, to: releasing)
        try FileManager.default.removeItem(at: releasing.appendingPathComponent("index-dir"))
        try FileManager.default.removeItem(at: releasing.appendingPathComponent("index"))
        let remainingEntry = try CapturedFile(releasing.appendingPathComponent(fixture.entry.lastPathComponent))

        let relaunched = fixture.makeCleanup()
        let pending = try await relaunched.recovery()
        let recovery = try XCTUnwrap(pending)
        XCTAssertTrue(recovery.isReleasePending)
        XCTAssertEqual(recovery.estimatedBytes, remainingEntry.allocatedBytes)
        await assertRejected { try await relaunched.restore(recovery) }
        let released = try await relaunched.release(recovery)

        XCTAssertEqual(released, remainingEntry.allocatedBytes)
        let finished = try await relaunched.recovery()
        XCTAssertNil(finished)
        XCTAssertFalse(fixture.exists(fixture.cache))
        XCTAssertEqual(try fixture.protectedFiles.map(CapturedFile.init), protected)
    }

    func testPartialJavaScriptReleaseRejectsAReplacementIndexDirectory() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        _ = try await cleanup.confirm(plan)
        let releasing = fixture.recoveryVault.appendingPathComponent("claude-js-v2-releasing", isDirectory: true)
        try FileManager.default.moveItem(at: fixture.recoveryFolder, to: releasing)
        let indexDirectory = releasing.appendingPathComponent("index-dir", isDirectory: true)
        try FileManager.default.removeItem(at: indexDirectory.appendingPathComponent("the-real-index"))
        let remainingFiles = ["index", fixture.entry.lastPathComponent].map { releasing.appendingPathComponent($0) }
        let before = try remainingFiles.map(CapturedFile.init)

        let relaunched = fixture.makeCleanup()
        let pending = try await relaunched.recovery()
        let prior = try XCTUnwrap(pending)
        XCTAssertTrue(prior.isReleasePending)
        let originalDirectory = fixture.home.appendingPathComponent("original-test-index-dir", isDirectory: true)
        try FileManager.default.moveItem(at: indexDirectory, to: originalDirectory)
        try FileManager.default.createDirectory(
            at: indexDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )

        let afterReplacement = fixture.makeCleanup()
        let inspection = try await afterReplacement.recoveryInspection()
        XCTAssertTrue(inspection.verified.isEmpty)
        XCTAssertEqual(inspection.issues.map(\.id), [.javaScript])
        await assertRejected { try await afterReplacement.release(prior) }
        XCTAssertEqual(try remainingFiles.map(CapturedFile.init), before)
        XCTAssertTrue(fixture.exists(indexDirectory))

        try FileManager.default.removeItem(at: indexDirectory)
        try FileManager.default.moveItem(at: originalDirectory, to: indexDirectory)
        let ready = try await afterReplacement.recovery()
        let released = try await afterReplacement.release(XCTUnwrap(ready))
        XCTAssertEqual(released, before.reduce(0) { $0 + $1.allocatedBytes })
        XCTAssertFalse(fixture.exists(releasing))
        XCTAssertFalse(fixture.exists(fixture.recoveryReceipt))
    }

    func testUnverifiedInstallAndRunningAppDoNotMoveLiveCache() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let expected = try fixture.cacheFiles.map(CapturedFile.init)
        let running = RunningApp()
        let unverified = fixture.makeCleanup(isVerifiedInstall: { false })
        await assertRejected { try await unverified.preview() }

        let cleanup = fixture.makeCleanup(isAppRunning: { await running.isRunning() })
        let plan = try await cleanup.preview()
        await running.setRunning(true)
        await assertRejected { try await cleanup.confirm(plan) }
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
        let unmodified = try await cleanup.recovery()
        XCTAssertNil(unmodified)

        await running.setRunning(false)
        let retry = try await cleanup.preview()
        let staged = try await cleanup.confirm(retry)
        await running.setRunning(true)
        await assertRejected { try await cleanup.restore(staged) }
        XCTAssertFalse(fixture.exists(fixture.cache))
        let remainsStaged = try await cleanup.recovery()
        XCTAssertNotNil(remainsStaged)

        await running.setRunning(false)
        let restorable = try await cleanup.recovery()
        try await cleanup.restore(XCTUnwrap(restorable))
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
    }

    func testChangedContentsAndReplacedPathsInvalidatePreview() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let plan = try await cleanup.preview()
        let handle = try FileHandle(forWritingTo: fixture.entry)
        try handle.seek(toOffset: 16)
        try handle.write(contentsOf: Data([0xE7]))
        try handle.close()

        await assertRejected { try await cleanup.confirm(plan) }
        XCTAssertTrue(fixture.exists(fixture.entry))

        let replacedPlan = try await cleanup.preview()
        let replacement = fixture.home.appendingPathComponent("unrelated", isDirectory: true)
        try FileManager.default.moveItem(at: fixture.cache, to: replacement)
        try FileManager.default.createSymbolicLink(at: fixture.cache, withDestinationURL: replacement)
        let replacementFiles = fixture.cacheFiles(under: replacement)
        let protectedCache = try replacementFiles.map(CapturedFile.init)

        await assertRejected { try await cleanup.confirm(replacedPlan) }

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: fixture.cache.path),
            replacement.path
        )
        XCTAssertEqual(try replacementFiles.map(CapturedFile.init), protectedCache)
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
    }

    func testUnexpectedFilesHardLinksAndUnrecognizedIndexAreNotEligible() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let unexpected = fixture.cache.appendingPathComponent("not-cache.txt")
        try Data("keep me".utf8).write(to: unexpected)

        await assertRejected { try await cleanup.preview() }
        XCTAssertTrue(fixture.exists(unexpected))
        try FileManager.default.removeItem(at: unexpected)

        let externalLink = fixture.home.appendingPathComponent("external-hard-link")
        try FileManager.default.linkItem(at: fixture.entry, to: externalLink)
        let linkedEntry = try CapturedFile(externalLink)
        await assertRejected { try await cleanup.preview() }
        XCTAssertEqual(try CapturedFile(externalLink), linkedEntry)
        try FileManager.default.removeItem(at: externalLink)

        let invalidIndex = Data(repeating: 0xCE, count: 24)
        try invalidIndex.write(to: fixture.index)
        await assertRejected { try await cleanup.preview() }
        XCTAssertEqual(try Data(contentsOf: fixture.index), invalidIndex)
        XCTAssertFalse(fixture.exists(fixture.recoveryFolder))
    }

    func testReplacingRecoveryParentWithSymlinkDoesNotWriteOutsideVault() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let cleanup = fixture.makeCleanup()
        let expected = try fixture.cacheFiles.map(CapturedFile.init)
        let plan = try await cleanup.preview()
        let vault = fixture.recoveryFolder.deletingLastPathComponent()
        let decoy = fixture.home.appendingPathComponent("unrelated", isDirectory: true)
        try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: vault.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: vault, withDestinationURL: decoy)

        await assertRejected { try await cleanup.confirm(plan) }

        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: decoy.path).isEmpty)
        XCTAssertEqual(try fixture.cacheFiles.map(CapturedFile.init), expected)
    }

    private func assertRejected<T>(
        _ operation: () async throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected cache operation to be rejected.", file: file, line: line)
        } catch {
            return
        }
    }

    private actor RunningApp {
        private var running = false

        func isRunning() -> Bool { running }
        func setRunning(_ running: Bool) { self.running = running }
    }

    private struct CapturedFile: Equatable {
        let contents: Data
        let inode: ino_t
        let allocatedBytes: Int64

        init(_ url: URL) throws {
            var metadata = stat()
            guard lstat(url.path, &metadata) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            contents = try Data(contentsOf: url)
            inode = metadata.st_ino
            allocatedBytes = metadata.st_blocks * 512
        }
    }

    private struct Fixture {
        static let vaultPath = ["Library", "Application Support", "AI Storage Map", "Cleanup Recovery"]
        let home: URL
        let cache: URL
        let index: URL
        let entry: URL
        let recoveryFolder: URL
        let protectedFiles: [URL]

        var recoveryVault: URL { recoveryFolder.deletingLastPathComponent() }
        var recoveryReceipt: URL { recoveryFolder.appendingPathExtension("receipt") }
        var legacyJavaScriptHolding: URL { recoveryVault.appendingPathComponent("claude-js-v1", isDirectory: true) }
        var legacyCodexShaderHolding: URL { recoveryVault.appendingPathComponent("codex-shaders-v1", isDirectory: true) }

        var historyFile: URL {
            recoveryFolder.deletingLastPathComponent().appendingPathComponent(CleanupHistoryLedger.fileName)
        }

        var cacheFiles: [URL] { cacheFiles(under: cache) }

        var graphicsCache: URL {
            cache.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("GPUCache", isDirectory: true)
        }

        var antigravityGraphics: URL {
            home.appendingPathComponent("Library/Application Support/Antigravity IDE/GPUCache", isDirectory: true)
        }

        var codexShaderCache: URL {
            home.appendingPathComponent("Library/Application Support/Codex/Default/GPUCache", isDirectory: true)
        }

        var codexWebGPUCache: URL {
            codexShaderCache.deletingLastPathComponent().appendingPathComponent("DawnWebGPUCache", isDirectory: true)
        }

        var codexShaderHolding: URL {
            recoveryVault.appendingPathComponent("codex-shaders-v2", isDirectory: true)
        }

        var codexShaderReceipt: URL { codexShaderHolding.appendingPathExtension("receipt") }

        var graphicsFiles: [URL] {
            (["index"] + (0..<4).map { "data_\($0)" }).map { graphicsCache.appendingPathComponent($0) }
        }

        func cacheFiles(under directory: URL) -> [URL] {
            ["index", "0123456789abcdef_0", "index-dir/the-real-index"].map {
                directory.appendingPathComponent($0)
            }
        }

        init() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "StorageMap-LiveCleanupTests-\(UUID().uuidString)", isDirectory: true
            )
            try Self.makeDirectory(root)
            home = root.resolvingSymlinksInPath()
            let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
            let app = support.appendingPathComponent("Claude", isDirectory: true)
            let codeCache = app.appendingPathComponent("Code Cache", isDirectory: true)
            cache = codeCache.appendingPathComponent("js", isDirectory: true)
            index = cache.appendingPathComponent("index")
            entry = cache.appendingPathComponent("0123456789abcdef_0")
            recoveryFolder = support.appendingPathComponent("AI Storage Map/Cleanup Recovery/claude-js-v2", isDirectory: true)
            protectedFiles = [
                app.appendingPathComponent("Preferences"),
                codeCache.appendingPathComponent("wasm/index"),
                support.appendingPathComponent("ChatGPT/protected-note.txt"),
            ]
            do {
                try createCache(payload: 0xA7)
                for url in protectedFiles {
                    try Self.makeDirectory(url.deletingLastPathComponent())
                    try Data("protected test content".utf8).write(to: url)
                }
            } catch {
                remove()
                throw error
            }
        }

        func makeCleanup(
            isVerifiedInstall: @escaping @Sendable () -> Bool = { true },
            isAppRunning: @escaping @Sendable () async -> Bool = { false }
        ) -> LiveCleanup {
            LiveCleanup(home: home, isVerifiedInstall: isVerifiedInstall, isAppRunning: isAppRunning)
        }

        func makeCodexCleanup() -> LiveCleanup {
            LiveCleanup(home: home, verifyApplication: { $0 == .codex }, applicationIsRunning: { _ in false })
        }

        func codexShaderFiles(under directory: URL, spill: Bool = true) -> [URL] {
            let blocks = ["index", "data_0", "data_1", "data_2", "data_3"]
            return (spill ? blocks + ["f_000010"] : blocks).map { directory.appendingPathComponent($0) }
        }

        func createCodexShaderCache(
            at location: URL? = nil, payload: UInt8 = 0xA7, payloadSize: Int = 20_480, empty: Bool = false
        ) throws {
            let directory = location ?? codexShaderCache
            try Self.makeDirectory(directory)
            let tableLength = 65_536
            let spill = !empty && payloadSize > 16_384
            let internalBlocks = spill || empty ? 0 : (payloadSize + 4_095) / 4_096
            var indexData = Data(count: 368 + tableLength * 4)
            Self.put(0xC103_CAC3, at: 0, in: &indexData)
            Self.put(0x0003_0000, at: 4, in: &indexData)
            Self.put(UInt32(tableLength), at: 28, in: &indexData)
            if !empty {
                Self.put(1, at: 8, in: &indexData)
                Self.put(spill ? 0x10 : 0, at: 16, in: &indexData)
                Self.put(0xA101_0002, at: 368 + 7 * 4, in: &indexData)
            }
            try Self.writeCacheFile(indexData, at: directory.appendingPathComponent("index"))

            let headerSize = 8192
            for (selector, width) in [36, 256, 1_024, 4_096].enumerated() {
                let blockCount = empty ? (selector == 1 ? 1_024 : 0) : 8
                var blocks = Data(count: headerSize + width * blockCount)
                Self.put(0xC104_CAC3, at: 0, in: &blocks)
                Self.put(0x0002_0000, at: 4, in: &blocks)
                Self.put(UInt32(selector), at: 8, in: &blocks)
                Self.put(UInt32(width), at: 12, in: &blocks)
                Self.put(UInt32(blockCount), at: 20, in: &blocks)
                if !empty, selector == 0 {
                    // Ranking address points to the allocated block at slot one.
                    Self.put(1, at: 16, in: &blocks)
                    Self.put(0b0010, at: 80, in: &blocks)
                }
                if !empty, selector == 1 {
                    Self.put(1, at: 16, in: &blocks)
                    Self.put(0b1100, at: 80, in: &blocks)
                    let entry = headerSize + 2 * width
                    Self.put(7, at: entry, in: &blocks)
                    Self.put(0x9000_0001, at: entry + 8, in: &blocks)
                    Self.put(170, at: entry + 32, in: &blocks)
                    Self.put(UInt32(payloadSize), at: entry + 44, in: &blocks)
                    let address = spill ? 0x8000_0010 : 0xC003_0001 | (UInt32(internalBlocks - 1) << 24)
                    Self.put(address, at: entry + 60, in: &blocks)
                }
                if !empty, !spill, selector == 3 {
                    Self.put(1, at: 16, in: &blocks)
                    let allocation = (UInt32(1) << internalBlocks) - 1
                    Self.put(allocation << 1, at: 80, in: &blocks)
                    let start = headerSize + width
                    blocks.replaceSubrange(start..<(start + payloadSize), with: repeatElement(payload, count: payloadSize))
                }
                try Self.writeCacheFile(blocks, at: directory.appendingPathComponent("data_\(selector)"))
            }
            if spill {
                try Self.writeCacheFile(Data(repeating: payload, count: payloadSize), at: directory.appendingPathComponent("f_000010"))
            }
        }

        func createCodexProtectedFiles(includeWebGPUPlaceholder: Bool = true) throws -> [URL] {
            var paths = [
                "Library/Application Support/Codex/GPUCache/index",
                "Library/Application Support/Codex/Profile 1/GPUCache/index",
                "Library/Application Support/Codex/Default/Code Cache/js/index",
                "Library/Application Support/Codex/Default/Local Storage/protected.txt",
                ".codex/sessions/2026/12/03/protected.jsonl",
            ]
            if includeWebGPUPlaceholder { paths.append("Library/Application Support/Codex/Default/DawnWebGPUCache/index") }
            let files = paths.map { home.appendingPathComponent($0) }
            for file in files {
                try Self.makeDirectory(file.deletingLastPathComponent())
                try Self.writeCacheFile(Data("protected test content".utf8), at: file)
            }
            return files + protectedFiles
        }

        func createCache(payload: UInt8) throws {
            try Self.makeDirectory(cache)
            let chromiumMagic: [UInt8] = [0x30, 0x5C, 0x72, 0xA7, 0x1B, 0x6D, 0xFB, 0xFC]
            let indexData = Data(chromiumMagic + [9] + Array(repeating: 0, count: 15))
            let entryData = Data(chromiumMagic + [5] + Array(repeating: payload, count: 16_384))
            let realIndexDirectory = cache.appendingPathComponent("index-dir", isDirectory: true)
            let realIndexMagic: [UInt8] = [0x6F, 0x79, 0x20, 0x72, 0x65, 0x74, 0x6E, 0x65]
            let realIndexData = Data(Array(repeating: payload, count: 8) + realIndexMagic)
            try Self.writeCacheFile(indexData, at: index)
            try Self.writeCacheFile(entryData, at: entry)
            try Self.makeDirectory(realIndexDirectory)
            try Self.writeCacheFile(realIndexData, at: realIndexDirectory.appendingPathComponent("the-real-index"))
        }

        func createGraphicsCache(at location: URL? = nil, payloadBytes: Int = 4096) throws {
            let directory = location ?? graphicsCache
            try Self.makeDirectory(directory)
            try Self.writeCacheFile(
                Data([0xc3, 0xca, 0x03, 0xc1, 0, 0, 3, 0, 32, 0, 0, 0] + Array(repeating: 0x10, count: payloadBytes)),
                at: directory.appendingPathComponent("index")
            )
            for i in 0..<4 {
                try Self.writeCacheFile(
                    Data([0xc3, 0xca, 0x04, 0xc1, 0, 0, 2, 0, UInt8(i), 0, 0, 0] + Array(repeating: UInt8(i + 1), count: payloadBytes)),
                    at: directory.appendingPathComponent("data_\(i)")
                )
            }
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

        func remove() { try? FileManager.default.removeItem(at: home) }

        private static func makeDirectory(_ url: URL) throws {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        }

        private static func writeCacheFile(_ data: Data, at url: URL) throws {
            try data.write(to: url, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }

        private static func put(_ value: UInt32, at offset: Int, in data: inout Data) {
            var word = value.littleEndian
            Swift.withUnsafeBytes(of: &word) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
    }
}
