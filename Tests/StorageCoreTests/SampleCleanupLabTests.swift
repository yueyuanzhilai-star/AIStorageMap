import Darwin
import Foundation
import XCTest
@testable import StorageCore

final class SampleCleanupLabTests: XCTestCase {
    func testPreviewDoesNotChangeFilesAndOnlySelectedCacheIsCleanedAndRebuilt() async throws {
        let lab = try SampleCleanupLab()
        defer { removeFixture(lab) }
        let previews = file("preview-images.cache", in: lab)
        let thumbnails = file("render-thumbnails.cache", in: lab)
        let protectedNote = file("protected-note.txt", in: lab)
        let unknownCache = file("unknown.cache", in: lab)
        try Data("not part of a proven recipe".utf8).write(to: unknownCache, options: .withoutOverwriting)

        let files = [previews, thumbnails, protectedNote, unknownCache]
        let original = try files.map(snapshot)
        let candidates = try await lab.candidates()
        XCTAssertEqual(Set(candidates.map(\.id)), [.previewImages, .renderThumbnails])
        let plan = try await lab.preview(selected: [.previewImages])

        XCTAssertEqual(plan.candidates.map(\.id), [.previewImages])
        XCTAssertEqual(plan.estimatedBytes, try allocatedBytes(previews))
        XCTAssertGreaterThan(plan.estimatedBytes, 0)
        XCTAssertEqual(try files.map(snapshot), original)

        let result = try await lab.confirm(plan)

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.estimatedBytes, plan.estimatedBytes)
        XCTAssertEqual(result.remainingRestoreCount, 1)
        XCTAssertNil(result.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previews.path))
        XCTAssertEqual(try files.dropFirst().map(snapshot), Array(original.dropFirst()))

        let restored = try await lab.restore()

        XCTAssertEqual(restored.restoredCount, 1)
        XCTAssertEqual(restored.remainingRestoreCount, 0)
        XCTAssertNil(restored.notice)
        XCTAssertEqual(try Data(contentsOf: previews), original[0].contents)
        XCTAssertEqual(try files.dropFirst().map(snapshot), Array(original.dropFirst()))
    }

    func testOnlyCurrentPlanInTheOwningSessionCanBeConfirmedOnce() async throws {
        let lab = try SampleCleanupLab()
        defer { removeFixture(lab) }
        let otherLab = try SampleCleanupLab()
        defer { removeFixture(otherLab) }

        let previews = file("preview-images.cache", in: lab)
        let thumbnails = file("render-thumbnails.cache", in: lab)
        let otherThumbnails = file("render-thumbnails.cache", in: otherLab)
        let original = try [previews, thumbnails, otherThumbnails].map(snapshot)
        let stale = try await lab.preview(selected: [.previewImages])
        let current = try await lab.preview(selected: [.renderThumbnails])

        await assertRejected { try await lab.confirm(stale) }
        await assertRejected { try await otherLab.confirm(current) }
        XCTAssertEqual(try [previews, thumbnails, otherThumbnails].map(snapshot), original)

        let confirmed = try await lab.confirm(current)
        XCTAssertEqual(confirmed.removedCount, 1)
        let restored = try await lab.restore()
        XCTAssertEqual(restored.restoredCount, 1)
        await assertRejected { try await lab.confirm(current) }
        XCTAssertEqual(try snapshot(previews), original[0])
        XCTAssertEqual(try Data(contentsOf: thumbnails), original[1].contents)
        XCTAssertEqual(try snapshot(otherThumbnails), original[2])
    }

    func testChangedContentBlocksTheWholePlanEvenIfTheFileWasNotReplaced() async throws {
        let lab = try SampleCleanupLab()
        defer { removeFixture(lab) }
        let previews = file("preview-images.cache", in: lab)
        let thumbnails = file("render-thumbnails.cache", in: lab)
        let untouched = try snapshot(previews)
        let original = try snapshot(thumbnails)
        let plan = try await lab.preview(selected: [.previewImages, .renderThumbnails])

        let firstByte = try XCTUnwrap(original.contents.first)
        let handle = try FileHandle(forWritingTo: thumbnails)
        try handle.write(contentsOf: Data([firstByte ^ 0xff]))
        try handle.close()
        let changed = try snapshot(thumbnails)
        XCTAssertEqual(changed.identifier, original.identifier)
        XCTAssertEqual(changed.contents.count, original.contents.count)

        await assertRejected { try await lab.confirm(plan) }
        XCTAssertEqual(try snapshot(previews), untouched)
        XCTAssertEqual(try snapshot(thumbnails), changed)
        let candidates = try await lab.candidates()
        XCTAssertEqual(candidates.map(\.id), [.previewImages])
        await assertRejected { try await lab.preview(selected: [.renderThumbnails]) }
    }

    func testReplacingCandidateWithSymlinkDoesNotTouchAnotherSampleFolder() async throws {
        let lab = try SampleCleanupLab()
        defer { removeFixture(lab) }
        let otherLab = try SampleCleanupLab()
        defer { removeFixture(otherLab) }

        let previews = file("preview-images.cache", in: lab)
        let thumbnails = file("render-thumbnails.cache", in: lab)
        let externalNote = file("protected-note.txt", in: otherLab)
        let original = try [previews, externalNote].map(snapshot)
        let plan = try await lab.preview(selected: [.previewImages, .renderThumbnails])
        try FileManager.default.removeItem(at: thumbnails)
        try FileManager.default.createSymbolicLink(at: thumbnails, withDestinationURL: externalNote)

        await assertRejected { try await lab.confirm(plan) }

        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: thumbnails.path),
            externalNote.path
        )
        XCTAssertEqual(try [previews, externalNote].map(snapshot), original)
    }

    func testRestoreDoesNotOverwriteANewFileAndRemainsAvailable() async throws {
        let lab = try SampleCleanupLab()
        defer { removeFixture(lab) }
        let previews = file("preview-images.cache", in: lab)
        let original = try Data(contentsOf: previews)
        let plan = try await lab.preview(selected: [.previewImages])
        let confirmed = try await lab.confirm(plan)
        XCTAssertEqual(confirmed.remainingRestoreCount, 1)

        try Data("a new protected file".utf8).write(to: previews, options: .withoutOverwriting)
        let collision = try snapshot(previews)
        let blocked = try await lab.restore()

        XCTAssertEqual(blocked.restoredCount, 0)
        XCTAssertEqual(blocked.remainingRestoreCount, 1)
        XCTAssertNotNil(blocked.notice)
        XCTAssertEqual(try snapshot(previews), collision)

        try FileManager.default.removeItem(at: previews)
        let restored = try await lab.restore()

        XCTAssertEqual(restored.restoredCount, 1)
        XCTAssertEqual(restored.remainingRestoreCount, 0)
        XCTAssertNil(restored.notice)
        XCTAssertEqual(try Data(contentsOf: previews), original)
    }

    private func file(_ name: String, in lab: SampleCleanupLab) -> URL {
        lab.sampleDirectory.appendingPathComponent(name)
    }

    private func removeFixture(_ lab: SampleCleanupLab) {
        try? FileManager.default.removeItem(at: lab.sampleDirectory)
    }

    private func allocatedBytes(_ url: URL) throws -> Int64 {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return Int64(metadata.st_blocks) * 512
    }

    private struct Snapshot: Equatable {
        let contents: Data
        let modificationDate: Date?
        let identifier: UInt64?
    }

    private func snapshot(_ url: URL) throws -> Snapshot {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return Snapshot(
            contents: try Data(contentsOf: url),
            modificationDate: attributes[.modificationDate] as? Date,
            identifier: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        )
    }

    private func assertRejected<T>(
        _ work: () async throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await work()
            XCTFail("Expected the sample cleanup to be rejected.", file: file, line: line)
        } catch {
            return
        }
    }
}
