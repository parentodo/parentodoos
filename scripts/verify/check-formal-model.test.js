"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { main, reconcilerInputs, checkTraces, checkModel, checkGate, checkModelHooks, checkModelGates, MODELS, resultLine, JAR_URL, SKILL, TRACES, CURRENT, CHECK } = require("./check-formal-model");
const { parseCoverage } = require("./check-formal-sync");
const { GATES, RANK, tierOf } = require("./diff-risk");
const { SHORT_ROWS } = require("./risk-tier");

const REPO = path.resolve(__dirname, "../..");
// The sha256 of the GitHub release v1.7.4 tla2tools.jar (TLC "2.19 of 08 August 2024"); the latest release (v1.8.0) has other bytes.
const V174_SHA = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88";
const JAR_BYTES = "jar stub\n";
const sha256 = (text) => require("node:crypto").createHash("sha256").update(text).digest("hex");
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
  put(root, "scripts/verify/lib/tla-toolchain.sh", `PINNED_JAR_SHA256=${sha256(JAR_BYTES)} # the stub jar\n`);
  put(root, "jar/tla2tools.jar", JAR_BYTES);
  const body = '#!/usr/bin/env bash\n' + PROBE + 'echo "$STUB_SAY"\nexit "${STUB_STATUS:-0}"\n';
  if (current) put(root, CURRENT, body.replace('"${STUB_STATUS:-0}"', '"${STUB_TRACES_STATUS:-${STUB_STATUS:-0}}"'), 0o755);
  put(root, CHECK, body.replace('echo "$STUB_SAY"', 'mkdir -p "$1/core"; printf "%s" "$STUB_REPORT" > "$1/report.md"; printf "%s" "${STUB_LOG:-}" > "$1/core/tlc.log"; echo "$STUB_SAY"'), 0o755);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "base");
  return root;
}
// An extra entry set to undefined is removed, so a test can leave TLA2TOOLS unset.
const env = (root, extra = {}) => {
  const e = { ...process.env, JAVA: stubJava(root, true), TLA2TOOLS: path.join(root, "jar/tla2tools.jar"), STUB_STATUS: "0", STUB_SAY: "", STUB_REPORT: "", ...extra };
  for (const k of Object.keys(e)) if (e[k] === undefined) delete e[k];
  return e;
};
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
  // Review r3 of hooks-targeted: a lane push runs --staged, and a change to the checker itself did not run it.
  ["the checker", "scripts/verify/check-formal-model.js"],
  ["its coverage parser", "scripts/verify/check-formal-sync.js"],
  ["its hook wrapper", "scripts/verify/checks.d/43-formal-model.sh"],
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
  assert.match(noJava.problems[0], /Fix: install Java 17 or later: brew install openjdk@17, then export JAVA="\$\(brew --prefix openjdk@17\)\/bin\/java".*or set JAVA to any JDK 17 or later.*make setup FULL_GATE=1/);
  assert.doesNotMatch(noJava.problems[0], /tla2tools/, "a Java error does not send the user to the jar");
  const noJar = checkTraces("staged", root, env(root, { TLA2TOOLS: undefined, STUB_STATUS: "2", STUB_SAY: "ERROR: tla2tools.jar not found (set TLA2TOOLS)" }));
  assert.match(noJar.problems[0], /could not run \(ERROR: tla2tools\.jar not found \(set TLA2TOOLS\)\)/);
  assert.ok(noJar.problems[0].includes(`curl -fL -o ~/.local/share/tla/tla2tools.jar ${JAR_URL} && shasum -a 256 ~/.local/share/tla/tla2tools.jar (it must print ${sha256(JAR_BYTES)})`), noJar.problems[0]);
  const noNode = checkTraces("staged", root, env(root, { STUB_STATUS: "2", STUB_SAY: "ERROR: node not found (set NODE)" }));
  assert.match(noNode.problems[0], /Fix: install node \(brew install node\) or set NODE/);
});

