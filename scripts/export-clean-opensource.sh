#!/bin/bash
set -euo pipefail
umask 022
export LC_ALL=C
unset CDPATH

usage() {
  cat <<'USAGE'
Usage: bash scripts/export-clean-opensource.sh [options]

Exports a brand-new, single-commit, zero-history open-source Git repository
from the current tracked file tree, strips macOS extended attributes (xattr),
runs a multi-layer forensic privacy & secret audit, and prints push commands.

Options:
  --output DIR               Destination folder (must not exist yet).
                             Default: /tmp/ai-storage-map-opensource-YYYYMMDD-HHMMSS
  --github-handle HANDLE     Convenience flag: sets author name to HANDLE and
                             author email to HANDLE@users.noreply.github.com
  --author-name NAME         Commit author name (default: "AI Storage Map Contributors")
  --author-email EMAIL       Commit author email (default: "noreply@users.noreply.github.com")
                             Must end with @users.noreply.github.com or @aistoragemap.io
                             unless --allow-personal-email is explicitly set.
  --remote URL               Pre-configure 'origin' remote URL in the exported repo
                             (never pushes automatically).
  --create-zip               Also write a clean <output>.zip source archive beside DIR.
  --allow-dirty              Allow exporting when the source repo has uncommitted changes
                             (still exports strictly from git-tracked file paths).
  --allow-personal-email     Permit a non-noreply --author-email address.
  -h, --help                 Show this help text.
USAGE
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

timestamp="$(date +%Y%m%d-%H%M%S)"
output_dir="/tmp/ai-storage-map-opensource-$timestamp"
author_name="AI Storage Map Contributors"
author_email="noreply@users.noreply.github.com"
github_handle=""
remote_url=""
create_zip=0
allow_dirty=0
allow_personal_email=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --create-zip)
      create_zip=1
      shift
      ;;
    --allow-dirty)
      allow_dirty=1
      shift
      ;;
    --allow-personal-email)
      allow_personal_email=1
      shift
      ;;
    --output|--github-handle|--author-name|--author-email|--remote)
      [[ -n "${2:-}" && "$2" != --* ]] || fail "$1 requires a value."
      case "$1" in
        --output) output_dir="$2" ;;
        --github-handle)
          github_handle="$2"
          author_name="$2"
          author_email="${2}@users.noreply.github.com"
          ;;
        --author-name) author_name="$2" ;;
        --author-email) author_email="$2" ;;
        --remote) remote_url="$2" ;;
      esac
      shift 2
      ;;
    *)
      fail "Unknown option: $1 (see --help)"
      ;;
  esac
done

[[ ! -e "$output_dir" && ! -L "$output_dir" ]] || fail "Output path already exists: $output_dir"

if [[ "$allow_personal_email" -eq 0 ]]; then
  case "$author_email" in
    *@users.noreply.github.com|*@aistoragemap.io) ;;
    *)
      fail "Refusing non-noreply author email '$author_email'. Use ID+HANDLE@users.noreply.github.com (or pass --allow-personal-email)."
      ;;
  esac
fi

repo_dir="$(cd "$(dirname "$0")/.." && pwd -P)"

# Gate 1: Working tree cleanliness check
if [[ "$allow_dirty" -eq 0 ]]; then
  dirty_status="$(git -C "$repo_dir" status --porcelain)"
  if [[ -n "$dirty_status" ]]; then
    fail "Source repository has uncommitted changes. Commit or stash them first, or pass --allow-dirty."
  fi
fi

# Gate 2: 9-language localization table integrity check
python3 "$repo_dir/scripts/check-localizations.py" >/dev/null

cleanup_on_failure=1
cleanup() {
  if [[ "$cleanup_on_failure" -eq 1 && -n "${output_abs:-}" && -d "${output_abs:-}" ]]; then
    rm -rf -- "$output_abs"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$output_dir"
output_abs="$(cd "$output_dir" && pwd -P)"

case "$output_abs/" in
  "$repo_dir/"*)
    fail "Output directory must be outside the source repository: $output_abs"
    ;;
esac

