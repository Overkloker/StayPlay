#!/usr/bin/env bash
#
# StayPlay — disable-media-keys.sh
#
# Turns off Chromium's "Hardware Media Key Handling" flag in every installed
# Chromium-based browser (Chrome, Chrome Beta/Canary, Arc, Edge, Brave,
# Vivaldi, Opera), so the browser stops registering itself as a Now Playing
# media source and stops competing with your music player.
#
# This is exactly what you would do by hand in chrome://flags:
#   "Hardware Media Key Handling" -> Disabled -> Relaunch
#
# Usage:
#   ./scripts/disable-media-keys.sh                 # disable in all browsers
#   ./scripts/disable-media-keys.sh --revert        # restore browser default
#   ./scripts/disable-media-keys.sh --dry-run       # show what would change
#   ./scripts/disable-media-keys.sh --browser arc   # only one browser
#   curl -fsSL <raw-url>/scripts/disable-media-keys.sh | bash
#   curl -fsSL <raw-url>/scripts/disable-media-keys.sh | bash -s -- --revert
#
# Safe by design:
#   * Only touches the "browser.enabled_labs_experiments" list in each
#     browser's "Local State" file. Nothing else is modified.
#   * Makes a backup next to it: "Local State.stayplay.bak".
#   * A running browser is asked to quit gracefully first (it would otherwise
#     overwrite the file on exit), then re-opened afterwards.
#   * No network access, no sudo, no dependencies: uses only bash and
#     macOS's built-in JavaScript for Automation (osascript -l JavaScript).
#
# Compatible with macOS's stock /bin/bash 3.2 and safe to pipe into bash
# from zsh.

set -euo pipefail

VERSION="1.0.0"
FLAG_NAME="hardware-media-key-handling"
# Chromium flag option index: 0 = Default, 1 = Enabled, 2 = Disabled
FLAG_DISABLED="${FLAG_NAME}@2"

MODE="disable"      # disable | revert
DRY_RUN=0
ASSUME_YES=0
REOPEN=1
ONLY_BROWSER=""

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m'; C_MAGENTA=$'\033[35m'
else
  C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GREEN=""; C_YELLOW=""
  C_BLUE=""; C_MAGENTA=""
fi

say()   { printf '%s\n' "$*"; }
info()  { printf '%s\n' "  ${C_BLUE}›${C_RESET} $*"; }
ok()    { printf '%s\n' "  ${C_GREEN}✓${C_RESET} $*"; }
warn()  { printf '%s\n' "  ${C_YELLOW}!${C_RESET} $*"; }
err()   { printf '%s\n' "  ${C_RED}✗${C_RESET} $*" >&2; }
skip()  { printf '%s\n' "  ${C_DIM}–${C_RESET} ${C_DIM}$*${C_RESET}"; }
title() { printf '\n%s\n' "${C_BOLD}$*${C_RESET}"; }

usage() {
  cat <<EOF
${C_BOLD}StayPlay · disable-media-keys.sh${C_RESET} v${VERSION}

Disables Chromium's "Hardware Media Key Handling" flag so Chrome, Arc,
Edge, Brave, Vivaldi and Opera stop grabbing Play/Pause from your player.

${C_BOLD}Usage${C_RESET}
  disable-media-keys.sh [options]

${C_BOLD}Options${C_RESET}
  --revert            Remove StayPlay's override (flag back to "Default")
  --dry-run           Show what would change; modify nothing, quit nothing
  --browser <name>    Only this browser. One of:
                        chrome, chrome-beta, chrome-canary, arc, edge,
                        brave, vivaldi, opera
  -y, --yes           Quit running browsers without asking
  --no-reopen         Don't re-open browsers that were quit
  -h, --help          Show this help
  -v, --version       Show version

${C_BOLD}Examples${C_RESET}
  ./scripts/disable-media-keys.sh
  ./scripts/disable-media-keys.sh --browser arc --dry-run
  curl -fsSL https://raw.githubusercontent.com/Overkloker/StayPlay/main/scripts/disable-media-keys.sh | bash
  curl -fsSL https://raw.githubusercontent.com/Overkloker/StayPlay/main/scripts/disable-media-keys.sh | bash -s -- --revert

Safari has no equivalent switch; StayPlay's key interception still covers
keyboard media keys there.
EOF
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --revert)     MODE="revert" ;;
    --dry-run|-n) DRY_RUN=1 ;;
    --yes|-y)     ASSUME_YES=1 ;;
    --no-reopen)  REOPEN=0 ;;
    --browser|-b)
      if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
        err "--browser needs a name (e.g. --browser chrome)"; exit 2
      fi
      ONLY_BROWSER="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"; shift ;;
    --browser=*)
      ONLY_BROWSER="$(printf '%s' "${1#*=}" | tr '[:upper:]' '[:lower:]')" ;;
    -h|--help)    usage; exit 0 ;;
    -v|--version) say "$VERSION"; exit 0 ;;
    *) err "Unknown option: $1"; say "Run with --help for usage."; exit 2 ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