// Review r1 Blocker 1: the Fix said "tla2tools.jar 2.19 (https://github.com/tlaplus/tlaplus/releases)", whose latest jar is refused again.
test("a found jar that is not the pinned one names the v1.7.4 download, its sha256, and how to stop TLA2TOOLS winning", () => {
  const root = fixture();
  stage(root, "src/planner.js", "v2\n");
  const say = "ERROR: /x/tla2tools.jar is not the pinned tla2tools.jar 2.19 (sha256 936a); traces from another jar cannot be compared";
  const viaEnv = checkTraces("staged", root, env(root, { TLA2TOOLS: "/x/tla2tools.jar", STUB_STATUS: "2", STUB_SAY: say }));
  assert.match(viaEnv.problems[0], /The jar it found is the wrong build, not a missing one\. Fix: .*GitHub release v1\.7\.4, not the latest release/);
  assert.ok(viaEnv.problems[0].includes(JAR_URL), viaEnv.problems[0]);
  assert.match(viaEnv.problems[0], /then unset TLA2TOOLS \(it points at \/x\/tla2tools\.jar, which is found first\)/);
  const viaToolbox = checkTraces("staged", root, env(root, { TLA2TOOLS: undefined, STUB_STATUS: "2", STUB_SAY: say }));
  assert.doesNotMatch(viaToolbox.problems[0], /unset TLA2TOOLS/, "with TLA2TOOLS unset, ~/.local/share/tla is found before the Toolbox copy");
  assert.match(viaToolbox.problems[0], /it must print [0-9a-f]{64}\), then run the same command again/);
});

test("the download in the Fix text is the release whose bytes export-traces.sh pins, and setup.sh names the same one", () => {
  assert.equal(JAR_URL, "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar");
  const pin = /^PINNED_JAR_SHA256=([0-9a-f]{64})/m.exec(fs.readFileSync(path.join(REPO, "scripts/verify/lib/tla-toolchain.sh"), "utf8"))[1];
  assert.equal(pin, V174_SHA, "a new pin needs a new JAR_URL here and in scripts/setup.sh");
  assert.ok(fs.readFileSync(path.join(REPO, "scripts/setup.sh"), "utf8").includes(JAR_URL), "scripts/setup.sh names JAR_URL");
});

test("no formal skill keeps its own jar pin: every one takes PINNED_JAR_SHA256 from scripts/verify/lib/tla-toolchain.sh", () => {
  const skills = fs.readdirSync(path.join(REPO, ".agents/skills")).filter((n) => n.startsWith("formal-"));
  assert.ok(skills.length >= 2, "both formal skills are found");
  const offenders = [];
  for (const skill of skills) {
    // Every file under the skill, subfolders too (formal-sync-scheduler/landed/).
    for (const name of fs.readdirSync(path.join(REPO, ".agents/skills", skill), { recursive: true })) {
      if (!fs.statSync(path.join(REPO, ".agents/skills", skill, name)).isFile()) continue;
      const text = fs.readFileSync(path.join(REPO, ".agents/skills", skill, name), "utf8");
      assert.doesNotMatch(text, /PINNED_JAR_SHA256=[0-9a-f]{64}/, `.agents/skills/${skill}/${name} pins a jar of its own`);
      if (!name.endsWith(".sh")) continue;
      if (/tlc2\.TLC|tla2sany|PINNED_JAR_SHA256/.test(text) && !/scripts\/verify\/lib\/tla-toolchain\.sh/.test(text)) {
        offenders.push(`.agents/skills/${skill}/${name} runs TLC or SANY without the shared toolchain`);
      }
      // A check.sh run from a copied folder finds the toolchain only through an exported TLA_TOOLCHAIN (sourcing exports it).
      if (/\bcp\b[^\n]*check\.sh/.test(text) && !/^\s*(source "\$TLA_TOOLCHAIN"|export TLA_TOOLCHAIN=)/m.test(text)) {
        offenders.push(`.agents/skills/${skill}/${name} copies check.sh but neither sources nor exports TLA_TOOLCHAIN`);
      }
    }
  }
  assert.deepEqual(offenders, []);
});

// Pre-review attack t5-m86 F1: the copied check.sh looked for <tmp>/../../../scripts/verify/lib/tla-toolchain.sh and every mutant exited 2.
test("formal-account-deletion/mutations.sh runs its copied check.sh past the toolchain lookup", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ad-mutations-"));
  const jar = path.join(dir, "tla2tools.jar");
  fs.writeFileSync(jar, JAR_BYTES);
  const e = { ...process.env, TMPDIR: dir, JAVA: stubJava(dir, false), TLA2TOOLS: jar };
  delete e.TLA_TOOLCHAIN;
  delete e.MUTATIONS_PARSE_ONLY;
  const out = path.join(dir, "out");
  const r = spawnSync("bash", [path.join(REPO, ".agents/skills/formal-account-deletion/mutations.sh"), out, "1"], { env: e, encoding: "utf8" });
  const stdouts = fs.readdirSync(out).filter((n) => n.endsWith(".stdout"));
  assert.equal(stdouts.length, 1, r.stdout + r.stderr);
  const mutant = fs.readFileSync(path.join(out, stdouts[0]), "utf8");
  assert.doesNotMatch(mutant, /toolchain file is missing/);
  assert.match(mutant, /ERROR: no working Java \(set JAVA\)/, "the copy found the toolchain and stopped only at the stub Java");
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
  assert.match(blocked.problems[1], /check\.sh could not run \(ERROR: no working java .*Fix: install Java 17 or later: brew install openjdk@17/);
  fs.rmSync(path.join(root, CHECK));
  assert.match(checkModel(root, env(root)).problems[0], /^FORMAL_MODEL: this tree has no .*check\.sh/);
});

