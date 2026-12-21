import Foundation
import StorageCore
import XCTest

final class SnapshotDiffTests: XCTestCase {
    func testCompareRanksTopGrowerAndClassifiesAddedRemovedShrunk() {
        let day1 = Date(timeIntervalSince1970: 1_765_497_600)
        let day8 = day1.addingTimeInterval(7 * 86_400)

        let baseline = StorageHistoryEntry(recordedAt: day1, apps: [
            StorageHistoryApp(id: "claude-desktop", allocatedBytes: 5_000_000_000),
            StorageHistoryApp(id: "cursor", allocatedBytes: 4_000_000_000),
            StorageHistoryApp(id: "ollama", allocatedBytes: 10_000_000_000),
            StorageHistoryApp(id: "trae", allocatedBytes: 2_000_000_000)
        ])
        let current = StorageHistoryEntry(recordedAt: day8, apps: [
            StorageHistoryApp(id: "claude-desktop", allocatedBytes: 5_000_000_000),
            StorageHistoryApp(id: "cursor", allocatedBytes: 3_000_000_000),
            StorageHistoryApp(id: "goose", allocatedBytes: 1_500_000_000),
            StorageHistoryApp(id: "ollama", allocatedBytes: 25_000_000_000)
        ])

        let diff = StorageSnapshotDiff.compare(baseline: baseline, current: current)
        XCTAssertEqual(diff.elapsedDays, 7)
        XCTAssertEqual(diff.baselineTotalBytes, 21_000_000_000)
        XCTAssertEqual(diff.currentTotalBytes, 34_500_000_000)
        XCTAssertEqual(diff.totalDeltaBytes, 13_500_000_000)
        XCTAssertEqual(diff.totalGrowthBytes, 16_500_000_000)
        XCTAssertEqual(diff.totalReductionBytes, 3_000_000_000)
        XCTAssertEqual(diff.addedAppCount, 1)
        XCTAssertEqual(diff.removedAppCount, 1)
        XCTAssertEqual(diff.freedBytes, 0)

        XCTAssertEqual(diff.biggestGrower?.id, "ollama")
        XCTAssertEqual(diff.biggestGrower?.deltaBytes, 15_000_000_000)
        XCTAssertEqual(diff.biggestGrower?.status, .grown)
        XCTAssertEqual(diff.biggestReducer?.id, "trae")
        XCTAssertEqual(diff.biggestReducer?.status, .removed)

        let byID = Dictionary(uniqueKeysWithValues: diff.apps.map { ($0.id, $0) })
        XCTAssertEqual(byID["goose"]?.status, .added)
        XCTAssertNil(byID["goose"]?.changePercent)
        XCTAssertEqual(byID["cursor"]?.status, .shrunk)
        XCTAssertEqual(byID["claude-desktop"]?.status, .unchanged)
        XCTAssertEqual(diff.apps.first?.id, "ollama")
    }

    func testDefaultBaselinePrefersSevenDayLookback() {
        let base = Date(timeIntervalSince1970: 1_765_000_000)
        let e1 = StorageHistoryEntry(recordedAt: base, apps: [StorageHistoryApp(id: "ollama", allocatedBytes: 1_000)])
        let e7 = StorageHistoryEntry(recordedAt: base.addingTimeInterval(7 * 86_400), apps: [StorageHistoryApp(id: "ollama", allocatedBytes: 2_000)])
        let e13 = StorageHistoryEntry(recordedAt: base.addingTimeInterval(13 * 86_400), apps: [StorageHistoryApp(id: "ollama", allocatedBytes: 3_000)])
        let e14 = StorageHistoryEntry(recordedAt: base.addingTimeInterval(14 * 86_400), apps: [StorageHistoryApp(id: "ollama", allocatedBytes: 4_000)])

        let chosen = StorageSnapshotDiff.defaultBaseline(in: [e1, e7, e13, e14], for: e14, preferredLookbackDays: 7)
        XCTAssertEqual(chosen?.recordedAt, e7.recordedAt)
    }

