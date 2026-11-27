"use strict";
// The runtime proof for a delegated red entry (scripts/verify/red-fixtures.js): a check whose red case lives in
// another test file. Reading that test's body proves nothing (a stub at the same path, a skip, a renamed test), so the
// proof runs it, in a lane clone and never in the checkout the user works in:
//   1. the test file is one preflight's check_script_tests runs (script_test_files, the gate's own list);
//   2. the named test runs once and passes, with no skip and no todo;
//   2b. the check gets a comment line that changes nothing it does, in the clone only and committed there, first at its
//      end and then after its first line (NEUTRALS), and the test passes again each time. Every sabotage below changes
//      the bytes of the file and moves its lines, so a test that pins the file's sha256 or the text on a fixed line
//      fails under all of them without ever running the check; it fails here too, and is refused;
//   3. the check script is made unable to judge, in the clone only, and committed there so a test that goes through
//      run-checks.sh sees it. Three ways, one after the other (SABOTAGES):
//        replaced by one that exits 0 (same first line, same "# run-checks:" lines, same mode);
//        "exit 0" put before its first command, the rest of its text kept, which a test that only reads the file passes;
//        a silent "exit 1" put there, which a test that only asserts "it fails" (a usage error is enough) passes;
//   4. the same test fails under each of the three.
// The clone is reset before and after, so a killed proof leaves "exit 0" only in a temp folder that the next reset
// repairs. A step that cannot be shown is a problem, never a pass.
//   proveDelegated(clone, check, entry) -> { ok: true, seconds } | { ok: false, problem, seconds }
// A local red entry needs no second test: proveLocal runs the check itself on the clone, before and after the breaks.
//   proveLocal(clone, check, red) -> { ok: true } | { ok: false, problem }
//   scriptTestFiles(root) -> the repo paths of the script tests the gate runs in that tree
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const REPORTER = path.join(__dirname, "test-events-reporter.mjs");
const SCRIPT_TEST_FILES = path.join(__dirname, "..", "preflight", "script-test-files.sh");
const META_TEST = "scripts/verify/checks-red-fixtures.test.js";

function scriptTestFiles(root) {
  const listed = spawnSync("bash", ["-c", 'source "$1" && script_test_files "$2"', "bash", SCRIPT_TEST_FILES, root], { encoding: "utf8" });
  if (listed.status !== 0) throw new Error("script test discovery failed under " + (listed.stdout + listed.stderr).trim());
  return listed.stdout.split("\n").filter(Boolean);
}

function exitZero(script) {
  const head = script.split("\n").slice(0, 10);
  return [...head.filter(isHeader), "exit 0", ""].join("\n");
}

const isHeader = (line, i) => (i === 0 && line.startsWith("#!")) || /^# run-checks: /.test(line);

// The script with one line put before its first command: after the "#!" line and the "# run-checks:" lines, which
// stay where run-checks.sh reads them.
function endedEarly(script, line) {
  const lines = script.split("\n");
  let at = 0;
  for (let i = 0; i < Math.min(lines.length, 10); i += 1) if (isHeader(lines[i], i)) at = i + 1;
  return [...lines.slice(0, at), line, ...lines.slice(at)].join("\n");
}

// Each change that leaves what the check does as it was: { how, text(script), so }. The end comes first: a pin of the
// whole file fails there, and a pin of one line only under the second.
const NEUTRAL_LINE = "# A comment line of the red proof. It changes nothing the check does.";
const NEUTRALS = [
  { how: "a comment line at its end", text: (script) => script + (script.endsWith("\n") ? "" : "\n") + NEUTRAL_LINE + "\n", so: "it pins the bytes of the check's file, not what the check says" },
  { how: "a comment line after its first line", text: (script) => script.replace("\n", () => "\n" + NEUTRAL_LINE + "\n"), so: "it pins a line of the check's file, not what the check says" },
];

// Each way the proof takes the verdict out of a check: { how, text(script), so }.
const SABOTAGES = [
  { how: 'replaced by "exit 0"', text: exitZero, so: "it never sees that check fail" },
  { how: 'given "exit 0" before its first command, with the rest of its text kept', text: (script) => endedEarly(script, "exit 0"), so: "it reads the check's file and never runs it to a failure" },
  { how: 'given a silent "exit 1" before its first command', text: (script) => endedEarly(script, "exit 1"), so: "it asserts only that the check fails, which a usage error does too, and never the finding the check prints" },
];

