# Changelog

All notable capability milestones of **AI Storage Map** are summarized below.

## 0.41.0 (Build 44)

- **Zero-Syscall Read-Only Largest Individual Files Leaderboard (`--largest-files` & SwiftUI Overview/Detail Cards)**: Benchmarked open-source disk analyzers (`Mole-App`, `DiskWise`, `sweeprs`) to pinpoint the exact largest individual files (such as sparse VM images like `rootfs.img`, multi-GB Ollama GGUF blobs, Hugging Face `.safetensors` weights, or runaway session logs) without adding a single extra filesystem syscall:
  - **Bounded Top-K Collector (`Sources/StorageCore/LargestFiles.swift` & `Scanner.swift`)**: Added `LargestFileEntry` (with sparse savings detection and zero-PII `anonymized(...)`) and `LargestFilesCollector` (default Top 8 per app, `>= 1 MiB`) wired directly into the existing `S_IFREG` `fstatat(AT_SYMLINK_NOFOLLOW)` pass. Preserved 100% Codable backward compatibility via optional `AppUsage.largestFiles` and added `ScanReport.topLargestFiles(limit:)`.
  - **macOS SwiftUI Cards (`Sources/StorageMapApp/StorageScreens.swift` & `DemoStorageReport.swift`)**: Added a read-only `LargestFilesOverviewCard` (Top 5 across all scanned apps on the Storage Overview dashboard; clicking navigates to that app) and `AppLargestFilesCard` (Top 8 in `AppStorageDetailView` with `Sparse` badges and read-only **Show in Finder** reveal buttons disabled in Demo Mode). Populated deterministic sanitized `~/...` largest files in `DemoStorageReport`.
  - **Headless CLI `--largest-files` (`Sources/StorageCore/HeadlessDiagnostics.swift`)**: Added `--largest-files` across `--json`, `--markdown`, `--text`, `--demo`, and zero-PII `--anonymize` outputs (stripping `/Users/<account>` prefixes and masking filenames to `file-N` under `--anonymize`), while strictly keeping `freedBytes: 0`.
- **9-Language Localization & Unit Tests**: Added 4 new localized strings across all 9 built-in locales (`672` verified strings per language) and added `Tests/StorageCoreTests/LargestFilesTests.swift` covering bounded Top-K ordering, real single-pass filesystem scanning, `--largest-files --json --anonymize`, and `--markdown` output (`276` total isolated tests).

## 0.40.0 (Build 43)

- **Activity-Aware Data Age (`max(mtime, atime)`) & Immutable Model Weight Clarity**: Fixed a false-positive staleness pitfall where immutable local model weights (e.g. Ollama GGUF blobs, Hugging Face `.safetensors` files) downloaded months ago but loaded daily for inference still appeared as `Stale (30d+)` / `Cold (> 90d)` under `mtime`-only bucketing:
  - **Zero-Syscall `max(mtime, atime)` Classification (`Sources/StorageCore/AgeBuckets.swift` & `Scanner.swift`)**: Added `StorageAgeBreakdown.classify(mtimeSeconds:atimeSeconds:nowSeconds:)` and wired `Scanner.swift` to take `max(st_mtimespec, st_atimespec)` directly from the existing `fstatat(AT_SYMLINK_NOFOLLOW)` struct with zero extra syscalls. Added `AppUsage.isModelWeightDominated` (`>= 50%` `.models` disk blocks) and `ScanReport.includesModelWeights`.
  - **Honest Model-vs-Cache UI & CLI Copy (`StorageScreens.swift` & `HeadlessDiagnostics.swift`)**: Updated Overview and Detail age cards to surface **Data Age (Last Activity)** / **30d+ Inactive**, and automatically switch model-weight-dominated apps (Ollama, Hugging Face Cache, LM Studio) to **Data Age on Disk (Read-Only)** / **30d+ On Disk** with an explicit note explaining that model weights are write-once and APFS updates `atime` lazily. Exposed `ageSignal: "max(mtime, atime)"` in `--json` and updated `--markdown` stratification headers & APFS model-weight notes (`freedBytes: 0`).
