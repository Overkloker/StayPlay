#!/usr/bin/env bash
# Tests for disable-media-keys.sh. Runs on Linux or macOS; needs bash + node.
#   1. Unit tests of the plain-JS core (extracted from the script) under node.
#   2. End-to-end runs of the script against a fake "Application Support"
#      tree, using the hidden STAYPLAY_JS_ENGINE=node hook instead of JXA.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../disable-media-keys.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
check() { # <description> <command...>
  local d="$1"; shift
  if "$@"; then pass=$((pass + 1)); printf '  ok   %s\n' "$d"
  else fail=$((fail + 1)); printf '  FAIL %s\n' "$d"; fi
}

echo "== bash -n"
check "syntax" bash -n "$SCRIPT"
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck" shellcheck -s bash "$SCRIPT"
else
  echo "  skip shellcheck (not installed)"
fi

echo "== unit: core JSON edit"
sed -n '/BEGIN STAYPLAY CORE/,/END STAYPLAY CORE/p' "$SCRIPT" > "$WORK/core.js"
printf '\nmodule.exports = { stayplayEditLocalState };\n' >> "$WORK/core.js"
check "node unit tests" node "$HERE/core.test.js" "$WORK/core.js"

echo "== e2e: fake Application Support"
AS="$WORK/as"
mkdir -p "$AS/Google/Chrome" "$AS/Arc/User Data" "$AS/BraveSoftware/Brave-Browser" "$AS/Microsoft Edge"
printf '%s' '{"browser":{"enabled_labs_experiments":["smooth-scrolling@2","hardware-media-key-handling@1"],"last_redirect_origin":""},"profile":{"info_cache":{}}}' > "$AS/Google/Chrome/Local State"
printf '%s' '{"profile":{"info_cache":{}}}' > "$AS/Arc/User Data/Local State"
printf '%s' '{"browser":{"enabled_labs_experiments":["hardware-media-key-handling@2"]}}' > "$AS/BraveSoftware/Brave-Browser/Local State"
printf '%s' 'not json' > "$AS/Microsoft Edge/Local State"

run() { STAYPLAY_JS_ENGINE=node STAYPLAY_APP_SUPPORT="$AS" NO_COLOR=1 bash "$SCRIPT" "$@" < /dev/null; }
flags() { node -e 'const j=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));console.log(JSON.stringify((j.browser||{}).enabled_labs_experiments||null))' "$1"; }

cp "$AS/Google/Chrome/Local State" "$WORK/chrome.orig"
set +e; out="$(run --dry-run 2>&1)"; rc=$?; set -e
check "dry-run exits 1 because Edge file is invalid" [ $rc -eq 1 ]
check "dry-run leaves Chrome untouched" cmp -s "$WORK/chrome.orig" "$AS/Google/Chrome/Local State"
check "dry-run reports Chrome" grep -q "Google Chrome (dry run)" <<<"$out"

set +e; out="$(run 2>&1)"; rc=$?; set -e
check "disable: Chrome flags" [ "$(flags "$AS/Google/Chrome/Local State")" = '["smooth-scrolling@2","hardware-media-key-handling@2"]' ]
check "disable: Arc list created" [ "$(flags "$AS/Arc/User Data/Local State")" = '["hardware-media-key-handling@2"]' ]
check "disable: Brave already disabled" grep -q "Already disabled" <<<"$out"
check "disable: backup written" cmp -s "$WORK/chrome.orig" "$AS/Google/Chrome/Local State.stayplay.bak"
check "disable: Edge invalid JSON reported, file intact" [ "$(cat "$AS/Microsoft Edge/Local State")" = "not json" ]
check "disable: other keys kept" node -e 'const j=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); process.exit(j.profile && j.browser.last_redirect_origin==="" ? 0 : 1)' "$AS/Google/Chrome/Local State"

set +e; out="$(run --browser arc --revert 2>&1)"; rc=$?; set -e
check "revert arc: exit 0" [ $rc -eq 0 ]
check "revert arc: flag removed" [ "$(flags "$AS/Arc/User Data/Local State")" = '[]' ]
check "revert arc: chrome untouched" [ "$(flags "$AS/Google/Chrome/Local State")" = '["smooth-scrolling@2","hardware-media-key-handling@2"]' ]

set +e; out="$(STAYPLAY_FAKE_RUNNING="Brave Browser" run --browser brave --revert 2>&1)"; rc=$?; set -e
check "running browser without tty/--yes is skipped" grep -q "Skipped" <<<"$out"
check "skipped browser keeps its flag" [ "$(flags "$AS/BraveSoftware/Brave-Browser/Local State")" = '["hardware-media-key-handling@2"]' ]

set +e; run --browser netscape >/dev/null 2>&1; rc=$?; set -e
check "unknown browser exits 2" [ $rc -eq 2 ]
set +e; run --help >/dev/null 2>&1; rc=$?; set -e
check "--help exits 0" [ $rc -eq 0 ]

echo
echo "passed: $pass  failed: $fail"
[ $fail -eq 0 ]