# Browser table (bash 3.2: no associative arrays, so one record per line)
#   key | display name | bundle id | process name | Local State path (rel. to
#   ~/Library/Application Support)
# ---------------------------------------------------------------------------
BROWSERS="chrome|Google Chrome|com.google.Chrome|Google Chrome|Google/Chrome/Local State
chrome-beta|Google Chrome Beta|com.google.Chrome.beta|Google Chrome Beta|Google/Chrome Beta/Local State
chrome-canary|Google Chrome Canary|com.google.Chrome.canary|Google Chrome Canary|Google/Chrome Canary/Local State
arc|Arc|company.thebrowser.Browser|Arc|Arc/User Data/Local State
edge|Microsoft Edge|com.microsoft.edgemac|Microsoft Edge|Microsoft Edge/Local State
brave|Brave Browser|com.brave.Browser|Brave Browser|BraveSoftware/Brave-Browser/Local State
vivaldi|Vivaldi|com.vivaldi.Vivaldi|Vivaldi|Vivaldi/Local State
opera|Opera|com.operasoftware.Opera|Opera|com.operasoftware.Opera/Local State"

if [ -n "$ONLY_BROWSER" ]; then
  KNOWN_KEYS="$(printf '%s\n' "$BROWSERS" | cut -d'|' -f1)"
  if ! grep -qx -- "$ONLY_BROWSER" <<<"$KNOWN_KEYS"; then
    err "Unknown browser: $ONLY_BROWSER"
    say "  Known: $(tr '\n' ' ' <<<"$KNOWN_KEYS")"
    exit 2
  fi
fi

APP_SUPPORT="${STAYPLAY_APP_SUPPORT:-$HOME/Library/Application Support}"

# Hidden test hook: STAYPLAY_JS_ENGINE=node lets CI exercise the JSON logic
# on Linux. On a Mac the default (osascript / JXA) is always used.
JS_ENGINE="${STAYPLAY_JS_ENGINE:-osascript}"

if [ "$(uname -s)" != "Darwin" ] && [ "$JS_ENGINE" = "osascript" ]; then
  err "This script is for macOS only."
  exit 1
fi

if [ "$JS_ENGINE" = "osascript" ] && ! command -v osascript >/dev/null 2>&1; then
  err "osascript not found (it ships with every macOS install)."
  exit 1
fi

# ---------------------------------------------------------------------------
# JSON editor. The core function is plain JavaScript (no JXA/Node APIs) so
# it can be unit-tested anywhere. The runner at the bottom detects whether
# it is running under Node (tests) or JXA (macOS) for file I/O.
# ---------------------------------------------------------------------------
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stayplay.XXXXXX")"
# shellcheck disable=SC2329  # invoked via trap
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
EDITOR_JS="$TMP_DIR/edit-local-state.js"

cat > "$EDITOR_JS" <<'JS_EOF'
// ---- BEGIN STAYPLAY CORE ----
var STAYPLAY_FLAG = 'hardware-media-key-handling';

/**
 * Edit a Chromium "Local State" JSON document.
 * @param {string} text  Raw file contents.
 * @param {string} mode  'disable' (force flag to Disabled) or 'revert'
 *                       (remove the flag entry so the browser default applies).
 * @returns {{changed: boolean, text: string, before: string[], after: string[]}}
 */
function stayplayEditLocalState(text, mode) {
  if (mode !== 'disable' && mode !== 'revert') {
    throw new Error('mode must be "disable" or "revert"');
  }
  var data = JSON.parse(text);
  if (data === null || typeof data !== 'object' || Array.isArray(data)) {
    throw new Error('Local State is not a JSON object');
  }

  var browser = data.browser;
  var hasBrowser = browser !== null && typeof browser === 'object' && !Array.isArray(browser);
  var list = hasBrowser && Array.isArray(browser.enabled_labs_experiments)
    ? browser.enabled_labs_experiments
    : null;

  // Nothing to revert if the list never existed.
  if (mode === 'revert' && list === null) {
    return { changed: false, text: text, before: [], after: [] };
  }

  var before = list ? list.slice() : [];
  var after = before.filter(function (entry) {
    return !(typeof entry === 'string' &&
      (entry === STAYPLAY_FLAG || entry.indexOf(STAYPLAY_FLAG + '@') === 0));
  });
  if (mode === 'disable') after.push(STAYPLAY_FLAG + '@2');

  var changed = JSON.stringify(before) !== JSON.stringify(after) || list === null;
  if (!changed) return { changed: false, text: text, before: before, after: after };

  if (!hasBrowser) data.browser = {};
  data.browser.enabled_labs_experiments = after;
  // Chromium writes Local State compactly; keep the same style.
  return { changed: true, text: JSON.stringify(data), before: before, after: after };
}
// ---- END STAYPLAY CORE ----

