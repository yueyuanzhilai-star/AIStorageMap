import CFNetwork
import Foundation

public enum LocalModelProvider: String, CaseIterable, Identifiable, Sendable {
    case ollama, lmStudio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ollama: L10n.text("Ollama")
        case .lmStudio: L10n.text("LM Studio")
        }
    }

    public var desktopBundleIdentifier: String {
        switch self {
        case .ollama: "com.electron.ollama"
        case .lmStudio: "ai.elementlabs.lmstudio"
        }
    }

    /// Checks the app selected by Launch Services before offering to open it.
    public func desktopApplicationURL(locatingBundle: (String) -> URL?) -> URL? {
        guard let url = locatingBundle(desktopBundleIdentifier), url.isFileURL,
              url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              bundle.bundleIdentifier == desktopBundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return url
    }
}

public enum LocalModelLoadState: Equatable, Sendable {
    case loaded, unloaded, unknown
}

public struct LMStudioLoadedInstance: Identifiable, Equatable, Sendable {
    public let id: String
    public let contextLength: Int64?
}

public struct LocalModelEntry: Identifiable, Sendable {
    public let id: String
    public let identifier: String
    public let name: String
    public let size: Int64
    public let revision: String?
    public let quantization: String?
    public let loadState: LocalModelLoadState
    public let loadedLMStudioInstances: [LMStudioLoadedInstance]
    /// A command the user can review and run in their own terminal.
    public let removalCommand: String?
    let canConfirmOllamaRemoval: Bool
    let ollamaManifestDigest: String?
}

public struct LocalModelCatalog: Identifiable, Sendable {
    public enum Status: Equatable, Sendable {
        case available, unavailable, authorizationRequired, invalidResponse
    }

    public let provider: LocalModelProvider
    public let models: [LocalModelEntry]
    public let status: Status

    public var id: LocalModelProvider { provider }
}

/// Reads vendor-reported inventory only. Model names and server addresses are never sent as input.
public struct LocalModelInventory: Sendable {
    private let fetch: @Sendable (Endpoint) async throws -> Data

    public init() {
        self.init(fetch: { try await Self.readLoopback($0) })
    }

    init(fetch: @escaping @Sendable (Endpoint) async throws -> Data) {
        self.fetch = fetch
    }

    public func check() async -> [LocalModelCatalog] {
        async let ollama = catalog(.ollama)
        async let lmStudio = catalog(.lmStudio)
        return await [ollama, lmStudio]
    }

    private func catalog(_ provider: LocalModelProvider) async -> LocalModelCatalog {
        do {
            let entries: [LocalModelEntry]
            switch provider {
            case .ollama: entries = try await ollamaModels()
            case .lmStudio: entries = try await lmStudioModels()
            }

            guard Set(entries.map(\.id)).count == entries.count else { throw ReadError.invalidResponse }
            let sorted = entries.sorted { left, right in
                if left.size == right.size { return left.id < right.id }
                return left.size > right.size
            }
            return LocalModelCatalog(provider: provider, models: sorted, status: .available)
        } catch is DecodingError {
            return LocalModelCatalog(provider: provider, models: [], status: .invalidResponse)
        } catch ReadError.invalidResponse {
            return LocalModelCatalog(provider: provider, models: [], status: .invalidResponse)
        } catch ReadError.authorizationRequired {
            return LocalModelCatalog(provider: provider, models: [], status: .authorizationRequired)
        } catch {
            return LocalModelCatalog(provider: provider, models: [], status: .unavailable)
        }
    }

