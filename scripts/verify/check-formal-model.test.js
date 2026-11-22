"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { main, checkTraces, checkModel, checkGate, resultLine, SKILL, TRACES, CURRENT, CHECK } = require("./check-formal-model");
const { parseCoverage } = require("./check-formal-sync");
const { GATES, tierOf } = require("./diff-risk");

const REPO = path.resolve(__dirname, "../..");
const g = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8" }).trim();
const put = (root, rel, text, mode) => {
  fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
  fs.writeFileSync(path.join(root, rel), text, mode ? { mode } : undefined);
};

// A java that works (exit 0 on -version) or a stub like the macOS /usr/bin/java with no JDK behind it (exit 1).
function stubJava(dir, works) {
  const java = path.join(dir, works ? "java" : "java-stub");
  fs.writeFileSync(java, works ? "#!/bin/sh\nexit 0\n" : "#!/bin/sh\necho 'Unable to locate a Java Runtime.' >&2\nexit 1\n", { mode: 0o755 });
  return java;
}

// The skill scripts probe Java like the real ones and then exit with STUB_STATUS, after printing STUB_SAY.
// STUB_TRACES_STATUS, when set, is the exit of check-traces-current.sh alone, so a gate test can pass the model and fail the traces.
const PROBE = 'if ! "$JAVA" -version >/dev/null 2>&1; then echo "ERROR: no working java (set JAVA)" >&2; exit 2; fi\n';
function fixture({ current = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "formal-model-"));
  g(root, "init", "-q");
  g(root, "config", "user.email", "t@example.com");
  g(root, "config", "user.name", "t");
  put(root, "src/planner.js", "v1\n");
  put(root, "src/screen.js", "v1\n");
  put(root, SKILL + "/coverage.txt", "# covered\nsync abc1234\nsrc/planner.js\n");
  put(root, SKILL + "/FuzzyDateScheduler.tla", "model v1\n");
  put(root, TRACES + "tlc/tlc-0001.json", "{}\n");
  const body = '#!/usr/bin/env bash\n' + PROBE + 'echo "$STUB_SAY"\nexit "${STUB_STATUS:-0}"\n';
  if (current) put(root, CURRENT, body.replace('"${STUB_STATUS:-0}"', '"${STUB_TRACES_STATUS:-${STUB_STATUS:-0}}"'), 0o755);
  put(root, CHECK, body.replace('echo "$STUB_SAY"', 'mkdir -p "$1"; printf "%s" "$STUB_REPORT" > "$1/report.md"; echo "$STUB_SAY"'), 0o755);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "base");
  return root;
}
const env = (root, extra = {}) => ({ ...process.env, JAVA: stubJava(root, true), STUB_STATUS: "0", STUB_SAY: "", STUB_REPORT: "", ...extra });
const stage = (root, rel, text) => {
  put(root, rel, text);
  g(root, "add", "--", rel);
};

test("a change outside the model, its skill folder and its traces skips the trace check and says why", () => {
  const root = fixture();
  stage(root, "src/screen.js", "v2\n");
  const r = checkTraces("staged", root, env(root, { STUB_STATUS: "1" }));
  assert.deepEqual(r.problems, []);
  assert.match(r.note, /^FORMAL_TRACES: skipped, the change touches no file in /);
});

for (const [what, rel] of [
  ["a covered code file", "src/planner.js"],
  ["the model (f077c9b4 changed FuzzyDateScheduler.tla alone and left 256 traces stale until e8e37e6c)", SKILL + "/FuzzyDateScheduler.tla"],
  ["a trace fixture", TRACES + "tlc/tlc-0001.json"],
]) {
  test(`staging ${what} runs check-traces-current.sh: stale traces refuse, current traces pass`, () => {
    const root = fixture();
    stage(root, rel, "v2\n");
    const stale = checkTraces("staged", root, env(root, { STUB_STATUS: "1", STUB_SAY: "differ: tlc-0001.json" }));
    assert.equal(stale.problems.length, 2);
    assert.match(stale.problems[0], /differ: tlc-0001\.json/);
    assert.match(stale.problems[1], new RegExp(`^FORMAL_TRACES: the committed TLC traces .* \\(${rel.replace(/[.]/g, "\\.")} changed\\) at .*check-traces-current\\.sh:1\\. Fix: run .*export-traces\\.sh, and commit the regenerated traces`));
    assert.deepEqual(checkTraces("staged", root, env(root)).problems, []);
  });
}