# Gate 3 & 4: Copy strictly git-tracked files without macOS extended attributes (xattr), enforcing < 50 MiB per file
cp_flags=(-p)
if [[ "$(uname -s)" == "Darwin" ]]; then
  cp_flags=(-p -X)
fi

exported_count=0
while IFS= read -r -d '' rel_path; do
  case "$rel_path" in
    PROJECT_CONTEXT.md|AGENTS.md|CLAUDE.md|STATE.md|.DS_Store|*.xcuserstate|dist/*|.build/*|.swiftpm/*)
      continue
      ;;
  esac
  src="$repo_dir/$rel_path"
  [[ -e "$src" && ! -L "$src" ]] || continue
  size_bytes="$(wc -c < "$src" | tr -d ' ')"
  if (( size_bytes >= 52428800 )); then
    fail "Tracked file exceeds 50 MiB limit: $rel_path ($size_bytes bytes)"
  fi
  mkdir -p "$output_abs/$(dirname "$rel_path")"
  cp "${cp_flags[@]}" "$src" "$output_abs/$rel_path"
  exported_count=$((exported_count + 1))
done < <(git -C "$repo_dir" ls-files -z)

(( exported_count > 0 )) || fail "No tracked files were exported."

# Gate 5: Deep forensic privacy, binary chunk, URL allowlist, and secret audit on exported files
python3 - "$output_abs" "$remote_url" "$github_handle" "$allow_personal_email" "$author_email" << 'PYEOF'
import base64
import os
import re
import sys

root, remote_url, github_handle, allow_personal_str, author_email = sys.argv[1:6]
allow_personal = allow_personal_str == "1"

allowed_gh_owners = {
    "electron",
    "chromium",
    "google-gemini",
    "webkit",
    "sparkle-project",
    "ollama",
    "openai",
    "anthropics",
    "romainsimon",
    "portseif",
    "emergetools",
    "userunknownfactor",
    "microsoft",
}
if github_handle:
    allowed_gh_owners.add(github_handle.lower())
if remote_url:
    m = re.search(r"github\.com[:/]([^/\s]+)", remote_url, re.I)
    if m:
        allowed_gh_owners.add(m.group(1).lower())

user_path_re = re.compile(
    r"(/Users/(?!demo\b|example\b|Shared\b)[A-Za-z0-9._-]+|"
    r"C:\\Users\\(?!demo\b|example\b|Public\b|Default\b)[A-Za-z0-9._-]+)"
)
email_re = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
gh_url_re = re.compile(r"https?://github\.com/([A-Za-z0-9_.-]+)(?:/[^\s)\"'>`]*)?", re.I)
secret_re = re.compile(
    r"(sk-[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|"
    r"github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{16,}|"
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----)"
)
b64_re = re.compile(r"[A-Za-z0-9+/]{80,}={0,2}")
png_meta_chunks = (b"tEXt", b"iTXt", b"zTXt", b"eXIf", b"c2pa", b"caBX", b"XMP ")

def email_ok(addr: str) -> bool:
    low = addr.lower()
    if low.endswith(("@users.noreply.github.com", "@aistoragemap.io", "@example.com")):
        return True
    if allow_personal and low == author_email.lower():
        return True
    return False

issues = []
max_bytes = 0
max_rel = ""
total_files = 0

for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = [d for d in sorted(dirnames) if d != ".git"]
    for fname in sorted(filenames):
        fpath = os.path.join(dirpath, fname)
        rel = os.path.relpath(fpath, root)
        total_files += 1
        size = os.lstat(fpath).st_size
        if size > max_bytes:
            max_bytes = size
            max_rel = rel

        with open(fpath, "rb") as f:
            raw = f.read()

        if rel.lower().endswith((".png", ".icns")):
            for marker in png_meta_chunks:
                if marker in raw:
                    issues.append(f"BINARY_METADATA ({marker.decode('latin1').strip()}): {rel}")
            continue

        if rel.lower().endswith((".zip", ".dmg")):
            continue

        text = raw.decode("utf-8", errors="replace")
        for lineno, line in enumerate(text.splitlines(), 1):
            for pm in user_path_re.finditer(line):
                issues.append(f"HOST_USER_PATH {rel}:{lineno}: {pm.group(0)}")
            for sm in secret_re.finditer(line):
                issues.append(f"SECRET_TOKEN {rel}:{lineno}: {sm.group(0)[:12]}...")
            for em in email_re.findall(line):
                if not email_ok(em):
                    issues.append(f"NON_PUBLIC_EMAIL {rel}:{lineno}: {em}")
            for gm in gh_url_re.finditer(line):
                owner = gm.group(1).lower()
                if owner not in allowed_gh_owners:
                    issues.append(f"UNAPPROVED_GITHUB_URL {rel}:{lineno}: {gm.group(0)}")

        for token in b64_re.findall(text):
            try:
                decoded = base64.b64decode(token).decode("utf-8", errors="ignore")
            except Exception:
                continue
            if user_path_re.search(decoded) or secret_re.search(decoded):
                issues.append(f"BASE64_EMBEDDED_PRIVATE_DATA {rel}")

if issues:
    sys.stderr.write("Forensic open-source preflight FAILED:\n")
    for item in issues[:25]:
        sys.stderr.write(f"  - {item}\n")
    sys.exit(1)

print(f"FORENSIC_AUDIT_OK files={total_files} max_file={max_rel} ({max_bytes} bytes)")
PYEOF

# Gate 6: Initialize brand-new single-commit repository with zero legacy history
version="$(plutil -extract CFBundleShortVersionString raw -expect string -o - "$output_abs/Resources/Info.plist" 2>/dev/null || printf '0.31.0')"

git -C "$output_abs" init -b main >/dev/null
git -C "$output_abs" config --local user.name "$author_name"
git -C "$output_abs" config --local user.email "$author_email"
git -C "$output_abs" config --local core.autocrlf false
git -C "$output_abs" add -A

GIT_AUTHOR_NAME="$author_name" \
GIT_AUTHOR_EMAIL="$author_email" \
GIT_COMMITTER_NAME="$author_name" \
GIT_COMMITTER_EMAIL="$author_email" \
git -C "$output_abs" commit -m "Initial open-source release of AI Storage Map v${version}" >/dev/null

commit_count="$(git -C "$output_abs" rev-list --count HEAD | tr -d ' ')"
[[ "$commit_count" == "1" ]] || fail "Expected exactly 1 root commit, got $commit_count"
commit_sha="$(git -C "$output_abs" rev-parse --short HEAD)"

if [[ -n "$remote_url" ]]; then
  git -C "$output_abs" remote add origin "$remote_url"
fi

zip_path=""
if [[ "$create_zip" -eq 1 ]]; then
  zip_path="${output_abs}.zip"
  [[ ! -e "$zip_path" ]] || fail "ZIP output path already exists: $zip_path"
  ditto -c -k --norsrc --noextattr --keepParent "$output_abs" "$zip_path"
fi

cleanup_on_failure=0

cat <<EOF
================================================================
AI Storage Map — Clean Open-Source Snapshot Ready
================================================================
Export Path   : $output_abs
Version       : v$version
Root Commit   : $commit_sha (total commits in history: $commit_count)
Commit Author : $author_name <$author_email>
Files Exported: $exported_count (xattr stripped, <50 MiB, forensic audit PASS)
EOF

if [[ -n "$remote_url" ]]; then
  printf 'Remote origin : %s (not pushed yet)\n' "$remote_url"
fi
if [[ -n "$zip_path" ]]; then
  printf 'Source ZIP    : %s\n' "$zip_path"
fi

cat <<EOF

Next steps when you are ready to publish:
  1. Inspect the single-commit history & run tests in the clean snapshot:
     cd "$output_abs"
     git log --stat
     swift test

  2. Create a NEW empty public repository on GitHub (do NOT flip the old repo to Public), then push:
EOF

if [[ -n "$remote_url" ]]; then
  cat <<EOF
     git -C "$output_abs" push -u origin main
EOF
else
  cat <<EOF
     git -C "$output_abs" remote add origin <YOUR_NEW_PUBLIC_REPO_URL>
     git -C "$output_abs" push -u origin main
EOF
fi
