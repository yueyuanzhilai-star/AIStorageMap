using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace StorageMap.Windows
{
    public enum Area { WorkHistory, OtherState }
    public enum Coverage { Complete, Partial, NotScanned }

    public sealed class LocationUsage
    {
        public string Path { get; private set; }
        public Area Area { get; private set; }
        public Coverage Coverage { get; internal set; }
        public long Bytes { get; internal set; }
        public long AllocatedBytes { get; internal set; }
        public long SparseSavingsBytes { get { return Bytes > AllocatedBytes ? Bytes - AllocatedBytes : 0; } }
        public int DeduplicatedHardLinkCount { get; internal set; }
        public int CloudOnlyFileCount { get; internal set; }
        public long CloudOnlyLogicalBytes { get; internal set; }
        public int SkippedEntries { get; internal set; }

        internal LocationUsage(string path, Area area)
        {
            Path = path;
            Area = area;
            Coverage = Coverage.NotScanned;
        }
    }

    public sealed class AppUsage
    {
        public string Name { get; private set; }
        public IList<LocationUsage> Locations { get; private set; }

        public long Bytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.Bytes);
                return total;
            }
        }

        public long AllocatedBytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.AllocatedBytes);
                return total;
            }
        }

        public long SparseSavingsBytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.SparseSavingsBytes);
                return total;
            }
        }

        public int DeduplicatedHardLinkCount
        {
            get
            {
                int total = 0;
                foreach (LocationUsage location in Locations)
                    total = location.DeduplicatedHardLinkCount > int.MaxValue - total ? int.MaxValue : total + location.DeduplicatedHardLinkCount;
                return total;
            }
        }

        public int CloudOnlyFileCount
        {
            get
            {
                int total = 0;
                foreach (LocationUsage location in Locations)
                    total = location.CloudOnlyFileCount > int.MaxValue - total ? int.MaxValue : total + location.CloudOnlyFileCount;
                return total;
            }
        }

        public long CloudOnlyLogicalBytes
        {
            get
            {
                long total = 0;
                foreach (LocationUsage location in Locations)
                    total = Scanner.AddBytes(total, location.CloudOnlyLogicalBytes);
                return total;
            }
        }

        public Coverage Coverage
        {
            get
            {
                bool measured = false;
                bool incomplete = false;
                foreach (LocationUsage location in Locations)
                {
                    measured |= location.Coverage != Coverage.NotScanned;
                    incomplete |= location.Coverage != Coverage.Complete;
                }
                return measured ? (incomplete ? Coverage.Partial : Coverage.Complete) : Coverage.NotScanned;
            }
        }

        internal AppUsage(string name, List<LocationUsage> locations)
        {
            Name = name;
            Locations = locations.AsReadOnly();
        }
    }

    public sealed class InventoryReport
    {
        public bool ProfileReadable { get; private set; }
        public IList<AppUsage> Apps { get; private set; }

        internal InventoryReport(bool profileReadable, List<AppUsage> apps)
        {
            ProfileReadable = profileReadable;
            Apps = apps.AsReadOnly();
        }
    }

    public static class Scanner
    {
        private const int MaximumDepth = 256;

        private sealed class Rule
        {
            internal readonly string Name;
            internal readonly string[] Folders;
            internal readonly HashSet<string> HistoryFolders;
            internal readonly HashSet<string> HistoryFiles;

            internal Rule(string name, string[] folders, string[] historyFolders, string[] historyFiles)
            {
                Name = name;
                Folders = folders;
                HistoryFolders = new HashSet<string>(historyFolders, StringComparer.OrdinalIgnoreCase);
                HistoryFiles = new HashSet<string>(historyFiles, StringComparer.OrdinalIgnoreCase);
            }

            internal bool IsHistory(string name)
            {
                return HistoryFolders.Contains(name) || HistoryFiles.Contains(name);
            }
        }

        private static readonly Rule[] Rules = {
            new Rule("Codex", new[] {
                ".codex",
                @"AppData\Local\OpenAI\Codex\runtimes",
                @"AppData\Local\OpenAI\Codex\Crashpad",
                @".cache\codex-runtimes"
            }, new[] { "sessions", "archived_sessions" }, new[] { "history.jsonl" }),
            new Rule("Claude Code", new[] {
                ".claude",
                @".local\share\claude\versions",
                @"AppData\Local\claude-cli-nodejs",
                @".cache\claude-cli-nodejs"
            }, new[] { "projects", "file-history" }, new[] { "history.jsonl" }),
            new Rule("Claude Desktop", new[] { @"AppData\Local\Claude-Data", @"AppData\Roaming\Claude" },
                new string[0], new string[0]),
            new Rule("Cursor", new[] { @"AppData\Roaming\Cursor", ".cursor" }, new[] { "projects" }, new string[0]),
            new Rule("Trae", new[] { @"AppData\Roaming\Trae", ".trae" }, new string[0], new string[0]),
            new Rule("Continue", new[] { ".continue" }, new[] { "sessions" }, new string[0]),
            new Rule("Cline", new[] { @"AppData\Roaming\Code\User\globalStorage\saoudrizwan.claude-dev", ".cline" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("Roo Code", new[] { @"AppData\Roaming\Code\User\globalStorage\rooveterinaryinc.roo-cline" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("Hugging Face Cache", new[] {
                @".cache\huggingface\hub", @".cache\huggingface\datasets",
                @".cache\huggingface\xet", @".cache\huggingface\assets"
            }, new string[0], new string[0]),
            new Rule("Ollama", new[] { @".ollama\models", @".ollama\logs" }, new string[0], new string[0]),
            new Rule("LM Studio", new[] {
                @".lmstudio\models", @".cache\lm-studio\models",
                @".lmstudio\extensions\backends", @".cache\lm-studio\extensions\backends",
                @".lmstudio\conversations", @".lmstudio\server-logs", @".lmstudio\config-presets"
            }, new string[0], new string[0]),
            new Rule("Goose", new[] { @"AppData\Roaming\Block\goose\data", @"AppData\Roaming\Goose", @".local\share\goose" },
                new[] { "sessions" }, new string[0]),
            new Rule("Playwright / Browser MCP", new[] { @"AppData\Local\ms-playwright" }, new string[0], new string[0]),
            new Rule("uv Cache", new[] { @"AppData\Local\uv\cache" }, new string[0], new string[0]),
            new Rule("Aider", new[] { @"AppData\Local\aider", @".aider\caches" }, new string[0], new string[0]),
            new Rule("OpenHands", new[] { ".openhands", ".openhands-state" }, new[] { "sessions" }, new string[0]),
            // OpenCode uses Unix-style XDG paths cross-platform on Windows (~/.local/share/opencode & ~/.cache/opencode).
            new Rule("OpenCode", new[] { @".local\share\opencode", @".cache\opencode" }, new string[0], new string[0]),
            new Rule("llama.cpp", new[] { @"AppData\Local\llama.cpp", @".cache\llama.cpp" }, new string[0], new string[0]),
            new Rule("ComfyUI", new[] {
                @"Documents\ComfyUI\models", @"Documents\ComfyUI\output",
                @"AppData\Local\Comfy-Desktop\ComfyUI-Shared",
                @"AppData\Roaming\ComfyUI\logs", @"AppData\Roaming\ComfyUI\Cache",
                @"AppData\Roaming\ComfyUI\GPUCache", @"AppData\Local\ComfyUI"
            }, new string[0], new string[0]),
            // Strictly exclude Jan data\settings and jan\settings where provider API keys may be stored.
            new Rule("Jan", new[] {
                @"AppData\Roaming\Jan\data\models", @"AppData\Roaming\Jan\data\threads",
                @"AppData\Roaming\Jan\data\logs", @"jan\models", @"jan\threads", @"jan\logs"
            }, new[] { "threads" }, new string[0]),
            new Rule("Kilo Code", new[] { @"AppData\Roaming\Code\User\globalStorage\kilocode.kilo-code" },
                new[] { "tasks", "checkpoints" }, new string[0]),
            new Rule("PyTorch / Whisper Cache", new[] { @".cache\torch", @".cache\whisper" }, new string[0], new string[0]),
            // Strictly exclude ~/.aws/sso/cache/kiro-auth-token.json so AWS SSO credentials are never touched.
            new Rule("Kiro", new[] {
                @"AppData\Roaming\Kiro\User\globalStorage\kiro.kiroagent",
                @"AppData\Roaming\Kiro\User\workspaceStorage",
                @"AppData\Roaming\Kiro\logs",
                @"AppData\Roaming\Kiro\Cache",
                @"AppData\Roaming\Kiro\GPUCache",
                @"AppData\Roaming\Kiro\Code Cache\js",
                ".kiro"
            }, new string[0], new string[0]),
            // Strictly exclude raw .local\share\amp so secrets.json is never touched.
            new Rule("Amp", new[] { @".cache\amp", @".cache\amp-desktop-updater", @".local\share\amp\threads" },
                new string[0], new string[0]),
            // Strictly exclude raw .qwen so .env, oauth_creds.json, and settings.json are never touched.
            new Rule("Qwen Code", new[] {
                @".qwen\projects", @".qwen\sessions", @".qwen\logs", @".qwen\cache", @".qwen\tmp"
            }, new string[0], new string[0]),
            new Rule("Warp", new[] { @"AppData\Local\warp\Warp\data", @"AppData\Local\warp\Warp\logs" },
                new string[0], new string[0]),
            // Strictly exclude raw .claude-mem root so settings.json and .env are never touched.
            new Rule("Claude-Mem", new[] {
                @".claude-mem\chroma", @".claude-mem\vector-db", @".claude-mem\logs"
            }, new string[0], new string[0]),
            new Rule("FastEmbed / Chroma Cache", new[] {
                @".cache\fastembed", @"AppData\Local\fastembed",
                @".cache\chroma", @"AppData\Local\chroma"
            }, new string[0], new string[0]),
            // Strictly exclude raw .openclaw root so openclaw.json and secrets are never touched.
            new Rule("OpenClaw", new[] {
                @".openclaw\agents", @".openclaw\sessions", @".openclaw\logs", @".openclaw\tmp", @".openclaw\cache"
            }, new string[0], new string[0]),
            new Rule("ModelScope Cache", new[] {
                @".cache\modelscope\hub", @".cache\modelscope\datasets"
            }, new string[0], new string[0]),
            // Strictly scope to .docker\models (and MODELS_PATH) so .docker\config.json auth tokens are never touched.
            new Rule("Docker Model Runner", new[] {
                @".docker\models"
            }, new string[0], new string[0]),
            // Strictly scope to models, lancedb, documents, direct-uploads, vector-cache, and logs; never touch anythingllm.db or .env.
            new Rule("AnythingLLM", new[] {
                @"AppData\Roaming\anythingllm-desktop\storage\models",
                @"AppData\Roaming\anythingllm-desktop\storage\lancedb",
                @"AppData\Roaming\anythingllm-desktop\storage\documents",
                @"AppData\Roaming\anythingllm-desktop\storage\direct-uploads",
                @"AppData\Roaming\anythingllm-desktop\storage\vector-cache",
                @"AppData\Roaming\anythingllm-desktop\storage\logs"
            }, new string[0], new string[0]),
            // Strictly scope to Data\Files, rebuildable Chromium/WebGPU caches, logs, and .cherrystudio runtimes; never touch Local Storage or config.json.
            new Rule("Cherry Studio", new[] {
                @"AppData\Roaming\CherryStudio\Data\Files",
                @"AppData\Roaming\CherryStudio\Cache",
                @"AppData\Roaming\CherryStudio\Code Cache\js",
                @"AppData\Roaming\CherryStudio\GPUCache",
                @"AppData\Roaming\CherryStudio\DawnGraphiteCache",
                @"AppData\Roaming\CherryStudio\DawnWebGPUCache",
                @"AppData\Roaming\CherryStudio\Crashpad",
                @"AppData\Roaming\CherryStudio\blob_storage",
                @"AppData\Roaming\CherryStudio\logs",
                ".cherrystudio"
            }, new string[0], new string[0]),
            new Rule("GPT4All", new[] {
                @"AppData\Local\nomic.ai\GPT4All",
                @".cache\gpt4all"
            }, new string[0], new string[0]),
            // Scope to Pinokio AI home directories and rebuildable Electron caches; exclude Local Storage, IndexedDB, and config.json.
            new Rule("Pinokio", new[] {
                @"pinokio\drive",
                @"pinokio\api",
                @"pinokio\bin",
                @"pinokio\cache",
                @"pinokio\logs",
                @"AppData\Roaming\Pinokio\Cache",
                @"AppData\Roaming\Pinokio\Code Cache\js",
                @"AppData\Roaming\Pinokio\GPUCache",
                @"AppData\Roaming\Pinokio\DawnGraphiteCache",
                @"AppData\Roaming\Pinokio\DawnWebGPUCache"
            }, new string[0], new string[0]),
            // Local KaggleHub model and dataset cache (never touches .kaggle\kaggle.json API credentials).
            new Rule("KaggleHub Cache", new[] {
                @".cache\kagglehub"
            }, new string[0], new string[0]),
            // Local vLLM compiled kernel, torch.compile, and Triton cache ($VLLM_CACHE_ROOT supported).
            new Rule("vLLM Cache", new[] {
                @".cache\vllm"
            }, new string[0], new string[0]),
            // Scope to Msty Studio / legacy Msty rebuildable Electron caches and logs; exclude Local Storage, IndexedDB, and API keys.
            new Rule("Msty Studio", new[] {
                @"AppData\Roaming\MstyStudio\Cache",
                @"AppData\Roaming\MstyStudio\Code Cache\js",
                @"AppData\Roaming\MstyStudio\GPUCache",
                @"AppData\Roaming\MstyStudio\DawnGraphiteCache",
                @"AppData\Roaming\MstyStudio\DawnWebGPUCache",
                @"AppData\Roaming\MstyStudio\blob_storage",
                @"AppData\Roaming\MstyStudio\logs",
                @"AppData\Roaming\Msty\Cache",
                @"AppData\Roaming\Msty\Code Cache\js",
                @"AppData\Roaming\Msty\GPUCache"
            }, new string[0], new string[0]),
            // Compiled GPU kernel cache for PyTorch/vLLM/SGLang ($TRITON_CACHE_DIR supported).
            new Rule("Triton Cache", new[] {
                @".triton\cache",
                @"AppData\Local\triton\cache"
            }, new string[0], new string[0]),
            // Scope to InvokeAI models and cache subdirectories ($INVOKEAI_ROOT); never touch outputs, databases, or invokeai.yaml.
            new Rule("InvokeAI", new[] {
                @"invokeai\models",
                @"invokeai\cache"
            }, new string[0], new string[0]),
            // Pixi / Rattler conda & PyPI package cache ($PIXI_CACHE_DIR / $RATTLER_CACHE_DIR supported); excludes .pixi\config.toml.
            new Rule("Pixi / Rattler Cache", new[] {
                @"AppData\Local\rattler"
            }, new string[0], new string[0]),
            // Scope to Keras models and datasets ($KERAS_HOME); never touch .keras\keras.json.
            new Rule("Keras Cache", new[] {
                @".keras\models",
                @".keras\datasets"
            }, new string[0], new string[0]),
            // Conda / Miniconda / Miniforge / Anaconda / Micromamba package cache ($CONDA_PKGS_DIRS supported); excludes .condarc.
            new Rule("Conda / Mamba Cache", new[] {
                @".conda\pkgs",
                @"miniconda3\pkgs",
                @"miniforge3\pkgs",
                @"anaconda3\pkgs",
                @"micromamba\pkgs"
            }, new string[0], new string[0]),
            // PaddleOCR / PaddleX model & temp cache ($PADDLE_PDX_CACHE_HOME supported).
            new Rule("PaddleOCR / PaddleX", new[] {
                @".paddlex\official_models",
                @".paddlex\temp",
                @".paddleocr"
            }, new string[0], new string[0]),
            // Local EasyOCR and InsightFace model weight caches.
            new Rule("EasyOCR / InsightFace", new[] {
                @".EasyOCR\model",
                @".insightface\models"
            }, new string[0], new string[0]),
            // Python pip wheel & HTTP download cache ($PIP_CACHE_DIR supported); excludes pip.ini and .netrc.
            new Rule("pip Wheel Cache", new[] {
                @"AppData\Local\pip\Cache"
            }, new string[0], new string[0]),
            // NLTK corpora and pretrained NLP models ($NLTK_DATA supported).
            new Rule("NLTK Data", new[] {
                @"nltk_data",
                @"AppData\Roaming\nltk_data"
            }, new string[0], new string[0]),
            // PyTorch Inductor, TensorFlow Hub, and Tiktoken local caches.
            new Rule("TorchInductor / TFHub / Tiktoken", new[] {
                @".cache\tfhub_modules",
                @".cache\tiktoken"
            }, new string[0], new string[0]),
            // Weights & Biases artifact and staging caches ($WANDB_CACHE_DIR / $WANDB_DATA_DIR); excludes .netrc and settings.
            new Rule("Weights & Biases Cache", new[] {
                @".cache\wandb",
                @".cache\wandb-data"
            }, new string[0], new string[0]),
            // FlashInfer GPU kernel cache ($FLASHINFER_WORKSPACE_BASE) and JAX persistent XLA compilation cache ($JAX_COMPILATION_CACHE_DIR).
            new Rule("FlashInfer / JAX Cache", new[] {
                @".cache\flashinfer",
                @".cache\jax_cache"
            }, new string[0], new string[0]),
            // Stanford Stanza NLP models ($STANZA_RESOURCES_DIR) and Gensim corpora/embeddings ($GENSIM_DATA_DIR).
            new Rule("Stanza / Gensim Models", new[] {
                "stanza_resources",
                "gensim-data"
            }, new string[0], new string[0]),
            // Poetry Python dependency & wheel cache ($POETRY_CACHE_DIR); excludes AppData\Roaming\pypoetry auth.toml & config.toml.
            new Rule("Poetry Cache", new[] {
                @"AppData\Local\pypoetry\Cache"
            }, new string[0], new string[0]),
            // Coqui TTS ($TTS_HOME\tts, $XDG_DATA_HOME\tts) and Suno Bark ($XDG_CACHE_HOME\suno\bark_v0) local speech models.
            new Rule("Coqui TTS / Bark", new[] {
                @"AppData\Local\tts",
                @".local\share\tts",
                @".cache\suno\bark_v0"
            }, new string[0], new string[0]),
            // BentoML local model store & built bentos ($BENTOML_HOME\{models,bentos}); excludes .yatai.yaml & configuration.yaml.
            new Rule("BentoML Store", new[] {
                @"bentoml\models",
                @"bentoml\bentos"
            }, new string[0], new string[0]),
            // Tabby (TabbyML) local models & Tantivy code index ($TABBY_ROOT\{models,index}, $TABBY_MODEL_CACHE_ROOT); excludes config.toml, ee\db.sqlite & events.
            new Rule("Tabby (TabbyML)", new[] {
                @".tabby\models",
                @".tabby\index"
            }, new string[0], new string[0]),
            // CuPy compiled GPU kernel cache ($CUPY_CACHE_DIR) & Numba LLVM/JIT cache ($NUMBA_CACHE_DIR, $XDG_CACHE_HOME\numba).
            new Rule("CuPy / Numba JIT Cache", new[] {
                @".cupy\kernel_cache",
                @".cache\numba"
            }, new string[0], new string[0]),
            // Flair NLP ($FLAIR_CACHE_ROOT) & AllenNLP ($ALLENNLP_CACHE_ROOT) local model/dataset caches.
            new Rule("Flair / AllenNLP Models", new[] {
                ".flair",
                ".allennlp"
            }, new string[0], new string[0]),
            // Docling local document-AI models ($DOCLING_ARTIFACTS_PATH, $XDG_CACHE_HOME\docling\models).
            new Rule("Docling Models", new[] {
                @".cache\docling\models"
            }, new string[0], new string[0]),
            // Rembg ($REMBG_HOME, $XDG_DATA_HOME\rembg, $U2NET_HOME) & DeepFace ($DEEPFACE_HOME\.deepface\weights) local vision models.
            new Rule("Rembg / DeepFace Models", new[] {
                ".rembg",
                ".u2net",
                @".deepface\weights"
            }, new string[0], new string[0]),
            // NVIDIA CUDA JIT ComputeCache ($CUDA_CACHE_PATH) & PyTorch C++ extensions cache ($TORCH_EXTENSIONS_DIR).
            new Rule("CUDA / PyTorch Extensions Cache", new[] {
                @"AppData\Roaming\NVIDIA\ComputeCache",
                @".nv\ComputeCache",
                @".cache\torch_extensions"
            }, new string[0], new string[0]),
            // SGLang unified JIT / DeepGEMM cache ($SGLANG_DG_CACHE_DIR, $XDG_CACHE_HOME\sglang).
            new Rule("SGLang Cache", new[] {
                @".cache\sglang"
            }, new string[0], new string[0]),
            // Stanford DSPy local diskcache ($DSPY_CACHEDIR; metadata-only, zero content reads).
            new Rule("DSPy Cache", new[] {
                ".dspy_cache"
            }, new string[0], new string[0]),
            // Detectron2 / fvcore / iopath model weight caches ($FVCORE_CACHE).
            new Rule("Detectron2 / fvcore Cache", new[] {
                @".torch\iopath_cache",
                @".torch\fvcore_cache"
            }, new string[0], new string[0]),
            // LlamaIndex local embedding & model cache ($LLAMA_INDEX_CACHE_DIR, $XDG_CACHE_HOME\llama_index).
            new Rule("LlamaIndex Cache", new[] {
                @".cache\llama_index",
                @"AppData\Local\llama_index"
            }, new string[0], new string[0]),
            // Crawl4AI local crawler cache & models ($CRAWL4_AI_BASE_DIRECTORY scoped to .crawl4ai\cache and .crawl4ai\models).
            new Rule("Crawl4AI Cache", new[] {
                @".crawl4ai\cache",
                @".crawl4ai\models"
            }, new string[0], new string[0]),
            // scikit-learn local dataset cache ($SCIKIT_LEARN_DATA).
            new Rule("scikit-learn Data", new[] {
                "scikit_learn_data"
            }, new string[0], new string[0]),
            // Voxel51 FiftyOne Model & Dataset Zoo ($FIFTYONE_MODEL_ZOO_DIR, $FIFTYONE_DATASET_ZOO_DIR; excludes .fiftyone\config.json).
            new Rule("FiftyOne Zoo", new[] {
                @"fiftyone\__models__"
            }, new string[0], new string[0]),
            // Argos Translate offline NMT packages & downloads ($ARGOS_PACKAGES_DIR, XDG_DATA_HOME, XDG_CACHE_HOME; excludes .config\argos-translate).
            new Rule("Argos Translate", new[] {
                @".local\share\argos-translate\packages",
                @".local\cache\argos-translate\downloads"
            }, new string[0], new string[0]),
            // fastai local archives, datasets & pretrained models ($FASTAI_HOME scoped to archive, data, models; excludes config.yml).
            new Rule("fastai Data & Models", new[] {
                @".fastai\archive",
                @".fastai\data",
                @".fastai\models"
            }, new string[0], new string[0]),
            // TensorFlow Datasets local cache ($TFDS_DATA_DIR).
            new Rule("TensorFlow Datasets", new[] {
                "tensorflow_datasets"
            }, new string[0], new string[0]),
            // ONNX Model Hub ($ONNX_HOME\hub) & PyTorch Geometric ($PYG_HOME) caches.
            new Rule("ONNX Hub / PyG", new[] {
                @".cache\onnx\hub",
                @".cache\pyg"
            }, new string[0], new string[0]),
            // ClearML local downloaded artifact/dataset cache ($CLEARML_CACHE_DIR; excludes clearml.conf).
            new Rule("ClearML Cache", new[] {
                @".clearml\cache"
            }, new string[0], new string[0]),
            new Rule("CrewAI Storage", new[] {
                @"AppData\Local\CrewAI"
            }, new string[0], new string[0]),
            new Rule("Gradio Temp Cache", new[] {
                @".cache\gradio",
                @"AppData\Local\gradio"
            }, new string[0], new string[0]),
            new Rule("Stability Matrix", new[] {
                @"AppData\Roaming\StabilityMatrix\Models",
                @"AppData\Roaming\StabilityMatrix\Packages",
                @"AppData\Roaming\StabilityMatrix\Logs"
            }, new string[0], new string[0]),
            new Rule("n8n Local", new[] {
                @".n8n\binaryData",
                @".n8n\storage",
                @".n8n\cache",
                @".n8n\nodes"
            }, new string[0], new string[0]),
            new Rule("Langflow", new[] {
                @"AppData\Local\langflow\langflow\Cache",
                @"AppData\Local\com.LangflowDesktop\cache",
                @"AppData\Local\com.LangflowDesktop\logs",
                @".langflow\knowledge_bases"
            }, new string[0], new string[0]),
            // Flowise local storage, uploads, and logs ($BLOB_STORAGE_PATH, $LOG_PATH); excludes encryption.key, secret keys, and database.sqlite.
            new Rule("Flowise", new[] {
                @".flowise\storage",
                @".flowise\uploads",
                @".flowise\logs"
            }, new string[0], new string[0]),
            // Letta / MemGPT local logs, tool_execution_dir, mod-cache, chroma, and bin ($LETTA_DIR); excludes credentials, pg_uri, settings.json, and sqlite.db.
            new Rule("Letta", new[] {
                @".letta\logs",
                @".letta\tool_execution_dir",
                @".letta\mod-cache",
                @".letta\chroma",
                @".letta\bin"
            }, new string[0], new string[0]),
            // Open WebUI local cache, uploads, and vector_db ($DATA_DIR); excludes webui.db, .webui_secret_key, config.json, and l.data.
            new Rule("Open WebUI", new[] {
                @".open-webui\cache",
                @".open-webui\uploads",
                @".open-webui\vector_db"
            }, new string[0], new string[0]),
            // Microsoft Foundry Local model cache (.foundry\cache\models); excludes CLI config/tokens outside cache\models.
            new Rule("Foundry Local", new[] {
                @".foundry\cache\models"
            }, new string[0], new string[0]),
            // RamaLama container/OCI local model store ($RAMALAMA_STORE, $XDG_DATA_HOME\ramalama); excludes .config\ramalama\ramalama.conf.
            new Rule("RamaLama", new[] {
                @".local\share\ramalama",
                @"AppData\Local\ramalama"
            }, new string[0], new string[0]),
            // Krita AI Diffusion bundled ComfyUI server weights & logs; excludes settings.json, styles, and pykrita\ai_diffusion.
            new Rule("Krita AI Diffusion", new[] {
                @"AppData\Roaming\krita\ai_diffusion\server",
                @"AppData\Roaming\krita\ai_diffusion\logs"
            }, new string[0], new string[0]),
            // Podman AI Lab local model weights; excludes user-catalog.json and extension settings.
            new Rule("Podman AI Lab", new[] {
                @".local\share\containers\podman-desktop\extensions-storage\redhat.ai-lab\models"
            }, new string[0], new string[0]),
            // GitHub Copilot CLI sessions, logs, plugin-data, and cache; strictly excludes providers.json, config.json, mcp-oauth-config, mcp-secrets, settings.json, and session-store.db.
            new Rule("GitHub Copilot CLI", new[] {
                @".copilot\session-state",
                @".copilot\command-history-state",
                @".copilot\logs",
                @".copilot\plugin-data",
                @"AppData\Local\copilot"
            }, new string[0], new string[0]),
            // Mistral Vibe CLI logs; strictly excludes .env, config.toml, config.d, hooks.toml, and trusted_folders.toml.
            new Rule("Mistral Vibe", new[] {
                @".vibe\logs"
            }, new string[0], new string[0]),
            // Factory Droid CLI sessions, logs, and cache; strictly excludes settings.json, settings.local.json, mcp.json, and hooks.json.
            new Rule("Factory Droid", new[] {
                @".factory\sessions",
                @".factory\logs",
                @".factory\cache"
            }, new string[0], new string[0]),
            // LocalAI models, backends, and download staging; strictly excludes configuration (API keys), data (chats/DB), and localai.env.
            new Rule("LocalAI", new[] {
                @"AppData\Local\LocalAI\models",
                @"AppData\Local\LocalAI\backends",
                @"AppData\Local\LocalAI\downloading"
            }, new string[0], new string[0]),
            // Charmbracelet Crush machine-owned data; strictly excludes .config\crush (crushrc secrets, crush.json).
            new Rule("Crush", new[] {
                @"AppData\Local\crush"
            }, new string[0], new string[0]),
            // Augment Code Auggie CLI sessions, cache, and logs; strictly excludes .augment\session.json (accessToken), settings.json, and commands.
            new Rule("Auggie CLI", new[] {
                @".augment\sessions",
                @".augment\cache",
                @".augment\logs"
            }, new string[0], new string[0]),
            // JetBrains Junie CLI sessions, logs, and cache; strictly excludes allowlist.json, sandbox.json, and auth credentials.
            new Rule("JetBrains Junie", new[] {
                @".junie\sessions",
                @".junie\logs",
                @".junie\cache"
            }, new string[0], new string[0]),
            // Pi Coding Agent sessions; strictly excludes .pi\agent\auth.json (OAuth credentials), settings.json, models.json, and keybindings.json.
            new Rule("Pi Coding Agent", new[] {
                @".pi\agent\sessions"
            }, new string[0], new string[0]),
            // Chatbox Desktop rebuildable Electron/WebGPU caches only; strictly excludes config.json (API keys & chats), Local Storage, IndexedDB, and Preferences.
            new Rule("Chatbox", new[] {
                @"AppData\Roaming\xyz.chatboxapp.app\Cache",
                @"AppData\Roaming\xyz.chatboxapp.app\Code Cache",
                @"AppData\Roaming\xyz.chatboxapp.app\GPUCache",
                @"AppData\Roaming\xyz.chatboxapp.app\DawnGraphiteCache",
                @"AppData\Roaming\xyz.chatboxapp.app\DawnWebGPUCache",
                @"AppData\Roaming\Chatbox\Cache",
                @"AppData\Roaming\Chatbox\Code Cache",
                @"AppData\Roaming\Chatbox\GPUCache",
                @"AppData\Roaming\Chatbox\DawnGraphiteCache",
                @"AppData\Roaming\Chatbox\DawnWebGPUCache"
            }, new string[0], new string[0]),
            // Hermes Agent sessions, logs, and cache; strictly excludes .env, config.yaml, SOUL.md, state.db, memories, skills, and plugins.
            new Rule("Hermes Agent", new[] {
                @".hermes\sessions",
                @".hermes\logs",
                @".hermes\cache"
            }, new string[0], new string[0]),
            // Promptfoo rebuildable LLM eval cache only; strictly excludes promptfoo.db, promptfoo.yaml, and .env.
            new Rule("Promptfoo", new[] {
                @".promptfoo\cache"
            }, new string[0], new string[0]),
            // Rovo Dev CLI sessions, logs, and cache; strictly excludes config.yml, mcp.json, mcp_config.json, and Atlassian auth tokens.
            new Rule("Rovo Dev CLI", new[] {
                @".rovodev\sessions",
                @".rovodev\logs",
                @".rovodev\cache"
            }, new string[0], new string[0]),
            // Moonshot AI Kimi Code CLI sessions, logs, and cache; strictly excludes config.toml, tui.toml, mcp.json, skills, and credentials.
            new Rule("Kimi Code CLI", new[] {
                @".kimi-code\sessions",
                @".kimi-code\logs",
                @".kimi-code\cache",
                @".kimi\sessions",
                @".kimi\logs",
                @".kimi\cache"
            }, new string[0], new string[0]),
            // Open Interpreter sessions, archived_sessions, logs, and cache; strictly excludes config, auth.json, .env, skills, plugins, and logs_2.sqlite.
            new Rule("Open Interpreter", new[] {
                @".openinterpreter\sessions",
                @".openinterpreter\archived_sessions",
                @".openinterpreter\logs",
                @".openinterpreter\cache"
            }, new string[0], new string[0]),
            // Grok CLI sessions, logs, and cache; strictly excludes user-settings.json (apiKey, Telegram botToken, hooks), workspace-trust.json, settings.json, and generated-media.
            new Rule("Grok CLI", new[] {
                @".grok\sessions",
                @".grok\logs",
                @".grok\cache"
            }, new string[0], new string[0]),
            // UK AISI Inspect AI model generation cache; strictly excludes .env and inspect.yaml.
            new Rule("Inspect AI", new[] {
                @"AppData\Local\inspect_ai\Cache",
                @".cache\inspect_ai"
            }, new string[0], new string[0]),
            // CodeBuddy CLI & Agent projects, sessions, logs, and cache; strictly excludes .env, env.sh, credentials, memory, settings.json, and SQLite DBs.
            new Rule("CodeBuddy", new[] {
                @".codebuddy\projects",
                @".codebuddy\sessions",
                @".codebuddy\logs",
                @".codebuddy\cache"
            }, new string[0], new string[0]),
            // Arize Phoenix local trace/log/cache artifacts; strictly excludes phoenix.db and .env.
            new Rule("Arize Phoenix", new[] {
                @".phoenix\traces",
                @".phoenix\logs",
                @".phoenix\cache",
                @".phoenix\exports"
            }, new string[0], new string[0]),
            // Fabric (danielmiessler/fabric) sessions, logs, and cache; strictly excludes .env (API keys), patterns, and contexts.
            new Rule("Fabric", new[] {
                @".config\fabric\sessions",
                @".config\fabric\logs",
                @".config\fabric\cache"
            }, new string[0], new string[0]),
            // ForgeCode sessions, logs, and cache; strictly excludes .forge\.forge.db, .forge\skills, and .forge\.env.
            new Rule("ForgeCode", new[] {
                @".forge\sessions",
                @".forge\logs",
                @".forge\cache",
                @"forge\logs"
            }, new string[0], new string[0]),
            // PearAI sessions, logs, and rebuildable Electron/WebGPU caches; strictly excludes config.json, config.yaml, User\globalStorage, and IndexedDB.
            new Rule("PearAI", new[] {
                @".pearai\sessions",
                @".pearai\logs",
                @".pearai\cache",
                @"AppData\Roaming\PearAI\Cache",
                @"AppData\Roaming\PearAI\Code Cache",
                @"AppData\Roaming\PearAI\GPUCache",
                @"AppData\Roaming\PearAI\DawnGraphiteCache",
                @"AppData\Roaming\PearAI\DawnWebGPUCache",
                @"AppData\Roaming\PearAI\logs"
            }, new string[0], new string[0]),
            // Void open-source AI code editor rebuildable Electron/WebGPU caches and logs; strictly excludes User\globalStorage, Local Storage, IndexedDB, analytics.json, and safeStorage keys.
            new Rule("Void", new[] {
                @"AppData\Roaming\Void\Cache",
                @"AppData\Roaming\Void\Code Cache",
                @"AppData\Roaming\Void\GPUCache",
                @"AppData\Roaming\Void\DawnGraphiteCache",
                @"AppData\Roaming\Void\DawnWebGPUCache",
                @"AppData\Roaming\Void\logs"
            }, new string[0], new string[0]),
            // Oh My Pi (omp / omp-web) sessions, logs, and cache; strictly excludes .omp\agent\{agent.db,auth.json,omp-web-auth.json,models.yml,SYSTEM.md} and .omp\omp-web\omp-desktop-signing.key.
            new Rule("Oh My Pi", new[] {
                @".omp\agent\sessions",
                @".omp\agent\logs",
                @".omp\agent\cache"
            }, new string[0], new string[0]),
            // ZCode (Z.ai GLM coding agent CLI & Desktop) logs and rebuildable Electron/WebGPU caches; strictly excludes .zcode\cli\db\db.sqlite, config.json, User\globalStorage, and IndexedDB.
            new Rule("ZCode", new[] {
                @".zcode\cli\log",
                @".zcode\cli\logs",
                @".zcode\cli\cache",
                @"AppData\Roaming\ZCode\Cache",
                @"AppData\Roaming\ZCode\Code Cache",
                @"AppData\Roaming\ZCode\GPUCache",
                @"AppData\Roaming\ZCode\DawnGraphiteCache",
                @"AppData\Roaming\ZCode\DawnWebGPUCache",
                @"AppData\Roaming\ZCode\logs"
            }, new string[0], new string[0]),
            // Amazon Q Developer CLI logs and caches; strictly excludes AppData\Local\amazon-q\data.sqlite3 (auth_kv & conversations), mcp.json, and .aws\sso\cache.
            new Rule("Amazon Q", new[] {
                @"AppData\Local\amazon-q\logs",
                @"AppData\Local\amazon-q\cache",
                @".aws\amazonq\cache",
                @".aws\amazonq\logs"
            }, new string[0], new string[0]),
            // Qoder AI IDE logs and rebuildable Electron/WebGPU caches; strictly excludes User\globalStorage, Local Storage, IndexedDB, and auth credentials.
            new Rule("Qoder", new[] {
                @".qoder\logs",
                @".qoder\cache",
                @"AppData\Roaming\Qoder\Cache",
                @"AppData\Roaming\Qoder\Code Cache",
                @"AppData\Roaming\Qoder\GPUCache",
                @"AppData\Roaming\Qoder\DawnGraphiteCache",
                @"AppData\Roaming\Qoder\DawnWebGPUCache",
                @"AppData\Roaming\Qoder\logs"
            }, new string[0], new string[0]),
            // Browser Use (browser-use/browser-use) browser profiles, extensions, and cache; strictly excludes config.json (LLM API keys) and .env.
            new Rule("Browser Use", new[] {
                @".config\browseruse\profiles",
                @".config\browseruse\extensions",
                @".config\browseruse\cache"
            }, new string[0], new string[0]),
            // Codebuff / Freebuff chats, cache, logs, and binary cache; strictly excludes credentials.json and .env.
            new Rule("Codebuff", new[] {
                @".config\manicode\chats",
                @".config\manicode\cache",
                @".config\manicode\logs",
                @".config\manicode\codebuff"
            }, new string[0], new string[0]),
            // Tabnine local models, binaries, servers, and logs; strictly excludes metrics.db and tabnine_config.json.
            new Rule("Tabnine", new[] {
                @"AppData\Roaming\TabNine\models",
                @"AppData\Roaming\TabNine\binaries",
                @"AppData\Roaming\TabNine\logs",
                @"AppData\Roaming\TabNine\servers",
                @"AppData\Roaming\Code\User\globalStorage\tabnine.tabnine-vscode\binaries"
            }, new string[0], new string[0]),
            // Mem0 local cache, logs, and vectors; strictly excludes history.db, config.json, and .env.
            new Rule("Mem0", new[] {
                @".mem0\cache",
                @".mem0\logs",
                @".mem0\vectors"
            }, new string[0], new string[0]),
            // Devin CLI XDG cache and state; strictly excludes .config\devin, .local\share\devin\cli\sessions.db, and airgap config.
            new Rule("Devin CLI", new[] {
                @".cache\devin",
                @".local\state\devin"
            }, new string[0], new string[0]),
            // Sourcegraph Cody extension caches and logs; strictly excludes cody_settings.json and access tokens.
            new Rule("Sourcegraph Cody", new[] {
                @"AppData\Roaming\Code\User\globalStorage\sourcegraph.cody-ai\cache",
                @"AppData\Roaming\Code\User\globalStorage\sourcegraph.cody-ai\logs",
                @"AppData\Local\cody\cache",
                @".cache\cody"
            }, new string[0], new string[0]),
            // Plandex cache, logs, and temp files; strictly excludes accounts.json, auth.json, .credentials.json, and db.
            new Rule("Plandex", new[] {
                @".plandex-home\cache",
                @".plandex-home\logs",
                @".plandex-home\tmp"
            }, new string[0], new string[0]),
            // AIChat sessions and RAG indexes; strictly excludes config.yaml (API keys), roles.yaml, messages.md, .env, and functions.
            new Rule("AIChat", new[] {
                @"AppData\Roaming\aichat\sessions",
                @"AppData\Roaming\aichat\rags",
                @".config\aichat\sessions",
                @".config\aichat\rags"
            }, new string[0], new string[0]),
            // gptme conversation logs and caches; strictly excludes .config\gptme\config.toml (API keys) and .env.
            new Rule("gptme", new[] {
                @"AppData\Local\gptme\gptme\logs",
                @"AppData\Local\gptme\logs",
                @".local\share\gptme\logs",
                @"AppData\Local\gptme\Cache"
            }, new string[0], new string[0]),
            // Simon Willison's LLM CLI templates and local model dirs; strictly excludes keys.json, logs.db, and aliases.json.
            new Rule("LLM CLI", new[] {
                @"AppData\Roaming\io.datasette.llm\templates",
                @"AppData\Roaming\io.datasette.llm\gguf",
                @"AppData\Roaming\io.datasette.llm\llama-cpp",
                @".config\io.datasette.llm\templates"
            }, new string[0], new string[0]),
            // MemPalace local ChromaDB vector store and palace drawers; strictly excludes palace.db and wings.
            new Rule("MemPalace", new[] {
                @".mempalace\chroma",
                @".mempalace\palace"
            }, new string[0], new string[0]),
            // AgentMemory MCP server cache, logs, and vectors; strictly excludes state_store.db, config.json, and .env.
            new Rule("AgentMemory", new[] {
                @"AppData\Roaming\agentmemory\cache",
                @"AppData\Roaming\agentmemory\logs",
                @"AppData\Roaming\agentmemory\vectors",
                @".local\share\agentmemory\cache",
                @".local\share\agentmemory\logs",
                @".local\share\agentmemory\vectors"
            }, new string[0], new string[0]),
            // Shell-GPT chat and request caches; strictly excludes .config\shell_gpt\.sgptrc (API keys) and functions.
            new Rule("Shell-GPT", new[] {
                @".config\shell_gpt\chat_cache",
                @".config\shell_gpt\cache",
                @"AppData\Local\shell_gpt\cache"
            }, new string[0], new string[0]),
            // DeepSeek Harness (dsh) sessions, cache, and logs; strictly excludes profiles (cordis.patch.yml) and auth.json.
            new Rule("DeepSeek Harness", new[] {
                @".dsh\sessions",
                @".dsh\cache",
                @".dsh\logs"
            }, new string[0], new string[0]),
            // ChromaDB local ONNX embedding model cache; strictly excludes chroma.sqlite3 and project vector stores.
            new Rule("ChromaDB Cache", new[] {
                @".cache\chroma\onnx_models",
                @"AppData\Local\chroma\cache"
            }, new string[0], new string[0]),
            // LiteLLM local diskcache; strictly excludes config.yaml (master/provider API keys) and .env.
            new Rule("LiteLLM Cache", new[] {
                @".cache\litellm",
                @".litellm_cache",
                @"AppData\Local\litellm\cache"
            }, new string[0], new string[0]),
            // Composio MCP caches, logs, and plugins; strictly excludes user_data.json (API keys/OAuth) and .env.
            new Rule("Composio", new[] {
                @".composio\cache",
                @".composio\logs",
                @".composio\plugins"
            }, new string[0], new string[0]),
            // DVC ML dataset/model cache; strictly excludes config and config.local cloud credentials.
            new Rule("DVC Cache", new[] {
                @"AppData\Local\iterative\dvc\Cache",
                @".cache\dvc"
            }, new string[0], new string[0]),
            // MLflow local cache and artifact stores; strictly excludes .mlflow\credentials and mlflow.db.
            new Rule("MLflow", new[] {
                @".cache\mlflow",
                @"AppData\Local\mlflow\cache"
            }, new string[0], new string[0]),
            // Label Studio uploaded media and export payloads; strictly excludes label_studio.sqlite3 (accounts/API tokens) and .env.
            new Rule("Label Studio", new[] {
                @"AppData\Local\label-studio\label-studio\media",
                @"AppData\Local\label-studio\label-studio\export",
                @".local\share\label-studio\media",
                @".local\share\label-studio\export"
            }, new string[0], new string[0]),
            // ZenML local artifact stores; strictly excludes config.yaml (store credentials & server URLs) and .env.
            new Rule("ZenML", new[] {
                @"AppData\Local\zenml\local_stores",
                @".config\zenml\local_stores"
            }, new string[0], new string[0]),
            // Weaviate Embedded server binary cache and local vector persistence; strictly excludes config/API keys and .env.
            new Rule("Weaviate Embedded", new[] {
                @".cache\weaviate-embedded",
                @".local\share\weaviate",
                @"AppData\Local\weaviate-embedded"
            }, new string[0], new string[0])
        };

        public static InventoryReport Scan(string profilePath, CancellationToken cancellation)
        {
            return Scan(profilePath, cancellation, null);
        }

        public static InventoryReport Scan(string profilePath, CancellationToken cancellation,
            IDictionary<string, string> environmentOverrides)
        {
            var apps = new List<AppUsage>();
            string profile = Path.GetFullPath(profilePath);
            string drive = Path.GetPathRoot(profile);
            // The default scan is for local Windows profiles. Do not discover shares, devices or arbitrary mounts.
            if (drive == null || drive.Length != 3 || drive[1] != ':' || drive[2] != '\\' ||
                Native.GetDriveType(drive) != Native.FixedDrive)
                return new InventoryReport(false, apps);

            var ancestors = new List<SafeFileHandle>();
            string path = @"\\?\" + drive;
            try
            {
                if (!HoldLocalDirectory(path, ancestors)) return new InventoryReport(false, apps);
                foreach (string segment in profile.Substring(drive.Length).Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    cancellation.ThrowIfCancellationRequested();
                    path = ChildPath(path, segment);
                    if (!HoldLocalDirectory(path, ancestors)) return new InventoryReport(false, apps);
                }

                var seen = new HashSet<FileId>();
                foreach (Rule rule in Rules)
                {
                    cancellation.ThrowIfCancellationRequested();
                    AppUsage app = ScanApp(rule, path, profile, environmentOverrides, seen, cancellation);
                    if (app != null) apps.Add(app);
                }
                return new InventoryReport(true, apps);
            }
            finally
            {
                for (int index = ancestors.Count - 1; index >= 0; index--) ancestors[index].Dispose();
            }
        }

        private static bool HoldLocalDirectory(string path, List<SafeFileHandle> ancestors)
        {
            Native.FileInfo info;
            int error;
            SafeFileHandle handle = Open(path, true, out info, out error);
            if (handle == null) return false;
            ancestors.Add(handle);
            return true;
        }

        private static AppUsage ScanApp(Rule rule, string profile, string profileFullPath,
            IDictionary<string, string> environmentOverrides, HashSet<FileId> seen, CancellationToken cancellation)
        {
            var locations = new List<LocationUsage>();
            var scannedPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string folder in rule.Folders)
            {
                int before = locations.Count;
                ScanKnownRoot(rule, profile, folder, locations, seen, cancellation);
                for (int i = before; i < locations.Count; i++)
                    scannedPaths.Add(locations[i].Path.TrimEnd('\\'));
            }

            foreach (string customRoot in ResolveEnvironmentRoots(rule.Name, profileFullPath, environmentOverrides))
            {
                string normalized = customRoot.TrimEnd('\\');
                if (scannedPaths.Contains(normalized)) continue;
                int before = locations.Count;
                ScanAbsoluteDirectoryRoot(rule, customRoot, profileFullPath, locations, seen, cancellation);
                for (int i = before; i < locations.Count; i++)
                    scannedPaths.Add(locations[i].Path.TrimEnd('\\'));
            }
            return locations.Count == 0 ? null : new AppUsage(rule.Name, locations);
        }

        private static string GetEnvValue(string key, IDictionary<string, string> overrides)
        {
            string value = null;
            if (overrides != null)
            {
                if (!overrides.TryGetValue(key, out value)) return null;
            }
            else
            {
                value = Environment.GetEnvironmentVariable(key);
            }
            return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
        }

        private static List<string> ResolveEnvironmentRoots(string appName, string profileFullPath,
            IDictionary<string, string> overrides)
        {
            var results = new List<string>();
            if (string.Equals(appName, "Ollama", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("OLLAMA_MODELS", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Hugging Face Cache", StringComparison.Ordinal))
            {
                string hfHome = GetEnvValue("HF_HOME", overrides);
                string hub = GetEnvValue("HF_HUB_CACHE", overrides) ?? GetEnvValue("HUGGINGFACE_HUB_CACHE", overrides);
                if (hub != null) AddResolvedEnvPath(results, hub, null, profileFullPath);
                else AddResolvedEnvPath(results, hfHome, "hub", profileFullPath);

                string datasets = GetEnvValue("HF_DATASETS_CACHE", overrides);
                if (datasets != null) AddResolvedEnvPath(results, datasets, null, profileFullPath);
                else AddResolvedEnvPath(results, hfHome, "datasets", profileFullPath);

                string xet = GetEnvValue("HF_XET_CACHE", overrides);
                if (xet != null) AddResolvedEnvPath(results, xet, null, profileFullPath);
                else AddResolvedEnvPath(results, hfHome, "xet", profileFullPath);

                string assets = GetEnvValue("HF_ASSETS_CACHE", overrides);
                if (assets != null) AddResolvedEnvPath(results, assets, null, profileFullPath);
                else AddResolvedEnvPath(results, hfHome, "assets", profileFullPath);
            }
            else if (string.Equals(appName, "llama.cpp", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("LLAMA_CACHE", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "PyTorch / Whisper Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TORCH_HOME", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "whisper", profileFullPath);
            }
            else if (string.Equals(appName, "uv Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("UV_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Playwright / Browser MCP", StringComparison.Ordinal))
            {
                string pw = GetEnvValue("PLAYWRIGHT_BROWSERS_PATH", overrides);
                if (pw != null && !string.Equals(pw, "0", StringComparison.Ordinal))
                    AddResolvedEnvPath(results, pw, null, profileFullPath);
            }
            else if (string.Equals(appName, "OpenCode", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), "opencode", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "opencode", profileFullPath);
            }
            else if (string.Equals(appName, "Codex", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CODEX_HOME", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Claude Code", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CLAUDE_CONFIG_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "claude-cli-nodejs", profileFullPath);
            }
            else if (string.Equals(appName, "Qwen Code", StringComparison.Ordinal))
            {
                string qwenHome = GetEnvValue("QWEN_HOME", overrides);
                if (qwenHome != null)
                {
                    AddResolvedEnvPath(results, qwenHome, "projects", profileFullPath);
                    AddResolvedEnvPath(results, qwenHome, "sessions", profileFullPath);
                    AddResolvedEnvPath(results, qwenHome, "logs", profileFullPath);
                    AddResolvedEnvPath(results, qwenHome, "cache", profileFullPath);
                    AddResolvedEnvPath(results, qwenHome, "tmp", profileFullPath);
                }
            }
            else if (string.Equals(appName, "FastEmbed / Chroma Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FASTEMBED_CACHE_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "OpenClaw", StringComparison.Ordinal))
            {
                string openClawState = GetEnvValue("OPENCLAW_STATE_DIR", overrides);
                if (openClawState != null)
                {
                    AddResolvedEnvPath(results, openClawState, "agents", profileFullPath);
                    AddResolvedEnvPath(results, openClawState, "sessions", profileFullPath);
                    AddResolvedEnvPath(results, openClawState, "logs", profileFullPath);
                    AddResolvedEnvPath(results, openClawState, "tmp", profileFullPath);
                    AddResolvedEnvPath(results, openClawState, "cache", profileFullPath);
                }
            }
            else if (string.Equals(appName, "ModelScope Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("MODELSCOPE_CACHE", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Docker Model Runner", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("MODELS_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "KaggleHub Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("KAGGLEHUB_CACHE", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "vLLM Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("VLLM_CACHE_ROOT", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Triton Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TRITON_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "InvokeAI", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("INVOKEAI_ROOT", overrides), "models", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("INVOKEAI_ROOT", overrides), "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Pixi / Rattler Cache", StringComparison.Ordinal))
            {
                string pixiCache = GetEnvValue("PIXI_CACHE_DIR", overrides);
                if (!string.IsNullOrWhiteSpace(pixiCache))
                {
                    AddResolvedEnvPath(results, pixiCache, null, profileFullPath);
                }
                else
                {
                    AddResolvedEnvPath(results, GetEnvValue("RATTLER_CACHE_DIR", overrides), null, profileFullPath);
                }
            }
            else if (string.Equals(appName, "Keras Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("KERAS_HOME", overrides), "models", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("KERAS_HOME", overrides), "datasets", profileFullPath);
            }
            else if (string.Equals(appName, "Conda / Mamba Cache", StringComparison.Ordinal))
            {
                string condaDirs = GetEnvValue("CONDA_PKGS_DIRS", overrides);
                if (!string.IsNullOrWhiteSpace(condaDirs))
                {
                    foreach (string part in condaDirs.Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        AddResolvedEnvPath(results, part.Trim(), null, profileFullPath);
                    }
                }
            }
            else if (string.Equals(appName, "PaddleOCR / PaddleX", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("PADDLE_PDX_CACHE_HOME", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "pip Wheel Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("PIP_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "NLTK Data", StringComparison.Ordinal))
            {
                string nltkDirs = GetEnvValue("NLTK_DATA", overrides);
                if (!string.IsNullOrWhiteSpace(nltkDirs))
                {
                    foreach (string part in nltkDirs.Split(new[] { ';' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        AddResolvedEnvPath(results, part.Trim(), null, profileFullPath);
                    }
                }
            }
            else if (string.Equals(appName, "TorchInductor / TFHub / Tiktoken", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TFHUB_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("TORCHINDUCTOR_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("TIKTOKEN_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Weights & Biases Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("WANDB_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("WANDB_DATA_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "FlashInfer / JAX Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FLASHINFER_WORKSPACE_BASE", overrides), @".cache\flashinfer", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("JAX_COMPILATION_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Stanza / Gensim Models", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("STANZA_RESOURCES_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("GENSIM_DATA_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Poetry Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("POETRY_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Coqui TTS / Bark", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TTS_HOME", overrides), "tts", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), "tts", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), @"suno\bark_v0", profileFullPath);
            }
            else if (string.Equals(appName, "BentoML Store", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("BENTOML_HOME", overrides), "models", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("BENTOML_HOME", overrides), "bentos", profileFullPath);
            }
            else if (string.Equals(appName, "Tabby (TabbyML)", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TABBY_ROOT", overrides), "models", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("TABBY_ROOT", overrides), "index", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("TABBY_MODEL_CACHE_ROOT", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "CuPy / Numba JIT Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CUPY_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("NUMBA_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "numba", profileFullPath);
            }
            else if (string.Equals(appName, "Flair / AllenNLP Models", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FLAIR_CACHE_ROOT", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("ALLENNLP_CACHE_ROOT", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Docling Models", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("DOCLING_ARTIFACTS_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), @"docling\models", profileFullPath);
            }
            else if (string.Equals(appName, "Rembg / DeepFace Models", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("REMBG_HOME", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), "rembg", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("U2NET_HOME", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("DEEPFACE_HOME", overrides), @".deepface\weights", profileFullPath);
            }
            else if (string.Equals(appName, "CUDA / PyTorch Extensions Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CUDA_CACHE_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("TORCH_EXTENSIONS_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "SGLang Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("SGLANG_DG_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "sglang", profileFullPath);
            }
            else if (string.Equals(appName, "DSPy Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("DSPY_CACHEDIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Detectron2 / fvcore Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FVCORE_CACHE", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "LlamaIndex Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("LLAMA_INDEX_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "llama_index", profileFullPath);
            }
            else if (string.Equals(appName, "Crawl4AI Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CRAWL4_AI_BASE_DIRECTORY", overrides), @".crawl4ai\cache", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("CRAWL4_AI_BASE_DIRECTORY", overrides), @".crawl4ai\models", profileFullPath);
            }
            else if (string.Equals(appName, "scikit-learn Data", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("SCIKIT_LEARN_DATA", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "FiftyOne Zoo", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FIFTYONE_MODEL_ZOO_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("FIFTYONE_DATASET_ZOO_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Argos Translate", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("ARGOS_PACKAGES_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), @"argos-translate\packages", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), @"argos-translate\downloads", profileFullPath);
            }
            else if (string.Equals(appName, "fastai Data & Models", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("FASTAI_HOME", overrides), "archive", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("FASTAI_HOME", overrides), "data", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("FASTAI_HOME", overrides), "models", profileFullPath);
            }
            else if (string.Equals(appName, "TensorFlow Datasets", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("TFDS_DATA_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "ONNX Hub / PyG", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("ONNX_HOME", overrides), "hub", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("PYG_HOME", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "ClearML Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CLEARML_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "CrewAI Storage", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CREWAI_STORAGE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Gradio Temp Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("GRADIO_TEMP_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "n8n Local", StringComparison.Ordinal))
            {
                string n8nFolder = GetEnvValue("N8N_USER_FOLDER", overrides);
                AddResolvedEnvPath(results, n8nFolder, @".n8n\binaryData", profileFullPath);
                AddResolvedEnvPath(results, n8nFolder, @".n8n\storage", profileFullPath);
                AddResolvedEnvPath(results, n8nFolder, @".n8n\cache", profileFullPath);
                AddResolvedEnvPath(results, n8nFolder, @".n8n\nodes", profileFullPath);
            }
            else if (string.Equals(appName, "Langflow", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("LANGFLOW_CONFIG_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("LANGFLOW_KNOWLEDGE_BASES_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Flowise", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("BLOB_STORAGE_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("LOG_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Letta", StringComparison.Ordinal))
            {
                string lettaDir = GetEnvValue("LETTA_DIR", overrides);
                AddResolvedEnvPath(results, lettaDir, "logs", profileFullPath);
                AddResolvedEnvPath(results, lettaDir, "tool_execution_dir", profileFullPath);
                AddResolvedEnvPath(results, lettaDir, "mod-cache", profileFullPath);
                AddResolvedEnvPath(results, lettaDir, "chroma", profileFullPath);
                AddResolvedEnvPath(results, lettaDir, "bin", profileFullPath);
            }
            else if (string.Equals(appName, "Open WebUI", StringComparison.Ordinal))
            {
                string dataDir = GetEnvValue("DATA_DIR", overrides);
                AddResolvedEnvPath(results, dataDir, "cache", profileFullPath);
                AddResolvedEnvPath(results, dataDir, "uploads", profileFullPath);
                AddResolvedEnvPath(results, dataDir, "vector_db", profileFullPath);
            }
            else if (string.Equals(appName, "RamaLama", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("RAMALAMA_STORE", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), "ramalama", profileFullPath);
            }
            else if (string.Equals(appName, "GitHub Copilot CLI", StringComparison.Ordinal))
            {
                string copilotHome = GetEnvValue("COPILOT_HOME", overrides);
                AddResolvedEnvPath(results, copilotHome, "session-state", profileFullPath);
                AddResolvedEnvPath(results, copilotHome, "command-history-state", profileFullPath);
                AddResolvedEnvPath(results, copilotHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, copilotHome, "plugin-data", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("COPILOT_CACHE_HOME", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "copilot", profileFullPath);
            }
            else if (string.Equals(appName, "Mistral Vibe", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("VIBE_HOME", overrides), "logs", profileFullPath);
            }
            else if (string.Equals(appName, "LocalAI", StringComparison.Ordinal))
            {
                string localaiBase = GetEnvValue("LOCALAI_BASE_PATH", overrides);
                AddResolvedEnvPath(results, localaiBase, "models", profileFullPath);
                AddResolvedEnvPath(results, localaiBase, "backends", profileFullPath);
                AddResolvedEnvPath(results, localaiBase, "downloading", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("LOCALAI_MODELS_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("LOCALAI_BACKENDS_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("LOCALAI_DOWNLOAD_STAGING_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Crush", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CRUSH_GLOBAL_DATA", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_DATA_HOME", overrides), "crush", profileFullPath);
            }
            else if (string.Equals(appName, "JetBrains Junie", StringComparison.Ordinal))
            {
                string junieHome = GetEnvValue("JUNIE_HOME", overrides);
                AddResolvedEnvPath(results, junieHome, "sessions", profileFullPath);
                AddResolvedEnvPath(results, junieHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, junieHome, "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Pi Coding Agent", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("PI_CODING_AGENT_DIR", overrides), "sessions", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("PI_CODING_AGENT_SESSION_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "Hermes Agent", StringComparison.Ordinal))
            {
                string hermesHome = GetEnvValue("HERMES_HOME", overrides);
                AddResolvedEnvPath(results, hermesHome, "sessions", profileFullPath);
                AddResolvedEnvPath(results, hermesHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, hermesHome, "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Promptfoo", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("PROMPTFOO_CACHE_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("PROMPTFOO_CONFIG_DIR", overrides), "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Kimi Code CLI", StringComparison.Ordinal))
            {
                string kimiShare = GetEnvValue("KIMI_SHARE_DIR", overrides);
                AddResolvedEnvPath(results, kimiShare, "sessions", profileFullPath);
                AddResolvedEnvPath(results, kimiShare, "logs", profileFullPath);
                AddResolvedEnvPath(results, kimiShare, "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Open Interpreter", StringComparison.Ordinal))
            {
                string interpreterHome = GetEnvValue("INTERPRETER_HOME", overrides);
                AddResolvedEnvPath(results, interpreterHome, "sessions", profileFullPath);
                AddResolvedEnvPath(results, interpreterHome, "archived_sessions", profileFullPath);
                AddResolvedEnvPath(results, interpreterHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, interpreterHome, "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Inspect AI", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("INSPECT_CACHE_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("INSPECT_LOG_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("XDG_CACHE_HOME", overrides), "inspect_ai", profileFullPath);
            }
            else if (string.Equals(appName, "CodeBuddy", StringComparison.Ordinal))
            {
                string codeBuddyHome = GetEnvValue("CODEBUDDY_HOME", overrides);
                AddResolvedEnvPath(results, codeBuddyHome, "projects", profileFullPath);
                AddResolvedEnvPath(results, codeBuddyHome, "sessions", profileFullPath);
                AddResolvedEnvPath(results, codeBuddyHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, codeBuddyHome, "cache", profileFullPath);
            }
            else if (string.Equals(appName, "Arize Phoenix", StringComparison.Ordinal))
            {
                string phoenixDir = GetEnvValue("PHOENIX_WORKING_DIR", overrides);
                AddResolvedEnvPath(results, phoenixDir, "traces", profileFullPath);
                AddResolvedEnvPath(results, phoenixDir, "logs", profileFullPath);
                AddResolvedEnvPath(results, phoenixDir, "cache", profileFullPath);
                AddResolvedEnvPath(results, phoenixDir, "exports", profileFullPath);
            }
            else if (string.Equals(appName, "Fabric", StringComparison.Ordinal))
            {
                string xdgConfig = GetEnvValue("XDG_CONFIG_HOME", overrides);
                AddResolvedEnvPath(results, xdgConfig, @"fabric\sessions", profileFullPath);
                AddResolvedEnvPath(results, xdgConfig, @"fabric\logs", profileFullPath);
                AddResolvedEnvPath(results, xdgConfig, @"fabric\cache", profileFullPath);
            }
            else if (string.Equals(appName, "Browser Use", StringComparison.Ordinal))
            {
                string buConfig = GetEnvValue("BROWSER_USE_CONFIG_DIR", overrides);
                AddResolvedEnvPath(results, buConfig, "profiles", profileFullPath);
                AddResolvedEnvPath(results, buConfig, "extensions", profileFullPath);
                AddResolvedEnvPath(results, buConfig, "cache", profileFullPath);
                string buProfiles = GetEnvValue("BROWSER_USE_PROFILES_DIR", overrides);
                AddResolvedEnvPath(results, buProfiles, null, profileFullPath);
                string xdgConfig = GetEnvValue("XDG_CONFIG_HOME", overrides);
                AddResolvedEnvPath(results, xdgConfig, @"browseruse\profiles", profileFullPath);
                AddResolvedEnvPath(results, xdgConfig, @"browseruse\extensions", profileFullPath);
                AddResolvedEnvPath(results, xdgConfig, @"browseruse\cache", profileFullPath);
            }
            else if (string.Equals(appName, "Codebuff", StringComparison.Ordinal))
            {
                string cbData = GetEnvValue("CODEBUFF_DATA_DIR", overrides);
                AddResolvedEnvPath(results, cbData, "chats", profileFullPath);
                AddResolvedEnvPath(results, cbData, "cache", profileFullPath);
                AddResolvedEnvPath(results, cbData, "logs", profileFullPath);
                AddResolvedEnvPath(results, cbData, "codebuff", profileFullPath);
            }
            else if (string.Equals(appName, "Mem0", StringComparison.Ordinal))
            {
                string mem0Dir = GetEnvValue("MEM0_DIR", overrides);
                AddResolvedEnvPath(results, mem0Dir, "cache", profileFullPath);
                AddResolvedEnvPath(results, mem0Dir, "logs", profileFullPath);
                AddResolvedEnvPath(results, mem0Dir, "vectors", profileFullPath);
            }
            else if (string.Equals(appName, "Devin CLI", StringComparison.Ordinal))
            {
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, "devin", profileFullPath);
                string xdgState = GetEnvValue("XDG_STATE_HOME", overrides);
                AddResolvedEnvPath(results, xdgState, "devin", profileFullPath);
            }
            else if (string.Equals(appName, "Plandex", StringComparison.Ordinal))
            {
                string plandexHome = GetEnvValue("PLANDEX_HOME", overrides);
                AddResolvedEnvPath(results, plandexHome, "cache", profileFullPath);
                AddResolvedEnvPath(results, plandexHome, "logs", profileFullPath);
                AddResolvedEnvPath(results, plandexHome, "tmp", profileFullPath);
            }
            else if (string.Equals(appName, "AIChat", StringComparison.Ordinal))
            {
                string aichatConfig = GetEnvValue("AICHAT_CONFIG_DIR", overrides);
                AddResolvedEnvPath(results, aichatConfig, "sessions", profileFullPath);
                AddResolvedEnvPath(results, aichatConfig, "rags", profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("AICHAT_SESSIONS_DIR", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("AICHAT_RAGS_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "gptme", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("GPTME_LOGS_HOME", overrides), null, profileFullPath);
                string xdgData = GetEnvValue("XDG_DATA_HOME", overrides);
                AddResolvedEnvPath(results, xdgData, @"gptme\logs", profileFullPath);
            }
            else if (string.Equals(appName, "LLM CLI", StringComparison.Ordinal))
            {
                string llmUserPath = GetEnvValue("LLM_USER_PATH", overrides);
                AddResolvedEnvPath(results, llmUserPath, "templates", profileFullPath);
                AddResolvedEnvPath(results, llmUserPath, "gguf", profileFullPath);
                AddResolvedEnvPath(results, llmUserPath, "llama-cpp", profileFullPath);
            }
            else if (string.Equals(appName, "MemPalace", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("MEMPALACE_PALACE_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "AgentMemory", StringComparison.Ordinal))
            {
                string xdgData = GetEnvValue("XDG_DATA_HOME", overrides);
                AddResolvedEnvPath(results, xdgData, @"agentmemory\cache", profileFullPath);
                AddResolvedEnvPath(results, xdgData, @"agentmemory\logs", profileFullPath);
                AddResolvedEnvPath(results, xdgData, @"agentmemory\vectors", profileFullPath);
            }
            else if (string.Equals(appName, "Shell-GPT", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("CHAT_CACHE_PATH", overrides), null, profileFullPath);
                AddResolvedEnvPath(results, GetEnvValue("CACHE_PATH", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "DeepSeek Harness", StringComparison.Ordinal))
            {
                string dshHome = GetEnvValue("DSH_HOME", overrides);
                AddResolvedEnvPath(results, dshHome, "sessions", profileFullPath);
                AddResolvedEnvPath(results, dshHome, "cache", profileFullPath);
                AddResolvedEnvPath(results, dshHome, "logs", profileFullPath);
            }
            else if (string.Equals(appName, "ChromaDB Cache", StringComparison.Ordinal))
            {
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, @"chroma\onnx_models", profileFullPath);
            }
            else if (string.Equals(appName, "LiteLLM Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("LITELLM_CACHE_DIR", overrides), null, profileFullPath);
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, "litellm", profileFullPath);
            }
            else if (string.Equals(appName, "Composio", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("COMPOSIO_CACHE_DIR", overrides), null, profileFullPath);
            }
            else if (string.Equals(appName, "DVC Cache", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("DVC_SITE_CACHE_DIR", overrides), null, profileFullPath);
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, "dvc", profileFullPath);
            }
            else if (string.Equals(appName, "MLflow", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("MLFLOW_ARTIFACT_ROOT", overrides), null, profileFullPath);
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, "mlflow", profileFullPath);
            }
            else if (string.Equals(appName, "Label Studio", StringComparison.Ordinal))
            {
                string lsBase = GetEnvValue("LABEL_STUDIO_BASE_DATA_DIR", overrides);
                AddResolvedEnvPath(results, lsBase, "media", profileFullPath);
                AddResolvedEnvPath(results, lsBase, "export", profileFullPath);
            }
            else if (string.Equals(appName, "ZenML", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("ZENML_CONFIG_PATH", overrides), "local_stores", profileFullPath);
            }
            else if (string.Equals(appName, "Weaviate Embedded", StringComparison.Ordinal))
            {
                AddResolvedEnvPath(results, GetEnvValue("PERSISTENCE_DATA_PATH", overrides), null, profileFullPath);
                string xdgCache = GetEnvValue("XDG_CACHE_HOME", overrides);
                AddResolvedEnvPath(results, xdgCache, "weaviate-embedded", profileFullPath);
                string xdgData = GetEnvValue("XDG_DATA_HOME", overrides);
                AddResolvedEnvPath(results, xdgData, "weaviate", profileFullPath);
            }
            return results;
        }

        private static void AddResolvedEnvPath(List<string> results, string rawValue, string subFolder, string profileFullPath)
        {
            if (string.IsNullOrWhiteSpace(rawValue) || string.Equals(rawValue, "0", StringComparison.Ordinal)) return;
            try
            {
                string candidate = rawValue;
                if (candidate == "~") candidate = profileFullPath;
                else if (candidate.StartsWith("~\\", StringComparison.Ordinal) || candidate.StartsWith("~/", StringComparison.Ordinal))
                    candidate = Path.Combine(profileFullPath, candidate.Substring(2));
                if (!Path.IsPathRooted(candidate)) return;
                if (!string.IsNullOrEmpty(subFolder)) candidate = Path.Combine(candidate, subFolder);
                string full = Path.GetFullPath(candidate).TrimEnd('\\');
                string drive = Path.GetPathRoot(full);
                if (drive == null || drive.Length != 3 || drive[1] != ':' || drive[2] != '\\') return;
                if (Native.GetDriveType(drive) != Native.FixedDrive) return;
                if (string.Equals(full, drive.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) return;
                if (string.Equals(full, profileFullPath.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)) return;
                results.Add(full);
            }
            catch
            {
                // Ignore malformed environment variable paths safely.
            }
        }

        private static void ScanAbsoluteDirectoryRoot(Rule rule, string fullPath, string profileFullPath,
            List<LocationUsage> locations, HashSet<FileId> seen, CancellationToken cancellation)
        {
            string drive = Path.GetPathRoot(fullPath);
            if (drive == null || drive.Length != 3 || drive[1] != ':' || drive[2] != '\\' ||
                Native.GetDriveType(drive) != Native.FixedDrive) return;

            var held = new List<SafeFileHandle>();
            string path = @"\\?\" + drive;
            try
            {
                if (!HoldLocalDirectory(path, held)) return;
                string[] segments = fullPath.Substring(drive.Length).Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
                for (int index = 0; index < segments.Length; index++)
                {
                    cancellation.ThrowIfCancellationRequested();
                    path = ChildPath(path, segments[index]);
                    Native.FileInfo info;
                    int error;
                    SafeFileHandle directory = Open(path, true, out info, out error);
                    if (directory == null) return;
                    held.Add(directory);
                }

                var state = NewLocation(path, Area.OtherState);
                MeasureDirectory(path, state, seen, cancellation, 0, rule);
                locations.Add(state);
            }
            finally
            {
                for (int index = held.Count - 1; index >= 0; index--) held[index].Dispose();
            }
        }

        private static void ScanKnownRoot(Rule rule, string profile, string folder, List<LocationUsage> locations,
            HashSet<FileId> seen, CancellationToken cancellation)
        {
            var held = new List<SafeFileHandle>();
            string path = profile;
            string[] segments = folder.Split('\\');
            try
            {
                for (int index = 0; index < segments.Length; index++)
                {
                    cancellation.ThrowIfCancellationRequested();
                    path = ChildPath(path, segments[index]);
                    Native.FileInfo info;
                    int error;
                    SafeFileHandle directory = Open(path, true, out info, out error);
                    if (directory == null)
                    {
                        if (index == segments.Length - 1 && error != Native.FileNotFound && error != Native.PathNotFound)
                        {
                            var blocked = NewLocation(path, Area.OtherState);
                            MarkSkipped(blocked);
                            locations.Add(blocked);
                        }
                        return;
                    }
                    held.Add(directory);
                }

                foreach (string name in rule.HistoryFolders)
                    CaptureHistory(path, name, true, locations, seen, cancellation);
                foreach (string name in rule.HistoryFiles)
                    CaptureHistory(path, name, false, locations, seen, cancellation);

                var state = NewLocation(path, Area.OtherState);
                MeasureDirectory(path, state, seen, cancellation, 0, rule);
                locations.Add(state);
            }
            finally
            {
                for (int index = held.Count - 1; index >= 0; index--) held[index].Dispose();
            }
        }

        private static void CaptureHistory(string parent, string name, bool directory, List<LocationUsage> locations,
            HashSet<FileId> seen, CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            string path = ChildPath(parent, name);
            var result = NewLocation(path, Area.WorkHistory);
            Native.FileInfo info;
            int error;
            using (SafeFileHandle handle = Open(path, directory, out info, out error))
            {
                if (handle == null)
                {
                    if (error == Native.FileNotFound || error == Native.PathNotFound) return;
                    MarkSkipped(result);
                }
                else if (directory)
                {
                    MeasureDirectory(path, result, seen, cancellation, 0, null);
                }
                else
                {
                    result.Coverage = Coverage.Complete;
                    MeasureFile(path, info, result, seen);
                }
            }
            locations.Add(result);
        }

        private static void MeasureDirectory(string path, LocationUsage location, HashSet<FileId> seen,
            CancellationToken cancellation, int depth, Rule excludeHistory)
        {
            cancellation.ThrowIfCancellationRequested();
            Native.FindData entry;
            using (Native.FindHandle search = Native.FindFirstFile(ChildPath(path, "*"), out entry))
            {
                if (search.IsInvalid)
                {
                    if (Marshal.GetLastWin32Error() == Native.FileNotFound)
                    {
                        if (location.Coverage == Coverage.NotScanned) location.Coverage = Coverage.Complete;
                    }
                    else
                    {
                        MarkSkipped(location);
                    }
                    return;
                }

                if (location.Coverage == Coverage.NotScanned) location.Coverage = Coverage.Complete;
                do
                {
                    cancellation.ThrowIfCancellationRequested();
                    if (entry.Name == "." || entry.Name == ".." ||
                        (excludeHistory != null && excludeHistory.IsHistory(entry.Name))) continue;
                    if (IsCloudOnlyPlaceholder(entry.Attributes))
                    {
                        if (location.CloudOnlyFileCount < int.MaxValue) location.CloudOnlyFileCount++;
                        ulong cloudSize = ((ulong)entry.SizeHigh << 32) | entry.SizeLow;
                        long cloudBytes = cloudSize > long.MaxValue ? long.MaxValue : (long)cloudSize;
                        location.CloudOnlyLogicalBytes = AddBytes(location.CloudOnlyLogicalBytes, cloudBytes);
                        continue;
                    }
                    if (IsBlocked(entry.Attributes))
                    {
                        MarkSkipped(location);
                        continue;
                    }

                    bool directory = (entry.Attributes & Native.Directory) != 0;
                    if (directory && depth >= MaximumDepth)
                    {
                        MarkSkipped(location);
                        continue;
                    }

                    string childPath = ChildPath(path, entry.Name);
                    Native.FileInfo info;
                    int error;
                    using (SafeFileHandle child = Open(childPath, directory, out info, out error))
                    {
                        if (child == null) MarkSkipped(location);
                        else if (directory) MeasureDirectory(childPath, location, seen, cancellation, depth + 1, null);
                        else MeasureFile(childPath, info, location, seen);
                    }
                }
                while (Native.FindNextFile(search, out entry));

                if (Marshal.GetLastWin32Error() != Native.NoMoreFiles) MarkSkipped(location);
            }
        }

        private static SafeFileHandle Open(string path, bool directory, out Native.FileInfo info, out int error)
        {
            uint sharing = directory ? Native.ShareRead : Native.ShareRead | Native.ShareWrite | Native.ShareDelete;
            uint access = Native.ReadAttributes | (directory ? Native.ListDirectory : 0);
            SafeFileHandle handle = Native.CreateFile(path, access, sharing, IntPtr.Zero, Native.OpenExisting,
                Native.BackupSemantics | Native.OpenReparsePoint | Native.OpenNoRecall, IntPtr.Zero);
            if (handle.IsInvalid)
            {
                error = Marshal.GetLastWin32Error();
                info = new Native.FileInfo();
                handle.Dispose();
                return null;
            }

            error = Native.AccessDenied;
            if (Native.GetFileInformationByHandle(handle, out info) && !IsBlocked(info.Attributes) &&
                ((info.Attributes & Native.Directory) != 0) == directory)
                return handle;

            handle.Dispose();
            return null;
        }

        private static bool IsCloudOnlyPlaceholder(uint attributes)
        {
            return (attributes & Native.Directory) == 0 &&
                (attributes & (Native.Offline | Native.RecallOnOpen | Native.RecallOnDataAccess)) != 0;
        }

        private static bool IsBlocked(uint attributes)
        {
            return (attributes & (Native.ReparsePoint | Native.Offline | Native.RecallOnOpen | Native.RecallOnDataAccess)) != 0;
        }

        private static string ChildPath(string parent, string child)
        {
            return parent.EndsWith("\\", StringComparison.Ordinal) ? parent + child : parent + "\\" + child;
        }

        private static LocationUsage NewLocation(string extendedPath, Area area)
        {
            return new LocationUsage(extendedPath.Substring(4), area);
        }

        private static void MarkSkipped(LocationUsage location)
        {
            if (location.SkippedEntries < int.MaxValue) location.SkippedEntries++;
            if (location.Coverage == Coverage.Complete) location.Coverage = Coverage.Partial;
        }

        private static void MeasureFile(string extendedPath, Native.FileInfo info, LocationUsage location, HashSet<FileId> seen)
        {
            if ((info.IndexHigh != 0 || info.IndexLow != 0) && !seen.Add(new FileId(info)))
            {
                if (info.LinkCount > 1 && location.DeduplicatedHardLinkCount < int.MaxValue)
                    location.DeduplicatedHardLinkCount++;
                return;
            }
            ulong size = ((ulong)info.SizeHigh << 32) | info.SizeLow;
            long logicalBytes = size > long.MaxValue ? long.MaxValue : (long)size;
            long allocatedBytes = logicalBytes;
            if ((info.Attributes & (Native.SparseFile | Native.Compressed)) != 0)
            {
                uint high;
                uint low = Native.GetCompressedFileSize(extendedPath, out high);
                if (low != Native.InvalidFileSize || Marshal.GetLastWin32Error() == 0)
                {
                    ulong compressed = ((ulong)high << 32) | low;
                    allocatedBytes = compressed > long.MaxValue ? long.MaxValue : (long)compressed;
                }
            }
            location.Bytes = AddBytes(location.Bytes, logicalBytes);
            location.AllocatedBytes = AddBytes(location.AllocatedBytes, allocatedBytes);
        }

        internal static long AddBytes(long current, long added)
        {
            return added > long.MaxValue - current ? long.MaxValue : current + added;
        }

        private struct FileId : IEquatable<FileId>
        {
            private readonly uint volume;
            private readonly uint high;
            private readonly uint low;

            internal FileId(Native.FileInfo info) { volume = info.Volume; high = info.IndexHigh; low = info.IndexLow; }
            public bool Equals(FileId other) { return volume == other.volume && high == other.high && low == other.low; }
            public override bool Equals(object other) { return other is FileId && Equals((FileId)other); }
            public override int GetHashCode() { unchecked { return (((int)volume * 397) ^ (int)high) * 397 ^ (int)low; } }
        }

        private static class Native
        {
            internal const uint FixedDrive = 3, ReadAttributes = 0x80, ListDirectory = 1;
            internal const uint ShareRead = 1, ShareWrite = 2, ShareDelete = 4, OpenExisting = 3;
            internal const uint BackupSemantics = 0x02000000, OpenReparsePoint = 0x00200000, OpenNoRecall = 0x00100000;
            internal const uint Directory = 0x10, SparseFile = 0x200, ReparsePoint = 0x400, Compressed = 0x800, Offline = 0x1000;
            internal const uint RecallOnOpen = 0x00040000, RecallOnDataAccess = 0x00400000;
            internal const uint InvalidFileSize = 0xFFFFFFFF;
            internal const int FileNotFound = 2, PathNotFound = 3, AccessDenied = 5, NoMoreFiles = 18;

            [StructLayout(LayoutKind.Sequential)]
            internal struct FileInfo
            {
                internal uint Attributes;
                internal System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
                internal uint Volume, SizeHigh, SizeLow, LinkCount, IndexHigh, IndexLow;
            }

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            internal struct FindData
            {
                internal uint Attributes;
                internal System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
                internal uint SizeHigh, SizeLow, Reserved0, Reserved1;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] internal string Name;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] internal string AlternateName;
            }

            internal sealed class FindHandle : SafeHandleZeroOrMinusOneIsInvalid
            {
                public FindHandle() : base(true) { }
                protected override bool ReleaseHandle() { return FindClose(handle); }
            }

            [DllImport("kernel32.dll", EntryPoint = "CreateFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

            [DllImport("kernel32.dll", SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            internal static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);

            [DllImport("kernel32.dll", EntryPoint = "FindFirstFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern FindHandle FindFirstFile(string search, out FindData data);

            [DllImport("kernel32.dll", EntryPoint = "FindNextFileW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            internal static extern bool FindNextFile(FindHandle handle, out FindData data);

            [DllImport("kernel32.dll")]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool FindClose(IntPtr handle);

            [DllImport("kernel32.dll", EntryPoint = "GetDriveTypeW", CharSet = CharSet.Unicode, ExactSpelling = true)]
            internal static extern uint GetDriveType(string root);

            [DllImport("kernel32.dll", EntryPoint = "GetCompressedFileSizeW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
            internal static extern uint GetCompressedFileSize(string fileName, out uint highOrderSize);
        }
    }
}
