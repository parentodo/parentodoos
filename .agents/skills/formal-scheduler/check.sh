#!/usr/bin/env bash
# Formal verification of RescheduleCoordinator notification rescheduling (RescheduleCoordinator.tla).
#
# Runs TLC on every cfg of a set in expected.txt and requires each verdict to match: "pass", or the invariant TLC
# must name. A cfg that expects an invariant pins a defect of today's code; it fails this check when it passes,
# names another invariant, or stops on an error or the timeout.
#   check.sh [--fast | --deep | --all] [--cfg NAME]... [OUT_DIR]   default --fast, OUT_DIR /tmp/formal-scheduler-out
#   check.sh --run CFG WORKERS LOG                                   one TLC run of this folder's spec (mutations.sh)
#   check.sh --toolchain                                             only find Java and the pinned jar
# Exit codes: 0 every verdict as expected.txt, 1 a verdict differs, 2 toolchain missing or not the pinned jar
# (report as blocked, do not claim verification).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/RescheduleCoordinator.tla"
EXPECTED="${SCRIPT_DIR}/expected.txt"
# The same jar as formal-date-scheduler/export-traces.sh (TLC 2.19, release v1.7.4). This copy goes away when the
# shared toolchain script in scripts/verify/lib/ lands (formal-scheduler plan step 2).
PINNED_JAR_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
TLC_TIMEOUT="${FSCHED_TLC_TIMEOUT:-900}"

# tla2tools.jar: $TLA2TOOLS, else ~/.local/share/tla/tla2tools.jar, else the TLA+ Toolbox copy. Only the pinned build runs.
find_toolchain() {
  if [[ -z "${TLA2TOOLS:-}" ]]; then
    local candidate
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
    echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $sha, expected $PINNED_JAR_SHA256)" >&2
    exit 2
  fi
  # Java: $JAVA, else java on PATH, else ~/.local/bin/java, else the Homebrew openjdk@17 path. A candidate counts only
  # when "java -version" runs: macOS ships a /usr/bin/java stub that exits non-zero when no JDK is installed.
  if [[ -z "${JAVA:-}" ]]; then
    for candidate in "$(command -v java || true)" "${HOME}/.local/bin/java" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java; do
      if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -version >/dev/null 2>&1; then JAVA="$candidate"; break; fi
    done
  fi
  JAVA="${JAVA:-}"
  if [[ -z "$JAVA" || ! -x "$JAVA" ]] || ! "$JAVA" -version >/dev/null 2>&1; then
    echo "ERROR: no working Java (set JAVA); tried ${JAVA:-java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path}" >&2
    exit 2
  fi
}

# run_tlc CFG WORKERS LOG: one TLC run with its own metadir, stopped after TLC_TIMEOUT seconds.
run_tlc() {
  local cfg="$1" workers="$2" log="$3" meta code
  meta="$(mktemp -d "${TMPDIR:-/tmp}/formal-scheduler-meta.XXXXXX")"
  # Its own java.io.tmpdir too: parallel TLC runs (mutations.sh) that share one can fail to parse the spec.
  mkdir -p "${meta}/tmp"
  set +e
  perl -e 'alarm shift; exec @ARGV' "$TLC_TIMEOUT" "$JAVA" -XX:+UseParallelGC "-Djava.io.tmpdir=${meta}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
    -config "${SCRIPT_DIR}/${cfg}" -metadir "$meta" -workers "$workers" -deadlock "$SPEC" > "$log" 2>&1
  code=$?
  set -e
  rm -rf "$meta"
  echo "tlc-exit=$code" >> "$log"
}

