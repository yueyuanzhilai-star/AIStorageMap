import Darwin
import Foundation

public struct AppDiscovery: Sendable {
    public init() {}

    public func discover() -> [ScanTarget] {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        return discover(
            home: home,
            systemApplications: URL(fileURLWithPath: "/Applications", isDirectory: true),
            environment: ProcessInfo.processInfo.environment
        )
    }

    func discover(
        home: URL,
        systemApplications: URL,
        environment: [String: String] = [:]
    ) -> [ScanTarget] {
        let env = EnvironmentPathResolver(environment: environment, home: home)
        let applicationFolders = [systemApplications, home.appendingPathComponent("Applications", isDirectory: true)]
        let inventory = installedBundles(in: applicationFolders)
        let knownApps = Self.rules.compactMap { rule -> ScanTarget? in
            let locations = rule.id == "cursor" ? rule.locations + cursorTranscripts(under: home) : rule.locations
            let envRoots = extraEnvironmentRoots(for: rule.id, resolver: env)

            if let bundleID = rule.bundleID, let bundle = inventory.bundles[bundleID] {
                let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                let merged = mergeRoots(roots(for: locations, under: home), extra: envRoots)
                return ScanTarget(id: rule.id, name: rule.name, version: version,
                                  roots: merged, desktopInstallation: .installed)
            }

            let desktopLocations = locations.filter { location in
                rule.leftoverRoots.contains { location.path == $0 || location.path.hasPrefix($0 + "/") }
            }
            let markers = locations.filter { rule.dataMarkers.contains($0.path) }
            let hasProfile = hasDataMarkers(markers, under: home) || !envRoots.isEmpty
            if hasDataMarkers(desktopLocations, under: home) {
                // Keep the existing inventory for known local profiles, and scope the residual estimate separately.
                let desktopPaths = Set(desktopLocations.map(\.path))
                let base = roots(for: hasProfile ? locations : desktopLocations, under: home,
                                 desktopLeftoverPaths: desktopPaths)
                return ScanTarget(id: rule.id, name: rule.name,
                                  roots: mergeRoots(base, extra: envRoots),
                                  desktopInstallation: inventory.complete ? .bundleNotFoundInApplications : nil)
            }

            guard hasProfile else { return nil }
            let name = rule.id == "openai-codex" ? L10n.text("Codex Local Data") : rule.name
            return ScanTarget(id: rule.id, name: name,
                              roots: mergeRoots(roots(for: locations, under: home), extra: envRoots))
        }
        let localTools = [
            claudeCode(under: home, env: env),
            geminiCLI(under: home),
            geminiChromeWeb(under: home),
            continueAssistant(under: home),
            clineAgent(under: home),
            rooCodeAgent(under: home),
            huggingFaceCache(under: home, env: env),
            gooseAgent(under: home),
            playwrightMCPCache(under: home, env: env),
            uvRuntimeCache(under: home, env: env),
            aiderAgent(under: home),
            openHandsAgent(under: home),
            llamaCppCache(under: home, env: env),
            comfyUIDesktop(under: home),
            janLocalAI(under: home),
            kiloCodeAgent(under: home),
            pytorchWhisperCache(under: home, env: env),
            ampAgent(under: home),
            qwenCodeAgent(under: home, env: env),
            claudeMem(under: home),
            embeddingCache(under: home, env: env),
            omlxServer(under: home),
            openClawAgent(under: home, env: env),
            modelScopeCache(under: home, env: env),
            drawThings(under: home),
            dockerModelRunner(under: home, env: env),
            anythingLLMDesktop(under: home),
            cherryStudio(under: home),
            macWhisper(under: home),
            gpt4All(under: home),
            pinokio(under: home),
            kaggleHubCache(under: home, env: env),
            superwhisper(under: home),
            vllmCache(under: home, env: env),
            mstyStudio(under: home),
            diffusionBee(under: home),
            exo(under: home, env: env),
            tritonCache(under: home, env: env),
            invokeAI(under: home, env: env),
            pixiCache(under: home, env: env),
            kerasCache(under: home, env: env),
            perplexityDesktop(under: home),
            condaCache(under: home, env: env),
            paddleCache(under: home, env: env),
            ocrVisionCache(under: home),
            pipCache(under: home, env: env),
            nltkData(under: home, env: env),
            mlCompilerCache(under: home, env: env),
            wandbCache(under: home, env: env),
            flashInferJaxCache(under: home, env: env),
            nlpModels(under: home, env: env),
            poetryCache(under: home, env: env),
            ttsModels(under: home, env: env),
            bentoMLStore(under: home, env: env),
            tabbyML(under: home, env: env),
            cupyNumbaCache(under: home, env: env),
            flairAllenNLPModels(under: home, env: env),
            doclingModels(under: home, env: env),
            rembgDeepFaceModels(under: home, env: env),
            cudaTorchExtensionsCache(under: home, env: env),
            sglangCache(under: home, env: env),
            dspyCache(under: home, env: env),
            fvcoreDetectron2Cache(under: home, env: env),
            llamaIndexCache(under: home, env: env),
            crawl4AICache(under: home, env: env),
            sklearnData(under: home, env: env),
            fiftyOneZoo(under: home, env: env),
            argosTranslate(under: home, env: env),
            fastAICache(under: home, env: env),
            tfdsData(under: home, env: env),
            onnxPygCache(under: home, env: env),
            clearMLCache(under: home, env: env),
            voiceInk(under: home),
            crewAIStorage(under: home, env: env),
            gradioCache(under: home, env: env),
            stabilityMatrix(under: home),
            n8nLocal(under: home, env: env),
            langflow(under: home, env: env),
            flowise(under: home, env: env),
            letta(under: home, env: env),
            openWebUI(under: home, env: env),
            foundryLocal(under: home),
            ramalama(under: home, env: env),
            kritaAIDiffusion(under: home),
            podmanAILab(under: home),
            githubCopilotCLI(under: home, env: env),
            mistralVibe(under: home, env: env),
            factoryDroid(under: home),
            localAI(under: home, env: env),
            crushAgent(under: home, env: env),
            auggieCLI(under: home),
            jetbrainsJunie(under: home, env: env),
            piCodingAgent(under: home, env: env),
            chatboxDesktop(under: home),
            hermesAgent(under: home, env: env),
            promptfoo(under: home, env: env),
            rovoDevCLI(under: home),
            kimiCodeCLI(under: home, env: env),
            openInterpreter(under: home, env: env),
            grokCLI(under: home),
            inspectAI(under: home, env: env),
            codeBuddy(under: home, env: env),
            arizePhoenix(under: home, env: env),
            fabricCLI(under: home, env: env),
            forgeCode(under: home),
            pearAI(under: home),
            voidEditor(under: home),
            ohMyPi(under: home),
            zcodeCLI(under: home),
            amazonQ(under: home),
            qoderIDE(under: home),
            browserUse(under: home, env: env),
            codebuff(under: home, env: env),
            tabnine(under: home),
            mem0(under: home, env: env),
            devinCLI(under: home, env: env),
            sourcegraphCody(under: home),
            plandex(under: home, env: env),
            aichat(under: home, env: env),
            gptme(under: home, env: env),
            llmCLI(under: home, env: env),
            mempalace(under: home, env: env),
            agentmemory(under: home, env: env),
            shellGPT(under: home, env: env),
            deepseekHarness(under: home, env: env),
            chromadbCache(under: home, env: env),
            litellmCache(under: home, env: env),
            composio(under: home, env: env),
            dvcCache(under: home, env: env),
            mlflow(under: home, env: env),
            labelStudio(under: home, env: env),
            zenml(under: home, env: env),
            weaviateEmbedded(under: home, env: env)
        ].compactMap { $0 }
        return knownApps + localTools
    }

    public static func displayName(for appID: String) -> String {
        if let rule = rules.first(where: { $0.id == appID }) {
            return rule.name
        }
        switch appID {
        case "claude-code": return L10n.text("Claude Code")
        case "gemini-cli": return L10n.text("Gemini CLI")
        case "gemini-web-chrome": return L10n.text("Gemini Web · Chrome IndexedDB")
        case "continue-dev": return L10n.text("Continue")
        case "cline": return L10n.text("Cline")
        case "roo-code": return L10n.text("Roo Code")
        case "huggingface-cache": return L10n.text("Hugging Face Cache")
        case "goose": return "Goose"
        case "playwright-mcp": return "Playwright / Browser MCP"
        case "uv-cache": return "uv Cache"
        case "aider": return "Aider"
        case "openhands": return "OpenHands"
        case "llama-cpp": return "llama.cpp"
        case "comfyui": return "ComfyUI"
        case "jan": return "Jan"
        case "kilo-code": return "Kilo Code"
        case "pytorch-cache": return "PyTorch / Whisper Cache"
        case "amp": return "Amp"
        case "qwen-code": return "Qwen Code"
        case "claude-mem": return "Claude-Mem"
        case "embedding-cache": return "FastEmbed / Chroma Cache"
        case "omlx": return "oMLX"
        case "openclaw": return "OpenClaw"
        case "modelscope-cache": return "ModelScope Cache"
        case "draw-things": return "Draw Things"
        case "docker-models": return "Docker Model Runner"
        case "anythingllm": return "AnythingLLM"
        case "cherry-studio": return "Cherry Studio"
        case "macwhisper": return "MacWhisper"
        case "gpt4all": return "GPT4All"
        case "pinokio": return "Pinokio"
        case "kagglehub-cache": return "KaggleHub Cache"
        case "superwhisper": return "Superwhisper"
        case "vllm-cache": return "vLLM Cache"
        case "msty-studio": return "Msty Studio"
        case "diffusionbee": return "DiffusionBee"
        case "exo": return "EXO"
        case "triton-cache": return "Triton Cache"
        case "invokeai": return "InvokeAI"
        case "pixi-cache": return "Pixi / Rattler Cache"
        case "keras-cache": return "Keras Cache"
        case "perplexity-desktop": return "Perplexity"
        case "conda-cache": return "Conda / Mamba Cache"
        case "paddle-cache": return "PaddleOCR / PaddleX"
        case "ocr-vision-cache": return "EasyOCR / InsightFace"
        case "pip-cache": return "pip Wheel Cache"
        case "nltk-data": return "NLTK Data"
        case "ml-compiler-cache": return "TorchInductor / TFHub / Tiktoken"
        case "wandb-cache": return "Weights & Biases Cache"
        case "flashinfer-jax-cache": return "FlashInfer / JAX Cache"
        case "nlp-models": return "Stanza / Gensim Models"
        case "poetry-cache": return "Poetry Cache"
        case "tts-models": return "Coqui TTS / Bark"
        case "bentoml-store": return "BentoML Store"
        case "tabby-ml": return "Tabby (TabbyML)"
        case "cupy-numba-cache": return "CuPy / Numba JIT Cache"
        case "flair-allennlp": return "Flair / AllenNLP Models"
        case "docling-models": return "Docling Models"
        case "rembg-deepface-models": return "Rembg / DeepFace Models"
        case "cuda-torch-extensions": return "CUDA / PyTorch Extensions Cache"
        case "sglang-cache": return "SGLang Cache"
        case "dspy-cache": return "DSPy Cache"
        case "fvcore-detectron2": return "Detectron2 / fvcore Cache"
        case "llamaindex-cache": return "LlamaIndex Cache"
        case "crawl4ai-cache": return "Crawl4AI Cache"
        case "sklearn-data": return "scikit-learn Data"
        case "fiftyone-zoo": return "FiftyOne Zoo"
        case "argos-translate": return "Argos Translate"
        case "fastai-cache": return "fastai Data & Models"
        case "tfds-data": return "TensorFlow Datasets"
        case "onnx-pyg-cache": return "ONNX Hub / PyG"
        case "clearml-cache": return "ClearML Cache"
        case "voiceink": return "VoiceInk"
        case "crewai-storage": return "CrewAI Storage"
        case "gradio-cache": return "Gradio Temp Cache"
        case "stability-matrix": return "Stability Matrix"
        case "n8n-local": return "n8n Local"
        case "langflow": return "Langflow"
        case "flowise": return "Flowise"
        case "letta": return "Letta"
        case "open-webui": return "Open WebUI"
        case "foundry-local": return "Foundry Local"
        case "ramalama": return "RamaLama"
        case "krita-ai-diffusion": return "Krita AI Diffusion"
        case "podman-ai-lab": return "Podman AI Lab"
        case "github-copilot-cli": return "GitHub Copilot CLI"
        case "mistral-vibe": return "Mistral Vibe"
        case "factory-droid": return "Factory Droid"
        case "localai": return "LocalAI"
        case "crush": return "Crush"
        case "auggie": return "Auggie CLI"
        case "jetbrains-junie": return "JetBrains Junie"
        case "pi-agent": return "Pi Coding Agent"
        case "chatbox": return "Chatbox"
        case "hermes-agent": return "Hermes Agent"
        case "promptfoo": return "Promptfoo"
        case "rovo-dev": return "Rovo Dev CLI"
        case "kimi-code": return "Kimi Code CLI"
        case "open-interpreter": return "Open Interpreter"
        case "grok-cli": return "Grok CLI"
        case "inspect-ai": return "Inspect AI"
        case "codebuddy": return "CodeBuddy"
        case "arize-phoenix": return "Arize Phoenix"
        case "fabric-cli": return "Fabric"
        case "forgecode": return "ForgeCode"
        case "pearai": return "PearAI"
        case "void-editor": return "Void"
        case "oh-my-pi": return "Oh My Pi"
        case "zcode-cli": return "ZCode"
        case "amazon-q": return "Amazon Q"
        case "qoder-ide": return "Qoder"
        case "browser-use": return "Browser Use"
        case "codebuff": return "Codebuff"
        case "tabnine": return "Tabnine"
        case "mem0": return "Mem0"
        case "devin-cli": return "Devin CLI"
        case "sourcegraph-cody": return "Sourcegraph Cody"
        case "plandex": return "Plandex"
        case "aichat": return "AIChat"
        case "gptme": return "gptme"
        case "llm-cli": return "LLM CLI"
        case "mempalace": return "MemPalace"
        case "agentmemory": return "AgentMemory"
        case "shell-gpt": return "Shell-GPT"
        case "deepseek-harness": return "DeepSeek Harness"
        case "chromadb-cache": return "ChromaDB Cache"
        case "litellm-cache": return "LiteLLM Cache"
        case "composio": return "Composio"
        case "dvc-cache": return "DVC Cache"
        case "mlflow": return "MLflow"
        case "label-studio": return "Label Studio"
        case "zenml": return "ZenML"
        case "weaviate-embedded": return "Weaviate Embedded"
        default: return appID
        }
    }

