import CryptoKit
import Darwin
import Foundation

enum OllamaReclaimEstimator {
    struct Tag: Equatable, Sendable {
        let name: String
        let digest: String
    }

    struct Estimate: Equatable, Sendable {
        let allocatedBytes: Int64
        let logicalBytes: Int64
        let exclusiveBlobCount: Int
        let selectedModelBlobDigest: String
        let snapshotFingerprint: String
    }

    enum Failure: Error, Equatable { case unavailable }

    private static let manifestLimit = 256 * 1024
    private static let readLimit = 8 * 1024 * 1024
    private static let tagLimit = 512
    private static let listingLimit = 8_192
    private static let protectedFlags = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND)
    private static let manifestMediaType = "application/vnd.docker.distribution.manifest.v2+json"
    private static let configMediaType = "application/vnd.docker.container.image.v1+json"
    private static let modelMediaType = "application/vnd.ollama.image.model"
    private static let layerMediaTypes: Set<String> = Set([
        "tensor", "json", "draft", "model", "projector", "adapter", "embed", "template",
        "system", "license", "params", "messages"
    ].map { "application/vnd.ollama.image." + $0 })
    private static let keyCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")
    private static let initialCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")
    private static let hexCharacters = CharacterSet(charactersIn: "0123456789abcdef")

    // The caller must bind this exact root to the verified daemon. This method neither talks
    // to the daemon nor reads model payloads. Uncertainty never produces a partial estimate.
    static func estimate(modelsRoot: URL, expectedTags: [Tag], selected: Tag) throws -> Estimate {
        guard modelsRoot.isFileURL, modelsRoot.host?.isEmpty != false,
              expectedTags.count <= tagLimit, expectedTags.contains(selected) else { throw Failure.unavailable }
        var expected: [String: String] = [:]
        let target = try tagKey(selected.name)
        for tag in expectedTags {
            let key = try tagKey(tag.name)
            let digest = try tagDigest(tag.digest)
            guard expected.updateValue(digest, forKey: key) == nil else { throw Failure.unavailable }
        }

        let firstRoot = try Directory.openRoot(modelsRoot)
        let first = try snapshot(firstRoot, selectedKey: target)
        guard first.tags == expected, let targetDigest = first.tags[target] else { throw Failure.unavailable }
        let blobDirectory = try firstRoot.child("blobs")
        var decoded: [String: Manifest] = [:]
        var readBytes = 0
        for digest in Set(first.tags.values).sorted() {
            try Task.checkCancellation()
            guard let stamp = first.blobs[digest], stamp.size > 0, stamp.size <= manifestLimit else { throw Failure.unavailable }
            readBytes += Int(stamp.size)
            guard readBytes <= readLimit else { throw Failure.unavailable }
            let manifest = try blobDirectory.read("sha256-" + digest, stamp: stamp)
            guard hexDigest(manifest) == digest else { throw Failure.unavailable }
            decoded[digest] = try decode(manifest)
        }

        var retained: Set<String> = []
        var exclusive: Set<String> = []
        var selectedModelDigest: String?
        for (key, digest) in first.tags {
            guard let manifest = decoded[digest] else { throw Failure.unavailable }
            var references: Set<String> = [digest]
            var models: Set<String> = []
            for descriptor in manifest.layers + [manifest.config] {
                let hash = try blobDigest(descriptor.digest)
                guard let stamp = first.blobs[hash], stamp.size == descriptor.size else { throw Failure.unavailable }
                references.insert(hash)
                if descriptor.mediaType == modelMediaType { models.insert(hash) }
            }
            if key == target {
                guard digest == targetDigest, manifest.format == "gguf", models.count == 1,
                      let model = models.first, let stamp = first.blobs[model], stamp.size > 0 else { throw Failure.unavailable }
                selectedModelDigest = model
                exclusive = references
            } else {
                retained.formUnion(references)
            }
        }
        guard let selectedModelDigest else { throw Failure.unavailable }
        exclusive.subtract(retained)

        var allocatedBytes: Int64 = 0
        var logicalBytes: Int64 = 0
        for digest in exclusive {
            guard let stamp = first.blobs[digest] else { throw Failure.unavailable }
            let (allocated, productOverflow) = stamp.blocks.multipliedReportingOverflow(by: 512)
            let (nextAllocated, sumOverflow) = allocatedBytes.addingReportingOverflow(allocated)
            let (nextLogical, logicalOverflow) = logicalBytes.addingReportingOverflow(stamp.size)
            guard !productOverflow, !sumOverflow, !logicalOverflow else { throw Failure.unavailable }
            allocatedBytes = nextAllocated
            logicalBytes = nextLogical
        }

        let secondRoot = try Directory.openRoot(modelsRoot)
        guard try snapshot(secondRoot, selectedKey: target) == first else { throw Failure.unavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let fingerprint = hexDigest(try encoder.encode(first))
        return Estimate(allocatedBytes: allocatedBytes, logicalBytes: logicalBytes, exclusiveBlobCount: exclusive.count,
                        selectedModelBlobDigest: selectedModelDigest, snapshotFingerprint: fingerprint)
    }

    private struct Snapshot: Codable, Equatable {
        let entries: [String: Stamp]
        let tags: [String: String]
        let blobs: [String: Stamp]
    }

    private static func snapshot(_ root: Directory, selectedKey: String) throws -> Snapshot {
        var budget = listingLimit
        let rootVersion = try root.version()
        let names = try root.names(budget: &budget)
        guard names.contains("blobs"), names.contains("manifests-v2"),
              Set(names).isSubset(of: ["blobs", "manifests-v2", "manifests", "metadata"]) else {
            throw Failure.unavailable
        }
        var entries: [String: Stamp] = ["": rootVersion]
        if names.contains("manifests") {
            let legacy = try root.child("manifests")
            let version = try legacy.version()
            guard try legacy.names(budget: &budget).isEmpty, try legacy.version() == version else { throw Failure.unavailable }
            entries["manifests"] = version
        }
        if names.contains("metadata") {
            // The vendor may maintain derived metadata, which is outside the estimate.
            entries["metadata"] = try root.child("metadata").version()
        }
        var tags: [String: String] = [:]
        try walkManifests(root.child("manifests-v2"), [], selectedKey: selectedKey,
                          budget: &budget, entries: &entries, tags: &tags)

        let blobDirectory = try root.child("blobs")
        let blobVersion = try blobDirectory.version()
        guard blobVersion.allowsChildRemoval else { throw Failure.unavailable }
        entries["blobs"] = blobVersion
        var blobs: [String: Stamp] = [:]
        for name in try blobDirectory.names(budget: &budget) {
            guard name.hasPrefix("sha256-") else { throw Failure.unavailable }
            let digest = try plainDigest(String(name.dropFirst(7)))
            let stamp = try blobDirectory.entry(name)
            guard stamp.kind == mode_t(S_IFREG), stamp.links == 1, stamp.owned,
                  stamp.device == blobVersion.device, stamp.size >= 0, stamp.blocks >= 0,
                  stamp.flags & protectedFlags == 0,
                  blobs.updateValue(stamp, forKey: digest) == nil else { throw Failure.unavailable }
        }
        guard try blobDirectory.version() == blobVersion, try root.version() == rootVersion else { throw Failure.unavailable }
        return Snapshot(entries: entries, tags: tags, blobs: blobs)
    }

    private static func walkManifests(_ directory: Directory, _ components: [String], selectedKey: String, budget: inout Int,
                                      entries: inout [String: Stamp], tags: inout [String: String]) throws {
        let version = try directory.version()
        let path = (["manifests-v2"] + components).joined(separator: "/")
        entries[path] = version
        for name in try directory.names(budget: &budget) {
            guard validComponent(name), !components.isEmpty || name == "ollama.com" else { throw Failure.unavailable }
            if components.count < 3 {
                try walkManifests(directory.child(name), components + [name], selectedKey: selectedKey,
                                  budget: &budget, entries: &entries, tags: &tags)
            } else {
                guard tags.count < tagLimit else { throw Failure.unavailable }
                let stamp = try directory.entry(name)
                guard stamp.kind == mode_t(S_IFLNK), stamp.links == 1, stamp.owner == geteuid(),
                      stamp.device == version.device,
                      stamp.flags & protectedFlags == 0 else {
                    throw Failure.unavailable
                }
                let target = try directory.link(name, expected: stamp)
                let prefix = "../../../../blobs/sha256-"
                guard target.hasPrefix(prefix) else { throw Failure.unavailable }
                let digest = try plainDigest(String(target.dropFirst(prefix.count)))
                let key = try tagKey(components.joined(separator: "/") + ":" + name)
                guard key != selectedKey || version.allowsChildRemoval else { throw Failure.unavailable }
                guard tags.updateValue(digest, forKey: key) == nil else { throw Failure.unavailable }
                entries[path + "/" + name] = stamp
            }
        }
        guard try directory.version() == version else { throw Failure.unavailable }
    }

    private struct Manifest: Decodable {
        let schemaVersion: Int
        let mediaType: String
        let config: Descriptor
        let layers: [Descriptor]
        let format: String?
    }

    private struct Descriptor: Decodable {
        let mediaType: String
        let digest: String
        let size: Int64
    }

    private static func decode(_ data: Data) throws -> Manifest {
        let manifest: Manifest
        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard let map = object as? [String: Any],
                  Set(map.keys).isSubset(of: ["schemaVersion", "mediaType", "config", "layers", "runner", "format"]),
                  let config = map["config"] as? [String: Any], let layers = map["layers"] as? [[String: Any]],
                  (1...512).contains(layers.count),
                  (layers + [config]).allSatisfy({ Set($0.keys).isSubset(of: ["mediaType", "digest", "size", "from", "name"]) }),
                  uniqueObjectKeys(data) else { throw Failure.unavailable }
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch { throw Failure.unavailable }
        guard manifest.schemaVersion == 2, manifest.mediaType == manifestMediaType,
              manifest.config.mediaType == configMediaType, manifest.config.size > 0,
              manifest.layers.allSatisfy({ layerMediaTypes.contains($0.mediaType) && $0.size >= 0 }) else {
            throw Failure.unavailable
        }
        return manifest
    }

    // Foundation validates JSON syntax separately. Reject repeated or escaped object keys
    // so the daemon’s case-insensitive decoder cannot see a different descriptor.
    private static func uniqueObjectKeys(_ data: Data) -> Bool {
        var keys: [Set<String>?] = []
        let bytes = Array(data)
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 123: keys.append([])
            case 91: keys.append(nil)
            case 125, 93:
                guard !keys.isEmpty else { return false }
                keys.removeLast()
            case 34:
                let start = index + 1
                var escaped = false
                index += 1
                while index < bytes.count, bytes[index] != 34 {
                    if bytes[index] == 92 {
                        escaped = true
                        index += 1
                    }
                    index += 1
                }
                guard index < bytes.count else { return false }
                var next = index + 1
                while next < bytes.count, [9, 10, 13, 32].contains(bytes[next]) { next += 1 }
                if next < bytes.count, bytes[next] == 58 {
                    guard !escaped, let last = keys.last ?? nil,
                          let key = String(bytes: bytes[start..<index], encoding: .ascii),
                          !last.contains(key.lowercased()) else { return false }
                    keys[keys.count - 1]?.insert(key.lowercased())
                }
            default: break
            }
            if keys.count > 5 { return false }
            index += 1
        }
        return keys.isEmpty
    }

    private static func validComponent(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count), let first = value.unicodeScalars.first,
              initialCharacters.contains(first) else { return false }
        return value.unicodeScalars.allSatisfy(keyCharacters.contains)
    }

    private static func tagKey(_ raw: String) throws -> String {
        guard raw.utf8.count <= 520 else { throw Failure.unavailable }
        let pieces = raw.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(pieces.count), let modelTag = pieces.last else { throw Failure.unavailable }
        let host = pieces.count == 3 ? pieces[0].lowercased() : "ollama.com"
        let namespace = pieces.count >= 2 ? pieces[pieces.count - 2] : "library"
        let pair = modelTag.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (host == "ollama.com" || host == "registry.ollama.ai"), pair.count == 2,
              validComponent(namespace), pair.allSatisfy(validComponent) else { throw Failure.unavailable }
        return "\(namespace.lowercased())/\(pair[0].lowercased()):\(pair[1].lowercased())"
    }

    private static func tagDigest(_ value: String) throws -> String {
        try value.hasPrefix("sha256:") ? blobDigest(value) : plainDigest(value)
    }

    private static func blobDigest(_ value: String) throws -> String {
        guard value.hasPrefix("sha256:") else { throw Failure.unavailable }
        return try plainDigest(String(value.dropFirst(7)))
    }

    private static func plainDigest(_ value: String) throws -> String {
        guard value.utf8.count == 64, value.unicodeScalars.allSatisfy(hexCharacters.contains) else { throw Failure.unavailable }
        return value
    }

    private static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct Stamp: Codable, Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let owner: uid_t
        let group: gid_t
        let links: nlink_t
        let flags: UInt32
        let size: Int64
        let blocks: Int64
        let modification: [Int]
        let change: [Int]
        let creation: [Int]

        init(_ file: stat) {
            device = file.st_dev
            inode = file.st_ino
            mode = file.st_mode
            owner = file.st_uid
            group = file.st_gid
            links = file.st_nlink
            flags = file.st_flags
            size = file.st_size
            blocks = file.st_blocks
            modification = [file.st_mtimespec.tv_sec, file.st_mtimespec.tv_nsec]
            change = [file.st_ctimespec.tv_sec, file.st_ctimespec.tv_nsec]
            creation = [file.st_birthtimespec.tv_sec, file.st_birthtimespec.tv_nsec]
        }

        var kind: mode_t { mode & mode_t(S_IFMT) }
        var owned: Bool { owner == geteuid() && mode & 0o022 == 0 }
        var allowsChildRemoval: Bool { mode & 0o300 == 0o300 && flags & protectedFlags == 0 }
    }

    private final class Directory {
        private static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        private let fd: Int32

        private init(_ fd: Int32) { self.fd = fd }
        deinit { close(fd) }

        static func openRoot(_ url: URL) throws -> Directory {
            let path = url.path
            let components = path.split(separator: "/").map(String.init)
            guard path.hasPrefix("/"), (3...64).contains(components.count), components.suffix(2) == [".ollama", "models"],
                  components.allSatisfy({ !$0.utf8.contains(0) && $0 != "." && $0 != ".." && $0.utf8.count <= Int(NAME_MAX) }) else {
                throw Failure.unavailable
            }
            let fd = open("/", flags)
            guard fd >= 0 else { throw Failure.unavailable }
            var directory = Directory(fd)
            for name in components {
                let next = openat(directory.fd, name, flags)
                guard next >= 0 else { throw Failure.unavailable }
                directory = Directory(next)
            }
            var fileSystem = statfs()
            guard try directory.version().owned, fstatfs(directory.fd, &fileSystem) == 0,
                  fileSystem.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Failure.unavailable }
            return directory
        }

        func version() throws -> Stamp {
            var file = stat()
            guard fstat(fd, &file) == 0 else { throw Failure.unavailable }
            return Stamp(file)
        }

        func entry(_ name: String) throws -> Stamp {
            var file = stat()
            guard fstatat(fd, name, &file, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.unavailable }
            return Stamp(file)
        }

        func child(_ name: String) throws -> Directory {
            let expected = try entry(name)
            guard expected.kind == mode_t(S_IFDIR), expected.owned, expected.device == (try version()).device else {
                throw Failure.unavailable
            }
            let child = openat(fd, name, Self.flags)
            guard child >= 0 else { throw Failure.unavailable }
            let directory = Directory(child)
            guard try directory.version() == expected else { throw Failure.unavailable }
            return directory
        }

        func names(budget: inout Int) throws -> [String] {
            let listing = openat(fd, ".", Self.flags)
            guard listing >= 0 else { throw Failure.unavailable }
            guard let stream = fdopendir(listing) else {
                close(listing)
                throw Failure.unavailable
            }
            defer { closedir(stream) }
            var names: [String] = []
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { throw Failure.unavailable }
                    return names.sorted()
                }
                let count = Int(entry.pointee.d_namlen)
                guard (1...Int(NAME_MAX)).contains(count), let name = withUnsafePointer(to: &entry.pointee.d_name, {
                    $0.withMemoryRebound(to: UInt8.self, capacity: count) {
                        String(bytes: UnsafeBufferPointer(start: $0, count: count), encoding: .utf8)
                    }
                }) else { throw Failure.unavailable }
                if name == "." || name == ".." { continue }
                guard budget > 0 else { throw Failure.unavailable }
                budget -= 1
                names.append(name)
            }
        }

        func link(_ name: String, expected: Stamp) throws -> String {
            var buffer = [UInt8](repeating: 0, count: 128)
            let count = buffer.withUnsafeMutableBytes { readlinkat(fd, name, $0.baseAddress, $0.count) }
            guard count > 0, count < buffer.count, let value = String(bytes: buffer.prefix(count), encoding: .ascii),
                  try entry(name) == expected else { throw Failure.unavailable }
            return value
        }

        func read(_ name: String, stamp: Stamp) throws -> Data {
            let file = openat(fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard file >= 0 else { throw Failure.unavailable }
            defer { close(file) }
            var current = stat()
            guard fstat(file, &current) == 0, Stamp(current) == stamp else { throw Failure.unavailable }
            var data = Data(count: Int(stamp.size))
            try data.withUnsafeMutableBytes { target in
                var count = 0
                while count < target.count {
                    try Task.checkCancellation()
                    let result = pread(file, target.baseAddress?.advanced(by: count), target.count - count, off_t(count))
                    if result < 0, errno == EINTR { continue }
                    guard result > 0 else { throw Failure.unavailable }
                    count += result
                }
            }
            guard fstat(file, &current) == 0, Stamp(current) == stamp, try entry(name) == stamp else { throw Failure.unavailable }
            return data
        }
    }
}