test("a missing toolchain refuses with the install fix, whether java is a broken stub or the jar is missing", () => {
  const root = fixture();
  stage(root, "src/planner.js", "v2\n");
  const noJava = checkTraces("staged", root, env(root, { JAVA: stubJava(root, false) }));
  assert.equal(noJava.problems.length, 1);
  assert.match(noJava.problems[0], /^FORMAL_TRACES: .*check-traces-current\.sh could not run \(ERROR: no working java \(set JAVA\)\), so nothing was verified/);
  assert.match(noJava.problems[0], /Fix: install what the error names: Java 17 or later \(brew install openjdk@17, then export JAVA="\$\(brew --prefix openjdk@17\)\/bin\/java".*\), tla2tools\.jar 2\.19 .* or set JAVA, TLA2TOOLS or NODE.*make setup FULL_GATE=1/);
  const noJar = checkTraces("staged", root, env(root, { STUB_STATUS: "2", STUB_SAY: "ERROR: tla2tools.jar not found (set TLA2TOOLS)" }));
  assert.match(noJar.problems[0], /could not run \(ERROR: tla2tools\.jar not found \(set TLA2TOOLS\)\)/);
});

test("a tree whose model changed but that has no check-traces-current.sh refuses", () => {
  const root = fixture({ current: false });
  stage(root, "src/planner.js", "v2\n");
  const r = checkTraces("staged", root, env(root));
  assert.match(r.problems[0], /^FORMAL_TRACES: src\/planner\.js changed, but this tree has no .*check-traces-current\.sh.*Fix: git merge dev\/build after formal\/model-traces has landed/);
});

test("a script exit other than 0, 1 or 2 is reported as a broken script, never a pass", () => {
  const root = fixture();
  stage(root, "src/planner.js", "v2\n");
  assert.match(checkTraces("staged", root, env(root, { STUB_STATUS: "3" })).problems[1], /ended with exit 3, which is not 0, 1 or 2/);
});

test("--all judges the change against HEAD's first parent, so a pushed commit pays only when it touches the model", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2\n");
  g(root, "commit", "-qam", "planner v2");
  assert.equal(checkTraces("all", root, env(root, { STUB_STATUS: "1" })).problems.length, 2);
  put(root, "src/screen.js", "v2\n");
  g(root, "commit", "-qam", "screen v2");
  const later = checkTraces("all", root, env(root, { STUB_STATUS: "1" }));
  assert.deepEqual(later.problems, []);
  assert.match(later.note, /skipped/);
});

test("--all on a first commit runs the trace check, with no parent to compare with", () => {
  const root = fixture();
  assert.equal(checkTraces("all", root, env(root, { STUB_STATUS: "1" })).problems.length, 2);
});

const REPORT = "- Passes: core PASS, selection PASS\n- Distinct states found: 1601361 (generated: 5508379, depth: 5)\n- Distinct states found: 1667 (generated: 1667, depth: 2)\n";

test("--gate runs check.sh with no path filter and prints one result line for the gate log", () => {
  const root = fixture();
  const out = path.join(root, "out");
  const r = checkModel(root, env(root, { STUB_REPORT: REPORT }), out);
  assert.deepEqual(r.problems, []);
  assert.match(r.note, /^FORMAL_MODEL: PASS, core PASS, selection PASS, distinct states 1601361 \/ 1667, \d+\.\d s$/);
});

