import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class ProjectSessionStorageTests: XCTestCase {
    func testUsesOnlyFirstCodexMetadataAndAttributesLiveAndArchivedFiles() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let alternate = fixture.home.appendingPathComponent("project-copy", isDirectory: true)
        let subdirectory = fixture.project.appendingPathComponent("src", isDirectory: true)
        for directory in [alternate, subdirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let live = try fixture.rollout(1, cwd: fixture.project.path, tail: "second line need not be readable JSON")
        let archived = try fixture.rollout(2, cwd: subdirectory.path, archived: true)
        _ = try fixture.rollout(3, cwd: alternate.path)

        let report = fixture.attribution()

        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.matchedFiles, 2)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocated(live) + fixture.allocated(archived))
        XCTAssertFalse(report.cancelled)
        XCTAssertTrue(try String(contentsOf: live, encoding: .utf8).hasSuffix("second line need not be readable JSON"))
    }

    func testGeminiUsesBothRuntimeRegistriesAndNeverNeedsToReadTheChatFiles() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let other = fixture.home.appendingPathComponent("unrelated", isDirectory: true)
        let nested = fixture.project.appendingPathComponent("src", isDirectory: true)
        for directory in [other, nested] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let standard = try fixture.geminiRuntime(projects: [fixture.project.path: "project", other.path: "unrelated"])
        let contained = try fixture.geminiRuntime(projects: [nested.path: "src"], seatbelt: true)
        let first = try fixture.geminiChat(standard, slug: "project", owner: fixture.project.path, legacy: true)
        let second = try fixture.geminiChat(contained, slug: "src", owner: nested.path)
        let child = standard.appendingPathComponent(
            "tmp/project/chats/1234abcd-1234-1234-1234-123456781234/87654321-4321-4321-4321-432187654321.jsonl"
        )
        try FileManager.default.createDirectory(at: child.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xff, count: 4097).write(to: child)
        _ = try fixture.geminiChat(standard, slug: "unrelated", owner: other.path)
        XCTAssertEqual(chmod(first.path, 0), 0)
        XCTAssertEqual(chmod(second.path, 0), 0)
        XCTAssertEqual(chmod(child.path, 0), 0)

        let report = fixture.attribution(source: .geminiCLI)

        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.matchedFiles, 3)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocated(first) + fixture.allocated(second) + fixture.allocated(child))
        XCTAssertFalse(report.cancelled)
        let inventory = SessionIndex().scan(home: fixture.home, sources: [.geminiCLI])
        XCTAssertEqual(inventory.records.count, 4)
        XCTAssertFalse(inventory.isPartial)
    }

    func testGeminiRejectsConflictingOwnersAndLinkedMarkersWhileRetainingValidMatches() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let linkedOwner = fixture.project.appendingPathComponent("linked")
        let duplicateOwner = fixture.project.appendingPathComponent("duplicate")
        let forgedOwner = fixture.project.appendingPathComponent("forged")
        for directory in [linkedOwner, duplicateOwner, forgedOwner] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        let runtime = try fixture.geminiRuntime(projects: [
            fixture.project.path: "project", linkedOwner.path: "linked", duplicateOwner.path: "duplicate",
            forgedOwner.path: "forged", fixture.home.path: "duplicate",
        ])
        let expected = try fixture.geminiChat(runtime, slug: "project", owner: fixture.project.path)
        _ = try fixture.geminiChat(runtime, slug: "duplicate", owner: duplicateOwner.path)
        _ = try fixture.geminiChat(runtime, slug: "forged", owner: fixture.home.path)
        _ = try fixture.geminiChat(runtime, slug: "linked", owner: nil)
        let markerSource = fixture.home.appendingPathComponent("outside-marker")
        try Data(linkedOwner.path.utf8).write(to: markerSource)
        try FileManager.default.createSymbolicLink(
            at: runtime.appendingPathComponent("tmp/linked/.project_root"), withDestinationURL: markerSource
        )

        let report = fixture.attribution(source: .geminiCLI)

        XCTAssertEqual(report.status, .partial)
        XCTAssertEqual(report.matchedFiles, 1)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocated(expected))
    }

    func testGeminiIgnoresUnprovenDirectoriesAndDoesNotDoubleCountAnOnProjectChat() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let runtime = try fixture.geminiRuntime(projects: [fixture.project.path: "project"])
        let chat = try fixture.geminiChat(runtime, slug: "project", owner: fixture.project.path)
        _ = try fixture.geminiChat(runtime, slug: "looks-like-the-same-project", owner: fixture.project.path)

        let outer = fixture.attribution(project: fixture.home, source: .geminiCLI)
        XCTAssertEqual(outer.status, .complete)
        XCTAssertEqual(outer.allocatedBytes, 0)
        XCTAssertEqual(outer.matchedFiles, 0)

        let selected = fixture.attribution(source: .geminiCLI)
        XCTAssertEqual(selected.status, .complete)
        XCTAssertEqual(selected.allocatedBytes, try fixture.allocated(chat))
        XCTAssertEqual(selected.matchedFiles, 1)

        try FileManager.default.removeItem(at: runtime.appendingPathComponent("projects.json"))
        let missingRegistry = fixture.attribution(source: .geminiCLI)
        XCTAssertEqual(missingRegistry.status, .notScanned)
        XCTAssertEqual(missingRegistry.matchedFiles, 0)
    }

    func testLaterMetadataMismatchedIDsAndOversizedHeadersDoNotQualify() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let live = try fixture.rollout(1, cwd: fixture.project.path)
        _ = try fixture.rollout(2, cwd: fixture.project.path, leadingRecord: "{\"type\":\"response_item\"}")
        _ = try fixture.rollout(3, cwd: fixture.project.path, payloadID: Fixture.id(4))
        _ = try fixture.rollout(4, cwd: fixture.project.path + "/../project")
        _ = try fixture.rollout(5, cwd: fixture.project.path, extraMetadata: String(repeating: "x", count: 256 * 1024))

        let report = fixture.attribution()

        XCTAssertEqual(report.status, .partial)
        XCTAssertEqual(report.matchedFiles, 1)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocated(live))
    }

    func testNeverFollowsSessionLinksOrWorkingFolderLinks() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let actual = try fixture.rollout(1, cwd: fixture.project.path)
        let notCodex = fixture.home.appendingPathComponent("other")
        try Data("other app data".utf8).write(to: notCodex)
        try FileManager.default.createSymbolicLink(
            at: fixture.rolloutURL(2), withDestinationURL: notCodex
        )
        let external = fixture.home.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
        let alias = fixture.project.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: external)
        _ = try fixture.rollout(3, cwd: alias.path)
        let hardlink = try fixture.rollout(4, cwd: fixture.project.path)
        try FileManager.default.linkItem(at: hardlink, to: fixture.home.appendingPathComponent("extra-rollout"))
        let otherProvider = fixture.home.appendingPathComponent(".claude")
        try FileManager.default.createSymbolicLink(at: otherProvider, withDestinationURL: notCodex)

        let report = fixture.attribution()

        XCTAssertEqual(report.status, .partial)
        XCTAssertEqual(report.matchedFiles, 1)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocated(actual))
    }

    func testOtherProvidersAreNotInspectedAndFilesInsideProjectAreAlreadyCounted() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let codex = fixture.home.appendingPathComponent(".codex", isDirectory: true)
        _ = try fixture.rollout(1, cwd: codex.path, leadingRecord: "not a native header")
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent(".gemini"), withDestinationURL: fixture.project
        )

        let report = fixture.attribution(project: codex)

        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.allocatedBytes, 0)
        XCTAssertEqual(report.matchedFiles, 0)
    }

    func testASecondMountPathDoesNotDoubleCountFilesInTheSameProjectDirectory() throws {
        // FileManager's temporary path can be the /var symlink. Keep the physical
        // /private path when building its alternate Darwin data-volume spelling.
        let fixture = try Fixture(parent: URL(fileURLWithPath: "/private/tmp", isDirectory: true))
        defer { fixture.remove() }
        let codex = fixture.home.appendingPathComponent(".codex", isDirectory: true)
        let rollout = try fixture.rollout(
            1, cwd: codex.path, leadingRecord: "must not open this file",
            tail: String(repeating: "x", count: 8192)
        )
        let alternate = URL(fileURLWithPath: "/System/Volumes/Data" + codex.path, isDirectory: true)
        guard let identity = ProjectDirectoryIdentity(at: codex),
              ProjectDirectoryIdentity(at: alternate)?.isSameDirectory(as: identity) == true else {
            throw XCTSkip("This host does not expose the test volume at a second Darwin mount path.")
        }

        XCTAssertFalse(rollout.path.hasPrefix(alternate.path + "/"))
        XCTAssertEqual(SessionIndex().scan(home: fixture.home, sources: [.codex]).records.count, 1)
        let selection = ProjectStorageAnalyzer().analyze(directory: alternate)
        XCTAssertEqual(selection.status, .complete)
        XCTAssertGreaterThan(selection.allocatedBytes, 0)
        XCTAssertEqual(selection.allocatedBytes, try fixture.allocated(rollout))
        let report = ProjectSessionStorageAnalyzer().analyze(
            directory: alternate, matching: selection, home: fixture.home
        )

        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.allocatedBytes, 0)
        XCTAssertEqual(report.matchedFiles, 0)
    }

    func testExternalSessionsMatchEitherSpellingOfTheSameDarwinProjectDirectory() throws {
        let fixture = try Fixture(parent: URL(fileURLWithPath: "/private/tmp", isDirectory: true))
        defer { fixture.remove() }
        let alternate = URL(fileURLWithPath: "/System/Volumes/Data" + fixture.project.path, isDirectory: true)
        guard let identity = ProjectDirectoryIdentity(at: fixture.project),
              ProjectDirectoryIdentity(at: alternate)?.isSameDirectory(as: identity) == true else {
            throw XCTSkip("This host does not expose the test volume at a second Darwin mount path.")
        }
        let nested = fixture.project.appendingPathComponent("src", isDirectory: true)
        let alternativeNested = alternate.appendingPathComponent("src", isDirectory: true)
        let sibling = fixture.home.appendingPathComponent("project-other", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        let live = try fixture.rollout(1, cwd: nested.path)
        let archived = try fixture.rollout(2, cwd: alternate.path, archived: true)
        _ = try fixture.rollout(3, cwd: "/System/Volumes/Data" + sibling.path)

        let runtime = try fixture.geminiRuntime(projects: [
            fixture.project.path: "physical", alternativeNested.path: "mounted", sibling.path: "sibling",
        ])
        let physical = try fixture.geminiChat(runtime, slug: "physical", owner: fixture.project.path)
        let mounted = try fixture.geminiChat(runtime, slug: "mounted", owner: alternativeNested.path)
        _ = try fixture.geminiChat(runtime, slug: "sibling", owner: sibling.path)

        for project in [fixture.project, alternate] {
            let codex = fixture.attribution(project: project)
            XCTAssertEqual(codex.status, .complete)
            XCTAssertEqual(codex.matchedFiles, 2)
            XCTAssertEqual(codex.allocatedBytes, try fixture.allocated(live) + fixture.allocated(archived))

            let gemini = fixture.attribution(project: project, source: .geminiCLI)
            XCTAssertEqual(gemini.status, .complete)
            XCTAssertEqual(gemini.matchedFiles, 2)
            XCTAssertEqual(gemini.allocatedBytes, try fixture.allocated(physical) + fixture.allocated(mounted))
        }
    }

    func testReplacedSelectionCannotReceiveAnAttribution() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try fixture.rollout(1, cwd: fixture.project.path)
        let originalReport = ProjectStorageAnalyzer().analyze(directory: fixture.project)
        let previousFolder = fixture.home.appendingPathComponent("previous-project")
        try FileManager.default.moveItem(at: fixture.project, to: previousFolder)
        try FileManager.default.createDirectory(at: fixture.project, withIntermediateDirectories: false)

        let report = ProjectSessionStorageAnalyzer().analyze(
            directory: fixture.project, matching: originalReport, home: fixture.home
        )

        XCTAssertEqual(report.status, .notScanned)
        XCTAssertEqual(report.matchedFiles, 0)
    }

    func testCancellationPreservesOnlyCheckedFilesAndMarksTheReportPartial() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for file in 1...33 {
            _ = try fixture.rollout(file, cwd: fixture.project.path)
        }
        let allocation = try fixture.allocated(fixture.rolloutURL(1))
        let selection = ProjectStorageAnalyzer().analyze(directory: fixture.project)
        var stop = false
        let report = ProjectSessionStorageAnalyzer().analyze(
            directory: fixture.project, matching: selection, home: fixture.home, isCancelled: { stop }
        ) { progress in
            if progress.completed >= 32 { stop = true }
        }

        XCTAssertTrue(report.cancelled)
        XCTAssertEqual(report.status, .partial)
        XCTAssertEqual(report.matchedFiles, 32)
        XCTAssertEqual(report.allocatedBytes, allocation * 32)
    }

    private struct Fixture {
        let home: URL
        let project: URL

        init(parent: URL = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()) throws {
            home = parent.appendingPathComponent("ProjectSessionStorageTests-\(UUID().uuidString)", isDirectory: true)
            project = home.appendingPathComponent("project", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        }

        static func id(_ index: Int) -> String {
            "12345678-90ab-cdef-8899-" + String(format: "%012d", index)
        }

        func rolloutURL(_ index: Int, archived: Bool = false) -> URL {
            let parent = archived ? ".codex/archived_sessions" : ".codex/sessions/2026/12/03"
            return home.appendingPathComponent(parent, isDirectory: true)
                .appendingPathComponent("rollout-2026-12-03T16-00-00-\(Self.id(index)).jsonl")
        }

        func rollout(
            _ index: Int, cwd: String, archived: Bool = false, leadingRecord: String? = nil,
            tail: String? = nil, payloadID: String? = nil, extraMetadata: String? = nil
        ) throws -> URL {
            let file = rolloutURL(index, archived: archived)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let header = try JSONSerialization.data(withJSONObject: [
                "type": "session_meta",
                "timestamp": "2026-12-03T16:00:00Z",
                "payload": ["id": payloadID ?? Self.id(index), "cwd": cwd, "base_instructions": extraMetadata ?? ""],
            ])
            var contents = leadingRecord.map { Data(($0 + "\n").utf8) } ?? Data()
            contents.append(header)
            contents.append(0x0A)
            if let tail { contents.append(Data(tail.utf8)) }
            try contents.write(to: file)
            return file
        }

        func geminiRuntime(projects: [String: String], seatbelt: Bool = false) throws -> URL {
            let runtime = home.appendingPathComponent(seatbelt ? ".cache/.gemini" : ".gemini", isDirectory: true)
            try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
            let registry = try JSONSerialization.data(withJSONObject: ["projects": projects])
            try registry.write(to: runtime.appendingPathComponent("projects.json"))
            return runtime
        }

        func geminiChat(_ runtime: URL, slug: String, owner: String?, legacy: Bool = false) throws -> URL {
            let root = runtime.appendingPathComponent("tmp/\(slug)", isDirectory: true)
            let chats = root.appendingPathComponent("chats", isDirectory: true)
            try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
            if let owner { try Data(owner.utf8).write(to: root.appendingPathComponent(".project_root")) }
            let file = chats.appendingPathComponent("session-2026-12-03T16-00-1234abcd.\(legacy ? "json" : "jsonl")")
            try Data(repeating: 0xff, count: 4097).write(to: file)
            return file
        }

        func attribution(project folder: URL? = nil, source: SessionIndexSource = .codex) -> ProjectSessionStorageReport {
            let chosen = folder ?? project
            return ProjectSessionStorageAnalyzer().analyze(
                directory: chosen,
                matching: ProjectStorageAnalyzer().analyze(directory: chosen),
                source: source,
                home: home
            )
        }

        func allocated(_ file: URL) throws -> Int64 {
            var metadata = stat()
            guard lstat(file.path, &metadata) == 0 else { throw CocoaError(.fileReadUnknown) }
            return metadata.st_blocks * 512
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }
}
