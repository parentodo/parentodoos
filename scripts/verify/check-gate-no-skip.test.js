const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { check } = require("./check-gate-no-skip");

const REPO = path.resolve(__dirname, "../..");

// A copy of the gate scripts (no tests) that a case edits by text, so no case needs git history.
function tree(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "gate-no-skip-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const dir of ["scripts", "parentodo-ios/scripts", "functions/tools", "functions/test/calendar-oracle", "functions/src", ".agents/skills"]) {
    fs.cpSync(path.join(REPO, dir), path.join(root, dir), { recursive: true, filter: (src) => !/node_modules|\.test\.js$/.test(src) && (fs.statSync(src).isDirectory() || /\.(?:sh|js|py)$/.test(src)) });
  }
  fs.copyFileSync(path.join(REPO, "parentodo-ios/project.yml"), path.join(root, "parentodo-ios/project.yml"));
  const file = (rel) => path.join(root, rel);
  const edit = (rel, from, to) => {
    const text = fs.readFileSync(file(rel), "utf8");
    assert.ok(text.includes(from), rel + " no longer holds: " + from);
    fs.writeFileSync(file(rel), text.replace(from, () => to));
  };
  const addRow = (row) => edit("scripts/verify/diff-risk.js", "const FULL = [\n", "const FULL = [\n  " + JSON.stringify(row) + ",\n");
  const put = (rel, body) => {
    fs.mkdirSync(path.dirname(file(rel)), { recursive: true });
    fs.writeFileSync(file(rel), body, { mode: 0o755 });
  };
  return { root, file, edit, addRow, put, problems: () => check(root).problems, warnings: () => check(root).warnings };
}

test("today's tree passes", () => {
  assert.deepEqual(check(REPO).problems, []);
});

// 0d4121dd made --gate skip the render stamp; its parent's render_skip_prepare read the stamp with no MERGE_GATE branch.
test("render-skip.sh without its MERGE_GATE branch, as before 0d4121dd, fails in render_skip_prepare", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/lib/render-skip.sh", '  [ "${MERGE_GATE:-false}" = true ] && log "render suites run: the merge gate reads no render stamp"\n', "");
  fx.edit("scripts/build/lib/render-skip.sh", '[ "$force" = true ] || [ "${MERGE_GATE:-false}" = true ] && read_stamp=false', '[ "$force" = true ] && read_stamp=false');
  const problems = fx.problems();
  assert.ok(problems.length > 0, "the check passed a render-skip.sh that reads its stamp in the merge gate");
  for (const p of problems) assert.match(p, /^GATE-NO-SKIP: scripts\/build\/lib\/render-skip\.sh reads a stamp, pass or cache \(.*\) in render_skip_prepare\(\), which reads no MERGE_GATE, .* at scripts\/build\/lib\/render-skip\.sh:\d+\. Fix: /);
});

// Pre-review attack of gate-no-stamp F1: check 11 at b0219d2d ran its cached checker in the merge gate.
test("11-architecture.sh as of b0219d2d, which runs the cached checker in the merge gate, fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/checks.d/11-architecture.sh", 'if [ -x "$cached" ] && [ "${MERGE_GATE:-false}" != true ]; then', 'if [ -x "$cached" ]; then');
  fx.edit("scripts/verify/checks.d/11-architecture.sh", '  [ "${MERGE_GATE:-false}" != true ] || note="ARCH: the merge gate builds the architecture checker itself, about 5 minutes."\n', "");
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/verify\/checks\.d\/11-architecture\.sh reads a stamp, pass or cache \(touch "\$cache\/\$key" .*\) in its top level, which reads no MERGE_GATE, .* at scripts\/verify\/checks\.d\/11-architecture\.sh:\d+\. Fix: /m);
});

const STAMP_READ = 'line="$(cat "$(git rev-parse --git-dir)/new-row.stamp" 2>/dev/null || true)"\n';