- **9-Language Localization & Unit Tests**: Aligned all 9 built-in locales (`668` verified strings per language) and added 2 new tests in `Tests/StorageCoreTests/AgeBucketsTests.swift` covering daily-loaded old models (`max(mtime, atime)`) and `isModelWeightDominated` heuristics (`272` total isolated tests).

## 0.39.0 (Build 42)

- **Desktop Read-Only Model Layers Inspector UI (`Ollama` & `Hugging Face Hub`)**: Surfaced the POSIX `ModelLayerAuditor` engine directly inside macOS SwiftUI App Storage Detail views (`Sources/StorageMapApp/ModelLayerInspectorCard.swift` & `StorageScreens.swift`) so developers can inspect orphaned weights and detached snapshots visually without dropping to the terminal:
  - **Ollama Layer Inspector**: Displays manifest counts (classic + `manifests-v2`), shared layer bytes, zero-ref orphaned blobs, and interrupted `*-partial*` downloads, with an expandable list of the top orphaned `sha256` digests and one-click copyable official CLI commands (`ollama list`, `ollama ps`).
  - **Hugging Face Hub Inspector**: Displays repository count, active refs, shared blobs, detached snapshot exclusive bytes (`detachedOnlyAllocatedBytes`), and orphaned/`.incomplete` downloads, with an expandable list of affected repositories and one-click copyable official commands (`huggingface-cli scan-cache`, `huggingface-cli delete-cache`).
  - **Strict Read-Only & Demo Mode Parity**: Runs asynchronously off the main thread in Live Mode and renders `ModelLayerAuditReport.demo()` with zero disk I/O in Demo Mode; never reads weight payloads, `~/.cache/huggingface/token`, or `.ollama` private keys, never auto-executes shell commands, and strictly displays `0 B freed · Read-only`.
- **9-Language Localization & Unit Tests**: Added 18 new localized strings across all 9 built-in locales (`665` verified strings per language) and added `Tests/StorageCoreTests/ModelLayerInspectorTests.swift` verifying tool gating, non-destructive official CLI guidance, Demo Mode parity, and anonymized output (`270` total isolated tests).

## 0.38.0 (Build 41)

- **Read-Only Stale Age Buckets & Cold-Data Heat Stratification (`mtime` `<7d` / `7–30d` / `30–90d` / `>90d`)**: Benchmarked `tw93/Mole` (7-day active/recent protection window), `vyrti/cleaner`, and `lemehmet/ccdu` (`mtime` staleness stratification) to help developers spot dormant models and untouched caches without adding a single extra syscall:
  - **Zero-Syscall Age Engine (`Sources/StorageCore/AgeBuckets.swift` & `Scanner.swift`)**: Added `StorageAgeBucket` (`.recent` `<7d`, `.warm` `7–30d`, `.cool` `30–90d`, `.cold` `>90d`) and `StorageAgeBreakdown` weighted by allocated disk blocks (`st_blocks * 512`) directly from the existing `fstatat(AT_SYMLINK_NOFOLLOW)` pass, preserving 100% Codable backward compatibility with older saved reports. Stale age is strictly informational and never overrides safety or protection tiers.
  - **Demo Mode & SwiftUI Heat Visualization (`DemoStorageReport.swift` & `StorageScreens.swift`)**: Populated deterministic, category-realistic `ageBreakdown` distributions in Demo Mode and added a compact 4-segment `StorageAgeBreakdownStrip` on the Storage Overview dashboard plus a full `StorageAgeBreakdownCard` on App Storage Detail views with a `Stale (30d+)` pill and VoiceOver accessibility labels.
  - **Headless CLI Age Stratification (`Sources/StorageCore/HeadlessDiagnostics.swift`)**: Exposed `staleAllocatedBytes` and `ageBreakdown` in `--json` (`summary` & `apps`) and added a `Stale Data (>= 30d, Read-Only)` summary row plus `## Data Age Stratification (Read-Only · mtime)` table in `--markdown` while keeping `freedBytes: 0`.
