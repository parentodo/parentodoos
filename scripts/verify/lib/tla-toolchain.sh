# Shared TLA+ toolchain of the formal skills (.agents/skills/formal-*): the pinned tla2tools.jar and the lookup of it
# and of Java. Source it from a skill script; the caller keeps its own strict mode and error messages.
# Sourcing exports TLA_TOOLCHAIN (this file), so a skill script that a mutation runner runs from a copied folder
# finds it too. scripts/verify/check-formal-model.js and scripts/setup.sh read PINNED_JAR_SHA256 from this file, and
# scripts/verify/check-formal-model.test.js keeps it equal to the release they download.

# tla2tools.jar 2.19 (08 Aug 2024), GitHub release v1.7.4. Another jar may pick other behaviours.
PINNED_JAR_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88

TLA_TOOLCHAIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
export TLA_TOOLCHAIN

# Sets TLA2TOOLS: $TLA2TOOLS when set, else ~/.local/share/tla/tla2tools.jar, else the TLA+ Toolbox copy. When neither
# exists it is the home path, so the caller's error names where the jar belongs.
find_jar() {
  if [[ -z "${TLA2TOOLS:-}" ]]; then
    local candidate
    for candidate in "${HOME}/.local/share/tla/tla2tools.jar" "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"; do
      if [[ -f "$candidate" ]]; then TLA2TOOLS="$candidate"; break; fi
    done
    TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
  fi
}

# Sets JAVA: $JAVA when set, else the first of java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path whose
# "java -version" runs (macOS ships a /usr/bin/java stub that exits non-zero when no JDK is installed). Empty when none.
find_java() {
  if [[ -z "${JAVA:-}" ]]; then
    local candidate
    for candidate in "$(command -v java || true)" "${HOME}/.local/bin/java" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java; do
      if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -version >/dev/null 2>&1; then JAVA="$candidate"; break; fi
    done
  fi
  JAVA="${JAVA:-}"
}

# Prints the sha256 of $TLA2TOOLS.
jar_sha256() {
  shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1
}
