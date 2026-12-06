#!/usr/bin/env node
// GATE-NO-SKIP (check 76): the merge gate runs everything, so no script it runs may read a stamp, a recorded pass or
// a cache without a MERGE_GATE branch. The closure is every script a diff-risk.js GATES row names (a new row joins by
// itself), local-build.sh with scripts/build/lib, preflight, run-checks.sh with checks.d, verify-arch.sh, the release
// gate and parentodo-ios/scripts (the Xcode build phases), plus every script they source or run (pulled() below). A hit
// is a line with a stamp, pass, .ok, pass-store ref, cache name or path, signature or "skipped:" word. It passes when its
// function tests MERGE_GATE in a condition or calls a function of the same file that does (outside any function: such a
// line within 20 lines); otherwise ALLOW must name the line with a reason. The words and the run forms are a heuristic,
// and a static check sees that MERGE_GATE is tested, not that it gates the read: the behavior tests of each reader
// prove that part.
//   node scripts/verify/check-gate-no-skip.js [--root <dir>]
"use strict";
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const FIXED = [
  "scripts/build/local-build.sh",
  "scripts/build/lib/*.sh",
  "scripts/verify/preflight-doctor.sh",
  "scripts/verify/preflight/*.sh",
  "scripts/verify/run-checks.sh",
  "scripts/verify/checks.d/*.sh",
  "scripts/verify/verify-arch.sh",
  "scripts/release/release-verify.sh",
  "parentodo-ios/scripts/*.sh",
  "parentodo-ios/project.yml",
];

