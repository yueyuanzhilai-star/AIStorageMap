import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class ProjectStorageTests: XCTestCase {
    func testReportsDependencyBuildGitAndRootFilesWithoutCountingHardLinksTwice() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let git = try fixture.write(".git/objects/example", bytes: 8_192)
        let dependency = try fixture.write("node_modules/library/index.js", bytes: 12_288)
        let build = try fixture.write(".build/output", bytes: 16_384)
        let source = try fixture.write("Sources/example.swift", bytes: 4_096)
        let readme = try fixture.write("README.md", bytes: 4_096)
        let hardLink = fixture.project.appendingPathComponent("Sources/shared.js")
        try FileManager.default.linkItem(at: dependency, to: hardLink)
        let unrelated = try fixture.write("unrelated.bin", bytes: 32_768, under: fixture.home)
        try FileManager.default.createSymbolicLink(
            at: fixture.project.appendingPathComponent("unrelated-link"), withDestinationURL: unrelated
        )
        let contentsBefore = try Data(contentsOf: source)

        let report = ProjectStorageAnalyzer().analyze(directory: fixture.project)

        XCTAssertEqual(report.folderName, "sample-project")
        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.skippedSymbolicLinkCount, 1)
        XCTAssertFalse(report.cancelled)
        XCTAssertEqual(report.allocatedBytes, try [git, dependency, build, source, readme].map(fixture.allocatedBytes).reduce(0, +))
        XCTAssertEqual(report.items.reduce(0) { $0 + $1.allocatedBytes }, report.allocatedBytes)
        XCTAssertTrue(report.items.first { $0.name == ".git" }?.kind == .git)
        XCTAssertTrue(report.items.first { $0.name == "node_modules" }?.kind == .dependencies)
        XCTAssertTrue(report.items.first { $0.name == ".build" }?.kind == .build)
        XCTAssertTrue(report.items.first { $0.name == "Sources" }?.kind == .folder)
        XCTAssertEqual(report.items.first { $0.kind == .topLevelFiles }?.allocatedBytes, try fixture.allocatedBytes(readme))
        XCTAssertEqual(try Data(contentsOf: source), contentsBefore)
    }

    func testGitWorktreeMarkerDoesNotReadTheReferencedDirectory() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let other = try fixture.write("external-repository/objects/pack", bytes: 65_536, under: fixture.home)
        let directory = other.deletingLastPathComponent().deletingLastPathComponent()
        let marker = fixture.project.appendingPathComponent(".git")
        try Data("gitdir: \(directory.path)\n".utf8).write(to: marker)

        let report = ProjectStorageAnalyzer().analyze(directory: fixture.project)

        XCTAssertEqual(report.allocatedBytes, try fixture.allocatedBytes(marker))
        XCTAssertLessThan(report.allocatedBytes, try fixture.allocatedBytes(other))
        let git = try XCTUnwrap(report.items.first)
        XCTAssertTrue(git.kind == .git)
        XCTAssertEqual(git.name, ".git")
        XCTAssertEqual(report.items.count, 1)
    }

    func testSelectedLinkIsRejectedAndEarlyCancellationHasNoFakeZeroTotal() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try fixture.write("project-data", bytes: 4_096)
        let link = fixture.home.appendingPathComponent("project-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.project)

        let linked = ProjectStorageAnalyzer().analyze(directory: link)
        let stopped = ProjectStorageAnalyzer().analyze(directory: fixture.project, isCancelled: { true })

        XCTAssertEqual(linked.status, .notScanned)
        XCTAssertFalse(linked.cancelled)
        XCTAssertTrue(linked.items.isEmpty)
        XCTAssertEqual(stopped.status, .notScanned)
        XCTAssertTrue(stopped.cancelled)
        XCTAssertTrue(stopped.items.isEmpty)
    }

    func testCancellationAfterOneFolderKeepsPartialMeasurements() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try fixture.write("first/data", bytes: 8_192)
        _ = try fixture.write("second/data", bytes: 8_192)
        var stop = false

        let report = ProjectStorageAnalyzer().analyze(directory: fixture.project, isCancelled: { stop }) {
            stop = $0.completed == 1
        }

        XCTAssertEqual(report.status, .partial)
        XCTAssertTrue(report.cancelled)
        XCTAssertEqual(report.allocatedBytes, try fixture.allocatedBytes(first))
        XCTAssertTrue(report.items.contains { $0.name == "first" && $0.status == .complete })
        XCTAssertTrue(report.items.contains { $0.name == "second" && $0.status == .notScanned })
    }

    func testLotsOfFoldersStillCountEverythingAndKeepSpecialFoldersVisible() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var expected: Int64 = 0
        for index in 0..<205 {
            let file = try fixture.write("folder-\(index)/data", bytes: 4_096)
            expected += try fixture.allocatedBytes(file)
        }
        let git = try fixture.write(".git/objects/test", bytes: 12_288)
        expected += try fixture.allocatedBytes(git)

        let report = ProjectStorageAnalyzer().analyze(directory: fixture.project)

        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.allocatedBytes, expected)
        XCTAssertTrue(report.items.contains { $0.name == ".git" && $0.kind == .git })
        let remainder = try XCTUnwrap(report.items.first { $0.kind == .remainingItems })
        XCTAssertGreaterThan(remainder.allocatedBytes, 0)
        XCTAssertEqual(report.items.reduce(0) { $0 + $1.allocatedBytes }, expected)
        XCTAssertLessThan(report.items.count, 206)
    }

    private struct Fixture {
        let home: URL
        let project: URL

        init() throws {
            home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
                "StorageMap-ProjectTests-\(UUID().uuidString)", isDirectory: true
            )
            project = home.appendingPathComponent("sample-project", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        }

        func write(_ path: String, bytes: Int, under directory: URL? = nil) throws -> URL {
            let file = (directory ?? project).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x4B, count: bytes).write(to: file)
            return file
        }

        func allocatedBytes(_ url: URL) throws -> Int64 {
            var metadata = stat()
            guard lstat(url.path, &metadata) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return metadata.st_blocks * 512
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }
}