- **9-Language Localization & Unit Tests**: Added 12 new localized strings across all 9 built-in locales (`647` verified strings per language) and added `Tests/StorageCoreTests/AgeBucketsTests.swift` covering real filesystem `utimes` mtime bucketing, Codable legacy decoding, Demo Mode totals parity, and CLI `--demo --json` / `--markdown` output (`266` total isolated tests).

## 0.37.0 (Build 40)

- **Local Metadata Snapshot Diff (`--diff` & Interactive Trends Diff) + 25-Tool History Fix**: Benchmarked open-source disk snapshot diff workflows (`ncdu-compare`, `ncdu-diff`, `gdu`) to let developers see in one glance which AI tool grew the most over any timeframe:
  - **Zero-Dependency Snapshot Diff Engine (`Sources/StorageCore/SnapshotDiff.swift`)**: Added `StorageSnapshotDiff`, `SnapshotAppDiff`, and `SnapshotDiffStatus` (`.grown`, `.shrunk`, `.added`, `.removed`, `.unchanged`). Computes net change, total growth, total reduction, elapsed days, average daily delta, biggest grower/reducer, and added/removed tool counts while keeping `freedBytes: 0` strictly read-only.
  - **25-Tool History Coverage Fix (`Sources/StorageCore/StorageHistory.swift`)**: Expanded `StorageHistory.supportedIDs` from the original 14 tools to all **25 built-in macOS AI & MCP tools** (fixing silent snapshot rejection whenever newer tools such as `trae`, `zed`, `continue-dev`, `cline`, `roo-code`, `huggingface-cache`, `goose`, `playwright-mcp`, `uv-cache`, `aider`, or `openhands` were present) and added read-only synchronous `readEntriesSync` / `latestDiffSync` helpers.
  - **Interactive Snapshot Diff UI (`Sources/StorageMapApp/StorageTrendsView.swift`)**: Added a **Snapshot Diff** panel with **Baseline** and **Compare To** snapshot pickers (defaulting to ~7-day lookback), elapsed-day pill, average daily rate, **Top Grower** highlight pill, and ranked per-app deltas with **New** / **Removed** badges.
  - **Headless CLI `--diff` (`Sources/StorageCore/HeadlessDiagnostics.swift`)**: Added `--diff` to `AIStorageMap` and `storage-map-check` across `--json`, `--markdown`, `--text`, `--demo`, and zero-PII `--anonymize` outputs.
- **9-Language Localization & Unit Tests**: Added 10 new localized strings across all 9 built-in locales (`635` verified strings per language) and added `Tests/StorageCoreTests/SnapshotDiffTests.swift` covering top-grower ranking, added/removed/shrunk classification, 7-day baseline selection, all 25 tool IDs in `StorageHistory`, and CLI `--demo --diff --anonymize` parity (`261` total isolated tests).

## 0.36.0 (Build 39)

