"use strict";
// The gate and hook fixtures copy a hand-kept subset of the tree into a temp repo. merge-gate.js and gate-runner.js load
// their requires at start, so a module missing from a list kills the gate child inside that fixture. This walks the
// relative requires of every listed Node script, transitively, and names each file a list omits. A module reached
// through a relative require therefore cannot be forgotten: this test fails until every list carries it. A load a
// script makes in a child process or from a shell command is outside this walk.
// A second walk covers the shell half: each `source` / `.` line of a carried script must resolve, through the forms
// the tree uses, to a file the same fixture carries. That is how a lib a preflight check sources is caught.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { SCRIPTS, LANE_BUILD_FILES, LANE_COPIES } = require("./run-merge-gate.fixture.js");
const { GATE } = require("./merge-gate.fixture.js");
const { GATE: HARNESS_GATE } = require("./lib/merge-gate-harness.js");
const { TOOLS } = require("./land-ff.fixture.js");
const { ARMED_FILES, HOOK_TREE_FILES, HOOK_LIB_FILES, scriptsRoot } = require("../build/git-hooks.fixture.js");
const { PREFLIGHT_BUILD_LIBS, PREFLIGHT_VERIFY_LIBS } = require("./preflight-doctor.fixture.js");

const repoRoot = path.resolve(__dirname, "../..");
const repoPath = (file) => path.relative(repoRoot, file).split(path.sep).join("/");
const REQUIRES = /(?:require\s*\(\s*|from\s+|import\s*\(\s*|import\s+)["'](\.[^"']*)["']/g;

// Node loads "./x" as x, x.js, x.json or x/index.js. A directory alone names no module body.
function resolveRequired(from, spec) {
  const base = path.resolve(path.dirname(from), spec);
  const found = [base, base + ".js", base + ".json", path.join(base, "index.js")].find((file) => fs.existsSync(file) && fs.statSync(file).isFile());
  assert.ok(found, `${repoPath(from)} requires ${spec}, which names no file`);
  return found;
}

// Every file the entries load through a relative require, the entries included.
function requireClosure(entries) {
  const seen = new Set();
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    for (const [, spec] of fs.readFileSync(file, "utf8").matchAll(REQUIRES)) visit(resolveRequired(file, spec));
  };
  for (const entry of entries) visit(entry);
  return [...seen];
}

const copies = (names) => Object.fromEntries(names.map((name) => ["scripts/verify/" + name, path.join(__dirname, name)]));
const fromScriptsRoot = (files) => Object.fromEntries(files.map((file) => ["scripts/" + file, path.join(scriptsRoot, file)]));
const LISTS = [
  // lane() copies clean-env.js and m4-simulator.js beside the list because gate-runner.js loads them, and writes its own diff-risk.js to
  // control the gate rows.
  { name: "run-merge-gate.fixture.js SCRIPTS", files: copies(SCRIPTS), beside: ["scripts/build/lib/clean-env.js", "scripts/build/lib/m4-simulator.js", "scripts/verify/diff-risk.js"] },
  { name: "merge-gate.fixture.js GATE", files: GATE, beside: [] },
  { name: "lib/merge-gate-harness.js GATE", files: HARNESS_GATE, beside: [] },
  { name: "land-ff.fixture.js TOOLS", files: TOOLS, beside: [] },
  // Both hook fixtures copy js-tokens.js beside their list, for check-split-equivalence.js.
  { name: "git-hooks.fixture.js buildArmedRepo", files: fromScriptsRoot(ARMED_FILES), beside: ["functions/tools/js-tokens.js"] },
  { name: "git-hooks.fixture.js hookTree", files: fromScriptsRoot(HOOK_TREE_FILES), beside: ["functions/tools/js-tokens.js"] },
];

for (const list of LISTS) {
  test(`${list.name} carries every file its Node scripts load through a relative require`, () => {
    const carried = new Set([...Object.keys(list.files), ...list.beside]);
    const entries = Object.entries(list.files).filter(([rel]) => rel.endsWith(".js")).map(([, from]) => from);
    assert.ok(entries.length > 0, "the list holds no Node script to walk");
    const missing = requireClosure(entries).map(repoPath).filter((rel) => !carried.has(rel));
    assert.deepEqual(missing, [], `${list.name} omits ${missing.join(", ")}`);
  });
}

// The shell half. Each form the tree uses today: a path beside the file through BASH_SOURCE, a variable holding a
// repo folder, and a literal repo path. A `source` may follow `||` (functions-deps.sh loads proc-start.sh that way) or
// start an indented line (pre-push sources hook-slots.sh inside an `if`); every source line in the tree ends with its
// path, so the rest of the line is the argument.
const SOURCE_CMD = /(?:^[ \t]*|[;&|]\s*|\b(?:then|do|else)\s+)(?:source|\.)\s+/g;
function sourceArgs(line) {
  const out = [];
  for (const match of line.matchAll(SOURCE_CMD)) {
    const rest = line.slice(match.index + match[0].length).replace(/\s+#.*$/, "").trim();
    if (rest) out.push(rest.replace(/^"(.*)"$/, "$1").replace(/^'(.*)'$/, "$1"));
  }
  return out;
}
function resolveSource(from, arg, vars) {
  const dir = path.posix.dirname(from);
  let match;
  if ((match = /^\$\(cd "\$\(dirname "\$\{BASH_SOURCE\[0\]\}"\)" && pwd\)\/(.+)$/.exec(arg))) return path.posix.normalize(dir + "/" + match[1]);
  if ((match = /^\$\(dirname "\$\{BASH_SOURCE\[0\]\}"\)\/(.+)$/.exec(arg))) return path.posix.normalize(dir + "/" + match[1]);
  if ((match = /^\$\{BASH_SOURCE\[0\]%\/\*\}\/(.+)$/.exec(arg))) return path.posix.normalize(dir + "/" + match[1]);
  if ((match = /^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(?:\/(.*))?$/.exec(arg))) {
    if (!(match[1] in vars)) return null;
    return path.posix.normalize(match[2] ? vars[match[1]] + "/" + match[2] : vars[match[1]]);
  }
  if (/^[A-Za-z0-9_][A-Za-z0-9_./-]*$/.test(arg)) return path.posix.normalize(arg);
  return null;
}

// { name, carried:Set, scripts:{repoPath->sourcePath}, vars, unresolvable:[{file, text, reason}] }
const SHELL_LISTS = (() => {
  const laneScripts = Object.fromEntries([
    ...SCRIPTS.filter((file) => file.endsWith(".sh")).map((file) => ["scripts/verify/" + file, path.join(__dirname, file)]),
    ...Object.entries(LANE_COPIES).filter(([rel]) => rel.endsWith(".sh")),
  ]);
  const lane = {
    name: "run-merge-gate.fixture.js lane()",
    carried: new Set([...SCRIPTS.map((file) => "scripts/verify/" + file), ...Object.keys(LANE_COPIES), "scripts/verify/diff-risk.js"]),
    scripts: laneScripts,
    vars: { here: "scripts/verify", SCRIPT_DIR: "scripts/verify" },
    unresolvable: [],
  };

  const hooks = fs.readdirSync(path.join(scriptsRoot, "build", "git-hooks")).map((name) => "scripts/build/git-hooks/" + name);
  const hookScripts = {};
  for (const rel of hooks) hookScripts[rel] = path.join(scriptsRoot, rel.slice("scripts/".length));
  for (const file of HOOK_TREE_FILES) if (file.endsWith(".sh")) hookScripts["scripts/" + file] = path.join(scriptsRoot, file);
  for (const file of HOOK_LIB_FILES) if (file.endsWith(".sh")) hookScripts["scripts/build/lib/" + file] = path.join(scriptsRoot, "build/lib", file);
  const gitHooks = {
    name: "git-hooks.fixture.js hookTree()",
    carried: new Set([...hooks, ...HOOK_TREE_FILES.map((file) => "scripts/" + file), ...HOOK_LIB_FILES.map((file) => "scripts/build/lib/" + file), "functions/tools/js-tokens.js"]),
    scripts: hookScripts,
    vars: { hooks_dir: "scripts/build/git-hooks", lock_unit: "scripts/build/lib/flock-unit.sh", here: "scripts/review", SCRIPT_DIR: "scripts/review" },
    unresolvable: [],
  };

  const preflight = fs.readdirSync(path.join(__dirname, "preflight")).filter((name) => !name.endsWith(".test.js")).map((name) => "scripts/verify/preflight/" + name);
  const preflightScripts = { "scripts/verify/preflight-doctor.sh": path.join(__dirname, "preflight-doctor.sh"), "scripts/build/build-paths.sh": path.join(__dirname, "..", "build", "build-paths.sh") };
  for (const rel of preflight) if (rel.endsWith(".sh")) preflightScripts[rel] = path.join(__dirname, rel.slice("scripts/verify/".length));
  for (const file of PREFLIGHT_BUILD_LIBS) if (file.endsWith(".sh")) preflightScripts["scripts/build/lib/" + file] = path.join(__dirname, "..", "build", "lib", file);
  for (const file of PREFLIGHT_VERIFY_LIBS) if (file.endsWith(".sh")) preflightScripts["scripts/verify/lib/" + file] = path.join(__dirname, "lib", file);
  const doctor = {
    name: "preflight-doctor.fixture.js makeFixture()",
    carried: new Set(["scripts/verify/preflight-doctor.sh", ...preflight, "scripts/build/build-paths.sh",
      ...PREFLIGHT_BUILD_LIBS.map((file) => "scripts/build/lib/" + file), ...PREFLIGHT_VERIFY_LIBS.map((file) => "scripts/verify/lib/" + file), "scripts/verify/check-functions-runtime.js"]),
    scripts: preflightScripts,
    vars: { SCRIPT_DIR: "scripts/verify" },
    unresolvable: [],
  };
  return [lane, gitHooks, doctor];
})();

function shellProblems(fixture) {
  const problems = [];
  const used = new Set();
  for (const [rel, from] of Object.entries(fixture.scripts)) {
    for (const line of fs.readFileSync(from, "utf8").split("\n")) {
      for (const arg of sourceArgs(line)) {
        const target = resolveSource(rel, arg, fixture.vars);
        if (target === null || target.startsWith("..") || path.posix.isAbsolute(target)) {
          const entry = fixture.unresolvable.find((one) => one.file === rel && one.text === arg);
          if (entry) used.add(entry);
          else problems.push(`${rel} sources ${arg}, which this walk cannot resolve`);
        } else if (!fixture.carried.has(target)) {
          problems.push(`${rel} sources ${arg} -> ${target}, which the fixture does not carry`);
        }
      }
    }
  }
  for (const entry of fixture.unresolvable) if (!used.has(entry)) problems.push(`stale unresolvable entry ${entry.file}: ${entry.text} (${entry.reason})`);
  return problems;
}

for (const fixture of SHELL_LISTS) {
  test(`${fixture.name} carries every file its shell scripts source`, () => {
    const problems = shellProblems(fixture);
    assert.deepEqual(problems, [], `${fixture.name}:\n${problems.join("\n")}`);
  });
}

test("an indented source line is walked, so a dropped copy fails", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "fixture-copy-lists-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.mkdirSync(path.join(dir, "scripts/verify"), { recursive: true });
  const script = path.join(dir, "scripts/verify/entry.sh");
  fs.writeFileSync(script, '#!/bin/sh\nif true; then\n  source "$SCRIPT_DIR/dep.sh"\nfi\n');
  const problems = shellProblems({
    name: "an indented source",
    carried: new Set(["scripts/verify/entry.sh"]),
    scripts: { "scripts/verify/entry.sh": script },
    vars: { SCRIPT_DIR: "scripts/verify" },
    unresolvable: [],
  });
  assert.deepEqual(problems, ["scripts/verify/entry.sh sources $SCRIPT_DIR/dep.sh -> scripts/verify/dep.sh, which the fixture does not carry"]);
});