test("resultLine names the verdict when check.sh wrote no report", () => {
  assert.equal(resultLine("", "BLOCKED", "0.1"), "FORMAL_MODEL: BLOCKED, no report, distinct states ?, 0.1 s");
});

// Review r1 Should-fix 3: a cut jar printed "Could not find or load main class tlc2.TLC", and the gate said an invariant was violated.
test("--gate reports a TLC that did not finish as BLOCKED with the log tail, never as an invariant to fix in the code", () => {
  const root = fixture();
  const say = "Error: Could not find or load main class tlc2.TLC";
  const r = checkModel(root, env(root, { STUB_STATUS: "1", STUB_SAY: "## Invariant violated\nShortest counterexample trace", STUB_LOG: say, STUB_REPORT: "- Passes: core FAIL, selection FAIL\n## Invariant violated\n" }), path.join(root, "o"));
  assert.match(r.problems[0], /^core\/tlc\.log:\nError: Could not find or load main class tlc2\.TLC/, "the tail of each TLC log, not check.sh's report");
  assert.doesNotMatch(r.problems[0], /counterexample|Invariant violated/);
});

// A real SANY parse error puts its line and column 20 lines above the end of the log, past a plain tail.
test("--gate shows a TLC parse error from its first error line, so the line and column the Fix names are in view", () => {
  const root = fixture();
  const log = ["TLC2 Version 2.19 of 08 August 2024 (rev: 5a47802)", "Parsing file /x/FuzzyDateScheduler.tla", "***Parse Error***", 'Was expecting "Identifier"', 'Encountered "@@" at line 97, column 11 and token "VARIABLES"', ...Array(20).fill("filler"), "Error: Parsing or semantic analysis failed."].join("\n");
  const r = checkModel(root, env(root, { STUB_STATUS: "1", STUB_LOG: log, STUB_REPORT: "- Passes: core FAIL, selection FAIL\n" }), path.join(root, "o"));
  assert.match(r.problems[0], /^core\/tlc\.log:\n\*\*\*Parse Error\*\*\*\nWas expecting "Identifier"\nEncountered "@@" at line 97, column 11/);
  assert.match(r.problems[1], /^FORMAL_MODEL: BLOCKED/);
  assert.match(r.problems[1], /^FORMAL_MODEL: BLOCKED, core FAIL, selection FAIL/);
  assert.match(r.problems[2], /^FORMAL_MODEL: TLC did not finish \(not an invariant violation\).*Fix: read the log lines above\. The jar is the pinned one \(checked before TLC ran\)/);
  assert.match(r.problems[2], /"Could not find or load main class tlc2\.TLC" or another JVM error means a broken Java: run make setup FULL_GATE=1, which checks the Java that check\.sh uses \(JAVA if set, else java on PATH\)/, "a JVM error points at Java");
  assert.match(r.problems[2], /A parse or evaluation error names a file and line: fix that line in the model\. If you did not change the model, restore it with git checkout dev\/build -- /);
  assert.doesNotMatch(r.problems[2], /"\$JAVA" -version/, "JAVA is often unset, so that command would not run");
  assert.ok(!r.problems[2].includes(JAR_URL), "a jar already checked against the pin is not sent to the download");
  assert.doesNotMatch(r.problems.join("\n"), /fix the code or the model rule/);
});

// Review r1 Should-fix 4: check.sh only tests -f on the jar, so the model step checks the pin itself.
test("--gate refuses a jar that is not the pinned one before TLC runs, so the model step is pinned on its own", () => {
  const root = fixture();
  put(root, "jar/other.jar", "other bytes\n");
  const r = checkModel(root, env(root, { TLA2TOOLS: path.join(root, "jar/other.jar"), STUB_REPORT: REPORT }), path.join(root, "o"));
  assert.equal(r.problems.length, 1, r.problems.join("\n"));
  assert.match(r.problems[0], /^FORMAL_MODEL: .*other\.jar is not the pinned tla2tools\.jar \(sha256 [0-9a-f]{64}, pinned [0-9a-f]{64}\).*Fix: .*v1\.7\.4.*unset TLA2TOOLS/);
  assert.ok(!fs.existsSync(path.join(root, "o/report.md")), "check.sh did not run");
});