- **Interactive Squarified Space Treemap, Two-Level Drill-Down & VoiceOver/Keyboard Accessibility**: Benchmarked Bruls–Huizing–van Wijk squarified treemaps, GrandPerspective, and VoiceOver disk-utility accessibility guidelines to add a visual proportional **Space Map** view directly alongside **By App** and **By Category** on the Storage Overview dashboard:
  - **Zero-Dependency Squarified Layout Engine (`Sources/StorageCore/TreemapLayout.swift`)**: Implemented `TreemapRect`, `TreemapItem`, `TreemapTile`, and `SquarifiedTreemap` using pure Foundation geometry (no SwiftUI/AppKit coupling). Produces low-aspect-ratio proportional tiles sorted descending by `allocatedBytes`, with deterministic `appItems(from:)`, `drillDownItems(for:)` (per-app locations with automatic category fallback), and `categoryItems(from:)` builders.
  - **Interactive SwiftUI Liquid Glass Treemap (`Sources/StorageMapApp/StorageTreemapView.swift` & `StorageScreens.swift`)**: Added a third **Space Map** pill to the chart mode switcher (`By App` / `By Category` / `Space Map`). Renders adaptive frosted-glass tiles with proportional byte labels, sparse/previewable badges, bidirectional hover aurora tinting, and two-level drill-down (**All Apps → App Locations/Categories**) with a breadcrumb header, `Open Details` deep link, and `Escape` (`cancelAction`) back navigation.
  - **Full Keyboard & VoiceOver Accessibility**: Every tile is a native focusable `Button` overlay carrying localized `accessibilityLabel`, `accessibilityValue` (byte footprint + share percentage + sparse/previewable status), `accessibilityHint`, and `accessibilitySortPriority` ordered by footprint, while fully honoring `accessibilityReduceMotion`.
- **9-Language Localization & Unit Tests**: Added 8 new localized keys across all 9 built-in locales (`625` verified strings per language) and added `Tests/StorageCoreTests/TreemapLayoutTests.swift` covering area proportionality, bounds/non-overlap invariants, edge cases, demo drill-down hierarchy, and category aggregation (`256` total isolated tests).

## 0.35.0 (Build 38)

- **Sparse Disk Block vs. Logical Size Accounting & SwiftUI Desktop Visualization**: Benchmarked open-source POSIX/NTFS disk analyzers (`gdu`, `ccdu`, `camembert`, `dust`) and surfaced exact physical-vs-logical storage accounting directly across the macOS SwiftUI app, headless CLI, and Windows inventory engine:
  - **Core Scanner (`Sources/StorageCore/Scanner.swift`)**: Added `sparseSavingsBytes`, `hasSignificantSparseSavings` (>= 1 MiB and >= 10% unallocated logical space), and `allocatedRatio` on `LocationUsage`, `AppUsage`, and `ScanReport`. Extended `(device, inode)` deduplication in `ScanContext.claim` to track `deduplicatedHardLinkCount` and `deduplicatedHardLinkBytes` whenever a hard-linked file (`st_nlink > 1`) is encountered a second time, preserving 100% Codable backward compatibility with older saved reports.
  - **macOS SwiftUI Visualization (`Sources/StorageMapApp/StorageScreens.swift`)**: Added `SparseDiskAccountingStrip` on the Storage Overview dashboard, a subtle `Sparse` badge with hover tooltip on sparse app rows (e.g. Claude Cowork VM `rootfs.img`), a dedicated `DiskBlockAccountingCard` on `AppStorageDetailView` comparing **Allocated on Disk**, **Logical File Size**, **Unallocated Sparse Space**, and **Hard-Links Deduplicated**, plus a per-location `SparseLocationComparisonBar` inside expanded location disclosures.
  - **Headless CLI & Windows NTFS Parity (`HeadlessDiagnostics.swift` & `windows/StorageInventory.cs`)**: Exposed `deduplicatedHardLinkCount` and `deduplicatedHardLinkBytes` in `--json` and `--markdown` summaries (keeping `freedBytes: 0`), and upgraded Windows `StorageInventory.cs` with built-in `kernel32.dll` `GetCompressedFileSizeW` sparse/compressed physical allocation (`AllocatedBytes`, `SparseSavingsBytes`) and hard-link deduplication counters (`DeduplicatedHardLinkCount`) while keeping `Bytes` backward-compatible.
- **9-Language Localization & Unit Tests**: Added 10 new localized strings across all 9 built-in locales (`617` verified strings per language) and added `Tests/StorageCoreTests/SparseAccountingTests.swift` covering real POSIX sparse files (`ftruncate` holes), real POSIX hard links (`link(2)`), Demo/CLI parity, and legacy Codable decoding (`251` total isolated tests).

## 0.34.0 (Build 37)

