#!/usr/bin/env node
"use strict";
// FORMAL_TRACES and FORMAL_MODEL: the TLA+ model of the schedule shift rules (.agents/skills/formal-date-scheduler) and
// the TLC traces that the Swift and Node replay tests run against the real code must agree with each other.
//   node scripts/verify/check-formal-model.js --staged   pre-commit (checks.d/43-formal-model.sh)
//   node scripts/verify/check-formal-model.js --all      pre-push for each pushed commit, by hand, CI
//   node scripts/verify/check-formal-model.js --gate     full merge gate step (diff-risk.js GATES.full), no path filter
// --staged and --all run check-traces-current.sh only when the change touches a file in coverage.txt, the skill folder
// or the trace fixtures: the staged files, or for --all the files that differ from HEAD's first parent. The full
// model check (check.sh, about 22 s on the M4) is over the hook budget, so only --gate runs it, and --gate also runs
// check-traces-current.sh on every tree, so a --no-verify commit with stale traces cannot pass the gate.
// A missing toolchain (exit 2 of the skill scripts) refuses: a check that did not run proves nothing.
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { REPO_ROOT, git } = require("./lib/repo-files");
const { parseCoverage } = require("./check-formal-sync");

const SKILL = ".agents/skills/formal-date-scheduler";
const TRACES = "parentodo-ios/ParentodoTests/Fixtures/FormalTraces/";
const CURRENT = SKILL + "/check-traces-current.sh";
const CHECK = SKILL + "/check.sh";
const TOOLS_FIX =
  'install what the error names: Java 17 or later (brew install openjdk@17, then export JAVA="$(brew --prefix openjdk@17)/bin/java", because that formula does not put java on PATH), tla2tools.jar 2.19 (https://github.com/tlaplus/tlaplus/releases) at ~/.local/share/tla/tla2tools.jar, or node (brew install node); or set JAVA, TLA2TOOLS or NODE to them; make setup FULL_GATE=1 lists what is missing; then run the same command again';

// Files the change touches, or null when there is no parent to compare with (every file counts).
function changedFiles(mode, root) {
  if (mode === "staged") return git(["diff", "--cached", "--name-only", "-z", "--no-renames"], root).split("\0").filter(Boolean);
  try {
    git(["rev-parse", "--verify", "--quiet", "HEAD^"], root);
  } catch {
    return null;
  }
  return git(["diff", "--name-only", "-z", "--no-renames", "HEAD^"], root).split("\0").filter(Boolean);
}

function coveredFiles(root) {
  const cov = path.join(root, SKILL, "coverage.txt");
  return fs.existsSync(cov) ? parseCoverage(fs.readFileSync(cov, "utf8")).files : [];
}

// The changed files that the model or its traces depend on.
function triggers(files, covered) {
  const set = new Set(covered);
  return files.filter((f) => set.has(f) || f.startsWith(SKILL + "/") || f.startsWith(TRACES));
}

function toolsMissing(id, script, output) {
  const said = output.split("\n").find((l) => /ERROR/.test(l)) || "the toolchain is missing";
  return `${id}: ${script} could not run (${said.trim()}), so nothing was verified, at ${script}:1. Fix: ${TOOLS_FIX}.`;
}

