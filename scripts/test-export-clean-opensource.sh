#!/bin/bash
set -euo pipefail
export LC_ALL=C

repo_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
script_path="$repo_dir/scripts/export-clean-opensource.sh"
chmod +x "$script_path"

sandbox_root="$(mktemp -d "${TMPDIR:-/tmp}/aism-export-test.XXXXXX")"
cleanup() {
  rm -rf -- "$sandbox_root"
}
trap cleanup EXIT

fail() {
  printf 'Test failed: %s\n' "$*" >&2
  exit 1
}

bare_remote="$sandbox_root/public-origin.git"
git init --bare "$bare_remote" >/dev/null

# 1. Happy-path export from the real repository (--allow-dirty so test runs both pre- and post-commit)
clean_out="$sandbox_root/clean-repo"
bash "$script_path" \
  --output "$clean_out" \
  --github-handle "example-maintainer" \
  --remote "$bare_remote" \
  --create-zip \
  --allow-dirty >/dev/null

[[ -d "$clean_out/.git" ]] || fail "Missing .git in exported snapshot"
[[ -f "${clean_out}.zip" ]] || fail "Missing source ZIP archive"
[[ ! -e "$clean_out/PROJECT_CONTEXT.md" ]] || fail "PROJECT_CONTEXT.md must never be exported"
[[ ! -e "$clean_out/dist" ]] || fail "dist/ must never be exported"
[[ "$(git -C "$clean_out" rev-list --count HEAD)" == "1" ]] || fail "Exported repo must have exactly 1 commit"
[[ "$(git -C "$clean_out" log -1 --format='%an <%ae>')" == "example-maintainer <example-maintainer@users.noreply.github.com>" ]] || \
  fail "Unexpected author identity in exported commit"
[[ "$(git -C "$clean_out" remote get-url origin)" == "$bare_remote" ]] || \
  fail "Remote origin URL mismatch"

# Verify pushing the clean 1-commit repo to the bare remote works cleanly
git -C "$clean_out" push -u origin main >/dev/null 2>&1
[[ "$(git -C "$bare_remote" rev-list --count main)" == "1" ]] || fail "Bare remote must have exactly 1 commit"

# 2. Negative gate: non-noreply personal/corporate email must be rejected by default
bad_email="realname""@""corp-domain.invalid"
if bash "$script_path" \
  --output "$sandbox_root/bad-email" \
  --author-email "$bad_email" \
  --allow-dirty >/dev/null 2>&1; then
  fail "Non-noreply email should have been rejected"
fi
[[ ! -e "$sandbox_root/bad-email" ]] || fail "Failed export must not leave partial output"

# 3. Negative gate: injected host user path or secret token must be caught & rolled back
fixture_repo="$sandbox_root/fixture-src"
cp -R "$clean_out" "$fixture_repo"
leaked_path="/Users/""privateperson/Desktop/secret.txt"
printf '\nLeaked path: %s\n' "$leaked_path" >> "$fixture_repo/README.md"
git -C "$fixture_repo" add README.md
git -C "$fixture_repo" commit -m "inject leak" >/dev/null

if bash "$fixture_repo/scripts/export-clean-opensource.sh" \
  --output "$sandbox_root/leaked-export" >/dev/null 2>&1; then
  fail "Host user path leak should have been rejected by forensic audit"
fi
[[ ! -e "$sandbox_root/leaked-export" ]] || fail "Failed forensic audit must clean up output directory"

printf 'Clean open-source export tests passed.\n'
