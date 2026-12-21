import Darwin
import Foundation

/// Safe, 100% read-only resolver for official AI runtime environment variables
/// (`OLLAMA_MODELS`, `HF_HOME`, `HF_HUB_CACHE`, `HUGGINGFACE_HUB_CACHE`, `HF_DATASETS_CACHE`,
/// `HF_XET_CACHE`, `HF_ASSETS_CACHE`, `LLAMA_CACHE`, `TORCH_HOME`, `UV_CACHE_DIR`,
/// `PLAYWRIGHT_BROWSERS_PATH`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, `CODEX_HOME`,
/// `CLAUDE_CONFIG_DIR`, `QWEN_HOME`, `FASTEMBED_CACHE_PATH`, `OPENCLAW_STATE_DIR`,
/// `MODELSCOPE_CACHE`, `MODELS_PATH`, `KAGGLEHUB_CACHE`, `VLLM_CACHE_ROOT`, `EXO_DEFAULT_MODELS_DIR`, `TRITON_CACHE_DIR`, `INVOKEAI_ROOT`, `PIXI_CACHE_DIR`, `RATTLER_CACHE_DIR`, `KERAS_HOME`, `CONDA_PKGS_DIRS`, `PADDLE_PDX_CACHE_HOME`, `PIP_CACHE_DIR`, `NLTK_DATA`, `TFHUB_CACHE_DIR`, `TORCHINDUCTOR_CACHE_DIR`, `TIKTOKEN_CACHE_DIR`, `WANDB_CACHE_DIR`, `WANDB_DATA_DIR`, `FLASHINFER_WORKSPACE_BASE`, `JAX_COMPILATION_CACHE_DIR`, `STANZA_RESOURCES_DIR`, `GENSIM_DATA_DIR`, `POETRY_CACHE_DIR`, `TTS_HOME`, `BENTOML_HOME`, `TABBY_ROOT`, `TABBY_MODEL_CACHE_ROOT`, `CUPY_CACHE_DIR`, `NUMBA_CACHE_DIR`, `FLAIR_CACHE_ROOT`, `ALLENNLP_CACHE_ROOT`, `DOCLING_ARTIFACTS_PATH`, `REMBG_HOME`, `U2NET_HOME`, `DEEPFACE_HOME`, `CUDA_CACHE_PATH`, `TORCH_EXTENSIONS_DIR`, `SGLANG_DG_CACHE_DIR`, `DSPY_CACHEDIR`, `FVCORE_CACHE`, `LLAMA_INDEX_CACHE_DIR`, `CRAWL4_AI_BASE_DIRECTORY`, `SCIKIT_LEARN_DATA`, `FIFTYONE_MODEL_ZOO_DIR`, `FIFTYONE_DATASET_ZOO_DIR`, `ARGOS_PACKAGES_DIR`, `FASTAI_HOME`, `TFDS_DATA_DIR`, `ONNX_HOME`, `PYG_HOME`, `CLEARML_CACHE_DIR`, `CREWAI_STORAGE_DIR`, `GRADIO_TEMP_DIR`, `N8N_USER_FOLDER`, `LANGFLOW_CONFIG_DIR`, `LANGFLOW_KNOWLEDGE_BASES_DIR`, `BLOB_STORAGE_PATH`, `LOG_PATH`, `LETTA_DIR`, `DATA_DIR`, `RAMALAMA_STORE`, `COPILOT_HOME`, `COPILOT_CACHE_HOME`, `VIBE_HOME`, `LOCALAI_MODELS_PATH`, `LOCALAI_BACKENDS_PATH`, `LOCALAI_DOWNLOAD_STAGING_PATH`, `LOCALAI_BASE_PATH`, `CRUSH_GLOBAL_DATA`, `JUNIE_HOME`, `PI_CODING_AGENT_DIR`, `PI_CODING_AGENT_SESSION_DIR`, `HERMES_HOME`, `PROMPTFOO_CACHE_PATH`, `PROMPTFOO_CONFIG_DIR`, `KIMI_SHARE_DIR`, `INTERPRETER_HOME`, `INSPECT_CACHE_DIR`, `INSPECT_LOG_DIR`, `CODEBUDDY_HOME`, `PHOENIX_WORKING_DIR`, `XDG_CONFIG_HOME`).
///
/// Safety invariants:
/// - Never follows symlinks (`lstat` checks `S_IFDIR` only; symlinks are rejected).
/// - Rejects relative paths, Playwright's `"0"` sentinel, broad OS roots (`/`, `/Library`, etc.),
///   and the user's raw home directory so a misconfigured variable can never broaden scan scope.
/// - For `HF_HOME`, scopes strictly to `hub`, `datasets`, `xet`, and `assets` subdirectories so
///   `$HF_HOME/token` and `$HF_HOME/stored_tokens` are never scanned.
/// - For `QWEN_HOME`, scopes strictly to `projects`, `sessions`, `logs`, `cache`, and `tmp`
///   subdirectories so `$QWEN_HOME/.env`, `oauth_creds.json`, and `settings.json` are never scanned.
/// - For `OPENCLAW_STATE_DIR`, scopes strictly to `agents`, `sessions`, `logs`, `tmp`, and `cache`
///   subdirectories so `openclaw.json` and gateway credentials are never scanned.
/// - For `TTS_HOME`, scopes strictly to the `tts` subdirectory; for `BENTOML_HOME`, scopes strictly
///   to `models` and `bentos` subdirectories so `.yatai.yaml` and `configuration.yaml` credentials
///   are never scanned.
/// - For `TABBY_ROOT`, scopes strictly to `models` and `index` subdirectories so `config.toml`,
///   `ee/db.sqlite`, and `events/` are never scanned.
/// - For `DEEPFACE_HOME`, scopes strictly to the `.deepface/weights` subdirectory.
/// - For `CRAWL4_AI_BASE_DIRECTORY`, scopes strictly to `.crawl4ai/cache` and `.crawl4ai/models`.
/// - For `FASTAI_HOME`, scopes strictly to `archive`, `data`, and `models` subdirectories so `config.yml` is untouched.
/// - For `ONNX_HOME`, scopes strictly to the `hub` subdirectory.
/// - For `LETTA_DIR`, scopes strictly to `logs`, `tool_execution_dir`, `mod-cache`, `chroma`, and `bin` (excluding `credentials`, `pg_uri`, `settings.json`, `sqlite.db`, `config`, and provider auth files).
/// - For `DATA_DIR` (Open WebUI), scopes strictly to `cache`, `uploads`, and `vector_db` (excluding `webui.db`, `.webui_secret_key`, `config.json`, and `l.data`).
/// - For `RAMALAMA_STORE` (and `XDG_DATA_HOME/ramalama`), scopes strictly to RamaLama's model store (excluding `~/.config/ramalama/ramalama.conf`).
/// - For `COPILOT_HOME`, scopes strictly to `session-state`, `command-history-state`, `logs`, and `plugin-data` (excluding `providers.json`, `config.json`, `mcp-oauth-config/`, `mcp-secrets/`, `settings.json`, `permissions-config.json`, `mcp-config.json`, `lsp-config.json`, and `session-store.db`).
/// - For `COPILOT_CACHE_HOME` (and `XDG_CACHE_HOME/copilot`), scopes strictly to GitHub Copilot CLI caches.
/// - For `VIBE_HOME`, scopes strictly to `logs` (excluding `.env`, `config.toml`, `config.d/`, `hooks.toml`, and `trusted_folders.toml`).
/// - For `LOCALAI_BASE_PATH`, scopes strictly to `models`, `backends`, and `downloading` subdirectories (excluding `configuration/`, `data/`, `localai.env`, and `.env`).
/// - For `CRUSH_GLOBAL_DATA` (and `XDG_DATA_HOME/crush`), scopes strictly to machine-owned data directories (excluding `~/.config/crush/crushrc`, `crush.json`, and `CRUSH_GLOBAL_CONFIG`).
/// - For `JUNIE_HOME`, scopes strictly to `sessions`, `logs`, and `cache` subdirectories (excluding `allowlist.json`, `sandbox.json`, and auth credentials).
/// - For `PI_CODING_AGENT_DIR`, scopes strictly to `sessions` (excluding `auth.json` OAuth credentials, `settings.json`, `models.json`, and `keybindings.json`); `PI_CODING_AGENT_SESSION_DIR` resolves directly to Pi's session store.
/// - For `HERMES_HOME`, scopes strictly to `sessions`, `logs`, and `cache` subdirectories (excluding `.env` API keys/tokens, `config.yaml`, `SOUL.md`, `state.db`, `memories/`, `skills/`, and `plugins/`).
/// - For `PROMPTFOO_CACHE_PATH`, resolves directly to Promptfoo's cache directory; for `PROMPTFOO_CONFIG_DIR`, scopes strictly to the `cache` subdirectory (excluding `promptfoo.db`, `promptfoo.yaml`, and `.env`).
/// - For `KIMI_SHARE_DIR`, scopes strictly to `sessions`, `logs`, and `cache` subdirectories (excluding `config.toml`, `tui.toml`, `mcp.json`, `skills/`, and provider credentials).
/// - For `INTERPRETER_HOME`, scopes strictly to `sessions`, `archived_sessions`, `logs`, and `cache` subdirectories (excluding `config.toml`, `config.yaml`, `auth.json`, `.env`, `skills/`, `plugins/`, and `logs_2.sqlite`).
/// - For `INSPECT_CACHE_DIR` and `INSPECT_LOG_DIR`, resolves directly to Inspect AI's model generation cache and eval log directories (and `XDG_CACHE_HOME/inspect_ai`).
/// - For `CODEBUDDY_HOME`, scopes strictly to `projects`, `sessions`, `logs`, and `cache` subdirectories (excluding `.env`, `env.sh`, `credentials`, `memory/`, `settings.json`, and SQLite databases).
/// - For `PHOENIX_WORKING_DIR`, scopes strictly to `traces`, `logs`, `cache`, and `exports` subdirectories (excluding `phoenix.db` and `.env`).
/// - For `XDG_CONFIG_HOME`, scopes strictly to `fabric/{sessions,logs,cache}` subdirectories (excluding `.env`, `patterns/`, and `contexts/`).
public struct EnvironmentPathResolver: Sendable {
    private static let unsafeExactRoots: Set<String> = [
        "/", "/System", "/Library", "/Applications", "/Users", "/Volumes",
        "/usr", "/bin", "/sbin", "/etc", "/var", "/private",
        "/private/var", "/private/tmp", "/tmp", "/dev"
    ]

