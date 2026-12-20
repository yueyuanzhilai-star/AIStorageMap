import Foundation

/// Zero-dependency, 100% read-only Model Context Protocol (MCP) stdio JSON-RPC 2.0 server.
/// Allows AI coding agents (Claude Desktop, Claude Code, Codex, Cursor, Windsurf, Antigravity,
/// Zed, Cline, Roo Code) to inspect local AI disk usage, model layers, git worktrees, runtime
/// versions, and Time Machine exclusions without deleting or modifying any file (`freedBytes: 0`).
public final class MCPServer: @unchecked Sendable {
    public static let defaultProtocolVersion = "2025-03-26"
    public static let supportedProtocolVersions: Set<String> = [
        "2024-11-05",
        "2025-03-26",
        "2025-06-18"
    ]

    public struct Dependencies: Sendable {
        public var scanLive: @Sendable () -> ScanReport
        public var auditModelLayers: @Sendable () -> ModelLayerAuditReport
        public var auditWorktrees: @Sendable () -> WorktreeAuditReport
        public var auditRuntimeVersions: @Sendable () -> RuntimeVersionAuditReport
        public var auditTimeMachine: @Sendable (ScanReport) -> TimeMachineAuditReport
        public var loadSnapshotDiff: @Sendable (ScanReport) -> StorageSnapshotDiff?

        public init(
            scanLive: @escaping @Sendable () -> ScanReport = { StorageScanner().scan(AppDiscovery().discover()) },
            auditModelLayers: @escaping @Sendable () -> ModelLayerAuditReport = { ModelLayerAuditor().audit() },
            auditWorktrees: @escaping @Sendable () -> WorktreeAuditReport = { WorktreeAuditor().audit() },
            auditRuntimeVersions: @escaping @Sendable () -> RuntimeVersionAuditReport = { RuntimeVersionAuditor().audit() },
            auditTimeMachine: @escaping @Sendable (ScanReport) -> TimeMachineAuditReport = { TimeMachineAuditor().audit(report: $0) },
            loadSnapshotDiff: @escaping @Sendable (ScanReport) -> StorageSnapshotDiff? = { StorageHistory.latestDiffSync(against: $0) }
        ) {
            self.scanLive = scanLive
            self.auditModelLayers = auditModelLayers
            self.auditWorktrees = auditWorktrees
            self.auditRuntimeVersions = auditRuntimeVersions
            self.auditTimeMachine = auditTimeMachine
            self.loadSnapshotDiff = loadSnapshotDiff
        }
    }

    private let deps: Dependencies

    public init(dependencies: Dependencies = Dependencies()) {
        self.deps = dependencies
    }