const run = (root, rel, args, env) => {
  const r = spawnSync("bash", [path.join(root, rel), ...args], { cwd: root, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return { status: r.status, output: (r.stdout || "") + (r.stderr || "") };
};
const tail = (text, n) => text.trimEnd().split("\n").slice(-n).join("\n");

function checkTraces(mode, root, env = process.env) {
  const files = changedFiles(mode, root);
  const hits = files === null ? ["(first commit)"] : triggers(files, coveredFiles(root));
  if (!hits.length) return { problems: [], note: `FORMAL_TRACES: skipped, the change touches no file in ${SKILL}/coverage.txt, ${SKILL}/ or ${TRACES}` };
  return runCurrent(root, env, `${hits[0]} changed`);
}

// Runs check-traces-current.sh; why says what made it run, for every line it prints.
function runCurrent(root, env, why) {
  if (!fs.existsSync(path.join(root, CURRENT))) {
    return {
      problems: [
        `FORMAL_TRACES: ${why}, but this tree has no ${CURRENT}, so nothing proves the TLC traces still match the model at ${CURRENT}:1. Fix: git merge dev/build after formal/model-traces has landed there (it adds the script), or restore it with git checkout dev/build -- ${CURRENT}.`,
      ],
    };
  }
  const { status, output } = run(root, CURRENT, [], env);
  if (status === 0) return { problems: [], note: `FORMAL_TRACES: the TLC traces match the model (${why})` };
  if (status === 2) return { problems: [toolsMissing("FORMAL_TRACES", CURRENT, output)] };
  if (status === 1) {
    return {
      problems: [
        tail(output, 15),
        `FORMAL_TRACES: the committed TLC traces in ${TRACES}tlc differ from what the model exports (${why}) at ${CURRENT}:1. Fix: run ${SKILL}/check.sh, then ${SKILL}/export-traces.sh, and commit the regenerated traces with the model change.`,
      ],
    };
  }
  return { problems: [tail(output, 15), `FORMAL_TRACES: ${CURRENT} ended with exit ${status}, which is not 0, 1 or 2, at ${CURRENT}:1. Fix: run bash ${CURRENT} and repair the script.`] };
}

// The result line for the gate log, read from check.sh's report.md.
function resultLine(report, status, seconds) {
  const passes = (/^- Passes: (.*)$/m.exec(report) || [])[1] || "no report";
  const states = [...report.matchAll(/^- Distinct states found: (\d+)/gm)].map((m) => m[1]);
  const verdict = status === 0 ? "PASS" : status === 1 ? "FAIL" : "BLOCKED";
  return `FORMAL_MODEL: ${verdict}, ${passes}, distinct states ${states.join(" / ") || "?"}, ${seconds} s`;
}

function checkModel(root, env = process.env, outDir) {
  if (!fs.existsSync(path.join(root, CHECK))) {
    return { problems: [`FORMAL_MODEL: this tree has no ${CHECK}, so the schedule shift model cannot be checked at ${CHECK}:1. Fix: restore it with git checkout dev/build -- ${SKILL}.`] };
  }
  const out = outDir || fs.mkdtempSync(path.join(require("node:os").tmpdir(), "formal-model-"));
  const started = Date.now();
  const { status, output } = run(root, CHECK, [out], env);
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  const reportPath = path.join(out, "report.md");
  const report = fs.existsSync(reportPath) ? fs.readFileSync(reportPath, "utf8") : "";
  const line = resultLine(report, status, seconds);
  if (status === 0) {
    if (!outDir) fs.rmSync(out, { recursive: true, force: true });
    return { problems: [], note: line };
  }
  if (status === 2) return { problems: [line, toolsMissing("FORMAL_MODEL", CHECK, output)] };
  if (status === 1) {
    return {
      problems: [
        report || tail(output, 30),
        line,
        `FORMAL_MODEL: an invariant of the schedule shift model is violated (counterexample above, full report ${reportPath}) at ${SKILL}/FuzzyDateScheduler.tla:1. Fix: read the last state of the trace, fix the code or the model rule it breaks, and run ${CHECK} until it exits 0.`,
      ],
    };
  }
  return { problems: [line, tail(output, 15), `FORMAL_MODEL: ${CHECK} ended with exit ${status}, which is not 0, 1 or 2, at ${CHECK}:1. Fix: run bash ${CHECK} and repair the script.`] };
}

// The merge gate step: the full model check, then the trace check on the same tree. Each prints one gate-log line.
function checkGate(root, env = process.env, outDir) {
  const model = checkModel(root, env, outDir);
  const traces = runCurrent(root, env, "the merge gate ran");
  const notes = [model.note, traces.note].filter(Boolean);
  return { problems: [...model.problems, ...traces.problems], note: notes.join("\n") };
}

function main(argv, root = REPO_ROOT, env = process.env) {
  const [mode] = argv;
  let result;
  if (mode === "--gate") result = checkGate(root, env);
  else if (mode === "--staged" || mode === "--all") result = checkTraces(mode.slice(2), root, env);
  else {
    console.error("usage: check-formal-model.js --staged | --all | --gate");
    return 2;
  }
  if (result.note) console.log(result.note);
  for (const p of result.problems) console.error(p);
  return result.problems.length ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));
module.exports = { main, changedFiles, triggers, checkTraces, checkModel, checkGate, resultLine, SKILL, TRACES, CURRENT, CHECK };
