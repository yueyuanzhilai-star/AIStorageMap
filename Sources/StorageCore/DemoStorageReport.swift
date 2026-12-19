import Foundation

/// Builds a deterministic, sanitized synthetic report for UI previews, screenshots, and self-checks.
/// It never reads or writes the local filesystem and uses a synthetic `/Users/demo` prefix.
public enum DemoStorageReport {
    public static let demoHomePath = "/Users/demo"

    /// Replaces either the synthetic demo home prefix or the current user home prefix with `~`.
    public static func abbreviatePath(_ path: String) -> String {
        if path == demoHomePath { return "~" }
        if path.hasPrefix(demoHomePath + "/") {
            return "~/" + String(path.dropFirst(demoHomePath.count + 1))
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    public static func make() -> ScanReport {
        let specs: [AppSpec] = [
            AppSpec(
                id: "ollama",
                name: L10n.text("Ollama"),
                version: "0.40.19",
                installed: .installed,
                locations: [
                    loc(".ollama/models", .models, .localModels, gib(22.9)),
                    loc(".ollama/logs", .logs, .diagnosticLog, mib(18))
                ]
            ),
            AppSpec(
                id: "huggingface-cache",
                name: L10n.text("Hugging Face Cache"),
                version: nil,
                installed: nil,
                locations: [
                    loc(".cache/huggingface/hub", .models, .localModels, gib(12.5)),
                    loc(".cache/huggingface/datasets", .models, .localModels, gib(2.4)),
                    loc(".cache/huggingface/xet", .cache, .componentCache, mib(780)),
                    loc(".cache/huggingface/assets", .cache, .componentCache, mib(96))
                ]
            ),
            AppSpec(
                id: "lm-studio",
                name: L10n.text("LM Studio"),
                version: "0.4.29",
                installed: .installed,
                locations: [
                    loc(".lmstudio/models", .models, .localModels, gib(10.4)),
                    loc(".lmstudio/conversations", .sessions, .workHistory, mib(172)),
                    loc(".lmstudio/config-presets", .appData, .appState, mib(24))
                ]
            ),
            AppSpec(
                id: "claude-desktop",
                name: "Claude",
                version: "4.23118.0",
                installed: .installed,
                locations: [
                    loc("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", .environment, .coworkRuntime, gib(3.4), logicalGib: 10.0),
                    loc("Library/Application Support/Claude/local-agent-mode-sessions", .sessions, .coworkTaskData, mib(610)),
                    loc("Library/Application Support/Claude", .appData, .appState, mib(680)),
                    loc("Library/Application Support/Claude/Code Cache/js", .cache, .componentCache, mib(412)),
                    loc("Library/Application Support/Claude/GraphiteDawnCache", .cache, .componentCache, mib(256), indexedShader: true),
                    loc("Library/Application Support/Claude/GPUCache", .cache, .componentCache, mib(138)),
                    loc("Library/Application Support/Claude/Cache", .cache, .webResponseCache, mib(164)),
                    loc("Library/Logs/Claude", .logs, .diagnosticLog, mib(54))
                ]
            ),
            AppSpec(
                id: "openai-codex",
                name: "ChatGPT / Codex",
                version: "26.1201.41126",
                installed: .installed,
                locations: [
                    loc(".codex/sessions", .sessions, .workHistory, gib(1.72)),
                    loc(".codex/archived_sessions", .sessions, .workHistory, mib(640)),
                    loc("Library/Application Support/Codex", .appData, .appState, mib(710)),
                    loc("Library/Application Support/Codex/GraphiteDawnCache", .cache, .componentCache, mib(296)),
                    loc("Library/Application Support/Codex/Default/GPUCache", .cache, .componentCache, mib(204)),
                    loc("Library/Application Support/Codex/Default/DawnWebGPUCache", .cache, .componentCache, mib(124), indexedShader: true),
                    loc("Library/Caches/com.openai.codex", .cache, .systemCache, mib(92))
                ]
            ),
            AppSpec(
                id: "cursor",
                name: L10n.text("Cursor / Grok Build"),
                version: "3.32.26",
                installed: .installed,
                locations: [
                    loc("Library/Application Support/Cursor/User/workspaceStorage", .appData, .appState, mib(980)),
                    loc("Library/Application Support/Cursor/User/globalStorage", .appData, .appState, mib(460)),
                    loc(".cursor/projects/demo-workspace/agent-transcripts", .sessions, .workHistory, mib(410)),
                    loc("Library/Application Support/Cursor/Code Cache/js", .cache, .componentCache, mib(216), compiledEntries: true),
                    loc("Library/Application Support/Cursor/GPUCache", .cache, .componentCache, mib(148), indexedShader: true),
                    loc("Library/Application Support/Cursor/Cache", .cache, .webResponseCache, mib(118)),
                    loc("Library/Application Support/Cursor/logs", .logs, .diagnosticLog, mib(46))
                ]
            ),
            AppSpec(
                id: "antigravity-ide",
                name: "Antigravity IDE",
                version: "2.9.2",
                installed: .installed,
                locations: [
                    loc(".gemini/antigravity-ide/brain", .sessions, .workHistory, mib(670)),
                    loc("Library/Application Support/Antigravity IDE", .appData, .appState, mib(510)),
                    loc("Library/Application Support/Antigravity IDE/Code Cache/js", .cache, .componentCache, mib(188), compiledEntries: true),
                    loc("Library/Application Support/Antigravity IDE/GPUCache", .cache, .componentCache, mib(126)),
                    loc("Library/Application Support/Antigravity IDE/Cache", .cache, .webResponseCache, mib(84))
                ]
            ),
            AppSpec(
                id: "trae",
                name: L10n.text("Trae"),
                version: "1.3.0",
                installed: .installed,
                locations: [
                    loc("Library/Application Support/Trae/User/workspaceStorage", .appData, .appState, mib(420)),
                    loc("Library/Application Support/Trae/User/History", .sessions, .workHistory, mib(230)),
                    loc("Library/Application Support/Trae/Code Cache/js", .cache, .componentCache, mib(168)),
                    loc("Library/Application Support/Trae/GPUCache", .cache, .componentCache, mib(94)),
                    loc("Library/Application Support/Trae/logs", .logs, .diagnosticLog, mib(38))
                ]
            ),
            AppSpec(
                id: "cline",
                name: L10n.text("Cline"),
                version: nil,
                installed: nil,
                locations: [
                    loc("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/tasks", .sessions, .workHistory, mib(380)),
                    loc("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/checkpoints", .sessions, .workHistory, mib(140)),
                    loc("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/cache", .cache, .componentCache, mib(86)),
                    loc("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev", .appData, .appState, mib(34))
                ]
            ),
            AppSpec(
                id: "gemini-cli",
                name: L10n.text("Gemini CLI"),
                version: nil,
                installed: nil,
                locations: [
                    loc(".gemini/tmp/demo-project/chats", .sessions, .workHistory, mib(280)),
                    loc(".gemini/tmp/demo-project/checkpoints", .sessions, .workHistory, mib(96)),
                    loc(".gemini/extensions", .appData, .appState, mib(64))
                ]
            )
        ]

        let apps = specs.map { $0.build() }
        return ScanReport(
            apps: apps,
            totalBytes: apps.reduce(0) { $0 + $1.bytes },
            totalAllocatedBytes: apps.reduce(0) { $0 + $1.allocatedBytes },
            elapsed: 0.42,
            cancelled: false
        )
    }

    private static func gib(_ value: Double) -> Int64 {
        Int64((value * 1_073_741_824.0).rounded())
    }

    private static func mib(_ value: Double) -> Int64 {
        Int64((value * 1_048_576.0).rounded())
    }

    private static func loc(
        _ relativePath: String,
        _ category: StorageCategory,
        _ role: StorageRole,
        _ allocatedBytes: Int64,
        logicalGib: Double? = nil,
        compiledEntries: Bool? = nil,
        indexedShader: Bool? = nil
    ) -> LocationUsage {
        let logical = logicalGib.map(gib) ?? Int64((Double(allocatedBytes) * 0.985).rounded())
        let age: StorageAgeBreakdown
        switch category {
        case .models:
            let recent = Int64(Double(allocatedBytes) * 0.20)
            let warm = Int64(Double(allocatedBytes) * 0.25)
            let cool = Int64(Double(allocatedBytes) * 0.25)
            let cold = max(0, allocatedBytes - recent - warm - cool)
            age = StorageAgeBreakdown(recentBytes: recent, warmBytes: warm, coolBytes: cool, coldBytes: cold)
        case .cache:
            let recent = Int64(Double(allocatedBytes) * 0.55)
            let warm = Int64(Double(allocatedBytes) * 0.25)
            let cool = Int64(Double(allocatedBytes) * 0.15)
            let cold = max(0, allocatedBytes - recent - warm - cool)
            age = StorageAgeBreakdown(recentBytes: recent, warmBytes: warm, coolBytes: cool, coldBytes: cold)
        case .logs:
            let recent = Int64(Double(allocatedBytes) * 0.35)
            let warm = Int64(Double(allocatedBytes) * 0.30)
            let cool = Int64(Double(allocatedBytes) * 0.20)
            let cold = max(0, allocatedBytes - recent - warm - cool)
            age = StorageAgeBreakdown(recentBytes: recent, warmBytes: warm, coolBytes: cool, coldBytes: cold)
        default:
            let recent = Int64(Double(allocatedBytes) * 0.65)
            let warm = Int64(Double(allocatedBytes) * 0.20)
            let cool = Int64(Double(allocatedBytes) * 0.10)
            let cold = max(0, allocatedBytes - recent - warm - cool)
            age = StorageAgeBreakdown(recentBytes: recent, warmBytes: warm, coolBytes: cool, coldBytes: cold)
        }
        return LocationUsage(
            path: demoHomePath + "/" + relativePath,
            category: category,
            role: role,
            bytes: logical,
            allocatedBytes: allocatedBytes,
            status: .complete,
            issues: [],
            hasCountedElsewhere: false,
            skippedSymbolicLinkCount: 0,
            containsCompiledWasmEntries: relativePath.hasSuffix("/wasm") ? compiledEntries : nil,
            containsCompiledCacheEntries: compiledEntries,
            hasIndexedShaderData: indexedShader,
            isDesktopLeftoverRoot: false,
            ageBreakdown: age
        )
    }

    private struct AppSpec {
        let id: String
        let name: String
        let version: String?
        let installed: DesktopInstallation?
        let locations: [LocationUsage]

        func build() -> AppUsage {
            var categoryTotals: [StorageCategory: (logical: Int64, allocated: Int64)] = [:]
            for location in locations {
                let existing = categoryTotals[location.category] ?? (0, 0)
                categoryTotals[location.category] = (existing.logical + location.bytes, existing.allocated + location.allocatedBytes)
            }
            let categories = StorageCategory.allCases.compactMap { category -> CategoryUsage? in
                guard let pair = categoryTotals[category] else { return nil }
                return CategoryUsage(category: category, bytes: pair.logical, allocatedBytes: pair.allocated)
            }.sorted { $0.allocatedBytes > $1.allocatedBytes }

            return AppUsage(
                id: id,
                name: name,
                version: version,
                bytes: categories.reduce(0) { $0 + $1.bytes },
                allocatedBytes: categories.reduce(0) { $0 + $1.allocatedBytes },
                rootPaths: locations.map(\.path),
                categories: categories,
                issues: [],
                status: .complete,
                scannedRootCount: locations.count,
                hasSharedStorage: false,
                skippedSymbolicLinkCount: 0,
                locations: locations,
                desktopInstallation: installed,
                ageBreakdown: locations.reduce(.empty) { $0 + ($1.ageBreakdown ?? .empty) }
            )
        }
    }
}