test("a new GATES row whose script, or a lib it sources, reads a stamp without MERGE_GATE fails; with a MERGE_GATE branch it passes", (t) => {
  const fx = tree(t);
  fx.addRow("scripts/verify/new-row.sh --fast");
  fs.writeFileSync(fx.file("scripts/verify/new-row.sh"), '#!/bin/bash\nset -euo pipefail\nsource "$(dirname "$0")/lib/new-lib.sh"\n' + STAMP_READ);
  fs.writeFileSync(fx.file("scripts/verify/lib/new-lib.sh"), "lib_read() {\n  " + STAMP_READ + "}\n");
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/new-row\.sh reads .* in its top level, which reads no MERGE_GATE, .* at scripts\/verify\/new-row\.sh:4\. /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/lib\/new-lib\.sh reads .* in lib_read\(\), which reads no MERGE_GATE, .* at scripts\/verify\/lib\/new-lib\.sh:2\. /m);
  fs.writeFileSync(fx.file("scripts/verify/new-row.sh"), '#!/bin/bash\nset -euo pipefail\nsource "$(dirname "$0")/lib/new-lib.sh"\n[ "${MERGE_GATE:-false}" = true ] || ' + STAMP_READ);
  fs.writeFileSync(fx.file("scripts/verify/lib/new-lib.sh"), 'lib_read() {\n  [ "${MERGE_GATE:-false}" = true ] && return 0\n  ' + STAMP_READ + "}\n");
  assert.deepEqual(fx.problems(), []);
});

// The top level of local-build.sh reads MERGE_GATE once (the anchor replay notice), so the top level counts only near it.
test("a stamp read in the top level of local-build.sh, far from its MERGE_GATE lines, fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/local-build.sh", "#!/bin/bash\n", "#!/bin/bash\n" + STAMP_READ);
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/build\/local-build\.sh reads .* in its top level, which reads no MERGE_GATE, .* at scripts\/build\/local-build\.sh:2\. /m);
});

test("a row whose script is missing or that names no script, and a source line the check cannot find, fail", (t) => {
  const fx = tree(t);
  fx.addRow("scripts/verify/gone.sh");
  fx.addRow("make gate");
  fx.edit("scripts/verify/verify-arch.sh", "set -uo pipefail\n", 'set -uo pipefail\nsource "$SCRIPT_DIR/lib/gone-lib.sh"\n');
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: the merge gate row 'scripts\/verify\/gone\.sh' runs scripts\/verify\/gone\.sh, which does not exist, /m);
  assert.match(found, /^GATE-NO-SKIP: the merge gate row 'make gate' names no script under scripts\/, /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/verify-arch\.sh sources a script the check cannot find \(source "\$SCRIPT_DIR\/lib\/gone-lib\.sh"\), .* at scripts\/verify\/verify-arch\.sh:3\. /m);
});

test("an ALLOW entry that matches no line any more fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/lib/coverage-gate.sh", 'log "Coverage gate skipped: --phase did not select both unit and integration"', 'log "Coverage gate off: --phase did not select both unit and integration"');
  assert.deepEqual(fx.problems(), ["GATE-NO-SKIP: the ALLOW entry for scripts/build/lib/coverage-gate.sh coverage_gate() 'log \"Coverage gate skipped: --phase did not select both unit and integration\"' matches no line any more, at scripts/verify/check-gate-no-skip.js:1. Fix: remove the entry."]);
});

// Pre-review attack r3 of cal-tierb-gate, F1: the operationManifest entry matched part of its line, so a stamp read added
// to that same line passed.
test("a stamp read added to the operationManifest line that ALLOW names fails", (t) => {
  const fx = tree(t);
  fx.edit("functions/src/lifecycle-operations.js", "lease: null, attempt: 0,", 'lease: null, cached: require("fs").existsSync("/tmp/op.stamp"), attempt: 0,');
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: functions\/src\/lifecycle-operations\.js reads a stamp, pass or cache .* in operationManifest\(\), /m);
});

const STAMP_EXIT = '[ -f "$HOME/.parentodo/unit.stamp" ] && exit 0\n';
const readsIn = (found, rel) => assert.match(found, new RegExp("^GATE-NO-SKIP: " + rel.replace(/[.\/]/g, "\\$&") + " reads a stamp, pass or cache ", "m"), rel + " was not scanned");

