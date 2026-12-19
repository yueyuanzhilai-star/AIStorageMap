#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
scratch_dir="$project_dir/.build"
app_dir="$project_dir/dist/AI Storage Map.app"
export CLANG_MODULE_CACHE_PATH="$scratch_dir/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch_dir/manifest-module-cache"
build_flags=(
  --package-path "$project_dir"
  --scratch-path "$scratch_dir"
  --cache-path "$scratch_dir/cache"
  --manifest-cache local
  --build-system native
  --configuration release
)

built_binary=""
build_log="$(mktemp "${TMPDIR:-/tmp}/ai-storage-map-build.XXXXXX")"
cleanup_tmp=""
cleanup() {
  rm -f "$build_log"
  if [[ -n "$cleanup_tmp" && -d "$cleanup_tmp" ]]; then
    rm -rf "$cleanup_tmp"
  fi
}
trap cleanup EXIT

if xcrun swift build "${build_flags[@]}" "$@" --product AIStorageMap >"$build_log" 2>&1; then
  bin_dir="$(xcrun swift build "${build_flags[@]}" "$@" --show-bin-path)"
  built_binary="$bin_dir/AIStorageMap"
elif grep -Eq "SwiftUIMacros|sandbox_apply: Operation not permitted" "$build_log"; then
  # CommandLineTools-only or nested-sandbox fallback when SwiftPM manifest sandboxing or SwiftUIMacros is unavailable.
  cleanup_tmp="$(mktemp -d "${TMPDIR:-/tmp}/ai-storage-map-clt.XXXXXX")"
  python3 - "$project_dir" "$cleanup_tmp" <<'PY'
import glob, os, re, subprocess, sys

project_dir, work_dir = sys.argv[1], sys.argv[2]
src_dir = os.path.join(work_dir, "app_src")
os.makedirs(src_dir, exist_ok=True)

shim = """import SwiftUI

@propertyWrapper
struct StorageViewState<Value>: DynamicProperty {
    private var storage: SwiftUI.State<Value>
    init(wrappedValue value: Value) { self.storage = SwiftUI.State(initialValue: value) }
    init(initialValue value: Value) { self.storage = SwiftUI.State(initialValue: value) }
    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }
    var projectedValue: Binding<Value> { storage.projectedValue }
}

extension StorageViewState where Value: ExpressibleByNilLiteral {
    init() { self.storage = SwiftUI.State(initialValue: nil) }
}
"""
with open(os.path.join(src_dir, "StorageViewStateShim.swift"), "w", encoding="utf-8") as handle:
    handle.write(shim)

for path in sorted(glob.glob(os.path.join(project_dir, "Sources/StorageMapApp/*.swift"))):
    with open(path, "r", encoding="utf-8") as handle:
        content = handle.read()
    content = re.sub(r"@State\b", "@StorageViewState", content)
    content = re.sub(r"\bState\((initialValue|wrappedValue):", r"StorageViewState(\1:", content)
    with open(os.path.join(src_dir, os.path.basename(path)), "w", encoding="utf-8") as handle:
        handle.write(content)

core_files = sorted(glob.glob(os.path.join(project_dir, "Sources/StorageCore/*.swift")))
app_files = sorted(glob.glob(os.path.join(src_dir, "*.swift")))
slices = []

for arch in ("arm64", "x86_64"):
    arch_dir = os.path.join(work_dir, arch)
    os.makedirs(arch_dir, exist_ok=True)
    target = f"{arch}-apple-macos13.0"
    subprocess.run([
        "xcrun", "swiftc", "-O", "-warnings-as-errors", "-target", target,
        "-emit-module", "-emit-library", "-static", "-module-name", "StorageCore",
        *core_files,
        "-emit-module-path", os.path.join(arch_dir, "StorageCore.swiftmodule"),
        "-o", os.path.join(arch_dir, "libStorageCore.a"),
    ], check=True)
    slice_bin = os.path.join(arch_dir, "AIStorageMap")
    subprocess.run([
        "xcrun", "swiftc", "-O", "-warnings-as-errors", "-target", target,
        "-parse-as-library", "-module-name", "AIStorageMap",
        "-I", arch_dir,
        *app_files, os.path.join(arch_dir, "libStorageCore.a"),
        "-o", slice_bin,
    ], check=True)
    slices.append(slice_bin)

universal_bin = os.path.join(work_dir, "AIStorageMap")
subprocess.run(["lipo", "-create", *slices, "-output", universal_bin], check=True)
PY
  built_binary="$cleanup_tmp/AIStorageMap"
else
  cat "$build_log" >&2
  exit 1
fi

mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
install -m 755 "$built_binary" "$app_dir/Contents/MacOS/AIStorageMap"
install -m 644 "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
install -m 644 "$project_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
if [[ -f "$project_dir/Resources/WelcomeHero.png" ]]; then
  install -m 644 "$project_dir/Resources/WelcomeHero.png" "$app_dir/Contents/Resources/WelcomeHero.png"
fi
for localization in "$project_dir"/Resources/*.lproj; do
  folder="$(basename "$localization")"
  plutil -lint "$localization/Localizable.strings" >/dev/null
  install -d "$app_dir/Contents/Resources/$folder"
  install -m 644 "$localization/Localizable.strings" "$app_dir/Contents/Resources/$folder/Localizable.strings"
done
plutil -lint "$app_dir/Contents/Info.plist" >/dev/null
codesign --force --sign - "$app_dir"
codesign --verify --strict "$app_dir"
printf '%s\n' "$app_dir"
