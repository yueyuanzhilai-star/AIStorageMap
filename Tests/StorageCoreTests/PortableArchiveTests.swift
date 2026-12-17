import Darwin
import Foundation
@testable import StorageCore
import XCTest

final class PortableArchiveTests: XCTestCase {
    func testBatchPortableArchiveRoundTripsAsOneFileAndKeepsTheOriginals() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let large = try fixture.source("Downloads/Transcript.jsonl", data: Data(repeating: 0xCA, count: 2_100_013))
        let empty = try fixture.source("Documents/空文件.txt", data: Data())
        let note = try fixture.source("Documents/Notes.txt", data: Data("portable note".utf8))
        let sources = [large, empty, note]
        let originals = try sources.map(Snapshot.init)
        let names = sources.map(\.lastPathComponent)
        let writer = fixture.service()

        let saved = try await writer.create(from: sources, in: fixture.destination)
        XCTAssertEqual(saved.fileNames, names)
        XCTAssertEqual(saved.bytes, originals.reduce(0) { $0 + Int64($1.bytes.count) })
        XCTAssertEqual(saved.url.pathExtension, "asmarchive")
        XCTAssertTrue(try saved.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [saved.url.lastPathComponent])
        XCTAssertEqual(try sources.map(Snapshot.init), originals)

