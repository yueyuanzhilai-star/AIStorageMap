#!/bin/bash
set -euo pipefail
umask 077
export LC_ALL=C
unset CDPATH

usage() {
  cat <<'USAGE'
Usage: bash scripts/package-notarized-macos.sh --app PATH.app \
  --identity 'Developer ID Application: NAME (TEAMID)' \
  --notary-profile KEYCHAIN_PROFILE --output NEW_FILE.zip

Signs a staged copy, uploads it to Apple for notarization, and publishes a
ZIP after the signature and stapled ticket have passed validation. A 40-digit
signing identity fingerprint is also accepted. The output directory must exist.
USAGE
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

app_path=
identity=
profile=
output_path=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --app|--identity|--notary-profile|--output)
      [[ -n "${2:-}" && "$2" != --* ]] || fail "$1 requires a value."
      case "$1" in
        --app) app_path=$2 ;;
        --identity) identity=$2 ;;
        --notary-profile) profile=$2 ;;
        --output) output_path=$2 ;;
      esac
      shift 2
      ;;
    *) fail "Unknown option $1. See --help." ;;
  esac
done

[[ -n "$app_path" && -n "$identity" && -n "$profile" && -n "$output_path" ]] || \
  fail 'Specify --app, --identity, --notary-profile, and --output. See --help.'
[[ "$identity" == 'Developer ID Application: '* || "$identity" =~ ^[[:xdigit:]]{40}$ ]] || \
  fail 'Supply a Developer ID Application identity or its 40-digit fingerprint.'
[[ "$app_path" == *.app && -d "$app_path" && ! -L "$app_path" ]] || fail 'Supply a valid input .app bundle.'
[[ "$output_path" == *.zip ]] || fail 'The output must be a .zip path.'

source_app=$(cd -- "$app_path" && pwd -P)
output_dir=$(cd -- "$(dirname -- "$output_path")" && pwd -P) || fail 'The output directory must exist.'
output_path="$output_dir/$(basename -- "$output_path")"
case "$output_dir/" in
  "$source_app/"*) fail 'The output directory must be outside the input app bundle.' ;;
esac
[[ ! -e "$output_path" && ! -L "$output_path" ]] || fail 'The output path already exists.'

staging_dir=
cleanup() {
  if [[ -n "$staging_dir" ]]; then
    rm -rf -- "$staging_dir"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

staging_dir=$(mktemp -d "$output_dir/.ai-storage-map-notarize.XXXXXX")
staged_app="$staging_dir/AI Storage Map.app"
ditto "$source_app" "$staged_app"

plist="$staged_app/Contents/Info.plist"
executable="$staged_app/Contents/MacOS/AIStorageMap"
[[ -f "$plist" && -f "$executable" && -x "$executable" ]] || fail 'The bundle lacks an Info.plist or executable.'
unexpected_item=$(find "$staged_app/Contents" \( -type l -o -name '*.app' -o -name '*.appex' \
  -o -name '*.framework' -o -name '*.xpc' -o -name '*.plugin' -o -name '*.bundle' -o -name '*.dylib' \
  -o -name Frameworks -o -name PlugIns -o -name XPCServices -o -name Helpers -o -name LoginItems \) -print -quit)
[[ -z "$unexpected_item" ]] || fail 'The bundle contains a link or nested code that requires a separate signing workflow.'
unexpected_executable=$(find "$staged_app/Contents/MacOS" -mindepth 1 -maxdepth 1 ! -name AIStorageMap -print -quit)
[[ -z "$unexpected_executable" ]] || fail 'The bundle contains an additional item in Contents/MacOS.'
[[ "$(plutil -extract CFBundleIdentifier raw -expect string -o - "$plist")" == io.aistoragemap.app &&
   "$(plutil -extract CFBundlePackageType raw -expect string -o - "$plist")" == APPL &&
   "$(plutil -extract CFBundleExecutable raw -expect string -o - "$plist")" == AIStorageMap ]] || \
  fail 'The input is not the expected AI Storage Map app bundle.'
[[ "$(file -b "$executable")" == *Mach-O* ]] || fail 'The app executable must be a Mach-O binary.'

verify_signature() {
  # Check the Apple trust anchor and Developer ID Application certificate marker.
  local signature
  codesign --verify --deep --strict \
    '-R=anchor apple generic and identifier "io.aistoragemap.app" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$1" || return 1
  signature=$(codesign --display --verbose=4 "$1" 2>&1) || return 1
  printf '%s\n' "$signature" | awk '
    /flags=.*\(runtime\)/ { runtime = 1 }
    /^Timestamp=./ { timestamp = 1 }
    END { exit !(runtime && timestamp) }
  '
}

printf 'Signing a temporary copy of the app.\n'
codesign --force --options runtime --timestamp --sign "$identity" "$staged_app"
verify_signature "$staged_app" || fail 'The Developer ID signature, Hardened Runtime, or secure timestamp could not be verified.'

submission_zip="$staging_dir/submission.zip"
result_file="$staging_dir/notary-result.json"
ditto -c -k --sequesterRsrc --keepParent "$staged_app" "$submission_zip"
printf 'Submitting the ZIP to Apple and waiting for a decision.\n'
notary_exit=0
xcrun notarytool submit "$submission_zip" --keychain-profile "$profile" --wait --timeout 30m \
  --output-format json --no-progress > "$result_file" || notary_exit=$?
submission_id=$(plutil -extract id raw -expect string -o - "$result_file" 2>/dev/null) || submission_id=unknown
status=$(plutil -extract status raw -expect string -o - "$result_file" 2>/dev/null) || status=unknown
printf 'Apple submission %s returned %s.\n' "$submission_id" "$status"
[[ "$notary_exit" == 0 && "$status" == Accepted ]] || fail 'Apple notarization did not complete with Accepted. No ZIP was published.'

printf 'Stapling and validating the notarization ticket.\n'
xcrun stapler staple "$staged_app"
final_zip="$staging_dir/distribution.zip"
ditto -c -k --sequesterRsrc --keepParent "$staged_app" "$final_zip"
verification_dir="$staging_dir/verification"
ditto -x -k "$final_zip" "$verification_dir"
verified_app="$verification_dir/AI Storage Map.app"
verify_signature "$verified_app" || fail 'The unpacked ZIP failed signature verification.'
xcrun stapler validate "$verified_app"

# link(2) atomically publishes the verified file without replacing another path.
perl -e 'link($ARGV[0], $ARGV[1]) or die "Cannot publish the ZIP: $!\n"' "$final_zip" "$output_path"
printf 'Published %s\n' "$output_path"