test("only the full merge gate runs the model check, so a design-gate Mac needs no Java", () => {
  assert.ok(GATES.full.includes("node scripts/verify/check-formal-model.js --gate"));
  assert.ok(!GATES.design.some((s) => s.includes("check-formal-model")), "the design gate does not run the model check");
  for (const [kind, rows] of Object.entries(SHORT_ROWS)) assert.ok(!rows.some((row) => row.cmd.includes("check-formal-model")), kind + " has no model row");
});

test("every model input is full tier, so a design-only diff cannot change what the model checks", () => {
  const covered = parseCoverage(fs.readFileSync(path.join(REPO, SKILL, "coverage.txt"), "utf8")).files;
  assert.ok(covered.length > 0, "coverage.txt lists files");
  for (const f of [...covered, CHECK, CURRENT, SKILL + "/coverage.txt", TRACES + "tlc/tlc-0001.json"]) assert.ok(RANK[tierOf(f).tier] >= RANK.full, f + ": " + tierOf(f).tier);
});

test("every reconciler model input is full tier, so the design gate's formal step skips only a diff with none", () => {
  const model = MODELS.find((m) => m.id === "FORMAL_RECONCILER");
  const tracked = execFileSync("git", ["ls-files", "-z"], { cwd: REPO, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 }).split("\0").filter(Boolean);
  const added = [model.skill + "/NewModel.tla", ...model.fixtures.map((d) => d + "new-trace.json")];
  const inputs = reconcilerInputs([...tracked, ...added], REPO);
  const covered = parseCoverage(fs.readFileSync(path.join(REPO, model.skill, "coverage.txt"), "utf8")).files;
  assert.ok(covered.length > 0, "coverage.txt lists files");
  for (const f of [...covered, ...added, model.skill + "/check.sh", "scripts/verify/lib/tla-toolchain.sh"]) assert.ok(inputs.includes(f), f + " is a model input");
  for (const d of model.fixtures) assert.ok(tracked.some((f) => f.startsWith(d) && inputs.includes(f)), "a tracked file under " + d + " is a model input");
  for (const f of inputs) assert.equal(tierOf(f).tier, "full", f);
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
  for (const rel of [hook, "scripts/verify/check-formal-model.js", "scripts/verify/check-formal-sync.js", "scripts/verify/lib/repo-files.js", "scripts/verify/lib/changed-paths.js"]) {
    put(root, rel, fs.readFileSync(path.join(REPO, rel), "utf8"), 0o755);
  }
  const runHook = (extra) => spawnSync("bash", [path.join(root, hook), "--staged"], { cwd: root, env: { ...env(root, extra), PARENTODO_CHECK_ROOT: root }, encoding: "utf8" });
  const stale = runHook({ STUB_STATUS: "1" });
  assert.equal(stale.status, 1, stale.stderr);
  assert.match(stale.stderr, /FORMAL_TRACES: the committed TLC traces/);
  const current = runHook();
  assert.equal(current.status, 0, current.stderr);
});

// A tree with a stub reconciler skill: coverage.txt names src/coordinator.swift, and each script echoes and exits STUB_<NAME>.
function reconcilerFixture() {
  const root = fixture();
  const model = MODELS.find((m) => m.id === "FORMAL_RECONCILER");
  put(root, "src/coordinator.swift", "v1\n");
  put(root, model.skill + "/coverage.txt", "sync abc1234\nsrc/coordinator.swift\n");
  for (const name of new Set([...model.hook, ...model.gate])) {
    const key = "STUB_" + name.replace(/\W/g, "_").toUpperCase();
    put(root, model.skill + "/" + name, `#!/usr/bin/env bash\necho "${name} ran"\nif [ -n "\${STUB_POLICY:-}" ]; then echo "POLICY: \$STUB_POLICY"; fi\nexit "\${${key}:-0}"\n`, 0o755);
  }
  g(root, "add", "-A");
  g(root, "commit", "-qm", "reconciler stub");
  return { root, model };
}

