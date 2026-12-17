import Foundation
@testable import StorageCore
import XCTest

final class ReportStoreTests: XCTestCase {
    func testListsOnlyReportsWithAppProvenanceAndSafeFileIdentity() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.store()
        XCTAssertTrue(try store.reports().isEmpty)
        XCTAssertNil(try store.folderURL())

        let standard = try store.save("Standard test report", mode: .standard, protectedPaths: [])
        let anonymous = try store.save("Anonymous test report", mode: .anonymized, protectedPaths: [])
        let unrelated = fixture.reports.appendingPathComponent("Storage-Report-20261203-120000-11111111.txt")
        let symlink = fixture.reports.appendingPathComponent("Storage-Report-20261203-120000-22222222.txt")
        let hardlink = fixture.reports.appendingPathComponent("Storage-Report-20261203-120000-33333333.txt")
        try Data("unmanaged".utf8).write(to: unrelated)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unrelated.path)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: standard)
        try FileManager.default.linkItem(at: anonymous, to: hardlink)

        let filtered = try store.reports()
        XCTAssertEqual(filtered.map(\.name), [standard.lastPathComponent])
        XCTAssertEqual(filtered.map(\.mode), [.standard])
        XCTAssertEqual(try store.reportURL(XCTUnwrap(filtered.first)), standard)
        XCTAssertEqual(try String(contentsOf: unrelated, encoding: .utf8), "unmanaged")

        try FileManager.default.removeItem(at: hardlink)
        XCTAssertEqual(Set(try store.reports().map(\.mode)), [.standard, .anonymized])
    }

    func testMoveToTrashRevalidatesSelectionAndPreservesUnrelatedFiles() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.store()
        let url = try store.save("Original fixture", mode: .anonymized, protectedPaths: [])
        let initial = try XCTUnwrap(store.reports().first)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" edited".utf8))
        try handle.close()

        XCTAssertThrowsError(try store.moveToTrash(initial))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Original fixture edited")

        let unrelated = fixture.reports.appendingPathComponent("my-notes.txt")
        try Data("keep".utf8).write(to: unrelated)
        let refreshed = try XCTUnwrap(store.reports().first)
        try store.moveToTrash(refreshed)

        XCTAssertTrue(try store.reports().isEmpty)
        let trashed = fixture.temporaryTrash.appendingPathComponent(url.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: trashed, encoding: .utf8), "Original fixture edited")
        XCTAssertEqual(try String(contentsOf: unrelated, encoding: .utf8), "keep")
    }

    func testStoreRejectsSymlinkedFolderAndProtectedLocations() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.store()
        let appFolder = fixture.reports.deletingLastPathComponent()
        XCTAssertThrowsError(try store.save("test", mode: .standard, protectedPaths: [appFolder.path]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: appFolder.path))

        try FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: fixture.reports, withDestinationURL: fixture.temporaryTrash)
        XCTAssertThrowsError(try store.save("test", mode: .standard, protectedPaths: []))
        XCTAssertThrowsError(try store.reports())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: fixture.temporaryTrash.path).isEmpty)
    }

    func testTrashFailureRestoresOriginalName() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = ReportStore(home: fixture.home) { _ in throw CocoaError(.fileWriteUnknown) }
        let url = try store.save("safe restore", mode: .standard, protectedPaths: [])
        let record = try XCTUnwrap(store.reports().first)

        XCTAssertThrowsError(try store.moveToTrash(record))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "safe restore")
        XCTAssertEqual(try store.reports().map(\.name), [url.lastPathComponent])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.reports.path), [url.lastPathComponent])
    }

    func testConflictDuringTrashRollbackNeverOverwritesUserFile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = ReportStore(home: fixture.home) { staged in
            let conflict = fixture.reports.appendingPathComponent(staged.lastPathComponent)
            try Data("keep conflict".utf8).write(to: conflict, options: .withoutOverwriting)
            throw CocoaError(.fileWriteUnknown)
        }
        let url = try store.save("keep report", mode: .standard, protectedPaths: [])
        let record = try XCTUnwrap(store.reports().first)

        XCTAssertThrowsError(try store.moveToTrash(record))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "keep conflict")
        let stage = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: fixture.reports.path)
            .first { $0.hasPrefix(".report-trash-") })
        let stagedReport = fixture.reports.appendingPathComponent(stage).appendingPathComponent(url.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: stagedReport, encoding: .utf8), "keep report")
    }

    private struct Fixture: Sendable {
        let home: URL
        let reports: URL
        let temporaryTrash: URL

        init() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("AIStorageMap-ReportTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            home = root.resolvingSymlinksInPath()
            let support = home.appendingPathComponent("Library/Application Support")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            reports = support.appendingPathComponent("AI Storage Map/Reports")
            temporaryTrash = home.appendingPathComponent("Fake Trash")
            try FileManager.default.createDirectory(at: temporaryTrash, withIntermediateDirectories: false)
        }

        func store() -> ReportStore {
            ReportStore(home: home) { url in
                try FileManager.default.moveItem(at: url, to: temporaryTrash.appendingPathComponent(url.lastPathComponent))
            }
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }
}
