import AppKit
import StorageCore
import SwiftUI

enum StorageTheme {
    static let canvas = adaptive(0xF1F6F3, 0x0D1512)
    static let sidebar = adaptive(0xE6EFEA, 0x111B17)
    static let panel = adaptive(0xFFFFFF, 0x16231E)
    static let raised = adaptive(0xECF3EE, 0x1D2D26)
    static let border = adaptive(0xCFE0D5, 0x2F463C)
    static let ink = adaptive(0x132921, 0xECF8F1)
    static let muted = adaptive(0x4D6459, 0xA4BDB0)

    static let specularTop = adaptive(0xFFFFFF, 0xD8FFF0)
    static let specularBottom = adaptive(0xC6DAD0, 0x22362E)
    static let glassShadow = adaptive(0x0C261E, 0x010605)
    static let ambientPrimary = adaptive(0x6EE7B7, 0x1E6B52)
    static let ambientSecondary = adaptive(0x7CC4F8, 0x244B6B)

    static let accent = adaptive(0x125E4A, 0x72DFB8)
    static let accentWash = adaptive(0xDAF0E5, 0x213B30)
    static let onAccent = adaptive(0xFFFFFF, 0x0D271E)

    static let warning = adaptive(0x80501C, 0xFFC886)
    static let warningWash = adaptive(0xF9EDDE, 0x3A2A18)
    static let danger = adaptive(0x962F39, 0xFFB2AE)
    static let dangerWash = adaptive(0xF8E6E4, 0x3F2827)
    static let onDanger = adaptive(0xFFFFFF, 0x400B10)
    static let success = adaptive(0x156847, 0x8CE6B0)
    static let successWash = adaptive(0xDFF2E5, 0x1F3B2D)