// Pre-review attack r2 of gate-no-stamp, F2: check 76 followed only source lines, so a script the gate runs went unseen.
test("a script the gate runs as a command (bash/sh/zsh/node <path>, ./path, \"$dir/x.sh\", a JS spawn) or sources with a tail is scanned", (t) => {
  const fx = tree(t);
  fx.put("scripts/build/unit-step.sh", "#!/bin/bash\n" + STAMP_EXIT);
  fx.edit("scripts/build/local-build.sh", "#!/bin/bash\n", '#!/bin/bash\n"$SCRIPT_DIR/unit-step.sh"\n');
  fx.edit("scripts/verify/check-schemes.js", "#!/usr/bin/env node\n", '#!/usr/bin/env node\nif (require("fs").existsSync(".git/schemes.stamp")) process.exit(0);\n');
  fx.put("scripts/verify/lib/suite-extra.sh", "suite_extra() {\n  " + STAMP_EXIT + "}\n");
  fx.edit("scripts/verify/run-functions-emulator-suite.sh", "set -euo pipefail\n", 'set -euo pipefail\nsource "$(dirname "$0")/lib/suite-extra.sh" || exit 1\n');
  for (const name of ["by-bash.sh", "by-sh.sh", "by-zsh.sh", "by-dot.sh"]) fx.put("scripts/verify/" + name, "#!/bin/bash\n" + STAMP_EXIT);
  fx.put("scripts/verify/by-node.js", 'if (require("fs").existsSync("x.stamp")) process.exit(0);\n');
  fx.put("scripts/verify/by-spawn.sh", "#!/bin/bash\n" + STAMP_EXIT);
  fx.put("scripts/verify/new-row.js", 'const { spawnSync } = require("node:child_process");\nconst path = require("node:path");\nspawnSync("bash", [path.join(__dirname, "by-spawn.sh")]);\n');
  fx.put("scripts/verify/new-row.sh", "#!/bin/bash\nbash scripts/verify/by-bash.sh --fast\nsh \"$SCRIPT_DIR/by-sh.sh\"\nzsh scripts/verify/by-zsh.sh\ncd scripts/verify && ./by-dot.sh\nnode \"$(dirname \"$0\")/by-node.js\" || exit 1\nnode scripts/verify/new-row.js\n");
  fx.addRow("scripts/verify/new-row.sh");
  const found = fx.problems().join("\n");
  for (const rel of ["scripts/build/unit-step.sh", "scripts/verify/check-schemes.js", "scripts/verify/lib/suite-extra.sh", "scripts/verify/by-bash.sh", "scripts/verify/by-sh.sh", "scripts/verify/by-zsh.sh", "scripts/verify/by-dot.sh", "scripts/verify/by-node.js", "scripts/verify/by-spawn.sh"]) readsIn(found, rel);
});

test("a script the gate runs by a name the check cannot find fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/verify-arch.sh", "set -uo pipefail\n", 'set -uo pipefail\nbash "$SCRIPT_DIR/lib/gone-step.sh" || status=1\n');
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/verify\/verify-arch\.sh runs a script the check cannot find \(bash "\$SCRIPT_DIR\/lib\/gone-step\.sh" \|\| status=1\), .* at scripts\/verify\/verify-arch\.sh:3\. /m);
});

// The [Lint] and [Arch] Detect phases of project.yml run parentodo-ios/scripts in every gate build.
test("a stamp read in parentodo-ios/scripts fails", (t) => {
  const fx = tree(t);
  fx.put("parentodo-ios/scripts/new-phase.sh", "#!/bin/bash\n" + STAMP_EXIT);
  readsIn(fx.problems().join("\n"), "parentodo-ios/scripts/new-phase.sh");
});

