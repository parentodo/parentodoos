"use strict";
//   proveDelegated(clone, check, entry) -> { ok: true, seconds } | { ok: false, problem, seconds }
//     entry: { id, verdict, cites, file, name }: the test <name> of the script test <file> makes the check print its
//     verdict, a finding "<id>: ..." that matches the pattern verdict, and a line for each pattern of cites
//   verdictProblem(check, entry) -> null, or what is wrong with the verdict and cites of a delegated row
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

const isHeader = (line, i) => (i === 0 && line.startsWith("#!")) || /^# run-checks: /.test(line);

function withLine(script, line, { atEnd = true } = {}) {
  const lines = script.split("\n");
  let at = 0;
  for (let i = 0; i < Math.min(lines.length, 10); i += 1) if (isHeader(lines[i], i)) at = i + 1;
  const text = [...lines.slice(0, at), line, ...lines.slice(at)].join("\n");
  return atEnd ? text + (text.endsWith("\n") ? "" : "\n") + line + "\n" : text;
}

const copyLine = (to) => `exec > >(tee -a '${to}') 2> >(tee -a '${to}' >&2)`;
const REFUSAL = /: unknown mode | could not run |nothing was verified/;
const isVerdict = ({ id, verdict }) => (line) => line.startsWith(id + ":") && line.includes(" at ") && line.includes("Fix:") && !REFUSAL.test(line) && verdict.test(line);
const notVerdicts = (check, id) => [
  ["a finding that holds nothing but the id", `${id}: x at f:1. Fix: y.`],
  ["the usage error of the check", `${id}: unknown mode '--bogus' at scripts/verify/checks.d/${check}:1. Fix: pass --staged or --all.`],
  ["a refusal that the check could not run", `${id}: tool.sh could not run (ERROR: no working java), so nothing was verified, at tool.sh:1. Fix: install it.`],
];
const NEEDED = 3;
const HEX = { x: 2, u: 4, c: 1 };
// The words every line that the pattern matches must hold: literal runs of three or more letters outside groups,
// character classes and optional parts. A word of the id as the id spells it, and "Fix", do not count, because every
// finding holds them.
function requiredWords(verdict, id) {
  const source = verdict.source;
  let text = "";
  let depth = 0;
  for (let i = 0; i < source.length; i += 1) {
    const c = source[i];
    let held = null;
    if (c === "\\") {
      i += 1;
      if (!/[A-Za-z0-9]/.test(source[i] ?? "")) held = source[i] ?? null;
      else if (source[i + 1] === "{" || source[i + 1] === "<") i = Math.max(i, source.indexOf(source[i + 1] === "{" ? "}" : ">", i));
      else i += HEX[source[i]] ?? 0;
    } else if (c === "[") {
      for (i += 1; i < source.length && source[i] !== "]"; i += 1) if (source[i] === "\\") i += 1;
    } else if (c === "(") depth += 1;
    else if (c === ")") depth -= 1;
    else if (c === "|" && depth === 0) return [];
    else if (c === "?" || c === "*" || /^\{(0|,)/.test(source.slice(i, i + 2))) text = text.slice(0, -1);
    else if (!"^$.+{}".includes(c)) held = c;
    text += depth === 0 && held !== null ? held : "\0";
  }
  const ofId = new Set(id.split(/[^A-Za-z]+/));
  const seen = new Set(["fix"]);
  return (text.match(/[A-Za-z]{3,}/g) ?? []).filter((word) => !ofId.has(word) && !seen.has(word.toLowerCase()) && seen.add(word.toLowerCase()));
}
const isPattern = (one) => one instanceof RegExp && !/[gy]/.test(one.flags);

function verdictProblem(check, { id, verdict, cites = [] }) {
  const lost = "so the proof cannot tell the verdict of the check from a usage error or a refusal that it could not run";
  if (verdict === undefined || verdict === null) return `has no verdict, a pattern for the finding its check prints in the red case, ${lost}`;
  if (!isPattern(verdict) || !Array.isArray(cites) || !cites.every(isPattern)) return `has a verdict or a cites entry that is no RegExp, or one with the flag g or y, which matches a line once and not the next time, ${lost}`;
  const loose = notVerdicts(check, id).find(([, line]) => verdict.test(line));
  if (loose) return `has the verdict ${verdict}, which also matches ${loose[0]} ("${loose[1]}"), ${lost}`;
  const words = requiredWords(verdict, id);
  if (words.length < NEEDED) return `has the verdict ${verdict}, which holds ${words.length} literal word${words.length === 1 ? "" : "s"} of three or more letters after its id${words.length > 0 ? " (" + words.join(", ") + ")" : ""} and needs ${NEEDED}, so another finding of its check can match it and the proof cannot tell which finding the test asserts`;
  return null;
}

const lineOf = (taken, status) => `if ${taken}; then exit ${status}; fi`;
const where = "before its first command and at its end";
const STATUSES = [
  { status: 0, so: "it never runs that check to a failure: it reads the check's file, runs something else or asserts nothing" },
  { status: 1, so: "it asserts only that the check fails, which a usage error does too, and never the finding the check prints" },
];
const SUBJECT = "red proof: one line more in ";

function runNamed(clone, entry) {
  const out = path.join(clone.dir, ".git", "red-proof-events.jsonl");
  fs.rmSync(out, { force: true });
  const pattern = "^" + entry.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$";
  clone.sh(process.execPath, ["--test", "--test-reporter=" + REPORTER, "--test-reporter-destination=" + out, "--test-name-pattern=" + pattern, entry.file], { env: { PARENTODO_GATE_NO_CACHE: undefined } });
  const lines = fs.existsSync(out) ? fs.readFileSync(out, "utf8").split("\n").filter(Boolean) : [];
  return lines.map((line) => JSON.parse(line)).filter((event) => event.name === entry.name);
}

function problemOf(clone, check, entry) {
  const script = "scripts/verify/checks.d/" + check;
  const test = `the test "${entry.name}" of ${entry.file}`;
  if (typeof entry.id !== "string" || !entry.id.trim()) return `the red entry of ${check} has no id, the finding ID its check prints, so the proof cannot tell a finding from any other line the check prints`;
  const loose = verdictProblem(check, entry);
  if (loose) return `the red entry of ${check} ${loose}`;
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
  const runWith = (line, text = withLine(intact, line)) => {
    clone.reset();
    fs.writeFileSync(file, text);
    fs.chmodSync(file, mode);
    clone.git("add", "--", script);
    clone.git("-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "-m", SUBJECT + check);
    return runNamed(clone, entry);
  };
  for (const { status } of STATUSES) {
    const line = lineOf("false", status);
    const after = runWith(line);
    if (after.length === 1 && after[0].type === "test:fail") return `${test} fails when ${check} is given the line "${line}" ${where}, which changes nothing the check does, so it pins the text of the check's file, not what the check says`;
    if (after.length !== 1 || after[0].type !== "test:pass" || after[0].skip !== undefined || after[0].todo !== undefined) return `${test} did not run to a pass when ${check} was given the line "${line}" ${where} (it was skipped or did not run), so it is not shown to judge what the check says`;
  }
  for (const { status, so } of STATUSES) {
    const line = lineOf("true", status);
    const after = runWith(line);
    if (after.length === 1 && after[0].type === "test:pass" && after[0].skip === undefined && after[0].todo === undefined) {
      return `${test} still passes when ${check} is given the line "${line}" ${where}, so ${so}`;
    }
    if (after.length !== 1 || after[0].type !== "test:fail") return `${test} did not run to a failure when ${check} was given the line "${line}" ${where} (it was skipped or did not run), so it does not show the check failing`;
  }

  const copy = path.join(fs.mkdtempSync(path.join(path.dirname(clone.dir), "printed-")), "lines");
  if (copy.includes("'")) return `the folder of the lane clone has a quote in its name (${copy}), so the proof cannot write the line that copies what ${check} prints`;
  const watched = runWith("", withLine(intact, copyLine(copy), { atEnd: false }));
  if (watched.length !== 1 || watched[0].type !== "test:pass" || watched[0].skip !== undefined || watched[0].todo !== undefined) {
    return `${test} did not run to a pass when ${check} copied what it prints to a file (the line "exec > >(tee -a <file>) 2> >(tee -a <file> >&2)" before its first command, which changes nothing the test can see), so the proof cannot see what the check printed for it`;
  }
  const printed = fs.existsSync(copy) ? fs.readFileSync(copy, "utf8").split("\n").filter(Boolean) : [];
  if (!printed.some(isVerdict(entry))) {
    return `${test} passes without ${check} printing a finding: while it ran, the check printed ${printed.length} line(s) and no line that starts with "${entry.id}:" and holds " at " and "Fix:" and matches the verdict of its row (${entry.verdict}; a usage error and a refusal that the check could not run never count), so the test asserts something else the check says or does (a usage line, a refusal, the error of a tool, its exit status) and never its verdict`;
  }
  const uncited = (entry.cites || []).find((cite) => !printed.some((line) => cite.test(line)));
  if (uncited) return `${test} makes ${check} print its verdict, but no line that matches ${uncited}, which the row cites, so the verdict is not shown to be the one the row names`;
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

module.exports = { proveDelegated, proveLocal, scriptTestFiles, verdictProblem };
