import Foundation
import XCTest
@testable import StorageCore

final class ChromiumShaderIndexTests: XCTestCase {
    func testResolvesOnlyShaderExternalFilesAndReadsEntryPrefixesInOrder() throws {
        var fixture = Fixture()
        fixture.index.put(2, at: 8)
        fixture.setBucket(17, to: Fixture.address(2, blocks: 2))
        fixture.setEntry(2, hash: 0xABCD_0011, ranking: 1, next: Fixture.address(4),
                         keyLength: 170, payload: 0x8000_0010, payloadSize: 68_116)
        fixture.setEntry(4, hash: 0x1234_0011, ranking: 2, payload: 0xB002_0000, payloadSize: 512)

        var reads: [Int64] = []
        let external = try ChromiumShaderIndex.externalFiles(index: fixture.index, blockCounts: fixture.blockCounts) { offset in
            reads.append(offset)
            return try XCTUnwrap(fixture.entries[offset])
        }
        XCTAssertEqual(external, ["f_000010": 68_116])
        XCTAssertEqual(reads, [8_704, 9_216])
    }

    func testEmptyCacheDoesNotReadEntryFile() throws {
        let fixture = Fixture()
        XCTAssertEqual(try ChromiumShaderIndex.externalFiles(index: fixture.index, blockCounts: [0, 0, 0, 0]) { _ in
            XCTFail("An empty cache should not read an entry.")
            return Data()
        }, [:])
    }

    func testRejectsInvalidHeaderLengthsAndCacheState() {
        let valid = Fixture()
        let mutations: [(Int, UInt32)] = [(0, 1), (4, 0x0002_0000), (8, .max), (28, 0), (28, 65_537),
                                         (28, 131_072), (32, 1), (52, 0x8000_0000), (56, 1)]
        for (offset, value) in mutations {
            var malformed = valid
            malformed.index.put(value, at: offset)
            assertUnsafe(malformed, "Index offset \(offset)")
        }
        var truncated = valid
        truncated.index.removeLast()
        assertUnsafe(truncated, "Truncated table")
        var padded = valid
        padded.index.append(0)
        assertUnsafe(padded, "Extra index byte")
        var invalidBlockCounts = valid
        invalidBlockCounts.blockCounts.removeLast()
        assertUnsafe(invalidBlockCounts, "Missing capacity for one block file")
        invalidBlockCounts.blockCounts = [32, 32, 32, 64_897]
        assertUnsafe(invalidBlockCounts, "Block file exceeds format capacity")
    }

    func testPhysicalBlockHeadersRequireTheExactFileLengthAndCapacity() throws {
        for (index, width) in [36, 256, 1_024, 4_096].enumerated() {
            var header = Data(count: ChromiumShaderIndex.blockHeaderPrefixSize)
            header.put(0xC104_CAC3, at: 0)
            header.put(0x0002_0000, at: 4)
            header.put(UInt32(index), at: 8)
            header.put(UInt32(width), at: 12)
            header.put(3, at: 16)
            header.put(32, at: 20)
            let fileSize = ChromiumShaderIndex.blockHeaderSize + Int64(width) * 32
            func count(_ bytes: Data, size: Int64? = nil) throws -> Int {
                try ChromiumShaderIndex.physicalBlockCount(header: bytes, fileIndex: index, fileSize: size ?? fileSize)
            }
            XCTAssertEqual(try count(header), 32)
            XCTAssertThrowsError(try count(header, size: fileSize - 1))
            XCTAssertThrowsError(try count(header, size: fileSize + Int64(width)))
            XCTAssertThrowsError(try count(header, size: Int64(header.count)))
            for (offset, value) in [(8, UInt32(index) | 0x0004_0000), (12, 1), (16, 33), (20, 64_897)] {
                var invalid = header
                invalid.put(value, at: offset)
                XCTAssertThrowsError(try count(invalid)) { error in
                    guard case LiveCleanupError.unsafeContents = error else { return XCTFail("Unexpected error \(error)") }
                }
            }
            var busy = header
            busy.put(1, at: 56)
            XCTAssertThrowsError(try count(busy)) { error in
                guard case LiveCleanupError.cacheInUse = error else { return XCTFail("Unexpected error \(error)") }
            }
        }
    }

    func testRejectsOutOfBoundsOverlappingAndCyclicEntryChains() {
        let valid = Fixture.withExternalEntry()
        let addresses: [UInt32] = [0xA002_0002, 0xA401_0002, 0x2001_0002, 0x8000_0002, Fixture.address(32)]
        for address in addresses {
            var malformed = valid
            malformed.setBucket(7, to: address)
            assertUnsafe(malformed, "Malformed bucket address \(address)")
        }
        for address in [Fixture.address(2, blocks: 2), Fixture.address(3)] {
            var malformed = valid
            malformed.index.put(2, at: 8)
            malformed.editEntry(2, offset: 4, value: address)
            assertUnsafe(malformed, "Entry cycle or overlapping allocation \(address)")
        }
        var duplicated = valid
        duplicated.index.put(2, at: 8)
        duplicated.setBucket(8, to: Fixture.address(2, blocks: 2))
        assertUnsafe(duplicated, "Two buckets claimed one entry")
        var absent = valid
        absent.index.put(2, at: 8)
        assertUnsafe(absent, "Index count exceeds observed entries")
        var short = valid
        short.entries[Fixture.offset(2)] = Data(count: 95)
        assertUnsafe(short, "Truncated entry prefix")
    }

