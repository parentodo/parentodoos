#!/usr/bin/env bash
# Formal verification of RescheduleCoordinator notification rescheduling (RescheduleCoordinator.tla).
#
# Runs TLC on every cfg of a set in expected.txt and requires each verdict to match: "pass", or the invariant TLC
# must name. A cfg that expects an invariant pins a defect of today's code; it fails this check when it passes,
# names another invariant, or stops on an error or the timeout.
#   check.sh [--fast | --deep | --all] [--cfg NAME]... [OUT_DIR]   default --fast, OUT_DIR /tmp/formal-scheduler-out
#   check.sh --run CFG WORKERS LOG                                   one TLC run of this folder's spec (mutations.sh)
#   check.sh --toolchain                                             only find Java and the pinned jar
#   check.sh --manifest                                              only the manifest check (invariants.txt), no TLC
# Exit codes: 0 every verdict as expected.txt, 1 a verdict differs, 2 toolchain missing or not the pinned jar
# (report as blocked, do not claim verification).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/RescheduleCoordinator.tla"
EXPECTED="${SCRIPT_DIR}/expected.txt"
TLC_TIMEOUT="${FSCHED_TLC_TIMEOUT:-900}"
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"

# Finds Java and the jar (scripts/verify/lib/tla-toolchain.sh) and runs only the pinned build.
find_toolchain() {
  find_jar
  if [[ ! -f "$TLA2TOOLS" ]]; then
    echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
    exit 2
  fi
  local sha
  sha="$(jar_sha256)"
  if [[ "$sha" != "$PINNED_JAR_SHA256" ]]; then
    echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $sha, expected $PINNED_JAR_SHA256)" >&2
    exit 2
  fi
  find_java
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

