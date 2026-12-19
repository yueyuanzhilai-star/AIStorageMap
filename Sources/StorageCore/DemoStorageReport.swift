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
                ],
                largestFiles: [
                    file(".ollama/models/blobs/sha256-4a1f9c02d7e89b3f1a6e", "ollama", L10n.text("Ollama"), .models, gib(14.8)),
                    file(".ollama/models/blobs/sha256-8b72c10e5f44a21d9c30", "ollama", L10n.text("Ollama"), .models, gib(5.4)),
                    file(".ollama/models/blobs/sha256-1d90a34c7b11e88f4a02", "ollama", L10n.text("Ollama"), .models, gib(2.7))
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
                ],
                largestFiles: [
                    file(".cache/huggingface/hub/models--Qwen--Qwen2.5-Coder-14B/blobs/e91f8c44a0b2", "huggingface-cache", L10n.text("Hugging Face Cache"), .models, gib(8.9)),
                    file(".cache/huggingface/hub/models--mlx-community--Llama-3.3-8B/blobs/72a4f09d1c3e", "huggingface-cache", L10n.text("Hugging Face Cache"), .models, gib(3.6)),
                    file(".cache/huggingface/datasets/demo-eval-corpus/train-00000-of-00001.parquet", "huggingface-cache", L10n.text("Hugging Face Cache"), .models, gib(1.9))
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
                ],
                largestFiles: [
                    file(".lmstudio/models/lmstudio-community/Qwen2.5-14B-Instruct-Q4_K_M.gguf", "lm-studio", L10n.text("LM Studio"), .models, gib(8.4)),
                    file(".lmstudio/models/lmstudio-community/DeepSeek-R1-Distill-7B-Q4_K_M.gguf", "lm-studio", L10n.text("LM Studio"), .models, gib(2.0))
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
                ],
                largestFiles: [
                    file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", "claude-desktop", "Claude", .environment, gib(3.4), logicalGib: 10.0),
                    file("Library/Application Support/Claude/local-agent-mode-sessions/session-001/workspace.tar", "claude-desktop", "Claude", .sessions, mib(384)),
                    file("Library/Application Support/Claude/GraphiteDawnCache/data_3", "claude-desktop", "Claude", .cache, mib(196))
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
                ],
                largestFiles: [
                    file(".codex/sessions/2026/12/rollout-demo-refactor.jsonl", "openai-codex", "ChatGPT / Codex", .sessions, mib(412)),
                    file("Library/Application Support/Codex/GraphiteDawnCache/data_3", "openai-codex", "ChatGPT / Codex", .cache, mib(218))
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
                ],
                largestFiles: [
                    file("Library/Application Support/Cursor/User/workspaceStorage/demo-repo/state.vscdb", "cursor", L10n.text("Cursor / Grok Build"), .appData, mib(512)),
                    file("Library/Application Support/Cursor/User/globalStorage/state.vscdb", "cursor", L10n.text("Cursor / Grok Build"), .appData, mib(318))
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
                ],
                largestFiles: [
                    file(".gemini/antigravity-ide/brain/demo-task/session-index.db", "antigravity-ide", "Antigravity IDE", .sessions, mib(244))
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
                ],
                largestFiles: [
                    file("Library/Application Support/Trae/User/workspaceStorage/demo/state.vscdb", "trae", L10n.text("Trae"), .appData, mib(196))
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
                ],
                largestFiles: [
                    file("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/tasks/demo-task/api_conversation_history.json", "cline", L10n.text("Cline"), .sessions, mib(142))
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
                ],
                largestFiles: [
                    file(".gemini/tmp/demo-project/chats/session-2026-12-19.json", "gemini-cli", L10n.text("Gemini CLI"), .sessions, mib(118))
                ]
            )
        ]

        let apps = specs.map { $0.build() }
        let qwenLogical = Int64((Double(gib(8.4)) * 0.99).rounded())
        let deepseekLogical = Int64((Double(gib(2.0)) * 0.99).rounded())
        let demoDuplicates: [DuplicateCandidateGroup] = [
            DuplicateCandidateGroup(
                logicalBytes: qwenLogical,
                files: [
                    DuplicateCandidateFile(
                        path: demoHomePath + "/.lmstudio/models/lmstudio-community/Qwen2.5-14B-Instruct-Q4_K_M.gguf",
                        appID: "lm-studio",
                        appName: L10n.text("LM Studio"),
                        category: .models,
                        allocatedBytes: gib(8.4),
                        logicalBytes: qwenLogical
                    ),
                    DuplicateCandidateFile(
                        path: demoHomePath + "/.ollama/models/blobs/sha256-4a1f9c02d7e89b3f1a6e",
                        appID: "ollama",
                        appName: L10n.text("Ollama"),
                        category: .models,
                        allocatedBytes: gib(8.4),
                        logicalBytes: qwenLogical
                    )
                ]
            ),
            DuplicateCandidateGroup(
                logicalBytes: deepseekLogical,
                files: [
                    DuplicateCandidateFile(
                        path: demoHomePath + "/.lmstudio/models/lmstudio-community/DeepSeek-R1-Distill-7B-Q4_K_M.gguf",
                        appID: "lm-studio",
                        appName: L10n.text("LM Studio"),
                        category: .models,
                        allocatedBytes: gib(2.0),
                        logicalBytes: deepseekLogical
                    ),
                    DuplicateCandidateFile(
                        path: demoHomePath + "/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-R1-Distill-7B-GGUF/blobs/9f4c21e0a7b3",
                        appID: "huggingface-cache",
                        appName: L10n.text("Hugging Face Cache"),
                        category: .models,
                        allocatedBytes: gib(2.0),
                        logicalBytes: deepseekLogical
                    )
                ]
            )
        ]
        return ScanReport(
            apps: apps,
            totalBytes: apps.reduce(0) { $0 + $1.bytes },
            totalAllocatedBytes: apps.reduce(0) { $0 + $1.allocatedBytes },
            elapsed: 0.42,
            cancelled: false,
            duplicateCandidateGroups: demoDuplicates
        )
    }

    private static func gib(_ value: Double) -> Int64 {
        Int64((value * 1_073_741_824.0).rounded())
    }

    private static func mib(_ value: Double) -> Int64 {
        Int64((value * 1_048_576.0).rounded())
    }

    private static func file(
        _ relativePath: String,
        _ appID: String,
        _ appName: String,
        _ category: StorageCategory,
        _ allocatedBytes: Int64,
        logicalGib: Double? = nil
    ) -> LargestFileEntry {
        let logical = logicalGib.map(gib) ?? Int64((Double(allocatedBytes) * 0.99).rounded())
        return LargestFileEntry(
            path: demoHomePath + "/" + relativePath,
            appID: appID,
            appName: appName,
            category: category,
            allocatedBytes: allocatedBytes,
            logicalBytes: logical
        )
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
        let largestFiles: [LargestFileEntry]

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
                ageBreakdown: locations.reduce(.empty) { $0 + ($1.ageBreakdown ?? .empty) },
                largestFiles: largestFiles.sorted(by: LargestFilesCollector.isOrderedBefore)
            )
        }
    }
}