    private func claudeCode(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        let locations = [
            Location(".claude/projects", .sessions, .workHistory),
            Location(".claude/file-history", .sessions, .workHistory),
            Location(".claude/history.jsonl", .sessions, .workHistory, kind: .file),
            Location(".claude/settings.json", .appData, .appState, kind: .file),
            Location(".claude/plugins", .appData, .appState),
            Location(".claude/remote/ccd-cli", .environment, .runtime),
            Location(".claude/debug", .logs, .diagnosticLog),
            Location(".claude/shell-snapshots", .cache, .temporary),
            Location(".local/share/claude/versions", .environment, .runtime),
            Location("Library/Caches/claude-cli-nodejs", .logs, .diagnosticLog),
            Location(".cache/claude-cli-nodejs", .logs, .diagnosticLog)
        ]
        let state = Location(".claude", .appData, .appState)
        var extra: [ScanRoot] = []
        if let configDir = env.claudeConfigDirURL() {
            extra.append(ScanRoot(url: configDir, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let cliCache = env.claudeCliCacheURL() {
            extra.append(ScanRoot(url: cliCache, category: .logs, role: .diagnosticLog, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "claude-code", name: L10n.text("Claude Code"), markers: locations,
                         locations: locations + [state], extraRoots: extra, under: home)
    }

    private func geminiCLI(under home: URL) -> ScanTarget? {
        let runtimes = SessionIndex.geminiRuntimeRoots.map { $0.joined(separator: "/") }
        let projectStates = runtimes.map { $0 + "/tmp" }
        let projectHistory = projectStates.flatMap { state in
            directoryNames(in: state, under: home).flatMap { directory in
                let project = state + "/" + directory
                return [
                    Location(project + "/chats", .sessions, .workHistory),
                    Location(project + "/checkpoints", .sessions, .workHistory),
                    Location(project + "/shell_history", .sessions, .workHistory, kind: .file)
                ]
            }
        }
        let markers = [
            Location(".gemini/settings.json", .appData, .appState, kind: .file),
            Location(".gemini/extensions", .appData, .appState)
        ] + runtimes.map { Location($0 + "/history", .sessions, .workHistory) } + projectHistory
        // Other tools share .gemini. Scan only the known Gemini CLI data locations.
        let state = projectStates.map { Location($0, .appData, .appState) }
        return localData(id: "gemini-cli", name: L10n.text("Gemini CLI"), markers: markers,
                         locations: markers + state, under: home)
    }

    private func geminiChromeWeb(under home: URL) -> ScanTarget? {
        // Chromium's first-party default IndexedDB bucket uses the serialized
        // HTTPS origin and encodes its default port as 0. Shared or bucket-ID
        // locations cannot be attributed through directory metadata alone.
        let site = "Library/Application Support/Google/Chrome/Default/IndexedDB/https_gemini.google.com_0"
        let locations = [
            Location(site + ".indexeddb.leveldb", .appData, .appState),
            Location(site + ".indexeddb.blob", .appData, .appState),
            Location(site, .appData, .appState),
        ]
        return localData(id: "gemini-web-chrome", name: L10n.text("Gemini Web · Chrome IndexedDB"), markers: locations,
                         locations: locations, under: home)
    }

    private func continueAssistant(under home: URL) -> ScanTarget? {
        let markers = [
            Location(".continue/sessions", .sessions, .workHistory),
            Location(".continue/index", .cache, .componentCache),
            Location(".continue/logs", .logs, .diagnosticLog),
            Location(".continue/config.yaml", .appData, .appState, kind: .file),
            Location(".continue/config.json", .appData, .appState, kind: .file)
        ]
        let state = Location(".continue", .appData, .appState)
        return localData(id: "continue-dev", name: L10n.text("Continue"), markers: markers,
                         locations: markers + [state], under: home)
    }

    private func clineAgent(under home: URL) -> ScanTarget? {
        let ext = "Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"
        let markers = [
            Location(ext + "/tasks", .sessions, .workHistory),
            Location(ext + "/checkpoints", .sessions, .workHistory),
            Location(ext + "/cache", .cache, .componentCache),
            Location(ext, .appData, .appState),
            Location(".cline/data/tasks", .sessions, .workHistory),
            Location(".cline/data", .appData, .appState)
        ]
        let state = Location(".cline", .appData, .appState)
        return localData(id: "cline", name: L10n.text("Cline"), markers: markers,
                         locations: markers + [state], under: home)
    }

    private func rooCodeAgent(under home: URL) -> ScanTarget? {
        let ext = "Library/Application Support/Code/User/globalStorage/rooveterinaryinc.roo-cline"
        let locations = [
            Location(ext + "/tasks", .sessions, .workHistory),
            Location(ext + "/checkpoints", .sessions, .workHistory),
            Location(ext + "/cache", .cache, .componentCache),
            Location(ext, .appData, .appState)
        ]
        return localData(id: "roo-code", name: L10n.text("Roo Code"), markers: locations,
                         locations: locations, under: home)
    }

    private func huggingFaceCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Scope strictly to model/dataset/transfer subdirectories so auth tokens in ~/.cache/huggingface/token or $HF_HOME/token are never touched.
        let locations = [
            Location(".cache/huggingface/hub", .models, .localModels),
            Location(".cache/huggingface/datasets", .models, .localModels),
            Location(".cache/huggingface/xet", .cache, .componentCache),
            Location(".cache/huggingface/assets", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let hub = env.huggingFaceHubURL() {
            extra.append(ScanRoot(url: hub, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let datasets = env.huggingFaceDatasetsURL() {
            extra.append(ScanRoot(url: datasets, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xet = env.huggingFaceXetURL() {
            extra.append(ScanRoot(url: xet, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let assets = env.huggingFaceAssetsURL() {
            extra.append(ScanRoot(url: assets, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "huggingface-cache", name: L10n.text("Hugging Face Cache"), markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func gooseAgent(under home: URL) -> ScanTarget? {
        // Strictly exclude ~/.config/goose and ~/Library/Application Support/Block/goose/config
        // where secrets.yaml, MCP env headers, TLS keys, and OAuth tokens are stored.
        let locations = [
            Location(".local/share/goose/sessions", .sessions, .workHistory),
            Location(".local/share/goose/models", .models, .localModels),
            Location(".local/share/goose/model_catalog", .cache, .componentCache),
            Location(".local/share/goose", .appData, .appState),
            Location(".local/state/goose", .logs, .diagnosticLog),
            Location("Library/Application Support/Block/goose/data/sessions", .sessions, .workHistory),
            Location("Library/Application Support/Block/goose/data", .appData, .appState),
            Location("Library/Application Support/Goose/logs", .logs, .diagnosticLog),
            Location("Library/Application Support/Goose/Cache", .cache, .webResponseCache),
            Location("Library/Application Support/Goose/GPUCache", .cache, .componentCache),
            Location("Library/Application Support/Goose/Code Cache/js", .cache, .componentCache),
            Location("Library/Application Support/Goose", .appData, .appState)
        ]
        return localData(id: "goose", name: "Goose", markers: locations, locations: locations, under: home)
    }

    private func playwrightMCPCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Headless browser binaries and Playwright MCP browser profiles.
        let locations = [
            Location("Library/Caches/ms-playwright", .cache, .componentCache),
            Location(".cache/ms-playwright", .cache, .componentCache)
        ]
        let extra = env.playwrightBrowsersURL().map { [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))] } ?? []
        return localData(id: "playwright-mcp", name: "Playwright / Browser MCP", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func uvRuntimeCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // uv / uvx MCP server environments and Python AI wheel cache.
        let locations = [
            Location("Library/Caches/uv", .cache, .componentCache),
            Location(".cache/uv", .cache, .componentCache)
        ]
        let extra = env.uvCacheURL().map { [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))] } ?? []
        return localData(id: "uv-cache", name: "uv Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func aiderAgent(under home: URL) -> ScanTarget? {
        // Strictly exclude ~/.aider.conf.yml and .env files so API credentials are never scanned.
        let locations = [
            Location(".aider/caches", .cache, .componentCache),
            Location("Library/Caches/aider", .cache, .componentCache),
            Location(".cache/aider", .cache, .componentCache),
            Location(".aider.tags.cache.v4", .cache, .componentCache),
            Location(".aider.tags.cache.v3", .cache, .componentCache),
            Location(".aider.chat.history.md", .sessions, .workHistory, kind: .file),
            Location(".aider.input.history", .sessions, .workHistory, kind: .file)
        ]
        return localData(id: "aider", name: "Aider", markers: locations, locations: locations, under: home)
    }

    private func openHandsAgent(under home: URL) -> ScanTarget? {
        let locations = [
            Location(".openhands/sessions", .sessions, .workHistory),
            Location(".openhands/cache", .cache, .componentCache),
            Location(".openhands", .appData, .appState),
            Location(".openhands-state", .appData, .appState)
        ]
        return localData(id: "openhands", name: "OpenHands", markers: locations, locations: locations, under: home)
    }

    private func llamaCppCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Default llama.cpp / llama-server -hf GGUF model download cache and shader cache (zero credentials).
        let locations = [
            Location("Library/Caches/llama.cpp", .models, .localModels),
            Location(".cache/llama.cpp", .models, .localModels)
        ]
        let extra = env.llamaCppCacheURL().map { [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))] } ?? []
        return localData(id: "llama-cpp", name: "llama.cpp", markers: locations, locations: locations, extraRoots: extra, under: home)
    }

    private func comfyUIDesktop(under home: URL) -> ScanTarget? {
        // Scope to ComfyUI model weights, outputs, logs, and browser/Electron caches; exclude config/.env files.
        let locations = [
            Location("Documents/ComfyUI/models", .models, .localModels),
            Location("Documents/ComfyUI/output", .appData, .appState),
            Location("Library/Application Support/ComfyUI/logs", .logs, .diagnosticLog),
            Location("Library/Application Support/ComfyUI/Cache", .cache, .webResponseCache),
            Location("Library/Application Support/ComfyUI/GPUCache", .cache, .componentCache),
            Location("Library/Application Support/ComfyUI/Code Cache/js", .cache, .componentCache),
            Location("Library/Caches/ComfyUI", .cache, .systemCache)
        ]
        return localData(id: "comfyui", name: "ComfyUI", markers: locations, locations: locations, under: home)
    }

    private func janLocalAI(under home: URL) -> ScanTarget? {
        // Strictly exclude Jan data/settings and extensions where remote provider API keys may be stored.
        let locations = [
            Location("Library/Application Support/Jan/data/models", .models, .localModels),
            Location("Library/Application Support/Jan/data/threads", .sessions, .workHistory),
            Location("Library/Application Support/Jan/data/logs", .logs, .diagnosticLog),
            Location("Library/Caches/Jan", .cache, .systemCache),
            Location("jan/models", .models, .localModels),
            Location("jan/threads", .sessions, .workHistory),
            Location("jan/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "jan", name: "Jan", markers: locations, locations: locations, under: home)
    }

    private func kiloCodeAgent(under home: URL) -> ScanTarget? {
        let ext = "Library/Application Support/Code/User/globalStorage/kilocode.kilo-code"
        let locations = [
            Location(ext + "/tasks", .sessions, .workHistory),
            Location(ext + "/checkpoints", .sessions, .workHistory),
            Location(ext + "/cache", .cache, .componentCache),
            Location(ext, .appData, .appState)
        ]
        return localData(id: "kilo-code", name: "Kilo Code", markers: locations, locations: locations, under: home)
    }

    private func pytorchWhisperCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Local PyTorch Hub / TorchInductor and OpenAI Whisper weight caches (zero credentials).
        let locations = [
            Location(".cache/torch", .models, .localModels),
            Location(".cache/whisper", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let torchHome = env.torchHomeURL() {
            extra.append(ScanRoot(url: torchHome, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let whisperCache = env.whisperCacheURL() {
            extra.append(ScanRoot(url: whisperCache, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "pytorch-cache", name: "PyTorch / Whisper Cache", markers: locations, locations: locations, extraRoots: extra, under: home)
    }

    private func ampAgent(under home: URL) -> ScanTarget? {
        // Strictly exclude raw ~/.local/share/amp so ~/.local/share/amp/secrets.json is never touched.
        let locations = [
            Location(".local/share/amp/threads", .sessions, .workHistory),
            Location(".cache/amp", .cache, .componentCache),
            Location(".cache/amp-desktop-updater", .cache, .temporary)
        ]
        return localData(id: "amp", name: "Amp", markers: locations, locations: locations, under: home)
    }

    private func qwenCodeAgent(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Strictly scope to known subdirectories so ~/.qwen/.env, oauth_creds.json, and settings.json are never touched.
        let locations = [
            Location(".qwen/projects", .sessions, .workHistory),
            Location(".qwen/sessions", .sessions, .workHistory),
            Location(".qwen/logs", .logs, .diagnosticLog),
            Location(".qwen/cache", .cache, .componentCache),
            Location(".qwen/tmp", .cache, .temporary)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("projects", .sessions, .workHistory),
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache),
            ("tmp", .cache, .temporary)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.qwenHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "qwen-code", name: "Qwen Code", markers: locations, locations: locations, extraRoots: extra, under: home)
    }

    private func claudeMem(under home: URL) -> ScanTarget? {
        // Strictly scope to known database, vector index, and log paths so ~/.claude-mem/settings.json or .env are never touched.
        let locations = [
            Location(".claude-mem/claude-mem.db", .sessions, .workHistory, kind: .file),
            Location(".claude-mem/claude-mem.db-wal", .sessions, .workHistory, kind: .file),
            Location(".claude-mem/claude-mem.db-shm", .sessions, .workHistory, kind: .file),
            Location(".claude-mem/chroma", .cache, .componentCache),
            Location(".claude-mem/vector-db", .cache, .componentCache),
            Location(".claude-mem/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "claude-mem", name: "Claude-Mem", markers: locations, locations: locations, under: home)
    }

    private func embeddingCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Local FastEmbed ONNX and ChromaDB embedding model download caches (zero credentials).
        let locations = [
            Location(".cache/fastembed", .models, .localModels),
            Location("Library/Caches/fastembed", .models, .localModels),
            Location(".cache/chroma", .models, .localModels),
            Location("Library/Caches/chroma", .models, .localModels)
        ]
        let extra = env.fastembedCacheURL().map {
            [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "embedding-cache", name: "FastEmbed / Chroma Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func omlxServer(under home: URL) -> ScanTarget? {
        // Strictly scope to oMLX SSD KV-cache and logs so ~/.omlx/settings.json is never touched.
        let locations = [
            Location(".omlx/cache", .cache, .componentCache),
            Location(".omlx/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "omlx", name: "oMLX", markers: locations, locations: locations, under: home)
    }

    private func openClawAgent(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Strictly scope to agents, sessions, logs, tmp, and cache so ~/.openclaw/openclaw.json and secrets are never touched.
        let locations = [
            Location(".openclaw/agents", .sessions, .workHistory),
            Location(".openclaw/sessions", .sessions, .workHistory),
            Location(".openclaw/logs", .logs, .diagnosticLog),
            Location(".openclaw/tmp", .cache, .temporary),
            Location(".openclaw/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("agents", .sessions, .workHistory),
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("tmp", .cache, .temporary),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.openClawStateSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "openclaw", name: "OpenClaw", markers: locations, locations: locations, extraRoots: extra, under: home)
    }

    private func modelScopeCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Local ModelScope hub and dataset caches (zero credentials).
        let locations = [
            Location(".cache/modelscope/hub", .models, .localModels),
            Location(".cache/modelscope/datasets", .models, .localModels)
        ]
        let extra = env.modelScopeCacheURL().map {
            [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "modelscope-cache", name: "ModelScope Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func drawThings(under home: URL) -> ScanTarget? {
        // Strictly scope to Draw Things sandboxed model weights and caches; never touch container Preferences or tokens.
        let container = "Library/Containers/com.liuliu.draw-things/Data"
        let locations = [
            Location(container + "/Documents/Models", .models, .localModels),
            Location(container + "/Library/Caches", .cache, .systemCache)
        ]
        return localData(id: "draw-things", name: "Draw Things", markers: locations, locations: locations, under: home)
    }

    private func dockerModelRunner(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Strictly scope to ~/.docker/models (and MODELS_PATH override) so ~/.docker/config.json registry auth is never touched.
        let locations = [
            Location(".docker/models", .models, .localModels)
        ]
        let extra = env.dockerModelsPathURL().map {
            [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "docker-models", name: "Docker Model Runner", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func anythingLLMDesktop(under home: URL) -> ScanTarget? {
        // Strictly scope to models, vector stores, uploaded docs, vector-cache, and logs; never touch anythingllm.db or .env.
        let storage = "Library/Application Support/anythingllm-desktop/storage"
        let locations = [
            Location(storage + "/models", .models, .localModels),
            Location(storage + "/lancedb", .appData, .appState),
            Location(storage + "/documents", .appData, .appState),
            Location(storage + "/direct-uploads", .appData, .appState),
            Location(storage + "/vector-cache", .cache, .componentCache),
            Location(storage + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "anythingllm", name: "AnythingLLM", markers: locations, locations: locations, under: home)
    }

    private func cherryStudio(under home: URL) -> ScanTarget? {
        // Strictly scope to uploaded Data/Files, rebuildable Electron/WebGPU caches, logs, and hidden ~/.cherrystudio runtimes;
        // never touch Local Storage, IndexedDB, Preferences, or config.json where conversations and API keys live.
        let support = "Library/Application Support/CherryStudio"
        let locations = [
            Location(support + "/Data/Files", .appData, .appState),
            Location(support + "/Cache", .cache, .webResponseCache),
            Location(support + "/Code Cache", .cache, .componentCache),
            Location(support + "/GPUCache", .cache, .componentCache),
            Location(support + "/DawnGraphiteCache", .cache, .componentCache),
            Location(support + "/DawnWebGPUCache", .cache, .componentCache),
            Location(support + "/blob_storage", .cache, .componentCache),
            Location(support + "/Crashpad", .logs, .diagnosticLog),
            Location("Library/Logs/CherryStudio", .logs, .diagnosticLog),
            Location(".cherrystudio", .environment, .runtime)
        ]
        return localData(id: "cherry-studio", name: "Cherry Studio", markers: locations, locations: locations, under: home)
    }

    private func macWhisper(under home: URL) -> ScanTarget? {
        // Strictly scope to downloaded transcription models and system caches (both direct and App Store sandbox containers);
        // never touch settings, Preferences, or saved transcripts.
        let container = "Library/Containers/com.goodsnooze.MacWhisper/Data"
        let locations = [
            Location("Library/Application Support/MacWhisper/models", .models, .localModels),
            Location(container + "/Library/Application Support/MacWhisper/models", .models, .localModels),
            Location("Library/Caches/com.goodsnooze.MacWhisper", .cache, .systemCache),
            Location(container + "/Library/Caches/com.goodsnooze.MacWhisper", .cache, .systemCache)
        ]
        return localData(id: "macwhisper", name: "MacWhisper", markers: locations, locations: locations, under: home)
    }

    private func gpt4All(under home: URL) -> ScanTarget? {
        // Local GPT4All GGUF desktop model directory and Python bindings cache (zero credentials).
        let locations = [
            Location("Library/Application Support/nomic.ai/GPT4All", .models, .localModels),
            Location(".cache/gpt4all", .models, .localModels)
        ]
        return localData(id: "gpt4all", name: "GPT4All", markers: locations, locations: locations, under: home)
    }

    private func pinokio(under home: URL) -> ScanTarget? {
        // Scope to Pinokio AI home directories (api, bin, cache, drive, logs) and rebuildable Electron caches;
        // strictly exclude Application Support/Pinokio Local Storage, IndexedDB, Preferences, and config.json.
        let support = "Library/Application Support/Pinokio"
        let locations = [
            Location("pinokio/drive", .models, .localModels),
            Location("pinokio/api", .appData, .appState),
            Location("pinokio/bin", .environment, .runtime),
            Location("pinokio/cache", .cache, .componentCache),
            Location("pinokio/logs", .logs, .diagnosticLog),
            Location(support + "/Cache", .cache, .webResponseCache),
            Location(support + "/Code Cache", .cache, .componentCache),
            Location(support + "/GPUCache", .cache, .componentCache),
            Location(support + "/DawnGraphiteCache", .cache, .componentCache),
            Location(support + "/DawnWebGPUCache", .cache, .componentCache)
        ]
        return localData(id: "pinokio", name: "Pinokio", markers: locations, locations: locations, under: home)
    }

    private func kaggleHubCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Local KaggleHub model and dataset cache (~/.cache/kagglehub and $KAGGLEHUB_CACHE).
        // Strictly never touches ~/.kaggle/kaggle.json API credentials.
        let locations = [
            Location(".cache/kagglehub", .models, .localModels)
        ]
        let extra = env.kaggleHubCacheURL().map {
            [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "kagglehub-cache", name: "KaggleHub Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func superwhisper(under home: URL) -> ScanTarget? {
        // Scope strictly to Superwhisper transcription models, recordings, and system cache (current & legacy paths);
        // never touch settings/ (vocabulary/replacements), modes/, or Preferences.
        let locations = [
            Location("superwhisper/models", .models, .localModels),
            Location("superwhisper/recordings", .sessions, .workHistory),
            Location("Documents/superwhisper/models", .models, .localModels),
            Location("Documents/superwhisper/recordings", .sessions, .workHistory),
            Location("Library/Caches/com.superduper.superwhisper", .cache, .systemCache)
        ]
        return localData(id: "superwhisper", name: "Superwhisper", markers: locations, locations: locations, under: home)
    }

    private func vllmCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Local vLLM compiled kernel, torch.compile, and Triton cache (~/.cache/vllm and $VLLM_CACHE_ROOT).
        let locations = [
            Location(".cache/vllm", .cache, .componentCache)
        ]
        let extra = env.vllmCacheURL().map {
            [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "vllm-cache", name: "vLLM Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func mstyStudio(under home: URL) -> ScanTarget? {
        // Scope strictly to Msty Studio / legacy Msty rebuildable Electron caches and logs;
        // exclude Local Storage, IndexedDB, Preferences, app databases, and API keys.
        let support = "Library/Application Support/MstyStudio"
        let legacySupport = "Library/Application Support/Msty"
        let locations = [
            Location(support + "/Cache", .cache, .webResponseCache),
            Location(support + "/Code Cache", .cache, .componentCache),
            Location(support + "/GPUCache", .cache, .componentCache),
            Location(support + "/DawnGraphiteCache", .cache, .componentCache),
            Location(support + "/DawnWebGPUCache", .cache, .componentCache),
            Location(support + "/blob_storage", .cache, .componentCache),
            Location("Library/Logs/MstyStudio", .logs, .diagnosticLog),
            Location(legacySupport + "/Cache", .cache, .webResponseCache),
            Location(legacySupport + "/Code Cache", .cache, .componentCache),
            Location(legacySupport + "/GPUCache", .cache, .componentCache)
        ]
        return localData(id: "msty-studio", name: "Msty Studio", markers: locations, locations: locations, under: home)
    }

    private func diffusionBee(under home: URL) -> ScanTarget? {
        // Scope strictly to DiffusionBee downloaded checkpoints, imported models, and legacy downloads;
        // strictly exclude ~/.diffusionbee/images (user-generated output images) and settings.
        let locations = [
            Location(".diffusionbee/downloaded_assets", .models, .localModels),
            Location(".diffusionbee/imported_models", .models, .localModels),
            Location(".diffusionbee/downloads", .models, .localModels)
        ]
        return localData(id: "diffusionbee", name: "DiffusionBee", markers: locations, locations: locations, under: home)
    }

    private func exo(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Distributed Apple Silicon LLM cluster app (~/.exo/models, ~/.cache/exo, and $EXO_DEFAULT_MODELS_DIR).
        // Strictly exclude ~/.config/exo and custom_model_cards.
        let locations = [
            Location(".exo/models", .models, .localModels),
            Location(".cache/exo/exo_log", .logs, .diagnosticLog),
            Location(".cache/exo", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let modelsDir = env.exoDefaultModelsURL() {
            extra.append(ScanRoot(url: modelsDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "exo", name: "EXO", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func tritonCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Compiled GPU kernel cache for PyTorch/vLLM/SGLang (~/.triton/cache and $TRITON_CACHE_DIR).
        let locations = [
            Location(".triton/cache", .cache, .componentCache)
        ]
        let extra = env.tritonCacheURL().map {
            [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "triton-cache", name: "Triton Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func invokeAI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Scope strictly to InvokeAI models and cache subdirectories (~/invokeai and $INVOKEAI_ROOT).
        // Never touch outputs/ (user-generated images), databases/, or invokeai.yaml.
        let locations = [
            Location("invokeai/models", .models, .localModels),
            Location("invokeai/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let modelsDir = env.invokeAIModelsURL() {
            extra.append(ScanRoot(url: modelsDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let cacheDir = env.invokeAICacheURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "invokeai", name: "InvokeAI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func pixiCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Pixi / Rattler conda & PyPI package cache (~/Library/Caches/rattler, $PIXI_CACHE_DIR, $RATTLER_CACHE_DIR).
        // Strictly excludes ~/.pixi/config.toml and authentication credentials.
        let locations = [
            Location("Library/Caches/rattler", .cache, .componentCache)
        ]
        let extra = env.pixiCacheURL().map {
            [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "pixi-cache", name: "Pixi / Rattler Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func kerasCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Scope strictly to Keras models and datasets (~/.keras/{models,datasets} and $KERAS_HOME/{models,datasets}).
        // Never touch ~/.keras/keras.json configuration.
        let locations = [
            Location(".keras/models", .models, .localModels),
            Location(".keras/datasets", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let modelsDir = env.kerasModelsURL() {
            extra.append(ScanRoot(url: modelsDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let datasetsDir = env.kerasDatasetsURL() {
            extra.append(ScanRoot(url: datasetsDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "keras-cache", name: "Keras Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func perplexityDesktop(under home: URL) -> ScanTarget? {
        // Scope strictly to Perplexity macOS app & daemon rebuildable caches;
        // strictly exclude ~/Library/Application Support/ai.perplexity.macv3, Preferences, and session tokens.
        let locations = [
            Location("Library/Caches/ai.perplexity.macv3", .cache, .systemCache),
            Location("Library/Caches/ai.perplexity.macv3.perplexityd", .cache, .systemCache),
            Location("Library/HTTPStorages/ai.perplexity.macv3", .cache, .webResponseCache)
        ]
        return localData(id: "perplexity-desktop", name: "Perplexity", markers: locations, locations: locations, under: home)
    }

    private func condaCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Conda / Miniconda / Miniforge / Anaconda / Micromamba downloaded package tarballs & cache;
        // strictly excludes ~/.condarc, credentials, and live environments.
        let locations = [
            Location(".conda/pkgs", .cache, .componentCache),
            Location("miniconda3/pkgs", .cache, .componentCache),
            Location("miniforge3/pkgs", .cache, .componentCache),
            Location("anaconda3/pkgs", .cache, .componentCache),
            Location("mambaforge/pkgs", .cache, .componentCache),
            Location("micromamba/pkgs", .cache, .componentCache)
        ]
        let extra = env.condaPkgsURLs().map {
            ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))
        }
        return localData(id: "conda-cache", name: "Conda / Mamba Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func paddleCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // PaddleOCR / PaddleX local model & temp cache (~/.paddlex/official_models, ~/.paddleocr, $PADDLE_PDX_CACHE_HOME).
        let locations = [
            Location(".paddlex/official_models", .models, .localModels),
            Location(".paddlex/temp", .cache, .componentCache),
            Location(".paddleocr", .models, .localModels)
        ]
        let extra = env.paddleXCacheURL().map {
            [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "paddle-cache", name: "PaddleOCR / PaddleX", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func ocrVisionCache(under home: URL) -> ScanTarget? {
        // Local EasyOCR and InsightFace model weight caches (~/.EasyOCR/model, ~/.insightface/models).
        let locations = [
            Location(".EasyOCR/model", .models, .localModels),
            Location(".insightface/models", .models, .localModels)
        ]
        return localData(id: "ocr-vision-cache", name: "EasyOCR / InsightFace", markers: locations, locations: locations, under: home)
    }

    private func pipCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Python pip wheel & HTTP download cache (~/Library/Caches/pip and $PIP_CACHE_DIR).
        // Strictly excludes ~/.pip/pip.conf, ~/.config/pip, and ~/.netrc credentials.
        let locations = [
            Location("Library/Caches/pip", .cache, .componentCache)
        ]
        let extra = env.pipCacheURL().map {
            [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "pip-cache", name: "pip Wheel Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func nltkData(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // NLTK corpora, tokenizers, and pretrained NLP models (~/nltk_data and $NLTK_DATA).
        let locations = [
            Location("nltk_data", .models, .localModels)
        ]
        let extra = env.nltkDataURLs().map {
            ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))
        }
        return localData(id: "nltk-data", name: "NLTK Data", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func mlCompilerCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // PyTorch Inductor, TensorFlow Hub, and Tiktoken local caches ($TORCHINDUCTOR_CACHE_DIR, $TFHUB_CACHE_DIR, $TIKTOKEN_CACHE_DIR).
        let locations = [
            Location(".cache/tfhub_modules", .models, .localModels),
            Location(".cache/tiktoken", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let tfhub = env.tfHubCacheURL() {
            extra.append(ScanRoot(url: tfhub, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let inductor = env.torchInductorCacheURL() {
            extra.append(ScanRoot(url: inductor, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let tiktoken = env.tiktokenCacheURL() {
            extra.append(ScanRoot(url: tiktoken, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "ml-compiler-cache", name: "TorchInductor / TFHub / Tiktoken", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func wandbCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Weights & Biases artifact & staging caches (~/.cache/wandb, ~/.cache/wandb-data, $WANDB_CACHE_DIR, $WANDB_DATA_DIR).
        // Strictly excludes ~/.netrc, ~/.config/wandb/settings, and WANDB_API_KEY credentials.
        let locations = [
            Location(".cache/wandb", .cache, .componentCache),
            Location(".cache/wandb-data", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cacheDir = env.wandbCacheURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let dataDir = env.wandbDataURL() {
            extra.append(ScanRoot(url: dataDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "wandb-cache", name: "Weights & Biases Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func flashInferJaxCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // FlashInfer JIT GPU kernel cache (~/.cache/flashinfer, $FLASHINFER_WORKSPACE_BASE/.cache/flashinfer)
        // and JAX persistent XLA compilation cache (~/.cache/jax_cache, $JAX_COMPILATION_CACHE_DIR).
        let locations = [
            Location(".cache/flashinfer", .cache, .componentCache),
            Location(".cache/jax_cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let flashInfer = env.flashInferCacheURL() {
            extra.append(ScanRoot(url: flashInfer, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let jaxCache = env.jaxCompilationCacheURL() {
            extra.append(ScanRoot(url: jaxCache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "flashinfer-jax-cache", name: "FlashInfer / JAX Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func nlpModels(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Stanford Stanza NLP models (~/stanza_resources, $STANZA_RESOURCES_DIR) and Gensim corpora/embeddings (~/gensim-data, $GENSIM_DATA_DIR).
        let locations = [
            Location("stanza_resources", .models, .localModels),
            Location("gensim-data", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let stanza = env.stanzaResourcesURL() {
            extra.append(ScanRoot(url: stanza, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let gensim = env.gensimDataURL() {
            extra.append(ScanRoot(url: gensim, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "nlp-models", name: "Stanza / Gensim Models", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func poetryCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Poetry Python dependency & wheel cache (~/Library/Caches/pypoetry and $POETRY_CACHE_DIR).
        // Strictly excludes ~/Library/Application Support/pypoetry (auth.toml, config.toml).
        let locations = [
            Location("Library/Caches/pypoetry", .cache, .componentCache)
        ]
        let extra = env.poetryCacheURL().map {
            [ScanRoot(url: $0, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
        } ?? []
        return localData(id: "poetry-cache", name: "Poetry Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func ttsModels(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Coqui TTS (~/Library/Application Support/tts, ~/.local/share/tts, $TTS_HOME/tts, $XDG_DATA_HOME/tts)
        // and Suno Bark (~/.cache/suno/bark_v0, $XDG_CACHE_HOME/suno/bark_v0) local speech model weights.
        let locations = [
            Location("Library/Application Support/tts", .models, .localModels),
            Location(".local/share/tts", .models, .localModels),
            Location(".cache/suno/bark_v0", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let ttsHome = env.ttsHomeModelsURL() {
            extra.append(ScanRoot(url: ttsHome, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let ttsXdg = env.ttsXdgDataURL() {
            extra.append(ScanRoot(url: ttsXdg, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let bark = env.barkCacheURL() {
            extra.append(ScanRoot(url: bark, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "tts-models", name: "Coqui TTS / Bark", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func bentoMLStore(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // BentoML local model store & built bentos (~/bentoml/{models,bentos} and $BENTOML_HOME/{models,bentos}).
        // Strictly excludes ~/bentoml/.yatai.yaml and configuration.yaml credentials.
        let locations = [
            Location("bentoml/models", .models, .localModels),
            Location("bentoml/bentos", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let models = env.bentoMLModelsURL() {
            extra.append(ScanRoot(url: models, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let bentos = env.bentoMLBentosURL() {
            extra.append(ScanRoot(url: bentos, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "bentoml-store", name: "BentoML Store", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func tabbyML(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Tabby (TabbyML) local model weights & Tantivy code index (~/.tabby/{models,index}, $TABBY_ROOT/{models,index}, $TABBY_MODEL_CACHE_ROOT).
        // Strictly excludes ~/.tabby/config.toml, ~/.tabby/ee/db.sqlite, ~/.tabby/events/, and ~/.tabby-client/agent/config.toml.
        let locations = [
            Location(".tabby/models", .models, .localModels),
            Location(".tabby/index", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let models = env.tabbyModelsURL() {
            extra.append(ScanRoot(url: models, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let index = env.tabbyIndexURL() {
            extra.append(ScanRoot(url: index, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let modelCache = env.tabbyModelCacheRootURL() {
            extra.append(ScanRoot(url: modelCache, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "tabby-ml", name: "Tabby (TabbyML)", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func cupyNumbaCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // CuPy compiled GPU kernel cache (~/.cupy/kernel_cache, $CUPY_CACHE_DIR)
        // and Numba LLVM/JIT compiled function cache (~/.cache/numba, $NUMBA_CACHE_DIR, $XDG_CACHE_HOME/numba).
        let locations = [
            Location(".cupy/kernel_cache", .cache, .componentCache),
            Location(".cache/numba", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cupy = env.cupyCacheURL() {
            extra.append(ScanRoot(url: cupy, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let numba = env.numbaCacheURL() {
            extra.append(ScanRoot(url: numba, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let numbaXdg = env.numbaXdgCacheURL() {
            extra.append(ScanRoot(url: numbaXdg, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "cupy-numba-cache", name: "CuPy / Numba JIT Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func flairAllenNLPModels(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Flair NLP (~/.flair, $FLAIR_CACHE_ROOT) and AllenNLP (~/.allennlp, $ALLENNLP_CACHE_ROOT) local model/dataset caches.
        let locations = [
            Location(".flair", .models, .localModels),
            Location(".allennlp", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let flair = env.flairCacheURL() {
            extra.append(ScanRoot(url: flair, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let allenNLP = env.allenNLPCacheURL() {
            extra.append(ScanRoot(url: allenNLP, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "flair-allennlp", name: "Flair / AllenNLP Models", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func doclingModels(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Docling local document-AI models (~/.cache/docling/models, $DOCLING_ARTIFACTS_PATH, $XDG_CACHE_HOME/docling/models).
        let locations = [
            Location(".cache/docling/models", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let artifacts = env.doclingArtifactsURL() {
            extra.append(ScanRoot(url: artifacts, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdg = env.doclingXdgCacheURL() {
            extra.append(ScanRoot(url: xdg, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "docling-models", name: "Docling Models", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func rembgDeepFaceModels(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Rembg (~/.rembg, ~/.u2net, $REMBG_HOME, $XDG_DATA_HOME/rembg, $U2NET_HOME)
        // and DeepFace (~/.deepface/weights, $DEEPFACE_HOME/.deepface/weights) local vision model weights.
        let locations = [
            Location(".rembg", .models, .localModels),
            Location(".u2net", .models, .localModels),
            Location(".deepface/weights", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let rembg = env.rembgHomeURL() {
            extra.append(ScanRoot(url: rembg, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let rembgXdg = env.rembgXdgDataURL() {
            extra.append(ScanRoot(url: rembgXdg, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let u2net = env.u2netHomeURL() {
            extra.append(ScanRoot(url: u2net, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let deepFace = env.deepFaceWeightsURL() {
            extra.append(ScanRoot(url: deepFace, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "rembg-deepface-models", name: "Rembg / DeepFace Models", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func cudaTorchExtensionsCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // NVIDIA CUDA JIT ComputeCache (~/Library/Application Support/NVIDIA/ComputeCache, ~/.nv/ComputeCache, $CUDA_CACHE_PATH)
        // and PyTorch C++ extensions build cache (~/.cache/torch_extensions, $TORCH_EXTENSIONS_DIR).
        let locations = [
            Location("Library/Application Support/NVIDIA/ComputeCache", .cache, .componentCache),
            Location(".nv/ComputeCache", .cache, .componentCache),
            Location(".cache/torch_extensions", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cuda = env.cudaCacheURL() {
            extra.append(ScanRoot(url: cuda, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let torchExt = env.torchExtensionsURL() {
            extra.append(ScanRoot(url: torchExt, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "cuda-torch-extensions", name: "CUDA / PyTorch Extensions Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func sglangCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // SGLang unified JIT / DeepGEMM kernel cache (~/.cache/sglang, $SGLANG_DG_CACHE_DIR, $XDG_CACHE_HOME/sglang).
        let locations = [
            Location(".cache/sglang", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let dgCache = env.sglangDGCacheURL() {
            extra.append(ScanRoot(url: dgCache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdg = env.sglangXdgCacheURL() {
            extra.append(ScanRoot(url: xdg, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "sglang-cache", name: "SGLang Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func dspyCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Stanford DSPy local diskcache (~/.dspy_cache, $DSPY_CACHEDIR; metadata-only, zero content reads).
        let locations = [
            Location(".dspy_cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let dspyDir = env.dspyCacheURL() {
            extra.append(ScanRoot(url: dspyDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "dspy-cache", name: "DSPy Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func fvcoreDetectron2Cache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Detectron2 / fvcore / iopath model weight caches (~/.torch/iopath_cache, ~/.torch/fvcore_cache, $FVCORE_CACHE).
        // Disjoint from pytorch-cache (~/.cache/torch) so weights are never double-counted.
        let locations = [
            Location(".torch/iopath_cache", .models, .localModels),
            Location(".torch/fvcore_cache", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let fvcore = env.fvcoreCacheURL() {
            extra.append(ScanRoot(url: fvcore, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "fvcore-detectron2", name: "Detectron2 / fvcore Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func llamaIndexCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // LlamaIndex local embedding & model cache (~/.cache/llama_index, ~/Library/Caches/llama_index, $LLAMA_INDEX_CACHE_DIR, $XDG_CACHE_HOME/llama_index).
        let locations = [
            Location(".cache/llama_index", .cache, .componentCache),
            Location("Library/Caches/llama_index", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let custom = env.llamaIndexCacheURL() {
            extra.append(ScanRoot(url: custom, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdg = env.llamaIndexXdgCacheURL() {
            extra.append(ScanRoot(url: xdg, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "llamaindex-cache", name: "LlamaIndex Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func crawl4AICache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Crawl4AI local crawler cache & model weights (~/.crawl4ai/cache, ~/.crawl4ai/models, $CRAWL4_AI_BASE_DIRECTORY).
        // Strictly scoped to cache/ and models/ subdirectories so root config/databases are never scanned.
        let locations = [
            Location(".crawl4ai/cache", .cache, .componentCache),
            Location(".crawl4ai/models", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let cacheDir = env.crawl4AICacheURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let modelsDir = env.crawl4AIModelsURL() {
            extra.append(ScanRoot(url: modelsDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "crawl4ai-cache", name: "Crawl4AI Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func sklearnData(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // scikit-learn local dataset cache (~/scikit_learn_data, $SCIKIT_LEARN_DATA).
        let locations = [
            Location("scikit_learn_data", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let dataHome = env.scikitLearnDataURL() {
            extra.append(ScanRoot(url: dataHome, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "sklearn-data", name: "scikit-learn Data", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func fiftyOneZoo(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Voxel51 FiftyOne Model & Dataset Zoo (~/fiftyone/__models__, $FIFTYONE_MODEL_ZOO_DIR, $FIFTYONE_DATASET_ZOO_DIR).
        // Strictly excludes ~/.fiftyone/config.json (MongoDB URI credentials) and ~/.fiftyone/var/lib/mongo.
        let locations = [
            Location("fiftyone/__models__", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let modelZoo = env.fiftyOneModelZooURL() {
            extra.append(ScanRoot(url: modelZoo, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let datasetZoo = env.fiftyOneDatasetZooURL() {
            extra.append(ScanRoot(url: datasetZoo, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "fiftyone-zoo", name: "FiftyOne Zoo", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func argosTranslate(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Argos Translate offline NMT packages & download cache (~/.local/share/argos-translate/packages,
        // ~/.local/cache/argos-translate/downloads, $ARGOS_PACKAGES_DIR, $XDG_DATA_HOME, $XDG_CACHE_HOME).
        // Strictly excludes ~/.config/argos-translate.
        let locations = [
            Location(".local/share/argos-translate/packages", .models, .localModels),
            Location(".local/cache/argos-translate/downloads", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let packages = env.argosPackagesURL() {
            extra.append(ScanRoot(url: packages, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdgPackages = env.argosXdgPackagesURL() {
            extra.append(ScanRoot(url: xdgPackages, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdgDownloads = env.argosXdgDownloadsURL() {
            extra.append(ScanRoot(url: xdgDownloads, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "argos-translate", name: "Argos Translate", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func fastAICache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // fastai local archives, datasets, and pretrained models (~/.fastai/{archive,data,models}, $FASTAI_HOME).
        // Strictly scoped to archive/, data/, and models/ so config.yml is never scanned.
        let locations = [
            Location(".fastai/archive", .models, .localModels),
            Location(".fastai/data", .models, .localModels),
            Location(".fastai/models", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let archive = env.fastAIArchiveURL() {
            extra.append(ScanRoot(url: archive, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let dataDir = env.fastAIDataURL() {
            extra.append(ScanRoot(url: dataDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let modelsDir = env.fastAIModelsURL() {
            extra.append(ScanRoot(url: modelsDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "fastai-cache", name: "fastai Data & Models", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func tfdsData(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // TensorFlow Datasets local cache (~/tensorflow_datasets, $TFDS_DATA_DIR).
        let locations = [
            Location("tensorflow_datasets", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let dataDir = env.tfdsDataURL() {
            extra.append(ScanRoot(url: dataDir, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "tfds-data", name: "TensorFlow Datasets", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func onnxPygCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // ONNX Model Hub (~/.cache/onnx/hub, $ONNX_HOME/hub) and PyTorch Geometric (~/.cache/pyg, $PYG_HOME).
        let locations = [
            Location(".cache/onnx/hub", .models, .localModels),
            Location(".cache/pyg", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let onnxHub = env.onnxHubURL() {
            extra.append(ScanRoot(url: onnxHub, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let pygHome = env.pygHomeURL() {
            extra.append(ScanRoot(url: pygHome, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "onnx-pyg-cache", name: "ONNX Hub / PyG", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func clearMLCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // ClearML local downloaded dataset/artifact cache (~/.clearml/cache, $CLEARML_CACHE_DIR).
        // Strictly excludes ~/clearml.conf which holds API credentials.
        let locations = [
            Location(".clearml/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cacheDir = env.clearMLCacheURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "clearml-cache", name: "ClearML Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func voiceInk(under home: URL) -> ScanTarget? {
        // VoiceInk local Whisper models, FluidAudio Parakeet CoreML models, and rebuildable macOS caches.
        // Strictly excludes default.store (SQLite transcription history), dictionary.store, stats.store, and Preferences.
        let locations = [
            Location("Library/Application Support/com.prakashjoshipax.VoiceInk/WhisperModels", .models, .localModels),
            Location("Library/Application Support/FluidAudio/Models", .models, .localModels),
            Location("Library/Caches/com.prakashjoshipax.VoiceInk", .cache, .systemCache),
            Location("Library/HTTPStorages/com.prakashjoshipax.VoiceInk", .cache, .webResponseCache)
        ]
        return localData(id: "voiceink", name: "VoiceInk", markers: locations, locations: locations, under: home)
    }

    private func crewAIStorage(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // CrewAI agent memory & knowledge storage (~/Library/Application Support/CrewAI, ~/.local/share/CrewAI, $CREWAI_STORAGE_DIR).
        // Categorized as Protected Data (.sessions / .workHistory) because agents persist long-term memory and knowledge here.
        let locations = [
            Location("Library/Application Support/CrewAI", .sessions, .workHistory),
            Location(".local/share/CrewAI", .sessions, .workHistory)
        ]
        var extra: [ScanRoot] = []
        if let storageDir = env.crewAIStorageURL() {
            extra.append(ScanRoot(url: storageDir, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "crewai-storage", name: "CrewAI Storage", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func gradioCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Gradio local temporary upload & preview cache (~/.cache/gradio, $GRADIO_TEMP_DIR).
        let locations = [
            Location(".cache/gradio", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let tempDir = env.gradioTempURL() {
            extra.append(ScanRoot(url: tempDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "gradio-cache", name: "Gradio Temp Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func stabilityMatrix(under home: URL) -> ScanTarget? {
        // Stability Matrix shared Stable Diffusion / Flux models, packages, and logs.
        // Strictly excludes user-secrets.data, settings.json, and user-generated Images/.
        let locations = [
            Location("Library/Application Support/StabilityMatrix/Models", .models, .localModels),
            Location("Library/Application Support/StabilityMatrix/Packages", .environment, .runtime),
            Location("Library/Application Support/StabilityMatrix/Logs", .logs, .diagnosticLog)
        ]
        return localData(id: "stability-matrix", name: "Stability Matrix", markers: locations, locations: locations, under: home)
    }

    private func n8nLocal(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // n8n local workflow binaryData/storage, cache, and community nodes (~/.n8n and $N8N_USER_FOLDER/.n8n).
        // Strictly excludes .n8n/config (encryptionKey), database.sqlite, and .n8n/ssh.
        let locations = [
            Location(".n8n/binaryData", .sessions, .workHistory),
            Location(".n8n/storage", .sessions, .workHistory),
            Location(".n8n/cache", .cache, .componentCache),
            Location(".n8n/nodes", .environment, .runtime)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("binaryData", .sessions, .workHistory),
            ("storage", .sessions, .workHistory),
            ("cache", .cache, .componentCache),
            ("nodes", .environment, .runtime)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.n8nUserFolderSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "n8n-local", name: "n8n Local", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func langflow(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Langflow OSS & Desktop caches, logs, and knowledge bases ($LANGFLOW_CONFIG_DIR, $LANGFLOW_KNOWLEDGE_BASES_DIR).
        // Strictly excludes .langflow/data/database.db and data/.env credentials.
        let locations = [
            Location("Library/Caches/langflow", .cache, .componentCache),
            Location(".cache/langflow", .cache, .componentCache),
            Location("Library/Caches/com.LangflowDesktop", .cache, .systemCache),
            Location("Library/Logs/com.LangflowDesktop", .logs, .diagnosticLog),
            Location(".langflow/knowledge_bases", .sessions, .workHistory)
        ]
        var extra: [ScanRoot] = []
        if let configDir = env.langflowConfigDirURL() {
            extra.append(ScanRoot(url: configDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let kbDir = env.langflowKnowledgeBasesURL() {
            extra.append(ScanRoot(url: kbDir, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "langflow", name: "Langflow", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func flowise(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Flowise local blob storage, uploads, and logs (~/.flowise/{storage,uploads,logs}, $BLOB_STORAGE_PATH, $LOG_PATH).
        // Strictly excludes .flowise/encryption.key, token_hash_secret.key, express_session_secret.key,
        // jwt_auth_token_secret.key, jwt_refresh_token_secret.key, and database.sqlite.
        let locations = [
            Location(".flowise/storage", .sessions, .workHistory),
            Location(".flowise/uploads", .sessions, .workHistory),
            Location(".flowise/logs", .logs, .diagnosticLog)
        ]
        var extra: [ScanRoot] = []
        if let blobStorage = env.flowiseBlobStorageURL() {
            extra.append(ScanRoot(url: blobStorage, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let logPath = env.flowiseLogPathURL() {
            extra.append(ScanRoot(url: logPath, category: .logs, role: .diagnosticLog, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "flowise", name: "Flowise", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func letta(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Letta / MemGPT local logs, tool execution, mod-cache, chroma, and bin (~/.letta and $LETTA_DIR).
        // Strictly excludes credentials, pg_uri, settings.json, sqlite.db, config, lc-local-backend/providers/auth.json, and channels/*/accounts.json.
        let locations = [
            Location(".letta/logs", .logs, .diagnosticLog),
            Location(".letta/tool_execution_dir", .environment, .runtime),
            Location(".letta/mod-cache", .cache, .componentCache),
            Location(".letta/chroma", .sessions, .workHistory),
            Location(".letta/bin", .environment, .runtime)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("logs", .logs, .diagnosticLog),
            ("tool_execution_dir", .environment, .runtime),
            ("mod-cache", .cache, .componentCache),
            ("chroma", .sessions, .workHistory),
            ("bin", .environment, .runtime)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.lettaSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "letta", name: "Letta", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func openWebUI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Open WebUI local cache, uploads, and vector_db (~/.open-webui and $DATA_DIR).
        // Strictly excludes webui.db (plaintext API keys & OAuth secrets), .webui_secret_key, config.json, and l.data.
        let locations = [
            Location(".open-webui/cache", .cache, .componentCache),
            Location(".open-webui/uploads", .sessions, .workHistory),
            Location(".open-webui/vector_db", .sessions, .workHistory)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("cache", .cache, .componentCache),
            ("uploads", .sessions, .workHistory),
            ("vector_db", .sessions, .workHistory)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.openWebUIDataSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "open-webui", name: "Open WebUI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func foundryLocal(under home: URL) -> ScanTarget? {
        // Microsoft Foundry Local model cache (~/.foundry/cache/models).
        // Strictly scoped to cache/models so CLI config or tokens outside cache/models are never touched.
        let locations = [
            Location(".foundry/cache/models", .models, .localModels)
        ]
        return localData(id: "foundry-local", name: "Foundry Local", markers: locations,
                         locations: locations, under: home)
    }

    private func ramalama(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // RamaLama container/OCI local model store (~/.local/share/ramalama, $RAMALAMA_STORE, $XDG_DATA_HOME/ramalama).
        // Strictly excludes ~/.config/ramalama/ramalama.conf.
        let locations = [
            Location(".local/share/ramalama", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        if let store = env.ramalamaStoreURL() {
            extra.append(ScanRoot(url: store, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdg = env.ramalamaXdgDataURL() {
            extra.append(ScanRoot(url: xdg, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "ramalama", name: "RamaLama", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func kritaAIDiffusion(under home: URL) -> ScanTarget? {
        // Krita AI Diffusion bundled ComfyUI server weights & logs.
        // Strictly excludes settings.json (cloud API tokens/server URLs), styles/, and pykrita/ai_diffusion.
        let base = "Library/Application Support/krita/ai_diffusion"
        let locations = [
            Location(base + "/server", .models, .localModels),
            Location(base + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "krita-ai-diffusion", name: "Krita AI Diffusion", markers: locations,
                         locations: locations, under: home)
    }

    private func podmanAILab(under home: URL) -> ScanTarget? {
        // Podman AI Lab local GGUF/model weights under Podman Desktop extension storage.
        // Strictly excludes user-catalog.json and extension settings.
        let locations = [
            Location(".local/share/containers/podman-desktop/extensions-storage/redhat.ai-lab/models", .models, .localModels)
        ]
        return localData(id: "podman-ai-lab", name: "Podman AI Lab", markers: locations,
                         locations: locations, under: home)
    }

    private func githubCopilotCLI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // GitHub Copilot CLI sessions, logs, plugin data, and caches (~/.copilot, $COPILOT_HOME, $COPILOT_CACHE_HOME, $XDG_CACHE_HOME/copilot).
        // Strictly excludes providers.json (plaintext API keys & bearer tokens), config.json, mcp-oauth-config/,
        // mcp-secrets/, settings.json, permissions-config.json, mcp-config.json, lsp-config.json, and session-store.db.
        let locations = [
            Location(".copilot/session-state", .sessions, .workHistory),
            Location(".copilot/command-history-state", .sessions, .workHistory),
            Location(".copilot/logs", .logs, .diagnosticLog),
            Location(".copilot/plugin-data", .appData, .appState),
            Location("Library/Caches/copilot", .cache, .componentCache),
            Location(".cache/copilot", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("session-state", .sessions, .workHistory),
            ("command-history-state", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("plugin-data", .appData, .appState)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.copilotHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        if let cacheDir = env.copilotCacheURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdgCache = env.copilotXdgCacheURL() {
            extra.append(ScanRoot(url: xdgCache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "github-copilot-cli", name: "GitHub Copilot CLI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func mistralVibe(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Mistral Vibe CLI session & diagnostic logs (~/.vibe/logs and $VIBE_HOME/logs).
        // Strictly excludes ~/.vibe/.env (API keys), config.toml, config.d/, hooks.toml, and trusted_folders.toml.
        let locations = [
            Location(".vibe/logs", .logs, .diagnosticLog)
        ]
        var extra: [ScanRoot] = []
        if let logsDir = env.vibeHomeSubdirectoryURL("logs") {
            extra.append(ScanRoot(url: logsDir, category: .logs, role: .diagnosticLog, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "mistral-vibe", name: "Mistral Vibe", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func factoryDroid(under home: URL) -> ScanTarget? {
        // Factory Droid CLI sessions, logs, and cache (~/.factory/{sessions,logs,cache}).
        // Strictly excludes ~/.factory/{settings.json,settings.local.json,mcp.json,hooks.json} and auth/credentials.
        let locations = [
            Location(".factory/sessions", .sessions, .workHistory),
            Location(".factory/logs", .logs, .diagnosticLog),
            Location(".factory/cache", .cache, .componentCache)
        ]
        return localData(id: "factory-droid", name: "Factory Droid", markers: locations,
                         locations: locations, under: home)
    }

    private func localAI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // LocalAI models, backends, and download staging (~/.localai/{models,backends,downloading},
        // $LOCALAI_BASE_PATH/{models,backends,downloading}, $LOCALAI_MODELS_PATH, $LOCALAI_BACKENDS_PATH, $LOCALAI_DOWNLOAD_STAGING_PATH).
        // Strictly excludes configuration/ (runtime settings & API keys), data/ (chats/DB), localai.env, and .env.
        let locations = [
            Location(".localai/models", .models, .localModels),
            Location(".localai/backends", .environment, .runtime),
            Location(".localai/downloading", .cache, .temporary)
        ]
        var extra: [ScanRoot] = []
        let baseSpecs: [(String, StorageCategory, StorageRole)] = [
            ("models", .models, .localModels),
            ("backends", .environment, .runtime),
            ("downloading", .cache, .temporary)
        ]
        for (subdir, category, role) in baseSpecs {
            if let url = env.localAIBaseSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        if let models = env.localAIModelsURL() {
            extra.append(ScanRoot(url: models, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let backends = env.localAIBackendsURL() {
            extra.append(ScanRoot(url: backends, category: .environment, role: .runtime, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let staging = env.localAIDownloadStagingURL() {
            extra.append(ScanRoot(url: staging, category: .cache, role: .temporary, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "localai", name: "LocalAI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func crushAgent(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Charmbracelet Crush machine-owned data directory (~/.local/share/crush, $CRUSH_GLOBAL_DATA, $XDG_DATA_HOME/crush).
        // Strictly excludes ~/.config/crush (crushrc Bash config containing secrets, crush.json, plugins/) and $CRUSH_GLOBAL_CONFIG.
        let locations = [
            Location(".local/share/crush", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let data = env.crushGlobalDataURL() {
            extra.append(ScanRoot(url: data, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdg = env.crushXdgDataURL() {
            extra.append(ScanRoot(url: xdg, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "crush", name: "Crush", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func auggieCLI(under home: URL) -> ScanTarget? {
        // Augment Code Auggie CLI sessions, cache, and logs (~/.augment/{sessions,cache,logs}).
        // Strictly excludes ~/.augment/session.json (plaintext accessToken & tenantURL credentials), settings.json, and commands/.
        let locations = [
            Location(".augment/sessions", .sessions, .workHistory),
            Location(".augment/cache", .cache, .componentCache),
            Location(".augment/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "auggie", name: "Auggie CLI", markers: locations,
                         locations: locations, under: home)
    }

    private func jetbrainsJunie(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // JetBrains Junie CLI sessions, logs, and update/version cache (~/.junie/{sessions,logs,cache} and $JUNIE_HOME).
        // Strictly excludes ~/.junie/allowlist.json, sandbox.json, and auth/BYOK credentials.
        let locations = [
            Location(".junie/sessions", .sessions, .workHistory),
            Location(".junie/logs", .logs, .diagnosticLog),
            Location(".junie/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.junieHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "jetbrains-junie", name: "JetBrains Junie", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func piCodingAgent(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Pi Coding Agent session store (~/.pi/agent/sessions, $PI_CODING_AGENT_DIR/sessions, $PI_CODING_AGENT_SESSION_DIR).
        // Strictly excludes auth.json (plaintext OAuth credentials), settings.json, models.json, and keybindings.json.
        let locations = [
            Location(".pi/agent/sessions", .sessions, .workHistory)
        ]
        var extra: [ScanRoot] = []
        if let sessions = env.piAgentSessionsURL() {
            extra.append(ScanRoot(url: sessions, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let directSessions = env.piSessionDirURL() {
            extra.append(ScanRoot(url: directSessions, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "pi-agent", name: "Pi Coding Agent", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func chatboxDesktop(under home: URL) -> ScanTarget? {
        // Chatbox Desktop rebuildable Electron/WebGPU caches and logs only;
        // strictly excludes config.json (API keys & local chat history), Local Storage, IndexedDB, and Preferences.
        let bundle = "Library/Application Support/xyz.chatboxapp.app"
        let legacy = "Library/Application Support/Chatbox"
        let locations = [
            Location(bundle + "/Cache", .cache, .webResponseCache),
            Location(bundle + "/Code Cache", .cache, .componentCache),
            Location(bundle + "/GPUCache", .cache, .componentCache),
            Location(bundle + "/DawnGraphiteCache", .cache, .componentCache),
            Location(bundle + "/DawnWebGPUCache", .cache, .componentCache),
            Location("Library/Logs/xyz.chatboxapp.app", .logs, .diagnosticLog),
            Location(legacy + "/Cache", .cache, .webResponseCache),
            Location(legacy + "/Code Cache", .cache, .componentCache),
            Location(legacy + "/GPUCache", .cache, .componentCache),
            Location(legacy + "/DawnGraphiteCache", .cache, .componentCache),
            Location(legacy + "/DawnWebGPUCache", .cache, .componentCache),
            Location("Library/Logs/Chatbox", .logs, .diagnosticLog)
        ]
        return localData(id: "chatbox", name: "Chatbox", markers: locations,
                         locations: locations, under: home)
    }

    private func hermesAgent(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Hermes Agent (Nous Research) sessions, logs, and cache (~/.hermes/{sessions,logs,cache} and $HERMES_HOME/{sessions,logs,cache}).
        // Strictly excludes .env (API keys & bot tokens), config.yaml, SOUL.md, state.db, memories/, skills/, and plugins/.
        let locations = [
            Location(".hermes/sessions", .sessions, .workHistory),
            Location(".hermes/logs", .logs, .diagnosticLog),
            Location(".hermes/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.hermesHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "hermes-agent", name: "Hermes Agent", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func promptfoo(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Promptfoo rebuildable LLM eval cache (~/.promptfoo/cache, $PROMPTFOO_CACHE_PATH, $PROMPTFOO_CONFIG_DIR/cache).
        // Strictly excludes promptfoo.db (SQLite eval history & prompt outputs), promptfoo.yaml, and .env.
        let locations = [
            Location(".promptfoo/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cachePath = env.promptfooCachePathURL() {
            extra.append(ScanRoot(url: cachePath, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let configCache = env.promptfooConfigCacheURL() {
            extra.append(ScanRoot(url: configCache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "promptfoo", name: "Promptfoo", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func rovoDevCLI(under home: URL) -> ScanTarget? {
        // Atlassian Rovo Dev CLI (acli rovodev) sessions, verbose logs, and cache (~/.rovodev/{sessions,logs,cache}).
        // Strictly excludes config.yml, mcp.json, mcp_config.json, and Atlassian CLI auth tokens.
        let locations = [
            Location(".rovodev/sessions", .sessions, .workHistory),
            Location(".rovodev/logs", .logs, .diagnosticLog),
            Location(".rovodev/cache", .cache, .componentCache)
        ]
        return localData(id: "rovo-dev", name: "Rovo Dev CLI", markers: locations,
                         locations: locations, under: home)
    }

    private func kimiCodeCLI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Moonshot AI Kimi Code CLI (~/.kimi-code/{sessions,logs,cache}, legacy ~/.kimi/{sessions,logs,cache}, and $KIMI_SHARE_DIR).
        // Strictly excludes config.toml, tui.toml, mcp.json, skills/, and provider/OAuth credentials.
        let locations = [
            Location(".kimi-code/sessions", .sessions, .workHistory),
            Location(".kimi-code/logs", .logs, .diagnosticLog),
            Location(".kimi-code/cache", .cache, .componentCache),
            Location(".kimi/sessions", .sessions, .workHistory),
            Location(".kimi/logs", .logs, .diagnosticLog),
            Location(".kimi/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.kimiShareSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "kimi-code", name: "Kimi Code CLI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func openInterpreter(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Open Interpreter CLI & Workstation (~/.openinterpreter/{sessions,archived_sessions,logs,cache} and $INTERPRETER_HOME).
        // Strictly excludes config.toml, config.yaml, auth.json, .env, skills/, plugins/, and logs_2.sqlite.
        let locations = [
            Location(".openinterpreter/sessions", .sessions, .workHistory),
            Location(".openinterpreter/archived_sessions", .sessions, .workHistory),
            Location(".openinterpreter/logs", .logs, .diagnosticLog),
            Location(".openinterpreter/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("archived_sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.interpreterHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "open-interpreter", name: "Open Interpreter", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func grokCLI(under home: URL) -> ScanTarget? {
        // Grok CLI (superagent-ai/grok-cli) sessions, logs, and cache (~/.grok/{sessions,logs,cache}).
        // Strictly excludes user-settings.json (apiKey, Telegram botToken, subAgents, hooks), workspace-trust.json, settings.json, and generated-media/.
        let locations = [
            Location(".grok/sessions", .sessions, .workHistory),
            Location(".grok/logs", .logs, .diagnosticLog),
            Location(".grok/cache", .cache, .componentCache)
        ]
        return localData(id: "grok-cli", name: "Grok CLI", markers: locations,
                         locations: locations, under: home)
    }

    private func inspectAI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // UK AISI Inspect AI model generation cache and eval logs (Library/Caches/inspect_ai, ~/.cache/inspect_ai, $INSPECT_CACHE_DIR, $INSPECT_LOG_DIR, $XDG_CACHE_HOME/inspect_ai).
        // Strictly excludes .env, inspect.yaml, and user task source files.
        let locations = [
            Location("Library/Caches/inspect_ai", .cache, .componentCache),
            Location(".cache/inspect_ai", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let cacheDir = env.inspectCacheDirURL() {
            extra.append(ScanRoot(url: cacheDir, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let xdgCache = env.inspectXdgCacheURL() {
            extra.append(ScanRoot(url: xdgCache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let logDir = env.inspectLogDirURL() {
            extra.append(ScanRoot(url: logDir, category: .logs, role: .diagnosticLog, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "inspect-ai", name: "Inspect AI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func codeBuddy(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // CodeBuddy CLI & Agent (~/.codebuddy/{projects,sessions,logs,cache} and $CODEBUDDY_HOME).
        // Strictly excludes .env, env.sh, credentials, memory/, settings.json, and SQLite databases.
        let locations = [
            Location(".codebuddy/projects", .sessions, .workHistory),
            Location(".codebuddy/sessions", .sessions, .workHistory),
            Location(".codebuddy/logs", .logs, .diagnosticLog),
            Location(".codebuddy/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("projects", .sessions, .workHistory),
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.codeBuddyHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "codebuddy", name: "CodeBuddy", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func arizePhoenix(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Arize Phoenix local observability & LLM tracing artifacts (~/.phoenix/{traces,logs,cache,exports} and $PHOENIX_WORKING_DIR).
        // Strictly excludes phoenix.db (SQLite trace/eval database), .env, and collector auth credentials.
        let locations = [
            Location(".phoenix/traces", .logs, .diagnosticLog),
            Location(".phoenix/logs", .logs, .diagnosticLog),
            Location(".phoenix/cache", .cache, .componentCache),
            Location(".phoenix/exports", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("traces", .logs, .diagnosticLog),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache),
            ("exports", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.phoenixWorkingDirSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "arize-phoenix", name: "Arize Phoenix", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func fabricCLI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Fabric (danielmiessler/fabric) sessions, logs, and cache (~/.config/fabric/{sessions,logs,cache} and $XDG_CONFIG_HOME/fabric).
        // Strictly excludes .env (LLM/YouTube/Jina API keys), patterns/, and contexts/.
        let locations = [
            Location(".config/fabric/sessions", .sessions, .workHistory),
            Location(".config/fabric/logs", .logs, .diagnosticLog),
            Location(".config/fabric/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("logs", .logs, .diagnosticLog),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.fabricXdgConfigSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "fabric-cli", name: "Fabric", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func forgeCode(under home: URL) -> ScanTarget? {
        // ForgeCode (antinomyhq/forgecode) sessions, logs, and cache (~/.forge/{sessions,logs,cache} and ~/forge/logs).
        // Strictly excludes .forge/.forge.db (SQLite conversation history), .forge/skills/, .forge/.env, and provider credentials.
        let locations = [
            Location(".forge/sessions", .sessions, .workHistory),
            Location(".forge/logs", .logs, .diagnosticLog),
            Location(".forge/cache", .cache, .componentCache),
            Location("forge/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "forgecode", name: "ForgeCode", markers: locations,
                         locations: locations, under: home)
    }

    private func pearAI(under home: URL) -> ScanTarget? {
        // PearAI open-source AI code editor sessions, logs, and rebuildable Electron/WebGPU caches.
        // Strictly excludes ~/.pearai/{config.json,config.yaml}, User/globalStorage, Local Storage, IndexedDB, and auth tokens.
        let appSupport = "Library/Application Support/PearAI"
        let locations = [
            Location(".pearai/sessions", .sessions, .workHistory),
            Location(".pearai/logs", .logs, .diagnosticLog),
            Location(".pearai/cache", .cache, .componentCache),
            Location(appSupport + "/Cache", .cache, .webResponseCache),
            Location(appSupport + "/Code Cache", .cache, .componentCache),
            Location(appSupport + "/GPUCache", .cache, .componentCache),
            Location(appSupport + "/DawnGraphiteCache", .cache, .componentCache),
            Location(appSupport + "/DawnWebGPUCache", .cache, .componentCache),
            Location(appSupport + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "pearai", name: "PearAI", markers: locations,
                         locations: locations, under: home)
    }

    private func voidEditor(under home: URL) -> ScanTarget? {
        // Void open-source AI code editor rebuildable Electron/WebGPU caches and diagnostic logs.
        // Strictly excludes User/globalStorage, Local Storage, IndexedDB, analytics.json, and Electron safeStorage model keys & MCP settings.
        let appSupport = "Library/Application Support/Void"
        let locations = [
            Location(appSupport + "/Cache", .cache, .webResponseCache),
            Location(appSupport + "/Code Cache", .cache, .componentCache),
            Location(appSupport + "/GPUCache", .cache, .componentCache),
            Location(appSupport + "/DawnGraphiteCache", .cache, .componentCache),
            Location(appSupport + "/DawnWebGPUCache", .cache, .componentCache),
            Location(appSupport + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "void-editor", name: "Void", markers: locations,
                         locations: locations, under: home)
    }

    private func ohMyPi(under home: URL) -> ScanTarget? {
        // Oh My Pi (omp / omp-web) coding agent session traces, logs, and rebuildable caches.
        // Strictly excludes .omp/agent/{agent.db,auth.json,omp-web-auth.json,models.yml,SYSTEM.md} and .omp/omp-web/omp-desktop-signing.key.
        let locations = [
            Location(".omp/agent/sessions", .sessions, .workHistory),
            Location(".omp/agent/logs", .logs, .diagnosticLog),
            Location(".omp/agent/cache", .cache, .componentCache)
        ]
        return localData(id: "oh-my-pi", name: "Oh My Pi", markers: locations,
                         locations: locations, under: home)
    }

    private func zcodeCLI(under home: URL) -> ScanTarget? {
        // ZCode (Z.ai GLM coding agent CLI & Desktop) logs, caches, and rebuildable Electron/WebGPU caches.
        // Strictly excludes .zcode/cli/db/db.sqlite, .zcode/cli/config.json, User/globalStorage, Local Storage, and IndexedDB.
        let appSupport = "Library/Application Support/ZCode"
        let locations = [
            Location(".zcode/cli/log", .logs, .diagnosticLog),
            Location(".zcode/cli/logs", .logs, .diagnosticLog),
            Location(".zcode/cli/cache", .cache, .componentCache),
            Location(appSupport + "/Cache", .cache, .webResponseCache),
            Location(appSupport + "/Code Cache", .cache, .componentCache),
            Location(appSupport + "/GPUCache", .cache, .componentCache),
            Location(appSupport + "/DawnGraphiteCache", .cache, .componentCache),
            Location(appSupport + "/DawnWebGPUCache", .cache, .componentCache),
            Location(appSupport + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "zcode-cli", name: "ZCode", markers: locations,
                         locations: locations, under: home)
    }

    private func amazonQ(under home: URL) -> ScanTarget? {
        // Amazon Q Developer CLI diagnostic logs and caches.
        // Strictly excludes Library/Application Support/amazon-q/data.sqlite3 (auth_kv OAuth tokens & conversations), .aws/amazonq/settings/mcp.json, .cli_bash_history, and .aws/sso/cache.
        let locations = [
            Location("Library/Application Support/amazon-q/logs", .logs, .diagnosticLog),
            Location("Library/Caches/amazon-q", .cache, .componentCache),
            Location(".aws/amazonq/cache", .cache, .componentCache),
            Location(".aws/amazonq/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "amazon-q", name: "Amazon Q", markers: locations,
                         locations: locations, under: home)
    }

    private func qoderIDE(under home: URL) -> ScanTarget? {
        // Qoder AI IDE CLI/desktop logs and rebuildable Electron/WebGPU caches.
        // Strictly excludes User/globalStorage (storage.json, state.vscdb), Local Storage, IndexedDB, and auth credentials.
        let appSupport = "Library/Application Support/Qoder"
        let locations = [
            Location(".qoder/logs", .logs, .diagnosticLog),
            Location(".qoder/cache", .cache, .componentCache),
            Location(appSupport + "/Cache", .cache, .webResponseCache),
            Location(appSupport + "/Code Cache", .cache, .componentCache),
            Location(appSupport + "/GPUCache", .cache, .componentCache),
            Location(appSupport + "/DawnGraphiteCache", .cache, .componentCache),
            Location(appSupport + "/DawnWebGPUCache", .cache, .componentCache),
            Location(appSupport + "/logs", .logs, .diagnosticLog)
        ]
        return localData(id: "qoder-ide", name: "Qoder", markers: locations,
                         locations: locations, under: home)
    }

    private func browserUse(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Browser Use (browser-use/browser-use) browser profiles, extensions, and caches plus BROWSER_USE_CONFIG_DIR / BROWSER_USE_PROFILES_DIR / XDG_CONFIG_HOME overrides.
        // Strictly excludes config.json (LLM API keys & settings), .env, and cloud auth tokens.
        let locations = [
            Location(".config/browseruse/profiles", .cache, .componentCache),
            Location(".config/browseruse/extensions", .cache, .componentCache),
            Location(".config/browseruse/cache", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("profiles", .cache, .componentCache),
            ("extensions", .cache, .componentCache),
            ("cache", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.browserUseConfigSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
            if let url = env.browserUseXdgConfigSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        if let profilesURL = env.browserUseProfilesURL() {
            extra.append(ScanRoot(url: profilesURL, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "browser-use", name: "Browser Use", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func codebuff(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Codebuff / Freebuff (~/.config/manicode and $CODEBUFF_DATA_DIR) chats, binary cache, caches, and logs.
        // Strictly excludes credentials.json (API token) and .env.
        let locations = [
            Location(".config/manicode/chats", .sessions, .workHistory),
            Location(".config/manicode/cache", .cache, .componentCache),
            Location(".config/manicode/logs", .logs, .diagnosticLog),
            Location(".config/manicode/codebuff", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("chats", .sessions, .workHistory),
            ("cache", .cache, .componentCache),
            ("logs", .logs, .diagnosticLog),
            ("codebuff", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.codebuffDataSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "codebuff", name: "Codebuff", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func tabnine(under home: URL) -> ScanTarget? {
        // Tabnine local models, engine binaries, servers, and logs.
        // Strictly excludes metrics.db and tabnine_config.json.
        let appSupport = "Library/Application Support/TabNine"
        let locations = [
            Location(appSupport + "/models", .models, .localModels),
            Location(appSupport + "/binaries", .environment, .runtime),
            Location(appSupport + "/logs", .logs, .diagnosticLog),
            Location(appSupport + "/servers", .environment, .runtime),
            Location("Library/Application Support/Code/User/globalStorage/tabnine.tabnine-vscode/binaries", .environment, .runtime)
        ]
        return localData(id: "tabnine", name: "Tabnine", markers: locations,
                         locations: locations, under: home)
    }

    private func mem0(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Mem0 (mem0ai/mem0) local cache, logs, and vector stores (~/.mem0 and $MEM0_DIR).
        // Strictly excludes history.db (SQLite memory history), config.json, and .env.
        let locations = [
            Location(".mem0/cache", .cache, .componentCache),
            Location(".mem0/logs", .logs, .diagnosticLog),
            Location(".mem0/vectors", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("cache", .cache, .componentCache),
            ("logs", .logs, .diagnosticLog),
            ("vectors", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.mem0DirSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "mem0", name: "Mem0", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func devinCLI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Devin CLI XDG caches and logs (~/.cache/devin, ~/.local/state/devin, $XDG_CACHE_HOME/devin, $XDG_STATE_HOME/devin).
        // Strictly excludes ~/.config/devin (auth credentials), ~/.local/share/devin/cli/sessions.db, cli-federal/sessions.db, and ~/.devin-airgap-config/devin/config.json.
        let locations = [
            Location(".cache/devin", .cache, .componentCache),
            Location(".local/state/devin", .logs, .diagnosticLog)
        ]
        var extra: [ScanRoot] = []
        if let cacheURL = env.devinXdgCacheURL() {
            extra.append(ScanRoot(url: cacheURL, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let stateURL = env.devinXdgStateURL() {
            extra.append(ScanRoot(url: stateURL, category: .logs, role: .diagnosticLog, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "devin-cli", name: "Devin CLI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func sourcegraphCody(under home: URL) -> ScanTarget? {
        // Sourcegraph Cody VS Code globalStorage caches/logs and platform caches.
        // Strictly excludes cody_settings.json, chat state, and Sourcegraph access tokens.
        let extRoot = "Library/Application Support/Code/User/globalStorage/sourcegraph.cody-ai"
        let locations = [
            Location(extRoot + "/cache", .cache, .componentCache),
            Location(extRoot + "/logs", .logs, .diagnosticLog),
            Location("Library/Caches/com.sourcegraph.cody", .cache, .componentCache),
            Location(".cache/cody", .cache, .componentCache)
        ]
        return localData(id: "sourcegraph-cody", name: "Sourcegraph Cody", markers: locations,
                         locations: locations, under: home)
    }

    private func plandex(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Plandex (~/.plandex-home and $PLANDEX_HOME) caches, logs, and temp files.
        // Strictly excludes accounts.json, auth.json, .credentials.json, and db/.
        let locations = [
            Location(".plandex-home/cache", .cache, .componentCache),
            Location(".plandex-home/logs", .logs, .diagnosticLog),
            Location(".plandex-home/tmp", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("cache", .cache, .componentCache),
            ("logs", .logs, .diagnosticLog),
            ("tmp", .cache, .componentCache)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.plandexHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "plandex", name: "Plandex", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func aichat(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // AIChat (sigoden/aichat) sessions and RAG indexes across macOS Application Support, XDG config, and official env overrides.
        // Strictly excludes config.yaml (LLM provider API keys), roles.yaml, messages.md, .env, and functions/.
        let locations = [
            Location("Library/Application Support/aichat/sessions", .sessions, .coworkTaskData),
            Location("Library/Application Support/aichat/rags", .appData, .appState),
            Location(".config/aichat/sessions", .sessions, .coworkTaskData),
            Location(".config/aichat/rags", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let url = env.aichatConfigSubdirectoryURL("sessions") {
            extra.append(ScanRoot(url: url, category: .sessions, role: .coworkTaskData, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.aichatConfigSubdirectoryURL("rags") {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.aichatSessionsURL() {
            extra.append(ScanRoot(url: url, category: .sessions, role: .coworkTaskData, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.aichatRagsURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "aichat", name: "AIChat", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func gptme(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // gptme (ErikBjare/gptme) conversation logs and caches across XDG, macOS platform dirs, $GPTME_LOGS_HOME, and $XDG_DATA_HOME/gptme/logs.
        // Strictly excludes ~/.config/gptme/config.toml (API keys & MCP secrets) and .env.
        let locations = [
            Location(".local/share/gptme/logs", .sessions, .coworkTaskData),
            Location("Library/Application Support/gptme/logs", .sessions, .coworkTaskData),
            Location("Library/Caches/gptme", .cache, .componentCache),
            Location(".cache/gptme", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.gptmeLogsHomeURL() {
            extra.append(ScanRoot(url: url, category: .sessions, role: .coworkTaskData, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.gptmeXdgDataLogsURL() {
            extra.append(ScanRoot(url: url, category: .sessions, role: .coworkTaskData, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "gptme", name: "gptme", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func llmCLI(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Simon Willison's LLM CLI (io.datasette.llm & $LLM_USER_PATH) templates and local GGUF/llama-cpp model directories.
        // Strictly excludes keys.json (plaintext provider API keys), logs.db (prompt/response transcripts), and aliases.json.
        let locations = [
            Location("Library/Application Support/io.datasette.llm/templates", .appData, .appState),
            Location("Library/Application Support/io.datasette.llm/gguf", .models, .localModels),
            Location("Library/Application Support/io.datasette.llm/llama-cpp", .models, .localModels),
            Location(".config/io.datasette.llm/templates", .appData, .appState),
            Location(".config/io.datasette.llm/gguf", .models, .localModels)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("templates", .appData, .appState),
            ("gguf", .models, .localModels),
            ("llama-cpp", .models, .localModels)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.llmUserPathSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "llm-cli", name: "LLM CLI", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func mempalace(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // MemPalace (MemPalace/mempalace) local vector embeddings and palace drawers (~/.mempalace/{chroma,palace} and $MEMPALACE_PALACE_PATH).
        // Strictly excludes ~/.mempalace/palace.db (SQLite metadata), ~/.mempalace/wings/ (personal memory facts/events), and .env.
        let locations = [
            Location(".mempalace/chroma", .appData, .appState),
            Location(".mempalace/palace", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let url = env.mempalacePalacePathURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "mempalace", name: "MemPalace", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func agentmemory(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // AgentMemory (rohitg00/agentmemory) local MCP server cache, logs, and vector subdirectories.
        // Strictly excludes state_store.db (persistent prompt/tool-call memory database), config.json, and .env.
        let locations = [
            Location("Library/Application Support/agentmemory/cache", .cache, .componentCache),
            Location("Library/Application Support/agentmemory/logs", .logs, .diagnosticLog),
            Location("Library/Application Support/agentmemory/vectors", .appData, .appState),
            Location(".local/share/agentmemory/cache", .cache, .componentCache),
            Location(".local/share/agentmemory/logs", .logs, .diagnosticLog),
            Location(".local/share/agentmemory/vectors", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("cache", .cache, .componentCache),
            ("logs", .logs, .diagnosticLog),
            ("vectors", .appData, .appState)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.agentmemoryXdgDataSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "agentmemory", name: "AgentMemory", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func shellGPT(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Shell-GPT (TheR1D/shell_gpt) chat and request cache directories plus $CHAT_CACHE_PATH and $CACHE_PATH.
        // Strictly excludes ~/.config/shell_gpt/.sgptrc (plaintext OpenAI/DeepSeek/OpenRouter API keys) and functions/.
        let locations = [
            Location(".config/shell_gpt/chat_cache", .sessions, .workHistory),
            Location(".config/shell_gpt/cache", .cache, .componentCache),
            Location("Library/Caches/shell_gpt", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.shellGptChatCachePathURL() {
            extra.append(ScanRoot(url: url, category: .sessions, role: .workHistory, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.shellGptCachePathURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "shell-gpt", name: "Shell-GPT", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func deepseekHarness(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // DeepSeek Harness (deepseek-ai/deepseek-harness, dsh) session logs and caches (~/.dsh/{sessions,cache,logs} and $DSH_HOME).
        // Strictly excludes profiles/ (cordis.patch.yml & provider secrets), storages/workspace.json, auth.json, and .env.
        let locations = [
            Location(".dsh/sessions", .sessions, .workHistory),
            Location(".dsh/cache", .cache, .componentCache),
            Location(".dsh/logs", .logs, .diagnosticLog)
        ]
        var extra: [ScanRoot] = []
        let envSpecs: [(String, StorageCategory, StorageRole)] = [
            ("sessions", .sessions, .workHistory),
            ("cache", .cache, .componentCache),
            ("logs", .logs, .diagnosticLog)
        ]
        for (subdir, category, role) in envSpecs {
            if let url = env.dshHomeSubdirectoryURL(subdir) {
                extra.append(ScanRoot(url: url, category: category, role: role, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
        }
        return localData(id: "deepseek-harness", name: "DeepSeek Harness", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func chromadbCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // ChromaDB local ONNX embedding model cache (~/.cache/chroma/onnx_models, Library/Caches/chroma, $XDG_CACHE_HOME/chroma/onnx_models).
        // Strictly excludes user vector databases (chroma.sqlite3) and .env.
        let locations = [
            Location(".cache/chroma/onnx_models", .models, .localModels),
            Location("Library/Caches/chroma", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.chromaXdgOnnxModelsURL() {
            extra.append(ScanRoot(url: url, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "chromadb-cache", name: "ChromaDB Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func litellmCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // LiteLLM (BerriAI/litellm) local diskcache directories (~/.cache/litellm, ~/.litellm_cache, $LITELLM_CACHE_DIR, $XDG_CACHE_HOME/litellm).
        // Strictly excludes ~/.config/litellm/config.yaml (master & provider API keys) and .env.
        let locations = [
            Location(".cache/litellm", .cache, .componentCache),
            Location(".litellm_cache", .cache, .componentCache),
            Location("Library/Caches/litellm", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.litellmCacheDirURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.litellmXdgCacheURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "litellm-cache", name: "LiteLLM Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func composio(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Composio (ComposioHQ/composio) MCP runtime caches, logs, and plugin directories (~/.composio/{cache,logs,plugins} and $COMPOSIO_CACHE_DIR).
        // Strictly excludes ~/.composio/user_data.json (API key & OAuth tokens), auth.json, and .env.
        let locations = [
            Location(".composio/cache", .cache, .componentCache),
            Location(".composio/logs", .logs, .diagnosticLog),
            Location(".composio/plugins", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let url = env.composioCacheDirURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "composio", name: "Composio", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func dvcCache(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // DVC (iterative/dvc) ML dataset/model cache (Library/Caches/dvc, ~/.cache/dvc, $DVC_SITE_CACHE_DIR, $XDG_CACHE_HOME/dvc).
        // Strictly excludes ~/.config/dvc/config and config.local (cloud storage credentials).
        let locations = [
            Location("Library/Caches/dvc", .cache, .componentCache),
            Location(".cache/dvc", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.dvcSiteCacheDirURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.dvcXdgCacheURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "dvc-cache", name: "DVC Cache", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func mlflow(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // MLflow (mlflow/mlflow) local cache and artifact stores (~/.cache/mlflow, Library/Caches/mlflow, $MLFLOW_ARTIFACT_ROOT, $XDG_CACHE_HOME/mlflow).
        // Strictly excludes ~/.mlflow/credentials, mlflow.db, and .env.
        let locations = [
            Location(".cache/mlflow", .cache, .componentCache),
            Location("Library/Caches/mlflow", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.mlflowArtifactRootURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.mlflowXdgCacheURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "mlflow", name: "MLflow", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func labelStudio(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Label Studio (HumanSignal/label-studio) uploaded media and export payloads only.
        // Strictly excludes label_studio.sqlite3 (user accounts & API tokens) and .env.
        let locations = [
            Location("Library/Application Support/label-studio/media", .appData, .appState),
            Location("Library/Application Support/label-studio/export", .cache, .componentCache),
            Location(".local/share/label-studio/media", .appData, .appState),
            Location(".local/share/label-studio/export", .cache, .componentCache)
        ]
        var extra: [ScanRoot] = []
        if let url = env.labelStudioMediaDirURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.labelStudioExportDirURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "label-studio", name: "Label Studio", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func zenml(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // ZenML (zenml-io/zenml) local artifact stores under Library/Application Support/zenml/local_stores,
        // ~/.config/zenml/local_stores, and $ZENML_CONFIG_PATH/local_stores.
        // Strictly excludes config.yaml (active store credentials & server URLs) and .env.
        let locations = [
            Location("Library/Application Support/zenml/local_stores", .appData, .appState),
            Location(".config/zenml/local_stores", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let url = env.zenmlLocalStoresDirURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "zenml", name: "ZenML", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func weaviateEmbedded(under home: URL, env: EnvironmentPathResolver) -> ScanTarget? {
        // Weaviate Embedded (weaviate/weaviate) server binary cache (~/.cache/weaviate-embedded) and local vector persistence (~/.local/share/weaviate, $PERSISTENCE_DATA_PATH).
        // Strictly excludes weaviate-config.json, .env, and API/OIDC credentials.
        let locations = [
            Location(".cache/weaviate-embedded", .cache, .componentCache),
            Location(".local/share/weaviate", .appData, .appState)
        ]
        var extra: [ScanRoot] = []
        if let url = env.weaviatePersistenceDataPathURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.weaviateEmbeddedXdgCacheURL() {
            extra.append(ScanRoot(url: url, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        if let url = env.weaviateXdgDataURL() {
            extra.append(ScanRoot(url: url, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
        }
        return localData(id: "weaviate-embedded", name: "Weaviate Embedded", markers: locations,
                         locations: locations, extraRoots: extra, under: home)
    }

    private func extraEnvironmentRoots(for ruleID: String, resolver: EnvironmentPathResolver) -> [ScanRoot] {
        switch ruleID {
        case "openai-codex":
            return resolver.codexHomeURL().map {
                [ScanRoot(url: $0, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
            } ?? []
        case "ollama":
            return resolver.ollamaModelsURL().map {
                [ScanRoot(url: $0, category: .models, role: .localModels, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR))]
            } ?? []
        case "opencode":
            var extra: [ScanRoot] = []
            if let data = resolver.openCodeDataURL() {
                extra.append(ScanRoot(url: data, category: .appData, role: .appState, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
            if let cache = resolver.openCodeCacheURL() {
                extra.append(ScanRoot(url: cache, category: .cache, role: .componentCache, isDesktopLeftoverRoot: nil, expectedFileType: mode_t(S_IFDIR)))
            }
            return extra
        default:
            return []
        }
    }

    private func mergeRoots(_ base: [ScanRoot], extra: [ScanRoot]) -> [ScanRoot] {
        guard !extra.isEmpty else { return base }
        var seen = Set(base.map { $0.url.standardizedFileURL.path })
        var merged = base
        for root in extra {
            let normalized = root.url.standardizedFileURL.path
            if seen.insert(normalized).inserted {
                merged.append(root)
            }
        }
        return merged
    }

    private func localData(id: String, name: String, markers: [Location], locations: [Location], extraRoots: [ScanRoot] = [], under home: URL) -> ScanTarget? {
        guard hasDataMarkers(markers, under: home) || !extraRoots.isEmpty else { return nil }
        return ScanTarget(id: id, name: name, roots: mergeRoots(roots(for: locations, under: home), extra: extraRoots))
    }

    private func hasDataMarkers(_ markers: [Location], under home: URL) -> Bool {
        markers.contains { pathKind(of: $0.path, under: home) == $0.kind }
    }

    private func cursorTranscripts(under home: URL) -> [Location] {
        let projects = ".cursor/projects"
        return directoryNames(in: projects, under: home).map {
            Location(projects + "/" + $0 + "/agent-transcripts", .sessions, .workHistory)
        }
    }

    private func roots(for locations: [Location], under home: URL, desktopLeftoverPaths: Set<String>? = nil) -> [ScanRoot] {
        locations.compactMap { location in
            let kind = pathKind(of: location.path, under: home)
            guard kind == location.kind || kind == .blocked else { return nil }
            // Preserve blocked roots as unscanned locations. The scanner never opens through links.
            let url = home.appendingPathComponent(location.path, isDirectory: location.kind == .directory)
            let isDesktopLeftoverRoot = desktopLeftoverPaths.map { $0.contains(location.path) }
            let role = isDesktopLeftoverRoot == true && location.role == .systemCache ? .unclassified : location.role
            let expectedFileType = mode_t(location.kind == .directory ? S_IFDIR : S_IFREG)
            return ScanRoot(url: url, category: location.category, role: role,
                            isDesktopLeftoverRoot: isDesktopLeftoverRoot, expectedFileType: expectedFileType)
        }
    }

    private func installedBundles(in folders: [URL]) -> (bundles: [String: Bundle], complete: Bool) {
        let identifiers = Set(Self.rules.compactMap(\.bundleID))
        var found: [String: Bundle] = [:]
        // Prefer the established paths and names. Renamed direct children are checked afterward.
        for folder in folders {
            for rule in Self.rules {
                guard let bundleID = rule.bundleID, found[bundleID] == nil else { continue }
                for name in rule.bundleNames {
                    let url = folder.appendingPathComponent(name, isDirectory: true)
                    guard FileManager.default.fileExists(atPath: url.path) else { continue }
                    if let bundle = Bundle(url: url), bundle.bundleIdentifier == bundleID {
                        found[bundleID] = bundle
                        break
                    }
                }
            }
        }

        var complete = true
        for folder in folders where found.count < identifiers.count {
            var info = stat()
            guard lstat(folder.path, &info) == 0 else {
                if errno != ENOENT { complete = false }
                continue
            }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  let children = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isAliasFileKey]) else {
                complete = false
                continue
            }
            for child in children {
                let isAlias = (try? child.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true
                guard isAlias || child.pathExtension.lowercased() == "app" else { continue }
                let bundleURL: URL
                if isAlias {
                    guard let resolved = try? URL(resolvingAliasFileAt: child, options: [.withoutUI, .withoutMounting]) else {
                        complete = false
                        continue
                    }
                    guard resolved.pathExtension.lowercased() == "app" else { continue }
                    bundleURL = resolved
                } else {
                    bundleURL = child
                }
                guard let bundle = Bundle(url: bundleURL), let id = bundle.bundleIdentifier, !id.isEmpty else {
                    complete = false
                    continue
                }
                if identifiers.contains(id), found[id] == nil { found[id] = bundle }
            }
        }
        return (found, complete)
    }

    private enum PathKind: Sendable {
        case directory, file, missing, blocked
    }

    private let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    private func pathKind(of relativePath: String, under home: URL) -> PathKind {
        let components = relativePath.split(separator: "/").map(String.init)
        guard let name = components.last else { return .missing }
        let parent = openDirectory(components.dropLast(), under: home)
        guard parent >= 0 else { return errno == ENOENT ? .missing : .blocked }
        defer { _ = close(parent) }
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            return errno == ENOENT ? .missing : .blocked
        }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        case S_IFLNK: return .blocked
        default: return .missing
        }
    }

    private func openDirectory(_ components: ArraySlice<String>, under home: URL) -> Int32 {
        var descriptor = open(home.path, directoryFlags)
        guard descriptor >= 0 else { return -1 }
        for component in components {
            let child = openat(descriptor, component, directoryFlags)
            let error = errno
            _ = close(descriptor)
            guard child >= 0 else {
                errno = error
                return -1
            }
            descriptor = child
        }
        return descriptor
    }

    private func directoryNames(in relativePath: String, under home: URL) -> [String] {
        let components = relativePath.split(separator: "/").map(String.init)
        let descriptor = openDirectory(components[...], under: home)
        guard descriptor >= 0 else { return [] }
        guard let directory = fdopendir(descriptor) else {
            _ = close(descriptor)
            return []
        }
        defer { _ = closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let capacity = MemoryLayout.size(ofValue: entry.pointee.d_name)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & S_IFMT == S_IFDIR else { continue }
            names.append(name)
        }
        return names.sorted()
    }

    private struct Location: Sendable {
        let path: String
        let category: StorageCategory
        let role: StorageRole
        let kind: PathKind

        init(_ path: String, _ category: StorageCategory, _ role: StorageRole, kind: PathKind = .directory) {
            self.path = path
            self.category = category
            self.role = role
            self.kind = kind
        }
    }

    private struct Rule: Sendable {
        let id: String
        let name: String
        let bundleID: String?
        let bundleNames: [String]
        var dataMarkers: Set<String> = []
        var leftoverRoots: [String] = []
        // List specific folders before the encompassing folder for category attribution.
        let locations: [Location]
    }

    private static let chatGPTClassicUpdateDownloads =
        "Library/Caches/com.openai.chat/org.sparkle-project.Sparkle/PersistentDownloads"
    private static let claudeCoworkBundle = "Library/Application Support/Claude/vm_bundles/claudevm.bundle"
    private static let claudeCoworkTaskHistory = "Library/Application Support/Claude/local-agent-mode-sessions"
    private static let claudeCoworkRuntime = claudeCoworkBundle + "/rootfs.img"
    private static let claudeCoworkTaskDisk = claudeCoworkBundle + "/sessiondata.img"
    private static let geminiDesktopCache = "Library/Caches/com.google.GeminiMacOS"
    private static let windsurfDesktopProfiles = [
        "Library/Application Support/Windsurf", "Library/Application Support/Devin"
    ]
    private static let windsurfDesktopSupport = [".codeium/windsurf", ".windsurf/extensions", ".devin/extensions"]

    private static let rules = [
        Rule(
            id: "openai-codex",
            name: "ChatGPT / Codex",
            bundleID: "com.openai.codex",
            bundleNames: ["ChatGPT.app", "Codex.app"],
            dataMarkers: [".codex/sessions", ".codex/archived_sessions"],
            leftoverRoots: [
                "Library/Caches/com.openai.codex",
                "Library/Application Support/Codex/Default/GPUCache",
                "Library/HTTPStorages/com.openai.codex",
            ],
            locations: [
                Location(".codex/sessions", .sessions, .workHistory),
                Location(".codex/archived_sessions", .sessions, .workHistory),
                Location(".codex/computer-use", .environment, .runtime),
                Location(".codex/cache", .cache, .unclassified),
                Location(".codex/tmp", .cache, .temporary),
                Location(".codex", .appData, .appState),
                Location(".cache/codex-runtimes", .environment, .runtime),
                Location("Library/Caches/com.openai.codex", .cache, .systemCache),
                Location("Library/Application Support/Codex/Crashpad", .logs, .diagnosticLog),
                Location("Library/Application Support/Codex/Default/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Codex/GraphiteDawnCache", .cache, .componentCache),
                Location("Library/Application Support/Codex/Default/DawnGraphiteCache", .cache, .componentCache),
                Location("Library/Application Support/Codex/Default/DawnWebGPUCache", .cache, .componentCache),
                Location("Library/Application Support/Codex", .appData, .appState),
                Location("Library/Application Support/com.openai.codex", .appData, .appState),
                Location("Library/HTTPStorages/com.openai.codex", .appData, .appState)
            ]
        ),
        Rule(
            id: "openai-chatgpt-classic",
            name: "ChatGPT Classic",
            bundleID: "com.openai.chat",
            bundleNames: ["ChatGPT Classic.app", "ChatGPT.app"],
            leftoverRoots: [chatGPTClassicUpdateDownloads],
            locations: [Location(chatGPTClassicUpdateDownloads, .cache, .unclassified)]
        ),
        Rule(
            id: "claude-desktop",
            name: "Claude",
            bundleID: "com.anthropic.claudefordesktop",
            bundleNames: ["Claude.app"],
            dataMarkers: [claudeCoworkTaskHistory, claudeCoworkRuntime, claudeCoworkTaskDisk],
            leftoverRoots: ["Library/Caches/com.anthropic.claudefordesktop", "Library/HTTPStorages/com.anthropic.claudefordesktop"],
            locations: [
                Location("Library/Application Support/Claude/Cache", .cache, .webResponseCache),
                Location("Library/Application Support/Claude/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Claude/Code Cache/wasm", .cache, .componentCache),
                Location("Library/Application Support/Claude/Code Cache", .cache, .unclassified),
                Location("Library/Application Support/Claude/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Claude/GraphiteDawnCache", .cache, .componentCache),
                Location(claudeCoworkTaskHistory, .sessions, .coworkTaskData),
                Location(claudeCoworkRuntime, .environment, .coworkRuntime, kind: .file),
                Location(claudeCoworkTaskDisk, .sessions, .coworkTaskData, kind: .file),
                Location("Library/Application Support/Claude/claude-code", .environment, .runtime),
                Location("Library/Application Support/Claude", .appData, .appState),
                Location("Library/Caches/com.anthropic.claudefordesktop", .cache, .systemCache),
                Location("Library/HTTPStorages/com.anthropic.claudefordesktop", .appData, .appState),
                Location("Library/Logs/Claude", .logs, .diagnosticLog)
            ]
        ),
        Rule(
            id: "gemini-desktop",
            name: L10n.text("Gemini Desktop"),
            bundleID: "com.google.GeminiMacOS",
            bundleNames: ["Gemini.app"],
            leftoverRoots: [
                geminiDesktopCache, "Library/Application Support/com.google.GeminiMacOS",
                "Library/HTTPStorages/com.google.GeminiMacOS", "Library/WebKit/com.google.GeminiMacOS"
            ],
            locations: [
                Location(geminiDesktopCache + "/Logs", .logs, .diagnosticLog),
                Location(geminiDesktopCache + "/WebKit/NetworkCache", .cache, .webResponseCache),
                Location(geminiDesktopCache + "/fsCachedData", .cache, .webResponseCache),
                Location(geminiDesktopCache + "/Cache.db", .cache, .webResponseCache, kind: .file),
                Location(geminiDesktopCache + "/Cache.db-wal", .cache, .webResponseCache, kind: .file),
                Location(geminiDesktopCache + "/Cache.db-shm", .cache, .webResponseCache, kind: .file),
                Location(geminiDesktopCache, .cache, .systemCache),
                Location("Library/Application Support/com.google.GeminiMacOS", .appData, .appState),
                Location("Library/HTTPStorages/com.google.GeminiMacOS", .appData, .appState),
                Location("Library/WebKit/com.google.GeminiMacOS", .appData, .appState)
            ]
        ),
        Rule(
            id: "cursor",
            name: L10n.text("Cursor / Grok Build"),
            bundleID: "com.todesktop.230313mzl4w4u92",
            bundleNames: ["Grok Build.app", "Cursor.app"],
            dataMarkers: [".cursor/projects", "Library/Application Support/Cursor"],
            locations: [
                Location(".cursor/projects", .appData, .appState),
                Location(".cursor", .appData, .appState),
                Location("Library/Application Support/Cursor/User/globalStorage/state.vscdb.backup", .cache, .temporary, kind: .file),
                Location("Library/Application Support/Cursor/User/globalStorage", .appData, .appState),
                Location("Library/Application Support/Cursor/User/workspaceStorage", .appData, .appState),
                Location("Library/Application Support/Cursor/Cache", .cache, .webResponseCache),
                Location("Library/Application Support/Cursor/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Cursor/Code Cache", .appData, .appState),
                Location("Library/Application Support/Cursor/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Cursor/logs", .logs, .diagnosticLog),
                Location("Library/Application Support/Cursor", .appData, .appState)
            ]
        ),
        Rule(
            id: "windsurf",
            name: L10n.text("Devin Desktop / Windsurf"),
            bundleID: nil,
            bundleNames: [],
            dataMarkers: Set(windsurfDesktopProfiles + windsurfDesktopSupport),
            locations: windsurfDesktopProfiles.flatMap { profile in
                [
                    Location(profile + "/User/History", .sessions, .workHistory),
                    Location(profile + "/logs", .logs, .diagnosticLog),
                    Location(profile + "/crashpad", .logs, .diagnosticLog),
                    Location(profile, .appData, .appState)
                ]
            } + windsurfDesktopSupport.map { Location($0, .appData, .appState) }
        ),
        Rule(
            id: "antigravity",
            name: L10n.text("Antigravity"),
            bundleID: "com.google.antigravity",
            bundleNames: ["Antigravity.app"],
            dataMarkers: [".gemini/antigravity", "Library/Application Support/Antigravity"],
            locations: [
                Location("Library/Application Support/Antigravity/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Antigravity/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Antigravity/Code Cache/wasm", .cache, .componentCache),
                Location("Library/Application Support/Antigravity/GraphiteDawnCache", .cache, .componentCache),
                Location("Library/Application Support/Antigravity/Cache", .cache, .webResponseCache),
                Location(".gemini/antigravity/brain", .sessions, .workHistory),
                Location(".gemini/antigravity", .appData, .appState),
                Location("Library/Application Support/Antigravity", .appData, .appState)
            ]
        ),
        Rule(
            id: "antigravity-ide",
            name: "Antigravity IDE",
            bundleID: "com.google.antigravity-ide",
            bundleNames: ["Antigravity IDE.app"],
            dataMarkers: [".gemini/antigravity-ide", ".antigravity-ide", "Library/Application Support/Antigravity IDE"],
            leftoverRoots: [
                "Library/Application Support/Antigravity IDE/GPUCache",
                "Library/Application Support/Antigravity IDE/Code Cache/js"
            ],
            locations: [
                Location("Library/Application Support/Antigravity IDE/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Antigravity IDE/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Antigravity IDE/Cache", .cache, .webResponseCache),
                Location(".gemini/antigravity-ide/brain", .sessions, .workHistory),
                Location(".gemini/antigravity-ide", .appData, .appState),
                Location(".antigravity-ide", .appData, .appState),
                Location("Library/Application Support/Antigravity IDE", .appData, .appState)
            ]
        ),
        Rule(
            id: "opencode",
            name: L10n.text("OpenCode"),
            bundleID: "ai.opencode.desktop",
            bundleNames: ["OpenCode.app"],
            dataMarkers: [".local/share/opencode", ".config/opencode"],
            locations: [
                Location(".local/share/opencode/log", .logs, .diagnosticLog),
                Location(".local/share/opencode", .appData, .appState),
                Location(".config/opencode", .appData, .appState)
            ]
        ),
        Rule(
            id: "ollama",
            name: L10n.text("Ollama"),
            bundleID: "com.electron.ollama",
            bundleNames: ["Ollama.app"],
            dataMarkers: [".ollama/models"],
            locations: [
                Location(".ollama/models", .models, .localModels),
                Location(".ollama/logs", .logs, .diagnosticLog)
            ]
        ),
        Rule(
            id: "lm-studio",
            name: L10n.text("LM Studio"),
            bundleID: "ai.elementlabs.lmstudio",
            bundleNames: ["LM Studio.app"],
            dataMarkers: [
                ".lmstudio/models",
                ".cache/lm-studio/models",
                ".lmstudio/conversations",
                ".lmstudio/server-logs",
                ".lmstudio/extensions/backends",
                ".cache/lm-studio/extensions/backends"
            ],
            locations: [
                Location(".lmstudio/models", .models, .localModels),
                Location(".cache/lm-studio/models", .models, .localModels),
                Location(".lmstudio/extensions/backends", .environment, .runtime),
                Location(".cache/lm-studio/extensions/backends", .environment, .runtime),
                Location(".lmstudio/conversations", .sessions, .workHistory),
                Location(".lmstudio/server-logs", .logs, .diagnosticLog),
                Location(".lmstudio/config-presets", .appData, .appState)
            ]
        ),
        Rule(
            id: "trae",
            name: L10n.text("Trae"),
            bundleID: "com.trae.app",
            bundleNames: ["Trae.app"],
            dataMarkers: ["Library/Application Support/Trae", ".trae"],
            leftoverRoots: [
                "Library/Application Support/Trae/GPUCache",
                "Library/Application Support/Trae/Code Cache/js"
            ],
            locations: [
                Location("Library/Application Support/Trae/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Trae/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Trae/Code Cache/wasm", .cache, .componentCache),
                Location("Library/Application Support/Trae/GraphiteDawnCache", .cache, .componentCache),
                Location("Library/Application Support/Trae/Cache", .cache, .webResponseCache),
                Location("Library/Application Support/Trae/logs", .logs, .diagnosticLog),
                Location("Library/Application Support/Trae/Crashpad", .logs, .diagnosticLog),
                Location("Library/Application Support/Trae/User/History", .sessions, .workHistory),
                Location("Library/Application Support/Trae/User/globalStorage", .appData, .appState),
                Location("Library/Application Support/Trae/User/workspaceStorage", .appData, .appState),
                Location("Library/Application Support/Trae", .appData, .appState),
                Location(".trae", .appData, .appState)
            ]
        ),
        Rule(
            id: "zed",
            name: L10n.text("Zed"),
            bundleID: "dev.zed.Zed",
            bundleNames: ["Zed.app"],
            dataMarkers: ["Library/Application Support/Zed"],
            leftoverRoots: ["Library/Caches/Zed", "Library/Logs/Zed"],
            locations: [
                Location("Library/Application Support/Zed/conversations", .sessions, .workHistory),
                Location("Library/Application Support/Zed/threads", .sessions, .workHistory),
                Location("Library/Application Support/Zed/prompts", .appData, .appState),
                Location("Library/Application Support/Zed/copilot", .environment, .runtime),
                Location("Library/Application Support/Zed/languages", .environment, .runtime),
                Location("Library/Application Support/Zed/extensions", .appData, .appState),
                Location("Library/Application Support/Zed", .appData, .appState),
                Location("Library/Caches/Zed", .cache, .systemCache),
                Location("Library/Logs/Zed", .logs, .diagnosticLog)
            ]
        ),
        Rule(
            id: "kiro-ide",
            name: "Kiro",
            bundleID: "dev.kiro.desktop",
            bundleNames: ["Kiro.app"],
            dataMarkers: [
                "Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent",
                "Library/Application Support/Kiro/User/workspaceStorage",
                ".kiro"
            ],
            leftoverRoots: [
                "Library/Application Support/Kiro/Cache",
                "Library/Application Support/Kiro/GPUCache",
                "Library/Application Support/Kiro/Code Cache/js",
                "Library/Application Support/Kiro/logs"
            ],
            // Strictly exclude ~/.aws/sso/cache/kiro-auth-token.json so AWS SSO credentials are never touched.
            locations: [
                Location("Library/Application Support/Kiro/User/globalStorage/kiro.kiroagent", .sessions, .workHistory),
                Location("Library/Application Support/Kiro/User/History", .sessions, .workHistory),
                Location("Library/Application Support/Kiro/User/workspaceStorage", .appData, .appState),
                Location("Library/Application Support/Kiro/Cache", .cache, .webResponseCache),
                Location("Library/Application Support/Kiro/GPUCache", .cache, .componentCache),
                Location("Library/Application Support/Kiro/Code Cache/js", .cache, .componentCache),
                Location("Library/Application Support/Kiro/CachedData", .cache, .componentCache),
                Location("Library/Application Support/Kiro/DawnGraphiteCache", .cache, .componentCache),
                Location("Library/Application Support/Kiro/DawnWebGPUCache", .cache, .componentCache),
                Location("Library/Application Support/Kiro/logs", .logs, .diagnosticLog),
                Location(".kiro", .appData, .appState)
            ]
        ),
        Rule(
            id: "warp",
            name: "Warp",
            bundleID: "dev.warp.Warp-Stable",
            bundleNames: ["Warp.app"],
            dataMarkers: ["Library/Application Support/dev.warp.Warp-Stable"],
            leftoverRoots: ["Library/Caches/dev.warp.Warp-Stable", "Library/Logs/warp.log"],
            locations: [
                Location("Library/Application Support/dev.warp.Warp-Stable", .appData, .appState),
                Location("Library/Caches/dev.warp.Warp-Stable", .cache, .systemCache),
                Location("Library/Logs/warp.log", .logs, .diagnosticLog, kind: .file)
            ]
        )
    ]
}
