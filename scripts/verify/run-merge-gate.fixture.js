const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { hookTree } = require("../build/git-hooks.fixture.js");
const { firstText, fifo, told } = require("../build/lib/test-wait");
const { setLockOfThisMac, anchorEntryPoint, scratchLockScripts, lockScriptNames, hostileValues, outputOf } = require("../build/lib/lock-fixture");

for (const key of Object.keys(process.env)) if (key.startsWith("PARENTODO_GATE_")) delete process.env[key];

// merge-gate.js requires the impact manifest and the quarantine reader at load, so the fixture carries them too.
const SCRIPTS = ["run-merge-gate.sh", "fetch-gate-stamps.sh", "merge-gate.js", "gate-runner.js", "check-stamps.js", "nightly-status.sh", "check-doc-line-cites.js", "lib/doc-cites-parse.js", "lib/doc-cites-drift.js", "lib/doc-cites-history.js", "lib/doc-cites-stamps.js", "lib/gate-stamps.js", "lib/landing-base.js", "lib/changed-paths.js", "lib/gate-stamp.js", "lib/tree-bytes.js", "lib/impact-manifest.js", "lib/flaky-quarantine.js", "risk-tier.js"];
// The shell and program files lane() copies from ../build. fixture-copy-lists.test.js walks their `source` lines.
const LANE_BUILD_FILES = ["lib/flock-unit.sh", "lib/gate-hold-check.sh", "push-std.sh"];
// Every file lane() carries, repo path -> source path on disk (clean-env.allow is rewritten with the fake tools).
const LANE_COPIES = {
  "scripts/build/lib/clean-env.js": path.join(__dirname, "../build/lib/clean-env.js"),
  "scripts/build/lib/clean-env.sh": path.join(__dirname, "../build/lib/clean-env.sh"),
  "scripts/build/lib/clean-env.allow": path.join(__dirname, "../build/lib/clean-env.allow"),
  "scripts/build/lib/m4-simulator.js": path.join(__dirname, "../build/lib/m4-simulator.js"),
  "scripts/build/lib/m4-simulator.sh": path.join(__dirname, "../build/lib/m4-simulator.sh"),
  ...Object.fromEntries(LANE_BUILD_FILES.map((file) => ["scripts/build/" + file, path.join(__dirname, "../build", file)])),
};

// The fixture gate plans full and design gates, which only the M4 runs; naming this Mac as the M4 lets them run anywhere.
const thisMac = () => {
  const r = spawnSync("scutil", ["--get", "LocalHostName"], { encoding: "utf8" });
  assert.equal(r.status, 0, "lane() needs scutil (macOS)");
  return r.stdout.trim();
};

function git(cwd, ...args) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(r.status, 0, "git " + args.join(" ") + "\n" + r.stderr);
  return r.stdout.trim();
}