test("a staged change to a file the reconciler model covers runs its hook check; another change skips it", () => {
  const { root, model } = reconcilerFixture();
  stage(root, "src/screen.js", "v2\n");
  const [skip] = checkModelHooks("staged", root, env(root));
  assert.deepEqual(skip.problems, []);
  assert.match(skip.note, /^FORMAL_RECONCILER: skipped, the change touches no file in \.agents\/skills\/formal-scheduler\/coverage\.txt/);
  stage(root, "src/coordinator.swift", "v2\n");
  const [ran] = checkModelHooks("staged", root, env(root));
  assert.deepEqual(ran.problems, []);
  assert.equal(ran.note.split(" (")[0], "FORMAL_RECONCILER: PASS " + model.hook.join(", "));
  assert.match(ran.note, /src\/coordinator\.swift changed/);
  const [stale] = checkModelHooks("staged", root, env(root, { STUB_CHECK_TRACES_CURRENT_SH: "1" }));
  assert.match(stale.problems.at(-1), /^FORMAL_RECONCILER: \.agents\/skills\/formal-scheduler\/check-traces-current\.sh refused with exit 1 \(src\/coordinator\.swift changed\)/);
  const [noTools] = checkModelHooks("staged", root, env(root, { STUB_CHECK_TRACES_CURRENT_SH: "2" }));
  assert.match(noTools.problems[0], /^FORMAL_RECONCILER: .*check-traces-current\.sh could not run/);
});

test("--gate prints one line per model, and a refused reconciler script fails the gate", () => {
  const { root } = reconcilerFixture();
  const quiet = { log: console.log, error: console.error };
  const lines = [];
  console.log = (s) => lines.push(String(s));
  console.error = () => {};
  try {
    assert.equal(main(["--gate"], root, env(root, { STUB_REPORT: REPORT })), 0);
    assert.equal(main(["--gate"], root, env(root, { STUB_REPORT: REPORT, STUB_CHECK_STATE_GRAPH_CURRENT_SH: "1" })), 1);
  } finally {
    Object.assign(console, quiet);
  }
  const out = lines.join("\n");
  assert.match(out, /^FORMAL_MODEL: PASS/m);
  assert.match(out, /^FORMAL_RECONCILER: PASS check\.sh, check-traces-current\.sh, check-state-graph-current\.sh \(the merge gate ran\)/m);
  const [missing] = checkModelGates(fixture(), env(fixture()));
  assert.match(missing.problems[0], /^FORMAL_RECONCILER: the merge gate ran, but this tree has no \.agents\/skills\/formal-scheduler\/check\.sh/);
});

test("Q-F3 wiring: the full gate replays every reconciler graph shard, and the unit pass forwards the shard choice", () => {
  assert.ok(GATES.full.some((s) => /^FSCHED_GRAPH_SHARDS=all ~\/\.local\/bin\/buildslot scripts\/local-build\.sh --gate --phase [a-z,]*unit/.test(s)), "the full gate's local-build step sets FSCHED_GRAPH_SHARDS=all");
  assert.ok(!GATES.design.some((s) => s.includes("FSCHED_GRAPH_SHARDS")), "the design gate keeps the rotating sixteenth");
  const passes = fs.readFileSync(path.join(REPO, "scripts/build/lib/test-passes.sh"), "utf8");
  assert.match(passes, /if ! TEST_RUNNER_FSCHED_GRAPH_ROTATION="\$FSCHED_GRAPH_ROTATION" TEST_RUNNER_FSCHED_GRAPH_SHARDS="\$\{FSCHED_GRAPH_SHARDS:-\}" \\\n\s*run_test_pass "unit" /, "the unit pass's call carries the shard choice into its xcodebuild");
  assert.doesNotMatch(passes, /export[^\n]*TEST_RUNNER_FSCHED_GRAPH/, "no export: the replay runs and their cache keys never see the shard choice");
  const catalog = fs.readFileSync(path.join(REPO, "parentodo-ios/ParentodoTests/FormalReconciler/FormalReconcilerGraphCatalog.swift"), "utf8");
  assert.match(catalog, /env\["FSCHED_GRAPH_SHARDS"\] == "all"/);
  assert.match(catalog, /env\["FSCHED_GRAPH_ROTATION"\]/);
});

test("every MODELS entry names a skill folder, its fixtures and scripts that exist in this repository", () => {
  for (const model of MODELS) {
    assert.ok(fs.existsSync(path.join(REPO, model.skill, "coverage.txt")), model.skill + "/coverage.txt");
    for (const dir of model.fixtures) assert.ok(fs.existsSync(path.join(REPO, dir)), dir);
    for (const name of new Set([...model.hook, ...model.gate])) {
      assert.ok(fs.statSync(path.join(REPO, model.skill, name)).mode & 0o111, model.skill + "/" + name + " is executable");
    }
  }
});

