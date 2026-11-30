#!/usr/bin/env bash
# One command for a fresh clone: make setup (this script, no flags needed).
#   make setup              check the tools, arm the git hooks, warm the slow caches (architecture checker, functions npm ci), print "setup OK" or what is left
#   make setup INSTALL=1    the same, and first run "brew install" for each missing brew tool (--install)
#   make setup FULL_GATE=1  also require Java 17+ and the pinned tla2tools.jar (sha256 checked), which the full merge gate's formal checks need (--full-gate)
#   scripts/setup.sh --no-warm   skip the cache warm-up (the first commit and push then build them)
# Safe to run again: a second run changes nothing and prints one line (two on a Mac without the formal model tools, see --full-gate).
# It never uses sudo and never asks for a password. Xcode and Homebrew itself are not installed by it: it prints the
# command or the page instead. brew tools install only with --install, because that downloads and builds software.
# The caches are the ones the git-hook checks read. This script calls each check with --warm, so the cache keys
# live in one place (scripts/verify/checks.d/11-architecture.sh, 50-functions-tests.sh). SwiftLint is not warmed: its cache is keyed
# by file path and time, and a hook runs in a fresh snapshot folder, so a warm-up in the clone is never read (measured, see the lane report).
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
install=""
warm=1
full_gate=""
for arg in "$@"; do
  case "$arg" in
    --install) install=1 ;;
    --no-warm) warm="" ;;
    --full-gate) full_gate=1 ;;
    *) echo "usage: scripts/setup.sh [--install] [--no-warm] [--full-gate]" >&2; exit 2 ;;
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
pin_text="$(sed -n 's/.*"node": *"\([^"]*\)".*/\1/p' functions/package.json 2>/dev/null | sed -n 1p)"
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

# Formal model tools: only the full merge gate needs them (scripts/verify/check-formal-model.js --gate, diff-risk.js
# GATES.full), so they are required only with --full-gate. The lookup is the one in scripts/verify/lib/tla-toolchain.sh,
# which the formal skills source: $JAVA alone when set, else java on PATH, ~/.local/bin/java or the Homebrew openjdk@17
# path, taking the first that runs "java -version"; $TLA2TOOLS when set, else ~/.local/share/tla/tla2tools.jar, else
# the TLA+ Toolbox copy. The jar must have the sha256 that tla-toolchain.sh pins, because check-traces-current.sh and
# check-formal-model.js --gate refuse any other build.
find_java() { # sets formal_java and java_major
  local candidates candidate
  if [ -n "${JAVA:-}" ]; then
    candidates=("$JAVA")
  else
    candidates=("$(command -v java || true)" "$HOME/.local/bin/java" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java)
  fi
  formal_java=""
  for candidate in "${candidates[@]}"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ] && "$candidate" -version >/dev/null 2>&1; then formal_java="$candidate"; break; fi
  done
  # "1.8.0_292" is Java 8; "17.0.17" and "21" are 17 and 21.
  java_major="$( { [ -n "$formal_java" ] && "$formal_java" -version 2>&1; } | sed -n 's/.* version "\([^"]*\)".*/\1/p' | sed -n 1p)"
  java_major="${java_major#1.}"
  java_major="${java_major%%[!0-9]*}"
}
find_java
if [ -n "${TLA2TOOLS:-}" ]; then
  formal_jar="$TLA2TOOLS"
else
  formal_jar="$HOME/.local/share/tla/tla2tools.jar"
  [ -f "$formal_jar" ] || [ ! -f "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar" ] || formal_jar="/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"
fi
pin_file=scripts/verify/lib/tla-toolchain.sh
pinned_sha="$(sed -n 's/^PINNED_JAR_SHA256=\([0-9a-f]\{64\}\).*/\1/p' "$pin_file" 2>/dev/null | sed -n 1p)"
jar_sha=""
[ ! -f "$formal_jar" ] || jar_sha="$(shasum -a 256 "$formal_jar" 2>/dev/null | cut -d' ' -f1)"
# The release whose bytes are PINNED_JAR_SHA256 (scripts/verify/check-formal-model.test.js keeps this URL with the pin).
jar_url=https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
jar_fix="the pinned tla2tools.jar is TLC 2.19 from GitHub release v1.7.4, not the latest release: mkdir -p ~/.local/share/tla && curl -fL -o ~/.local/share/tla/tla2tools.jar $jar_url && shasum -a 256 ~/.local/share/tla/tla2tools.jar (it must print ${pinned_sha:-PINNED_JAR_SHA256 in $pin_file})"
# A TLA2TOOLS that is set wins over ~/.local/share/tla, so the fix must clear it or point it at the new file.
[ -z "${TLA2TOOLS:-}" ] || jar_fix="$jar_fix, then unset TLA2TOOLS (it points at $TLA2TOOLS, which is found first), in your shell profile too if it is set there, or export TLA2TOOLS=\"\$HOME/.local/share/tla/tla2tools.jar\""
jar_fix="$jar_fix, then run: make setup FULL_GATE=1"
java_fix='brew install openjdk@17, then add export JAVA="$(brew --prefix openjdk@17)/bin/java" to ~/.zprofile (that formula does not put java on PATH) and open a new terminal; make setup FULL_GATE=1 INSTALL=1 runs the brew install'
[ -n "$have_brew" ] || java_fix="install Homebrew from https://brew.sh, then $java_fix (or install any JDK 17 or later and set JAVA to its bin/java)"
if [ -n "$full_gate" ] && { [ -z "$formal_java" ] || [ "${java_major:-0}" -lt 17 ]; } && [ -n "$install" ] && [ -n "$have_brew" ]; then
  note "brew install openjdk@17 (the full merge gate's formal model check)"
  brew install openjdk@17 >&2 || true
  find_java
fi
formal_left=()
formal_names=()
if [ -z "$formal_java" ] || [ "${java_major:-0}" -lt 17 ]; then formal_names+=("Java 17 or later"); fi
if [ -z "$pinned_sha" ]; then
  formal_names+=("the PINNED_JAR_SHA256 in $pin_file")
elif [ ! -f "$formal_jar" ]; then
  formal_names+=("tla2tools.jar")
elif [ -n "$pinned_sha" ] && [ "$jar_sha" != "$pinned_sha" ]; then
  formal_names+=("the pinned tla2tools.jar: $formal_jar is another build")
fi
if [ -z "$formal_java" ]; then
  formal_left+=("no working Java 17 or later (tried ${JAVA:-java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path}), which the full merge gate's formal model check needs. Fix: $java_fix")
elif [ "${java_major:-0}" -lt 17 ]; then
  formal_left+=("$formal_java is Java ${java_major:-of an unknown version}, older than the Java 17 the full merge gate's formal model check needs. Fix: $java_fix")
fi
if [ -z "$pinned_sha" ]; then
  formal_left+=("$pin_file has no PINNED_JAR_SHA256, so tla2tools.jar cannot be checked. Fix: git checkout dev/build -- $pin_file")
elif [ ! -f "$formal_jar" ]; then
  formal_left+=("tla2tools.jar is not at $formal_jar, and the full merge gate's formal model check needs it. Fix: $jar_fix")
elif [ "$jar_sha" != "$pinned_sha" ]; then
  formal_left+=("$formal_jar is not the pinned tla2tools.jar (sha256 ${jar_sha:-unreadable}, pinned $pinned_sha), the jar the full merge gate's formal checks refuse. Fix: $jar_fix")
fi
if [ ${#formal_left[@]} -gt 0 ]; then
  if [ -n "$full_gate" ]; then
    for item in "${formal_left[@]}"; do leave "$item"; done
  elif [ ${#formal_names[@]} -gt 0 ]; then
    note "the formal model tools are not ready ($(IFS=,; printf '%s' "${formal_names[*]}" | sed 's/,/, /g')). Only a Mac that runs the full merge gate needs them; on that Mac run: make setup FULL_GATE=1"
  fi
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
  printf 'setup NOT DONE, %s thing(s) left (listed above). Fix each, then run: make setup%s\n' "${#left[@]}" "${full_gate:+ FULL_GATE=1}"
  exit 1
fi