        let reader = ExternalArchive()
        let preview = try await reader.preview(saved.url)
        XCTAssertEqual(preview.fileNames, names)
        XCTAssertEqual(preview.bytes, saved.bytes)
        XCTAssertEqual(preview.archivedAt, saved.archivedAt)
        let restored = try await reader.restore(saved.url, into: fixture.restore)
        XCTAssertEqual(restored.deletingLastPathComponent().path, fixture.restore.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: restored.path).sorted(), names.sorted())
        for (index, name) in names.enumerated() {
            let file = try Snapshot(restored.appendingPathComponent(name))
            XCTAssertEqual(file.bytes, originals[index].bytes, name)
            XCTAssertEqual(file.modifiedSeconds, originals[index].modifiedSeconds, name)
        }
        XCTAssertEqual(try sources.map(Snapshot.init), originals)
    }

    func testPortableRestoreRejectsTamperedPayloadAndIncompleteArchiveWithoutPublishingFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try fixture.source("Downloads/First.txt", data: Data("first test payload".utf8))
        let secondBytes = Data("unique second payload for the archive integrity test".utf8)
        let second = try fixture.source("Documents/Second.txt", data: secondBytes)
        let original = try [first, second].map(Snapshot.init)
        let writer = fixture.service()
        let saved = try await writer.create(from: [first, second], in: fixture.destination)
        let package = try Data(contentsOf: saved.url)
        let sentinel = fixture.restore.appendingPathComponent("already-present.txt")
        try Data([0x17]).write(to: sentinel)
        let existing = try Snapshot(sentinel)
        let reader = ExternalArchive()

        var tampered = package
        let payloadRange = try XCTUnwrap(tampered.range(of: secondBytes))
        tampered[payloadRange.lowerBound] ^= 1
        try tampered.write(to: saved.url)
        await expect(.archiveDamaged) { _ = try await reader.restore(saved.url, into: fixture.restore) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path), [sentinel.lastPathComponent])
        XCTAssertEqual(try Snapshot(sentinel), existing)

        var invalidFooter = package
        invalidFooter[invalidFooter.index(before: invalidFooter.endIndex)] ^= 1
        try invalidFooter.write(to: saved.url)
        await expect(.archiveDamaged) { _ = try await reader.preview(saved.url) }

        try Data(package.dropLast()).write(to: saved.url)
        await expect(.archiveDamaged) { _ = try await reader.preview(saved.url) }
        await expect(.archiveDamaged) { _ = try await reader.restore(saved.url, into: fixture.restore) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path), [sentinel.lastPathComponent])
        XCTAssertEqual(try Snapshot(sentinel), existing)
        XCTAssertEqual(try [first, second].map(Snapshot.init), original)
    }

    func testPortableCopyInterruptedBeforeFooterKeepsTheSourceAndLeavesNoRestorableArchive() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.source("Downloads/Export.txt", data: Data(repeating: 0xA7, count: 100_117))
        let original = try Snapshot(source)
        let mount = DestinationAvailability()
        let interruptedWriter = fixture.service(external: { _ in mount.check() })
        await expect(.externalVolumeRequired) { _ = try await interruptedWriter.create(from: source, in: fixture.destination) }
        XCTAssertEqual(mount.checkCount, 3)
        let contents = try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path)
        XCTAssertEqual(contents.count, 1)
        let partial = fixture.destination.appendingPathComponent(try XCTUnwrap(contents.first))
        XCTAssertEqual(try Data(contentsOf: partial).count, 0)
        let reader = ExternalArchive()
        await expect(.archiveDamaged) { _ = try await reader.preview(partial) }
        await expect(.archiveDamaged) { _ = try await reader.restore(partial, into: fixture.restore) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path).isEmpty)
        XCTAssertEqual(try Snapshot(source), original)

        let saved = try await fixture.service().create(from: source, in: fixture.destination)
        XCTAssertNotEqual(saved.url, partial)
        let preview = try await reader.preview(saved.url)
        XCTAssertEqual(preview.fileNames, [source.lastPathComponent])
        XCTAssertEqual(try Snapshot(source), original)
    }

    func testPortableRestoreKeepsAnExistingDestinationWithTheSameName() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.source("Downloads/Export.txt", data: Data([1, 2, 3]))
        let writer = fixture.service()
        let saved = try await writer.create(from: source, in: fixture.destination)
        let existing = fixture.restore.appendingPathComponent(source.lastPathComponent)
        try Data([17, 18, 19]).write(to: existing)
        let before = try Snapshot(existing)

        let reader = ExternalArchive()
        await expect(.nameTaken) { _ = try await reader.restore(saved.url, into: fixture.restore) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path), [existing.lastPathComponent])
        XCTAssertEqual(try Snapshot(existing), before)
        XCTAssertEqual(try Data(contentsOf: source), Data([1, 2, 3]))
    }

    func testDefaultReaderStillAcceptsBothDirectoryPackageVersions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let first = try fixture.source("Downloads/First.txt", data: Data([1]))
        let second = try fixture.source("Documents/Second.txt", data: Data([2, 3]))
        let writer = fixture.service(portable: false)
        let reader = ExternalArchive()

        for selection in [[first], [first, second]] {
            let saved = try await writer.create(from: selection, in: fixture.destination)
            XCTAssertTrue(try saved.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            let preview = try await reader.preview(saved.url)
            XCTAssertEqual(preview.fileNames, selection.map(\.lastPathComponent))
            let restored = try await reader.restore(saved.url, into: fixture.restore)
            for source in selection {
                let output = selection.count == 1 ? restored : restored.appendingPathComponent(source.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: source))
            }
        }
    }

    func testPortableVolumeRefusesTransferBeforeCreatingAnArchiveOrRecoveryFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        // An ordinary ZIP containing one file, to ensure a nonportable refusal cannot be confused with bad input.
        let archiveBytes = try XCTUnwrap(Data(base64Encoded: """
        UEsDBBQAAAAAAAAAIVB7oxTBKAAAACgAAAAKAAAAZXhwb3J0LnR4dElzb2xhdGVkIEFJIFN0b3JhZ2UgTWFwIGFyY2hpdmUgZml4dHVyZQpQSwECFAMUAAAAAAAAACFQe6MUwSgAAAAoAAAACgAAAAAAAAAAAAAAgAEAAAAAZXhwb3J0LnR4dFBLBQYAAAAAAQABADgAAABQAAAAAAA=
        """))
        let source = try fixture.source("Downloads/Conversation.zip", data: archiveBytes)
        let original = try Snapshot(source)
        let service = fixture.service()

        await expect(.portableVolumeCopyOnly) {
            _ = try await service.createTransferArchive(from: source, in: fixture.destination)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path).isEmpty)
        let inspection = try await service.recoveryFolderForInspection()
        XCTAssertNil(inspection)
        XCTAssertEqual(try Snapshot(source), original)
    }

    private func expect(
        _ expected: ArchiveError, file: StaticString = #filePath, line: UInt = #line, _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ArchiveError, expected, file: file, line: line)
        }
    }

    private final class DestinationAvailability: @unchecked Sendable {
        private let lock = NSLock()
        private var checks = 0

        var checkCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return checks
        }

        func check() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            checks += 1
            return checks <= 2
        }
    }

    private struct Snapshot: Equatable {
        let bytes: Data
        let inode: ino_t
        let modifiedSeconds: Int
        let permissions: mode_t

        init(_ url: URL) throws {
            var metadata = stat()
            guard lstat(url.path, &metadata) == 0 else { throw CocoaError(.fileReadUnknown) }
            bytes = try Data(contentsOf: url)
            inode = metadata.st_ino
            modifiedSeconds = metadata.st_mtimespec.tv_sec
            permissions = metadata.st_mode & 0o777
        }
    }

    private struct Fixture {
        let root: URL
        let home: URL
        let destination: URL
        let restore: URL

        init() throws {
            let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            root = temporary.appendingPathComponent("PortableArchiveTests-" + UUID().uuidString, isDirectory: true)
            home = root.appendingPathComponent("Home", isDirectory: true)
            destination = root.appendingPathComponent("External", isDirectory: true)
            restore = root.appendingPathComponent("Restored", isDirectory: true)
            for folder in [home, destination, restore] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }

        func source(_ path: String, data: Data) throws -> URL {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644, .modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path
            )
            return file
        }

        func service(portable: Bool = true, external: @escaping @Sendable (URL) -> Bool = { _ in true }) -> ExternalArchive {
            ExternalArchive(
                isExternal: external, usesDifferentVolume: { _, _ in true }, transferHome: home,
                usesPortableArchive: { _ in portable }
            )
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