// Runner. argv: <path> <mode> <dryRun 0|1>
// Prints one line: "changed" | "unchanged" | "error: <message>"
function stayplayMain(argv, readFile, writeFile) {
  try {
    var path = argv[0], mode = argv[1], dry = argv[2] === '1';
    var result = stayplayEditLocalState(readFile(path), mode);
    if (result.changed && !dry) writeFile(path, result.text);
    return result.changed ? 'changed' : 'unchanged';
  } catch (e) {
    return 'error: ' + (e && e.message ? e.message : String(e));
  }
}

// JXA entry point (osascript -l JavaScript file.js args...)
function run(argv) {
  ObjC.import('Foundation');
  function readFile(p) {
    var err = $();
    var s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, err);
    if (!s || s.isNil()) throw new Error('cannot read ' + p);
    return ObjC.unwrap(s);
  }
  function writeFile(p, t) {
    var ok = $(t).writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null);
    if (!ok) throw new Error('cannot write ' + p);
  }
  return stayplayMain(argv, readFile, writeFile);
}

// Node entry point (tests only)
if (typeof process !== 'undefined' && process.versions && process.versions.node &&
    typeof require === 'function' && require.main === module) {
  var fs = require('fs');
  console.log(stayplayMain(process.argv.slice(2),
    function (p) { return fs.readFileSync(p, 'utf8'); },
    function (p, t) { var tmp = p + '.stayplay-tmp'; fs.writeFileSync(tmp, t); fs.renameSync(tmp, p); }));
}
JS_EOF

edit_local_state() { # <path> <mode> <dry 0|1>
  if [ "$JS_ENGINE" = "node" ]; then
    node "$EDITOR_JS" "$1" "$2" "$3" < /dev/null
  else
    osascript -l JavaScript "$EDITOR_JS" "$1" "$2" "$3" < /dev/null
  fi
}

# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------
is_running() { # <process name>
  [ "$JS_ENGINE" = "node" ] && [ -n "${STAYPLAY_FAKE_RUNNING:-}" ] && {
    case ",${STAYPLAY_FAKE_RUNNING}," in *",$1,"*) return 0 ;; esac
  }
  command -v pgrep >/dev/null 2>&1 || return 1
  # macOS truncates process names to 16 chars, so also match the bundle path.
  pgrep -x "$1" >/dev/null 2>&1 && return 0
  pgrep -f "/$1.app/Contents/MacOS/$1" >/dev/null 2>&1 && return 0
  return 1
}

can_prompt() { { : < /dev/tty; } 2>/dev/null; }