case "${1:-}" in
  --toolchain)
    find_toolchain
    echo "java: $JAVA"
    echo "jar:  $TLA2TOOLS (sha256 $PINNED_JAR_SHA256)"
    exit 0
    ;;
  --run)
    [[ $# -eq 4 ]] || { echo "usage: check.sh --run CFG WORKERS LOG" >&2; exit 2; }
    find_toolchain
    run_tlc "$2" "$3" "$4"
    exit 0
    ;;
esac

SET=fast
ONLY=" "
OUT_DIR=/tmp/formal-scheduler-out
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast) SET=fast ;;
    --deep) SET=deep ;;
    --all) SET=all ;;
    --cfg) [[ $# -ge 2 ]] || { echo "--cfg needs a name" >&2; exit 2; }; ONLY="${ONLY}$2 "; shift ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) OUT_DIR="$1" ;;
  esac
  shift
done

find_toolchain
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
REPORT="${OUT_DIR}/report.md"
ROWS="${OUT_DIR}/rows.txt"
: > "$ROWS"

selected=0
bad=0
while read -r name expected workers set _; do
  [[ -z "${name:-}" || "$name" == \#* ]] && continue
  if [[ "$ONLY" != " " ]]; then
    [[ "$ONLY" == *" $name "* ]] || continue
  elif [[ "$SET" != all && "$set" != "$SET" ]]; then
    continue
  fi
  if [[ ! -f "${SCRIPT_DIR}/${name}.cfg" ]]; then
    echo "BAD | $name | expected=$expected | got=missing cfg" >> "$ROWS"
    bad=$((bad + 1)); selected=$((selected + 1)); continue
  fi
  selected=$((selected + 1))
  log="${OUT_DIR}/${name}.log"
  echo "TLC ${name} (${set}, expected ${expected}, -workers ${workers})..."
  start=$(date +%s)
  run_tlc "${name}.cfg" "$workers" "$log"
  secs=$(( $(date +%s) - start ))
  violated="$(sed -n 's/.*Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$log" | head -1)"
  if grep -q "No error has been found" "$log"; then got=pass
  elif [[ -n "$violated" ]]; then got="$violated"
  elif grep -q '^tlc-exit=142$' "$log"; then got="timeout after ${TLC_TIMEOUT} s"
  else got=error
  fi
  distinct="$(sed -n 's/.* \([0-9][0-9,]*\) distinct states found.*/\1/p' "$log" | tail -1)"
  depth="$(sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\..*/\1/p' "$log" | tail -1)"
  trace="$(grep -c '^State [0-9][0-9]*:' "$log" || true)"
  if [[ "$got" == "$expected" ]]; then ok=OK; else ok=BAD; bad=$((bad + 1)); fi
  line="$ok | $name | $set | expected=$expected | got=$got | distinct=${distinct:-?} | depth=${depth:-?}"
  [[ "$trace" -gt 0 ]] && line="$line | trace=$trace"
  line="$line | ${secs} s"
  [[ "$ok" == OK && "$expected" != pass ]] && line="$line | expected failure seen: $expected"
  echo "$line" >> "$ROWS"
  echo "  $line"
done < "$EXPECTED"

if [[ $selected -eq 0 ]]; then
  echo "no cfg selected (set $SET, cfg$ONLY)" >&2
  exit 2
fi
if [[ $bad -eq 0 ]]; then STATUS=PASS; EXIT=0; else STATUS=FAIL; EXIT=1; fi

{
  echo "# RescheduleCoordinator formal verification: ${STATUS}"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  if [[ "$ONLY" != " " ]]; then scope="cfg$ONLY"; else scope="set $SET"; fi
  echo "- Scope: ${scope% }; ${selected} cfg(s), ${bad} verdict(s) differ from expected.txt"
  echo "- Toolchain: $JAVA, $TLA2TOOLS (pinned sha256)"
  echo
  cat "$ROWS"
  if [[ $bad -gt 0 ]]; then
    echo
    echo "A BAD row: TLC's log is ${OUT_DIR}/<cfg>.log. An expected invariant that TLC no longer names means the"
    echo "model or the code changed; a fix that lands moves its row to pass in expected.txt in the same commit."
  fi
} > "$REPORT"

echo
echo "TLC finished: ${STATUS} (${selected} cfgs)"
echo "Report: ${REPORT}"
exit "$EXIT"