    static func appTint(_ id: String) -> Color {
        switch id {
        case "openai-codex", "openai-chatgpt-classic":
            adaptive(0x13634E, 0x74E2BA)
        case "claude-desktop", "claude-code":
            adaptive(0xAD531E, 0xF7B977)
        case "gemini-desktop", "gemini-cli", "gemini-web-chrome":
            adaptive(0x4E54B5, 0xBBAEFF)
        case "cursor":
            adaptive(0x1F6694, 0x7EC8FC)
        case "windsurf":
            adaptive(0x0D7A72, 0x5EEAD4)
        case "antigravity", "antigravity-ide":
            adaptive(0x6F3FA6, 0xD8AEFF)
        case "trae":
            adaptive(0x1E50DC, 0x93C5FD)
        case "zed":
            adaptive(0x9E6900, 0xFCD34D)
        case "continue-dev":
            adaptive(0x296EB4, 0x90CDF4)
        case "cline":
            adaptive(0xA12A5B, 0xF9A8D4)
        case "roo-code":
            adaptive(0xB85409, 0xFDBA74)
        case "opencode":
            adaptive(0x475569, 0xCBD5E1)
        case "ollama":
            adaptive(0x1B7457, 0x6EE7B7)
        case "lm-studio":
            adaptive(0x3B4CCA, 0xA5B4FC)
        case "huggingface-cache":
            adaptive(0xB86F00, 0xFDE047)
        case "goose":
            adaptive(0x0F766E, 0x5EEAD4)
        case "playwright-mcp":
            adaptive(0x1D6F42, 0x6EE7B7)
        case "uv-cache":
            adaptive(0x7E22CE, 0xD8B4FE)
        case "aider":
            adaptive(0xB45309, 0xFCD34D)
        case "openhands":
            adaptive(0xBE185D, 0xF9A8D4)
        case "llama-cpp":
            adaptive(0x0E7490, 0x67E8F9)
        case "comfyui":
            adaptive(0x6D28D9, 0xC4B5FD)
        case "jan":
            adaptive(0x047857, 0x6EE7B7)
        case "kilo-code":
            adaptive(0xC2410C, 0xFDBA74)
        case "pytorch-cache":
            adaptive(0xB91C1C, 0xFCA5A5)
        case "kiro-ide":
            adaptive(0x6D28D9, 0xC4B5FD)
        case "amp":
            adaptive(0xBE123C, 0xFDA4AF)
        case "qwen-code":
            adaptive(0x4338CA, 0xA5B4FC)
        case "warp":
            adaptive(0x0369A1, 0x7DD3FC)
        case "claude-mem":
            adaptive(0x9A3412, 0xFDBA74)
        case "embedding-cache":
            adaptive(0x0F766E, 0x5EEAD4)
        case "omlx":
            adaptive(0x0284C7, 0x7DD3FC)
        case "openclaw":
            adaptive(0xB45309, 0xFCD34D)
        case "modelscope-cache":
            adaptive(0x4F46E5, 0xA5B4FC)
        case "draw-things":
            adaptive(0xDB2777, 0xF472B6)
        case "docker-models":
            adaptive(0x0284C7, 0x38BDF8)
        case "anythingllm":
            adaptive(0x0D9488, 0x2DD4BF)
        case "cherry-studio":
            adaptive(0xE11D48, 0xFB7185)
        case "macwhisper":
            adaptive(0x2563EB, 0x60A5FA)
        case "gpt4all":
            adaptive(0x16A34A, 0x4ADE80)
        case "pinokio":
            adaptive(0xEA580C, 0xFB923C)
        case "kagglehub-cache":
            adaptive(0x0284C7, 0x38BDF8)
        case "superwhisper":
            adaptive(0x7C3AED, 0xA78BFA)
        case "vllm-cache":
            adaptive(0xDC2626, 0xF87171)
        case "msty-studio":
            adaptive(0x4F46E5, 0x818CF8)
        case "diffusionbee":
            adaptive(0xD97706, 0xFBBF24)
        case "exo":
            adaptive(0x0F766E, 0x2DD4BF)
        case "triton-cache":
            adaptive(0xB91C1C, 0xFB7185)
        case "invokeai":
            adaptive(0x6D28D9, 0xC4B5FD)
        case "pixi-cache":
            adaptive(0xCA8A04, 0xFACC15)
        case "keras-cache":
            adaptive(0xBE123C, 0xFB7185)
        case "perplexity-desktop":
            adaptive(0x0D9488, 0x2DD4BF)
        case "conda-cache":
            adaptive(0x15803D, 0x4ADE80)
        case "paddle-cache":
            adaptive(0x1D4ED8, 0x60A5FA)
        case "ocr-vision-cache":
            adaptive(0x9333EA, 0xC084FC)
        case "pip-cache":
            adaptive(0x2563EB, 0x60A5FA)
        case "nltk-data":
            adaptive(0x059669, 0x34D399)
        case "ml-compiler-cache":
            adaptive(0xEA580C, 0xFB923C)
        case "wandb-cache":
            adaptive(0xD97706, 0xFBBF24)
        case "flashinfer-jax-cache":
            adaptive(0x7C3AED, 0xA78BFA)
        case "nlp-models":
            adaptive(0x0D9488, 0x2DD4BF)
        case "poetry-cache":
            adaptive(0x2563EB, 0x60A5FA)
        case "tts-models":
            adaptive(0xDB2777, 0xF472B6)
        case "bentoml-store":
            adaptive(0x059669, 0x34D399)
        case "tabby-ml":
            adaptive(0xB45309, 0xFBBF24)
        case "cupy-numba-cache":
            adaptive(0x0284C7, 0x38BDF8)
        case "flair-allennlp":
            adaptive(0x7C3AED, 0xA78BFA)
        case "docling-models":
            adaptive(0x0F766E, 0x2DD4BF)
        case "rembg-deepface-models":
            adaptive(0xDB2777, 0xF472B6)
        case "cuda-torch-extensions":
            adaptive(0x15803D, 0x4ADE80)
        case "sglang-cache":
            adaptive(0xEA580C, 0xFB923C)
        case "dspy-cache":
            adaptive(0x2563EB, 0x60A5FA)
        case "fvcore-detectron2":
            adaptive(0x4F46E5, 0x818CF8)
        case "llamaindex-cache":
            adaptive(0x9333EA, 0xC084FC)
        case "crawl4ai-cache":
            adaptive(0x0D9488, 0x2DD4BF)
        case "sklearn-data":
            adaptive(0xD97706, 0xFBBF24)
        case "fiftyone-zoo":
            adaptive(0xE11D48, 0xFB7185)
        case "argos-translate":
            adaptive(0x0284C7, 0x38BDF8)
        case "fastai-cache":
            adaptive(0x059669, 0x34D399)
        case "tfds-data":
            adaptive(0xEA580C, 0xFB923C)
        case "onnx-pyg-cache":
            adaptive(0x2563EB, 0x60A5FA)
        case "clearml-cache":
            adaptive(0x7C3AED, 0xA78BFA)
        case "voiceink":
            adaptive(0x0F766E, 0x2DD4BF)
        case "crewai-storage":
            adaptive(0xEA580C, 0xFB923C)
        case "gradio-cache":
            adaptive(0xD97706, 0xFBBF24)
        case "stability-matrix":
            adaptive(0x7C3AED, 0xC084FC)
        case "n8n-local":
            adaptive(0xE11D48, 0xFB7185)
        case "langflow":
            adaptive(0x2563EB, 0x60A5FA)
        case "flowise":
            adaptive(0x0D9488, 0x2DD4BF)
        case "letta":
            adaptive(0x7C3AED, 0xA78BFA)
        case "open-webui":
            adaptive(0x0284C7, 0x38BDF8)
        case "foundry-local":
            adaptive(0x0078D4, 0x60A5FA)
        case "ramalama":
            adaptive(0xB45309, 0xFBBF24)
        case "krita-ai-diffusion":
            adaptive(0xC026D3, 0xE879F9)
        case "podman-ai-lab":
            adaptive(0x7E22CE, 0xC084FC)
        case "github-copilot-cli":
            adaptive(0x0F766E, 0x2DD4BF)
        case "mistral-vibe":
            adaptive(0xEA580C, 0xFB923C)
        case "factory-droid":
            adaptive(0x4F46E5, 0x818CF8)
        case "localai":
            adaptive(0x0284C7, 0x38BDF8)
        case "crush":
            adaptive(0xDB2777, 0xF472B6)
        case "auggie":
            adaptive(0x059669, 0x34D399)
        case "jetbrains-junie":
            adaptive(0x16A34A, 0x4ADE80)
        case "pi-agent":
            adaptive(0x9333EA, 0xC084FC)
        case "chatbox":
            adaptive(0x2563EB, 0x60A5FA)
        case "hermes-agent":
            adaptive(0x0D9488, 0x2DD4BF)
        case "promptfoo":
            adaptive(0xE11D48, 0xFB7185)
        case "rovo-dev":
            adaptive(0x0052CC, 0x60A5FA)
        case "kimi-code":
            adaptive(0x0F172A, 0x94A3B8)
        case "open-interpreter":
            adaptive(0xEA580C, 0xFB923C)
        case "grok-cli":
            adaptive(0x18181B, 0xA1A1AA)
        case "inspect-ai":
            adaptive(0x4F46E5, 0x818CF8)
        case "codebuddy":
            adaptive(0x0284C7, 0x38BDF8)
        case "arize-phoenix":
            adaptive(0xC2410C, 0xFB923C)
        case "fabric-cli":
            adaptive(0x7C3AED, 0xA78BFA)
        case "forgecode":
            adaptive(0xB45309, 0xFBBF24)
        case "pearai":
            adaptive(0x15803D, 0x4ADE80)
        case "void-editor":
            adaptive(0x1E293B, 0x94A3B8)
        case "oh-my-pi":
            adaptive(0xBE185D, 0xF472B6)
        case "zcode-cli":
            adaptive(0x0369A1, 0x38BDF8)
        case "amazon-q":
            adaptive(0xD97706, 0xFBBF24)
        case "qoder-ide":
            adaptive(0x4F46E5, 0x818CF8)
        case "browser-use":
            adaptive(0x0D9488, 0x2DD4BF)
        case "codebuff":
            adaptive(0x16A34A, 0x4ADE80)
        case "tabnine":
            adaptive(0x2563EB, 0x60A5FA)
        case "mem0":
            adaptive(0x9333EA, 0xC084FC)
        case "devin-cli":
            adaptive(0x0284C7, 0x38BDF8)
        case "sourcegraph-cody":
            adaptive(0xDB2777, 0xF472B6)
        case "plandex":
            adaptive(0xEA580C, 0xFB923C)
        case "aichat":
            adaptive(0x0D9488, 0x2DD4BF)
        case "gptme":
            adaptive(0x4F46E5, 0x818CF8)
        case "llm-cli":
            adaptive(0xCA8A04, 0xFACC15)
        case "mempalace":
            adaptive(0x7C3AED, 0xA78BFA)
        case "agentmemory":
            adaptive(0x059669, 0x34D399)
        case "shell-gpt":
            adaptive(0xD97706, 0xFBBF24)
        case "deepseek-harness":
            adaptive(0x1D4ED8, 0x60A5FA)
        case "chromadb-cache":
            adaptive(0xE11D48, 0xFB7185)
        case "litellm-cache":
            adaptive(0x0284C7, 0x38BDF8)
        case "composio":
            adaptive(0x9333EA, 0xC084FC)
        case "dvc-cache":
            adaptive(0x0F766E, 0x2DD4BF)
        case "mlflow":
            adaptive(0x2563EB, 0x60A5FA)
        case "label-studio":
            adaptive(0xE11D48, 0xFB7185)
        case "zenml":
            adaptive(0x7C3AED, 0xA78BFA)
        case "weaviate-embedded":
            adaptive(0x16A34A, 0x4ADE80)
        default:
            adaptive(0x2E5C83, 0xA1BDEB)
        }
    }