confirm() { # <question>  — reads from the terminal even when piped (curl | bash)
  [ "$ASSUME_YES" -eq 1 ] && return 0
  if ! can_prompt; then return 1; fi
  local answer=""
  printf '%s' "  ${C_MAGENTA}?${C_RESET} $1 ${C_DIM}[Y/n]${C_RESET} " > /dev/tty
  IFS= read -r answer < /dev/tty || answer="n"
  case "$answer" in ""|y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

quit_browser() { # <bundle id> <process name>  — returns 0 once it has exited
  osascript -e "tell application id \"$1\" to quit" < /dev/null >/dev/null 2>&1 || true
  local i=0
  while [ $i -lt 40 ]; do        # up to ~20 seconds
    is_running "$2" || return 0
    sleep 0.5
    i=$((i + 1))
  done
  return 1
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [ "$MODE" = "disable" ]; then
  ACTION_LABEL="Disable Hardware Media Key Handling"
else
  ACTION_LABEL="Revert Hardware Media Key Handling to browser default"
fi

say ""
say "${C_BOLD}StayPlay${C_RESET} ${C_DIM}· ${ACTION_LABEL}${C_RESET}"
[ "$DRY_RUN" -eq 1 ] && say "${C_YELLOW}Dry run — nothing will be modified.${C_RESET}"

SUMMARY_CHANGED=""
SUMMARY_UNCHANGED=""
SUMMARY_SKIPPED=""
SUMMARY_FAILED=""
TO_REOPEN=""
FOUND=0

add() { # <var name> <value>  — newline-separated list builder
  eval "$1=\"\${$1}\${$1:+
}\$2\""
}

while IFS='|' read -r key name bundle proc rel; do
  [ -z "$key" ] && continue
  if [ -n "$ONLY_BROWSER" ] && [ "$key" != "$ONLY_BROWSER" ]; then continue; fi

  state="$APP_SUPPORT/$rel"
  if [ ! -f "$state" ]; then
    [ -n "$ONLY_BROWSER" ] && { title "$name"; skip "Not installed (or never launched): $state"; }
    continue
  fi
  FOUND=$((FOUND + 1))
  title "$name"
  info "${C_DIM}$state${C_RESET}"

  # Preview first so we never quit a browser for nothing.
  preview="$(edit_local_state "$state" "$MODE" 1 2>&1 || true)"
  case "$preview" in
    unchanged)
      if [ "$MODE" = "disable" ]; then ok "Already disabled — nothing to do."
      else ok "No StayPlay override present — nothing to do."; fi
      add SUMMARY_UNCHANGED "$name"
      continue ;;
    changed) : ;;
    *)
      err "Could not read Local State: ${preview#error: }"
      add SUMMARY_FAILED "$name"
      continue ;;
  esac

  if [ "$DRY_RUN" -eq 1 ]; then
    if [ "$MODE" = "disable" ]; then info "Would set \"$FLAG_DISABLED\" (Disabled)."
    else info "Would remove the \"$FLAG_NAME\" override."; fi
    is_running "$proc" && info "Would ask $name to quit first, then re-open it."
    add SUMMARY_CHANGED "$name (dry run)"
    continue
  fi

  was_running=0
  if is_running "$proc"; then
    was_running=1
    warn "$name is running. It must quit, or it will overwrite the change on exit."
    if confirm "Quit $name now? (tabs are kept if \"Continue where you left off\" is on)"; then
      info "Asking $name to quit…"
      if ! quit_browser "$bundle" "$proc"; then
        err "$name did not quit in time. Quit it manually and run this again."
        add SUMMARY_FAILED "$name (still running)"
        continue
      fi
      ok "$name quit."
    else
      skip "Skipped — quit $name and run this script again."
      add SUMMARY_SKIPPED "$name (running)"
      continue
    fi
  fi

  if ! cp -p "$state" "$state.stayplay.bak"; then
    err "Could not create a backup — leaving $name untouched."
    add SUMMARY_FAILED "$name"
    continue
  fi
  ok "Backup: Local State.stayplay.bak"

  result="$(edit_local_state "$state" "$MODE" 0 2>&1 || true)"
  case "$result" in
    changed)
      if [ "$MODE" = "disable" ]; then ok "Hardware Media Key Handling → ${C_BOLD}Disabled${C_RESET}"
      else ok "Override removed → browser default"; fi
      add SUMMARY_CHANGED "$name" ;;
    unchanged)
      ok "Nothing to change."
      add SUMMARY_UNCHANGED "$name" ;;
    *)
      err "Edit failed: ${result#error: }  (backup kept)"
      add SUMMARY_FAILED "$name" ;;
  esac

  if [ $was_running -eq 1 ]; then add TO_REOPEN "$bundle|$name"; fi
done <<EOF
$BROWSERS
EOF

# Re-open browsers we closed.
if [ -n "$TO_REOPEN" ] && [ "$REOPEN" -eq 1 ]; then
  title "Re-opening"
  while IFS='|' read -r bundle name; do
    [ -z "$bundle" ] && continue
    if open -b "$bundle" < /dev/null >/dev/null 2>&1; then ok "$name"; else warn "Could not re-open $name"; fi
  done <<EOF
$TO_REOPEN
EOF
fi

# Summary
print_group() { # <colour> <symbol> <label> <list>
  [ -z "$4" ] && return 0
  printf '%s\n' "  $1$2 $3${C_RESET}"
  printf '%s\n' "$4" | while IFS= read -r line; do printf '      %s\n' "$line"; done
}

title "Summary"
if [ $FOUND -eq 0 ]; then
  if [ -n "$ONLY_BROWSER" ]; then warn "Browser \"$ONLY_BROWSER\" not found."
  else warn "No Chromium-based browsers found. Nothing to do."; fi
  say ""
  exit 0
fi
print_group "$C_GREEN"  "✓" "Updated"          "$SUMMARY_CHANGED"
print_group "$C_DIM"    "•" "Already up to date" "$SUMMARY_UNCHANGED"
print_group "$C_YELLOW" "!" "Skipped"          "$SUMMARY_SKIPPED"
print_group "$C_RED"    "✗" "Failed"           "$SUMMARY_FAILED"
say ""
if [ "$MODE" = "disable" ] && [ -n "$SUMMARY_CHANGED" ] && [ "$DRY_RUN" -eq 0 ]; then
  say "  Done. Browsers no longer compete for Play/Pause. Undo any time with ${C_BOLD}--revert${C_RESET}."
  say "  ${C_DIM}Safari has no such switch; StayPlay's key interception covers it for keyboard keys.${C_RESET}"
  say ""
fi

[ -z "$SUMMARY_FAILED" ] || exit 1
exit 0