// A lane's gate runs the real check 14, so the fixture holds that script and every module it requires. A split of the
// check adds modules the hand-written copy list would miss, and the gate then prints no DOC_LINE_POLICY line; the walk
// follows the relative requires instead, and throws on one it cannot resolve rather than ship a fixture with a gap.
function copyWithRequires(from, into, base = __dirname) {
  const copied = new Set();
  const visit = (file) => {
    if (copied.has(file)) return;
    copied.add(file);
    const dest = path.join(into, path.relative(base, file));
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.copyFileSync(file, dest);
    for (const [, spec] of fs.readFileSync(file, "utf8").matchAll(/(?:require\s*\(\s*|from\s+|import\s*\(\s*|import\s+)["'](\.[^"']*)["']/g)) {
      const target = path.resolve(path.dirname(file), spec);
      const rel = path.relative(base, target);
      if (rel === ".." || rel.startsWith(".." + path.sep) || path.isAbsolute(rel)) throw new Error(`relative require ${spec} in ${file} leaves ${base}`);
      if (!fs.existsSync(target)) throw new Error(`relative require ${spec} in ${file} names no file at ${target}`);
      visit(target);
    }
  };
  visit(from);
}

const withFakeToolsFirstOnPath = (table, bin) => table.replace(/^(?=\/\S*\s+path\s)/m, bin + " path the fake tools of this test\n");

// A lane one commit ahead of dev/build. Its change is a server file, track A, so it needs the full product gate, and its
// diff-risk.js gives that gate the given rows and orders them by after (a waiting row to the row it waits for).
// baseTool: the text of the tier tool that dev/build holds, which then judges the lane in place of the real one.
// extra: more files of dev/build, as {path: text}, executable.
// m4: false names another Mac as the M4 in the base commit, so the full gate is refused here.
// functions: also give the lane a functions/ package and the deps check, with a fake npm that installs (true) or fails.
function lane(t, rows, after = {}, { functions, baseTool, extra = {}, m4 = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "run-merge-gate-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const bin = path.join(dir, "bin");
  fs.mkdirSync(bin);
  for (const tool of ["xcodebuild", "xcrun"]) fs.writeFileSync(path.join(bin, tool), "#!/bin/sh\necho " + tool + "\n", { mode: 0o755 });
  const repo = path.join(dir, "repo");
  fs.mkdirSync(path.join(repo, "scripts/verify/lib"), { recursive: true });
  git(dir, "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  for (const f of SCRIPTS) fs.copyFileSync(path.join(__dirname, f), path.join(repo, "scripts/verify", f));
  fs.mkdirSync(path.join(repo, "scripts/build/lib"), { recursive: true });
  for (const f of ["clean-env.js", "clean-env.sh"]) fs.copyFileSync(path.join(__dirname, "../build/lib", f), path.join(repo, "scripts/build/lib", f));
  fs.copyFileSync(path.join(__dirname, "../build/lib/m4-simulator.js"), path.join(repo, "scripts/build/lib/m4-simulator.js"));
  fs.writeFileSync(path.join(repo, "scripts/build/lib/m4-simulator.sh"), fs.readFileSync(path.join(__dirname, "../build/lib/m4-simulator.sh"), "utf8").replace(/^M4_LOCAL_HOSTNAME=\S+$/m, "M4_LOCAL_HOSTNAME=" + (m4 ? thisMac() : "Not-This-Mac")));
  fs.writeFileSync(path.join(repo, "scripts/build/lib/clean-env.allow"), withFakeToolsFirstOnPath(fs.readFileSync(path.join(__dirname, "../build/lib/clean-env.allow"), "utf8"), bin));
  for (const f of LANE_BUILD_FILES) {
    fs.mkdirSync(path.dirname(path.join(repo, "scripts/build", f)), { recursive: true });
    fs.copyFileSync(path.join(__dirname, "../build", f), path.join(repo, "scripts/build", f));
  }
  // The lock of this Mac and the entry points are this lane's own: a merge gate holds the real lock, and its row is an
  // ancestor of this test.
  setLockOfThisMac(path.join(repo, "scripts/build/lib/flock-unit.sh"), path.join(dir, "this-mac.lock"));
  anchorEntryPoint(path.join(repo, "scripts/build/lib/gate-hold-check.sh"), repo);
  if (baseTool !== undefined) fs.writeFileSync(path.join(repo, "scripts/verify/risk-tier.js"), baseTool);
  for (const [rel, body] of Object.entries(extra)) {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.writeFileSync(path.join(repo, rel), body, { mode: 0o755 });
  }
  if (functions !== undefined) {
    for (const f of ["scripts/verify/checks.d/50-functions-tests.sh", "scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/build/lib/proc-start.sh"]) {
      fs.mkdirSync(path.dirname(path.join(repo, f)), { recursive: true });
      fs.copyFileSync(path.join(__dirname, "../..", f), path.join(repo, f));
    }
    fs.mkdirSync(path.join(repo, "functions"));
    fs.writeFileSync(path.join(repo, "functions/package.json"), '{ "name": "functions" }\n');
    fs.writeFileSync(path.join(repo, "functions/package-lock.json"), '{ "lockfileVersion": 3 }\n');
    fs.writeFileSync(path.join(repo, ".gitignore"), "functions/node_modules\n");
    fs.mkdirSync(path.join(dir, "volume"));
    fs.writeFileSync(path.join(bin, "npm"), functions
      ? "#!/bin/sh\necho \"$*\" >> '" + path.join(dir, "npm-calls") + "'\nmkdir -p node_modules/firebase-admin && echo '{}' > node_modules/firebase-admin/package.json && cp package-lock.json node_modules/.package-lock.json\n"
      : "#!/bin/sh\necho 'npm error network'\nexit 1\n", { mode: 0o755 });
  }
  fs.writeFileSync(path.join(repo, "scripts/verify/diff-risk.js"), "require('fs').writeFileSync(" + JSON.stringify(path.join(dir, "plan-env.json")) + ", JSON.stringify(process.env));\nconst RANK = { docs: 0, design: 1, full: 2 };\nconst GATES = { docs: [], design: [], full: " + JSON.stringify(rows) + " };\nconst AFTER = " + JSON.stringify(after) + ";\nmodule.exports = { RANK, GATES, afterFor: (kind) => (kind === 'full' ? AFTER : {}), neededRows: (rows) => rows, classify: (paths) => ({ tier: 'docs', reasons: [], gate: [] }) };\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "checkout", "-qb", "lane");
  fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(repo, "functions/src/change.js"), "1\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "change");
  // A dev/build lock per lane: a real merge gate holds the real one while it runs this file.
  return { dir, repo, env: sealedEnv({ TMPDIR: dir, PATH: bin + path.delimiter + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: path.join(dir, "volume"), PARENTODO_DEV_LOCK_PATH: path.join(dir, "dev-build.lock") }) };
}

const gate = ({ repo, env }, extra = {}) => spawnSync("scripts/verify/run-merge-gate.sh", ["--base", "dev/build"], { cwd: repo, env: { ...env, ...extra }, encoding: "utf8" });
const stamp = (repo) => git(repo, "for-each-ref", "--format=%(refname)", "refs/gates/");

module.exports = { SCRIPTS, LANE_BUILD_FILES, LANE_COPIES, git, copyWithRequires, withFakeToolsFirstOnPath, lane, gate, stamp };