    static func categoryTint(_ category: StorageCategory) -> Color {
        switch category {
        case .models: adaptive(0x1B7457, 0x6EE7B7)
        case .sessions: adaptive(0x4E54B5, 0xBBAEFF)
        case .cache: adaptive(0xAD531E, 0xF7B977)
        case .appData: adaptive(0x1F6694, 0x7EC8FC)
        case .environment: adaptive(0x6F3FA6, 0xD8AEFF)
        case .logs: adaptive(0x8A561B, 0xFCD34D)
        case .unknown: adaptive(0x50665B, 0xA8BFB2)
        }
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let color = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((color >> 16) & 255) / 255,
                green: CGFloat((color >> 8) & 255) / 255,
                blue: CGFloat(color & 255) / 255,
                alpha: 1
            )
        })
    }
}

enum StorageMotion {
    static func quick(_ reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: 0.22, dampingFraction: 0.82)
    }

    static func settle(_ reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: 0.36, dampingFraction: 0.85)
    }

    static func expressive(_ reduced: Bool) -> Animation? {
        reduced ? nil : .spring(response: 0.44, dampingFraction: 0.77)
    }

    static func rollout(_ reduced: Bool) -> Animation? {
        reduced ? nil : .interpolatingSpring(stiffness: 92, damping: 17)
    }

    static func cascade(_ reduced: Bool, index: Int) -> Animation? {
        guard !reduced else { return nil }
        return .spring(response: 0.40, dampingFraction: 0.82)
            .delay(min(Double(max(index, 0)) * 0.024, 0.22))
    }

    static func entry(_ reduced: Bool) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.985, anchor: .top))
                .combined(with: .offset(y: 8)),
            removal: .opacity
        )
    }
}

