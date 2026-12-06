#!/usr/bin/env bash
# Proves the state-graph replays can fail: each mutant breaks one rule in a copy of the real shift code (never in
# the model or the fixtures), runs the replay, and must fail with at least one edge that no known-difference rule
# explains. A mutant that only moves edges inside a known-difference class does not count.
#   .agents/skills/formal-date-scheduler/mutations-state-graph.sh node
#   DESTINATION='platform=iOS Simulator,id=<udid>' DERIVED_DATA=<path> \
#     .agents/skills/formal-date-scheduler/mutations-state-graph.sh swift
# node: copies functions/ to a temp dir (node_modules linked), mutates the copy, runs
#   test/formal-state-graph-replay.test.js there. About 100 s per mutant.
# swift: mutates the file in the worktree, builds for testing and runs FormalStateGraphReplayTests, then restores the
#   file with git checkout (also on exit). About 12 minutes per mutant on the M4.
# Exit codes: 0 every mutant caught, 1 a mutant survived or an anchor is missing, 2 usage.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
MODE="${1:-}"
# shellcheck source=../../../scripts/build/lib/m4-simulator.sh
source "${REPO_ROOT}/scripts/build/lib/m4-simulator.sh"
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${REPO_ROOT}/scripts/verify/lib/mutation-runs.sh"
# Each mutant is four lines: name, file, anchor, replacement. The anchor must occur exactly once.
NODE_MUTANTS=(
  "chain suffix off by one: the plan drops the target"
  "src/lifecycle-shift.js"
  "? beforeTodos.slice(targetIndex)"
  "? beforeTodos.slice(targetIndex + 1)"
  "tie-break inverted: higher sort_order first"
  "src/lifecycle-shift.js"
  "    || sortOrderOf(a) - sortOrderOf(b)"
  "    || sortOrderOf(b) - sortOrderOf(a)"
  "past floor off by one: a window ending today is refused"
  "src/lifecycle-shift.js"
  "update.fields.window_end < today)"
  "update.fields.window_end <= today)"
)
SWIFT_MUTANTS=(
  "chain suffix ignores the tie-break: same-start Todos before the target move too"
  "parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift"
  "candidate.id == target.id || !windowStartThenSortOrder(candidate, target)"
  "candidate.windowStart >= target.windowStart"
  "tie-break inverted: higher sortOrder first"
  "parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift"
  "            return a.sortOrder < b.sortOrder"
  "            return a.sortOrder > b.sortOrder"
  "past floor off by one: a window ending today is refused"
  "parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift"
  "guard rows.allSatisfy({ \$0.windowEnd >= today }) else {"
  "guard rows.allSatisfy({ \$0.windowEnd > today }) else {"
)