// Pre-review attack r2 of gate-no-stamp, F3: these pass and cache shapes named no HIT word.
test("a .ok marker, a Library/Caches path and a JS cacheDir read fail", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/lib/phases.sh", "\n", '\nprobe_ok() {\n  [ -f "$DERIVED_DATA_PATH/unit.ok" ] && return 0\n}\nprobe_caches() {\n  [ -x "$HOME/Library/Caches/parentodo-x/bin" ] && return 0\n}\n');
  fx.edit("scripts/verify/check-localization-tables.js", "#!/usr/bin/env node\n", '#!/usr/bin/env node\nconst cacheDir = require("path").join(require("os").homedir(), ".l10n");\nif (require("fs").existsSync(cacheDir + "/ok")) process.exit(0);\n');
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: scripts\/build\/lib\/phases\.sh reads .* in probe_ok\(\), /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/build\/lib\/phases\.sh reads .* in probe_caches\(\), /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/check-localization-tables\.js reads a stamp, pass or cache \(if \(require\("fs"\)\.existsSync\(cacheDir/m);
});

// Pre-review attack r2 of gate-no-stamp, F5: a MERGE_GATE word in a log line cleared the stamp read beside it.
test("a MERGE_GATE word counts only in a condition, not in a log line", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/lib/phases.sh", "\n", '\nprobe_logged() {\n  log "gate=$MERGE_GATE"\n  [ -f "$DERIVED_DATA_PATH/unit.stamp" ] && return 0\n}\nprobe_case() {\n  case "${MERGE_GATE:-false}" in true) return 1 ;; esac\n  [ -f "$DERIVED_DATA_PATH/unit.stamp" ] && return 0\n}\n');
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: scripts\/build\/lib\/phases\.sh reads .* in probe_logged\(\), /m);
  assert.doesNotMatch(found, /in probe_case\(\)/);
});

// Pre-review attack r2 of gate-no-stamp, F4: an ALLOW entry for a whole function or top level passed a new read there.
test("a new read in a function or top level that ALLOW names for other lines fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/checks.d/50-functions-tests.sh", 'status=0\ncase "$plan" in', '[ -f "$cache/tests-passed" ] && exit 0\nstatus=0\ncase "$plan" in');
  const run = fx.file("scripts/verify/run-checks.sh");
  fs.writeFileSync(run, fs.readFileSync(run, "utf8").replace(/^record\(\) \{\n/m, (m) => m + '  [ -f "$home/.git/all.stamp" ] && exit 0\n'));
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/checks\.d\/50-functions-tests\.sh reads a stamp, pass or cache \(\[ -f "\$cache\/tests-passed" \] && exit 0\) in its top level, /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/run-checks\.sh reads a stamp, pass or cache \(\[ -f "\$home\/\.git\/all\.stamp" \] && exit 0\) in record\(\), /m);
});

// Pre-review attack r2 of gate-no-stamp, F2: shapes the first follow missed on the real tree.
test("the closure holds the scripts the gate runs today", () => {
  const { files } = check(REPO);
  for (const rel of [".agents/skills/formal-date-scheduler/check.sh", ".agents/skills/formal-date-scheduler/check-traces-current.sh", ".agents/skills/formal-date-scheduler/export-traces.sh", "scripts/verify/run-rules-suite.sh", "parentodo-ios/scripts/gate-stamp.sh", "scripts/build/sim-guard.sh"]) {
    assert.ok(files.includes(rel), rel + " is not in the closure");
  }
});

test("a script passed to a runner function, run in a quoted substitution, or spawned by a JS arrow wrapper is scanned", (t) => {
  const fx = tree(t);
  for (const name of ["by-arg.sh", "by-subst.sh", "by-arrow.sh"]) fx.put("scripts/verify/" + name, "#!/bin/bash\n" + STAMP_EXIT);
  fx.edit("scripts/build/local-build.sh", "#!/bin/bash\n", '#!/bin/bash\nbg_start "a suite" "$(pass_log rules)" "$SCRIPT_DIR/../verify/by-arg.sh"\nout="$(bash "$SCRIPT_DIR/../verify/by-subst.sh" 2>&1)"\n');
  fx.put("scripts/verify/new-row.js", 'const { spawnSync } = require("node:child_process");\nconst STEP = "scripts/verify/by-arrow.sh";\nconst run = (rel) => {\n  return spawnSync("bash", [rel]);\n};\nrun(STEP);\n');
  fx.addRow("node scripts/verify/new-row.js");
  const found = fx.problems().join("\n");
  for (const rel of ["scripts/verify/by-arg.sh", "scripts/verify/by-subst.sh", "scripts/verify/by-arrow.sh"]) readsIn(found, rel);
});

test("an ALLOW lines item that matches no line any more fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/build/lib/render-skip.sh", "printf 'parentodo-render-suites.%s.stamp\\n' \"$1\"", "printf 'parentodo-render-suites.%s.stamp\\n' \"${1}\"");
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: the ALLOW entry for scripts\/build\/lib\/render-skip\.sh render_stamp_name\(\) lists 'printf 'parentodo-render-suites\.%s\.stamp\\n' "\$1"', which matches no line any more, /m);
});

