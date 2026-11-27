const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check } = require("./check-gate-no-skip");

const REPO = path.resolve(__dirname, "../..");

// A copy of scripts/ (no tests) that a case edits by text, so no case needs git history.
function tree(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "gate-no-skip-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.cpSync(path.join(REPO, "scripts"), path.join(root, "scripts"), { recursive: true, filter: (src) => !/node_modules|\.test\.js$/.test(src) });
  const file = (rel) => path.join(root, rel);
  const edit = (rel, from, to) => {
    const text = fs.readFileSync(file(rel), "utf8");
    assert.ok(text.includes(from), rel + " no longer holds: " + from);
    fs.writeFileSync(file(rel), text.replace(from, () => to));
  };
  const addRow = (row) => edit("scripts/verify/diff-risk.js", "  full: [\n", "  full: [\n    " + JSON.stringify(row) + ",\n");
  return { root, file, edit, addRow, problems: () => check(root).problems };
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