test("--gate refuses a violated invariant with the report, a missing toolchain, and a missing check.sh", () => {
  const root = fixture();
  const fail = checkModel(root, env(root, { STUB_STATUS: "1", STUB_REPORT: "- Passes: core FAIL, selection PASS\nError: Invariant ChainMovesExactSuffix is violated\n" }), path.join(root, "o1"));
  assert.match(fail.problems[0], /ChainMovesExactSuffix is violated/);
  assert.match(fail.problems[1], /^FORMAL_MODEL: FAIL, core FAIL, selection PASS/);
  assert.match(fail.problems[2], /Fix: read the last state of the trace/);
  const blocked = checkModel(root, env(root, { JAVA: stubJava(root, false) }), path.join(root, "o2"));
  assert.match(blocked.problems[0], /^FORMAL_MODEL: BLOCKED, no report/);
  assert.match(blocked.problems[1], /check\.sh could not run \(ERROR: no working java .*Fix: install what the error names: Java 17 or later/);
  fs.rmSync(path.join(root, CHECK));
  assert.match(checkModel(root, env(root)).problems[0], /^FORMAL_MODEL: this tree has no .*check\.sh/);
});

test("resultLine names the verdict when check.sh wrote no report", () => {
  assert.equal(resultLine("", 2, "0.1"), "FORMAL_MODEL: BLOCKED, no report, distinct states ?, 0.1 s");
});

test("only the full merge gate runs the model check, so a design-gate Mac needs no Java", () => {
  assert.ok(GATES.full.includes("node scripts/verify/check-formal-model.js --gate"));
  assert.ok(!GATES.design.some((s) => s.includes("check-formal-model")), "the design gate does not run the model check");
  assert.deepEqual(GATES.docs, []);
});

test("every model input is full tier, so a design-only diff cannot change what the model checks", () => {
  const covered = parseCoverage(fs.readFileSync(path.join(REPO, SKILL, "coverage.txt"), "utf8")).files;
  assert.ok(covered.length > 0, "coverage.txt lists files");
  for (const f of [...covered, CHECK, CURRENT, SKILL + "/coverage.txt", TRACES + "tlc/tlc-0001.json"]) assert.equal(tierOf(f).tier, "full", f);
});

test("--gate also checks the traces on every tree: stale traces fail the gate even when the model passes", () => {
  const root = fixture();
  const stale = checkGate(root, env(root, { STUB_REPORT: REPORT, STUB_TRACES_STATUS: "1", STUB_SAY: "differ: tlc-0001.json" }), path.join(root, "o1"));
  assert.equal(stale.problems.length, 2);
  assert.match(stale.note, /^FORMAL_MODEL: PASS/);
  assert.match(stale.problems[1], /^FORMAL_TRACES: the committed TLC traces .* \(the merge gate ran\) at .*Fix: run /);
  const ok = checkGate(root, env(root, { STUB_REPORT: REPORT }), path.join(root, "o2"));
  assert.deepEqual(ok.problems, []);
  assert.deepEqual(ok.note.split("\n").map((l) => l.split(":")[0]), ["FORMAL_MODEL", "FORMAL_TRACES"], "one gate-log line each");
  assert.match(ok.note, /\nFORMAL_TRACES: the TLC traces match the model \(the merge gate ran\)$/);
});

test("--gate refuses a tree with no check-traces-current.sh, even when nothing covered changed", () => {
  const root = fixture({ current: false });
  const r = checkGate(root, env(root, { STUB_REPORT: REPORT }), path.join(root, "o"));
  assert.equal(r.problems.length, 1);
  assert.match(r.problems[0], /^FORMAL_TRACES: the merge gate ran, but this tree has no .*check-traces-current\.sh/);
});

test("main exits 1 on a refusal and 0 on a skip, and the hook wrapper runs the same script on the tree under check", () => {
  const root = fixture();
  stage(root, "src/planner.js", "v2\n");
  const quiet = { log: console.log, error: console.error };
  console.log = console.error = () => {};
  try {
    assert.equal(main(["--staged"], root, env(root, { STUB_STATUS: "1" })), 1);
    assert.equal(main(["--staged"], root, env(root)), 0);
    assert.equal(main(["--bogus"], root, env(root)), 2);
  } finally {
    Object.assign(console, quiet);
  }
  const hook = "scripts/verify/checks.d/43-formal-model.sh";
  assert.ok(fs.statSync(path.join(REPO, hook)).mode & 0o111, "43-formal-model.sh is executable");
  for (const rel of [hook, "scripts/verify/check-formal-model.js", "scripts/verify/check-formal-sync.js", "scripts/verify/lib/repo-files.js"]) {
    put(root, rel, fs.readFileSync(path.join(REPO, rel), "utf8"), 0o755);
  }
  const runHook = (extra) => spawnSync("bash", [path.join(root, hook), "--staged"], { cwd: root, env: { ...env(root, extra), PARENTODO_CHECK_ROOT: root }, encoding: "utf8" });
  const stale = runHook({ STUB_STATUS: "1" });
  assert.equal(stale.status, 1, stale.stderr);
  assert.match(stale.stderr, /FORMAL_TRACES: the committed TLC traces/);
  const current = runHook();
  assert.equal(current.status, 0, current.stderr);
});
