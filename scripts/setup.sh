#!/usr/bin/env bash
# One command for a fresh clone: make setup (this script, no flags needed).
#   make setup              check the tools, arm the git hooks, warm the slow caches (architecture checker, functions npm ci), print "setup OK" or what is left
#   make setup INSTALL=1    the same, and first run "brew install" for each missing brew tool (--install)
#   scripts/setup.sh --no-warm   skip the cache warm-up (the first commit and push then build them)
# Safe to run again: a second run changes nothing and prints one line.
# It never uses sudo and never asks for a password. Xcode and Homebrew itself are not installed by it: it prints the
# command or the page instead. brew tools install only with --install, because that downloads and builds software.
# The caches are the ones the git-hook checks read. This script calls each check with --warm, so the cache keys
# live in one place (scripts/verify/checks.d/11-architecture.sh, 50-functions-tests.sh). SwiftLint is not warmed: its cache is keyed
# by file path and time, and a hook runs in a fresh snapshot folder, so a warm-up in the clone is never read (measured, see the lane report).
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
install=""
warm=1
for arg in "$@"; do
  case "$arg" in
    --install) install=1 ;;
    --no-warm) warm="" ;;
    *) echo "usage: scripts/setup.sh [--install] [--no-warm]" >&2; exit 2 ;;
  esac
done
cd "$root"

left=()
note() { printf 'setup: %s\n' "$1"; }
leave() { left+=("$1"); printf 'setup: LEFT: %s\n' "$1"; }

# --- 1. tools -------------------------------------------------------------------------------------------------
# Each entry: command, brew package, what needs it.
brew_tools=("swiftlint:swiftlint:the Swift lint check" "yq:yq:the project.yml check" "xcodegen:xcodegen:building the Xcode project" "node:node:the Cloud Functions checks and tests")
# The pin may be written 22, 22.x, ^22, ~22.1, >=22 or 22.1.0. The numbers written count (22.1 means 22.1.0 or newer); x and * count as 0. Any other form is a leftover below.
pin_text="$(sed -n 's/.*"node": *"\([^"]*\)".*/\1/p' functions/package.json 2>/dev/null | head -n 1)"
pinned_node="$(printf '%s' "$pin_text" | sed -n 's/^[>=^~v ]*\([0-9][0-9]*\(\.[0-9x*][0-9]*\)*\)$/\1/p' | sed 's/\.[x*]\{1,\}/.0/g')"

if ! command -v brew >/dev/null 2>&1; then
  have_brew=""
else
  have_brew=1
fi

missing=()
for entry in "${brew_tools[@]}"; do
  cmd="${entry%%:*}"; rest="${entry#*:}"; pkg="${rest%%:*}"; why="${rest#*:}"
  command -v "$cmd" >/dev/null 2>&1 && continue
  # 12-project-yml.sh reads project.yml with ruby when yq is missing, and macOS ships ruby: nothing is left to do.
  if [ "$cmd" = yq ] && command -v ruby >/dev/null 2>&1; then
    continue
  fi
  if [ -n "$install" ] && [ -n "$have_brew" ]; then
    note "brew install $pkg ($why)"
    brew install "$pkg" >&2 || true
    command -v "$cmd" >/dev/null 2>&1 && continue
  fi
  if [ -n "$have_brew" ]; then
    leave "$cmd is not installed ($why). Fix: brew install $pkg, or run: make setup INSTALL=1"
  else
    leave "$cmd is not installed ($why), and Homebrew is not installed either. Fix: install Homebrew from https://brew.sh, then run: brew install $pkg"
  fi
  missing+=("$cmd")
done

# node: the version the repo pins (functions/package.json "engines") or newer, compared on every number the pin writes.
if [ -z "$pinned_node" ]; then
  leave "the node pin in functions/package.json (engines.node: \"${pin_text:-missing}\") is not a version setup can read. Fix: write it as \"22\", \"22.x\", \"^22\", \"~22.1\" or \">=22\" in functions/package.json"
elif command -v node >/dev/null 2>&1; then
  have_all="$(node --version 2>/dev/null | sed -n 's/^v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')"
  IFS=. read -r -a pin_n <<< "$pinned_node"
  IFS=. read -r -a have_n <<< "${have_all:-0.0.0}"
  older=""
  for i in 0 1 2; do
    [ "${i}" -ge "${#pin_n[@]}" ] && break
    [ "${have_n[$i]:-0}" -gt "${pin_n[$i]}" ] && break
    [ "${have_n[$i]:-0}" -lt "${pin_n[$i]}" ] && { older=1; break; }
  done
  if [ -z "$have_all" ] || [ -n "$older" ]; then
    have_node="$(printf '%s' "${have_all:-}" | cut -d. -f1-"${#pin_n[@]}")"
    leave "node ${have_node:-unknown} is older than node $pinned_node, which functions/package.json pins. Fix: brew upgrade node, or run: make setup INSTALL=1"
    missing+=(node)
  fi
fi

# Xcode: the app, the command line tools path and the Swift toolchain the architecture checker is built with.
xcode_dir="$(xcode-select -p 2>/dev/null || true)"
if [ -z "$xcode_dir" ] || [ ! -d "$xcode_dir" ] || [ "${xcode_dir%/CommandLineTools}" != "$xcode_dir" ] || ! xcrun --find swift >/dev/null 2>&1; then
  leave "Xcode is not installed or not selected (the Command Line Tools alone cannot build the iOS app), so the iOS app and the architecture checker cannot be built. Fix: install Xcode from the App Store (or developer.apple.com), open it once, then run: sudo xcode-select -s /Applications/Xcode.app (use the name of your Xcode app)"
  missing+=(xcode)
fi

# --- 2. git hooks ---------------------------------------------------------------------------------------------
if ! out="$("$root/scripts/install-git-hooks.sh" --ensure 2>&1)"; then
  leave "the git hooks could not be armed (${out##*Fix: }). Fix: run scripts/install-git-hooks.sh and read its error"
elif [ -n "$out" ]; then
  note "${out#note: }"
fi

# --- 3. caches ------------------------------------------------------------------------------------------------
has() { local t; for t in "${missing[@]:-}"; do [ "$t" = "$1" ] && return 0; done; return 1; }
warm_check() { # <check file> <label> <tools it needs...>
  local check="$1" label="$2" t; shift 2
  for t in "$@"; do
    if has "$t"; then note "skipped $label (needs $t)"; return 0; fi
  done
  [ -x "scripts/verify/checks.d/$check" ] || { leave "scripts/verify/checks.d/$check is missing or not executable. Fix: git checkout dev/build -- scripts/verify/checks.d"; return 0; }
  # Descriptor 3 is where a check writes "building once, about N minutes": show it.
  if ! out="$(PARENTODO_CHECK_ROOT="$root" "scripts/verify/checks.d/$check" --warm 3>&2 2>&1)"; then
    printf '%s\n' "$out" >&2
    leave "$label could not be prepared (the error is above). Fix: apply the Fix text above, then run: make setup"
  fi
}
if [ -n "$warm" ]; then
  warm_check 11-architecture.sh "the architecture checker" xcode
  warm_check 50-functions-tests.sh "the Cloud Functions dependencies" node
fi

# --- 4. verdict -----------------------------------------------------------------------------------------------
if [ ${#left[@]} -eq 0 ]; then
  echo "setup OK"
else
  printf 'setup NOT DONE, %s thing(s) left (listed above). Fix each, then run: make setup\n' "${#left[@]}"
  exit 1
fi
