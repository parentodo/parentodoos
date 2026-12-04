#!/usr/bin/env node
"use strict";
// FORMAL_TRACES and FORMAL_MODEL: the TLA+ model of the schedule shift rules (.agents/skills/formal-date-scheduler) and
// the TLC traces that the Swift and Node replay tests run against the real code must agree with each other.
//   node scripts/verify/check-formal-model.js --staged   pre-commit (checks.d/43-formal-model.sh)
//   node scripts/verify/check-formal-model.js --all      by hand, CI, and pre-push to dev/build, main or prod/build (a lane push passes --staged over its range)
//   node scripts/verify/check-formal-model.js --gate     full merge gate step (diff-risk.js GATES.full); merge-gate.js
//                                                        drops the row when the range touches no path in diff-risk.js NEEDS
// --staged and --all run check-traces-current.sh only when the change touches a file in coverage.txt, the skill folder,
// the trace fixtures, or this checker, its parser or its hook wrapper: the staged files, or for --all the files that differ from HEAD's first parent. The full
// model check (check.sh, about 22 s on the M4) is over the hook budget, so only --gate runs it, and --gate also runs
// check-traces-current.sh on every tree it runs on, so a --no-verify commit with stale traces cannot pass the gate.
// A missing toolchain (exit 2 of the skill scripts) refuses: a check that did not run proves nothing.
// MODELS lists the other formal models; each gets its hook check and its gate line the same way.
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { REPO_ROOT, git } = require("./lib/repo-files");
const { changedPaths } = require("./lib/changed-paths");
const { parseCoverage } = require("./check-formal-sync");

const crypto = require("node:crypto");
const os = require("node:os");

const SKILL = ".agents/skills/formal-date-scheduler";
const TRACES = "parentodo-ios/ParentodoTests/Fixtures/FormalTraces/";
const CURRENT = SKILL + "/check-traces-current.sh";
const CHECK = SKILL + "/check.sh";
// The pinned tla2tools.jar of every formal skill; its skill scripts source this file.
const TOOLCHAIN = "scripts/verify/lib/tla-toolchain.sh";
// The release whose bytes are PINNED_JAR_SHA256 in TOOLCHAIN (a test keeps the two together). scripts/setup.sh names it too.
const JAR_URL = "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar";
const HOME_JAR = "~/.local/share/tla/tla2tools.jar";
const TOOLBOX_JAR = "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar";
const AGAIN = "then run the same command again (make setup FULL_GATE=1 checks Java and the jar)";
const JAVA_FIX = `install Java 17 or later: brew install openjdk@17, then export JAVA="$(brew --prefix openjdk@17)/bin/java" (that formula does not put java on PATH), or set JAVA to any JDK 17 or later; ${AGAIN}`;
const NODE_FIX = `install node (brew install node) or set NODE to it; ${AGAIN}`;

const pinnedSha = (root) => (/^PINNED_JAR_SHA256=([0-9a-f]{64})/m.exec(fs.existsSync(path.join(root, TOOLCHAIN)) ? fs.readFileSync(path.join(root, TOOLCHAIN), "utf8") : "") || [])[1] || null;

// The lookup of check.sh and check-traces-current.sh: $TLA2TOOLS, else ~/.local/share/tla, else the Toolbox copy.
// A TLA2TOOLS set to a missing file is left to the skill scripts, which name it.
function findJar(env) {
  if (env.TLA2TOOLS) return env.TLA2TOOLS;
  return [path.join(env.HOME || os.homedir(), ".local/share/tla/tla2tools.jar"), TOOLBOX_JAR].find((f) => fs.existsSync(f)) || null;
}