// Review fsched-pins r6: a policy change (cfgs.txt, the gen-cfgs.js schema, expected.txt, mutations.txt) must show in
// the hook output even when every check passes, so the hook runs check-manifest.sh and the note carries its POLICY lines.
test("the reconciler hook runs the manifest check and its POLICY lines reach the note on a pass", () => {
  const { root, model } = reconcilerFixture();
  assert.ok(model.hook.includes("check-manifest.sh"), "the hook runs check-manifest.sh");
  stage(root, "src/coordinator.swift", "v2\n");
  const [ran] = checkModelHooks("staged", root, env(root, { STUB_POLICY: "K_Core MaxDays 1 -> 0 (weaker)" }));
  assert.deepEqual(ran.problems, []);
  assert.match(ran.note, /^FORMAL_RECONCILER POLICY: K_Core MaxDays 1 -> 0 \(weaker\)$/m);
});

// Review r9 of fsched-pins (gate speed): local-build's formal step runs formal-scheduler/check.sh (about 13 min with its
// mutation set) only when the model's inputs changed since the landing base, and never after the full gate's own run.
function formalStepFixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "formal-step-"));
  g(root, "init", "-q");
  g(root, "config", "user.email", "t@example.com");
  g(root, "config", "user.name", "t");
  put(root, "src/planner.swift", "v1\n");
  put(root, "src/screen.swift", "v1\n");
  put(root, ".agents/skills/formal-scheduler/coverage.txt", "src/planner.swift\n");
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v1\n");
  put(root, ".agents/skills/formal-scheduler/check.sh", '#!/usr/bin/env bash\necho ran >> "$(dirname "$0")/../../../ran.txt"\nexit "${STUB_CHECK_STATUS:-0}"\n', 0o755);
  put(root, ".gitignore", "ran.txt\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "base");
  g(root, "branch", "dev/build");
  return { root, base: g(root, "rev-parse", "HEAD") };
}
// arg: "gate" is what test-passes.sh passes when local-build had --formal-checked-by-gate.
function runFormalStep(root, extra = {}, arg = "") {
  const script = 'log() { echo "LOG $1"; }; source "$SCRIPT_DIR/lib/formal-step.sh"; run_formal_scheduler_step ' + arg;
  const env = { ...process.env, REPO_DIR: root, SCRIPT_DIR: path.join(REPO, "scripts/build"), ...extra };
  for (const k of ["FORMAL_POLICY_BASE", "FORMAL_RECONCILER_GATE_RAN", "FORMAL_CHECKED_BY_GATE"]) if (!(k in extra)) delete env[k];
  const r = spawnSync("bash", ["-c", script], { encoding: "utf8", env });
  const ran = fs.existsSync(path.join(root, "ran.txt"));
  fs.rmSync(path.join(root, "ran.txt"), { force: true });
  return { status: r.status, out: r.stdout + r.stderr, ran };
}

test("local-build's formal step skips check.sh after an unrelated change and runs it after a model change", () => {
  const { root, base } = formalStepFixture();
  const e = {};
  put(root, "src/screen.swift", "v2\n");
  g(root, "commit", "-qam", "unrelated");
  let r = runFormalStep(root, e);
  assert.equal(r.ran, false, r.out);
  assert.match(r.out, new RegExp("skipped: inputs unchanged since " + base.slice(0, 12)));
  assert.equal(r.status, 0);

  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  r = runFormalStep(root, e);
  assert.equal(r.ran, true, "an uncommitted model change runs check.sh: " + r.out);
  assert.match(r.out, /RescheduleCoordinator\.tla changed since/);
  g(root, "checkout", "-q", "--", ".");

  put(root, "src/planner.swift", "v2\n");
  g(root, "commit", "-qam", "covered code");
  r = runFormalStep(root, e);
  assert.equal(r.ran, true, "a file coverage.txt lists runs check.sh: " + r.out);

  r = runFormalStep(root, { ...e, STUB_CHECK_STATUS: "1" });
  assert.equal(r.status, 1, "a failing check.sh still fails the step");
  assert.match(r.out, /Formal verification gate failed/);
});