    func testRejectsWrongHashInactiveEntryExternalKeysAndNonShaderStreams() {
        let valid = Fixture.withExternalEntry()
        let mutations: [(Int, UInt32)] = [(0, 6), (20, 1), (20, 2), (32, 159), (36, 0x8000_0001),
                                         (72, 1), (40, 1), (64, 0x8000_0002), (44, .max),
                                         (44, 0), (44, 16_384), (60, 0), (60, 0x8000_0000),
                                         (60, 0x8100_0000), (60, 0x8000_0011)]
        for (offset, value) in mutations {
            var malformed = valid
            malformed.editEntry(2, offset: offset, value: value)
            assertUnsafe(malformed, "Invalid entry offset \(offset) value \(value)")
        }
        var duplicate = valid
        duplicate.index.put(2, at: 8)
        duplicate.setBucket(8, to: Fixture.address(4))
        duplicate.setEntry(4, hash: 8, ranking: 2, payload: 0x8000_0010, payloadSize: 68_000)
        assertUnsafe(duplicate, "Two active entries referenced the same external file")
    }

    func testRejectsRankingStatisticsAndPayloadOutsideTheirPhysicalBlockFiles() {
        var ranking = Fixture.withExternalEntry()
        ranking.blockCounts[0] = 1
        assertUnsafe(ranking, "Ranking references a block beyond data_0")

        var statistics = Fixture.withExternalEntry()
        statistics.index.put(0xB002_0008, at: 24)
        statistics.blockCounts[2] = 8
        assertUnsafe(statistics, "Statistics reference a block beyond data_2")

        var payload = Fixture.withExternalEntry()
        payload.editEntry(2, offset: 44, value: 8_192)
        payload.editEntry(2, offset: 60, value: 0xC103_0000)
        payload.blockCounts[3] = 1
        assertUnsafe(payload, "Internal payload spans a block beyond data_3")
    }

    private func assertUnsafe(_ fixture: Fixture, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ChromiumShaderIndex.externalFiles(index: fixture.index, blockCounts: fixture.blockCounts) {
            try XCTUnwrap(fixture.entries[$0])
        }, message, file: file, line: line) { error in
            guard case LiveCleanupError.unsafeContents = error else {
                XCTFail("Expected unsafe contents for \(message), got \(error)", file: file, line: line)
                return
            }
        }
    }

    private struct Fixture {
        var index = Data(count: 368 + 65_536 * 4)
        var blockCounts = [32, 32, 32, 32]
        var entries: [Int64: Data] = [:]

        init() {
            index.put(0xC103_CAC3, at: 0)
            index.put(0x0003_0000, at: 4)
            index.put(0x10, at: 16)
            index.put(65_536, at: 28)
        }

        static func withExternalEntry() -> Self {
            var fixture = Self()
            fixture.index.put(1, at: 8)
            fixture.setBucket(7, to: address(2, blocks: 2))
            fixture.setEntry(2, hash: 7, ranking: 1, keyLength: 170, payload: 0x8000_0010, payloadSize: 68_116)
            return fixture
        }

        static func offset(_ block: Int) -> Int64 { ChromiumShaderIndex.blockHeaderSize + Int64(block) * 256 }

        static func address(_ block: Int, blocks: UInt32 = 1) -> UInt32 {
            0xA001_0000 | ((blocks - 1) << 24) | UInt32(block)
        }

        mutating func setBucket(_ bucket: Int, to address: UInt32) {
            index.put(address, at: 368 + bucket * 4)
        }

        mutating func setEntry(_ block: Int, hash: UInt32, ranking: UInt32, next: UInt32 = 0,
                               keyLength: UInt32 = 24, payload: UInt32, payloadSize: UInt32) {
            var data = Data(count: 96)
            data.put(hash, at: 0)
            data.put(next, at: 4)
            data.put(0x9000_0000 | ranking, at: 8)
            data.put(keyLength, at: 32)
            data.put(payloadSize, at: 44)
            data.put(payload, at: 60)
            entries[Self.offset(block)] = data
        }

        mutating func editEntry(_ block: Int, offset: Int, value: UInt32) {
            entries[Self.offset(block)]?.put(value, at: offset)
        }
    }
}

private extension Data {
    mutating func put(_ value: UInt32, at offset: Int) {
        var word = value.littleEndian
        Swift.withUnsafeBytes(of: &word) { replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
}
