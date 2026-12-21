import CryptoKit
import Darwin
@testable import StorageCore
import XCTest

final class ExternalArchiveTests: XCTestCase {
    func testWriteFailureDistinguishesCapacityAndReadOnlyMedia() {
        XCTAssertEqual(ArchiveError.writeFailure(ENOSPC), .insufficientSpace)
        XCTAssertEqual(ArchiveError.writeFailure(EDQUOT), .insufficientSpace)
        XCTAssertEqual(ArchiveError.writeFailure(EROFS, fallback: .inaccessible), .readOnlyDisk)
        XCTAssertEqual(ArchiveError.writeFailure(EIO), .writeFailed)
        XCTAssertEqual(ArchiveError.writeFailure(ENOTSUP, fallback: .archiveNotDurable), .archiveNotDurable)
        XCTAssertEqual(ArchiveError.moveFailure(ENOTSUP), .safeMoveUnsupported)
        XCTAssertEqual(ArchiveError.moveFailure(EEXIST), .nameTaken)
    }

    func testCancelledArchiveDoesNotPublishOrMoveTheSource() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let second = try fixture.writeFile(name: "conversation.json", bytes: Data([1, 2, 3]))
        let service = archiveService()
        let gate = StartGate()
        let pending = Task {
            await gate.wait()
            return try await service.create(from: [fixture.source, second], in: fixture.destination)
        }
        pending.cancel()
        await gate.open()

