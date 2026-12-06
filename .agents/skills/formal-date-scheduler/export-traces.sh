#!/usr/bin/env bash
# Exports TLC-generated formal traces in the shared contract shape (version 1) to the folder
#   parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc/
# one file per trace, named tlc- plus the first 16 hex digits of its sha256.
# The Swift and Node replay tests read them and drive the real shift, complete and revert code with each step.
#   .agents/skills/formal-date-scheduler/export-traces.sh [out-dir]
#
# How: TLC -simulate over TraceExport.cfg with a fixed seed, one worker and a fixed behaviour count. Every core
# invariant is checked on every simulated state. At depth MaxSteps the ExportTrace operator prints each state's
# trace as one JSON line; TLC evaluates it on every successor of the last state, so lines that share the first
# MaxSteps-1 steps form a group and the line with the smallest sha256 is kept. The output is the same bytes on every
# run with the same tla2tools.jar (PINNED_JAR_SHA256 in scripts/verify/lib/tla-toolchain.sh; another jar prints a
# warning and may pick other behaviours).
# Exit codes: 0 traces written, 1 TLC or the trace checks failed, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${1:-${REPO_ROOT}/parentodo-ios/ParentodoTests/Fixtures/FormalTraces/tlc}"
SPEC="${SCRIPT_DIR}/FuzzyDateScheduler.tla"
CFG="${SCRIPT_DIR}/TraceExport.cfg"
SEED=20310106
BEHAVIOURS=300
MIN_TRACES=200

# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
find_jar
find_java
NODE="${NODE:-$(command -v node || true)}"
[[ -n "${TLA2TOOLS:-}" && -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
[[ -n "$NODE" && -x "$NODE" ]] || { echo "ERROR: node not found (set NODE)" >&2; exit 2; }
jar_sha="$(jar_sha256)"
if [[ "$jar_sha" != "$PINNED_JAR_SHA256" ]]; then
  echo "WARNING: $TLA2TOOLS is not the pinned tla2tools.jar 2.19; the exported behaviours may differ" >&2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/fds-export.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
mkdir -p "${work}/tmp"
set +e
"$JAVA" -XX:+UseParallelGC -Djava.io.tmpdir="${work}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
  -simulate "num=${BEHAVIOURS}" -depth 10 -seed "$SEED" -workers 1 \
  -config "$CFG" -metadir "${work}/meta" "$SPEC" > "${work}/tlc.log" 2>&1
code=$?
set -e
if [[ $code -ne 0 ]] || grep -q '^Error:' "${work}/tlc.log"; then
  echo "ERROR: TLC exited $code; log follows" >&2
  grep -v '^"{' "${work}/tlc.log" | tail -60 >&2
  exit 1
fi

mkdir -p "$OUT"
"$NODE" - "${work}/tlc.log" "$OUT" "$MIN_TRACES" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const [logPath, outDir, minTraces] = process.argv.slice(2);
const sha = (s) => crypto.createHash("sha256").update(s).digest("hex");
const groups = new Map();
for (const line of fs.readFileSync(logPath, "utf8").split("\n")) {
  if (!line.startsWith('"{')) continue;
  const text = JSON.stringify(JSON.parse(JSON.parse(line)));
  const trace = JSON.parse(text);
  const prefix = JSON.stringify({ ...trace, steps: trace.steps.slice(0, -1) });
  const best = groups.get(prefix);
  if (!best || sha(text) < sha(best)) groups.set(prefix, text);
}
const ACTIONS = new Set(["Complete", "Revert", "ShiftSolo", "ShiftChain"]);
// Refusal reasons: past_window (SR-080), not_pending (SR-045), invalid_chain_intent (SR-065, Q-05),
// today_out_of_range (SR-006, Q-03), future_occurrence (SR-090, Q-06).
const REFUSALS = new Set(["past_window", "not_pending", "invalid_chain_intent", "today_out_of_range", "future_occurrence"]);
const reasons = {};
// Every todo names its Guide subscription; a custom Todo has none (null).
const checkTodos = (todos) => {
  for (const todo of todos) {
    const sub = todo.subscription;
    const ok = todo.kind === "custom" ? sub === null : typeof sub === "string" && sub.length > 0;
    if (!ok) throw new Error("subscription out of contract on " + todo.id + ": " + JSON.stringify(sub));
  }
};
const files = new Map();
let refused = 0;
for (const text of groups.values()) {
  const trace = JSON.parse(text);
  if (trace.version !== 1 || trace.source !== "tlc" || trace.epoch !== "2031-01-06" || !trace.steps.length
    || !Number.isInteger(trace.serverToday)) {
    throw new Error("trace header out of contract: " + text.slice(0, 200));
  }
  checkTodos(trace.todos);
  for (const step of trace.steps) {
    if (!ACTIONS.has(step.action)) throw new Error("action out of contract: " + step.action);
    if (step.expect.ok === false) {
      if (!REFUSALS.has(step.expect.error)) throw new Error("refusal reason out of contract: " + step.expect.error);
      if (step.action === "ShiftChain" && (step.mode === "pinned") !== (step.expect.error === "invalid_chain_intent")) {
        throw new Error("a pinned chain step must be refused with invalid_chain_intent, and only it");
      }
      refused += 1;
      reasons[step.expect.error] = (reasons[step.expect.error] || 0) + 1;
    } else if (!Array.isArray(step.expect.todos) || step.expect.todos.length !== trace.todos.length) {
      throw new Error("accepted step without the full todo state");
    } else {
      checkTodos(step.expect.todos);
    }
  }
  files.set("tlc-" + sha(text).slice(0, 16) + ".json", text + "\n");
}
if (files.size < Number(minTraces)) throw new Error("only " + files.size + " distinct traces, need " + minTraces);
if (refused === 0) throw new Error("no refused (ok:false) step in the export");
for (const name of fs.readdirSync(outDir)) {
  if (/^tlc-.*\.json$/.test(name)) fs.unlinkSync(path.join(outDir, name));
}
for (const name of [...files.keys()].sort()) fs.writeFileSync(path.join(outDir, name), files.get(name));
console.log("EXPORT: " + files.size + " traces, " + refused + " refused steps " + JSON.stringify(reasons) + " -> " + outDir);
NODE
completed=true