test("local-build's formal step reads dev/build as a branch, so a tag named dev/build at the lane head cannot hide a model change", () => {
  const { root, base } = formalStepFixture();
  g(root, "update-ref", "refs/remotes/origin/dev/build", base);
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  g(root, "commit", "-qam", "model change");
  g(root, "tag", "dev/build");
  g(root, "tag", "origin/dev/build");
  let r = runFormalStep(root);
  assert.equal(r.ran, true, r.out);
  assert.match(r.out, new RegExp("RescheduleCoordinator\\.tla changed since " + base.slice(0, 12)));
  g(root, "branch", "-D", "dev/build");
  r = runFormalStep(root);
  assert.equal(r.ran, true, "with no local dev/build, origin's branch is the base, not the tag: " + r.out);
  assert.match(r.out, new RegExp("RescheduleCoordinator\\.tla changed since " + base.slice(0, 12)));
});

test("local-build's formal step runs check.sh when it cannot find the landing base, and not again in the full gate", () => {
  const { root } = formalStepFixture();
  g(root, "branch", "-D", "dev/build");
  let r = runFormalStep(root);
  assert.equal(r.ran, true, r.out);
  assert.match(r.out, /no merge base/);

  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  r = runFormalStep(root, {}, "gate");
  assert.equal(r.ran, false, r.out);
  const full = GATES.full;
  const gateStep = full.indexOf("node scripts/verify/check-formal-model.js --gate");
  const build = full.findIndex((s) => /scripts\/local-build\.sh/.test(s));
  assert.ok(gateStep >= 0 && gateStep < build, "the full gate runs check.sh in its own step before local-build");
  assert.match(full[build], / scripts\/local-build\.sh .* --formal-checked-by-gate$/);
  assert.ok(!GATES.design.some((s) => /formal-checked-by-gate/.test(s)), "the design gate has no formal step, so its local-build keeps the input check");
});

test("r9b F1: an exported FORMAL_RECONCILER_GATE_RAN or FORMAL_POLICY_BASE does not make local-build's formal step skip check.sh", () => {
  const { root } = formalStepFixture();
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  g(root, "commit", "-qam", "model change");
  const head = g(root, "rev-parse", "HEAD");
  let r = runFormalStep(root, { FORMAL_RECONCILER_GATE_RAN: "1" });
  assert.equal(r.ran, true, "a gate flag exported in the shell is ignored: " + r.out);
  r = runFormalStep(root, { FORMAL_POLICY_BASE: head });
  assert.equal(r.ran, true, "a base exported in the shell is ignored: " + r.out);
  r = runFormalStep(root, { FORMAL_CHECKED_BY_GATE: "true" });
  assert.equal(r.ran, true, "the gate's own variable exported in the shell is ignored: " + r.out);
  const lb = fs.readFileSync(path.join(REPO, "scripts/build/local-build.sh"), "utf8");
  const loop = lb.indexOf("while [[ $# -gt 0 ]]");
  assert.ok(lb.lastIndexOf("FORMAL_CHECKED_BY_GATE=false", loop) > 0, "local-build sets FORMAL_CHECKED_BY_GATE=false before it reads its flags, so the environment cannot set it");
  assert.match(lb, /--formal-checked-by-gate\)\n\s*FORMAL_CHECKED_BY_GATE=true/);
});

// test-passes.sh from its top to the first blank line after "if phases_need_emulators; then", closed with fi, as a lane
// local-build sources it: FORMAL_CHECKED_BY_GATE=false, the emulator phases selected, the libs it sources stubbed but
// the real formal-step.sh and check-formal-model.js.
const LANE_STEP = 'if [ "$FORMAL_CHECKED_BY_GATE" = true ]; then run_formal_scheduler_step gate; else run_formal_scheduler_step || exit 1; fi';
function runLaneFormalStep(root, passes, extra = {}) {
  const start = passes.indexOf("if phases_need_emulators; then");
  const blank = passes.slice(start).search(/\n[^\S\n]*\n/);
  assert.ok(start !== -1 && blank !== -1, "test-passes.sh has its formal step block");
  const block = passes.slice(0, start + blank);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "lane-formal-step-"));
  const scriptDir = path.join(dir, "build");
  fs.mkdirSync(path.join(scriptDir, "lib"), { recursive: true });
  fs.symlinkSync(path.join(REPO, "scripts/verify"), path.join(dir, "verify"));
  for (const [, lib] of block.matchAll(/source "\$SCRIPT_DIR\/lib\/([A-Za-z0-9_.-]+)"/g)) {
    if (lib === "formal-step.sh") fs.copyFileSync(path.join(REPO, "scripts/build/lib/formal-step.sh"), path.join(scriptDir, "lib", lib));
    else fs.writeFileSync(path.join(scriptDir, "lib", lib), "");
  }
  fs.writeFileSync(path.join(dir, "block.sh"), block + "\nfi\n");
  const script = 'log() { echo "LOG $1"; }; phases_need_emulators() { return 0; }; FORMAL_CHECKED_BY_GATE=false; source "$1"';
  const env = { ...process.env, REPO_DIR: root, SCRIPT_DIR: scriptDir, ...extra };
  for (const k of ["FORMAL_POLICY_BASE", "FORMAL_RECONCILER_GATE_RAN", "FORMAL_CHECKED_BY_GATE"]) delete env[k];
  const r = spawnSync("bash", ["-c", script, "lane", path.join(dir, "block.sh")], { encoding: "utf8", env });
  const ran = fs.existsSync(path.join(root, "ran.txt"));
  fs.rmSync(path.join(root, "ran.txt"), { force: true });
  fs.rmSync(dir, { recursive: true, force: true });
  return { status: r.status, out: r.stdout + r.stderr, ran };
}

