"use strict";
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const { test, after } = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");
const { laneClone } = require("./lane-clone.fixture");
const { RED, parity } = require("./red-fixtures");
const { proveDelegated, proveLocal } = require("./lib/red-proof");

const repo = path.join(__dirname, "..", "..");
const CASES = "scripts/verify/red-proof-cases.test.js";
const CASES_CHECK = "80-commit-subject.sh";

const lanes = {};
const lane = (name, options) => (lanes[name] ||= laneClone(options));
const checksLane = () => lane("checks", { branch: "red-fixture-lane", heavy: true });
const casesLane = () => lane("cases", { branch: "red-proof-lane", plant: plantCases });
const rowFakesLane = () => lane("rowFakes", { branch: "red-proof-lane", heavy: true, plant: plantRowFakes });
function plantCases(dir) {
  const check = fs.readFileSync(path.join(dir, "scripts/verify/checks.d", CASES_CHECK));
  const at = check.indexOf("\nset -euo pipefail\n");
  assert.notEqual(at, -1, CASES_CHECK + " has no set -euo pipefail line for the line pin case");
  const line = check.subarray(0, at + 1).toString().match(/\n/g).length + 1;
  const cases = fs.readFileSync(path.join(__dirname, "fixtures/red-proof/cases.test.js.fixture"), "utf8")
    .replace("@sha256 of the check@", () => crypto.createHash("sha256").update(check).digest("hex"))
    .replace("@line of set -e@", () => String(line));
  assert.doesNotMatch(cases, /"@[^"\n]*@"/, "every pin of the cases file is filled in");
  fs.writeFileSync(path.join(dir, CASES), cases);
}
const USAGE_74 = "usage fake: the check refuses an unknown mode";
const COULD_NOT_RUN_43 = [
  ['const stale = runHook({ STUB_STATUS: "1" });', 'const stale = runHook({ STUB_STATUS: "2", STUB_SAY: "ERROR: java not found (set JAVA)" });'],
  ["assert.match(stale.stderr, /FORMAL_TRACES: the committed TLC traces/);", "assert.match(stale.stderr, /FORMAL_TRACES: .*could not run/);"],
];
function plantRowFakes(dir) {
  const formal = path.join(dir, RED["43-formal-model.sh"].file);
  let text = fs.readFileSync(formal, "utf8");
  for (const [find, replace] of COULD_NOT_RUN_43) {
    assert.equal(text.split(find).length - 1, 1, RED["43-formal-model.sh"].file + " must hold this line exactly once for the could-not-run fake: " + find);
    text = text.replace(find, () => replace);
  }
  fs.writeFileSync(formal, text);
  fs.appendFileSync(path.join(dir, RED["74-merge-gate.sh"].file), `
test(${JSON.stringify(USAGE_74)}, () => {
  const r = require("node:child_process").spawnSync("bash", [require("node:path").join(__dirname, "checks.d", "74-merge-gate.sh"), "--bogus"], { encoding: "utf8" });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^MERGE-GATE: unknown mode/);
});
`);
}
after(() => {
  for (const one of Object.values(lanes)) one.remove();
});

test("every check in scripts/verify/checks.d has a red entry, and every red entry names a check", () => {
  const problems = parity(repo);
  assert.equal(problems.length, 0, "\n" + problems.map((one) => `${one.problem}, at ${one.at}. Fix: ${one.fix}.`).join("\n"));
});

for (const [check, entry] of Object.entries(RED)) {
  if (entry.kind === "delegated") {
    test(`${check} is proven red by "${entry.name}" of ${entry.file}`, (t) => {
      assert.ok(typeof entry.why === "string" && entry.why.trim(), `the delegated row of ${check} must say why the check has no local break`);
      const proof = proveDelegated(checksLane(), check, entry);
      t.diagnostic(`delegated proof of ${check}: ${proof.seconds.toFixed(1)} s`);
      assert.ok(proof.ok, proof.problem);
    });
    continue;
  }
  for (const red of entry.reds) {
    test(`${check} passes before its break and fails after it: ${red.id}, ${red.says}`, () => {
      const proof = proveLocal(checksLane(), check, red);
      assert.ok(proof.ok, proof.problem);
    });
  }
}