- **Emerging AI Agent & MCP Cache Coverage Expansion (macOS 25 Tools / Windows 16 Tools)**: Added read-only discovery, category classification, adaptive color tokens, and SF Symbols for 5 high-footprint AI coding agents and MCP runtimes across both macOS (`Sources/StorageCore/AppDiscovery.swift`) and Windows (`windows/StorageInventory.cs`):
  - **Goose (Block)** (`goose`): Tracks `~/.local/share/goose` (sessions, Whisper models, model catalog), `~/.local/state/goose`, `~/Library/Application Support/Block/goose/data`, and `~/Library/Application Support/Goose` (plus `AppData\Roaming\Block\goose\data` on Windows), while strictly excluding `~/.config/goose` and `Block/goose/config` (`secrets.yaml`, MCP env headers, TLS keys, OAuth tokens).
  - **Playwright / Browser MCP** (`playwright-mcp`): Tracks `~/Library/Caches/ms-playwright`, `~/.cache/ms-playwright`, and Windows `%LOCALAPPDATA%\ms-playwright` where headless Chromium/WebKit/Firefox binaries and Playwright MCP browser profiles silently grow to multiple gigabytes.
  - **uv Cache** (`uv-cache`): Tracks `~/Library/Caches/uv`, `~/.cache/uv`, and Windows `%LOCALAPPDATA%\uv\cache` used by `uvx` MCP servers and Python AI wheel caches.
  - **Aider** (`aider`): Tracks `.aider/caches`, `Library/Caches/aider`, `.cache/aider`, `.aider.tags.cache.v3/v4`, and `.aider.chat.history.md` / `.aider.input.history` while strictly excluding `.aider.conf.yml` and `.env` API keys.
  - **OpenHands** (`openhands`): Tracks `.openhands/sessions`, `.openhands/cache`, `.openhands`, and `.openhands-state` on both macOS and Windows.
- **Credential-Exclusion & Symlink Unit Tests**: Added `Tests/StorageCoreTests/AgentEcosystemDiscoveryTests.swift` (4 new test cases -> `247` total isolated tests) and updated `windows/Test-StorageInventory.ps1` to verify credential directory exclusion and symlink blocking.

## 0.33.0 (Build 36)