    public let environment: [String: String]
    public let home: URL

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.environment = environment
        self.home = URL(fileURLWithPath: Self.canonicalDirectoryPath(home.path), isDirectory: true)
    }

    public func ollamaModelsURL() -> URL? {
        resolveExistingDirectory(environment["OLLAMA_MODELS"])
    }

    public func huggingFaceHubURL() -> URL? {
        if let direct = resolveExistingDirectory(environment["HF_HUB_CACHE"]) {
            return direct
        }
        if let legacy = resolveExistingDirectory(environment["HUGGINGFACE_HUB_CACHE"]) {
            return legacy
        }
        return resolveExistingDirectory(environment["HF_HOME"], subdirectory: "hub")
    }

    public func huggingFaceDatasetsURL() -> URL? {
        if let direct = resolveExistingDirectory(environment["HF_DATASETS_CACHE"]) {
            return direct
        }
        return resolveExistingDirectory(environment["HF_HOME"], subdirectory: "datasets")
    }

    public func huggingFaceXetURL() -> URL? {
        if let direct = resolveExistingDirectory(environment["HF_XET_CACHE"]) {
            return direct
        }
        return resolveExistingDirectory(environment["HF_HOME"], subdirectory: "xet")
    }

    public func huggingFaceAssetsURL() -> URL? {
        if let direct = resolveExistingDirectory(environment["HF_ASSETS_CACHE"]) {
            return direct
        }
        return resolveExistingDirectory(environment["HF_HOME"], subdirectory: "assets")
    }

    public func llamaCppCacheURL() -> URL? {
        resolveExistingDirectory(environment["LLAMA_CACHE"])
    }

    public func torchHomeURL() -> URL? {
        resolveExistingDirectory(environment["TORCH_HOME"])
    }

    public func uvCacheURL() -> URL? {
        resolveExistingDirectory(environment["UV_CACHE_DIR"])
    }

    public func playwrightBrowsersURL() -> URL? {
        // Playwright uses "0" as a sentinel meaning browsers live inside project node_modules.
        guard let raw = environment["PLAYWRIGHT_BROWSERS_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw != "0" else {
            return nil
        }
        return resolveExistingDirectory(raw)
    }

    public func openCodeDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "opencode")
    }

    public func openCodeCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "opencode")
    }

    public func codexHomeURL() -> URL? {
        resolveExistingDirectory(environment["CODEX_HOME"])
    }

    public func codexWorktreesURL() -> URL? {
        resolveExistingDirectory(environment["CODEX_HOME"], subdirectory: "worktrees")
    }

    public func claudeConfigDirURL() -> URL? {
        resolveExistingDirectory(environment["CLAUDE_CONFIG_DIR"])
    }

    public func claudeCliCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "claude-cli-nodejs")
    }

    public func qwenHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["QWEN_HOME"], subdirectory: subdirectory)
    }

    public func fastembedCacheURL() -> URL? {
        resolveExistingDirectory(environment["FASTEMBED_CACHE_PATH"])
    }

    public func openClawStateSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["OPENCLAW_STATE_DIR"], subdirectory: subdirectory)
    }

    public func modelScopeCacheURL() -> URL? {
        resolveExistingDirectory(environment["MODELSCOPE_CACHE"])
    }

    public func dockerModelsPathURL() -> URL? {
        resolveExistingDirectory(environment["MODELS_PATH"])
    }

    public func whisperCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "whisper")
    }

    public func kaggleHubCacheURL() -> URL? {
        resolveExistingDirectory(environment["KAGGLEHUB_CACHE"])
    }

    public func vllmCacheURL() -> URL? {
        resolveExistingDirectory(environment["VLLM_CACHE_ROOT"])
    }

    public func exoDefaultModelsURL() -> URL? {
        resolveExistingDirectory(environment["EXO_DEFAULT_MODELS_DIR"])
    }

    public func tritonCacheURL() -> URL? {
        resolveExistingDirectory(environment["TRITON_CACHE_DIR"])
    }

    public func invokeAIModelsURL() -> URL? {
        resolveExistingDirectory(environment["INVOKEAI_ROOT"], subdirectory: "models")
    }

    public func invokeAICacheURL() -> URL? {
        resolveExistingDirectory(environment["INVOKEAI_ROOT"], subdirectory: "cache")
    }

    public func pixiCacheURL() -> URL? {
        if let direct = resolveExistingDirectory(environment["PIXI_CACHE_DIR"]) {
            return direct
        }
        if let rattler = resolveExistingDirectory(environment["RATTLER_CACHE_DIR"]) {
            return rattler
        }
        return resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "pixi")
    }

    public func kerasModelsURL() -> URL? {
        resolveExistingDirectory(environment["KERAS_HOME"], subdirectory: "models")
    }

    public func kerasDatasetsURL() -> URL? {
        resolveExistingDirectory(environment["KERAS_HOME"], subdirectory: "datasets")
    }

    public func condaPkgsURLs() -> [URL] {
        guard let raw = environment["CONDA_PKGS_DIRS"] else { return [] }
        var seen: Set<String> = []
        var urls: [URL] = []
        for entry in raw.split(separator: ":") {
            if let url = resolveExistingDirectory(String(entry)), seen.insert(url.path).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    public func paddleXCacheURL() -> URL? {
        resolveExistingDirectory(environment["PADDLE_PDX_CACHE_HOME"])
    }

    public func pipCacheURL() -> URL? {
        resolveExistingDirectory(environment["PIP_CACHE_DIR"])
    }

    public func nltkDataURLs() -> [URL] {
        guard let raw = environment["NLTK_DATA"] else { return [] }
        var seen: Set<String> = []
        var urls: [URL] = []
        for entry in raw.split(separator: ":") {
            if let url = resolveExistingDirectory(String(entry)), seen.insert(url.path).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    public func tfHubCacheURL() -> URL? {
        resolveExistingDirectory(environment["TFHUB_CACHE_DIR"])
    }

    public func torchInductorCacheURL() -> URL? {
        resolveExistingDirectory(environment["TORCHINDUCTOR_CACHE_DIR"])
    }

    public func tiktokenCacheURL() -> URL? {
        resolveExistingDirectory(environment["TIKTOKEN_CACHE_DIR"])
    }

    public func wandbCacheURL() -> URL? {
        resolveExistingDirectory(environment["WANDB_CACHE_DIR"])
    }

    public func wandbDataURL() -> URL? {
        resolveExistingDirectory(environment["WANDB_DATA_DIR"])
    }

    public func flashInferCacheURL() -> URL? {
        resolveExistingDirectory(environment["FLASHINFER_WORKSPACE_BASE"], subdirectory: ".cache/flashinfer")
    }

    public func jaxCompilationCacheURL() -> URL? {
        resolveExistingDirectory(environment["JAX_COMPILATION_CACHE_DIR"])
    }

    public func stanzaResourcesURL() -> URL? {
        resolveExistingDirectory(environment["STANZA_RESOURCES_DIR"])
    }

    public func gensimDataURL() -> URL? {
        resolveExistingDirectory(environment["GENSIM_DATA_DIR"])
    }

    public func poetryCacheURL() -> URL? {
        resolveExistingDirectory(environment["POETRY_CACHE_DIR"])
    }

    public func ttsHomeModelsURL() -> URL? {
        resolveExistingDirectory(environment["TTS_HOME"], subdirectory: "tts")
    }

    public func ttsXdgDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "tts")
    }

    public func barkCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "suno/bark_v0")
    }

    public func bentoMLModelsURL() -> URL? {
        resolveExistingDirectory(environment["BENTOML_HOME"], subdirectory: "models")
    }

    public func bentoMLBentosURL() -> URL? {
        resolveExistingDirectory(environment["BENTOML_HOME"], subdirectory: "bentos")
    }

    public func tabbyModelsURL() -> URL? {
        resolveExistingDirectory(environment["TABBY_ROOT"], subdirectory: "models")
    }

    public func tabbyIndexURL() -> URL? {
        resolveExistingDirectory(environment["TABBY_ROOT"], subdirectory: "index")
    }

    public func tabbyModelCacheRootURL() -> URL? {
        resolveExistingDirectory(environment["TABBY_MODEL_CACHE_ROOT"])
    }

    public func cupyCacheURL() -> URL? {
        resolveExistingDirectory(environment["CUPY_CACHE_DIR"])
    }

    public func numbaCacheURL() -> URL? {
        resolveExistingDirectory(environment["NUMBA_CACHE_DIR"])
    }

    public func numbaXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "numba")
    }

    public func flairCacheURL() -> URL? {
        resolveExistingDirectory(environment["FLAIR_CACHE_ROOT"])
    }

    public func allenNLPCacheURL() -> URL? {
        resolveExistingDirectory(environment["ALLENNLP_CACHE_ROOT"])
    }

    public func doclingArtifactsURL() -> URL? {
        resolveExistingDirectory(environment["DOCLING_ARTIFACTS_PATH"])
    }

    public func doclingXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "docling/models")
    }

    public func rembgHomeURL() -> URL? {
        resolveExistingDirectory(environment["REMBG_HOME"])
    }

    public func rembgXdgDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "rembg")
    }

    public func u2netHomeURL() -> URL? {
        resolveExistingDirectory(environment["U2NET_HOME"])
    }

    public func deepFaceWeightsURL() -> URL? {
        resolveExistingDirectory(environment["DEEPFACE_HOME"], subdirectory: ".deepface/weights")
    }

    public func cudaCacheURL() -> URL? {
        resolveExistingDirectory(environment["CUDA_CACHE_PATH"])
    }

    public func torchExtensionsURL() -> URL? {
        resolveExistingDirectory(environment["TORCH_EXTENSIONS_DIR"])
    }

    public func sglangDGCacheURL() -> URL? {
        resolveExistingDirectory(environment["SGLANG_DG_CACHE_DIR"])
    }

    public func sglangXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "sglang")
    }

    public func dspyCacheURL() -> URL? {
        resolveExistingDirectory(environment["DSPY_CACHEDIR"])
    }

    public func fvcoreCacheURL() -> URL? {
        resolveExistingDirectory(environment["FVCORE_CACHE"])
    }

    public func llamaIndexCacheURL() -> URL? {
        resolveExistingDirectory(environment["LLAMA_INDEX_CACHE_DIR"])
    }

    public func llamaIndexXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "llama_index")
    }

    public func crawl4AICacheURL() -> URL? {
        resolveExistingDirectory(environment["CRAWL4_AI_BASE_DIRECTORY"], subdirectory: ".crawl4ai/cache")
    }

    public func crawl4AIModelsURL() -> URL? {
        resolveExistingDirectory(environment["CRAWL4_AI_BASE_DIRECTORY"], subdirectory: ".crawl4ai/models")
    }

    public func scikitLearnDataURL() -> URL? {
        resolveExistingDirectory(environment["SCIKIT_LEARN_DATA"])
    }

    public func fiftyOneModelZooURL() -> URL? {
        resolveExistingDirectory(environment["FIFTYONE_MODEL_ZOO_DIR"])
    }

    public func fiftyOneDatasetZooURL() -> URL? {
        resolveExistingDirectory(environment["FIFTYONE_DATASET_ZOO_DIR"])
    }

    public func argosPackagesURL() -> URL? {
        resolveExistingDirectory(environment["ARGOS_PACKAGES_DIR"])
    }

    public func argosXdgPackagesURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "argos-translate/packages")
    }

    public func argosXdgDownloadsURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "argos-translate/downloads")
    }

    public func fastAIArchiveURL() -> URL? {
        resolveExistingDirectory(environment["FASTAI_HOME"], subdirectory: "archive")
    }

    public func fastAIDataURL() -> URL? {
        resolveExistingDirectory(environment["FASTAI_HOME"], subdirectory: "data")
    }

    public func fastAIModelsURL() -> URL? {
        resolveExistingDirectory(environment["FASTAI_HOME"], subdirectory: "models")
    }

    public func tfdsDataURL() -> URL? {
        resolveExistingDirectory(environment["TFDS_DATA_DIR"])
    }

    public func onnxHubURL() -> URL? {
        resolveExistingDirectory(environment["ONNX_HOME"], subdirectory: "hub")
    }

    public func pygHomeURL() -> URL? {
        resolveExistingDirectory(environment["PYG_HOME"])
    }

    public func clearMLCacheURL() -> URL? {
        resolveExistingDirectory(environment["CLEARML_CACHE_DIR"])
    }

    public func crewAIStorageURL() -> URL? {
        resolveExistingDirectory(environment["CREWAI_STORAGE_DIR"])
    }

    public func gradioTempURL() -> URL? {
        resolveExistingDirectory(environment["GRADIO_TEMP_DIR"])
    }

    public func n8nUserFolderSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["N8N_USER_FOLDER"], subdirectory: ".n8n/" + subdirectory)
    }

    public func langflowConfigDirURL() -> URL? {
        resolveExistingDirectory(environment["LANGFLOW_CONFIG_DIR"])
    }

    public func langflowKnowledgeBasesURL() -> URL? {
        resolveExistingDirectory(environment["LANGFLOW_KNOWLEDGE_BASES_DIR"])
    }

    public func flowiseBlobStorageURL() -> URL? {
        resolveExistingDirectory(environment["BLOB_STORAGE_PATH"])
    }

    public func flowiseLogPathURL() -> URL? {
        resolveExistingDirectory(environment["LOG_PATH"])
    }

    public func lettaSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["LETTA_DIR"], subdirectory: subdirectory)
    }

    public func openWebUIDataSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["DATA_DIR"], subdirectory: subdirectory)
    }

    public func ramalamaStoreURL() -> URL? {
        resolveExistingDirectory(environment["RAMALAMA_STORE"])
    }

    public func ramalamaXdgDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "ramalama")
    }

    public func copilotHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["COPILOT_HOME"], subdirectory: subdirectory)
    }

    public func copilotCacheURL() -> URL? {
        resolveExistingDirectory(environment["COPILOT_CACHE_HOME"])
    }

    public func copilotXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "copilot")
    }

    public func vibeHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["VIBE_HOME"], subdirectory: subdirectory)
    }

    public func localAIModelsURL() -> URL? {
        resolveExistingDirectory(environment["LOCALAI_MODELS_PATH"])
    }

    public func localAIBackendsURL() -> URL? {
        resolveExistingDirectory(environment["LOCALAI_BACKENDS_PATH"])
    }

    public func localAIDownloadStagingURL() -> URL? {
        resolveExistingDirectory(environment["LOCALAI_DOWNLOAD_STAGING_PATH"])
    }

    public func localAIBaseSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["LOCALAI_BASE_PATH"], subdirectory: subdirectory)
    }

    public func crushGlobalDataURL() -> URL? {
        resolveExistingDirectory(environment["CRUSH_GLOBAL_DATA"])
    }

    public func crushXdgDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "crush")
    }

    public func junieHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["JUNIE_HOME"], subdirectory: subdirectory)
    }

    public func piAgentSessionsURL() -> URL? {
        resolveExistingDirectory(environment["PI_CODING_AGENT_DIR"], subdirectory: "sessions")
    }

    public func piSessionDirURL() -> URL? {
        resolveExistingDirectory(environment["PI_CODING_AGENT_SESSION_DIR"])
    }

    public func hermesHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["HERMES_HOME"], subdirectory: subdirectory)
    }

    public func promptfooCachePathURL() -> URL? {
        resolveExistingDirectory(environment["PROMPTFOO_CACHE_PATH"])
    }

    public func promptfooConfigCacheURL() -> URL? {
        resolveExistingDirectory(environment["PROMPTFOO_CONFIG_DIR"], subdirectory: "cache")
    }

    public func kimiShareSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["KIMI_SHARE_DIR"], subdirectory: subdirectory)
    }

    public func interpreterHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["INTERPRETER_HOME"], subdirectory: subdirectory)
    }

    public func inspectCacheDirURL() -> URL? {
        resolveExistingDirectory(environment["INSPECT_CACHE_DIR"])
    }

    public func inspectLogDirURL() -> URL? {
        resolveExistingDirectory(environment["INSPECT_LOG_DIR"])
    }

    public func inspectXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "inspect_ai")
    }

    public func codeBuddyHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["CODEBUDDY_HOME"], subdirectory: subdirectory)
    }

    public func phoenixWorkingDirSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["PHOENIX_WORKING_DIR"], subdirectory: subdirectory)
    }

    public func fabricXdgConfigSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["XDG_CONFIG_HOME"], subdirectory: "fabric/\(subdirectory)")
    }

    public func browserUseConfigSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["BROWSER_USE_CONFIG_DIR"], subdirectory: subdirectory)
    }

    public func browserUseProfilesURL() -> URL? {
        resolveExistingDirectory(environment["BROWSER_USE_PROFILES_DIR"])
    }

    public func browserUseXdgConfigSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["XDG_CONFIG_HOME"], subdirectory: "browseruse/\(subdirectory)")
    }

    public func codebuffDataSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["CODEBUFF_DATA_DIR"], subdirectory: subdirectory)
    }

    public func mem0DirSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["MEM0_DIR"], subdirectory: subdirectory)
    }

    public func devinXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "devin")
    }

    public func devinXdgStateURL() -> URL? {
        resolveExistingDirectory(environment["XDG_STATE_HOME"], subdirectory: "devin")
    }

    public func plandexHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["PLANDEX_HOME"], subdirectory: subdirectory)
    }

    public func aichatConfigSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["AICHAT_CONFIG_DIR"], subdirectory: subdirectory)
    }

    public func aichatSessionsURL() -> URL? {
        resolveExistingDirectory(environment["AICHAT_SESSIONS_DIR"])
    }

    public func aichatRagsURL() -> URL? {
        resolveExistingDirectory(environment["AICHAT_RAGS_DIR"])
    }

    public func gptmeLogsHomeURL() -> URL? {
        resolveExistingDirectory(environment["GPTME_LOGS_HOME"])
    }

    public func gptmeXdgDataLogsURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "gptme/logs")
    }

    public func llmUserPathSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["LLM_USER_PATH"], subdirectory: subdirectory)
    }

    public func mempalacePalacePathURL() -> URL? {
        resolveExistingDirectory(environment["MEMPALACE_PALACE_PATH"])
    }

    public func agentmemoryXdgDataSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "agentmemory/\(subdirectory)")
    }

    public func shellGptChatCachePathURL() -> URL? {
        resolveExistingDirectory(environment["CHAT_CACHE_PATH"])
    }

    public func shellGptCachePathURL() -> URL? {
        resolveExistingDirectory(environment["CACHE_PATH"])
    }

    public func dshHomeSubdirectoryURL(_ subdirectory: String) -> URL? {
        resolveExistingDirectory(environment["DSH_HOME"], subdirectory: subdirectory)
    }

    public func chromaXdgOnnxModelsURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "chroma/onnx_models")
    }

    public func litellmCacheDirURL() -> URL? {
        resolveExistingDirectory(environment["LITELLM_CACHE_DIR"])
    }

    public func litellmXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "litellm")
    }

    public func composioCacheDirURL() -> URL? {
        resolveExistingDirectory(environment["COMPOSIO_CACHE_DIR"])
    }

    public func dvcSiteCacheDirURL() -> URL? {
        resolveExistingDirectory(environment["DVC_SITE_CACHE_DIR"])
    }

    public func dvcXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "dvc")
    }

    public func mlflowArtifactRootURL() -> URL? {
        resolveExistingDirectory(environment["MLFLOW_ARTIFACT_ROOT"])
    }

    public func mlflowXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "mlflow")
    }

    public func labelStudioMediaDirURL() -> URL? {
        resolveExistingDirectory(environment["LABEL_STUDIO_BASE_DATA_DIR"], subdirectory: "media")
    }

    public func labelStudioExportDirURL() -> URL? {
        resolveExistingDirectory(environment["LABEL_STUDIO_BASE_DATA_DIR"], subdirectory: "export")
    }

    public func zenmlLocalStoresDirURL() -> URL? {
        resolveExistingDirectory(environment["ZENML_CONFIG_PATH"], subdirectory: "local_stores")
    }

    public func weaviatePersistenceDataPathURL() -> URL? {
        resolveExistingDirectory(environment["PERSISTENCE_DATA_PATH"])
    }

    public func weaviateEmbeddedXdgCacheURL() -> URL? {
        resolveExistingDirectory(environment["XDG_CACHE_HOME"], subdirectory: "weaviate-embedded")
    }

    public func weaviateXdgDataURL() -> URL? {
        resolveExistingDirectory(environment["XDG_DATA_HOME"], subdirectory: "weaviate")
    }

    public func resolveExistingDirectory(_ rawValue: String?, subdirectory: String? = nil) -> URL? {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "0" else { return nil }

        let expanded: String
        if trimmed == "~" {
            expanded = home.path
        } else if trimmed.hasPrefix("~/") {
            expanded = home.appendingPathComponent(String(trimmed.dropFirst(2))).path
        } else if trimmed.hasPrefix("/") {
            expanded = trimmed
        } else {
            return nil
        }

        // Preserve `/private/var` and `/private/tmp` prefixes instead of calling
        // `standardizedFileURL`, which strips `/private` on macOS and causes
        // StorageScanner's `O_NOFOLLOW` traversal to fail with ELOOP on `/var`.
        let baseURL = URL(fileURLWithPath: expanded, isDirectory: true).standardized
        let baseNormalizedPath = Self.canonicalDirectoryPath(baseURL.path)

        var candidateURL = baseURL
        if let subdirectory, !subdirectory.isEmpty {
            // Also verify the base directory itself is a real directory (not a symlink)
            // because POSIX `lstat` on `base/subdir` traverses symlinks in `base`.
            var baseInfo = stat()
            guard lstat(baseNormalizedPath, &baseInfo) == 0,
                  (baseInfo.st_mode & S_IFMT) == S_IFDIR else {
                return nil
            }
            candidateURL = baseURL.appendingPathComponent(subdirectory, isDirectory: true).standardized
        }

        let normalizedPath = Self.canonicalDirectoryPath(candidateURL.path)
        guard !Self.unsafeExactRoots.contains(normalizedPath),
              normalizedPath != Self.canonicalDirectoryPath(home.path) else {
            return nil
        }

        // Strict lstat check: only real directories qualify; symlinks are never followed.
        var info = stat()
        guard lstat(normalizedPath, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }

        return URL(fileURLWithPath: normalizedPath, isDirectory: true)
    }

    func normalizedDirectoryPath(_ path: String) -> String {
        Self.canonicalDirectoryPath(path)
    }

    private static func canonicalDirectoryPath(_ path: String) -> String {
        var result = URL(fileURLWithPath: path, isDirectory: true).standardized.path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        if result.hasPrefix("/var/") {
            return "/private" + result
        }
        if result.hasPrefix("/tmp/") {
            return "/private" + result
        }
        return result
    }
}