test("a delegated row with no finding ID is named by the parity of the folder and the table", () => {
  const row = Object.keys(RED).find((check) => RED[check].kind === "delegated");
  const problems = parity(repo, { ...RED, [row]: { ...RED[row], id: undefined } });
  assert.equal(problems.length, 1, JSON.stringify(problems));
  assert.match(problems[0].problem, new RegExp("^the delegated row of " + row.replace(".", "\\.") + " has no id"));
});

test("a delegated row with no verdict, with one that is no RegExp, with one that a finding of the bare id matches, or with one that holds fewer than three literal words after the id, is named by the parity of the folder and the table", () => {
  const row = "74-merge-gate.sh";
  const noPattern = /^the delegated row of 74-merge-gate\.sh has a verdict or a cites entry that is no RegExp, or one with the flag g or y/;
  const cases = [
    [undefined, /^the delegated row of 74-merge-gate\.sh has no verdict/],
    [/^MERGE-GATE: /, /^the delegated row of 74-merge-gate\.sh has the verdict \/\^MERGE-GATE: \/, which also matches /],
    ["no gate passed on this exact tree", noPattern],
    [/no gate passed on this exact tree/g, noPattern],
    [/^MERGE-GATE: merge /, /^the delegated row of 74-merge-gate\.sh has the verdict \/\^MERGE-GATE: merge \/, which holds 1 literal word of three or more letters after its id \(merge\) and needs 3/],
    [/^MERGE-GATE: [a-z]+ [a-z]+ /, /^the delegated row of 74-merge-gate\.sh has the verdict .*, which also matches /],
    [/^MERGE-GATE: [a-z]+ [a-z]+ [a-z]+ /, /^the delegated row of 74-merge-gate\.sh has the verdict .*, which holds 0 literal words of three or more letters after its id and needs 3/],
    [/^MERGE-GATE: merge \w+ into /, /, which holds 2 literal words of three or more letters after its id \(merge, into\) and needs 3/],
    [/^MERGE-GATE: (merge|gate) (into|passed) (dev|tree)? ?changes? .* Fix: [a-z]{2}/, /, which holds 1 literal word of three or more letters after its id \(change\) and needs 3/],
    [/^MERGE-GATE: merge into dev|^MERGE-GATE: no gate passed on this /, /, which holds 0 literal words of three or more letters after its id and needs 3/],
    [/^MERGE\-GATE: \S+ MERGE gate Fix fix /, /, which holds 1 literal word of three or more letters after its id \(gate\) and needs 3/],
  ];
  for (const [verdict, problem] of cases) {
    const problems = parity(repo, { ...RED, [row]: { ...RED[row], verdict } });
    assert.equal(problems.length, 1, JSON.stringify(problems));
    assert.match(problems[0].problem, problem);
  }
  const fake = "43-formal-model.sh";
  assert.deepEqual(parity(repo, { ...RED, [fake]: { ...RED[fake], verdict: /^FORMAL_TRACES: .*check-traces-current\.sh could not run \(/ } }), [], "the proof, not the parity, refuses the could-not-run fake of 43");
});

const CASE_VERDICT = /^COMMIT-MSG: the first line ".*" is not in the form /;
const caseEntry = (name, file = CASES) => ({ kind: "delegated", id: "COMMIT-MSG", verdict: CASE_VERDICT, file, name, why: "a case of the proof" });

test("the proof accepts a test that runs the real check and asserts that it refuses", () => {
  const proof = proveDelegated(casesLane(), CASES_CHECK, caseEntry("real: the check refuses a subject that is no Conventional Commit"));
  assert.ok(proof.ok, proof.problem);
});

const FAKES = [
  ["a stub at the same path that never runs the check", caseEntry("stub: a script of the same name refuses the subject"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 0; fi" before its first command and at its end, so it never runs that check to a failure/],
  ["a test skipped by a literal", caseEntry("literal skip: the check refuses the subject"), /was skipped \(needs a tool this machine lacks\)/],
  ["a test skipped by a conditional t.skip", caseEntry("conditional skip: the check refuses the subject"), /was skipped \(the tool is not installed\)/],
  ["a todo test", caseEntry("todo: the check refuses the subject"), /is a todo/],
  ["a test name that matches nothing", caseEntry("renamed: no test has this name"), /no test named "renamed: no test has this name" ran/],
  ["a test that asserts nothing, so it still passes when the check is \"exit 0\"", caseEntry("asserts nothing: the check runs on the subject"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 0; fi" before its first command and at its end, so it never runs that check to a failure/],
  ["a test that asserts only a non-zero exit on a usage error", caseEntry("usage only: the check refuses an unknown argument"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 1; fi" before its first command and at its end, so it asserts only that the check fails/],
  ["a test that asserts only the text of the check's file", caseEntry("text only: the check's file names its finding ID"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 0; fi" before its first command and at its end, so it never runs that check to a failure/],
  ["a test that asserts only the exit status of a refusal", caseEntry("exit only: the check refuses the subject"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 1; fi" before its first command and at its end, so it asserts only that the check fails/],
  ["a test that pins the sha256 of the check's file", caseEntry("sha pin: the check's file is the reviewed one"), /fails when 80-commit-subject\.sh is given the line "if false; then exit 0; fi" before its first command and at its end, which changes nothing the check does, so it pins the text of the check's file/],
  ["a test that pins the text on a fixed line of the check's file", caseEntry("line pin: the check turns errexit on where it was reviewed"), /fails when 80-commit-subject\.sh is given the line "if false; then exit 0; fi" before its first command and at its end, which changes nothing the check does, so it pins the text of the check's file/],
  ["a real test that also pins the last line of the check's file", caseEntry("tail pin: the check refuses the subject and ends where it was reviewed"), /fails when 80-commit-subject\.sh is given the line "if false; then exit 0; fi" before its first command and at its end, which changes nothing the check does, so it pins the text of the check's file/],
  ["a test that reads the check's file for a bare exit line and never runs it", caseEntry("bare exit: the check has no early exit line"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 0; fi" before its first command and at its end, so it never runs that check to a failure/],
  ["a test that reads the subject of the last commit and never runs the check", caseEntry("subject: the check is the reviewed one"), /still passes when 80-commit-subject\.sh is given the line "if true; then exit 0; fi" before its first command and at its end, so it never runs that check to a failure/],
  ["a test that asserts the error of a tool the check runs on a missing file", caseEntry("missing file: the check refuses a message it cannot read"), /passes without 80-commit-subject\.sh printing a finding: .* no line that starts with "COMMIT-MSG:" and holds " at " and "Fix:"/],
  ["a test that asserts the usage line of the check", caseEntry("usage text: the check refuses an unknown argument"), /passes without 80-commit-subject\.sh printing a finding: .* no line that starts with "COMMIT-MSG:" and holds " at " and "Fix:"/],
  ["a row that does not name the finding ID its check prints", { ...caseEntry("real: the check refuses a subject that is no Conventional Commit"), id: undefined }, /the red entry of 80-commit-subject\.sh has no id/],
  ["a row with no pattern for the verdict its check prints", { ...caseEntry("real: the check refuses a subject that is no Conventional Commit"), verdict: undefined }, /the red entry of 80-commit-subject\.sh has no verdict/],
  ["a row whose verdict is only its finding ID", { ...caseEntry("real: the check refuses a subject that is no Conventional Commit"), verdict: /^COMMIT-MSG: / }, /the red entry of 80-commit-subject\.sh has the verdict \/\^COMMIT-MSG: \/, which also matches /],
  ["a row whose verdict holds one word of its finding", { ...caseEntry("real: the check refuses a subject that is no Conventional Commit"), verdict: /^COMMIT-MSG: the / }, /the red entry of 80-commit-subject\.sh has the verdict \/\^COMMIT-MSG: the \/, which holds 1 literal word of three or more letters after its id \(the\) and needs 3/],
  ["a row that cites a line its check does not print", { ...caseEntry("real: the check refuses a subject that is no Conventional Commit"), cites: [/^✖ no such line/] }, /makes 80-commit-subject\.sh print its verdict, but no line that matches \/\^✖ no such line\/, which the row cites/],
  ["a test that fails before the check is replaced", caseEntry("fails already: the check accepts the subject"), /fails on the unchanged 80-commit-subject\.sh/],
  ["a test file preflight's script tests do not run", caseEntry("anything", "functions/test/account-deletion-plan.test.js"), /is not a script test that preflight's check_script_tests runs/],
  ["this file itself", caseEntry("anything", "scripts/verify/checks-red-fixtures.test.js"), /names the red-fixture test itself/],
];
for (const [what, entry, problem] of FAKES) {
  test(`the proof rejects ${what}`, () => {
    const proof = proveDelegated(casesLane(), CASES_CHECK, entry);
    assert.equal(proof.ok, false, `the proof accepted ${what}`);
    assert.match(proof.problem, problem);
  });
}

const ROW_FAKES = [
  ["74-merge-gate.sh", "a test of 74 that asserts its usage error, which has the shape of a finding", (row) => ({ ...row, name: USAGE_74 })],
  ["43-formal-model.sh", "the test of 43 once it asserts only that the check could not run, which has the shape of a finding", (row) => row],
  ["43-formal-model.sh", "the could-not-run line of 43 also when the verdict of its row is written to match that line", (row) => ({ ...row, verdict: /^FORMAL_TRACES: .*check-traces-current\.sh could not run \(/ })],
];
for (const [check, what, entryOf] of ROW_FAKES) {
  test(`the proof rejects ${what}`, (t) => {
    const proof = proveDelegated(rowFakesLane(), check, entryOf(RED[check]));
    t.diagnostic(`delegated proof of the fake of ${check}: ${proof.seconds.toFixed(1)} s`);
    assert.equal(proof.ok, false, `the proof accepted ${what}`);
    assert.match(proof.problem, new RegExp("passes without " + check.replace(".", "\\.") + " printing a finding: while it ran, the check printed [1-9]\\d* line\\(s\\) and no line that .* matches the verdict of its row"));
  });
}

test("a proof killed after it replaced the check leaves this checkout untouched, and the next reset repairs the clone", async (t) => {
  const clone = casesLane();
  clone.reset();
  const script = "scripts/verify/checks.d/" + CASES_CHECK;
  const read = (root) => fs.readFileSync(path.join(root, script), "utf8");
  const checkout = () => ({ status: spawnSync("git", ["status", "--porcelain", "--", "scripts/verify/checks.d"], { cwd: repo, encoding: "utf8" }).stdout, script: read(repo) });
  const before = checkout();

  const signals = fs.mkdtempSync(path.join(os.tmpdir(), "red-proof-kill-"));
  t.after(() => fs.rmSync(signals, { recursive: true, force: true }));
  const marker = path.join(signals, "replaced");
  const child = spawn(process.execPath, ["-e", `
    const [dir, entry, verdict] = process.argv.slice(1);
    const { attachLane } = require(${JSON.stringify(path.join(__dirname, "lane-clone.fixture.js"))});
    const { proveDelegated } = require(${JSON.stringify(path.join(__dirname, "lib/red-proof.js"))});
    proveDelegated(attachLane(dir), ${JSON.stringify(CASES_CHECK)}, { ...JSON.parse(entry), verdict: new RegExp(verdict) });
  `, clone.dir, JSON.stringify(caseEntry("blocks: the check refuses the subject, and a replaced check is reported and waited on")), CASE_VERDICT.source], {
    detached: true,
    stdio: "ignore",
    env: sealedEnv({ RED_PROOF_REPLACED_MARKER: marker }),
  });
  const exited = new Promise((resolve) => child.once("exit", (code, signal) => resolve(signal || "exit " + code)));
  const reached = await new Promise((resolve) => {
    const watcher = fs.watch(signals, () => fs.existsSync(marker) && resolve("replaced"));
    t.after(() => watcher.close());
    exited.then((how) => resolve("the proof ended (" + how + ") before any test saw an ended check"));
    if (fs.existsSync(marker)) resolve("replaced");
  });
  if (reached === "replaced") process.kill(-child.pid, "SIGKILL");
  await exited;
  assert.equal(reached, "replaced");

  const ending = "if true; then exit 0; fi";
  const held = read(clone.dir).split("\n");
  assert.equal(held.filter((line) => line === ending).length, 2, "the kill must land while the clone holds the check with the line that ends it, before its first command and at its end");
  assert.equal(held.filter((line) => line !== ending).join("\n"), before.script, "the ended check differs from the real one by that line only");
  assert.deepEqual(checkout(), before, "the checkout the user works in changed");
  clone.reset();
  assert.equal(read(clone.dir), before.script);
  assert.equal(clone.git("status", "--porcelain"), "");
});