// The results of the one named test: every other test of the file is filtered out by node.
function runNamed(clone, entry) {
  const out = path.join(clone.dir, ".git", "red-proof-events.jsonl");
  fs.rmSync(out, { force: true });
  const pattern = "^" + entry.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$";
  // The test runs as it does in the gate, so without the clone's no-cache switch.
  clone.sh(process.execPath, ["--test", "--test-reporter=" + REPORTER, "--test-reporter-destination=" + out, "--test-name-pattern=" + pattern, entry.file], { env: { PARENTODO_GATE_NO_CACHE: undefined } });
  const lines = fs.existsSync(out) ? fs.readFileSync(out, "utf8").split("\n").filter(Boolean) : [];
  return lines.map((line) => JSON.parse(line)).filter((event) => event.name === entry.name);
}

function problemOf(clone, check, entry) {
  const script = "scripts/verify/checks.d/" + check;
  const test = `the test "${entry.name}" of ${entry.file}`;
  if (entry.file === META_TEST) return `the red entry of ${check} names the red-fixture test itself, which proves nothing about the check`;
  if (!scriptTestFiles(clone.dir).includes(entry.file)) return `${entry.file} is not a script test that preflight's check_script_tests runs (script_test_files does not list it), so the gate would never run the red test of ${check}`;
  if (!fs.existsSync(path.join(clone.dir, script))) return `${script} does not exist, so its red test has nothing to run`;

  const before = runNamed(clone, entry);
  if (before.length === 0) return `no test named "${entry.name}" ran in ${entry.file} (renamed, deleted or filtered out), so nothing shows ${check} failing`;
  if (before.length > 1) return `${before.length} tests are named "${entry.name}" in ${entry.file}, so the red test of ${check} is not one known test`;
  if (before[0].skip !== undefined) return `${test} was skipped (${before[0].skip === true ? "skip: true" : before[0].skip}), and a skipped test proves nothing about ${check}`;
  if (before[0].todo !== undefined) return `${test} is a todo, and a todo proves nothing about ${check}`;
  if (before[0].type !== "test:pass") return `${test} fails on the unchanged ${check} (${before[0].error || "no error text"}), so it cannot show what replacing the check changes`;

  const file = path.join(clone.dir, script);
  const mode = fs.statSync(file).mode & 0o777;
  const intact = fs.readFileSync(file, "utf8");
  // The named test again, on a clone whose commit holds the changed check (a test that goes through run-checks.sh reads the commit).
  const runWith = (text, subject) => {
    clone.reset();
    fs.writeFileSync(file, text);
    fs.chmodSync(file, mode);
    clone.git("add", "--", script);
    clone.git("-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "-m", subject);
    return runNamed(clone, entry);
  };
  for (const neutral of NEUTRALS) {
    const after = runWith(neutral.text(intact), "red proof: " + check + " with a comment line more");
    if (after.length === 1 && after[0].type === "test:fail") return `${test} fails when ${check} is given ${neutral.how}, which changes nothing the check does, so ${neutral.so}`;
    if (after.length !== 1 || after[0].type !== "test:pass" || after[0].skip !== undefined || after[0].todo !== undefined) return `${test} did not run to a pass when ${check} was given ${neutral.how} (it was skipped or did not run), so it is not shown to judge what the check says`;
  }
  for (const sabotage of SABOTAGES) {
    const after = runWith(sabotage.text(intact), "red proof: " + check + " cannot judge");
    if (after.length === 1 && after[0].type === "test:pass" && after[0].skip === undefined && after[0].todo === undefined) {
      return `${test} still passes when ${check} is ${sabotage.how}, so ${sabotage.so}`;
    }
    if (after.length !== 1 || after[0].type !== "test:fail") return `${test} did not run to a failure when ${check} was ${sabotage.how} (it was skipped or did not run), so it does not show the check failing`;
  }
  return null;
}

function proveDelegated(clone, check, entry) {
  const began = process.hrtime.bigint();
  clone.reset();
  let problem;
  try {
    problem = problemOf(clone, check, entry);
  } finally {
    clone.reset();
  }
  const seconds = Number(process.hrtime.bigint() - began) / 1e9;
  return problem ? { ok: false, problem, seconds } : { ok: true, seconds };
}

const FIXTURES = path.join(__dirname, "..", "fixtures");
const targetOf = (step) => step.to || step.edit || step.remove || step.write || step.link;

// One break of the clone. A break that no longer applies is a problem: it would leave the tree unbroken and the red
// run would then judge nothing new.
function applyBreak(dir, step) {
  const file = path.join(dir, targetOf(step) || "");
  const there = Boolean(fs.lstatSync(file, { throwIfNoEntry: false }));
  if (step.copy !== undefined) {
    const from = path.join(FIXTURES, step.copy);
    if (!fs.existsSync(from)) return `the fixture scripts/verify/fixtures/${step.copy} does not exist`;
    const mode = there ? fs.statSync(file).mode & 0o777 : fs.statSync(from).mode & 0o777;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.copyFileSync(from, file);
    fs.chmodSync(file, mode);
  } else if (step.edit !== undefined) {
    if (!there) return `${step.edit} does not exist, so it cannot be edited`;
    const text = fs.readFileSync(file, "utf8");
    const found = text.split(step.find).length - 1;
    if (found !== 1) return `the text ${JSON.stringify(step.find)} occurs ${found} times in ${step.edit}, and a break must find it exactly once`;
    fs.writeFileSync(file, text.replace(step.find, () => step.replace));
  } else if (step.remove !== undefined) {
    if (!there) return `${step.remove} does not exist, so it cannot be removed`;
    fs.rmSync(file, { recursive: true });
  } else if (step.write !== undefined || step.link !== undefined) {
    if (there) return `${targetOf(step)} exists already, and this break adds a new file`;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    if (step.link !== undefined) fs.symlinkSync(step.target, file);
    else fs.writeFileSync(file, step.text, { mode: step.mode || 0o644 });
  } else {
    return `a break must be one of copy, edit, remove, write or link, not ${JSON.stringify(step)}`;
  }
  return null;
}

function localProblem(clone, check, red) {
  const script = path.join(clone.dir, "scripts/verify/checks.d", check);
  if (!fs.existsSync(script)) return `scripts/verify/checks.d/${check} does not exist`;
  if (red.breaks.length === 0) return `the red entry ${red.id} of ${check} has no break`;
  if (!red.id || !red.says) return `a red entry of ${check} lacks its id, or the text only its break makes the check print (says)`;
  const skips = fs.mkdtempSync(path.join(path.dirname(clone.dir), "skips-"));
  const name = check.replace(/\.sh$/, "");
  const run = (args) => {
    fs.rmSync(path.join(skips, name), { force: true });
    const result = clone.sh(script, args, { env: { PARENTODO_CHECK_ROOT: clone.dir, PARENTODO_CHECK_SKIP_DIR: skips, PARENTODO_CHECK_NAME: name } });
    return { status: result.status, output: (result.stdout || "") + (result.stderr || "") + (result.error ? String(result.error) : ""), skipped: fs.existsSync(path.join(skips, name)) };
  };
  const said = (result) => `exit ${result.status}${result.output.trim() ? ", printing:\n" + result.output.trim() : ", printing nothing"}`;

  for (const step of red.given || []) {
    const stale = applyBreak(clone.dir, step);
    if (stale) return `the given change of ${check} (${red.id}) no longer applies: ${stale}`;
  }
  clone.git("add", "-A");
  const control = run(red.control);
  if (control.status !== 0) return `${check} ${red.control.join(" ")} must pass before the break, and it ended with ${said(control)}`;
  if (control.skipped) return `${check} ${red.control.join(" ")} recorded a skip before the break, so that pass judged nothing and is no control`;

  for (const step of red.breaks) {
    const stale = applyBreak(clone.dir, step);
    if (stale) return `the break of ${check} (${red.id}) no longer applies: ${stale}`;
  }
  clone.git("add", "-A");
  const broken = run(red.args);
  if (broken.status !== 1) return `${check} ${red.args.join(" ")} must end with exit 1 after the break, and it ended with ${said(broken)}`;
  const at = red.at || targetOf(red.breaks[0]);
  const wanted = [red.id + ":", " at " + at + ":", "Fix:", red.says];
  if (!broken.output.split("\n").some((line) => line.startsWith(wanted[0]) && wanted.slice(1).every((part) => line.includes(part)))) {
    return `${check} failed after the break, but no line starts with "${wanted[0]}" and holds "${wanted[1]}", "Fix:" and "${red.says}", so the failure is not shown to be this break; it ended with ${said(broken)}`;
  }
  const uncited = (red.cites || []).find((text) => !broken.output.includes(text));
  if (uncited !== undefined) return `${check} failed after the break, but its output does not hold "${uncited}", so the failure is not shown to be this break; it ended with ${said(broken)}`;
  return null;
}

function proveLocal(clone, check, red) {
  clone.reset();
  const problem = localProblem(clone, check, red);
  return problem ? { ok: false, problem } : { ok: true };
}

module.exports = { proveDelegated, proveLocal, scriptTestFiles, exitZero };
