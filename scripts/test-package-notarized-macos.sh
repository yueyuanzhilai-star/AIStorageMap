#!/bin/bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd -P)
script="$project_dir/scripts/package-notarized-macos.sh"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/ai-storage-map-notarize-test.XXXXXX")
trap 'rm -rf -- "$test_dir"' EXIT
app="$test_dir/Fixture.app"
mkdir -p "$test_dir/bin" "$test_dir/output" "$app/Contents/MacOS"
cp /usr/bin/true "$app/Contents/MacOS/AIStorageMap"
cp "$project_dir/Resources/Info.plist" "$app/Contents/Info.plist"

cat > "$test_dir/bin/codesign" <<'STUB'
#!/bin/bash
set -euo pipefail
app=${!#}
case "$1" in
  --force)
    [[ "$app" == */.ai-storage-map-notarize.*/AI\ Storage\ Map.app ]] || exit 2
    [[ "$*" == *'--options runtime --timestamp --sign Developer ID Application: Fixture (TEAMTEST01)'* ]] || exit 2
    printf 'signed\n' > "$app/Contents/SignedFixture"
    ;;
  --verify)
    [[ -f "$app/Contents/SignedFixture" && "$CASE" != invalid-signature ]]
    ;;
  --display)
    if [[ "$CASE" != missing-runtime ]]; then
      printf 'CodeDirectory flags=0x10000(runtime)\n' >&2
    fi
    printf 'Timestamp=Jan 1, 2030\n' >&2
    ;;
  *) exit 2 ;;
esac
STUB

cat > "$test_dir/bin/xcrun" <<'STUB'
#!/bin/bash
set -euo pipefail
printf '%s %s\n' "$1" "$2" >> "$NOTARY_CALLS"
case "$1 $2" in
  'notarytool submit')
    [[ -s "$3" && "$4" == --keychain-profile && "$5" == fixture-profile && "$6" == --wait ]] || exit 2
    case "$CASE" in
      rejected) status=Invalid ;;
      malformed-result) printf 'Invalid JSON\n'; exit 0 ;;
      *) status=Accepted ;;
    esac
    printf '{"status":"%s","id":"2efe2717-52ef-43a5-96dc-0797e4ca1041"}\n' "$status"
    [[ "$CASE" != command-failed ]]
    ;;
  'stapler staple')
    [[ "$CASE" != staple-failed ]] || exit 2
    printf 'stapled\n' > "$3/Contents/StapledFixture"
    ;;
  'stapler validate')
    [[ "$3" == */verification/AI\ Storage\ Map.app && -f "$3/Contents/StapledFixture" ]] || exit 2
    [[ "$CASE" != ticket-failed ]] || exit 2
    if [[ "$CASE" == output-race ]]; then
      mkdir "$OUTPUT_PATH"
    fi
    ;;
  *) exit 2 ;;
esac
STUB

chmod +x "$test_dir/bin/codesign" "$test_dir/bin/xcrun"
export PATH="$test_dir/bin:$PATH"
export NOTARY_CALLS="$test_dir/notary-calls"
common_args=(--app "$app" --identity 'Developer ID Application: Fixture (TEAMTEST01)' --notary-profile fixture-profile)

assert_fixture_untouched() {
  [[ ! -e "$app/Contents/SignedFixture" && ! -e "$app/Contents/StapledFixture" ]] || exit 1
  [[ -z "$(find "$test_dir/output" -maxdepth 1 -name '.ai-storage-map-notarize.*' -print -quit)" ]] || exit 1
}

assert_fails() {
  local scenario=$1
  export CASE=$scenario OUTPUT_PATH="$test_dir/output/$scenario.zip"
  : > "$NOTARY_CALLS"
  if bash "$script" "${common_args[@]}" --output "$OUTPUT_PATH" > "$test_dir/log" 2>&1; then
    printf 'Unexpected success in %s\n' "$scenario" >&2
    exit 1
  fi
  assert_fixture_untouched
}

bash "$script" --help | grep -q -- '--notary-profile'
export CASE=success OUTPUT_PATH="$test_dir/output/AI Storage Map.zip"
bash "$script" "${common_args[@]}" --output "$OUTPUT_PATH"
ditto -x -k "$OUTPUT_PATH" "$test_dir/unpacked"
[[ -f "$test_dir/unpacked/AI Storage Map.app/Contents/StapledFixture" ]] || exit 1
assert_fixture_untouched

printf 'Keep this file\n' > "$test_dir/output/already-exists.zip"
assert_fails already-exists
[[ "$(cat "$OUTPUT_PATH")" == 'Keep this file' && ! -s "$NOTARY_CALLS" ]] || exit 1

for scenario in invalid-signature missing-runtime; do
  assert_fails "$scenario"
  [[ ! -e "$OUTPUT_PATH" && ! -s "$NOTARY_CALLS" ]] || exit 1
done

for scenario in rejected malformed-result command-failed; do
  assert_fails "$scenario"
  [[ ! -e "$OUTPUT_PATH" && "$(cat "$NOTARY_CALLS")" == 'notarytool submit' ]] || exit 1
done

for scenario in staple-failed ticket-failed; do
  assert_fails "$scenario"
  [[ ! -e "$OUTPUT_PATH" ]] || exit 1
done

assert_fails output-race
[[ -d "$OUTPUT_PATH" && -z "$(ls -A "$OUTPUT_PATH")" ]] || exit 1

cp /usr/bin/true "$app/Contents/MacOS/AnotherExecutable"
assert_fails nested-code
[[ ! -e "$OUTPUT_PATH" && ! -s "$NOTARY_CALLS" ]] || exit 1
rm "$app/Contents/MacOS/AnotherExecutable"

plutil -replace CFBundleIdentifier -string unrelated.app "$app/Contents/Info.plist"
assert_fails wrong-app
[[ ! -e "$OUTPUT_PATH" && ! -s "$NOTARY_CALLS" ]] || exit 1
printf 'Notarized packaging fixtures passed.\n'