test("a lane local-build stops when check.sh fails after a model change, as test-passes.sh runs the step", () => {
  const passes = fs.readFileSync(path.join(REPO, "scripts/build/lib/test-passes.sh"), "utf8");
  const { root } = formalStepFixture();
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  let r = runLaneFormalStep(root, passes);
  assert.equal(r.status, 0, r.out);
  assert.ok(r.ran, "check.sh ran: " + r.out);
  assert.match(r.out, /Formal verification passed/);
  r = runLaneFormalStep(root, passes, { STUB_CHECK_STATUS: "1" });
  assert.equal(r.status, 1, r.out);
  assert.ok(r.ran, "check.sh ran: " + r.out);
  assert.match(r.out, /Formal verification gate failed/);
});

test("only local-build.sh sets FORMAL_CHECKED_BY_GATE, and only formal-step.sh defines run_formal_scheduler_step", () => {
  const shell = execFileSync("git", ["ls-files", "-z", "--", "*.sh"], { cwd: REPO, encoding: "utf8" }).split("\0").filter(Boolean);
  const uses = (name) =>
    shell.flatMap((f) => {
      const text = fs.readFileSync(path.join(REPO, f), "utf8");
      return [...text.matchAll(new RegExp("^.*" + name + ".*$", "gm"))].filter((m) => !/^\s*#/.test(m[0])).map((m) => f + ": " + m[0].trim());
    });
  assert.deepEqual(uses("FORMAL_CHECKED_BY_GATE"), [
    "scripts/build/lib/test-passes.sh: " + LANE_STEP,
    "scripts/build/local-build.sh: FORMAL_CHECKED_BY_GATE=false",
    "scripts/build/local-build.sh: FORMAL_CHECKED_BY_GATE=true",
    'scripts/build/local-build.sh: if [ "$FORMAL_CHECKED_BY_GATE" = true ] && [ "$MERGE_GATE" != true ]; then',
  ]);
  assert.deepEqual(uses("run_formal_scheduler_step"), ["scripts/build/lib/formal-step.sh: run_formal_scheduler_step() {", "scripts/build/lib/test-passes.sh: " + LANE_STEP]);
});

test("local-build's formal step runs a check.sh that lost its exec bit, so a model change cannot skip it silently", () => {
  const { root } = formalStepFixture();
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  fs.chmodSync(path.join(root, ".agents/skills/formal-scheduler/check.sh"), 0o644);
  let r = runFormalStep(root);
  assert.equal(r.ran, true, r.out);
  r = runFormalStep(root, { STUB_CHECK_STATUS: "1" });
  assert.equal(r.status, 1, "a failing check.sh without its exec bit still fails the step: " + r.out);
});

test("local-build's formal step fails when check.sh is deleted but the skill folder stays, so a model change cannot skip it silently", () => {
  const { root } = formalStepFixture();
  put(root, ".agents/skills/formal-scheduler/RescheduleCoordinator.tla", "model v2\n");
  fs.rmSync(path.join(root, ".agents/skills/formal-scheduler/check.sh"));
  const r = runFormalStep(root);
  assert.equal(r.status, 1, r.out);
  assert.match(r.out, /check\.sh is missing/);
});

test("local-build's formal step still skips a tree with no formal-scheduler skill folder", () => {
  const { root } = formalStepFixture();
  fs.rmSync(path.join(root, ".agents/skills/formal-scheduler"), { recursive: true });
  const r = runFormalStep(root);
  assert.equal(r.status, 0, r.out);
  assert.equal(r.ran, false, r.out);
});