[[ ${#NODE_MUTANTS[@]} -gt 0 && ${#SWIFT_MUTANTS[@]} -gt 0 ]] || { echo "MUTANTS: a mutant list is empty; a run that judges nothing fails" >&2; exit 1; }
[[ $(( ${#NODE_MUTANTS[@]} % 4 )) -eq 0 && $(( ${#SWIFT_MUTANTS[@]} % 4 )) -eq 0 ]] || { echo "MUTANTS: a mutant list is not groups of four" >&2; exit 1; }

mutate() {
  node - "$1" "$2" "$3" <<'NODE'
const fs = require("node:fs");
const [file, anchor, replacement] = process.argv.slice(2);
const text = fs.readFileSync(file, "utf8");
const count = text.split(anchor).length - 1;
if (count !== 1) { console.error("MUTANT ANCHOR: found " + count + " times in " + file + ": " + anchor); process.exit(1); }
fs.writeFileSync(file, text.replace(anchor, () => replacement));
NODE
}

survived=0
judged=0
case "$MODE" in
  node)
    n_total=$(( ${#NODE_MUTANTS[@]} / 4 ))
    for ((i = 0; i < ${#NODE_MUTANTS[@]}; i += 4)); do
      name="${NODE_MUTANTS[i]}" file="${NODE_MUTANTS[i + 1]}" anchor="${NODE_MUTANTS[i + 2]}" replacement="${NODE_MUTANTS[i + 3]}"
      work="$(mktemp -d "${TMPDIR:-/tmp}/fds-graph-mutant.XXXXXX")"
      mkdir -p "${work}/functions"
      (cd "${REPO_ROOT}/functions" && tar cf - --exclude node_modules .) | (cd "${work}/functions" && tar xf -)
      ln -s "${REPO_ROOT}/functions/node_modules" "${work}/functions/node_modules"
      ln -s "${REPO_ROOT}/parentodo-ios" "${work}/parentodo-ios"
      mutate "${work}/functions/${file}" "$anchor" "$replacement" || exit 1
      set +e
      (cd "${work}/functions" && node --test test/formal-state-graph-replay.test.js) > "${work}.log" 2>&1
      code=$?
      set -e
      unexplained="$(grep -oE '[0-9]+ edges differ from the model with no KNOWN_DIFFERENCES rule' "${work}.log" | sed -n 1p | cut -d' ' -f1)"
      if [[ $code -ne 0 && -n "$unexplained" ]]; then
        echo "CAUGHT node: ${name} (${unexplained} unexplained edges; log ${work}.log)"
      else
        echo "SURVIVED node: ${name} (exit ${code}, unexplained ${unexplained:-0}; log ${work}.log)"
        survived=1
      fi
      judged=$((judged + 1))
      rm -rf "$work"
    done
    ;;
  swift)
    [[ -n "${DESTINATION:-}" && -n "${DERIVED_DATA:-}" ]] || { echo "usage: DESTINATION=... DERIVED_DATA=... $0 swift" >&2; exit 2; }
    m4_destination "formal state-graph mutants" "$DESTINATION" "set DESTINATION to the iPhone Duo id"
    n_total=$(( ${#SWIFT_MUTANTS[@]} / 4 ))
    for ((i = 0; i < ${#SWIFT_MUTANTS[@]}; i += 4)); do
      name="${SWIFT_MUTANTS[i]}" file="${SWIFT_MUTANTS[i + 1]}" anchor="${SWIFT_MUTANTS[i + 2]}" replacement="${SWIFT_MUTANTS[i + 3]}"
      completed=false; trap 'exit_status=$?; git -C "$REPO_ROOT" checkout -- "$file"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
      mutate "${REPO_ROOT}/${file}" "$anchor" "$replacement" || exit 1
      log="$(mktemp "${TMPDIR:-/tmp}/fds-graph-mutant-swift.XXXXXX")"
      set +e
      "${REPO_ROOT}/scripts/build/xcodebuild-test.sh" build -derivedDataPath "$DERIVED_DATA" -destination "$DESTINATION" > "$log" 2>&1 \
        && "${REPO_ROOT}/scripts/build/xcodebuild-test.sh" test -derivedDataPath "$DERIVED_DATA" -destination "$DESTINATION" \
          -only-testing:ParentodoTests/FormalStateGraphReplayTests >> "$log" 2>&1
      code=$?
      set -e
      git -C "$REPO_ROOT" checkout -- "$file"
      trap - EXIT
      judged=$((judged + 1))
      unexplained="$(grep -c 'differs from the model with no rule' "$log" || true)"
      if [[ $code -ne 0 && "$unexplained" -gt 0 ]]; then
        echo "CAUGHT swift: ${name} (${unexplained} unexplained edges reported; log ${log})"
      else
        echo "SURVIVED swift: ${name} (exit ${code}, unexplained ${unexplained}; log ${log})"
        survived=1
      fi
    done
    ;;
  *)
    echo "usage: $0 node|swift" >&2
    exit 2
    ;;
esac
mutation_runs_verdict "$judged" "$n_total"
completed=true
exit "$survived"