- **Read-Only Model Layer & Orphaned Blob Inspector (`--model-layers`)**: Added `ModelLayerAuditor` (`Sources/StorageCore/ModelLayerAudit.swift`) using zero-dependency POSIX `openat(O_NOFOLLOW)`, `fstatat(AT_SYMLINK_NOFOLLOW)`, and `readlinkat` to inspect on-disk model layers without ever reading weight payloads or touching `~/.cache/huggingface/token` / `.ollama` private keys:
  - **Ollama (`~/.ollama/models`)**: Parses both classic `manifests/` JSON and `manifests-v2/` symlinks, distinguishing **referenced**, **shared** (`referenceCount >= 2`), **orphaned** (`referenceCount == 0`, often left behind by aborted pulls), and **partial** (`*-partial*`) blobs with `(device, inode)` deduplication.
  - **Hugging Face Hub (`~/.cache/huggingface/hub`)**: Cross-references `refs/*` commit hashes against `snapshots/<rev>` symlinks (strictly bounded inside each repo's `blobs/`) to quantify **detached snapshots**, **detached-only exclusive bytes**, **shared blobs**, **orphaned blobs**, and `.incomplete` downloads.
- **Headless CLI & Anonymized Reporting Integration**: Wired `--model-layers` into both `AIStorageMap` and `storage-map-check` (`--json`, `--markdown`, `--text`, `--demo`, and zero-PII `--anonymize`), enforcing `freedBytes: 0` so orphaned blobs and detached snapshots are always reported strictly as read-only diagnostic findings. Added 3 comprehensive unit test suites (`243` total tests).

## 0.32.0 (Build 35)

- **Agent-Ready Headless CLI Diagnostics (`--json`, `--markdown`, `--anonymize`, `--include-paths`, `--app`, `--top`)**: Upgraded both `storage-map-check` and the bundled `AIStorageMap` binary with zero-dependency headless reporting (`HeadlessReportFormatter`), enabling developers and local coding agents (Claude Code, Codex, Cursor, Gemini CLI) to inspect AI storage footprints directly from the terminal without opening a GUI window.
- **Three-Tier Honest Accounting & Sparse VM Delta in Reports**: Structured JSON (`schemaVersion: "1.0"`) and Markdown tables break down `protectedAllocatedBytes` (**Keep**), `needsVerificationAllocatedBytes`, `previewableEstimateAllocatedBytes` (**Not Freed Yet**, `freedBytes: 0`), and `sparseSavingsBytes` (highlighting sparse VM disk savings such as Claude Cowork `rootfs.img`).
- **Defense-in-Depth Path Sanitization & `llms.txt`**: Added opt-in tilde-abbreviated location output (`--include-paths`, strictly stripping `/Users/<account>` prefixes), zero-PII `--anonymize` masking for public issue reports, a root `llms.txt` agent guide, and 7 new unit tests (`240` total tests).

## 0.31.0 (Build 34)

- **3D Glass Visual Identity (`AppIcon.icns` & `WelcomeHero.png`)**: Upgraded the macOS app icon to a 3D translucent emerald-jade & brushed titanium storage matrix (`Resources/AppIcon.icns`) and added a floating transparent 3D frosted glass sculpture (`Resources/WelcomeHero.png`) on the welcome hero stage with gentle sinusoidal levitation and hover perspective tilt.
- **Liquid Glass Surfaces & Ambient Aurora Backdrop**: Upgraded all panels, sidebar navigation, KPI tiles, and buttons with translucent `.ultraThinMaterial` layering, top-lit specular inner glass rims, soft depth shadows, and a dynamic ambient aurora canvas that shifts toward hovered app/category tints.
- **Expressive Motion & Bidirectional Chart Choreography**: Added smooth rolling byte counters (`StorageRollingBytes`), sliding glass selection capsules (`matchedGeometryEffect`) across the sidebar, chart mode picker, and category filters, spring-choreographed stacked bar reveal with bidirectional hover linkage between chart segments and app rows, staggered row cascade animations, and concentric radar pulse rings + progress track shimmer during active scans (all respecting macOS Reduce Motion).

## 0.30.0 (Build 33)

- **Expanded Mainstream AI Tool & Model Cache Discovery (macOS & Windows)**: Added read-only discovery, category breakdown, and leftover checks for **Trae**, **Zed**, **Continue**, **Cline**, **Roo Code**, and **Hugging Face Cache** on macOS (scoping VS Code extension storage strictly to `saoudrizwan.claude-dev` / `rooveterinaryinc.roo-cline` and excluding `~/.cache/huggingface/token` credentials), and expanded Windows read-only inventory from 3 to 11 tools (`Cursor`, `Trae`, `Continue`, `Cline`, `Roo Code`, `Hugging Face Cache`, `Ollama`, `LM Studio`).
- **Interactive Composition Map & Visual Polish**: Upgraded the main scan dashboard with a dual-tile KPI strip (**Protected Data** vs. **Previewable Estimate** explicitly subtitled `"Preview estimate · not freed yet"`), a **By App / By Category** stacked bar switcher with live hover segment dimming and percentage inspection, a 2-column interactive category legend, horizontal category filter pills, and 20 distinct adaptive app color tokens and SF Symbols.
- **Built-In Sanitized Demo Mode (`--demo`)**: Added `DemoStorageReport` and UI toggles (**Load Demo Data** / **Exit Demo**) to render a deterministic 10-app synthetic showcase (~`68.6 GB` under `~/...`) without reading or mutating real disk state, writing local trends, or running background auto-cleanup, routing Demo cleanup previews safely to **Cleanup Practice**.
- **Localization & Unit Test Coverage**: Expanded all 9 built-in locales to `607` verified strings per language and increased the isolated unit test suite to `233` tests.

## 0.29.0 (Build 32)

- **Semantic Version Compatibility Gate**: Upgraded cleanup eligibility from single-build pinning to a triple gate combining verified publisher code signatures (`CFBundleIdentifier` + `Team ID`), same-major-version compatibility at or above the verified baseline, and binary cache format validation (covering ChatGPT / Codex, Claude Desktop, Antigravity IDE, Grok Build, and Ollama local tag removal).
- **Antigravity Footprint Breakdown**: Separated `Antigravity` read-only cache directories from `brain` workspace records and `Antigravity IDE` rules.
- **UI & Navigation Polish**: Grouped advanced utilities into a collapsible sidebar section, refined storage trend name mapping, added on-demand Full Disk Access guidance, and added direct "Reveal in Finder" actions for read-only leftover candidates.
- **Cross-Platform CI**: Added automated macOS universal build/test verification alongside Windows isolated NTFS fixture verification.

## 0.25.0 – 0.28.0

- **Primary Preview Workflow**: Placed **Preview Cleanup** at the top of scan results while keeping running-app caches paused and excluded from previewable reclaim estimates until the target app quits.
- **Expanded Verified Cache Rules**: Added manual preview and identity-verified recovery rules for ChatGPT / Codex `DawnWebGPUCache`, Claude Desktop `GraphiteDawnCache`, and Cursor / Grok Build `Code Cache/js` & `GPUCache`, plus read-only discovery for Devin Desktop / Windsurf and Gemini Desktop network caches.
- **Gemini CLI Session Group Archive**: Added full-UUID parent/subagent ownership verification to archive and restore grouped Gemini CLI transcripts across APFS, HFS+, and exFAT volumes.

## 0.19.0 – 0.24.0

- **Cross-Relaunch Recovery Verification**: Recorded directory, index, and block file identities (`device`, `inode`, size, digest) prior to staging so altered or replaced files are never overwritten or blindly deleted across app restarts.
- **Portable Single-File `.asmarchive` Packages**: Added exclusive single-file archive creation and read-back verification for exFAT external drives, plus batch transfer diagnostics for out-of-space and read-only media.
- **Cowork & Claude Code Attribution**: Separated Claude Cowork VM sparse images from local task data (both marked **Keep**), added Claude Code direct/workflow subagent indexing, fixed macOS Data-volume firmlink project attribution, and added read-only ChatGPT Classic Sparkle update cache detection.

## 0.12.0 – 0.18.0

- **Verified Graphics & Shader Caches**: Added ChatGPT / Codex `GPUCache` and `GraphiteDawnCache` cleanup rules backed by offline Chromium blockfile and index reference validation, plus duplicate Codex session UUID conflict protection.
- **Local Model Management**: Added signature-verified Ollama loopback tag inspection, shared-blob-deducted exclusive reclaim estimation, and LM Studio loaded instance / context length inspection.
- **Gemini CLI Subagents & Batch Export Transfer**: Added Gemini CLI subagent indexing and batch external transfer for up to 32 `ZIP` / uncompressed `ustar` `TAR` exports.

## 0.7.0 – 0.11.0

- **Desktop Storage Toolkit**: Introduced cleanup operation history, project-level storage & session attribution, local storage trends, menu bar disk monitor with opt-in growth alerts, single-rule idle auto-staging, external archive copy/restore, privacy-graded reports (Standard & Anonymized), and the standalone Windows read-only / NTFS practice client.

## 0.1.0 – 0.6.0

- **Foundation**: Built the zero-dependency macOS SwiftUI scanner, `(device, inode)` hard-link deduplication, symlink boundary protection, isolated Cleanup Practice lab, 9-language localization pipeline, three-tier storage review guidance (**Previewable**, **Keep**, **Needs Verification**), and the initial recoverable V8 `Code Cache/js` rule.
