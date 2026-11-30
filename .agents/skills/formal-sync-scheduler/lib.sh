#!/usr/bin/env bash
# Shared by check.sh and mutations.sh (sourced, not run): find Java and the pinned tla2tools.jar, rewrite a cfg
# to keep only some invariants or properties, and run TLC on one cfg.

# PINNED_JAR_SHA256 and the jar and Java lookups come from scripts/verify/lib/tla-toolchain.sh, shared by every formal skill.
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../scripts/verify/lib" && pwd)/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"

# Sets TLA2TOOLS and JAVA, or prints one ERROR line and exits 2.
find_toolchain() {
  if [[ -z "${TLA2TOOLS:-}" ]]; then
    for candidate in "${HOME}/.local/share/tla/tla2tools.jar" "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"; do
      if [[ -f "$candidate" ]]; then TLA2TOOLS="$candidate"; break; fi
    done
    TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
  fi
  if [[ ! -f "$TLA2TOOLS" ]]; then
    echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
    exit 2
  fi
  local sha
  sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
  if [[ "$sha" != "$PINNED_JAR_SHA256" ]]; then
    echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $sha, want $PINNED_JAR_SHA256)" >&2
    exit 2
  fi
  if [[ -z "${JAVA:-}" ]]; then
    JAVA="$(command -v java || true)"
  fi
  if [[ -z "$JAVA" || ! -x "$JAVA" ]] || ! "$JAVA" -version >/dev/null 2>&1; then
    echo "ERROR: no working Java (set JAVA)" >&2
    exit 2
  fi
}

# cfg_names <cfg>: one line per checked name, "INVARIANTS <name>" or "PROPERTIES <name>".
cfg_names() {
  awk '/^(INVARIANTS|PROPERTIES)[[:space:]]*$/ { blk = $1; next }
       /^[^[:space:]]/ { blk = "" }
       blk != "" && NF { print blk, $1 }' "$1"
}

# sole_property <cfg>: the name, when the cfg's one checked block is PROPERTIES and holds one line with one name and
# nothing else (a comment or a second name there makes it print nothing); else nothing.
sole_property() {
  [[ "$(grep -cE '^(INVARIANTS?|PROPERTY|PROPERTIES)([[:space:]]|$)' "$1")" -eq 1 ]] || return 0
  awk '/^PROPERTIES[[:space:]]*$/ { on = 1; next }
       /^[^[:space:]]/ { on = 0 }
       on && NF { lines++; name = $1; if (NF > 1 || $1 ~ /^(\\\*|\(\*)/) odd = 1 }
       END { if (lines == 1 && !odd) print name }' "$1"
}

# stopped_on <name>: true when the last run_tlc stopped on that invariant or property.
stopped_on() {
  [[ -n "$1" && "$TLC_VIOLATED" == "$1" ]]
}

# keep_only <cfg> <out-cfg> <name>...: out-cfg is cfg with only the given names checked, each in the block
# it had in cfg (a name not in cfg, such as a probe, goes to INVARIANTS).
keep_only() {
  local cfg="$1" out="$2" name kind
  shift 2
  local -a inv=() prop=()
  for name in "$@"; do
    kind="$(cfg_names "$cfg" | n="$name" awk 'BEGIN { n = ENVIRON["n"] } $2 == n { print $1 }')"
    if [[ "$kind" == PROPERTIES ]]; then prop+=("$name"); else inv+=("$name"); fi
  done
  awk '/^(INVARIANTS|PROPERTIES|CHECK_DEADLOCK)/ { exit } { print }' "$cfg" > "$out"
  if [[ ${#inv[@]} -gt 0 ]]; then
    echo "INVARIANTS" >> "$out"
    for name in "${inv[@]}"; do echo "    $name" >> "$out"; done
  fi
  if [[ ${#prop[@]} -gt 0 ]]; then
    echo "PROPERTIES" >> "$out"
    for name in "${prop[@]}"; do echo "    $name" >> "$out"; done
  fi
  echo "CHECK_DEADLOCK FALSE" >> "$out"
}

# run_tlc <spec> <cfg> <out-dir>: runs TLC (-workers 4 and -Xmx6g unless TLC_WORKERS or TLC_XMX say otherwise)
# and writes out-dir/tlc.log. Sets TLC_SECS, TLC_DISTINCT, TLC_VIOLATED (the invariant or property TLC names; for a
# liveness counterexample, which TLC does not name, the cfg's one property, or "temporal" when the cfg checks more than
# one name; empty if none) and TLC_DONE (1 when TLC finished with no error).
run_tlc() {
  local spec="$1" cfg="$2" out="$3" start
  rm -rf "$out"
  mkdir -p "${out}/meta"
  start=$(date +%s)
  set +e
  "$JAVA" -Xmx"${TLC_XMX:-6g}" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC \
    -config "$cfg" -metadir "${out}/meta" -workers "${TLC_WORKERS:-4}" "$spec" > "${out}/tlc.log" 2>&1
  set -e
  TLC_SECS=$(( $(date +%s) - start ))
  TLC_DISTINCT="$(sed -n 's/.* \([0-9,]*\) distinct states found.*/\1/p' "${out}/tlc.log" | tail -1 | tr -d ,)"
  TLC_VIOLATED="$(sed -n -E 's/^Error: (Invariant|Action property) ([A-Za-z0-9_]+) is violated.*/\2/p' "${out}/tlc.log" | sed -n 1p)"
  if [[ -z "$TLC_VIOLATED" ]] && grep -q '^Error: Temporal properties were violated' "${out}/tlc.log"; then
    TLC_VIOLATED="$(sole_property "$cfg")"
    TLC_VIOLATED="${TLC_VIOLATED:-temporal}"
  fi
  TLC_DONE=0
  if grep -q '^Model checking completed. No error has been found.' "${out}/tlc.log"; then TLC_DONE=1; fi
}