# check_manifest: refuses a cfg, an invariant or an expected.txt row that drifted apart (invariants.txt says how).
# Prints one MANIFEST line per problem; returns 1 when there is any.
check_manifest() {
  local manifest="${SCRIPT_DIR}/invariants.txt"
  if [[ ! -f "$manifest" ]]; then
    echo "MANIFEST: ${manifest##*/} is missing at ${manifest}:1. Fix: restore it with git checkout -- .agents/skills/formal-scheduler/invariants.txt."
    return 1
  fi
  local problems
  local cfglist
  cfglist="$(cd "$SCRIPT_DIR" && ls -- *.cfg | sed 's/\.cfg$//' | tr '\n' ' ')"
  problems="$(cd "$SCRIPT_DIR" && awk -v cfglist="$cfglist" '
    BEGIN { n = split(cfglist, cl, " "); for (i = 1; i <= n; i++) if (cl[i] != "") cfgs[cl[i]] = 1 }
    function cfginv(file,   line, blk, n, parts) {
      delete has; blk = 0
      while ((getline line < file) > 0) {
        if (line ~ /^INVARIANTS?([[:space:]]|$)/) {
          blk = 1; sub(/^INVARIANTS?[[:space:]]*/, "", line)
          n = split(line, parts, /[[:space:]]+/); for (i = 1; i <= n; i++) if (parts[i] != "") has[parts[i]] = 1
          continue
        }
        if (line ~ /^[^[:space:]]/) blk = 0
        else if (blk) { n = split(line, parts, /[[:space:]]+/); for (i = 1; i <= n; i++) if (parts[i] != "") { has[parts[i]] = 1; break } }
      }
      close(file)
    }
    FILENAME == "invariants.txt" {
      sub(/#.*/, "")
      if ($1 == "invariants") { for (i = 2; i <= NF; i++) { inv[$i] = 1; order[++ninv] = $i } }
      else if ($1 == "omit") { for (i = 3; i <= NF; i++) omit[$2, $i] = 1; omitted[$2] = 1 }
      else if ($1 == "export") { exported[$2] = 1 }
      next
    }
    FILENAME == "expected.txt" {
      if ($0 ~ /^#/ || NF == 0) next
      rows[$1] = 1; want[$1] = $2; set[$1] = $4
      next
    }
    FILENAME == "RescheduleCoordinator.tla" { if (match($0, /^[A-Za-z0-9_]+ ==/)) defined[substr($0, 1, RLENGTH - 3)] = 1; next }
    FILENAME == "mutations.txt" {
      if ($0 ~ /^## /) { split($0, f, /[[:space:]]*\|[[:space:]]*/); k = f[3]; if (k !~ /^NONE/ && k != "") killed[k] = 1 }
      next
    }
    END {
      for (k in inv) if (!(k in defined)) print "MANIFEST: invariants.txt lists " k ", which RescheduleCoordinator.tla does not define at invariants.txt:1. Fix: restore the definition or remove the invariant from invariants.txt, the cfgs and mutations.txt together."
      for (k in killed) if (!(k in inv)) print "MANIFEST: mutations.txt kills with " k ", which invariants.txt does not list at invariants.txt:1. Fix: list it, or remove its mutant blocks with it."
      for (c in cfgs) {
        if (!(c in rows) && !(c in exported)) print "MANIFEST: " c ".cfg has no row in expected.txt at expected.txt:1. Fix: add its row (cfg, expected, workers, set), or an export line in invariants.txt if no verdict reads it."
        if ((c in rows) && (c in exported)) print "MANIFEST: " c ".cfg has an expected.txt row and an export line at invariants.txt:1. Fix: keep one."
        cfginv(c ".cfg")
        for (k in has) {
          if (!(k in inv)) print "MANIFEST: " c ".cfg checks " k ", which invariants.txt does not list at invariants.txt:1. Fix: list it, with a mutant in mutations.txt."
          else if ((c, k) in omit) print "MANIFEST: " c ".cfg checks " k ", which invariants.txt omits for it at invariants.txt:1. Fix: drop " k " from its omit line."
        }
        for (i = 1; i <= ninv; i++) { k = order[i]; if (!(k in has) && !((c, k) in omit)) print "MANIFEST: " c ".cfg does not check " k " at " c ".cfg:1. Fix: add it to INVARIANTS, or add it to the cfg omit line in invariants.txt with the reason."
          if ((k in has) && (c in rows) && set[c] == "fast") fastcheck[k] = 1 }
      }
      for (c in rows) {
        if (!(c in cfgs)) print "MANIFEST: expected.txt names " c ", which has no " c ".cfg at expected.txt:1. Fix: restore the cfg or remove its row."
        if (want[c] != "pass") {
          if (!(want[c] in inv)) print "MANIFEST: " c " expects " want[c] ", which invariants.txt does not list at expected.txt:1. Fix: list it."
          if (set[c] != "fast") print "MANIFEST: " c " expects " want[c] " but is not in the fast set at expected.txt:1. Fix: a pinned defect stays in the gate: set it to fast."
        }
      }
      for (c in exported) if (!(c in cfgs)) print "MANIFEST: invariants.txt exports " c ", which has no " c ".cfg at invariants.txt:1. Fix: restore the cfg or drop the line."
      for (c in omitted) if (!(c in cfgs)) print "MANIFEST: invariants.txt has an omit line for " c ", which has no " c ".cfg at invariants.txt:1. Fix: drop the line."
      for (i = 1; i <= ninv; i++) if (!(order[i] in fastcheck)) print "MANIFEST: no fast cfg checks " order[i] " at expected.txt:1. Fix: keep at least one fast cfg that checks it."
    }
  ' invariants.txt expected.txt RescheduleCoordinator.tla mutations.txt 2>&1 | sort)"
  if [[ -n "$problems" ]]; then
    echo "$problems"
    return 1
  fi
  echo "MANIFEST: OK ($(ls "$SCRIPT_DIR"/*.cfg | wc -l | tr -d ' ') cfgs, invariants.txt, expected.txt and mutations.txt agree)"
}

case "${1:-}" in
  --manifest)
    check_manifest
    exit $?
    ;;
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

check_manifest || exit 1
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
  # A pass needs TLC's own exit 0 too (review fsched-pins finding 6): the text alone could precede a crash.
  if grep -q "No error has been found" "$log" && grep -q '^tlc-exit=0$' "$log"; then got=pass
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