        do {
            _ = try await pending.value
            XCTFail("A cancelled archive unexpectedly completed")
        } catch is CancellationError {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
            XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)
            XCTAssertEqual(try Data(contentsOf: second), Data([1, 2, 3]))
        }
    }

    func testBatchArchivePublishesOnePackageAndRestoresIntoOneNewFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let empty = try fixture.writeFile(name: "空文件.txt", bytes: Data())
        let note = try fixture.writeFile(name: "Note.txt", bytes: Data([1, 5, 8]))
        let service = archiveService()

        let archive = try await service.create(from: [fixture.source, empty, note], in: fixture.destination)
        let expectedNames = [fixture.source.lastPathComponent, empty.lastPathComponent, note.lastPathComponent]
        XCTAssertEqual(archive.fileNames, expectedNames)
        XCTAssertEqual(archive.bytes, Int64(fixture.bytes.count + 3))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [archive.url.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)
        XCTAssertEqual(try Data(contentsOf: empty), Data())
        XCTAssertEqual(try Data(contentsOf: note), Data([1, 5, 8]))

        let preview = try await ExternalArchive().preview(archive.url)
        XCTAssertEqual(preview.fileNames, expectedNames)
        XCTAssertEqual(preview.bytes, archive.bytes)
        let alreadyPresent = fixture.restore.appendingPathComponent(note.lastPathComponent)
        try Data([99]).write(to: alreadyPresent)

        let folder = try await ExternalArchive().restore(archive.url, into: fixture.restore)
        XCTAssertNotEqual(folder.path, fixture.restore.path)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(expectedNames))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(fixture.source.lastPathComponent)), fixture.bytes)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(empty.lastPathComponent)), Data())
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(note.lastPathComponent)), Data([1, 5, 8]))
        XCTAssertEqual(try Data(contentsOf: alreadyPresent), Data([99]))

        let noteInRestore = folder.appendingPathComponent(note.lastPathComponent)
        try Data([42]).write(to: noteInRestore)
        await expectError(.nameTaken) {
            _ = try await ExternalArchive().restore(archive.url, into: fixture.restore)
        }
        XCTAssertEqual(try Data(contentsOf: noteInRestore), Data([42]))
    }

    func testBatchRejectsDuplicateNamesAndAnUnreadableSecondSelectionBeforeWritingAnyArchive() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let otherFolder = fixture.root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: false)
        let duplicate = otherFolder.appendingPathComponent(fixture.source.lastPathComponent.uppercased())
        try Data([5]).write(to: duplicate)
        let service = archiveService()

        await expectError(.duplicateNames) {
            _ = try await service.create(from: [fixture.source, duplicate], in: fixture.destination)
        }
        let alias = fixture.root.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: fixture.source)
        await expectError(.inaccessible) {
            _ = try await service.create(from: [fixture.source, alias], in: fixture.destination)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)
        XCTAssertEqual(try Data(contentsOf: duplicate), Data([5]))
    }

    func testChangedSecondBatchPayloadLeavesNoRestoredFilesOrStagingFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let second = try fixture.writeFile(name: "second.txt", bytes: Data([11, 22, 33]))
        let archive = try await archiveService().create(from: [fixture.source, second], in: fixture.destination)
        try Data([77, 88, 99]).write(to: archive.url.appendingPathComponent("payload-1"))

        await expectError(.archiveDamaged) {
            _ = try await ExternalArchive().restore(archive.url, into: fixture.restore)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path), [])
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)
        XCTAssertEqual(try Data(contentsOf: second), Data([11, 22, 33]))
    }

    func testLegacyVersionOneArchiveCanBePreviewedAndRestored() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let archive = fixture.destination.appendingPathComponent("legacy.asmarchive", isDirectory: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: false)
        let payload = Data("abc".utf8)
        try payload.write(to: archive.appendingPathComponent("payload"))
        let manifest = """
        {"version":1,"fileName":"legacy.txt","bytes":3,"digest":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "archivedAt":100,"modifiedSeconds":1000,"modifiedNanoseconds":0}
        """
        try Data(manifest.utf8).write(to: archive.appendingPathComponent("manifest.json"))

        let service = ExternalArchive()
        let receipt = try await service.preview(archive)
        XCTAssertEqual(receipt.fileNames, ["legacy.txt"])
        let file = try await service.restore(archive, into: fixture.restore)
        XCTAssertEqual(file.path, fixture.restore.appendingPathComponent("legacy.txt").path)
        XCTAssertEqual(try Data(contentsOf: file), payload)
    }

    func testGeminiGroupKeepsRelativePathsOnDirectoryAndPortableArchives() async throws {
        for portable in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let sessions = try GeminiFixture(in: fixture.root)
            let group = try sessions.prepareGroup()
            let service = ExternalArchive(isExternal: { _ in true }, usesDifferentVolume: { _, _ in true },
                                          transferHome: fixture.root, usesPortableArchive: { _ in portable })
            let archive = try await service.create(from: group, in: fixture.destination)
            XCTAssertEqual(archive.groupedChildFolder, sessions.parentID)
            XCTAssertEqual(archive.relativePaths, sessions.relativePaths)
            XCTAssertEqual(archive.bytes, group.estimatedBytes)
            XCTAssertEqual(archive.fileNames, sessions.files.map(\.lastPathComponent))
            XCTAssertEqual(try sessions.files.map { try Data(contentsOf: $0) }, sessions.contents)

            let preview = try await ExternalArchive().preview(archive.url)
            XCTAssertEqual(preview.relativePaths, sessions.relativePaths)
            XCTAssertEqual(preview.bytes, archive.bytes)
            let restored = try await service.restore(archive.url, into: fixture.restore)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: restored.path)),
                           [archive.fileName, sessions.parentID])
            let children = restored.appendingPathComponent(sessions.parentID)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: children.path)), Set(archive.fileNames.dropFirst()))
            XCTAssertEqual(try sessions.relativePaths.map { try Data(contentsOf: restored.appendingPathComponent($0)) }, sessions.contents)
            XCTAssertEqual(try sessions.files.map { try Data(contentsOf: $0) }, sessions.contents)
            await expectError(.nameTaken) { _ = try await service.restore(archive.url, into: fixture.restore) }
        }
    }

    func testGeminiGroupRestoreRefusesLiveRootsAndAllowsAnUnrelatedHiddenFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sessions = try GeminiFixture(in: fixture.root)
        let group = try sessions.prepareGroup()
        let service = ExternalArchive(isExternal: { _ in true }, usesDifferentVolume: { _, _ in true }, transferHome: fixture.root)
        let archive = try await service.create(from: group, in: fixture.destination)
        let custom = fixture.root.appendingPathComponent("alternate-home/.gemini/tmp/project/chats")
        let sandboxed = fixture.root.appendingPathComponent(".cache/.gemini")
        let unrelated = fixture.root.appendingPathComponent("backup/.gemini/copies")
        for path in [custom, sandboxed, unrelated] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }

        for path in [sessions.chats, sessions.chats.deletingLastPathComponent().deletingLastPathComponent(), custom, sandboxed] {
            let before = try FileManager.default.contentsOfDirectory(atPath: path.path)
            await expectError(.inaccessible) { _ = try await service.restore(archive.url, into: path) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: path.path), before)
        }
        let restored = try await service.restore(archive.url, into: unrelated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.appendingPathComponent(sessions.relativePaths[1]).path))
    }

    func testGeminiGroupRejectsNewMemberBeforeDirectoryOrPortablePublication() async throws {
        for portable in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let sessions = try GeminiFixture(in: fixture.root)
            let group = try sessions.prepareGroup()
            let newMember = sessions.children.appendingPathComponent(GeminiFixture.extraChildID + ".jsonl")
            let checks = ArchiveDestinationChecks()
            let failBeforeCommitAt = portable ? 3 : 2
            let service = ExternalArchive(isExternal: { _ in
                if checks.next() == failBeforeCommitAt {
                    try? GeminiFixture.transcript(id: GeminiFixture.extraChildID, kind: "subagent").write(to: newMember)
                }
                return true
            }, usesDifferentVolume: { _, _ in true }, usesPortableArchive: { _ in portable })

            await expectError(.sourceChanged) { _ = try await service.create(from: group, in: fixture.destination) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: newMember.path))
            XCTAssertEqual(try sessions.files.map { try Data(contentsOf: $0) }, sessions.contents)
            let names = try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path)
            if portable {
                let incomplete = fixture.destination.appendingPathComponent(try XCTUnwrap(names.first))
                XCTAssertEqual(names.count, 1)
                XCTAssertEqual(try Data(contentsOf: incomplete), Data())
                await expectError(.archiveDamaged) { _ = try await ExternalArchive().preview(incomplete) }
            } else {
                XCTAssertTrue(names.isEmpty)
            }
        }
    }

    func testGeminiDirectoryManifestRejectsMissingDigestAndEscapingChildName() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sessions = try GeminiFixture(in: fixture.root)
        let service = archiveService()
        let archive = try await service.create(from: sessions.prepareGroup(), in: fixture.destination)
        let metadata = archive.url.appendingPathComponent("manifest.json")
        let checksum = archive.url.appendingPathComponent("manifest.sha256")
        let original = try Data(contentsOf: metadata)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        XCTAssertEqual(manifest["version"] as? Int, 4)
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains(fixture.root.path))
        try FileManager.default.removeItem(at: checksum)
        await expectError(.archiveDamaged) { _ = try await service.preview(archive.url) }
        try Data(repeating: 0, count: 32).write(to: checksum)
        await expectError(.archiveDamaged) { _ = try await service.preview(archive.url) }

        var entries = try XCTUnwrap(manifest["entries"] as? [[String: Any]])
        entries[1]["fileName"] = "../outside.jsonl"
        manifest["entries"] = entries
        let forged = try JSONSerialization.data(withJSONObject: manifest)
        try forged.write(to: metadata)
        try Data(SHA256.hash(data: forged)).write(to: checksum)
        await expectError(.archiveDamaged) { _ = try await service.restore(archive.url, into: fixture.restore) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path).isEmpty)
    }

    func testVerifiedCopyAndRestoreKeepOriginalAndExistingFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let service = archiveService()
        let created = try await service.create(from: fixture.source, in: fixture.destination)
        XCTAssertEqual(created.bytes, Int64(fixture.bytes.count))
        XCTAssertEqual(created.fileName, fixture.source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)

        let preview = try await ExternalArchive().preview(created.url)
        XCTAssertEqual(preview.bytes, created.bytes)
        let restored = try await ExternalArchive().restore(created.url, into: fixture.restore)
        XCTAssertEqual(try Data(contentsOf: restored), fixture.bytes)
        try Data("keep".utf8).write(to: restored)
        await expectError(.nameTaken) {
            _ = try await ExternalArchive().restore(created.url, into: fixture.restore)
        }
        XCTAssertEqual(try String(contentsOf: restored, encoding: .utf8), "keep")
    }

    func testRejectsInternalVolumeAndSourceSymbolicLink() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        await expectError(.externalVolumeRequired) {
            _ = try await ExternalArchive().create(from: fixture.source, in: fixture.destination)
        }

        let alias = fixture.root.appendingPathComponent("alias.jsonl")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: fixture.source)
        let service = archiveService()
        await expectError(.inaccessible) {
            _ = try await service.create(from: alias, in: fixture.destination)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
    }

    func testRestoreRejectsTamperingAndPathEscape() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let service = archiveService()

        let corrupted = try await service.create(from: fixture.source, in: fixture.destination)
        let payload = corrupted.url.appendingPathComponent("payload")
        try Data(repeating: 0x5b, count: fixture.bytes.count).write(to: payload)
        await expectError(.archiveDamaged) {
            _ = try await service.restore(corrupted.url, into: fixture.restore)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.restore.path), [])

        let escaped = try await service.create(from: fixture.source, in: fixture.destination)
        let manifest = escaped.url.appendingPathComponent("manifest.json")
        let input = try Data(contentsOf: manifest)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String: Any])
        fields["fileName"] = "../outside"
        try JSONSerialization.data(withJSONObject: fields).write(to: manifest)
        await expectError(.archiveDamaged) {
            _ = try await service.restore(escaped.url, into: fixture.restore)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("outside").path))
        XCTAssertEqual(try Data(contentsOf: fixture.source), fixture.bytes)
    }

    func testTransferCopiesTheZIPBeforeExplicitlyStagingTheOriginal() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let attributes = try FileManager.default.attributesOfItem(atPath: fixture.source.path)

        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        XCTAssertEqual(plan.originalURL, fixture.source)
        XCTAssertEqual(plan.receipt.fileNames, [fixture.source.lastPathComponent])
        XCTAssertEqual(plan.receipt.bytes, Int64(fixture.bytes.count))
        XCTAssertEqual(try Data(contentsOf: plan.receipt.url.appendingPathComponent("payload")), fixture.bytes)
        try fixture.assertExactArchive(at: fixture.source)
        let beforeConfirmation = try await service.pendingTransfer()
        XCTAssertNil(beforeConfirmation)

        await expectError(.transferExpired) {
            _ = try await fixture.service().confirmTransfer(plan)
        }
        try fixture.assertExactArchive(at: fixture.source)

        let held = try await service.confirmTransfer(plan)
        XCTAssertEqual(held.originalURL, fixture.source)
        XCTAssertEqual(held.archiveURL, plan.receipt.url)
        XCTAssertEqual(held.allocatedBytes, plan.allocatedBytes)
        XCTAssertTrue(held.canRestore)
        XCTAssertTrue(held.canRelease)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        try fixture.assertExactArchive(at: held.stagedURL)
        let heldAttributes = try FileManager.default.attributesOfItem(atPath: held.stagedURL.path)
        XCTAssertEqual(heldAttributes[.systemFileNumber] as? NSNumber, attributes[.systemFileNumber] as? NSNumber)

        await expectError(.transferExpired) {
            _ = try await service.confirmTransfer(plan)
        }
        await expectError(.transferOccupied) {
            _ = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        }
    }

    func testTransferCanRestoreAfterRelaunchWithTheExternalDriveMissing() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await service.confirmTransfer(plan)
        let offline = fixture.root.appendingPathComponent("disconnected-drive", isDirectory: true)
        try FileManager.default.moveItem(at: fixture.destination, to: offline)

        let reopened = fixture.service()
        let pending = try await reopened.pendingTransfer()
        let recovered = try XCTUnwrap(pending)
        XCTAssertEqual(recovered.stagedURL, held.stagedURL)
        XCTAssertEqual(recovered.archiveURL, plan.receipt.url)
        await expectError(.inaccessible) {
            _ = try await reopened.releaseTransferredOriginal(recovered, archive: recovered.archiveURL)
        }
        try fixture.assertExactArchive(at: held.stagedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))

        let conflict = Data("keep the new file".utf8)
        try conflict.write(to: fixture.source)
        await expectError(.nameTaken) {
            try await reopened.restoreTransfer(recovered)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.source), conflict)
        try fixture.assertExactArchive(at: held.stagedURL)

        try FileManager.default.removeItem(at: fixture.source)
        try await reopened.restoreTransfer(recovered)
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: held.stagedURL.path))
        let afterRestore = try await reopened.pendingTransfer()
        XCTAssertNil(afterRestore)
    }

    func testTransferConfirmationDoesNotStageTheOriginalIfTheBackupChanged() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let payload = plan.receipt.url.appendingPathComponent("payload")
        var corrupted = fixture.bytes
        corrupted[49] ^= 1
        try corrupted.write(to: payload)

        await expectError(.archiveDamaged) {
            _ = try await service.confirmTransfer(plan)
        }
        try fixture.assertExactArchive(at: fixture.source)
        let pending = try await service.pendingTransfer()
        XCTAssertNil(pending)

        await expectError(.transferExpired) {
            _ = try await service.confirmTransfer(plan)
        }
    }

    func testTransferBlocksSameLengthArchiveCorruptionAndRestoresExactlyAfterRelease() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let quarantine = Data("0081;6553f100;ArchiveTests;".utf8)
        let quarantineKey = "com.apple.quarantine"
        let setQuarantine = quarantine.withUnsafeBytes {
            setxattr(fixture.source.path, quarantineKey, $0.baseAddress, $0.count, 0, 0)
        }
        XCTAssertEqual(setQuarantine, 0)
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await service.confirmTransfer(plan)
        let payload = plan.receipt.url.appendingPathComponent("payload")
        var corrupted = fixture.bytes
        corrupted[50] ^= 1
        try corrupted.write(to: payload)

        await expectError(.archiveDamaged) {
            _ = try await service.releaseTransferredOriginal(held, archive: plan.receipt.url)
        }
        try fixture.assertExactArchive(at: held.stagedURL)
        let stillPending = try await service.pendingTransfer()
        XCTAssertEqual(stillPending?.stagedURL, held.stagedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))

        try fixture.bytes.write(to: payload)
        let released = try await service.releaseTransferredOriginal(held, archive: plan.receipt.url)
        XCTAssertEqual(released, held.allocatedBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: held.stagedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        let afterRelease = try await service.pendingTransfer()
        XCTAssertNil(afterRelease)

        let restored = try await service.restore(plan.receipt.url, into: fixture.source.deletingLastPathComponent())
        XCTAssertEqual(restored, fixture.source)
        try fixture.assertExactArchive(at: restored)
        var restoredQuarantine = Data(count: quarantine.count)
        let readQuarantine = restoredQuarantine.withUnsafeMutableBytes {
            getxattr(restored.path, quarantineKey, $0.baseAddress, $0.count, 0, 0)
        }
        XCTAssertEqual(readQuarantine, quarantine.count)
        XCTAssertEqual(restoredQuarantine, quarantine)
        XCTAssertEqual(try Data(contentsOf: payload), fixture.bytes)
    }

    func testTransferRejectsNonportableZIPsAndFilesOutsideApprovedFolders() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let outside = fixture.home.appendingPathComponent("Outside/export.zip")
        try FileManager.default.createDirectory(at: outside.deletingLastPathComponent(), withIntermediateDirectories: false)
        try fixture.bytes.write(to: outside)
        await expectError(.transferIneligible) {
            _ = try await service.createTransferArchive(from: outside, in: fixture.destination)
        }

        let invalid = fixture.source.deletingLastPathComponent().appendingPathComponent("not-a-zip.zip")
        try Data(repeating: 0, count: fixture.bytes.count).write(to: invalid)
        await expectError(.transferIneligible) {
            _ = try await service.createTransferArchive(from: invalid, in: fixture.destination)
        }

        let attribute = "com.example.ai-storage-map-test"
        var marker: UInt8 = 1
        XCTAssertEqual(setxattr(fixture.source.path, attribute, &marker, 1, 0, 0), 0)
        await expectError(.transferIneligible) {
            _ = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        }
        XCTAssertEqual(removexattr(fixture.source.path, attribute, 0), 0)

        let alias = fixture.source.deletingLastPathComponent().appendingPathComponent("linked.zip")
        try FileManager.default.linkItem(at: fixture.source, to: alias)
        await expectError(.transferIneligible) {
            _ = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        }
        XCTAssertEqual(try Data(contentsOf: alias), fixture.bytes)
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
    }

    func testTransferStagesRestoresAndReleasesPortableTAR() async throws {
        let bytes = ustarMember("./", type: 53)
            + ustarMember("./conversation.txt", contents: Data(repeating: 0x6b, count: 777))
            + ustarMember("attachments.txt", prefix: "archive/nested", contents: Data("attachment".utf8))
            + Data(repeating: 0, count: 9 * 512)
        let fixture = try TransferFixture(fileExtension: "TAR", archiveData: bytes)
        defer { fixture.remove() }
        let originalAttributes = try FileManager.default.attributesOfItem(atPath: fixture.source.path)
        let service = fixture.service()

        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let payload = plan.receipt.url.appendingPathComponent("payload")
        XCTAssertEqual(plan.receipt.fileNames, ["Conversation.TAR"])
        XCTAssertEqual(try Data(contentsOf: payload), bytes)
        try fixture.assertExactArchive(at: fixture.source)

        let held = try await service.confirmTransfer(plan)
        XCTAssertEqual(held.stagedURL.pathExtension, "tar")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        try fixture.assertExactArchive(at: held.stagedURL)
        let holdingAttributes = try FileManager.default.attributesOfItem(atPath: held.stagedURL.path)
        XCTAssertEqual(holdingAttributes[.systemFileNumber] as? NSNumber, originalAttributes[.systemFileNumber] as? NSNumber)

        let reopened = fixture.service()
        let reopenedPending = try await reopened.pendingTransfer()
        let recovery = try XCTUnwrap(reopenedPending)
        XCTAssertTrue(recovery.canRestore)
        XCTAssertTrue(recovery.canRelease)
        XCTAssertEqual(recovery.stagedURL, held.stagedURL)
        try await reopened.restoreTransfer(recovery)
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: held.stagedURL.path))

        let newPlan = try await reopened.createTransferArchive(from: fixture.source, in: fixture.destination)
        let stagedAgain = try await reopened.confirmTransfer(newPlan)
        let released = try await reopened.releaseTransferredOriginal(stagedAgain, archive: newPlan.receipt.url)
        XCTAssertEqual(released, stagedAgain.allocatedBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedAgain.stagedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        let restored = try await reopened.restore(newPlan.receipt.url, into: fixture.source.deletingLastPathComponent())
        XCTAssertEqual(restored, fixture.source)
        try fixture.assertExactArchive(at: restored)
        let restoredAttributes = try FileManager.default.attributesOfItem(atPath: restored.path)
        XCTAssertEqual(restoredAttributes[.creationDate] as? Date, originalAttributes[.creationDate] as? Date)
        let afterRelease = try await reopened.pendingTransfer()
        XCTAssertNil(afterRelease)
    }

    func testTransferRejectsMalformedOrUnsupportedTARBeforeWritingABackup() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let terminator = Data(repeating: 0, count: 2 * 512)
        let member = ustarMember("conversation.txt", contents: Data("test export".utf8))
        var badHeaderAfterValidMember = member
        badHeaderAfterValidMember[0] ^= 1
        var unsafeSize = ustarMember("conversation.txt", declaredSize: 0o77_777_777_777)
        unsafeSize.append(terminator)
        let rejected: [(String, Data)] = [
            ("renamed-zip", fixture.bytes),
            ("bad-second-checksum", member + badHeaderAfterValidMember + terminator),
            ("size-out-of-bounds", unsafeSize),
            ("one-end-block", member + terminator.prefix(512)),
            ("trailing-data", member + terminator + member),
            ("excessive-trailing-padding", member + terminator + Data(repeating: 0, count: 2_049 * 512)),
            ("base256-size", ustarMember("conversation.txt", base256Size: true) + terminator),
            ("link", ustarMember("link", type: 50) + terminator),
            ("pax", ustarMember("pax-header", type: 120) + member + terminator),
            ("traversal", ustarMember("file.txt", prefix: "../outside") + terminator),
            ("absolute-path", ustarMember("/file.txt") + terminator)
        ]
        for (name, bytes) in rejected {
            let source = fixture.source.deletingLastPathComponent().appendingPathComponent(name + ".tar")
            try bytes.write(to: source)
            await expectError(.transferIneligible) {
                _ = try await service.createTransferArchive(from: source, in: fixture.destination)
            }
            XCTAssertEqual(try Data(contentsOf: source), bytes, name)
        }

        let outside = fixture.root.appendingPathComponent("outside.tar")
        try (member + terminator).write(to: outside)
        await expectError(.transferIneligible) {
            _ = try await service.createTransferArchive(from: outside, in: fixture.destination)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [])
        let pending = try await service.pendingTransfer()
        XCTAssertNil(pending)

        let copyOnly = fixture.source.deletingLastPathComponent().appendingPathComponent("pax.tar")
        let copy = try await service.create(from: copyOnly, in: fixture.destination)
        XCTAssertEqual(try Data(contentsOf: copyOnly), try Data(contentsOf: copy.url.appendingPathComponent("payload")))
    }

    func testBatchTransferRecoversMixedExportsIndividuallyAcrossRelaunch() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let tar = ustarMember("project.txt", contents: Data("portable export".utf8)) + Data(count: 1_024)
        let other = try fixture.writeExport(tar, at: "Documents/AI Storage Map Exports/Project.tar")
        let sources = [fixture.source, other]
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: sources, in: fixture.destination)
        XCTAssertEqual(plan.originalURLs, sources)
        XCTAssertEqual(plan.receipt.fileNames, ["Conversation.zip", "Project.tar"])
        XCTAssertEqual(plan.receipt.bytes, Int64(fixture.bytes.count + tar.count))
        XCTAssertEqual(try Data(contentsOf: other), tar)
        try fixture.assertExactArchive(at: fixture.source)
        let manifestData = try Data(contentsOf: plan.receipt.url.appendingPathComponent("manifest.json"))
        XCTAssertFalse(String(decoding: manifestData, as: UTF8.self).contains(fixture.home.path))

        let staged = try await service.confirmBatchTransfer(plan)
        XCTAssertEqual(staged.map(\.originalURL), sources)
        XCTAssertEqual(staged.map(\.stagedURL.pathExtension), ["zip", "tar"])
        XCTAssertTrue(staged.allSatisfy { $0.canRestore && $0.canRelease })
        XCTAssertEqual(staged.reduce(0) { $0 + $1.allocatedBytes }, plan.allocatedBytes)
        XCTAssertTrue(sources.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })

        let reopened = fixture.service()
        let pending = try await reopened.pendingTransfers()
        XCTAssertEqual(pending.map(\.id), staged.map(\.id))
        let conflict = Data("a new export at this name".utf8)
        try conflict.write(to: other)
        await expectError(.nameTaken) { try await reopened.restoreTransfer(pending[1]) }
        XCTAssertEqual(try Data(contentsOf: other), conflict)
        XCTAssertEqual(try Data(contentsOf: pending[1].stagedURL), tar)

        let reconnected = fixture.root.appendingPathComponent("Reconnected", isDirectory: true)
        try FileManager.default.moveItem(at: fixture.destination, to: reconnected)
        let attachedArchive = reconnected.appendingPathComponent(plan.receipt.url.lastPathComponent, isDirectory: true)
        let reattached = fixture.service(additionalMount: reconnected)
        let released = try await reattached.releaseTransferredOriginal(pending[0], archive: attachedArchive)
        XCTAssertEqual(released, pending[0].allocatedBytes)
        let remaining = try await reattached.pendingTransfers()
        XCTAssertEqual(remaining.map(\.id), [pending[1].id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending[0].stagedURL.path))
        XCTAssertEqual(try Data(contentsOf: other), conflict)

        try FileManager.default.removeItem(at: other)
        try await reopened.restoreTransfer(pending[1])
        XCTAssertEqual(try Data(contentsOf: other), tar)
        let finished = try await reopened.pendingTransfers()
        XCTAssertTrue(finished.isEmpty)
        let copiedFolder = try await reattached.restore(attachedArchive, into: fixture.root)
        try fixture.assertExactArchive(at: copiedFolder.appendingPathComponent("Conversation.zip"))
        XCTAssertEqual(try Data(contentsOf: copiedFolder.appendingPathComponent("Project.tar")), tar)
    }

    func testBatchTransferSupportsAIStorageMapExportsFolder() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let tar = ustarMember("report.txt", contents: Data("ai storage map export".utf8)) + Data(count: 1_024)
        let exportFile = try fixture.writeExport(tar, at: "Documents/AI Storage Map Exports/NewExport.tar")
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: [exportFile], in: fixture.destination)
        XCTAssertEqual(plan.originalURLs, [exportFile])
        let staged = try await service.confirmBatchTransfer(plan)
        XCTAssertEqual(staged.map(\.originalURL), [exportFile])
        XCTAssertFalse(FileManager.default.fileExists(atPath: exportFile.path))
    }

    func testBatchTransferRejectsCorruptionOfAnyPayloadBeforeStagingOrRelease() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let piece = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let service = fixture.service()
        var plan = try await service.createTransferArchive(from: [fixture.source, piece], in: fixture.destination)
        var damaged = fixture.bytes
        damaged[49] ^= 1
        func damageSecondPayload(_ plan: ArchiveTransferPlan) throws {
            try damaged.write(to: plan.receipt.url.appendingPathComponent("payload-1"))
        }
        try damageSecondPayload(plan)
        await expectError(.archiveDamaged) { _ = try await service.confirmBatchTransfer(plan) }
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertEqual(try Data(contentsOf: piece), fixture.bytes)
        let beforeRetry = try await service.pendingTransfers()
        XCTAssertTrue(beforeRetry.isEmpty)

        let earlierPlan = plan
        plan = try await service.createTransferArchive(from: [fixture.source, piece], in: fixture.destination)
        await expectError(.transferExpired) { _ = try await service.confirmBatchTransfer(earlierPlan) }
        let staged = try await service.confirmBatchTransfer(plan)
        try damageSecondPayload(plan)
        await expectError(.archiveDamaged) {
            _ = try await service.releaseTransferredOriginal(staged[0], archive: plan.receipt.url)
        }
        for item in staged { XCTAssertEqual(try Data(contentsOf: item.stagedURL), fixture.bytes) }
        let afterFailedRelease = try await service.pendingTransfers()
        XCTAssertEqual(afterFailedRelease.map(\.id), staged.map(\.id))
    }

    func testBatchInterruptionPersistsOnlyTheOriginalsAlreadyMoved() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let other = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let mount = MountAvailability()
        let service = fixture.service(isReady: { mount.check() })
        let plan = try await service.createTransferArchive(from: [fixture.source, other], in: fixture.destination)
        // Confirmation first verifies the whole archive, then rechecks the mount before each move.
        mount.reject(after: 2)
        await expectError(.externalVolumeRequired) { _ = try await service.confirmBatchTransfer(plan) }

        let reopened = fixture.service(isReady: { false })
        let pending = try await reopened.pendingTransfers()
        let staged = try XCTUnwrap(pending.first)
        XCTAssertEqual(pending.map(\.originalURL), [fixture.source])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        XCTAssertEqual(try Data(contentsOf: other), fixture.bytes)
        await expectError(.externalVolumeRequired) {
            _ = try await reopened.releaseTransferredOriginal(staged, archive: staged.archiveURL)
        }
        try await reopened.restoreTransfer(staged)
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertEqual(try Data(contentsOf: other), fixture.bytes)
        let finished = try await reopened.pendingTransfers()
        XCTAssertTrue(finished.isEmpty)
    }

    func testCancellingBetweenBatchMovesRetainsCompletedRecoveryAndUntouchedSources() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let other = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let checkpoint = MountAvailability()
        let service = fixture.service(isReady: {
            if !checkpoint.check() { withUnsafeCurrentTask { $0?.cancel() } }
            return true
        })
        let plan = try await service.createTransferArchive(from: [fixture.source, other], in: fixture.destination)
        checkpoint.reject(after: 2)
        let confirmation = Task { try await service.confirmBatchTransfer(plan) }
        do {
            _ = try await confirmation.value
            XCTFail("Expected the second move to stop on cancellation")
        } catch is CancellationError {
            let reopened = fixture.service()
            let pending = try await reopened.pendingTransfers()
            let staged = try XCTUnwrap(pending.first)
            XCTAssertEqual(pending.map(\.originalURL), [fixture.source])
            XCTAssertEqual(try Data(contentsOf: other), fixture.bytes)
            try await reopened.restoreTransfer(staged)
            try fixture.assertExactArchive(at: fixture.source)
        }
    }

    func testReplacingAnOriginalDuringBatchStagingLeavesTheReplacementAndFirstRecoveryIntact() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let other = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let replacement = Data("a file put at the same path during staging".utf8)
        let checkpoint = MountAvailability()
        let service = fixture.service(isReady: {
            if !checkpoint.check() { try? replacement.write(to: other, options: .atomic) }
            return true
        })
        let plan = try await service.createTransferArchive(from: [fixture.source, other], in: fixture.destination)
        checkpoint.reject(after: 2)
        await expectError(.sourceChanged) { _ = try await service.confirmBatchTransfer(plan) }

        let reopened = fixture.service()
        let pending = try await reopened.pendingTransfers()
        let staged = try XCTUnwrap(pending.first)
        XCTAssertEqual(pending.map(\.originalURL), [fixture.source])
        XCTAssertEqual(try Data(contentsOf: other), replacement)
        try await reopened.restoreTransfer(staged)
        try fixture.assertExactArchive(at: fixture.source)
        XCTAssertEqual(try Data(contentsOf: other), replacement)
    }

    func testMissingTransferJournalKeepsTheHeldOriginalVisibleForInspectionAndBlocksNewTransfers() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let before = try await service.recoveryFolderForInspection()
        XCTAssertNil(before)
        let firstPlan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await service.confirmTransfer(firstPlan)
        let vault = held.stagedURL.deletingLastPathComponent()
        let journal = vault.appendingPathComponent("transfer-v1.json")
        try FileManager.default.removeItem(at: journal)

        let other = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let reopened = fixture.service()
        await expectError(.transferRecoveryChanged) { _ = try await reopened.pendingTransfers() }
        let inspection = try await reopened.recoveryFolderForInspection()
        XCTAssertEqual(inspection?.path, vault.path)
        await expectError(.transferRecoveryChanged) {
            _ = try await reopened.createTransferArchive(from: other, in: fixture.destination)
        }
        await expectError(.transferRecoveryChanged) { try await reopened.restoreTransfer(held) }
        await expectError(.transferRecoveryChanged) {
            _ = try await reopened.releaseTransferredOriginal(held, archive: firstPlan.receipt.url)
        }
        try fixture.assertExactArchive(at: held.stagedURL)
        XCTAssertEqual(try Data(contentsOf: other), fixture.bytes)
        XCTAssertEqual(try Data(contentsOf: firstPlan.receipt.url.appendingPathComponent("payload")), fixture.bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path), [firstPlan.receipt.url.lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))

        let movedVault = fixture.root.appendingPathComponent("moved-recovery", isDirectory: true)
        try FileManager.default.moveItem(at: vault, to: movedVault)
        try FileManager.default.createSymbolicLink(at: vault, withDestinationURL: movedVault)
        await expectError(.inaccessible) { _ = try await reopened.recoveryFolderForInspection() }
        try fixture.assertExactArchive(at: movedVault.appendingPathComponent(held.stagedURL.lastPathComponent))
    }

    func testMismatchedTransferJournalCannotBeRetiredByAnExistingPreview() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let other = try fixture.writeExport(fixture.bytes, at: "Documents/Second.zip")
        let otherService = fixture.service()
        let otherPlan = try await otherService.createTransferArchive(from: other, in: fixture.destination)
        let service = fixture.service()
        let firstPlan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await service.confirmTransfer(firstPlan)
        let vault = held.stagedURL.deletingLastPathComponent()
        let journal = vault.appendingPathComponent("transfer-v1.json")
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        record["id"] = UUID().uuidString
        let mismatched = try JSONSerialization.data(withJSONObject: record)
        try mismatched.write(to: journal)

        await expectError(.transferRecoveryChanged) { _ = try await otherService.pendingTransfers() }
        await expectError(.transferRecoveryChanged) { _ = try await otherService.confirmTransfer(otherPlan) }
        XCTAssertEqual(try Data(contentsOf: journal), mismatched)
        try fixture.assertExactArchive(at: held.stagedURL)
        XCTAssertEqual(try Data(contentsOf: other), fixture.bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
    }

    func testCancellationBeforeTheFirstMoveLeavesAnEmptyTransferRetryable() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let checkpoint = MountAvailability()
        let service = fixture.service(isReady: {
            if !checkpoint.check() { withUnsafeCurrentTask { $0?.cancel() } }
            return true
        })
        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        checkpoint.reject(after: 1)
        let confirmation = Task { try await service.confirmTransfer(plan) }
        do {
            _ = try await confirmation.value
            XCTFail("Expected cancellation before the original was moved.")
        } catch is CancellationError {}

        let reopened = fixture.service()
        let inspection = try await reopened.recoveryFolderForInspection()
        let vault = try XCTUnwrap(inspection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent("transfer-v1.json").path))
        let pending = try await reopened.pendingTransfers()
        XCTAssertTrue(pending.isEmpty)
        try fixture.assertExactArchive(at: fixture.source)

        let retry = try await reopened.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await reopened.confirmTransfer(retry)
        try fixture.assertExactArchive(at: held.stagedURL)
        try await reopened.restoreTransfer(held)
        try fixture.assertExactArchive(at: fixture.source)
    }

    func testTransferRefusesToRestoreOrReleaseAnAlteredLocalOriginal() async throws {
        let fixture = try TransferFixture()
        defer { fixture.remove() }
        let service = fixture.service()
        let plan = try await service.createTransferArchive(from: fixture.source, in: fixture.destination)
        let held = try await service.confirmTransfer(plan)
        let altered = Data("local contents changed".utf8)
        try altered.write(to: held.stagedURL)

        let pending = try await service.pendingTransfer()
        let changed = try XCTUnwrap(pending)
        XCTAssertFalse(changed.canRestore)
        XCTAssertFalse(changed.canRelease)
        await expectError(.transferRecoveryChanged) {
            try await service.restoreTransfer(changed)
        }
        await expectError(.transferRecoveryChanged) {
            _ = try await service.releaseTransferredOriginal(changed, archive: plan.receipt.url)
        }
        XCTAssertEqual(try Data(contentsOf: held.stagedURL), altered)
        XCTAssertEqual(try Data(contentsOf: plan.receipt.url.appendingPathComponent("payload")), fixture.bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
    }

    private func ustarMember(
        _ name: String, prefix: String = "", type: UInt8 = 48, contents: Data = Data(),
        declaredSize: Int? = nil, base256Size: Bool = false
    ) -> Data {
        var header = Data(repeating: 0, count: 512)
        func write(_ field: String, at offset: Int) {
            header.replaceSubrange(offset..<(offset + field.utf8.count), with: field.utf8)
        }
        func octal(_ number: Int, digits: Int) -> String {
            let encoded = String(number, radix: 8)
            return String(repeating: "0", count: digits - encoded.count) + encoded
        }

        write(name, at: 0)
        write("0000644", at: 100)
        write("0000000", at: 108)
        write("0000000", at: 116)
        write(octal(declaredSize ?? contents.count, digits: 11), at: 127)
        if base256Size { header[127] = 0x80 }
        write("00000000000", at: 136)
        write("        ", at: 148)
        header[156] = type
        write("ustar\u{0}00", at: 257)
        write("test", at: 265)
        write("test", at: 297)
        write(prefix, at: 345)
        let sum = header.reduce(0) { $0 + Int($1) }
        write(octal(sum, digits: 6) + "\u{0} ", at: 148)
        return header + contents + Data(repeating: 0, count: (512 - contents.count % 512) % 512)
    }

    private func archiveService() -> ExternalArchive {
        ExternalArchive(isExternal: { _ in true }, usesDifferentVolume: { _, _ in true })
    }

    private func expectError(_ expected: ArchiveError, _ operation: () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)")
        } catch let error as ArchiveError {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private actor StartGate {
        private var ready = false
        private var pending: CheckedContinuation<Void, Never>?

        func wait() async {
            if ready { return }
            await withCheckedContinuation { pending = $0 }
        }

        func open() {
            ready = true
            pending?.resume()
            pending = nil
        }
    }

    private final class MountAvailability: @unchecked Sendable {
        private let lock = NSLock()
        private var remainingChecks: Int?

        func reject(after successfulChecks: Int) {
            lock.lock()
            defer { lock.unlock() }
            remainingChecks = successfulChecks
        }

        func check() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard let count = remainingChecks else { return true }
            guard count > 0 else { return false }
            remainingChecks = count - 1
            return true
        }
    }

    private final class ArchiveDestinationChecks: @unchecked Sendable {
        private let lock = NSLock()
        private var checks = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            checks += 1
            return checks
        }
    }

    private struct GeminiFixture {
        static let extraChildID = "789abcde-0123-4abc-8def-0123456789ab"
        let parentID = "12345678-0123-4abc-8def-0123456789ab"
        let home: URL
        let chats: URL
        let children: URL
        let files: [URL]
        let contents: [Data]
        var relativePaths: [String] {
            [files[0].lastPathComponent] + files.dropFirst().map { parentID + "/" + $0.lastPathComponent }
        }

        init(in home: URL) throws {
            self.home = home
            chats = home.appendingPathComponent(".gemini/tmp/fixture-project/chats", isDirectory: true)
            let children = chats.appendingPathComponent(parentID, isDirectory: true)
            self.children = children
            let childIDs = ["23456789-0123-4abc-8def-0123456789ab", "3456789a-0123-4abc-8def-0123456789ab"]
            let main = chats.appendingPathComponent("session-2026-12-03T12-34-12345678.jsonl")
            files = [main] + childIDs.map { children.appendingPathComponent($0 + ".jsonl") }
            contents = [Self.transcript(id: parentID, kind: "main")] + childIDs.map { Self.transcript(id: $0, kind: "subagent") }
            try FileManager.default.createDirectory(at: children, withIntermediateDirectories: true)
            for (file, data) in zip(files, contents) { try data.write(to: file) }
        }

        func prepareGroup() throws -> GeminiArchiveGroup {
            let records = SessionIndex().scan(home: home, sources: [.geminiCLI]).records
            let main = try XCTUnwrap(records.first { $0.canPrepareGeminiArchiveGroup })
            return try main.prepareGeminiArchiveGroup()
        }

        static func transcript(id: String, kind: String) -> Data {
            let hash = String(repeating: "a", count: 64)
            let timestamp = "2026-12-03T12:34:56.789Z"
            return Data("""
            {"sessionId":"\(id)","projectHash":"\(hash)","kind":"\(kind)","startTime":"\(timestamp)","lastUpdated":"\(timestamp)"}
            {"type":"user","content":"isolated test record \(id)"}

            """.utf8)
        }
    }

    private struct Fixture {
        let root: URL
        let destination: URL
        let restore: URL
        let source: URL
        let bytes = Data((0..<360_000).map { UInt8(truncatingIfNeeded: $0) })

        init() throws {
            let parent = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            root = parent.appendingPathComponent("AIStorageArchiveTests-\(UUID())", isDirectory: true)
            destination = root.appendingPathComponent("external", isDirectory: true)
            restore = root.appendingPathComponent("restored", isDirectory: true)
            source = root.appendingPathComponent("fixture.jsonl")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: restore, withIntermediateDirectories: false)
            try bytes.write(to: source)
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }

        func writeFile(name: String, bytes: Data) throws -> URL {
            let url = root.appendingPathComponent(name)
            try bytes.write(to: url)
            return url
        }
    }

    private struct TransferFixture {
        let root: URL
        let home: URL
        let destination: URL
        let source: URL
        let bytes: Data
        let modified = Date(timeIntervalSince1970: 1_700_000_000)

        init(fileExtension: String = "zip", archiveData: Data? = nil) throws {
            let parent = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            root = parent.appendingPathComponent("AIStorageArchiveTransferTests-\(UUID())", isDirectory: true)
            home = root.appendingPathComponent("Home", isDirectory: true)
            destination = root.appendingPathComponent("External", isDirectory: true)
            source = home.appendingPathComponent("Downloads/Conversation." + fileExtension)
            // An ordinary ZIP with one stored file, export.txt.
            bytes = try archiveData ?? XCTUnwrap(Data(base64Encoded: """
            UEsDBBQAAAAAAAAAIVB7oxTBKAAAACgAAAAKAAAAZXhwb3J0LnR4dElzb2xhdGVkIEFJIFN0b3JhZ2UgTWFwIGFyY2hpdmUgZml4dHVyZQpQSwECFAMUAAAAAAAAACFQe6MUwSgAAAAoAAAACgAAAAAAAAAAAAAAgAEAAAAAZXhwb3J0LnR4dFBLBQYAAAAAAQABADgAAABQAAAAAAA=
            """))
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: source)
            try FileManager.default.setAttributes([.posixPermissions: 0o644, .modificationDate: modified], ofItemAtPath: source.path)
        }

        func service(additionalMount: URL? = nil, isReady: @escaping @Sendable () -> Bool = { true }) -> ExternalArchive {
            ExternalArchive(
                isExternal: { url in
                    let onOriginalMount = url.pathComponents.starts(with: destination.pathComponents)
                    let onOtherMount = additionalMount.map { url.pathComponents.starts(with: $0.pathComponents) } == true
                    return (onOriginalMount || onOtherMount) && isReady()
                },
                usesDifferentVolume: { _, _ in true }, transferHome: home
            )
        }

        func writeExport(_ data: Data, at relativePath: String) throws -> URL {
            let file = home.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            return file
        }

        func assertExactArchive(at url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
            XCTAssertEqual(try Data(contentsOf: url), bytes, file: file, line: line)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o644, file: file, line: line)
            XCTAssertEqual(attributes[.modificationDate] as? Date, modified, file: file, line: line)
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