    func testStorageHistorySupportsAll42BuiltInToolIDs() {
        let expected: Set<String> = [
            "openai-codex", "openai-chatgpt-classic", "claude-desktop", "claude-code",
            "gemini-desktop", "gemini-cli", "gemini-web-chrome", "cursor", "windsurf",
            "antigravity", "antigravity-ide", "opencode", "ollama", "lm-studio",
            "trae", "zed", "continue-dev", "cline", "roo-code", "huggingface-cache",
            "goose", "playwright-mcp", "uv-cache", "aider", "openhands",
            "llama-cpp", "comfyui", "jan", "kilo-code", "pytorch-cache",
            "kiro-ide", "amp", "qwen-code", "warp", "claude-mem", "embedding-cache",
            "omlx", "openclaw", "modelscope-cache",
            "draw-things", "docker-models", "anythingllm",
            "cherry-studio", "macwhisper", "gpt4all",
            "pinokio", "kagglehub-cache", "superwhisper", "vllm-cache", "msty-studio", "diffusionbee", "exo", "triton-cache", "invokeai", "pixi-cache", "keras-cache", "perplexity-desktop", "conda-cache", "paddle-cache", "ocr-vision-cache", "pip-cache", "nltk-data", "ml-compiler-cache", "wandb-cache", "flashinfer-jax-cache", "nlp-models", "poetry-cache", "tts-models", "bentoml-store", "tabby-ml", "cupy-numba-cache", "flair-allennlp", "docling-models", "rembg-deepface-models", "cuda-torch-extensions", "sglang-cache", "dspy-cache", "fvcore-detectron2", "llamaindex-cache", "crawl4ai-cache", "sklearn-data", "fiftyone-zoo", "argos-translate", "fastai-cache", "tfds-data", "onnx-pyg-cache", "clearml-cache", "voiceink", "crewai-storage", "gradio-cache", "stability-matrix", "n8n-local", "langflow", "flowise", "letta", "open-webui", "foundry-local", "ramalama", "krita-ai-diffusion", "podman-ai-lab", "github-copilot-cli", "mistral-vibe", "factory-droid", "localai", "crush", "auggie", "jetbrains-junie", "pi-agent", "chatbox", "hermes-agent", "promptfoo", "rovo-dev", "kimi-code", "open-interpreter", "grok-cli", "inspect-ai", "codebuddy", "arize-phoenix", "fabric-cli", "forgecode", "pearai", "void-editor", "oh-my-pi", "zcode-cli", "amazon-q", "qoder-ide", "browser-use", "codebuff", "tabnine", "mem0", "devin-cli", "sourcegraph-cody", "plandex", "aichat", "gptme", "llm-cli", "mempalace", "agentmemory", "shell-gpt", "deepseek-harness", "chromadb-cache", "litellm-cache", "composio", "dvc-cache", "mlflow", "label-studio", "zenml", "weaviate-embedded"
        ]
        XCTAssertEqual(StorageHistory.supportedIDs.count, 148)
        XCTAssertEqual(StorageHistory.supportedIDs, expected)
    }

    func testHeadlessCLIDemoDiffJSONAndAnonymization() throws {
        let result = HeadlessReportFormatter.execute(
            arguments: ["storage-map-check", "--demo", "--diff", "--json"],
            executableName: "storage-map-check"
        )
        XCTAssertEqual(result.exitCode, 0)
        let data = try XCTUnwrap(result.stdout.data(using: .utf8))
        let payload = try JSONDecoder().decode(HeadlessDiagnosticPayload.self, from: data)
        XCTAssertEqual(payload.toolVersion, HeadlessReportFormatter.toolVersion)
        XCTAssertEqual(payload.summary.freedBytes, 0)
        let diff = try XCTUnwrap(payload.snapshotDiff)
        XCTAssertEqual(diff.elapsedDays, 7)
        XCTAssertEqual(diff.freedBytes, 0)
        XCTAssertEqual(diff.biggestGrower?.id, "ollama")
        XCTAssertEqual(diff.addedAppCount, 1)

        let anonResult = HeadlessReportFormatter.execute(
            arguments: ["storage-map-check", "--demo", "--diff", "--anonymize", "--markdown"],
            executableName: "storage-map-check"
        )
        XCTAssertEqual(anonResult.exitCode, 0)
        XCTAssertTrue(anonResult.stdout.contains("## Snapshot Diff (Read-Only"))
        XCTAssertFalse(anonResult.stdout.contains("Ollama"))
        XCTAssertFalse(anonResult.stdout.contains("/Users/"))
    }

    func testAnonymizedDiffMasksAllIdentifiers() {
        let diff = StorageSnapshotDiff.demo().anonymized()
        XCTAssertEqual(diff.freedBytes, 0)
        XCTAssertEqual(diff.biggestGrower?.id, "app-1")
        XCTAssertEqual(diff.biggestGrower?.name, "App 1")
        XCTAssertTrue(diff.apps.allSatisfy { $0.id.hasPrefix("app-") && $0.name.hasPrefix("App ") })
    }
}