// A TLA2TOOLS that is set wins over ~/.local/share/tla, so the fix must clear it or point it at the new file.
function jarFix(root, env) {
  const sha = pinnedSha(root) || "PINNED_JAR_SHA256 in " + TOOLCHAIN;
  const unset = env.TLA2TOOLS
    ? `then unset TLA2TOOLS (it points at ${env.TLA2TOOLS}, which is found first), in your shell profile too if it is set there, or export TLA2TOOLS="$HOME/.local/share/tla/tla2tools.jar", `
    : "";
  return `the pinned tla2tools.jar is TLC 2.19 from GitHub release v1.7.4, not the latest release: mkdir -p ~/.local/share/tla && curl -fL -o ${HOME_JAR} ${JAR_URL} && shasum -a 256 ${HOME_JAR} (it must print ${sha}), ${unset}${AGAIN}`;
}

// The skill scripts print one ERROR line; each kind gets the fix for that tool alone.
const TOOL_ERRORS = [
  [/is not the pinned/, (root, env) => `The jar it found is the wrong build, not a missing one. Fix: ${jarFix(root, env)}`],
  [/tla2tools\.jar/, (root, env) => `Fix: ${jarFix(root, env)}`],
  [/\bjava\b/i, () => `Fix: ${JAVA_FIX}`],
  [/\bnode\b/i, () => `Fix: ${NODE_FIX}`],
];

// Files the change touches, or null when there is no parent to compare with (every file counts).
function changedFiles(mode, root) {
  if (mode === "staged") return changedPaths({ root, staged: true });
  try {
    git(["rev-parse", "--verify", "--quiet", "HEAD^"], root);
  } catch {
    return null;
  }
  return changedPaths({ root, from: "HEAD^" });
}

function coveredFiles(root) {
  const cov = path.join(root, SKILL, "coverage.txt");
  return fs.existsSync(cov) ? parseCoverage(fs.readFileSync(cov, "utf8")).files : [];
}

// The changed files that the model or its traces depend on.
// The checker, its parser and its hook wrapper count too: a lane push runs only --staged (checks.d/README, "Slow checks").
const OWN = ["scripts/verify/check-formal-model.js", "scripts/verify/check-formal-sync.js", "scripts/verify/checks.d/43-formal-model.sh"];
function triggers(files, covered) {
  const set = new Set([...covered, ...OWN]);
  return files.filter((f) => set.has(f) || f.startsWith(SKILL + "/") || f.startsWith(TRACES));
}

function toolsMissing(id, script, output, root, env) {
  const said = (output.split("\n").find((l) => /ERROR/.test(l)) || "the toolchain is missing").trim();
  const [, fix] = TOOL_ERRORS.find(([re]) => re.test(said)) || [null, (r, e) => `Fix: ${JAVA_FIX.split(";")[0]}; ${jarFix(r, e)}; or ${NODE_FIX}`];
  return `${id}: ${script} could not run (${said}), so nothing was verified, at ${script}:1. ${fix(root, env)}.`;
}