const HIT = [/(?<!time|gate-)stamp/i, /gate-stamp\b(?![.:])/, /\s-nt\s/, /\.timestamp\b/, /\.sha(?=["'\x60\s]|$)/, /\.done\b/, /\.cache\b/, /\bCACHE\w*\b/, /\.pass\b/, /refs\/parentodo-checks/, /refs\/gates/, /skipped:/, /\$\{?\w*cache\w*/i, /CACHE_DIR/, /\w\.signature\b/, /\/[\w.-]*\.ok\b|\w\.ok["'\x60]/, /Library\/Caches/, /\bcache_?dir\b/i, /harness_suite_closure_matches\s+[\\"'$]/];
// A MERGE_GATE read counts only in a condition: [ ], [[ ]], test or case in shell; a comparison or an if ( in JS.
const GATE_CONDITION = /\[\[?\s[^\]]*\$\{?MERGE_GATE\b[^\]]*\]|\btest\s[^;&|]*\$\{?MERGE_GATE\b|\bcase\s+"?\$\{?MERGE_GATE\b|env\.MERGE_GATE\s*[!=]==?|[!=]==?\s*process\.env\.MERGE_GATE\b|\bif\s*\(\s*!?\s*process\.env\.MERGE_GATE\b/;
const TOP_WINDOW = 20;

// file: a path from the top of the repo (* matches within one folder). scope: a function name, or "(top)" for the lines
// outside any function. line: the exact trimmed line; lines: several, each of which must still match a hit. match: a
// pattern the line must contain. Each entry must still match a hit.
const PREFLIGHT_SKIPS = /^(?:\[ -f "\$root\/(?![^"]*(?:stamp|pass|cache|\.ok|\.done))[\w\/.-]+" \] \|\| \{ info "skipping \w+ \([\w ]+\)"; )?record \w+ info true false "skipped: (no firestore config|gcloud missing|unreadable config|no functions package|no generated project|not a git checkout|no guard|no xcrun|no checker|source plist missing|no token source|no merge base|no project\.yml)" none(?:; return;? \})?$/;
const GATE_XCODEBUILD = "the two gate xcodebuild runs remove every gate-*.stamp of their DerivedData first (local-build.sh --gate and release-verify.sh app_build, by remove_gate_stamps), so the phase runs; a new gate xcodebuild must do the same";
const ALLOW = [
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_script_tests", line: 'if [ "${PARENTODO_HARNESS_GATE:-}" != 1 ] && [ -n "$digest" ] && [ -n "$stamp" ] && [ -f "$stamp" ] && [ "$(sed -n 1p "$stamp")" = "$digest" ]; then', reason: "owner 2026-12-02: the gate takes the lane's tree-digest stamp like a lane run; the PARENTODO_HARNESS_GATE guard on this exact line keeps the harness row from taking it (pinned in scripts/verify/track-split.test.js)" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_script_tests", line: 'if [ "${PARENTODO_HARNESS_GATE:-}" != 1 ] && [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches "$root" "$base" "$tests" "$digest"; then', reason: "the closure record is range-bound evidence a lane can write; the PARENTODO_HARNESS_GATE guard on this exact line keeps the harness row from taking it (pinned in scripts/verify/track-split.test.js)" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_script_tests", lines: [
    'local f files rc digest="" stamp="" closure="" per_file combined_log note=""',
    'record script_tests info true false "skipped: fixture has no test files" none',
    'stamp="$(script_tests_stamp_path "$root")" || stamp=""',
    'if [ -n "$stamp" ] && [ "$(script_tests_digest "$root" || true)" = "$digest" ]; then',
    'printf \'%s\\n\' "$digest" > "$stamp" || true',
  ], reason: "the stamp variable, its path and the post-pass write; the stamp read itself is the exact guarded line above" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_script_tests", line: 'ok "script tests skipped: inputs unchanged since the last pass (${#list[@]} files)"', max: 2, reason: "the two guarded skip branches print this line; a third copy is an early skip the harness row would take" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_script_tests", line: 'record script_tests info true false "skipped: inputs unchanged since the last pass" none', max: 2, reason: "the two guarded skip branches record this line; a third copy is an early skip the harness row would take" },
  { file: "functions/src/lifecycle-operations.js", scope: "operationManifest", line: "return { operationId, type, state: OPERATION_STATES.PREPARED, revision, payloadHash, cursor: 0, targetCount: rows.length, manifestDigest: digest(rows), createdAt: createdAt || null, updatedAt: createdAt || null, lease: null, attempt: 0, failure: null, counters: { targets: rows.length, completed: 0, skipped: 0, effects: 0, markers: 0, writes: 1, manifestDigest: digest(rows) } };", reason: "skipped is a field of the operation's counters object; no stamp, pass or cache is read" },
  { file: "scripts/build/lib/input-digest.sh", scope: "input_stamp_path", lines: [
    "input_stamp_path() {",
  ], reason: "prints a stamp path; each caller reads it under its own MERGE_GATE branch" },
  { file: "scripts/build/lib/render-skip.sh", scope: "render_stamp_name", lines: [
    "render_stamp_name() {",
    "printf 'parentodo-render-suites.%s.stamp\\n' \"$1\"",
  ], reason: "prints a stamp name; render_skip_prepare reads the stamp under MERGE_GATE" },
  { file: "scripts/build/lib/render-skip.sh", scope: "(top)", line: "RENDER_STAMP_GROUPS=()", reason: "declares the groups to stamp" },
  { file: "scripts/build/lib/render-skip.sh", scope: "(top)", line: "RENDER_STAMP_DIGESTS=()", reason: "declares the keys to stamp" },
  { file: "scripts/build/lib/render-skip.sh", scope: "render_skip_record_pass", lines: [
    "[ \"${#RENDER_STAMP_GROUPS[@]}\" -gt 0 ] || return 0",
    "while [ \"$i\" -lt \"${#RENDER_STAMP_GROUPS[@]}\" ]; do",
    "group=\"${RENDER_STAMP_GROUPS[$i]}\"",
    "if [ \"$now\" != \"${RENDER_STAMP_DIGESTS[$i]}\" ]; then",
    "log \"render suites: inputs changed during the unit pass; no stamp written (group $group)\"",
    "> \"$(input_stamp_path \"$repo\" \"$(render_stamp_name \"$group\")\")\" 2>/dev/null || true",
  ], reason: "writes the render stamp after a pass; the merge gate still records" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "(top)", line: 'REPLAY_CACHE_DIR=""', reason: "declares the cache folder variable" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_estimate", lines: [
    "last=\"$(cat \"$REPLAY_CACHE_DIR/replay-${REPLAY_RUN_NAMES[$i]}.seconds\" 2>/dev/null || true)\"",
  ], reason: "the last run's seconds only order the replay rows; every row still runs" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_cache_write", lines: [
    "tmp=\"$(mktemp \"$REPLAY_CACHE_DIR/.tmp.XXXXXX\")\" || return 1",
  ], reason: "writes a pass file; the merge gate still records" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_cache_record", lines: [
    "local i=\"$1\" xcresult=\"$2\" seconds=\"$3\" name=\"${REPLAY_RUN_NAMES[$1]}\" digest=\"${REPLAY_RUN_DIGESTS[$1]}\" now stamp old n=0 commit record",
    "[ -n \"$REPLAY_CACHE_DIR\" ] && [ -n \"$digest\" ] || return 0",
    "stamp=\"$REPLAY_CACHE_DIR/replay-$name.$digest\"",
    "if ! mkdir -p \"$REPLAY_CACHE_DIR\" || ! (",
    "' \"$REPO_DIR\" | replay_cache_write \"$stamp.coverage.json\"",
    "replay_cache_write \"$stamp\"; then",
    "log \"replay cache: could not store the pass of $name in $REPLAY_CACHE_DIR; no pass recorded\"",
    "printf '%s\\n' \"$seconds\" | replay_cache_write \"$REPLAY_CACHE_DIR/replay-$name.seconds\" || true",
    "log \"$record in ${seconds}s; stamp $stamp\"",
    "for old in $(ls -t \"$REPLAY_CACHE_DIR\" 2>/dev/null); do",
    "[ \"$n\" -le \"$REPLAY_CACHE_KEEP\" ] || rm -f \"$REPLAY_CACHE_DIR/$old\" \"$REPLAY_CACHE_DIR/$old.coverage.json\"",
  ], reason: "writes the replay pass after a run; the merge gate still records" },
  { file: "parentodo-ios/project.yml", scope: "phase [Arch] Enforce Layer Boundaries (SwiftSyntax)", line: 'SCRATCH="${HOME}/Library/Caches/parentodo-architecture-rules/${TOOL_HASH}"', reason: "accepted toolchain hole: the [Arch] phase checker binary is keyed by its own source hash, like node_modules" },
  { file: "scripts/build/lib/formal-step.sh", scope: "run_formal_scheduler_step", line: 'log "Formal scheduler verification: skipped: $why"', reason: "a skip by a git compare of the reconciler model's inputs against the merge base with dev/build, not by a stamp or a pass; the full gate runs check.sh in its check-formal-model.js --gate row (its local-build passes gate), and check.sh reads only its skill folder and scripts/verify/lib/tla-toolchain.sh, both full tier (check-formal-model.test.js), so a design-tier diff cannot change what it judges" },
  { file: "scripts/build/lib/xcode-project.sh", scope: "xcode_project_ready", line: 'if [ -f "$dir/project.yml" ] && [ "$dir/project.yml" -nt "$pbx" ]; then', reason: "refuses a project.yml newer than its generated project (exit 2); skips nothing" },
  { file: "scripts/verify/preflight/checks.sh", scope: "check_xcodegen_fresh", line: 'elif [ "$src" -nt "$generated" ]; then', reason: "decides only whether to regenerate the plist copy; the [Firebase] build phase copies the plist on every build" },
  { file: "scripts/build/lib/coverage-gate.sh", scope: "coverage_gate", line: 'log "Coverage gate skipped: --phase did not select both unit and integration"', reason: "a skip by --phase selection, not by a pass" },
  { file: "scripts/verify/checks.d/50-functions-tests.sh", scope: "(top)", lines: [
    "|| { [ -L \"$modules\" ] && [ \"$(readlink \"$modules\")\" != \"$cache/node_modules\" ]; } \\",
    "if [ -z \"$cache\" ]; then",
    "turn_dir=\"$cache.lock\"",
    "if ! functions_deps_installed \"$cache/node_modules\"; then functions_install_turn \"$cache.lock\"; fi",
    "if ! functions_deps_installed \"$cache/node_modules\"; then",
    "rm -rf \"$cache\"",
    "stage=\"$cache.tmp.$$\"",
    "if ! node -e 'require(\"fs\").renameSync(process.argv[1], process.argv[2])' \"$stage\" \"$cache\" 2>/dev/null; then",
    "echo \"FUNCTIONS:NODE_MODULES_MISSING: the installed functions dependencies could not be moved to $cache, and no other run left an install there, at functions/package-lock.json:1. Fix: rm -rf $cache, then run the same git command again.\" >&2",
    "functions_install_turn_end \"$cache.lock\"",
    "[ \"$mode\" = --warm ] || ln -sfn \"$cache/node_modules\" \"$modules\"",
  ], reason: "accepted toolchain hole: node_modules installed once per package-lock.json is an installed tool, not a pass" },
  { file: "scripts/verify/preflight/*.sh", match: PREFLIGHT_SKIPS, reason: "a preflight check that does not apply because its tool or input file is missing, not a skip over a pass" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_simulator_guard", lines: [
    "age = \"\"; stamp = \"\"; held = \"\"",
    "if ($i ~ /^stamp=/) stamp = substr($i, 7)",
    "if (stamp == \"no\" && age != \"unknown\" && age + 0 > 600) print",
    "err \"simulator booted over 10 minutes with no boot stamp: $(printf '%s' \"$offending\" | sed -n 1p)\"",
    "record simulator_guard refuse false false \"unstamped simulator over 10 minutes\" \"scripts/build/sim-guard.sh shutdown --stale\"",
    "if (stamp == \"no\" && age == \"unknown\") print",
    "warn \"simulator booted with no stamp and no readable boot age: $(printf '%s' \"$unknown_age\" | sed -n 1p)\"",
    "record simulator_guard warn false false \"unstamped simulator, no readable boot age\" \"scripts/build/sim-guard.sh status\"",
  ], reason: "the boot stamps of sim-guard.sh mark a booted simulator, not a pass" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "script_tests_stamp_path", lines: [
    "script_tests_stamp_path() {",
    "if [ -n \"${PARENTODO_SCRIPT_TESTS_STAMP:-}\" ]; then",
    "printf '%s\\n' \"$PARENTODO_SCRIPT_TESTS_STAMP\"",
    "input_stamp_path \"$root\" parentodo-script-tests.stamp",
  ], reason: "prints the stamp path; check_script_tests reads it under MERGE_GATE" },
  { file: "scripts/verify/lib/changed-paths.js", scope: "(top)", line: '{ re: /^scripts\\/verify\\/check-stamps\\.js$/, why: "the pass store, whose hit skips a check" },', reason: "names the pass store in HARNESS, so a change to it runs every check; it reads no pass" },
  { file: "scripts/verify/lib/select.js", scope: "skipLine", line: 'return `skipped: ${skip.reason}\\n`;', reason: "formats the line a --staged check records when nothing is staged for it; it reads no pass" },
  { file: "scripts/verify/lib/red-proof.js", scope: "localProblem", line: 'return { status: result.status, output: (result.stdout || "") + (result.stderr || "") + (result.error ? String(result.error) : ""), skipped: fs.existsSync(path.join(skips, name)) };', reason: "reads whether the check under proof recorded a skip, to refuse a red proof that skipped; it skips no work" },
  { file: "scripts/verify/red-fixtures.js", scope: "(top)", line: 'name: "a pushed unstamped logic merge fails run-checks.sh --commit, the pre-push path, in its detached snapshot",', reason: "the name of a test in the red table; reads none" },
  { file: "scripts/build/lib/test-env.js", scope: "(top)", lines: ["\"PARENTODO_REPLAY_CACHE_DIR\",", "\"PARENTODO_SCRIPT_TESTS_STAMP\","], reason: "names the pass-store variables sealedEnv() removes from a test child's environment; reads none" },
  { file: "scripts/verify/run-checks.sh", scope: "has_stamp", lines: [
    "has_stamp() { [[ $'\\n'\"$stamps\" == *$'\\n'\"$1\"$'\\n'* ]]; }",
  ], reason: "reads the hit list lookup() builds; lookup() turns every hit into a run under MERGE_GATE=true" },
  { file: "scripts/verify/lib/run-check.sh", scope: "run_check", line: 'if has_stamp "$slot hit ${name%.sh}"; then', reason: "under MERGE_GATE=true lookup() leaves no hit to find" },
  { file: "scripts/verify/lib/run-check.sh", scope: "run_check", line: 'echo "already passed on tree ${stamp_tree:0:12}: ${name%.sh}"', reason: "the message of that hit" },
  { file: "scripts/verify/lib/run-check.sh", scope: "run_check", line: 'if has_stamp "$slot tree ${name%.sh}"; then', reason: "a check with no pass yet: it runs and gets recorded" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", lines: [
    'stamp_tree=""',
    'stamp_base=""',
    '[ "$mode" != --all ] || stamp_tree="$(clean_tree || true)"  # green-ok: a checkout that is not clean has no stamp tree, so no pass is read or recorded and every check runs',
    'stamp_tree="$tree"',
    'stamp_base="$(git rev-parse "$head^{tree}")"',
    'stamps=""',
    '[ "${PARENTODO_GATE_NO_CACHE:-}" != 1 ] || stamp_tree=""',
  ], reason: "picks the tree and base whose passes lookup() reads; lookup() turns each hit into a run under MERGE_GATE=true" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", lines: [
    'record staged "$stamp_base" ${passed_staged[@]+"${passed_staged[@]}"}',
  ], reason: "writes the check passes; the merge gate still records" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", line: 'echo "run-checks: $ran checks passed and $hits had already passed on tree ${stamp_tree:0:12} ($mode on $what)$nothing"', reason: "the summary line; under MERGE_GATE=true no check is a hit" },
  { file: "scripts/verify/run-checks.sh", scope: "record", lines: [
    "node \"$home/scripts/verify/check-stamps.js\" record \"$root\" \"$slot\" \"$stamp_tree\" \"$base\" \"$@\" >/dev/null 2>&1 || true  # green-ok: a pass that is not recorded only means the check runs again",
  ], reason: "writes the check pass; the merge gate still records" },
  { file: "scripts/build/build-paths.sh", scope: "remove_gate_stamps", lines: [
    "remove_gate_stamps() {",
    "find -H \"$intermediates\" -name 'gate-*.stamp' \\( -type f -o -type l \\) -delete || status=$?",
    "left=\"$(find -H \"$intermediates\" -name 'gate-*.stamp' \\( -type f -o -type l \\) -print)\" || status=$?",
    "echo \"remove_gate_stamps: could not remove the gate-stamp.sh stamps under $intermediates (find exit $status), so a gate build would skip on them: ${left:-a folder find cannot search}. Fix: make that folder readable and writable, or delete $1.\" >&2",
  ], reason: "deletes the gate-stamp.sh stamps and fails when one stays; skips nothing" },
  { file: "scripts/release/release-verify.sh", scope: "(top)", line: 'remove_gate_stamps "$RELEASE_APP_DD"', reason: "deletes the stamps of the app_build DerivedData before its xcodebuild" },
  { file: "parentodo-ios/scripts/gate-stamp.sh", scope: "(top)", line: 'stamp="$DERIVED_FILE_DIR/gate-$name.stamp"', reason: GATE_XCODEBUILD },
  { file: "parentodo-ios/scripts/gate-stamp.sh", scope: "(top)", line: 'if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$current" ]; then', reason: GATE_XCODEBUILD },
  { file: "parentodo-ios/scripts/gate-stamp.sh", scope: "(top)", line: "printf '%s\\n' \"$current\" > \"$stamp\"", reason: "writes the stamp after a pass; the merge gate still records" },
  { file: "scripts/build/sim-guard.sh", lines: [
    "stamp_path() { printf '%s/%s.stamp\\n' \"$BOOT_DIR\" \"$1\"; }",
    "stamp_field() {",
    "write_stamp() {",
    "printf 'booted_at=%s\\nowner_pid=%s\\nowner_start=%s\\nowner_start_utc=%s\\n' \"$(date +%s)\" \"$pid\" \"$(proc_start_local \"$pid\")\" \"$(proc_start \"$pid\")\" > \"$(stamp_path \"$1\")\"",
    "stamp_age() {",
    "at=\"$(stamp_field \"$(stamp_path \"$1\")\" booted_at)\"",
    "stamp_owned() {",
    "pid=\"$(stamp_field \"$(stamp_path \"$1\")\" owner_pid)\"",
    "start=\"$(stamp_field \"$(stamp_path \"$1\")\" owner_start)\"",
    "start_utc=\"$(stamp_field \"$(stamp_path \"$1\")\" owner_start_utc)\"",
    "age=\"$(stamp_age \"$udid\")\"",
    "if ! stamp_owned \"$udid\"; then",
    "write_stamp \"$udid\"",
    "write_stamp \"${udid:-$target}\"",
    "if stamp_owned \"$udid\"; then",
    "log \"keep $udid: stamp owner is alive\"",
    "rm -f \"$(stamp_path \"$udid\")\"",
    "rm -f \"$(stamp_path \"$target\")\"",
    "local count line udid name age held stamp",
    "stamp=no",
    "[ -f \"$(stamp_path \"$udid\")\" ] && stamp=yes",
    "echo \"device=$udid name=${name:-unknown} age=${age:-unknown} stamp=$stamp held=$held\"",
  ], reason: "a boot stamp marks which process booted a simulator, not a pass" },
  { file: "scripts/tools/validate-siri-artifact.js", scope: "validate", match: /^console\.error\(\x60Siri artifact check skipped: built with Xcode \$\{info\.DTXcode\}; Siri skills need Xcode 27\x60\);$|, skipped: "Siri skills need Xcode 27" \};$/, reason: "an Xcode 26 build has no Siri skills to check: a skip by toolchain, not by a pass" },
  { file: "scripts/verify/agent-command-policy.js", scope: "(top)", match: /^const REPLAY_CACHE_ENV = /, reason: "names the pass stores an agent command may not write; reads none" },
  { file: "scripts/verify/agent-command-rules.js", match: /^const (?:PASS_STORE|STAMP_NAME) = |^"parentodo-render-suites\.unit\.stamp", "last-verdict\.txt"|^if \(PASS_STORE\.test\(arg\) \|\| STAMP_NAME\.test\(arg\)\) return true;$|forgedPass\(\) : null;$/, reason: "names the pass stores an agent command may not write; reads none" },
  { file: "scripts/verify/agent-command-base/agent-command-policy.js", scope: "(top)", match: /^const REPLAY_CACHE_ENV = /, reason: "names the pass stores an agent command may not write; reads none" },
  { file: "scripts/verify/agent-command-base/agent-command-rules.js", match: /^const (?:PASS_STORE|STAMP_NAME) = |^"parentodo-render-suites\.unit\.stamp", "last-verdict\.txt"|^if \(PASS_STORE\.test\(arg\) \|\| STAMP_NAME\.test\(arg\)\) return true;$|forgedPass\(\) : null;$/, reason: "names the pass stores an agent command may not write; reads none" },
  { file: "scripts/verify/check-gate-no-skip.js", scope: "(top)", match: /^const (?:HIT|PREFLIGHT_SKIPS|GATE_XCODEBUILD) = |^\{ file: "|^["'].*["'],$|^\], reason: "/, reason: "the check's own patterns and ALLOW table" },
  { file: "scripts/verify/check-gate-no-skip.js", match: /(?:problems|warnings)\.push\("GATE-NO-SKIP(?: warning)?: /, reason: "a problem or warning message" },
  { file: "scripts/verify/check-stamps.js", scope: "(top)", line: 'const refOf = (slot) => "refs/parentodo-checks/" + slot.mode + "/" + slot.tree + (slot.mode === "staged" ? "/" + slot.base : "");', reason: "the check pass store; run-checks.sh lookup() turns every hit into a run under MERGE_GATE=true" },
  { file: "scripts/verify/check-stamps.js", scope: "staleRefs", line: 'const listed = git(cwd, ["for-each-ref", "--format=%(refname) %(objectname) %(committerdate:unix)", "refs/parentodo-checks/"]);', reason: "lists old passes to prune them; skips nothing" },
  { file: "scripts/verify/check-stamps.js", scope: "main", line: 'console.error("usage: check-stamps.js lookup|record <root> <all|staged> <tree> <base|-> <check id>...");', reason: "the usage message" },
  { file: "scripts/verify/functions-test-deps.js", scope: "select", line: 'reason: "FUNCTIONS: " + run.length + " of " + all + " test files selected (" + shown + "), " + (all - picked.length) + " skipped: they read no changed file" + left,', reason: "selection runs under --staged only; the gate runs check 50 with --all" },
  { file: "scripts/verify/check-doc-line-cites.js", scope: "(top)", line: 'const { trustedTip } = require("./lib/doc-cites-stamps.js");', reason: "imports trustedTip, which reads no stamp under MERGE_GATE=true" },
  { file: "scripts/verify/gate-runner.js", match: /^const \{ recordStamp \} = require\("\.\/merge-gate(\.js)?"\);$|^const ref = recordStamp\(cwd, plan\.gate, plan\.base(?:, manifest(?:, skipped(?:, plan\.track)?)?)?\);$/, reason: "admission: after every row has run, the gate records a tier stamp, and lib/gate-stamp.js writes none under MERGE_GATE; no row is skipped" },
  { file: "scripts/verify/two-track-gate.js", scope: "(top)", line: 'const gateStamp = require("./lib/gate-stamp.js");', reason: "the supervisor writes the harness record after --check passes; no mode reads a stamp to skip a row" },
  { file: "scripts/verify/lib/base-copy.js", scope: "(top)", line: '"scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",', reason: "names the frozen runners; the base copy reads no pass from them" },
  { file: "scripts/verify/two-track-base-check.js", scope: "(top)", line: '"scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",', reason: "names the frozen runners the base copy must hold; the entry point reads no pass from them" },
  { file: "scripts/verify/two-track-gate.js", scope: "main", line: 'const ref = "refs/gates/harness/" + tree + "/" + baseSha;', reason: "builds the harness record ref in --stamp; no mode reads a stamp to skip a row" },
  { file: "scripts/verify/two-track-gate.js", scope: "main", line: 'if (!gateStamp.write(root, ref, "HEAD", { track: "B", impact: written.sha, skipped })) return refuse("the harness record " + ref + " could not be written");', reason: "writes the harness record after --check passed; no mode reads a stamp to skip a row" },
  { file: "scripts/verify/two-track-gate.js", scope: "main", lines: [
    'const need = { "--plan": 2, "--pins": 2, "--check": 2, "--manifest": 2, "--stamp": 1 }[mode];',
    'console.error("usage: two-track-gate.js --plan <base> <head> | --pins <base> <head> | --check <base> <head> | --manifest <base> <head> | --stamp <base>");',
    'const prepared = prepare(root, rest[0], mode === "--stamp" ? "HEAD" : rest[1]);',
    'if (mode === "--manifest" || mode === "--stamp") {',
    'if (mode === "--stamp" && git(root, ["merge-base", "--is-ancestor", baseSha, headSha], true) === null) {',
    'if (mode === "--stamp" && plan.head.track !== "B") {',
    'if (mode !== "--stamp") return 0;',
  ], reason: "the --stamp mode dispatch and its usage text; no line reads a stamp or pass to skip a row" },
  { file: "scripts/verify/land-ff.sh", match: /^refuse "GATE=\$gate \(dev\/build/, reason: "the refusal message of a fast-forward landing that needs a covering gate record; it reads no stamp" },
  { file: "scripts/verify/lib/gate-stamps.js", reason: "admission: the stamps merge-gate.js reads to admit a merge or push; the gate itself never skips on them" },
  { file: "scripts/verify/lib/gate-stamp.js", scope: "(top)", match: /^const stampRef = \(kind, tree, base\) =>/, reason: "builds the record ref from the kind; it reads no record" },
  { file: "scripts/verify/lib/gate-stamp.js", scope: "recordStamp", match: /^(?:function recordStamp\(|const ref = stampRef\(kind, tree, base\);)/, reason: "writes the record after every row ran; it reads no record to skip work" },
  { file: "scripts/verify/merge-gate.js", scope: "(top)", match: /^const \{ stampRef, noReplace, recordCovers/, reason: "imports the record reader and ref builder; admission reads a record, the gate itself skips none" },
  { file: "scripts/verify/merge-gate.js", scope: "(top)", match: /^const recordStamp = \(cwd, kind, base/, reason: "passes the impact writer to the record writer; the gate writes a record after its rows ran and reads none" },
  { file: "scripts/verify/merge-gate.js", match: /^(?:const stampsOnTree = |function skippedRows\(|for \(const row of whole\.steps\) add\(row, "the delta's |const kinds = stampsOnTree\(|return \{ error: "DELTA: |const parentStamp = stampRef\(|const skipped = fallback|base, parent, head: headSha|reason: oneLine\(run\.reason\)|module\.exports = \{ checkStaged, checkPush, planOf, deltaPlan|console\.log\("DELTA-STAMP=")/, reason: "the delta gate's selection: it reads the gated parent's own stamp to run only the rows the delta can affect, by owner design of #161; the selector and runner are the parent copy's, and a trust-chain or policy change falls back to the whole-range rows" },
  { file: "scripts/verify/gate-runner.js", match: /^(?:const delta = \{ parent: null, parentStamp: null|else if \(line\.startsWith\("DELTA-STAMP="\)|if \(!plan\.delta\.parent \|\| !plan\.delta\.parentStamp|console\.log\("run-merge-gate: delta "|const recordedBase = plan\.delta \?|const deltaMeta = plan\.delta \?|const ref = recordStamp\(cwd, plan\.gate, recordedBase)/, reason: "the delta gate's plan and record: it reads the parent stamp the parent copy selected, prints the rows it skips, and records that reuse; #161 makes the gated parent's stamp the input, and every fallback runs the whole-range rows" },
  { file: "scripts/verify/lib/gate-stamp.js", match: /meta\.delta|delta-stamp/, reason: "the record names the gated parent a delta run reused and carries its rows and skipped reasons; the writer reads no stamp to skip a row" },
  { file: "scripts/verify/lib/impact-manifest.js", match: /delta\./, reason: "the manifest records which parent and rows a delta run reused; it reads no stamp to skip a row" },
  { file: "scripts/verify/gate-runner.js", scope: "main", lines: [
    "console.error(\"run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun.\");",
    "console.error(\"run-merge-gate: row failed: \" + (failed ? failed.cmd + \" (log \" + failed.log + \")\" : \"none\") + \". Fix: make it pass, commit, and rerun; no tier stamp was written.\");",
    "console.error(\"run-merge-gate: HEAD or a tracked file changed while the gate ran, so no tier stamp was written. Fix: commit, then rerun.\");",
  ], reason: "messages about the tier stamp the gate writes, and the fetch of the stamps; it reads none" },
  { file: "scripts/verify/run-merge-gate.sh", scope: "(top)", line: "[ -z \"$(git status --porcelain)\" ] || { echo \"run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun.\" >&2; exit 2; }", reason: "refuses a dirty tree; the message names the tier stamp" },
  { file: "scripts/verify/lib/changed-paths.js", scope: "(top)", line: '{ re: /^scripts\\/verify\\/lib\\/gate-stamp\\.js$/, why: "the one writer and reader of a gate record" },', reason: "a HARNESS row names the gate record's writer; the lister reads no record" },
  { file: "scripts/verify/lib/gate-stamp.js", scope: "write", match: /^if \(!delta \|\| !SHA\.test\(delta\.parent/, reason: "the writer checks the parent, base and evidence a delta record embeds; it writes the record and reads none" },
  { file: "scripts/verify/merge-gate.js", scope: "deltaPlanUnchecked", match: /^(?:const covering = recordCovers\(cwd, parentStamp, base\);|else if \(!covering|const stampBase = base;)/, reason: "the delta selector reads the parent record's own range to decide whether to narrow or fall back to the whole-range rows; every fallback runs them and none is skipped" },
];

const glob = (pattern) => new RegExp("^" + pattern.replace(/\./g, "\\.").replace(/\*/g, "[^/]*") + "$");

function expand(root, pattern) {
  if (!pattern.includes("*")) return [pattern];
  const dir = path.dirname(pattern);
  return fs.readdirSync(path.join(root, dir)).map((f) => dir + "/" + f).filter((f) => glob(pattern).test(f)).sort();
}

// A project.yml is read as the scripts XcodeGen puts in the project (projectYml): the other lines are blank, so a line
// keeps its number.
function readSource(root, rel) {
  const text = fs.readFileSync(path.join(root, rel), "utf8");
  return /\.ya?ml$/.test(rel) ? projectYml(root, rel, text).text : text;
}

const isFile = (root, rel) => {
  try {
    return fs.statSync(path.join(root, rel)).isFile();
  } catch {
    return false;
  }
};

// Every script a row names: a scripts/ path, node functions/test/calendar-oracle/<name>.js, or buildslot (which execs
// scripts/build-slot.sh's target).
function rowScripts(row) {
  const out = [];
  const tokens = row.split(/\s+/);
  tokens.forEach((token, i) => {
    if (/^(\.\/)?scripts\//.test(token)) out.push(token.replace(/^\.\//, ""));
    else if (/(^|\/)buildslot$/.test(token)) out.push("scripts/build-slot.sh");
    else if (tokens[i - 1] === "node" && /^functions\/test\/calendar-oracle\/[\w-]+\.js$/.test(token)) out.push(token);
  });
  return out;
}

// A script path in a line: an optional $VAR/, ./ or ../ start, folders, and a name with a script extension.
const SCRIPT_PATH = /(?<![\w.\/$-])((?:\$\{?\w+\}?\/|~\/)?(?:[\w.-]+\/)*[\w-][\w.-]*\.(?:sh|js|mjs|cjs|py))(?![\w.\/-])/g;
// What may stand before a path a shell line runs or sources: a command start, or a runner word, then flags and VAR=x.
const RUNS = /(?:^|[;&|({!]|\$\(|\b(?:then|do|else|if|elif|while|until|exec|time|env|xargs|source|bash|sh|zsh|node))\s*$|(?:^|[\s;&|])\.\s+$/;
const SPAWNS = /(?:\bspawn|\bspawnSync|(?<!\.)\bexec|\bexecSync|\bexecFile|\bexecFileSync|\bfork)\(/;
// Folders whose scripts belong to the gate. App and functions code that a check reads as data is not followed.
const FOLLOWED = /^(?:scripts|parentodo-ios\/scripts|\.agents\/skills|functions\/tools)\//;

// A shell line as the check reads it: a command substitution with no script path in it becomes $X, a quoted string with
// a space in it (a message) is blanked, and the other quotes drop. So source "$(dirname "$0")/lib/x.sh" || exit 1 reads
// as source $X/lib/x.sh || exit 1. A path in any other place (a VAR=path, an argument of bg_start) is named: it is
// followed, but only a path in a run position must resolve.
function shellRuns(line) {
  const code = line
    .replace(/\$\((?:[^()]|\([^()]*\))*\)/g, (m) => (/\.(?:sh|js|mjs|cjs|py)\b/.test(m) ? m : "$X"))
    .replace(/"[^"]*"|'[^']*'/g, (m) => (/\s/.test(m) ? '""' : m.slice(1, -1)))
    .replace(/\s+#\s.*$/, "");
  const ran = [];
  for (const m of code.matchAll(SCRIPT_PATH)) {
    const before = code.slice(0, m.index).replace(/(?:\s+-[\w-]+(?:=\S*)?|\s*\b\w+=\S*\s)+\s*$/, " ");
    ran.push(RUNS.test(before) ? { script: m[1] } : { script: m[1], named: true });
  }
  for (const m of code.matchAll(DYNAMIC_PATH)) {
    if (RUNS.test(code.slice(0, m.index).replace(/(?:\s+-[\w-]+(?:=\S*)?|\s*\b\w+=\S*\s)+\s*$/, " "))) ran.push({ dynamic: true });
  }
  if (INLINE_PROGRAM.test(line.replace(/\s+#\s.*$/, ""))) ran.push({ inline: true });
  return ran;
}

// A script whose own name holds a variable ("$dir/step-$s.sh"), and a shell or interpreter given its program inline.
const DYNAMIC_PATH = /(?:^|[\s;&|({])((?:\S*\/)?[\w.-]*\$\{?\w+\}?[\w.${}-]*\.(?:sh|js|mjs|cjs|py))(?![\w.\/-])/g;
const INLINE_PROGRAM = /(?:^|[;&|({\s])(?:node|python3?|ruby|perl)\s+(?:-[\w-]+\s+)*-e\b|(?:^|[;&|({\s])(?:ba|z)?sh\s+(?:-\w+\s+)*-c\b/;

// A JS line runs a script when it calls child_process, or a function (or const arrow) of the file that does; a script
// path in any other line (a NODE_OPTIONS --require, a list) is named. A string constant (const NAME = "text", or
// NAME + "text" of one) stands for its name.
function jsRuns(text) {
  const consts = new Map();
  for (const m of text.matchAll(/^const (\w+) = (?:(\w+) \+ )?"([^"\n]*)";$/gm)) {
    if (m[2] === undefined) consts.set(m[1], m[3]);
    else if (consts.has(m[2])) consts.set(m[1], consts.get(m[2]) + m[3]);
  }
  const lines = text.split("\n");
  const arrows = new Map();
  lines.forEach((l, i) => {
    const m = /^const (\w+) = (?:async )?(?:\([^)]*\)|\w+) => /.exec(l);
    if (!m) return;
    let end = i;
    while (/\{\s*$/.test(l) && end < lines.length - 1 && !/^\}/.test(lines[end])) end++;
    arrows.set(m[1], [i, end]);
  });
  const runners = [...functions(lines), ...arrows].filter(([, [a, b]]) => lines.slice(a, b + 1).some((l) => SPAWNS.test(l))).map(([name]) => name);
  const runs = (line) => SPAWNS.test(line) || runners.some((fn) => new RegExp("\\b" + fn + "\\(").test(line));
  return (line) => {
    const code = line
      .replace(/\b\w+\b/g, (w) => (consts.has(w) ? '"' + consts.get(w) + '"' : w))
      .replace(/path\.(?:join|resolve)\(([^()]*)\)/g, (m, args) => '"' + [...args.matchAll(/"([^"]*)"/g)].map((a) => a[1]).join("/") + '"');
    const named = !runs(line);
    return [...code.matchAll(/["'\x60]([^"'\x60\s]+\.(?:sh|js|mjs|cjs|py))["'\x60]/g)].map((m) => ({ script: m[1], named }));
  };
}

// The repo file a script path names: the path and each tail of it, from the file's folder, its parents, the top of the
// repo, parentodo-ios and functions (the folders a $SCRIPT_DIR, $root or $IOS_DIR can name).
function resolve(root, rel, script) {
  const parts = script.replace(/^(?:\$\{?\w+\}?|~)\//, "").split("/");
  const dir = path.dirname(rel);
  const bases = [dir, path.dirname(dir), path.dirname(path.dirname(dir)), ".", "parentodo-ios", "functions"];
  const tails = parts.map((_, k) => parts.slice(k).join("/"));
  return tails.flatMap((tail) => bases.map((base) => path.normalize(path.join(base, tail)))).find((p) => !p.startsWith("..") && isFile(root, p));
}

// The scripts this file pulls in: a shim's implementation, a relative require, and every script it runs or sources
// (bash/sh/zsh/node <path>, ./path, "$dir/x.sh", source x || ..., a child_process call). A named script the check
// cannot find is a problem, so a stamp read there would not go unseen. A path that is all variable (a generated ports
// file, a check id) is not followed, and neither are tests.
function pulled(root, rel, text, problems, warnings) {
  const out = [];
  const shim = /Entry-point shim\. Implementation: (scripts\/\S+)/.exec(text);
  if (shim) out.push(shim[1]);
  const js = /\.(?:js|mjs|cjs)$/.test(rel);
  const runs = js ? jsRuns(text) : shellRuns;
  text.split("\n").forEach((line, i) => {
    if (comment(rel, line)) return;
    if (js) {
      for (const m of line.matchAll(/require\(\s*(["'])(\.\.?\/[^"']+)\1\s*\)/g)) {
        const p = path.normalize(path.join(path.dirname(rel), m[2]));
        const found = [p, p + ".js", p + "/index.js"].find((f) => isFile(root, f));
        if (found) out.push(found);
      }
      if (/\brequire\(\s*[^"'\s)]/.test(line.replace(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/g, '""'))) warnings.push("GATE-NO-SKIP warning: " + rel + ":" + (i + 1) + " requires a module by a computed path (" + line.trim() + "), so the check does not follow it. Fix: require it by a literal relative path.");
    }
    for (const { script, named, dynamic, inline } of runs(line)) {
      if (dynamic || inline) {
        warnings.push("GATE-NO-SKIP warning: " + rel + ":" + (i + 1) + (dynamic ? " runs a script by a name built from a variable" : " runs an inline program") + " (" + line.trim() + "), so the check does not follow it. Fix: if it reads a stamp, pass or cache, give it a MERGE_GATE branch; run a script file by a literal name so the check scans it.");
        continue;
      }
      if (/\.test\.js$/.test(script)) continue;
      const found = resolve(root, rel, script);
      if (found && FOLLOWED.test(found)) out.push(found);
      else if (!found && !named) problems.push("GATE-NO-SKIP: " + rel + (/^\s*(?:source|\.)\s/.test(line) ? " sources" : " runs") + " a script the check cannot find (" + line.trim() + "), so a stamp read there would go unseen, at " + rel + ":" + (i + 1) + ". Fix: name it by a path from the file's folder, its parent or the top of the repo, or teach resolve() in scripts/verify/check-gate-no-skip.js the folder.");
    }
  });
  return out;
}

function closure(root, gates, problems, warnings = []) {
  const queue = FIXED.flatMap((p) => expand(root, p));
  for (const row of Object.values(gates).flat()) {
    const scripts = rowScripts(row);
    if (!scripts.length) problems.push("GATE-NO-SKIP: the merge gate row '" + row + "' names no script under scripts/, so the check cannot scan what it runs, at scripts/verify/diff-risk.js:1. Fix: start the row with a script under scripts/ (or node scripts/...), or teach rowScripts() in scripts/verify/check-gate-no-skip.js the command.");
    for (const s of scripts) {
      if (!isFile(root, s)) problems.push("GATE-NO-SKIP: the merge gate row '" + row + "' runs " + s + ", which does not exist, at scripts/verify/diff-risk.js:1. Fix: name a script that exists.");
      else queue.push(s);
    }
  }
  const seen = new Set();
  while (queue.length) {
    const rel = queue.shift();
    if (seen.has(rel)) continue;
    seen.add(rel);
    queue.push(...pulled(root, rel, readSource(root, rel), problems, warnings));
    if (/\.ya?ml$/.test(rel)) queue.push(...projectYml(root, rel, fs.readFileSync(path.join(root, rel), "utf8")).follow);
  }
  return [...seen].sort();
}

// Top-level functions: name -> [first line, last line] (0-based), shell "name() {" or JS "function name(" up to the
// first "}" at the start of a line.
function functions(lines) {
  const out = new Map();
  for (let i = 0; i < lines.length; i++) {
    const m = /^(?:function\s+)?([A-Za-z_][\w:-]*)\s*\(\)\s*\{/.exec(lines[i]) || /^(?:async\s+)?function\s*\*?\s*([\w$]+)\s*\(/.exec(lines[i]);
    if (!m) continue;
    let end = i;
    const oneLine = /\{.*\}\s*;?\s*$/.test(lines[i].slice(m[0].length - 1));
    while (!oneLine && end < lines.length - 1 && !/^\}/.test(lines[end])) end++;
    out.set(m[1], [i, end]);
    i = end;
  }
  return out;
}

const comment = (rel, line) => (rel.endsWith(".js") ? /^\s*(\/\/|\*)/ : /^\s*#/).test(line);

function scan(root, rel) {
  const lines = readSource(root, rel).split("\n");
  const yml = /\.ya?ml$/.test(rel);
  const fns = yml ? projectYml(root, rel, fs.readFileSync(path.join(root, rel), "utf8")).scopes : functions(lines);
  const scopeOf = (i) => {
    for (const [name, [a, b]] of fns) if (i >= a && i <= b) return name;
    return "(top)";
  };
  const body = new Map([["(top)", []]]);
  lines.forEach((line, i) => {
    const s = scopeOf(i);
    if (!body.has(s)) body.set(s, []);
    body.get(s).push(line);
  });
  const gateFns = [...body].filter(([s, ls]) => s !== "(top)" && ls.some((l) => !comment(rel, l) && GATE_CONDITION.test(l))).map(([s]) => s);
  const callsGate = (l) => !yml && gateFns.some((fn) => new RegExp("(^|[^\\w-])" + fn.replace(/[$]/g, "\\$") + "($|[^\\w-])").test(l));
  const gateLine = (l) => !comment(rel, l) && (GATE_CONDITION.test(l) || callsGate(l));
  // A function counts as a whole; the top level of a long script would hide any read, so there it must be near.
  const readsGate = (s, i) => (s === "(top)"
    ? lines.some((l, j) => Math.abs(i - j) <= TOP_WINDOW && scopeOf(j) === "(top)" && gateLine(l))
    : body.get(s).some(gateLine));
  const hits = [];
  lines.forEach((line, i) => {
    const code = rel.endsWith(".js") ? line : line.replace(/\s+#\s.*$/, "");
    if (comment(rel, line) || !HIT.some((re) => re.test(code))) return;
    const scope = scopeOf(i);
    if (!readsGate(scope, i)) hits.push({ file: rel, n: i + 1, scope, line: line.trim() });
  });
  return hits;
}

const allowed = (hit) => ALLOW.find((a) => glob(a.file).test(hit.file) && (a.scope === undefined || a.scope === hit.scope) && (a.line === undefined || a.line === hit.line) && (a.match === undefined || a.match.test(hit.line)) && (a.lines === undefined || a.lines.includes(hit.line)));

// project.yml as XcodeGen reads it. Ruby's YAML parser gives the tree with the line of each node, so a block, folded,
// quoted, escaped or flow script reads as its decoded text, at any depth: every *Scripts list (preBuildScripts,
// postCompileScripts, postBuildScripts, an aggregate target's buildScripts), build rule, scheme or target-scheme
// action, and options.preGenCommand and postGenCommand. A phase's path: is followed. Anything else that may run code
// (a legacy target, an include, an alias, an unknown phase or action key, a phase shell other than
// /bin/sh, bash or zsh, a script key elsewhere) is a form, which fails unless ALLOW names its line.
const YML_TREE = 'def n(x) l = x.start_line + 1; case x when Psych::Nodes::Scalar then { "l" => l, "v" => x.value, "b" => [Psych::Nodes::Scalar::LITERAL, Psych::Nodes::Scalar::FOLDED].include?(x.style) } ' +
  'when Psych::Nodes::Sequence then { "l" => l, "s" => x.children.map { |c| n(c) } } when Psych::Nodes::Mapping then { "l" => l, "m" => x.children.each_slice(2).map { |k, v| [n(k), n(v)] } } ' +
  'else { "l" => l, "alias" => true } end end; d = Psych.parse_file(ARGV[0]); puts JSON.generate(d && n(d.root))';
const YML_PHASE_KEYS = new Set(["name", "script", "path", "shell", "inputFiles", "outputFiles", "inputFileLists", "outputFileLists", "basedOnDependencyAnalysis", "showEnvVars", "runOnlyWhenInstalling", "discoveredDependencyFile"]);
const YML_ACTION_KEYS = new Set(["name", "script", "settingsTarget"]);
const YML_SHELL = /^\/bin\/(?:sh|bash|zsh)$/;
const ymlRead = new Map();

function projectYml(root, rel, text) {
  const key = root + "\0" + rel + "\0" + text;
  if (!ymlRead.has(key)) ymlRead.set(key, readProjectYml(root, rel, text));
  return ymlRead.get(key);
}

function readProjectYml(root, rel, text) {
  const parsed = spawnSync("ruby", ["-ryaml", "-rjson", "-e", YML_TREE, path.join(root, rel)], { encoding: "utf8" });
  if (parsed.status !== 0) return { text: "", scopes: new Map(), follow: [], forms: [], error: ((parsed.stderr || "") + (parsed.error ? parsed.error.message : "")).trim().split("\n")[0] || "ruby exited " + parsed.status };
  const scripts = [];
  const follow = [];
  const forms = [];
  const form = (node, why) => forms.push({ n: node.l, why });
  const script = (node, scope) => (typeof node.v === "string" ? scripts.push({ node, scope }) : form(node, "is a script that is not a text value"));
  const nameOf = (item, what) => what + " " + String((item.m.find(([k]) => k.v === "name") || [])[1]?.v ?? "at line " + item.l);
  const list = (node, each) => (node.s ? node.s.forEach((item) => (item.m ? each(item) : form(item, "is a list item that is not a mapping"))) : form(node, "is a phase or action list that is not a list"));
  const keys = (item, known, onKey) => item.m.forEach(([k, v]) => (known.has(k.v) ? onKey(k.v, v) : form(k, "is a key check 76 does not read (" + k.v + ")")));
  const phase = (item) => keys(item, YML_PHASE_KEYS, (k, v) => {
    if (k === "script") script(v, nameOf(item, "phase"));
    else if (k === "path") {
      const file = path.normalize(path.join(path.dirname(rel), String(v.v)));
      if (typeof v.v === "string" && isFile(root, file)) follow.push(file);
      else form(v, "names a phase file check 76 cannot find (" + v.v + ")");
    } else if (k === "shell" && !YML_SHELL.test(String(v.v))) form(v, "runs its phase with a shell check 76 does not read (" + v.v + ")");
  });
  const action = (item) => keys(item, YML_ACTION_KEYS, (k, v) => k === "script" && script(v, nameOf(item, "action")));
  const rule = (item) => item.m.forEach(([k, v]) => k.v === "script" && script(v, nameOf(item, "build rule")));
  const visit = (node) => {
    if (node.alias) return form(node, "is an alias, which check 76 does not resolve");
    if (node.s) return node.s.forEach(visit);
    for (const [k, v] of node.m || []) {
      if (/Scripts$/.test(k.v)) list(v, phase);
      else if (k.v === "buildRules") list(v, rule);
      else if (k.v === "preActions" || k.v === "postActions") list(v, action);
      else if (k.v === "preGenCommand" || k.v === "postGenCommand") script(v, k.v);
      else if (k.v === "legacy") form(k, "is a legacy target, whose tool and arguments check 76 does not read");
      else if (k.v === "include") form(k, "includes a spec file check 76 does not read");
      else if (/[sS]cript|Command$|Actions$/.test(String(k.v))) form(k, "may run code in a place check 76 does not read (" + k.v + ")");
      else visit(v);
    }
  };
  const tree = JSON.parse(parsed.stdout);
  if (tree) visit(tree);
  // Each script is a scope of its own, as a function is in a shell file, so a MERGE_GATE test clears only its own reads.
  const lines = text.split("\n").map(() => "");
  const scopes = new Map();
  for (const { node, scope } of scripts) {
    const at = [];
    node.v.replace(/\n$/, "").split("\n").forEach((line, k) => {
      const i = Math.min(node.l - 1 + (node.b ? 1 : 0) + k, lines.length - 1);
      lines[i] = lines[i] ? lines[i] + "; " + line : line;
      at.push(i);
    });
    scopes.set(scopes.has(scope) ? scope + " at line " + node.l : scope, [Math.min(...at), Math.max(...at)]);
  }
  return { text: lines.join("\n"), scopes, follow, forms };
}

function check(root) {
  const problems = [];
  const warnings = [];
  const { GATES } = require(path.join(root, "scripts/verify/diff-risk.js"));
  const files = closure(root, GATES, problems, warnings);
  const used = new Set();
  const hits = files.flatMap((f) => scan(root, f));
  for (const hit of hits) {
    const entry = allowed(hit);
    if (entry) {
      used.add(entry.lines ? entry.lines.indexOf(hit.line) + " " + ALLOW.indexOf(entry) : entry);
      continue;
    }
    problems.push("GATE-NO-SKIP: " + hit.file + " reads a stamp, pass or cache (" + hit.line + ") in " + (hit.scope === "(top)" ? "its top level" : /\.ya?ml$/.test(hit.file) ? "the " + hit.scope : hit.scope + "()") + ", which reads no MERGE_GATE, so the merge gate could skip work on a file its own user can write, at " + hit.file + ":" + hit.n + ". Fix: under MERGE_GATE=true do not read it (run the work and still record the pass), or add an entry with a one-line reason to ALLOW in scripts/verify/check-gate-no-skip.js.");
  }
  for (const a of ALLOW) {
    if (a.max === undefined) continue;
    const seen = hits.filter((hit) => glob(a.file).test(hit.file) && (a.scope === undefined || a.scope === hit.scope) && (a.line === undefined || a.line === hit.line) && (a.match === undefined || a.match.test(hit.line)));
    if (seen.length > a.max) problems.push("GATE-NO-SKIP: the ALLOW entry for " + a.file + " " + (a.scope ? a.scope + "() " : "") + "matches " + seen.length + " lines, more than the " + a.max + " allowed, at scripts/verify/check-gate-no-skip.js:1. Fix: remove the extra copy; an allowed skip line copied before its guard skips work the gate must run.");
  }
  for (const rel of files.filter((f) => /\.ya?ml$/.test(f))) {
    const text = fs.readFileSync(path.join(root, rel), "utf8");
    const { forms, error } = projectYml(root, rel, text);
    if (error) problems.push("GATE-NO-SKIP: " + rel + " could not be read as YAML by ruby (" + error + "), so no build phase in it is checked, at " + rel + ":" + ((/ line (\d+)/.exec(error) || [])[1] || 1) + ". Fix: install ruby (macOS ships /usr/bin/ruby), or repair the YAML the error names.");
    for (const f of forms) {
      const line = (text.split("\n")[f.n - 1] || "").trim();
      const entry = allowed({ file: rel, n: f.n, scope: "(top)", line });
      if (entry) used.add(entry.lines ? entry.lines.indexOf(line) + " " + ALLOW.indexOf(entry) : entry);
      else problems.push("GATE-NO-SKIP: " + rel + ":" + f.n + " " + f.why + " (" + line + "), so a read there would go unseen. Fix: write it as a phase (name, script or path, shell /bin/sh, file lists) of a *Scripts list, a build rule or a scheme action, or add an entry with a one-line reason to ALLOW in scripts/verify/check-gate-no-skip.js.");
    }
  }
  ALLOW.forEach((a, i) => {
    if (a.lines) {
      a.lines.forEach((line, k) => {
        if (!used.has(k + " " + i)) problems.push("GATE-NO-SKIP: the ALLOW entry for " + a.file + " " + (a.scope ? a.scope + "() " : "") + "lists '" + line + "', which matches no line any more, at scripts/verify/check-gate-no-skip.js:1. Fix: remove it from the entry.");
      });
      return;
    }
    if (!used.has(a)) problems.push("GATE-NO-SKIP: the ALLOW entry for " + a.file + " " + (a.scope ? a.scope + "() " : "") + (a.line ? "'" + a.line + "' " : "") + (a.match ? a.match + " " : "") + "matches no line any more, at scripts/verify/check-gate-no-skip.js:1. Fix: remove the entry.");
  });
  return { files, problems, warnings };
}

module.exports = { check };

if (require.main === module) {
  const at = process.argv.indexOf("--root");
  const root = path.resolve(at >= 0 ? process.argv[at + 1] : path.join(__dirname, "../.."));
  const { problems, warnings } = check(root);
  for (const w of warnings) console.log(w);
  for (const p of problems) console.log(p);
  process.exit(problems.length ? 1 : 0);
}
