import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class SessionIndexTests: XCTestCase {
    func testIndexesOnlyKnownSessionsAndUsesFileMetadata() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let rollout = "rollout-2026-12-03T10-11-12-\(Fixture.sessionID).jsonl"
        let codex = try fixture.write(".codex/sessions/2026/12/03/\(rollout)", bytes: 14_000)
        _ = try fixture.write(".codex/archived_sessions/\(rollout)", bytes: 2_000)
        _ = try fixture.write(".codex/archived_sessions/rollout-abcdefghijklmnopqrs-\(Fixture.sessionID).jsonl", bytes: 55)
        _ = try fixture.write(".codex/sessions/2026/13/03/\(rollout)", bytes: 55)
        _ = try fixture.write(".codex/sessions/2026/12/03/debug.jsonl", bytes: 55)
        _ = try fixture.write(".claude/projects/my-project/\(Fixture.sessionID).jsonl", bytes: 6_000)
        _ = try fixture.write(".claude/projects/my-project/nested/\(Fixture.sessionID).jsonl", bytes: 70)
        _ = try fixture.write(".gemini/tmp/alpha/chats/session-2026-12-03T15-30-abcdef12.jsonl", bytes: 8_000)
        _ = try fixture.write(".gemini/tmp/alpha/chats/session-2026-12-03T15-30-2-abcdef12.jsonl", bytes: 7_000)
        _ = try fixture.write(".gemini/tmp/alpha/chats/session-1796300000000-abcdef12.jsonl", bytes: 6_000)
        _ = try fixture.write(".gemini/tmp/beta/chats/session-2026-12-01T10-45-1234cdef.json", bytes: 4_000)
        _ = try fixture.write(".gemini/tmp/alpha/checkpoints/session-2026-12-03T15-30-abcdef12.jsonl", bytes: 55)
        _ = try fixture.write(".gemini/tmp/alpha/chats/settings.json", bytes: 55)
        _ = try fixture.write(".gemini/tmp/alpha/chats/session-not-a-timestamp-00000000.json", bytes: 55)

        // File content is deliberately invalid transcript data and inaccessible by ordinary reads.
        let newest = Date(timeIntervalSince1970: 2_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: newest, .posixPermissions: 0], ofItemAtPath: codex.path)
        let report = SessionIndex().scan(home: fixture.home)

        XCTAssertFalse(report.isPartial)
        XCTAssertEqual(report.records.count, 7)
        XCTAssertEqual(report.records.map(\.source).filter { $0 == .codex }.count, 2)
        XCTAssertEqual(report.records.filter(\.isArchived).count, 1)
        XCTAssertEqual(report.records.filter { $0.source == .claudeCode }.first?.projectFolder, "my-project")
        XCTAssertEqual(Set(report.records.filter { $0.source == .geminiCLI }.compactMap(\.projectFolder)), ["alpha", "beta"])
        let first = try XCTUnwrap(report.records.first)
        XCTAssertEqual(first.source, .codex)
        XCTAssertEqual(first.lastModified, newest)
        XCTAssertEqual(first.logicalBytes, 14_000)
        var metadata = stat()
        XCTAssertEqual(lstat(codex.path, &metadata), 0)
        XCTAssertEqual(first.allocatedBytes, metadata.st_blocks * 512)
        XCTAssertEqual(try first.validatedURL(), codex)
    }

    func testDoesNotFollowLinkedRootsOrSessionFilesAndRejectsChangedSelections() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let relative = ".claude/projects/real-project/\(Fixture.sessionID).jsonl"
        let known = try fixture.write(relative, bytes: 3_000)
        let other = try fixture.write("other/\(Fixture.sessionID).jsonl", bytes: 3_000)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent(".claude/projects/linked-project"),
            withDestinationURL: other.deletingLastPathComponent()
        )
        try FileManager.default.createSymbolicLink(
            at: known.deletingLastPathComponent().appendingPathComponent("8d9a07a2-80a2-4b06-8fd1-d386746b9f1a.jsonl"),
            withDestinationURL: other
        )
        let report = SessionIndex().scan(home: fixture.home)
        XCTAssertEqual(report.records.count, 1)
        XCTAssertEqual(report.incompleteSources, [.claudeCode])

        let record = try XCTUnwrap(report.records.first)
        try FileManager.default.removeItem(at: known)
        try FileManager.default.createSymbolicLink(at: known, withDestinationURL: other)
        XCTAssertThrowsError(try record.validatedURL())
    }

    func testCancellationAndResultCapMarkPartial() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try fixture.write(".claude/projects/my-project/\(Fixture.sessionID).jsonl", bytes: 100)
        _ = try fixture.write(".claude/projects/my-project/8d9a07a2-80a2-4b06-8fd1-d386746b9f1a.jsonl", bytes: 200)

        let cancelled = SessionIndex().scan(home: fixture.home, isCancelled: { true })
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertTrue(cancelled.isPartial)
        XCTAssertTrue(cancelled.records.isEmpty)
        let capped = SessionIndex(recordLimit: 1, entryLimit: 200).scan(home: fixture.home)
        XCTAssertTrue(capped.reachedLimit)
        XCTAssertTrue(capped.isPartial)
        XCTAssertEqual(capped.records.count, 1)
    }

    func testNativeReviewUsesStableUUIDOrProviderBrowserWithoutOpeningSessionFiles() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = Fixture.sessionID
        let rollout = "rollout-2026-12-03T10-11-12-\(id).jsonl"
        let otherID = "81335335-3089-4d65-9bcd-3197e7b6f06e"
        let codex = try fixture.write(".codex/sessions/2026/12/03/\(rollout)", bytes: 1)
        let archived = try fixture.write(".codex/archived_sessions/rollout-2026-12-03T10-11-12-\(otherID).jsonl", bytes: 1)
        let claude = try fixture.write(".claude/projects/sample/\(id).jsonl", bytes: 1)
        let gemini = try fixture.write(".gemini/tmp/sample/chats/session-2026-12-03T15-30-abcdef12.jsonl", bytes: 1)
        for url in [codex, archived, claude, gemini] {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        }

        let records = SessionIndex().scan(home: fixture.home).records
        let codexRecord = try XCTUnwrap(records.first { $0.source == .codex && !$0.isArchived })
        let archivedRecord = try XCTUnwrap(records.first { $0.source == .codex && $0.isArchived })
        let claudeRecord = try XCTUnwrap(records.first { $0.source == .claudeCode })
        let geminiRecord = try XCTUnwrap(records.first { $0.source == .geminiCLI })
        XCTAssertEqual(codexRecord.displaySessionID, id)
        XCTAssertEqual(archivedRecord.displaySessionID, otherID)
        XCTAssertEqual(codexRecord.shortID, archivedRecord.shortID)
        XCTAssertTrue(records.allSatisfy { $0.codexIDConflict == nil })
        XCTAssertEqual(geminiRecord.displaySessionID, "abcdef12")
        XCTAssertEqual(try codexRecord.validatedReview(), .terminal(command: "codex resume \(id)"))
        XCTAssertEqual(try archivedRecord.validatedReview(), .codexArchive)
        XCTAssertEqual(try claudeRecord.validatedReview(), .terminal(command: "claude --resume \(id)"))
        XCTAssertEqual(try geminiRecord.validatedReview(), .geminiBrowser)

        try FileManager.default.removeItem(at: codex)
        XCTAssertThrowsError(try codexRecord.validatedReview())
    }

    func testDuplicateCodexUUIDKeepsEachExactFileAvailableForFinderAndCopy() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = Fixture.sessionID
        let activePath = ".codex/sessions/2026/12/03/rollout-2026-12-03T10-11-12-\(id).jsonl"
        let otherActivePath = ".codex/sessions/2026/12/02/rollout-2026-12-02T11-00-00-\(id.uppercased()).jsonl"
        let archivedPath = ".codex/archived_sessions/rollout-2026-12-03T10-11-12-\(id).jsonl"
        let active = try fixture.write(activePath, bytes: 32)
        let otherActive = try fixture.write(otherActivePath, bytes: 64)
        let archived = try fixture.write(archivedPath, bytes: 96)
        let claude = try fixture.write(".claude/projects/sample/\(id).jsonl", bytes: 128)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent(".codex/archived_sessions/rollout-2026-12-03T10-11-15-\(id).jsonl"),
            withDestinationURL: active
        )

        let report = SessionIndex().scan(home: fixture.home)
        XCTAssertEqual(report.incompleteSources, [.codex])
        let candidates = report.records.filter { $0.source == .codex }
        XCTAssertEqual(Set(candidates.map(\.id)), [activePath, otherActivePath, archivedPath])
        XCTAssertEqual(Set(candidates.map(\.displaySessionID)), [id])
        let expectedConflict = CodexSessionIDConflict(activeCandidates: 2, archivedCandidates: 1)
        let selectedURLs = try Set(candidates.map { try $0.validatedURL() })
        XCTAssertEqual(selectedURLs, [active, otherActive, archived])
        for candidate in candidates {
            XCTAssertEqual(candidate.codexIDConflict, expectedConflict)
            XCTAssertThrowsError(try candidate.validatedReview()) { error in
                XCTAssertEqual(error as? SessionIndexError, .ambiguousCodexID)
            }
        }

        let selection = try XCTUnwrap(candidates.first { $0.id == archivedPath })
        let destination = fixture.home.appendingPathComponent("External")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let archive = ExternalArchive(isExternal: { $0 == destination }, usesDifferentVolume: { _, _ in true })
        let copy = try await archive.create(from: selection.validatedURL(), in: destination)
        XCTAssertEqual(try Data(contentsOf: copy.url.appendingPathComponent("payload")), Data(repeating: 0xAA, count: 96))
        XCTAssertEqual(try Data(contentsOf: active).count, 32)
        XCTAssertEqual(try Data(contentsOf: otherActive).count, 64)
        XCTAssertEqual(try Data(contentsOf: archived).count, 96)

        let otherSource = try XCTUnwrap(report.records.first { $0.source == .claudeCode })
        XCTAssertNil(otherSource.codexIDConflict)
        XCTAssertEqual(try otherSource.validatedURL(), claude)
        XCTAssertEqual(try otherSource.validatedReview(), .terminal(command: "claude --resume \(id)"))
    }

    func testDuplicateCodexUUIDWithinSameStatusStillRejectsUUIDOnlyReview() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let id = Fixture.sessionID
        _ = try fixture.write(".codex/archived_sessions/rollout-2026-12-01T10-11-12-\(id).jsonl", bytes: 12)
        _ = try fixture.write(".codex/archived_sessions/rollout-2026-12-02T10-11-12-\(id).jsonl", bytes: 16)
        let report = SessionIndex().scan(home: fixture.home, sources: [.codex])
        XCTAssertFalse(report.isPartial)
        XCTAssertEqual(report.records.count, 2)
        for record in report.records {
            XCTAssertEqual(record.codexIDConflict, CodexSessionIDConflict(activeCandidates: 0, archivedCandidates: 2))
            XCTAssertThrowsError(try record.validatedReview()) { error in
                XCTAssertEqual(error as? SessionIndexError, .ambiguousCodexID)
            }
        }
    }

    func testFindsProviderCLIByExecutableMetadataWithoutRunningIt() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let executable = try fixture.write("custom/bin/gemini", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let bin = executable.deletingLastPathComponent().path
        XCTAssertTrue(SessionIndexSource.geminiCLI.hasLocalCLI(home: fixture.home, shellPath: bin))
    }

    func testGeminiIndexesOnlyVendorShapedSubagentFilesAndPreservesParentID() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let parent = Fixture.sessionID
        let child = "8d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let chats = ".gemini/tmp/my-project/chats/"
        let file = try fixture.write(chats + "\(parent)/\(child).jsonl", bytes: 8_200)
        XCTAssertEqual(chmod(file.path, 0), 0)
        _ = try fixture.write(chats + "\(parent)/settings.jsonl", bytes: 111)
        _ = try fixture.write(chats + "not-a-session/\(child).jsonl", bytes: 111)
        _ = try fixture.write(chats + "\(parent)/nested/\(child).jsonl", bytes: 111)
        let alias = fixture.home.appendingPathComponent(chats + "3ba70f56-24af-4ea2-b1bc-c6f4fdf054e9")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file.deletingLastPathComponent())

        let report = SessionIndex().scan(home: fixture.home, sources: [.geminiCLI])
        let record = try XCTUnwrap(report.records.first)
        XCTAssertEqual(report.records.count, 1)
        XCTAssertEqual(report.incompleteSources, [.geminiCLI])
        XCTAssertEqual(record.projectFolder, "my-project")
        XCTAssertEqual(record.parentSessionID, UUID(uuidString: parent))
        XCTAssertEqual(record.displaySessionID, child)
        XCTAssertEqual(record.logicalBytes, 8_200)
        XCTAssertEqual(try record.validatedURL(), file)
        XCTAssertEqual(try record.validatedReview(), .geminiBrowser)
    }

    func testGeminiGroupBindsFullParentIDWithinSelectedRuntimeAndProject() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let otherMain = "24335335-6189-4d65-9bcd-3197e7b6f06e"
        let earlyChild = "1d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let lateChild = "8d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let chats = ".cache/.gemini/tmp/same-project/chats/"
        let main = try fixture.gemini(chats + "session-2026-12-03T12-46-24335335.jsonl", id: mainID)
        let late = try fixture.gemini(chats + "\(mainID)/\(lateChild).jsonl", id: lateChild, kind: "subagent")
        let early = try fixture.gemini(chats + "\(mainID)/\(earlyChild).jsonl", id: earlyChild, kind: "subagent")
        _ = try fixture.gemini(chats + "session-2026-12-03T12-46-1-24335335.jsonl", id: otherMain, kind: "main")
        _ = try fixture.gemini(chats + "\(otherMain)/\(earlyChild).jsonl", id: earlyChild, kind: "subagent")
        _ = try fixture.gemini(".gemini/tmp/same-project/chats/\(mainID)/\(earlyChild).jsonl", id: earlyChild, kind: "subagent")
        _ = try fixture.gemini(".cache/.gemini/tmp/adjacent/chats/\(mainID)/\(lateChild).jsonl", id: lateChild, kind: "subagent")
        _ = try fixture.write(".cache/.gemini/tmp/same-project/logs/session-\(mainID).jsonl", bytes: 30)
        _ = try fixture.write(".cache/.gemini/tmp/same-project/tool-outputs/session-\(mainID)/result.txt", bytes: 30)
        _ = try fixture.write(".cache/.gemini/tmp/same-project/\(mainID)/plans/plan.md", bytes: 30)
        let legacy = try fixture.write(chats + "session-2026-12-03T12-46-abcd1234.json", bytes: 27)
        let record = try fixture.geminiRecord(at: main)
        XCTAssertTrue(record.canPrepareGeminiArchiveGroup)
        XCTAssertFalse(try fixture.geminiRecord(at: early).canPrepareGeminiArchiveGroup)
        XCTAssertFalse(try fixture.geminiRecord(at: legacy).canPrepareGeminiArchiveGroup)
        let baseline = try [main, early, late].map { try Data(contentsOf: $0) }

        let group = try record.prepareGeminiArchiveGroup()
        XCTAssertEqual(group.parentID, UUID(uuidString: mainID))
        XCTAssertEqual(group.fileURLs, [main, early, late])
        XCTAssertEqual(group.estimatedBytes, Int64(baseline.reduce(0) { $0 + $1.count }))
        let verified = try group.validatedSources()
        let inspected = try XCTUnwrap(verified.first)
        var file = stat()
        XCTAssertEqual(lstat(main.path, &file), 0)
        XCTAssertTrue(inspected.matches(device: file.st_dev, inode: file.st_ino, size: file.st_size,
                                        modification: file.st_mtimespec, statusChange: file.st_ctimespec))
        XCTAssertFalse(inspected.matches(device: file.st_dev, inode: file.st_ino + 1, size: file.st_size,
                                         modification: file.st_mtimespec, statusChange: file.st_ctimespec))
        XCTAssertEqual(verified.map(\.url), group.fileURLs)
        XCTAssertEqual(try group.fileURLs.map { try Data(contentsOf: $0) }, baseline)
    }

    func testGeminiGroupRejectsDuplicateMainAndSamePrefixLegacyAmbiguity() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let childID = "8d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let chats = ".gemini/tmp/project/chats/"
        let main = try fixture.gemini(chats + "session-1796300000000-24335335.jsonl", id: mainID, kind: "main")
        _ = try fixture.gemini(chats + "\(mainID)/\(childID).jsonl", id: childID, kind: "subagent")
        let record = try fixture.geminiRecord(at: main)
        let duplicate = try fixture.gemini(chats + "session-2026-12-04T15-30-24335335.jsonl", id: mainID, kind: "main")
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup())
        try FileManager.default.removeItem(at: duplicate)
        let legacy = try fixture.write(chats + "session-1796300000000-24335335.json", bytes: 64)
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup())
        XCTAssertEqual(try fixture.geminiRecord(at: legacy).validatedURL(), legacy)
    }

    func testGeminiGroupRechecksMembershipAndFileIdentityAtConfirmation() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let childID = "8d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let newID = "1d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let chats = ".gemini/tmp/project/chats/"
        let main = try fixture.gemini(chats + "session-2026-12-03T15-30-24335335.jsonl", id: mainID, kind: "main")
        let child = try fixture.gemini(chats + "\(mainID)/\(childID).jsonl", id: childID, kind: "subagent")
        let group = try fixture.geminiRecord(at: main).prepareGeminiArchiveGroup()
        let added = try fixture.gemini(chats + "\(mainID)/\(newID).jsonl", id: newID, kind: "subagent")
        XCTAssertThrowsError(try group.validatedSources())
        try FileManager.default.removeItem(at: added)
        XCTAssertEqual(try group.validatedSources().map(\.url), [main, child])
        let kept = fixture.home.appendingPathComponent("original-child.jsonl")
        try FileManager.default.moveItem(at: child, to: kept)
        try FileManager.default.copyItem(at: kept, to: child)
        XCTAssertEqual(try Data(contentsOf: child), try Data(contentsOf: kept))
        XCTAssertThrowsError(try group.validatedSources())
    }

    func testGeminiGroupRejectsForeignOrMalformedChildAndLinks() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let childID = "8d9a07a2-80a2-4b06-8fd1-d386746b9f1a"
        let chats = ".gemini/tmp/project/chats/"
        let main = try fixture.gemini(chats + "session-2026-12-03T15-30-24335335.jsonl", id: mainID, kind: "main")
        let childPath = chats + "\(mainID)/\(childID).jsonl"
        let record = try fixture.geminiRecord(at: main)
        let foreign = try fixture.gemini(childPath, id: childID, kind: "subagent", hash: String(repeating: "b", count: 64))
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup())
        let wrongID = try fixture.gemini(childPath, id: mainID, kind: "subagent")
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup())
        try FileManager.default.removeItem(at: wrongID)
        try FileManager.default.createSymbolicLink(at: foreign, withDestinationURL: main)
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup())
        XCTAssertEqual(try record.validatedURL(), main)
        try FileManager.default.removeItem(at: foreign)
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup()) {
            XCTAssertEqual($0 as? SessionIndexError, .geminiArchiveNoSubagents)
        }
    }

    func testGeminiGroupBoundsHeaderAndMembership() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let chats = ".gemini/tmp/project/chats/"
        let primaryPath = chats + "session-2026-12-03T15-30-24335335.jsonl"
        let overlong = try fixture.write(primaryPath, bytes: 33 * 1024)
        XCTAssertThrowsError(try fixture.geminiRecord(at: overlong).prepareGeminiArchiveGroup())
        let main = try fixture.gemini(primaryPath, id: mainID, kind: "main")
        for number in 1...31 {
            let child = "8d9a07a2-80a2-4b06-8fd1-" + String(format: "%012d", number)
            _ = try fixture.gemini(chats + "\(mainID)/\(child).jsonl", id: child, kind: "subagent")
        }
        let record = try fixture.geminiRecord(at: main)
        XCTAssertEqual(try record.prepareGeminiArchiveGroup().fileURLs.count, 32)
        let extra = "8d9a07a2-80a2-4b06-8fd1-000000000032"
        _ = try fixture.gemini(chats + "\(mainID)/\(extra).jsonl", id: extra, kind: "subagent")
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup()) {
            XCTAssertEqual($0 as? SessionIndexError, .geminiArchiveTooLarge)
        }
    }

    func testGeminiGroupRejectsDuplicateMetadataKeysAndHonorsCancellation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let mainID = Fixture.sessionID
        let chats = ".gemini/tmp/project/chats/"
        let path = chats + "session-2026-12-03T15-30-24335335.jsonl"
        let main = try fixture.gemini(path, id: mainID, kind: "main")
        var text = try String(contentsOf: main, encoding: .utf8)
        let first = try XCTUnwrap(text.firstIndex(of: "{"))
        text.insert(contentsOf: "\"sessionId\":\"\(mainID)\",", at: text.index(after: first))
        _ = try fixture.write(path, data: Data(text.utf8))
        let record = try fixture.geminiRecord(at: main)
        XCTAssertThrowsError(try record.prepareGeminiArchiveGroup()) {
            XCTAssertEqual($0 as? SessionIndexError, .changed)
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try record.prepareGeminiArchiveGroup()
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled archive preparation completed")
        } catch is CancellationError {}
    }

    func testClaudeIndexesDirectAndWorkflowSubagentsWithoutReadingTranscripts() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let parentID = Fixture.sessionID
        let project = ".claude/projects/team-a's project/"
        let subagents = project + "\(parentID)/subagents/"
        let parent = try fixture.write(project + "\(parentID).jsonl", bytes: 200)
        let direct = try fixture.write(subagents + "agent-a9f40dba6e.jsonl", bytes: 8_200)
        let workflow = try fixture.write(subagents + "workflows/run-01/agent-ef510bc6.jsonl", bytes: 12_300)
        let elsewhere = try fixture.write(".claude/projects/other/\(parentID)/subagents/agent-c0111.jsonl", bytes: 1_400)
        for file in [parent, direct, workflow, elsewhere] {
            XCTAssertEqual(chmod(file.path, 0), 0)
        }
        _ = try fixture.write(subagents + "agent-a9f40dba6e.meta.json", bytes: 100)
        _ = try fixture.write(subagents + "workflows/run-01/settings.jsonl", bytes: 100)
        _ = try fixture.write(subagents + "unrelated/run-01/agent-content.jsonl", bytes: 100)
        _ = try fixture.write(project + "\(parentID)/tool-results/agent-content.jsonl", bytes: 100)
        let alias = fixture.home.appendingPathComponent(subagents + "workflows/run-link")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: workflow.deletingLastPathComponent())

        let report = SessionIndex().scan(home: fixture.home, sources: [.claudeCode])
        XCTAssertEqual(report.records.count, 4)
        XCTAssertEqual(report.incompleteSources, [.claudeCode])
        let children = report.records.filter { $0.projectFolder == "team-a's project" && $0.parentSessionID != nil }
        XCTAssertEqual(Set(children.map(\.displaySessionID)), ["a9f40dba6e", "ef510bc6"])
        XCTAssertEqual(Set(children.map(\.logicalBytes)), [8_200, 12_300])
        XCTAssertEqual(Set(try children.map { try $0.validatedURL() }), [direct, workflow])
        let target = "claude --resume '\(fixture.home.path)/.claude/projects/team-a'\\''s project/\(parentID).jsonl'"
        for child in children {
            XCTAssertEqual(child.parentSessionID, UUID(uuidString: parentID))
            XCTAssertEqual(try child.validatedReview(), .terminal(command: target))
        }
        let orphan = try XCTUnwrap(report.records.first { $0.projectFolder == "other" })
        XCTAssertEqual(try orphan.validatedURL(), elsewhere)
        XCTAssertThrowsError(try orphan.validatedReview()) { error in
            XCTAssertEqual(error as? SessionIndexError, .parentUnavailable)
        }
        let renamed = parent.deletingLastPathComponent().appendingPathComponent("previous-session.jsonl")
        try FileManager.default.moveItem(at: parent, to: renamed)
        _ = try fixture.write(project + "\(parentID).jsonl", bytes: 200)
        for child in children {
            XCTAssertThrowsError(try child.validatedReview()) { error in
                XCTAssertEqual(error as? SessionIndexError, .parentUnavailable)
            }
        }
    }

    private struct Fixture {
        static let sessionID = "24335335-3089-4d65-9bcd-3197e7b6f06e"
        let home: URL

        init() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("SessionIndexTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            home = root.resolvingSymlinksInPath()
        }

        func write(_ relative: String, bytes: Int) throws -> URL {
            try write(relative, data: Data(repeating: 0xAA, count: bytes))
        }

        func write(_ relative: String, data: Data) throws -> URL {
            let destination = home.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination)
            return destination
        }

        func gemini(_ relative: String, id: String, kind: String? = nil, hash: String = String(repeating: "a", count: 64)) throws -> URL {
            var header = ["sessionId": id, "projectHash": hash, "startTime": "2026-12-03T15:30:00.000Z",
                          "lastUpdated": "2026-12-03T15:30:00.000Z", "firstUserMessage": "{\"sessionId\":\"literal text\"}"]
            header["kind"] = kind
            var data = try JSONSerialization.data(withJSONObject: header)
            data.append(Data("\n{\"syntheticLaterRecord\":true}\n".utf8))
            return try write(relative, data: data)
        }

        func geminiRecord(at url: URL) throws -> SessionIndexRecord {
            try XCTUnwrap(SessionIndex().scan(home: home, sources: [.geminiCLI]).records.first {
                $0.id == String(url.path.dropFirst(home.path.count + 1))
            })
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }
}