// Pre-review attack r3 of gate-no-stamp, G1: every gate xcodebuild runs the preBuildScripts of project.yml.
test("a stamp read in an inline project.yml build phase, or in a script it runs, fails", (t) => {
  const fx = tree(t);
  fx.edit("parentodo-ios/project.yml", "          set -euo pipefail\n          /bin/bash \"${SRCROOT}/scripts/check-habit-identifiers.sh\"\n", "          set -euo pipefail\n          [ -f \"$DERIVED_FILE_DIR/extra.stamp\" ] && exit 0\n          /bin/bash \"${SRCROOT}/../scripts/build/phase-extra.sh\"\n          /bin/bash \"${SRCROOT}/scripts/check-habit-identifiers.sh\"\n");
  fx.put("scripts/build/phase-extra.sh", "#!/bin/bash\n" + STAMP_EXIT);
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: parentodo-ios\/project\.yml reads a stamp, pass or cache \(\[ -f "\$DERIVED_FILE_DIR\/extra\.stamp" \] && exit 0\) in the phase \[Audit\] Check notification and mutation contracts, .* at parentodo-ios\/project\.yml:\d+\. /m);
  readsIn(found, "scripts/build/phase-extra.sh");
});

// G2: an ALLOW pattern that matches part of a line cleared a new read on the same line.
test("a stamp read on the same line as an allowed skip record or run-checks record fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/preflight/checks-scripts.sh", "\n", '\ncheck_extra() { [ -f "$HOME/.extra.stamp" ] && { record extra info true false "skipped: no guard" none; return 0; }; }\n');
  fx.edit("scripts/verify/run-checks.sh", 'record all - ${passed_all[@]+"${passed_all[@]}"}\n', 'record all - ${passed_all[@]+"${passed_all[@]}"} || true; [ -f "$home/.git/all.stamp" ] && exit 0\n');
  const found = fx.problems().join("\n");
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/preflight\/checks-scripts\.sh reads .* in check_extra\(\), /m);
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/run-checks\.sh reads .* in its top level, /m);
});

// Issue 150: the harness gate row must never take a lane's script-test stamp, so its guard is part of the allowed line.
test("checks-scripts.sh without the harness-gate guard on its stamp read fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/preflight/checks-scripts.sh", 'if [ "${PARENTODO_HARNESS_GATE:-}" != 1 ] && [ -n "$digest" ] && [ -n "$stamp" ]', 'if [ -n "$digest" ] && [ -n "$stamp" ]');
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/verify\/preflight\/checks-scripts\.sh reads a stamp, pass or cache .* in check_script_tests\(\), /m);
});

// Issue 150: the closure record is a skip too, so its guard must be part of the allowed line.
test("checks-scripts.sh without the harness-gate guard on its closure-record skip fails", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/preflight/checks-scripts.sh", 'if [ "${PARENTODO_HARNESS_GATE:-}" != 1 ] && [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches', 'if [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches');
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/verify\/preflight\/checks-scripts\.sh reads .* in check_script_tests\(\), /m);
});

test("a wrapped closure-record call without its harness guard fails", (t) => {
  const fx = tree(t);
  const guarded = '  if [ "${PARENTODO_HARNESS_GATE:-}" != 1 ] && [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches "$root" "$base" "$tests" "$digest"; then';
  fx.edit("scripts/verify/preflight/checks-scripts.sh", guarded, '  if [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches \\\n    "$root" "$base" "$tests" "$digest"; then\n' + guarded);
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: scripts\/verify\/preflight\/checks-scripts\.sh reads .* in check_script_tests\(\), /m);
});

// A lane can copy an allowed skip pair above the guards; the text is allowed, so the count must catch it.
test("a copied allowed skip pair before the guards fails", (t) => {
  const fx = tree(t);
  const pair = '  ok "script tests skipped: inputs unchanged since the last pass (${#list[@]} files)"\n  record script_tests info true false "skipped: inputs unchanged since the last pass" none\n  return\n';
  fx.edit("scripts/verify/preflight/checks-scripts.sh", "check_script_tests() {\n", "check_script_tests() {\n" + pair);
  assert.match(fx.problems().join("\n"), /matches 3 lines, more than the 2 allowed/);
});