const run = (root, rel, args, env) => {
  const r = spawnSync("bash", [path.join(root, rel), ...args], { cwd: root, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return { status: r.status, output: (r.stdout || "") + (r.stderr || "") };
};
// Neither the model check nor the trace check starts beside a merge gate: the GATE-HOLD line of
// scripts/build/lib/gate-hold-check.sh, or "" when the run may start.
function gateHold(root, env) {
  const ask = path.join(root, "scripts/build/lib/gate-hold-check.sh");
  if (!fs.existsSync(ask)) return "";
  const r = spawnSync("bash", [ask], { cwd: root, env, encoding: "utf8" });
  return r.status === 0 ? "" : (r.stderr || "").trim() || "GATE-HOLD: " + ask + " ended with exit " + r.status;
}
const tail = (text, n) => text.trimEnd().split("\n").slice(-n).join("\n");
// A TLC log from its first error line (a SANY parse error names its line and column there), else its last lines.
function excerpt(text) {
  const lines = text.trimEnd().split("\n");
  const at = lines.findIndex((l) => /\*\*\*Parse Error\*\*\*|^\*\*\* Errors?:|^Error:|Exception|OutOfMemoryError/.test(l));
  return at < 0 ? tail(text, 15) : lines.slice(at, at + 25).join("\n");
}

// Formal models besides the schedule shift one above, as data: the commit hook runs a model's hook scripts when a
// change touches a file its coverage.txt lists, its skill folder or its fixtures; the merge gate runs its gate scripts
// on every tree and prints one line per model. Each script exits 0 (current), 1 (refused) or 2 (toolchain missing).
const MODELS = [
  {
    id: "FORMAL_RECONCILER",
    skill: ".agents/skills/formal-scheduler",
    fixtures: ["parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerTraces/", "parentodo-ios/ParentodoTests/Fixtures/FormalReconcilerGraph/"],
    hook: ["check-manifest.sh", "check-traces-current.sh"],
    gate: ["check.sh", "check-traces-current.sh", "check-state-graph-current.sh"],
    fix: "run the script named above; after a model, cfg or coordinator change, rerun export-traces.sh and export-graph.sh in the skill folder and commit the regenerated fixtures with the change",
  },
];

function modelTriggers(model, files, root) {
  const cov = path.join(root, model.skill, "coverage.txt");
  const covered = new Set(fs.existsSync(cov) ? parseCoverage(fs.readFileSync(cov, "utf8")).files : []);
  return files.filter((f) => covered.has(f) || f.startsWith(model.skill + "/") || model.fixtures.some((d) => f.startsWith(d)));
}

// Runs a model's scripts in order and stops at the first refusal; the note is the model's one line.
function runModelScripts(model, scripts, root, env, why) {
  const started = Date.now();
  const policy = [];
  for (const name of scripts) {
    const rel = model.skill + "/" + name;
    if (!fs.existsSync(path.join(root, rel))) {
      return { problems: [`${model.id}: ${why}, but this tree has no ${rel}, so nothing was verified at ${rel}:1. Fix: restore it with git checkout dev/build -- ${model.skill}.`] };
    }
    const { status, output } = run(root, rel, [], env);
    // A script's POLICY lines (formal-scheduler's gen-cfgs.js, review r6) reach the hook and gate output even on a pass.
    policy.push(...output.split("\n").filter((l) => l.startsWith("POLICY: ")).map((l) => `${model.id} ${l}`));
    if (status === 2) return { problems: [toolsMissing(model.id, rel, output, root, env)] };
    if (status !== 0) {
      return { problems: [tail(output, 20), `${model.id}: ${rel} refused with exit ${status} (${why}) at ${rel}:1. Fix: ${model.fix}.`] };
    }
  }
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  return { problems: [], note: [`${model.id}: PASS ${scripts.join(", ")} (${why}), ${seconds} s`, ...policy].join("\n") };
}

function checkModelHooks(mode, root, env = process.env) {
  const files = changedFiles(mode, root);
  return MODELS.map((model) => {
    const hits = files === null ? ["(first commit)"] : modelTriggers(model, files, root);
    if (!hits.length) return { problems: [], note: `${model.id}: skipped, the change touches no file in ${model.skill}/coverage.txt, ${model.skill}/ or its fixtures` };
    return runModelScripts(model, model.hook, root, env, `${hits[0]} changed`);
  });
}

function checkModelGates(root, env = process.env) {
  return MODELS.map((model) => runModelScripts(model, model.gate, root, env, "the merge gate ran"));
}

const merge = (results) => ({
  problems: results.flatMap((r) => r.problems),
  note: results.map((r) => r.note).filter(Boolean).join("\n"),
});

function checkTraces(mode, root, env = process.env) {
  const files = changedFiles(mode, root);
  const hits = files === null ? ["(first commit)"] : triggers(files, coveredFiles(root));
  if (!hits.length) return { problems: [], note: `FORMAL_TRACES: skipped, the change touches no file in ${SKILL}/coverage.txt, ${SKILL}/ or ${TRACES}` };
  return runCurrent(root, env, `${hits[0]} changed`);
}

// Runs check-traces-current.sh; why says what made it run, for every line it prints.
function runCurrent(root, env, why) {
  const held = gateHold(root, env);
  if (held) return { held, problems: [] };
  if (!fs.existsSync(path.join(root, CURRENT))) {
    return {
      problems: [
        `FORMAL_TRACES: ${why}, but this tree has no ${CURRENT}, so nothing proves the TLC traces still match the model at ${CURRENT}:1. Fix: git merge dev/build after formal/model-traces has landed there (it adds the script), or restore it with git checkout dev/build -- ${CURRENT}.`,
      ],
    };
  }
  const { status, output } = run(root, CURRENT, [], env);
  if (status === 0) return { problems: [], note: `FORMAL_TRACES: the TLC traces match the model (${why})` };
  if (status === 2) return { problems: [toolsMissing("FORMAL_TRACES", CURRENT, output, root, env)] };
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
function resultLine(report, verdict, seconds) {
  const passes = (/^- Passes: (.*)$/m.exec(report) || [])[1] || "no report";
  const states = [...report.matchAll(/^- Distinct states found: (\d+)/gm)].map((m) => m[1]);
  return `FORMAL_MODEL: ${verdict}, ${passes}, distinct states ${states.join(" / ") || "?"}, ${seconds} s`;
}

function checkModel(root, env = process.env, outDir) {
  const held = gateHold(root, env);
  if (held) return { held, problems: [] };
  if (!fs.existsSync(path.join(root, CHECK))) {
    return { problems: [`FORMAL_MODEL: this tree has no ${CHECK}, so the schedule shift model cannot be checked at ${CHECK}:1. Fix: restore it with git checkout dev/build -- ${SKILL}.`] };
  }
  // check.sh only tests that the jar exists. Another TLC build may check other behaviours, so the pin is checked here.
  const pin = pinnedSha(root);
  if (!pin) return { problems: [`FORMAL_MODEL: ${TOOLCHAIN} has no PINNED_JAR_SHA256, so the tla2tools.jar cannot be checked at ${TOOLCHAIN}:1. Fix: restore it with git checkout dev/build -- ${TOOLCHAIN}.`] };
  const jar = findJar(env);
  if (jar && fs.existsSync(jar)) {
    const have = crypto.createHash("sha256").update(fs.readFileSync(jar)).digest("hex");
    if (have !== pin) {
      return { problems: [`FORMAL_MODEL: ${jar} is not the pinned tla2tools.jar (sha256 ${have}, pinned ${pin}), so TLC was not run and nothing was verified, at ${TOOLCHAIN}:1. Fix: ${jarFix(root, env)}.`] };
    }
  }
  const out = outDir || fs.mkdtempSync(path.join(os.tmpdir(), "formal-model-"));
  const started = Date.now();
  const { status, output } = run(root, CHECK, [out], env);
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  const reportPath = path.join(out, "report.md");
  const report = fs.existsSync(reportPath) ? fs.readFileSync(reportPath, "utf8") : "";
  // check.sh exits 1 whenever a pass lacks "No error has been found": a JVM that never started or a parse error too.
  const violated = status === 1 && /Error: Invariant .* is violated/.test(report + output);
  const line = resultLine(report, status === 0 ? "PASS" : violated ? "FAIL" : "BLOCKED", seconds);
  if (status === 0) {
    if (!outDir) fs.rmSync(out, { recursive: true, force: true });
    return { problems: [], note: line };
  }
  if (status === 2) return { problems: [line, toolsMissing("FORMAL_MODEL", CHECK, output, root, env)] };
  if (status === 1 && !violated) {
    const logs = ["core", "selection"].map((p) => path.join(out, p, "tlc.log")).filter((f) => fs.existsSync(f));
    return {
      problems: [
        logs.map((f) => `${path.relative(out, f)}:\n${excerpt(fs.readFileSync(f, "utf8"))}`).join("\n") || tail(output, 30),
        line,
        `FORMAL_MODEL: TLC did not finish (not an invariant violation), so nothing was verified (logs ${out}/core/tlc.log and ${out}/selection/tlc.log) at ${CHECK}:1. Fix: read the log lines above. The jar is the pinned one (checked before TLC ran). "Could not find or load main class tlc2.TLC" or another JVM error means a broken Java: run make setup FULL_GATE=1, which checks the Java that check.sh uses (JAVA if set, else java on PATH). A parse or evaluation error names a file and line: fix that line in the model. If you did not change the model, restore it with git checkout dev/build -- ${SKILL}. "OutOfMemoryError" or a killed JVM means too little free memory: close other apps and run bash ${CHECK} again.`,
      ],
    };
  }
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
  if (model.held) return model;
  const traces = runCurrent(root, env, "the merge gate ran");
  const notes = [model.note, traces.note].filter(Boolean);
  return { problems: [...model.problems, ...traces.problems], note: notes.join("\n") };
}

function reconcilerInputs(files, root) {
  const model = MODELS.find((m) => m.id === "FORMAL_RECONCILER");
  return [...modelTriggers(model, files, root), ...files.filter((f) => f === TOOLCHAIN)];
}

function reconcilerInputsChanged(root, env = process.env) {
  // Full ref names, so a tag named dev/build cannot stand in for the branch.
  const refs = env.FORMAL_POLICY_BASE
    ? [[env.FORMAL_POLICY_BASE, env.FORMAL_POLICY_BASE]]
    : [["refs/heads/dev/build", "dev/build"], ["refs/remotes/origin/dev/build", "origin/dev/build"]];
  let base = null;
  for (const [ref] of refs) {
    try { base = git(["merge-base", "HEAD", ref], root).trim(); break; } catch { /* next */ }
  }
  if (!base) return { changed: true, why: `no merge base with ${refs.map(([, name]) => name).join(" or ")}` };
  const diffed = changedPaths({ root, from: base });
  const untracked = git(["ls-files", "--others", "--exclude-standard", "-z"], root).split("\0");
  const files = [...new Set([...diffed, ...untracked].filter(Boolean))];
  const hits = reconcilerInputs(files, root);
  return hits.length
    ? { changed: true, why: `${hits[0]} changed since ${base.slice(0, 12)}` }
    : { changed: false, why: `inputs unchanged since ${base.slice(0, 12)}` };
}

function main(argv, root = REPO_ROOT, env = process.env) {
  const [mode] = argv;
  if (mode === "--reconciler-inputs-changed") {
    const r = reconcilerInputsChanged(argv[1] || root, env);
    console.log(r.why);
    return r.changed ? 0 : 3;
  }
  let result;
  // A held gate stops here, before any model or trace script starts; merge() drops `held`, so it cannot wait for the result.
  if (mode === "--gate" || mode === "--staged" || mode === "--all") {
    const held = gateHold(root, env);
    if (held) {
      console.error(held);
      return 3;
    }
  }
  if (mode === "--gate") result = merge([checkGate(root, env), ...checkModelGates(root, env)]);
  else if (mode === "--staged" || mode === "--all") result = merge([checkTraces(mode.slice(2), root, env), ...checkModelHooks(mode.slice(2), root, env)]);
  else {
    console.error("usage: check-formal-model.js --staged | --all | --gate | --reconciler-inputs-changed [<repo>]");
    return 2;
  }
  if (result.held) {
    console.error(result.held);
    return 3;
  }
  if (result.note) console.log(result.note);
  for (const p of result.problems) console.error(p);
  return result.problems.length ? 1 : 0;
}

if (require.main === module) process.exitCode = main(process.argv.slice(2));
module.exports = { main, reconcilerInputs, reconcilerInputsChanged, changedFiles, triggers, checkTraces, checkModel, checkGate, checkModelHooks, checkModelGates, MODELS, resultLine, JAR_URL, SKILL, TRACES, CURRENT, CHECK };