enum StorageTone {
    case neutral, accent, warning, danger, success

    var foreground: Color {
        switch self {
        case .neutral: StorageTheme.muted
        case .accent: StorageTheme.accent
        case .warning: StorageTheme.warning
        case .danger: StorageTheme.danger
        case .success: StorageTheme.success
        }
    }

    var fill: Color {
        switch self {
        case .neutral: StorageTheme.raised
        case .accent: StorageTheme.accentWash
        case .warning: StorageTheme.warningWash
        case .danger: StorageTheme.dangerWash
        case .success: StorageTheme.successWash
        }
    }
}

struct StorageTag: View {
    let text: String
    let symbol: String
    let tone: StorageTone

    init(_ text: String, symbol: String, tone: StorageTone = .neutral) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
    }

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(tone.fill.opacity(0.88))
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [tone.foreground.opacity(0.28), tone.foreground.opacity(0.10)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.8
                            )
                    }
            }
            .fixedSize()
    }
}

struct StorageButtonStyle: ButtonStyle {
    enum Kind {
        case primary, secondary, quiet, danger

        var fill: Color {
            switch self {
            case .primary: StorageTheme.accent
            case .secondary: StorageTheme.panel
            case .quiet: .clear
            case .danger: StorageTheme.danger
            }
        }

        var title: Color {
            switch self {
            case .primary: StorageTheme.onAccent
            case .secondary: StorageTheme.ink
            case .quiet: StorageTheme.accent
            case .danger: StorageTheme.onDanger
            }
        }
    }