// G3: a run form the check cannot follow warns with file:line; single-quoted and extensionless requires are followed.
test("a line the check cannot follow warns with its file and line; a single-quoted extensionless require is followed", (t) => {
  const fx = tree(t);
  fx.edit("scripts/verify/verify-arch.sh", "set -uo pipefail\n", 'set -uo pipefail\nfor s in extra; do bash "$SCRIPT_DIR/step-$s.sh"; done\nnode -e \'process.exit(0)\'\nbash -c "true"\n');
  fx.edit("scripts/verify/check-schemes.js", "#!/usr/bin/env node\n", "#!/usr/bin/env node\nconst extra = require(path.join(__dirname, \"lib\", \"l10n-extra2\"));\nconst viaQuote = require('./lib/l10n-extra');\n");
  fx.put("scripts/verify/lib/l10n-extra.js", 'if (require("fs").existsSync("x.stamp")) process.exit(0);\n');
  const warned = fx.warnings().join("\n");
  assert.match(warned, /^GATE-NO-SKIP warning: scripts\/verify\/verify-arch\.sh:3 runs a script by a name built from a variable /m);
  assert.match(warned, /^GATE-NO-SKIP warning: scripts\/verify\/verify-arch\.sh:4 runs an inline program /m);
  assert.match(warned, /^GATE-NO-SKIP warning: scripts\/verify\/verify-arch\.sh:5 runs an inline program /m);
  assert.match(warned, /^GATE-NO-SKIP warning: scripts\/verify\/check-schemes\.js:2 requires a module by a computed path /m);
  readsIn(fx.problems().join("\n"), "scripts/verify/lib/l10n-extra.js");
});