    func ollamaModels() async throws -> [LocalModelEntry] {
        let tags = try await decode(.ollamaInstalled, as: OllamaResponse.self).models
        guard !tags.isEmpty else { return [] }
        let names = try tags.map { try identifier($0.name ?? $0.model) }
        let manifestsPerName = Dictionary(grouping: names, by: Self.ollamaModelKey)
        let running = try? await decode(.ollamaRunning, as: OllamaResponse.self).models
        let runningByName = try? running.map { models in
            let entries = try models.map {
                (key: Self.ollamaModelKey(try identifier($0.name ?? $0.model)), digest: digest($0.digest))
            }
            return Dictionary(grouping: entries, by: { $0.key })
        }
        let allRunningDigests = runningByName.map { $0.values.flatMap { $0.map(\.digest) } }
        return try zip(tags, names).map { model, name in
            guard let size = model.size, size >= 0 else { throw ReadError.invalidResponse }
            let revision = digest(model.digest)
            let key = Self.ollamaModelKey(name)
            let loadState: LocalModelLoadState
            if let runningByName, runningByName[key] == nil {
                loadState = .unloaded
            } else if let revision, runningByName?[key]?.contains(where: { $0.digest == revision }) == true {
                loadState = .loaded
            } else {
                loadState = .unknown
            }
            let removalCommand: String?
            if loadState == .unloaded, revision != nil, size > 0,
               manifestsPerName[key]?.count == 1,
               model.remoteModel?.isEmpty != false, model.remoteHost?.isEmpty != false {
                removalCommand = Self.ollamaRemovalCommand(for: name)
            } else {
                removalCommand = nil
            }
            // An alias can be serving the same revision under a different tag.
            let canConfirm = removalCommand != nil && allRunningDigests.map { digests in
                !digests.contains(nil) && !digests.contains(revision)
            } == true
            return LocalModelEntry(
                id: revision.map { "\(name)@sha256:\($0)" } ?? name,
                identifier: name, name: name, size: size, revision: revision.map { String($0.prefix(12)) },
                quantization: displayValue(model.details?.quantizationLevel),
                loadState: loadState, loadedLMStudioInstances: [],
                removalCommand: removalCommand, canConfirmOllamaRemoval: canConfirm, ollamaManifestDigest: revision
            )
        }
    }

    /// A reclaim estimate uses the complete tag response from the verified connection.
    func verifiedOllamaTags(from response: Data) throws -> [OllamaReclaimEstimator.Tag] {
        let models = try JSONDecoder().decode(OllamaResponse.self, from: response).models
        return try models.map {
            let name = try identifier($0.name ?? $0.model)
            guard let digest = digest($0.digest) else { throw ReadError.invalidResponse }
            return OllamaReclaimEstimator.Tag(name: name, digest: digest)
        }
    }

    private static let ollamaRemovalPattern =
        #"\A(?:(?:[A-Za-z0-9_][A-Za-z0-9_.-]*(?::[0-9]+)?/)?[A-Za-z0-9_][A-Za-z0-9_-]*/)?[A-Za-z0-9_][A-Za-z0-9_.-]*:[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#