    let kind: Kind
    let compact: Bool

    init(_ kind: Kind = .secondary, compact: Bool = false) {
        self.kind = kind
        self.compact = compact
    }

    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration, kind: kind, compact: compact)
    }

    private struct Chrome: View {
        let configuration: Configuration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @StateObject private var pointer = StoragePointerState()

        var body: some View {
            let radius: CGFloat = compact ? 9 : 11
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let isProminent = kind == .primary || kind == .danger

            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(kind.title)
                .padding(.horizontal, compact ? 11 : 16)
                .frame(minHeight: compact ? 30 : 38)
                .background {
                    ZStack {
                        if kind == .secondary {
                            shape.fill(.ultraThinMaterial)
                            shape.fill(StorageTheme.panel.opacity(0.76))
                        } else {
                            shape.fill(kind.fill)
                        }

                        if isProminent {
                            shape.fill(
                                LinearGradient(
                                    colors: [.white.opacity(pointer.inside ? 0.22 : 0.14), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        }

                        if enabled && (configuration.isPressed || pointer.inside) {
                            shape.fill(
                                isProminent
                                    ? kind.title.opacity(configuration.isPressed ? 0.16 : 0.06)
                                    : StorageTheme.accentWash.opacity(configuration.isPressed ? 0.92 : 0.54)
                            )
                        }
                    }
                }
                .overlay {
                    if kind == .secondary {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    pointer.inside ? StorageTheme.accent.opacity(0.45) : StorageTheme.specularTop.opacity(0.55),
                                    StorageTheme.border.opacity(0.85)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                    } else if isProminent {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.32), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                        .allowsHitTesting(false)
                    }
                }
                .shadow(
                    color: isProminent && enabled
                        ? kind.fill.opacity(pointer.inside ? 0.30 : 0.16)
                        : StorageTheme.glassShadow.opacity(kind == .secondary && pointer.inside ? 0.08 : 0.03),
                    radius: pointer.inside ? 10 : 5,
                    x: 0,
                    y: pointer.inside ? 4 : 2
                )
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.46)
                .scaleEffect(configuration.isPressed && !reduced ? 0.974 : (pointer.inside && !reduced && enabled ? 1.01 : 1))
                .offset(y: pointer.inside && !configuration.isPressed && !reduced && enabled && kind != .quiet ? -0.5 : 0)
                .onHover { pointer.inside = $0 }
                .animation(StorageMotion.quick(reduced), value: configuration.isPressed)
                .animation(StorageMotion.quick(reduced), value: pointer.inside)
        }
    }
}

/// The hover color identifies row hit targets with Liquid Glass rim highlights without shifting layout.
struct StorageRowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        RowChrome(configuration: configuration, selected: selected)
    }

    private struct RowChrome: View {
        let configuration: Configuration
        let selected: Bool
        @StateObject private var pointer = StoragePointerState()
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .background {
                    if selected || configuration.isPressed {
                        shape.fill(StorageTheme.accentWash.opacity(0.88))
                    } else if pointer.inside && enabled {
                        shape.fill(StorageTheme.raised.opacity(0.76))
                    }
                }
                .overlay {
                    if selected {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [StorageTheme.accent.opacity(0.32), StorageTheme.accent.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                    } else if pointer.inside && enabled {
                        shape.strokeBorder(StorageTheme.specularTop.opacity(0.28), lineWidth: 0.75)
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(configuration.isPressed && !reduced ? 0.992 : 1)
                .onHover { pointer.inside = $0 }
                .animation(StorageMotion.quick(reduced), value: pointer.inside)
                .animation(StorageMotion.quick(reduced), value: configuration.isPressed)
                .animation(StorageMotion.expressive(reduced), value: selected)
        }
    }
}

/// Subtle multi-orb Liquid Glass ambient backdrop behind the content scroll view.
struct StorageAmbientBackdrop: View {
    var focusTint: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            StorageTheme.canvas

            if reduceMotion {
                staticOrbs
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    animatedOrbs(time: t)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var activeSecondaryTint: Color {
        focusTint ?? StorageTheme.ambientSecondary
    }

    private var staticOrbs: some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [StorageTheme.ambientPrimary.opacity(0.14), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: max(geo.size.width * 0.42, 220)
                        )
                    )
                    .frame(width: geo.size.width * 0.72, height: geo.size.width * 0.72)
                    .position(x: geo.size.width * 0.82, y: 80)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [activeSecondaryTint.opacity(0.12), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: max(geo.size.width * 0.36, 180)
                        )
                    )
                    .frame(width: geo.size.width * 0.62, height: geo.size.width * 0.62)
                    .position(x: geo.size.width * 0.22, y: geo.size.height * 0.26)
            }
        }
    }

    private func animatedOrbs(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let driftX = CGFloat(sin(t * 0.35)) * 22
            let driftY = CGFloat(cos(t * 0.28)) * 16
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [StorageTheme.ambientPrimary.opacity(0.16), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: max(geo.size.width * 0.44, 240)
                        )
                    )
                    .frame(width: geo.size.width * 0.75, height: geo.size.width * 0.75)
                    .position(x: geo.size.width * 0.82 + driftX, y: 74 + driftY)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [activeSecondaryTint.opacity(focusTint == nil ? 0.11 : 0.19), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: max(geo.size.width * 0.38, 200)
                        )
                    )
                    .frame(width: geo.size.width * 0.66, height: geo.size.width * 0.66)
                    .position(x: geo.size.width * 0.24 - driftX * 0.7, y: geo.size.height * 0.30 - driftY * 0.6)
                    .animation(StorageMotion.expressive(false), value: focusTint != nil)
            }
        }
    }
}