    public static func shouldRunMCP(arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0 == "--mcp" || $0 == "--mcp-server" }
    }

    /// Runs a blocking newline-delimited JSON-RPC 2.0 stdio loop until EOF on stdin.
    public func runStdio() -> Int32 {
        while let line = Swift.readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let responseLine = processLine(trimmed) {
                var data = Data(responseLine.utf8)
                data.append(0x0A)
                FileHandle.standardOutput.write(data)
            }
        }
        return 0
    }

    /// Processes a single JSON-RPC 2.0 message line and returns a single-line JSON response,
    /// or `nil` for valid JSON-RPC notifications (which must not receive a response).
    public func processLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data, options: []),
              let request = raw as? [String: Any] else {
            return serialize(errorResponse(id: NSNull(), code: -32700, message: "Parse error: invalid JSON"))
        }

        let hasID = request.keys.contains("id")
        let idValue: Any = request["id"] ?? NSNull()

        guard let method = request["method"] as? String, !method.isEmpty else {
            if !hasID { return nil }
            return serialize(errorResponse(id: idValue, code: -32600, message: "Invalid Request: missing method"))
        }

        // JSON-RPC 2.0 notifications omit "id" and must never produce a response.
        if !hasID {
            return nil
        }

        let params = request["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String
            let negotiatedVersion: String
            if let requestedVersion, Self.supportedProtocolVersions.contains(requestedVersion) {
                negotiatedVersion = requestedVersion
            } else {
                negotiatedVersion = Self.defaultProtocolVersion
            }
            let result: [String: Any] = [
                "protocolVersion": negotiatedVersion,
                "capabilities": [
                    "tools": [
                        "listChanged": false
                    ]
                ],
                "serverInfo": [
                    "name": "ai-storage-map",
                    "version": HeadlessReportFormatter.toolVersion
                ],
                "instructions": "AI Storage Map MCP server is 100% read-only (freedBytes is always 0). It never reads chat contents, never touches credentials/tokens, never follows symlinks, and never deletes or modifies files."
            ]
            return serialize(successResponse(id: idValue, result: result))

        case "ping":
            return serialize(successResponse(id: idValue, result: [:]))

        case "tools/list":
            let result: [String: Any] = [
                "tools": Self.toolDefinitions()
            ]
            return serialize(successResponse(id: idValue, result: result))

        case "tools/call":
            guard let name = params["name"] as? String, !name.isEmpty else {
                return serialize(errorResponse(id: idValue, code: -32602, message: "Invalid params: missing tool name"))
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let toolResult = callTool(name: name, arguments: arguments)
            return serialize(successResponse(id: idValue, result: toolResult))

        default:
            return serialize(errorResponse(id: idValue, code: -32601, message: "Method not found: \(method)"))
        }
    }

    // MARK: - Tool Definitions

    public static func toolDefinitions() -> [[String: Any]] {
        let readOnlyAnnotations: [String: Any] = [
            "readOnlyHint": true,
            "destructiveHint": false,
            "idempotentHint": true,
            "openWorldHint": false
        ]

        return [
            [
                "name": "scan_ai_storage",
                "description": "Read-only metadata scan across 30 macOS AI tools & MCP runtimes (honoring official env var overrides). Distinguishes protected data from previewable cache estimates (freedBytes is always 0).",
                "annotations": readOnlyAnnotations,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "demo": ["type": "boolean", "description": "Use built-in 10-app synthetic dataset (zero disk reads)."],
                        "anonymize": ["type": "boolean", "description": "Mask app identifiers, names, versions, and paths."],
                        "include_paths": ["type": "boolean", "description": "Include tilde-abbreviated (~/) per-location breakdown (disabled when anonymize is true)."],
                        "include_largest_files": ["type": "boolean", "description": "Include Top-10 largest individual files (zero extra syscalls)."],
                        "include_duplicates": ["type": "boolean", "description": "Include exact-size metadata duplicate candidates (no content reads)."],
                        "include_diff": ["type": "boolean", "description": "Include ~7d snapshot diff against prior saved local history."],
                        "apps": ["type": "array", "items": ["type": "string"], "description": "Optional list of tool IDs to filter (e.g. ['ollama', 'claude-code'])."],
                        "top": ["type": "integer", "minimum": 1, "description": "Limit output to top N tools by allocated disk bytes."],
                        "max_gb": ["type": "number", "exclusiveMinimum": 0, "description": "Optional read-only total storage budget in GiB."],
                        "max_previewable_gb": ["type": "number", "exclusiveMinimum": 0, "description": "Optional read-only previewable cache budget in GiB."],
                        "format": ["type": "string", "enum": ["json", "markdown"], "description": "Output format (default: json)."]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "audit_model_layers",
                "description": "Read-only POSIX audit of Ollama manifests/blobs and Hugging Face Hub refs/snapshots/blobs to surface orphaned blobs, shared layers, and detached snapshots (freedBytes is always 0).",
                "annotations": readOnlyAnnotations,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "demo": ["type": "boolean", "description": "Use synthetic demo dataset (zero disk reads)."],
                        "anonymize": ["type": "boolean", "description": "Mask repository names and digests."]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "audit_git_worktrees",
                "description": "Read-only POSIX & libproc audit of AI coding-agent linked git worktrees (Codex, Claude Code, Cursor, Conductor, Windsurf) with DIRC index dirty check, .env secret guard, and active process protection (freedBytes is always 0, never emits rm -rf).",
                "annotations": readOnlyAnnotations,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "demo": ["type": "boolean", "description": "Use synthetic demo dataset (zero disk reads)."],
                        "anonymize": ["type": "boolean", "description": "Mask repository names, branches, and paths."]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "audit_runtime_versions",
                "description": "Read-only POSIX & libproc audit of accumulated Claude Code CLI auto-updater versions and Codex helper/runtime staging leftovers with 4-layer active protection (freedBytes is always 0, never emits rm -rf).",
                "annotations": readOnlyAnnotations,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "demo": ["type": "boolean", "description": "Use synthetic demo dataset (zero disk reads)."],
                        "anonymize": ["type": "boolean", "description": "Mask version names, paths, and inspection commands."],
                        "format": ["type": "string", "enum": ["json", "markdown"], "description": "Output format: structured json (default) or read-only agent markdown summary."]
                    ],
                    "additionalProperties": false
                ]
            ],
            [
                "name": "audit_time_machine",
                "description": "Read-only Darwin POSIX getxattr audit of Time Machine backup exclusions on re-downloadable AI models/caches while protecting user sessions and app state (freedBytes is always 0, never runs tmutil).",
                "annotations": readOnlyAnnotations,
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "demo": ["type": "boolean", "description": "Use synthetic demo dataset (zero disk reads)."],
                        "anonymize": ["type": "boolean", "description": "Mask paths and omit tmutil commands."]
                    ],
                    "additionalProperties": false
                ]
            ]
        ]
    }

    // MARK: - Tool Execution

    private func callTool(name: String, arguments: [String: Any]) -> [String: Any] {
        let isDemo = (arguments["demo"] as? Bool) ?? false
        let isAnonymized = (arguments["anonymize"] as? Bool) ?? false

        switch name {
        case "scan_ai_storage":
            let formatRaw = (arguments["format"] as? String)?.lowercased() ?? "json"
            let format: HeadlessOutputFormat
            switch formatRaw {
            case "json": format = .json
            case "markdown", "md": format = .markdown
            default:
                return toolError("Unsupported format '\(formatRaw)'. Expected 'json' or 'markdown'.")
            }

            let topLimit: Int?
            if let rawTop = arguments["top"] as? NSNumber {
                let v = rawTop.intValue
                guard v > 0 else { return toolError("Invalid 'top' value: must be >= 1.") }
                topLimit = v
            } else {
                topLimit = nil
            }

            let maxGB = (arguments["max_gb"] as? NSNumber)?.doubleValue
            if let maxGB, (!maxGB.isFinite || maxGB <= 0) {
                return toolError("Invalid 'max_gb' value: must be > 0.")
            }
            let maxPrevGB = (arguments["max_previewable_gb"] as? NSNumber)?.doubleValue
            if let maxPrevGB, (!maxPrevGB.isFinite || maxPrevGB <= 0) {
                return toolError("Invalid 'max_previewable_gb' value: must be > 0.")
            }

            let apps = (arguments["apps"] as? [String]) ?? []
            let includePaths = ((arguments["include_paths"] as? Bool) ?? false) && !isAnonymized
            let includeLargest = (arguments["include_largest_files"] as? Bool) ?? false
            let includeDuplicates = (arguments["include_duplicates"] as? Bool) ?? false
            let includeDiff = (arguments["include_diff"] as? Bool) ?? false

            let options = HeadlessCLIOptions(
                format: format,
                isDemo: isDemo,
                isAnonymized: isAnonymized,
                includePaths: includePaths,
                includeDiff: includeDiff,
                includeLargestFiles: includeLargest,
                includeDuplicates: includeDuplicates,
                appFilter: apps,
                topLimit: topLimit,
                maxTotalGB: maxGB,
                maxPreviewableGB: maxPrevGB
            )
            let report = isDemo ? DemoStorageReport.make() : deps.scanLive()
            let diff: StorageSnapshotDiff? = includeDiff
                ? (isDemo ? StorageSnapshotDiff.demo() : deps.loadSnapshotDiff(report))
                : nil
            do {
                let text = try HeadlessReportFormatter.format(report, options: options, snapshotDiff: diff)
                return toolSuccess(text)
            } catch {
                return toolError("Failed to encode storage report: \(error.localizedDescription)")
            }

        case "audit_model_layers":
            let raw = isDemo ? ModelLayerAuditReport.demo() : deps.auditModelLayers()
            let report = isAnonymized ? raw.anonymized() : raw
            return encodeToolJSON(report)

        case "audit_git_worktrees":
            let raw = isDemo ? WorktreeAuditReport.demo() : deps.auditWorktrees()
            let report = isAnonymized ? raw.anonymized() : raw
            return encodeToolJSON(report)

        case "audit_runtime_versions":
            let formatRaw = (arguments["format"] as? String)?.lowercased() ?? "json"
            let raw = isDemo ? RuntimeVersionAuditReport.demo() : deps.auditRuntimeVersions()
            let report = isAnonymized ? raw.anonymized() : raw
            if formatRaw == "markdown" || formatRaw == "md" {
                return toolSuccess(report.agentMarkdownSummary)
            }
            if formatRaw != "json" {
                return toolError("Unsupported format '\(formatRaw)'. Expected 'json' or 'markdown'.")
            }
            return encodeToolJSON(report)

        case "audit_time_machine":
            let raw: TimeMachineAuditReport
            if isDemo {
                raw = TimeMachineAuditReport.demo()
            } else {
                let scan = deps.scanLive()
                raw = deps.auditTimeMachine(scan)
            }
            let report = isAnonymized ? raw.anonymized() : raw
            return encodeToolJSON(report)

        default:
            return toolError("Unknown tool '\(name)'. Call tools/list to inspect available read-only tools.")
        }
    }

    // MARK: - JSON-RPC Helpers

    private func encodeToolJSON<T: Encodable>(_ value: T) -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(value)
            return toolSuccess(String(data: data, encoding: .utf8) ?? "{}")
        } catch {
            return toolError("Failed to encode JSON result: \(error.localizedDescription)")
        }
    }

    private func toolSuccess(_ text: String) -> [String: Any] {
        [
            "content": [
                [
                    "type": "text",
                    "text": text
                ]
            ],
            "isError": false
        ]
    }

    private func toolError(_ message: String) -> [String: Any] {
        [
            "content": [
                [
                    "type": "text",
                    "text": message
                ]
            ],
            "isError": true
        ]
    }

    private func successResponse(id: Any, result: [String: Any]) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
    }

    private func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    private func serialize(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Internal serialization error\"}}"
        }
        return string
    }
}
