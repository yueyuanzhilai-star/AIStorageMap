import Darwin
import Foundation
import Security

struct OllamaDaemonIdentity: Equatable, Sendable {
    static let verifiedVersion = "0.40.19"
    static let versionPolicy = VersionCompatibility(baseline: SemanticVersion(0, 40, 19), maxMajorExclusive: 1)

    static func isSupportedVersion(_ raw: String) -> Bool {
        versionPolicy.matches(raw)
    }
    private static let port: UInt16 = 11_434
    private static let loopback = inet_addr("127.0.0.1")
    private static let ioTimeout: UInt64 = 1_500_000_000
    private static let identityRequirement = #"anchor apple generic and identifier "ai.ollama.ollama" and certificate leaf[subject.OU] = "3MU9H2V9Y9""#

    let pid: pid_t
    let startedSeconds: UInt64
    let startedMicroseconds: UInt64

    static func verifyLocalListener() async throws -> Self {
        try await verifyListener(port: port)
    }

    static func remove(tag: String, peer: Self) async throws {
        try await remove(tag: tag, peer: peer, port: port)
    }

    static func verifyListener(port: UInt16) async throws -> Self {
        try await background {
            let uid = geteuid()
            let size = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
            guard size > 0, size < 262_144 else { throw OllamaRemovalError.unverifiedService }
            var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 64)
            let available = pids.withUnsafeMutableBytes {
                proc_listpids(UInt32(PROC_UID_ONLY), uid, $0.baseAddress, Int32($0.count))
            }
            guard available > 0, available < pids.count * MemoryLayout<pid_t>.stride else {
                throw OllamaRemovalError.unverifiedService
            }
            for pid in pids.prefix(Int(available) / MemoryLayout<pid_t>.stride) where pid > 0 {
                try Task.checkCancellation()
                var path = [CChar](repeating: 0, count: 4_096)
                let read = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
                guard read > 0, String(cString: path).hasSuffix("/ollama"), let owner = process(pid) else { continue }
                guard socketExists(pid: pid, port: port), hasPublisher(pid: pid), process(pid) == owner else { continue }
                return owner
            }
            throw OllamaRemovalError.unverifiedService
        }
    }

    enum ReclaimRead: Sendable {
        case version, tags, show(String)

        var route: (method: String, path: String) {
            switch self {
            case .version: ("GET", "/api/version")
            case .tags: ("GET", "/api/tags")
            case .show: ("POST", "/api/show")
            }
        }

        func body() throws -> Data {
            if case let .show(name) = self {
                // The pinned API's source suffix keeps this metadata request local.
                return try JSONEncoder().encode(["model": name + ":local"])
            }
            return Data()
        }
    }

    static func reclaimRead(_ endpoint: ReclaimRead, peer: Self) async throws -> Data {
        try await reclaimRead(endpoint, peer: peer, port: port)
    }

    static func reclaimRead(_ endpoint: ReclaimRead, peer: Self, port: UInt16) async throws -> Data {
        let body = try endpoint.body()
        let route = endpoint.route
        return try await withVerifiedConnection(peer: peer, port: port) { descriptor in
            // A close-delimited HTTP/1.0 response supports one bounded JSON read without
            // enabling redirects, proxies, credentials, or chunk decoding.
            let headers = [
                "\(route.method) \(route.path) HTTP/1.0", "Host: 127.0.0.1:\(port)", "Accept: application/json",
                "Content-Type: application/json", "Content-Length: \(body.count)", "Connection: close", "", ""
            ].joined(separator: "\r\n")
            var request = Data(headers.utf8)
            request.append(body)
            try sendRequest(request, on: descriptor)
            return try parseReadResponse(receiveReadResponse(on: descriptor))
        }
    }

    static func remove(tag: String, peer: Self, port: UInt16) async throws {
        let body = try JSONEncoder().encode(["model": tag])
        try await withVerifiedConnection(peer: peer, port: port) { descriptor in
            let headers = [
                "DELETE /api/delete HTTP/1.1", "Host: 127.0.0.1:\(port)", "Content-Type: application/json",
                "Content-Length: \(body.count)", "Connection: close", "", ""
            ].joined(separator: "\r\n")
            var request = Data(headers.utf8)
            request.append(body)
            try sendRequest(request, on: descriptor)
            try checkResponse(on: descriptor)
        }
    }

    /// Connect before sending, then check the server's accepted socket against our exact
    /// address pair. A different process that acquires the listening port cannot receive the request.
    private static func withVerifiedConnection<Value: Sendable>(
        peer: Self, port: UInt16, _ action: @escaping @Sendable (Int32) throws -> Value
    ) async throws -> Value {
        try await background {
            guard process(peer.pid) == peer, hasPublisher(pid: peer.pid) else {
                throw OllamaRemovalError.unverifiedService
            }
            let descriptor = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard descriptor >= 0 else { throw OllamaRemovalError.unverifiedService }
            defer { close(descriptor) }
            let clientPort = try connectLocal(descriptor, port: port)
            let acceptDeadline = DispatchTime.now().uptimeNanoseconds + 350_000_000
            while !socketExists(pid: peer.pid, port: port, clientPort: clientPort) {
                try Task.checkCancellation()
                guard DispatchTime.now().uptimeNanoseconds < acceptDeadline, process(peer.pid) == peer else {
                    throw OllamaRemovalError.unverifiedService
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            try Task.checkCancellation()
            guard process(peer.pid) == peer, hasPublisher(pid: peer.pid) else {
                throw OllamaRemovalError.unverifiedService
            }
            return try action(descriptor)
        }
    }

    private static func background<Value: Sendable>(
        _ operation: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        let task = Task.detached(priority: .utility, operation: operation)
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    private static func process(_ pid: pid_t) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == geteuid(), info.pbi_ruid == geteuid(),
              info.pbi_start_tvsec > 0 else { return nil }
        return Self(pid: pid, startedSeconds: info.pbi_start_tvsec, startedMicroseconds: info.pbi_start_tvusec)
    }

    private static func hasPublisher(pid: pid_t) -> Bool {
        var code: SecCode?
        var requirement: SecRequirement?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        return SecRequirementCreateWithString(identityRequirement as CFString, [], &requirement) == errSecSuccess &&
            SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess &&
            code.map { SecCodeCheckValidity($0, [], requirement) == errSecSuccess } == true
    }

    private static func socketExists(pid: pid_t, port: UInt16, clientPort: UInt16? = nil) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0, size < 262_144 else { return false }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 64)
        let bytes = descriptors.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0, bytes < descriptors.count * stride, Int(bytes) % stride == 0 else { return false }
        for item in descriptors.prefix(Int(bytes) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let capacity = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDSOCKETINFO, &info, capacity) == capacity,
                  info.psi.soi_family == AF_INET, info.psi.soi_protocol == IPPROTO_TCP else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            let address = tcp.tcpsi_ini
            guard address.insi_lport == Int32(port.bigEndian), address.insi_laddr.ina_46.i46a_addr4.s_addr == loopback else {
                continue
            }
            if let clientPort {
                if tcp.tcpsi_state == TSI_S_ESTABLISHED, address.insi_fport == Int32(clientPort.bigEndian),
                   address.insi_faddr.ina_46.i46a_addr4.s_addr == loopback { return true }
            } else if tcp.tcpsi_state == TSI_S_LISTEN {
                return true
            }
        }
        return false
    }

    private static func connectLocal(_ descriptor: Int32, port: UInt16) throws -> UInt16 {
        var suppressSIGPIPE: Int32 = 1
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &suppressSIGPIPE, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw OllamaRemovalError.unverifiedService
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: loopback)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) }
        }
        if result != 0 {
            guard errno == EINPROGRESS || errno == EINTR,
                  wait(descriptor, for: POLLOUT, until: DispatchTime.now().uptimeNanoseconds + ioTimeout) else {
                throw OllamaRemovalError.unverifiedService
            }
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else {
                throw OllamaRemovalError.unverifiedService
            }
        }
        var local = sockaddr_in()
        let bound = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard bound == 0, local.sin_addr.s_addr == loopback, local.sin_port != 0 else {
            throw OllamaRemovalError.unverifiedService
        }
        return UInt16(bigEndian: local.sin_port)
    }

    private static func sendRequest(_ data: Data, on descriptor: Int32) throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + ioTimeout
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { throw OllamaRemovalError.unconfirmed }
            var sent = 0
            while sent < buffer.count {
                try Task.checkCancellation()
                guard wait(descriptor, for: POLLOUT, until: deadline) else { throw OllamaRemovalError.unconfirmed }
                let wrote = send(descriptor, base.advanced(by: sent), buffer.count - sent, 0)
                if wrote < 0, errno == EAGAIN || errno == EINTR { continue }
                guard wrote > 0 else { throw OllamaRemovalError.unconfirmed }
                sent += wrote
            }
        }
    }

    private static let readBodyLimit = 1024 * 1024
    private static let readHeaderLimit = 8 * 1024

    private static func receiveReadResponse(on descriptor: Int32) throws -> Data {
        let deadline = DispatchTime.now().uptimeNanoseconds + ioTimeout
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 8 * 1024)
        while wait(descriptor, for: POLLIN | POLLHUP, until: deadline) {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, 0) }
            if count < 0, errno == EAGAIN || errno == EINTR { continue }
            if count == 0 { return bytes }
            guard count > 0, bytes.count <= readBodyLimit + readHeaderLimit - count else {
                throw OllamaReclaimEstimator.Failure.unavailable
            }
            bytes.append(contentsOf: buffer.prefix(count))
        }
        throw OllamaReclaimEstimator.Failure.unavailable
    }

    static func parseReadResponse(_ bytes: Data) throws -> Data {
        let separator = Data([13, 10, 13, 10])
        guard let split = bytes.range(of: separator), split.upperBound - bytes.startIndex <= readHeaderLimit,
              let header = String(data: bytes[..<split.lowerBound], encoding: .ascii) else {
            throw OllamaReclaimEstimator.Failure.unavailable
        }
        let lines = header.components(separatedBy: "\r\n")
        guard let status = lines.first, status.hasPrefix("HTTP/1.0 200 ") || status.hasPrefix("HTTP/1.1 200 ") else {
            throw OllamaReclaimEstimator.Failure.unavailable
        }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw OllamaReclaimEstimator.Failure.unavailable }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["content-length", "content-type", "transfer-encoding", "content-encoding"].contains(name) {
                guard fields.updateValue(value, forKey: name) == nil else { throw OllamaReclaimEstimator.Failure.unavailable }
            }
        }
        let body = bytes[split.upperBound...]
        guard body.count > 0, body.count <= readBodyLimit,
              fields["transfer-encoding"] == nil, fields["content-encoding"] == nil,
              let type = fields["content-type"]?.split(separator: ";", maxSplits: 1).first,
              type.lowercased() == "application/json" else { throw OllamaReclaimEstimator.Failure.unavailable }
        if let length = fields["content-length"] {
            guard length.utf8.allSatisfy({ (48...57).contains($0) }), Int(length) == body.count else {
                throw OllamaReclaimEstimator.Failure.unavailable
            }
        }
        return Data(body)
    }

    private static func checkResponse(on descriptor: Int32) throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + ioTimeout
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 128)
        while bytes.count < 1_024, wait(descriptor, for: POLLIN, until: deadline) {
            let count = buffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, 0) }
            if count < 0, errno == EAGAIN || errno == EINTR { continue }
            guard count > 0 else { break }
            bytes.append(contentsOf: buffer.prefix(count))
            if let lineEnd = bytes.range(of: Data([13, 10])) {
                let response = String(decoding: bytes[..<lineEnd.lowerBound], as: UTF8.self)
                guard response.hasPrefix("HTTP/1.1 200 ") || response.hasPrefix("HTTP/1.0 200 ") else {
                    throw OllamaRemovalError.unconfirmed
                }
                return
            }
        }
        throw OllamaRemovalError.unconfirmed
    }

    private static func wait(_ descriptor: Int32, for event: Int32, until deadline: UInt64) -> Bool {
        var state = pollfd(fd: descriptor, events: Int16(event), revents: 0)
        while !Task.isCancelled {
            let now = DispatchTime.now().uptimeNanoseconds
            guard deadline > now else { return false }
            let remaining = Int32((deadline - now + 999_999) / 1_000_000)
            let ready = poll(&state, 1, remaining)
            if ready < 0, errno == EINTR { continue }
            return ready > 0 && state.revents & Int16(event) != 0
        }
        return false
    }
}
