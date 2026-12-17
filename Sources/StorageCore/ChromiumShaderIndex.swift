import Foundation

enum ChromiumShaderIndex {
    // Chromium net/disk_cache/blockfile: disk_format.h, disk_format_base.h, and addr.h.
    static let entryPrefixSize = 96
    private static let indexHeaderSize = 368
    private static let minimumTableCount = 65_536
    private static let maximumTableCount = 1_048_576
    static let maximumIndexSize = indexHeaderSize + maximumTableCount * 4
    static let blockHeaderSize: Int64 = 8_192
    static let blockHeaderPrefixSize = 60
    private static let maximumBlockCount = 64_896
    private static let blockSizes = [36, 256, 1_024, 4_096]
    static let blockFileNames = blockSizes.indices.map { "data_\($0)" }
    private static let entryBlockSize = blockSizes[1]
    private static let maximumInternalPayload = 16_384
    private static let maximumExternalFileNumber: UInt32 = 0x00FF_FFFF

    static func physicalBlockCount(header: Data, fileIndex: Int, fileSize: Int64) throws -> Int {
        guard blockSizes.indices.contains(fileIndex), header.count >= blockHeaderPrefixSize else {
            throw LiveCleanupError.unsafeContents
        }
        return try header.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let width = blockSizes[fileIndex]
            let entryCount = Int(word(bytes, 16))
            let physicalBlocks = Int(word(bytes, 20))
            // The upper half of the file index word names the next linked block file.
            guard word(bytes, 0) == 0xC104_CAC3, word(bytes, 4) == 0x0002_0000,
                  word(bytes, 8) == UInt32(fileIndex), word(bytes, 12) == UInt32(width) else {
                throw LiveCleanupError.unsafeContents
            }
            guard word(bytes, 56) == 0 else { throw LiveCleanupError.cacheInUse }
            guard entryCount <= physicalBlocks, physicalBlocks <= maximumBlockCount,
                  fileSize == blockHeaderSize + Int64(width) * Int64(physicalBlocks) else {
                throw LiveCleanupError.unsafeContents
            }
            return physicalBlocks
        }
    }

    // File existence, identity, and on-disk lengths are checked by the caller against this exact map.
    static func externalFiles(index: Data, blockCounts: [Int], readEntry: (Int64) throws -> Data) throws -> [String: Int64] {
        guard index.count >= indexHeaderSize, index.count <= maximumIndexSize,
              blockCounts.count == blockSizes.count,
              blockCounts.allSatisfy({ (0...maximumBlockCount).contains($0) }) else {
            throw LiveCleanupError.unsafeContents
        }

        return try index.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let entryCount = Int(word(bytes, 8))
            let lastFile = word(bytes, 16)
            let tableCount = Int(word(bytes, 28))
            guard word(bytes, 0) == 0xC103_CAC3, word(bytes, 4) == 0x0003_0000,
                  word(bytes, 32) == 0, word(bytes, 56) == 0,
                  word(bytes, 52) & 0x8000_0000 == 0,
                  entryCount <= blockCounts[1], lastFile <= 0x0FFF_FFFF,
                  (minimumTableCount...maximumTableCount).contains(tableCount), tableCount.nonzeroBitCount == 1,
                  bytes.count == indexHeaderSize + tableCount * 4 else {
                throw LiveCleanupError.unsafeContents
            }

            var externalFiles: [String: Int64] = [:]
            var occupiedBlocks: Set<Int> = []
            let statsAddress = word(bytes, 24)
            if statsAddress != 0 {
                let stats = try BlockAddress(statsAddress, blockCounts: blockCounts)
                guard stats.selector != 0 else { throw LiveCleanupError.unsafeContents }
                try stats.claim(in: &occupiedBlocks)
            }
            var visited = 0
            let hashMask = UInt32(tableCount - 1)
            for bucket in 0..<tableCount {
                var address = word(bytes, indexHeaderSize + bucket * 4)
                while address != 0 {
                    let block = try BlockAddress(address, expectedSelector: 1, blockCounts: blockCounts)
                    guard visited < entryCount else { throw LiveCleanupError.unsafeContents }
                    // Claim the full range, so aliasing an interior block also fails.
                    try block.claim(in: &occupiedBlocks)
                    visited += 1
                    let prefix = try readEntry(blockHeaderSize + Int64(block.start * entryBlockSize))
                    guard prefix.count == entryPrefixSize else { throw LiveCleanupError.unsafeContents }
                    address = try prefix.withUnsafeBytes { (entry: UnsafeRawBufferPointer) in
                        let keyLength = Int(word(entry, 32))
                        let keyCapacity = block.count * entryBlockSize - entryPrefixSize - 1
                        guard word(entry, 0) & hashMask == UInt32(bucket),
                              word(entry, 20) == 0, word(entry, 36) == 0, word(entry, 72) == 0,
                              keyLength > 0, keyLength <= keyCapacity, keyLength > keyCapacity - entryBlockSize else {
                            throw LiveCleanupError.unsafeContents
                        }
                        let ranking = try BlockAddress(word(entry, 8), expectedSelector: 0, blockCounts: blockCounts)
                        guard ranking.count == 1 else { throw LiveCleanupError.unsafeContents }
                        try ranking.claim(in: &occupiedBlocks)

                        // GpuDiskCache stores shader blobs in stream 1 and does not use sparse data or external keys.
                        for stream in [0, 2, 3] {
                            guard word(entry, 40 + 4 * stream) == 0, word(entry, 56 + 4 * stream) == 0 else {
                                throw LiveCleanupError.unsafeContents
                            }
                        }
                        let payloadAddress = word(entry, 60)
                        let payloadSize = Int32(bitPattern: word(entry, 44))
                        if payloadSize > maximumInternalPayload {
                            let number = payloadAddress & 0x0FFF_FFFF
                            guard payloadAddress >> 28 == 8, number > 0,
                                  number <= maximumExternalFileNumber, number <= lastFile,
                                  externalFiles.updateValue(Int64(payloadSize), forKey: String(format: "f_%06x", number)) == nil else {
                                throw LiveCleanupError.unsafeContents
                            }
                        } else if payloadSize > 0 {
                            let payload = try BlockAddress(payloadAddress, blockCounts: blockCounts)
                            guard payload.selector != 0, payloadSize <= payload.capacity else {
                                throw LiveCleanupError.unsafeContents
                            }
                            try payload.claim(in: &occupiedBlocks)
                        } else if payloadSize != 0 || payloadAddress != 0 {
                            throw LiveCleanupError.unsafeContents
                        }
                        return word(entry, 4)
                    }
                }
            }
            guard visited == entryCount else { throw LiveCleanupError.unsafeContents }
            return externalFiles
        }
    }

    private struct BlockAddress {
        let selector: Int
        let start: Int
        let count: Int

        var capacity: Int32 { Int32(count * blockSizes[selector]) }

        init(_ value: UInt32, expectedSelector: Int? = nil, blockCounts: [Int]) throws {
            selector = Int((value >> 16) & 0xFF)
            start = Int(value & 0xFFFF)
            count = Int((value >> 24) & 3) + 1
            guard value & 0x8C00_0000 == 0x8000_0000, selector <= 3,
                  expectedSelector == nil || selector == expectedSelector,
                  Int((value >> 28) & 7) == selector + 1,
                  start + count <= blockCounts[selector] else {
                throw LiveCleanupError.unsafeContents
            }
        }

        func claim(in occupied: inout Set<Int>) throws {
            let first = (selector << 16) + start
            for block in first..<(first + count) {
                guard occupied.insert(block).inserted else { throw LiveCleanupError.unsafeContents }
            }
        }
    }

    private static func word(_ bytes: UnsafeRawBufferPointer, _ offset: Int) -> UInt32 {
        UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }
}