// G4: more pass and cache shapes.
test("a .timestamp, .sha, .done, -nt, .cache, gate-stamp and JS CACHE read fails", (t) => {
  const fx = tree(t);
  const shapes = [
    '[ "$(cat "$DERIVED_DATA_PATH/unit.timestamp")" = "$key" ] && return 0',
    '[ "$(cat "$DERIVED_DATA_PATH/unit.sha")" = "$key" ] && return 0',
    '[ -f "$DERIVED_DATA_PATH/unit.done" ] && return 0',
    '[ "$DERIVED_DATA_PATH/unit.log" -nt "$IOS_DIR/Parentodo/Sources" ] && return 0',
    '[ -f "$HOME/.cache/parentodo/unit-passed" ] && return 0',
    '[ -f "$DERIVED_DATA_PATH/gate-stamp" ] && return 0',
  ];
  fx.edit("scripts/build/lib/phases.sh", "\n", "\n" + shapes.map((s, i) => "probe_" + i + "() {\n  " + s + "\n}\n").join(""));
  fx.edit("scripts/verify/check-localization-tables.js", "#!/usr/bin/env node\n", '#!/usr/bin/env node\nconst CACHE = require("os").tmpdir();\nif (require("fs").existsSync(CACHE + "/ok")) process.exit(0);\n');
  const found = fx.problems().join("\n");
  shapes.forEach((_, i) => assert.match(found, new RegExp("^GATE-NO-SKIP: scripts/build/lib/phases\\.sh reads .* in probe_" + i + "\\(\\), ", "m")));
  assert.match(found, /^GATE-NO-SKIP: scripts\/verify\/check-localization-tables\.js reads a stamp, pass or cache \(const CACHE = /m);
});

// Pre-review attack r4 of gate-no-stamp, N1, and r2 of gate-no-stamp-2, Q1, Q2 and Q11: check 76 read project.yml as
// text, so a script XcodeGen takes in another YAML form, list or key went unseen. It now reads the parsed file.
const READ = '[ -f "$DERIVED_FILE_DIR/extra.stamp" ] && exit 0';
const PHASE_FILE = "scripts/build/phase-extra.sh";
const PHASE_MARK = "    settings:\n      base:\n        # Xcode 27.3";
const TARGET_MARK = "targets:\n  Parentodo:\n";
const OPTIONS_MARK = "  generateEmptyDirectories: true\n";
const SCHEMES_MARK = "\nschemes:\n";
const at = (mark, yaml) => (text) => text.replace(mark, () => (mark === PHASE_MARK ? yaml + "\n" + mark : mark === SCHEMES_MARK ? "\n" + yaml + mark : mark + yaml));
const ymlCase = (t, change) => {
  const fx = tree(t);
  fx.put(PHASE_FILE, "#!/bin/bash\n" + STAMP_EXIT);
  const rel = "parentodo-ios/project.yml";
  const text = fs.readFileSync(fx.file(rel), "utf8");
  for (const mark of [PHASE_MARK, TARGET_MARK, OPTIONS_MARK, SCHEMES_MARK]) assert.ok(text.includes(mark), "project.yml no longer holds: " + mark);
  fs.writeFileSync(fx.file(rel), change(text));
  const found = fx.problems().join("\n");
  assert.doesNotMatch(found, /could not be read as YAML/);
  return found;
};
const YML_READS = {
  "folded block": at(PHASE_MARK, `      - name: "[Extra]"\n        script: >\n          ${READ}\n`),
  "indentation indicator": at(PHASE_MARK, `      - name: "[Extra]"\n        script: |2\n          ${READ}\n`),
  "block with a comment": at(PHASE_MARK, `      - name: "[Extra]"\n        script: | # why\n          ${READ}\n`),
  "list item key": at(PHASE_MARK, `      - script: |\n          ${READ}\n        name: "[Extra]"\n`),
  "one-line list item key (k1c)": at(TARGET_MARK, `    postBuildScripts:\n      - script: test -f "$DERIVED_FILE_DIR/extra.stamp" && exit 0\n        name: "[Extra]"\n`),
  "multi-line quoted script": at(PHASE_MARK, `      - name: "[Extra]"\n        script: "set -e\n          ${READ.replace(/"/g, "'")}"\n`),
  "escaped letter in a quoted script": at(PHASE_MARK, '      - name: "[Extra]"\n        script: "[ -f \\"$DERIVED_FILE_DIR/extra.\\x73tamp\\" ] && exit 0"\n'),
  "flow mapping": at(PHASE_MARK, `      - {name: "[Extra]", script: "${READ.replace(/"/g, "'")}"}\n`),
  "list key with a comment": at(TARGET_MARK, `    postBuildScripts: # extra\n      - name: "[Extra]"\n        script: |\n          ${READ}\n`),
  "quoted list key": at(TARGET_MARK, `    "postBuildScripts":\n      - name: "[Extra]"\n        script: |\n          ${READ}\n`),
  "build rule": at(TARGET_MARK, `    buildRules:\n      - filePattern: "*.extra"\n        script: |\n          ${READ}\n`),
  "target scheme action": at(TARGET_MARK, `    scheme:\n      preActions:\n        - script: |\n            ${READ}\n`),
  "scheme action": at(SCHEMES_MARK, `aggregateTargets:\n  Extra:\n    scheme:\n      postActions:\n        - name: x\n          script: "${READ.replace(/"/g, "'")}"\n`),
  "postGenCommand": at(OPTIONS_MARK, `  postGenCommand: '${READ}'\n`),
};
const YML_FOLLOWS = {
  "phase path (k1k: postCompileScripts)": at(TARGET_MARK, "    postCompileScripts:\n      - name: \"[Extra]\"\n        path: ../" + PHASE_FILE + "\n"),
  "flow phase list with a path": at(TARGET_MARK, "    postBuildScripts: [{name: \"[Extra]\", path: ../" + PHASE_FILE + "}]\n"),
  "aggregate target buildScripts path": at(SCHEMES_MARK, "aggregateTargets:\n  Extra:\n    buildScripts:\n      - name: \"[Extra]\"\n        path: ../" + PHASE_FILE + "\n"),
  "preGenCommand": at(OPTIONS_MARK, "  preGenCommand: /bin/bash ../" + PHASE_FILE + "\n"),
};
test("a stamp read in a project.yml build phase, build rule, scheme action or gen command fails in any YAML form, and a phase file is followed", (t) => {
  for (const [form, change] of Object.entries(YML_READS)) assert.match(ymlCase(t, change), /^GATE-NO-SKIP: parentodo-ios\/project\.yml reads a stamp, pass or cache \(.*extra\.stamp.* at parentodo-ios\/project\.yml:\d+\. /m, form + ": the read was not seen");
  for (const [form, change] of Object.entries(YML_FOLLOWS)) readsIn(ymlCase(t, change), PHASE_FILE);
});

const YML_UNREAD = {
  "include": (text) => "include:\n  - extra.yml\n" + text,
  "legacy target": (text) => text.replace(TARGET_MARK, () => "targets:\n  Extra:\n    type: \"\"\n    platform: iOS\n    legacy:\n      toolPath: /bin/bash\n      arguments: ../" + PHASE_FILE + "\n" + TARGET_MARK.slice("targets:\n".length)),
  "alias": (text) => "x-extra: &extra\n  - name: \"[Extra]\"\n" + at(TARGET_MARK, "    postBuildScripts: *extra\n")(text),
  "merge key": (text) => "x-extra: &extra\n  postBuildScripts: []\n" + at(TARGET_MARK, "    <<: *extra\n")(text),
  "script as an alias (c13)": (text) => "x-hidden: &hidden \"" + READ.replace(/"/g, '\\"') + "\"\n" + at(PHASE_MARK, '      - name: "[Extra]"\n        script: *hidden\n')(text),
  "alias in a list": (text) => "x-extra: &extra\n  postBuildScripts: []\n" + at(TARGET_MARK, "    dependencies:\n      - *extra\n")(text),
  "unknown action key": at(TARGET_MARK, "    scheme:\n      preActions:\n        - name: x\n          command: ../" + PHASE_FILE + "\n"),
  "unknown phase key": at(PHASE_MARK, '      - name: "[Extra]"\n        command: ../' + PHASE_FILE + "\n"),
  "phase shell that is a repo file": at(PHASE_MARK, '      - name: "[Extra]"\n        shell: ../' + PHASE_FILE + "\n        script: echo ok\n"),
  "phase file that does not exist": at(PHASE_MARK, '      - name: "[Extra]"\n        path: ../scripts/build/gone.sh\n'),
  "script key outside a phase": at(TARGET_MARK, "    script: echo ok\n"),
};
test("a project.yml build phase or scheme action written in a form check 76 does not read fails, naming the line", (t) => {
  for (const [form, change] of Object.entries(YML_UNREAD)) assert.match(ymlCase(t, change), /^GATE-NO-SKIP: parentodo-ios\/project\.yml:\d+ /m, form + " was not reported");
});

// The [Lint] SwiftLint phase tests MERGE_GATE. Read as one top level, that test cleared every read 20 lines around it.
test("a MERGE_GATE test in one project.yml phase does not clear a read in the next phase", (t) => {
  const found = ymlCase(t, (text) => text.replace('      - name: "[Arch] Detect Test-Only Symbols"\n        script: |\n          set -e\n', (m) => m + "          " + READ + "\n"));
  assert.match(found, /^GATE-NO-SKIP: parentodo-ios\/project\.yml reads a stamp, pass or cache \(.*extra\.stamp.*\) in the phase \[Arch\] Detect Test-Only Symbols, /m);
});

test("check 76 fails when ruby cannot read project.yml", (t) => {
  const fx = tree(t);
  const saved = process.env.PATH;
  t.after(() => (process.env.PATH = saved));
  process.env.PATH = path.dirname(process.execPath);
  assert.match(fx.problems().join("\n"), /^GATE-NO-SKIP: parentodo-ios\/project\.yml could not be read as YAML by ruby /m);
});

// N8: the --staged entry for project.yml, so a commit that touches only it still runs check 76.
test("checks.d/76-gate-no-skip.sh --staged runs when only parentodo-ios/project.yml is staged", (t) => {
  const fx = tree(t);
  const git = (...args) => execFileSync("git", ["-c", "user.email=t@example.com", "-c", "user.name=t", ...args], { cwd: fx.root, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  const rel = "parentodo-ios/project.yml";
  fx.edit(rel, "          set -euo pipefail\n          /bin/bash \"${SRCROOT}/scripts/check-habit-identifiers.sh\"\n", "          set -euo pipefail\n          " + READ + "\n          /bin/bash \"${SRCROOT}/scripts/check-habit-identifiers.sh\"\n");
  git("add", rel);
  const run = spawnSync("bash", [fx.file("scripts/verify/checks.d/76-gate-no-skip.sh"), "--staged"], { cwd: fx.root, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: fx.root } });
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.match(run.stdout, /^GATE-NO-SKIP: parentodo-ios\/project\.yml reads /m);
});