    static func ollamaModelKey(_ name: String) -> String {
        let folded = name.lowercased()
        let parts = folded.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), let model = parts.last else { return folded }
        // Ollama treats both public registry names and omitted defaults as one tag.
        let host = parts.count == 3 && parts[0] != "ollama.com" ? String(parts[0]) : "registry.ollama.ai"
        let namespace = parts.count > 1 ? String(parts[parts.count - 2]) : "library"
        let taggedModel = model.contains(":") ? String(model) : "\(model):latest"
        return "\(host)/\(namespace)/\(taggedModel)"
    }

    private static func ollamaRemovalCommand(for name: String) -> String? {
        guard name.range(of: ollamaRemovalPattern, options: .regularExpression) != nil,
              let modelAndTag = name.split(separator: "/").last,
              let model = modelAndTag.split(separator: ":").first?.lowercased(),
              let tag = modelAndTag.split(separator: ":").last?.lowercased(),
              model.range(of: #"\A(?:sha256-)?[a-f0-9]{12,64}\z"#, options: .regularExpression) == nil,
              tag != "cloud", !tag.hasSuffix("-cloud"), !model.hasSuffix("-cloud") else { return nil }
        return "/usr/bin/env OLLAMA_HOST=http://127.0.0.1:11434 ollama rm '\(name)'"
    }

    private func digest(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.hasPrefix("sha256:") ? raw.dropFirst(7) : raw[...]
        guard value.utf8.count == 64, value.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        return value.lowercased()
    }

    private func lmStudioModels() async throws -> [LocalModelEntry] {
        let models = try await decode(.lmStudioInstalled, as: LMStudioResponse.self).models
        let reportedIDs = models.flatMap { $0.loadedInstances?.map(\.id) ?? [] }
        let counts = Dictionary(grouping: reportedIDs, by: { $0 }).mapValues(\.count)
        return try models.map { model in
            let key = try identifier(model.key)
            guard model.sizeBytes >= 0 else { throw ReadError.invalidResponse }
            let instances = model.loadedInstances?.compactMap { instance -> LMStudioLoadedInstance? in
                guard counts[instance.id] == 1, let id = try? identifier(instance.id),
                      !id.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }) else { return nil }
                let contextLength = instance.config?.contextLength.flatMap { $0 > 0 ? $0 : nil }
                return LMStudioLoadedInstance(id: id, contextLength: contextLength)
            }.sorted { $0.id < $1.id } ?? []
            return LocalModelEntry(
                id: key, identifier: key, name: displayValue(model.displayName) ?? key, size: model.sizeBytes,
                revision: key, quantization: displayValue(model.quantization?.name),
                loadState: model.loadedInstances.map { $0.isEmpty ? .unloaded : .loaded } ?? .unknown,
                loadedLMStudioInstances: instances,
                removalCommand: nil, canConfirmOllamaRemoval: false, ollamaManifestDigest: nil
            )
        }
    }

    private func identifier(_ value: String?) throws -> String {
        guard let name = displayValue(value), name.utf8.count <= 512 else { throw ReadError.invalidResponse }
        return name
    }

    private func displayValue(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 1024,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              value == value.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return value
    }

    private func decode<Response: Decodable>(_ endpoint: Endpoint, as model: Response.Type) async throws -> Response {
        let data = try await fetch(endpoint)
        return try JSONDecoder().decode(model, from: data)
    }

    enum Endpoint: String, Sendable {
        case ollamaInstalled, ollamaRunning, ollamaVersion, lmStudioInstalled

        var url: URL {
            let address: String
            switch self {
            case .ollamaInstalled: address = "http://127.0.0.1:11434/api/tags"
            case .ollamaRunning: address = "http://127.0.0.1:11434/api/ps"
            case .ollamaVersion: address = "http://127.0.0.1:11434/api/version"
            case .lmStudioInstalled: address = "http://127.0.0.1:1234/api/v1/models"
            }
            return URL(string: address)!
        }
    }

    func ollamaVersion() async throws -> String {
        struct Version: Decodable { let version: String }
        return try await decode(.ollamaVersion, as: Version.self).version
    }

    enum ReadError: Error, Equatable {
        case unavailable, invalidResponse, authorizationRequired
    }

    static func validateHTTPStatus(_ status: Int, for endpoint: Endpoint) throws {
        if endpoint == .lmStudioInstalled, status == 401 || status == 403 {
            throw ReadError.authorizationRequired
        }
        guard status == 200 else { throw ReadError.unavailable }
    }

    private static func readLoopback(_ endpoint: Endpoint) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0
        ]
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3

        let session = URLSession(configuration: configuration, delegate: LoopbackReadDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (body, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, response.url == request.url else { throw ReadError.unavailable }
        try validateHTTPStatus(response.statusCode, for: endpoint)
        let maxBytes = 1024 * 1024
        guard response.expectedContentLength <= maxBytes else { throw ReadError.invalidResponse }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(Int(response.expectedContentLength))
        }
        for try await byte in body {
            guard data.count < maxBytes else { throw ReadError.invalidResponse }
            data.append(byte)
        }
        return data
    }
}

private final class LoopbackReadDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}

private struct OllamaResponse: Decodable {
    struct Model: Decodable {
        struct Details: Decodable {
            let quantizationLevel: String?

            enum CodingKeys: String, CodingKey {
                case quantizationLevel = "quantization_level"
            }
        }

        let name: String?
        let model: String?
        let size: Int64?
        let digest: String?
        let details: Details?
        let remoteModel: String?
        let remoteHost: String?

        enum CodingKeys: String, CodingKey {
            case name, model, size, digest, details
            case remoteModel = "remote_model"
            case remoteHost = "remote_host"
        }
    }

    let models: [Model]
}

private struct LMStudioResponse: Decodable {
    struct Model: Decodable {
        struct Quantization: Decodable { let name: String? }
        struct LoadedInstance: Decodable {
            struct Configuration: Decodable {
                let contextLength: Int64?

                enum CodingKeys: String, CodingKey {
                    case contextLength = "context_length"
                }
            }

            let id: String
            let config: Configuration?
        }

        let key: String
        let displayName: String?
        let sizeBytes: Int64
        let quantization: Quantization?
        let loadedInstances: [LoadedInstance]?

        enum CodingKeys: String, CodingKey {
            case key, quantization
            case displayName = "display_name"
            case sizeBytes = "size_bytes"
            case loadedInstances = "loaded_instances"
        }
    }

    let models: [Model]
}