/// Smoothly interpolates byte counts using ByteCountFormatter while keeping monospaced digits stable.
struct StorageRollingBytes: View {
    let bytes: Int64

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animatedValue: Double = 0
    @State private var appeared = false

    var body: some View {
        Group {
            if reduceMotion {
                Text(storageSize(bytes))
            } else {
                RollingByteLabel(value: animatedValue)
            }
        }
        .onAppear {
            if reduceMotion {
                animatedValue = Double(bytes)
                appeared = true
            } else if !appeared {
                animatedValue = Double(bytes) * 0.25
                appeared = true
                withAnimation(StorageMotion.rollout(false)) {
                    animatedValue = Double(bytes)
                }
            }
        }
        .onChange(of: bytes) { next in
            if reduceMotion {
                animatedValue = Double(next)
            } else {
                withAnimation(StorageMotion.rollout(false)) {
                    animatedValue = Double(next)
                }
            }
        }
    }

    private struct RollingByteLabel: View, Animatable {
        var value: Double

        var animatableData: Double {
            get { value }
            set { value = newValue }
        }

        var body: some View {
            let clamped = Int64(max(0, min(value.rounded(), Double(Int64.max - 1))))
            Text(storageSize(clamped))
        }
    }
}

private final class StoragePointerState: ObservableObject {
    @Published var inside = false
}

private struct LiquidGlassPanelModifier: ViewModifier {
    let emphasized: Bool
    let glow: Color?

    func body(content: Content) -> some View {
        let radius: CGFloat = emphasized ? 21 : 16
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let activeGlow = glow ?? StorageTheme.accent

        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)

                    if emphasized {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    StorageTheme.panel.opacity(0.86),
                                    StorageTheme.accentWash.opacity(0.68)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        shape.fill(
                            RadialGradient(
                                colors: [activeGlow.opacity(0.13), .clear],
                                center: .topTrailing,
                                startRadius: 12,
                                endRadius: 340
                            )
                        )
                    } else {
                        shape.fill(StorageTheme.panel.opacity(0.84))
                        if let glow {
                            shape.fill(
                                LinearGradient(
                                    colors: [glow.opacity(0.09), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            StorageTheme.specularTop.opacity(emphasized ? 0.62 : 0.44),
                            StorageTheme.border.opacity(0.82),
                            StorageTheme.specularBottom.opacity(0.55)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: StorageTheme.glassShadow.opacity(emphasized ? 0.11 : 0.06),
                radius: emphasized ? 18 : 10,
                x: 0,
                y: emphasized ? 7 : 4
            )
    }
}

extension View {
    func storagePanel(emphasized: Bool = false, glow: Color? = nil) -> some View {
        modifier(LiquidGlassPanelModifier(emphasized: emphasized, glow: glow))
    }
}
