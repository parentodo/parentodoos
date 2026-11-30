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

const SCRIPTS = ["run-merge-gate.sh", "fetch-gate-stamps.sh", "merge-gate.js", "gate-runner.js", "check-stamps.js", "lib/changed-paths.js", "lib/gate-stamp.js", "risk-tier.js"];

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

// A lane one commit ahead of dev/build. Its change is a file no tier rule knows, so it needs the full gate, and its
// diff-risk.js gives that gate the given rows and orders them by after (a waiting row to the row it waits for).
// baseTool: the text of the tier tool that dev/build holds, which then judges the lane in place of the real one.
// extra: more files of dev/build, as {path: text}, executable.
// functions: also give the lane a functions/ package and the deps check, with a fake npm that installs (true) or fails.
function lane(t, rows, after = {}, { functions, baseTool, extra = {} } = {}) {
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
  fs.writeFileSync(path.join(repo, "scripts/build/lib/clean-env.allow"), withFakeToolsFirstOnPath(fs.readFileSync(path.join(__dirname, "../build/lib/clean-env.allow"), "utf8"), bin));
  for (const f of ["lib/flock-unit.sh", "lib/gate-hold-check.sh", "push-std.sh"]) {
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
  fs.writeFileSync(path.join(repo, "scripts/verify/diff-risk.js"), "require('fs').writeFileSync(" + JSON.stringify(path.join(dir, "plan-env.json")) + ", JSON.stringify(process.env));\nconst RANK = { docs: 0, design: 1, full: 2 };\nconst GATES = { docs: [], design: [], full: " + JSON.stringify(rows) + " };\nconst AFTER = " + JSON.stringify(after) + ";\nmodule.exports = { RANK, GATES, afterFor: (kind) => (kind === 'full' ? AFTER : {}), classify: (paths) => ({ tier: 'docs', reasons: [], gate: [] }) };\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "checkout", "-qb", "lane");
  fs.writeFileSync(path.join(repo, "change.js"), "1\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "change");
  // A dev/build lock per lane: a real merge gate holds the real one while it runs this file.
  return { dir, repo, env: sealedEnv({ TMPDIR: dir, PATH: bin + path.delimiter + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: path.join(dir, "volume"), PARENTODO_DEV_LOCK_PATH: path.join(dir, "dev-build.lock") }) };
}

const gate = ({ repo, env }, extra = {}) => spawnSync("scripts/verify/run-merge-gate.sh", ["--base", "dev/build"], { cwd: repo, env: { ...env, ...extra }, encoding: "utf8" });
const stamp = (repo) => git(repo, "for-each-ref", "--format=%(refname)", "refs/gates/");

// "bash run-merge-gate.sh" imports a caller's exported functions (an exec among them) before
// clean_env runs. Run as a program, its #!/bin/bash -p imports none.
test("no repo file starts run-merge-gate.sh through a shell", () => {
  const root = path.join(__dirname, "..", "..");
  const shellForm = /(^|[\s;&|(`'"])(\/bin\/)?(ba|z|da|k)?sh(\s+-\S+)*\s+\S*run-merge-gate\.sh/;
  const spawnForm = /\bspawn(Sync)?\(\s*["'](\/bin\/)?(ba)?sh["']\s*,\s*\[\s*["'][^"']*run-merge-gate\.sh/;
  const files = git(root, "grep", "-lF", "run-merge-gate.sh").split("\n").filter(Boolean);
  const callers = files.flatMap((f) => fs.readFileSync(path.join(root, f), "utf8").split("\n")
    .flatMap((line, i) => ((/\.m?js$/.test(f) ? spawnForm : shellForm).test(line) ? [f + ":" + (i + 1) + ": " + line.trim()] : [])));
  assert.deepEqual(callers, []);
});

test("every row passing records the full gate stamp for HEAD's tree and prints the log dir and a timing table", (t) => {
  const l = lane(t, ["echo one", "echo two"]);
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}"));
  const logDir = /\[gate\] logs: (\S+)/.exec(r.stdout)[1];
  assert.deepEqual(fs.readdirSync(logDir).map((f) => fs.readFileSync(path.join(logDir, f), "utf8")).sort(), ["one\n", "two\n"]);
  assert.match(r.stdout, /\[gate\] 1 +passed +\d+\.\ds +0 +echo one/);
  assert.match(r.stdout, /\[gate\] 2 +passed +\d+\.\ds +0 +echo two/);
});

test("run-merge-gate.sh runs gate-runner.js and merge-gate.js in a clean env, and its rows keep this Mac's names", (t) => {
  const l = lane(t, ['echo "$PARENTODO_CPU_ARCH $XDG_CONFIG_HOME" > ../row.txt']);
  const fake = path.join(l.dir, "fake");
  fs.mkdirSync(fake);
  fs.writeFileSync(path.join(fake, "node"), "#!/bin/sh\necho ran >> '" + path.join(l.dir, "node.ran") + "'\nexit 0\n", { mode: 0o755 });
  fs.writeFileSync(path.join(l.dir, "preload.js"), "require('fs').appendFileSync(" + JSON.stringify(path.join(l.dir, "preload.ran")) + ", 'ran');\n");
  fs.writeFileSync(path.join(l.dir, "startup.sh"), "echo ran >> '" + path.join(l.dir, "startup.ran") + "'\n");
  const caller = {
    ...l.env, PATH: fake + path.delimiter + l.env.PATH, NODE_OPTIONS: "--require " + path.join(l.dir, "preload.js"), BASH_ENV: path.join(l.dir, "startup.sh"), PARENTODO_NEW_THING: "1",
    GOOGLE_APPLICATION_CREDENTIALS: path.join(l.dir, "decoy.json"), CLOUDSDK_CONFIG: l.dir, XDG_CONFIG_HOME: l.dir, PARENTODO_CPU_ARCH: "arm64",
  };
  const r = spawnSync("scripts/verify/run-merge-gate.sh", ["--base", "dev/build"], { cwd: l.repo, env: caller, encoding: "utf8" });
  assert.equal(fs.existsSync(path.join(l.dir, "node.ran")), false, "a node first on the caller's PATH ran the gate");
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}"));
  assert.equal(fs.existsSync(path.join(l.dir, "preload.ran")), false, "the caller's NODE_OPTIONS reached gate-runner.js");
  assert.equal(fs.existsSync(path.join(l.dir, "startup.ran")), false, "the caller's BASH_ENV ran in run-merge-gate.sh");
  const plan = JSON.parse(fs.readFileSync(path.join(l.dir, "plan-env.json"), "utf8"));
  assert.deepEqual([plan.GOOGLE_APPLICATION_CREDENTIALS, plan.CLOUDSDK_CONFIG, plan.XDG_CONFIG_HOME, plan.PARENTODO_NEW_THING], ["/var/empty/no-credentials.json", "/var/empty", undefined, undefined], "merge-gate.js env");
  const [arch, config] = fs.readFileSync(path.join(l.dir, "row.txt"), "utf8").trim().split(" ");
  assert.equal(arch, "arm64", "a row lost a name of this Mac");
  assert.ok(config.startsWith(/\[gate\] logs: (\S+)/.exec(r.stdout)[1] + path.sep), "the row's config folder is not its own: " + config);
});

// Review gate-cache-key r4 F3: a pass is a ref its own user can write, so the merge gate runs every row on a tree it
// passed before. Pre-review attack F3: no lane build reads a row pass, so the gate writes none.
test("the merge gate runs a row again on a tree it passed before, and records no row pass", (t) => {
  const l = lane(t, ['echo ran >> "$TMPDIR/ran"']);
  const first = gate(l);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const again = gate(l);
  assert.equal(again.status, 0, again.stdout + again.stderr);
  assert.doesNotMatch(again.stdout, /already passed/);
  assert.match(again.stdout, /\[gate\] 1 +passed +\d+\.\ds +0 +echo ran/);
  assert.equal(fs.readFileSync(path.join(l.dir, "ran"), "utf8"), "ran\nran\n");
  assert.equal(git(l.repo, "for-each-ref", "refs/parentodo-checks/"), "", "the gate recorded a row pass");
});

// Review r2 of doc-line-cite-checks: a lane that adds a cites-at marker takes its doc out of the drift check, so the
// gate log names it.
test("the gate log prints a DOC_LINE_POLICY line for a cites-at marker the lane adds", (t) => {
  const l = lane(t, ["echo one"]);
  copyWithRequires(path.join(__dirname, "check-doc-line-cites.js"), path.join(l.repo, "scripts/verify"));
  const base = git(l.repo, "rev-parse", "dev/build");
  fs.mkdirSync(path.join(l.repo, "docs/research"), { recursive: true });
  fs.writeFileSync(path.join(l.repo, "docs/research/2026-01-01-snap.md"), "<!-- cites-at: " + base + " -->\nsee change.js\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "pin a snapshot");
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^run-merge-gate: DOC_LINE_POLICY: docs\/research\/2026-01-01-snap\.md adds cites-at [0-9a-f]{40}, /m);
});

test("the fixture copies a lib module planted in the check's require list, and refuses one it cannot resolve", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "require-closure-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const src = path.join(dir, "verify");
  fs.mkdirSync(src, { recursive: true });
  fs.copyFileSync(path.join(__dirname, "check-doc-line-cites.js"), path.join(src, "check-doc-line-cites.js"));
  fs.cpSync(path.join(__dirname, "lib"), path.join(src, "lib"), { recursive: true });
  fs.writeFileSync(path.join(src, "lib/planted.js"), 'require("./deeper.js");\n');
  fs.writeFileSync(path.join(src, "lib/deeper.js"), "module.exports = 2;\n");
  const check = path.join(src, "check-doc-line-cites.js");
  fs.appendFileSync(check, '\nrequire("./lib/planted.js");\n');
  copyWithRequires(check, path.join(dir, "fixture"), src);
  assert.equal(fs.readFileSync(path.join(dir, "fixture/lib/planted.js"), "utf8"), 'require("./deeper.js");\n');
  assert.equal(fs.readFileSync(path.join(dir, "fixture/lib/deeper.js"), "utf8"), "module.exports = 2;\n");
  fs.writeFileSync(path.join(src, "missing.js"), 'require("./lib/missing.js");\n');
  assert.throws(() => copyWithRequires(path.join(src, "missing.js"), path.join(dir, "missing"), src), /names no file/);
  fs.writeFileSync(path.join(dir, "outside.js"), "module.exports = 3;\n");
  fs.writeFileSync(path.join(src, "outside.js"), 'require("../outside.js");\n');
  assert.throws(() => copyWithRequires(path.join(src, "outside.js"), path.join(dir, "outside"), src), /leaves/);
});

test("a failing row writes no stamp and names the row and its log", (t) => {
  const l = lane(t, ["echo fine", "echo nope; exit 4"]);
  const r = gate(l);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), "");
  const log = /row failed: echo nope; exit 4 \(log (\S+)\)/.exec(r.stderr);
  assert.ok(log, r.stderr);
  assert.equal(fs.readFileSync(log[1], "utf8"), "nope\n");
});

// A fresh worktree has no functions/node_modules. The preflight row refused it with exit 2, but only after the rows
// before it had run for about 10 minutes (2026-11-26 ledger).
test("a tree whose functions dependencies cannot be installed is refused before any row runs, with the fix", (t) => {
  const l = lane(t, ["touch ran"], {}, { functions: false });
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /npm error network\nFUNCTIONS:NODE_MODULES_MISSING: npm ci could not install.*Fix: /);
  assert.match(r.stderr, /run-merge-gate: no row ran, because the functions dependencies are not installed/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});
test("a tree without functions/node_modules gets the dependencies installed once and linked before the rows run", (t) => {
  const l = lane(t, ["test -f functions/node_modules/firebase-admin/package.json && touch ran"], {}, { functions: true });
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.ok(fs.lstatSync(path.join(l.repo, "functions/node_modules")).isSymbolicLink());
  fs.unlinkSync(path.join(l.repo, "functions/node_modules"));
  fs.rmSync(path.join(l.repo, "ran"));
  const again = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(again.status, 0, again.stdout + again.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.equal(fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length, 1, "the installed copy is linked again, not installed again");
});

// A lane that ran the gate once keeps its link. When git merge dev/build then brings a new package-lock.json, the link
// still pointed at the old lock's install, and the gate stamped the new tree on the old deps (review of 7bb837d3).
test("a package-lock.json change relinks the dependencies to that lock's install before the rows run", (t) => {
  const l = lane(t, ["cp functions/node_modules/.package-lock.json ../used-lock"], {}, { functions: true });
  const first = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const oldTarget = fs.readlinkSync(path.join(l.repo, "functions/node_modules"));
  fs.writeFileSync(path.join(l.repo, "functions/package-lock.json"), '{ "lockfileVersion": 3, "bumped": true }\n');
  git(l.repo, "commit", "-qam", "bump the lock");
  const second = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.notEqual(fs.readlinkSync(path.join(l.repo, "functions/node_modules")), oldTarget, "the link still points at the old lock's install");
  assert.equal(fs.readFileSync(path.join(l.dir, "used-lock"), "utf8"), '{ "lockfileVersion": 3, "bumped": true }\n', "the row ran on the old lock's deps");
  assert.equal(fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length, 2, "each lock is installed once");
});

// An exported PARENTODO_CHECK_ROOT (another lane's shell) made --link link that other tree (review of 7bb837d3).
test("an exported PARENTODO_CHECK_ROOT does not redirect the dependency link away from the gated tree", (t) => {
  const l = lane(t, ["test -f functions/node_modules/firebase-admin/package.json && touch ran"], {}, { functions: true });
  const other = fs.mkdtempSync(path.join(os.tmpdir(), "run-merge-gate-other-"));
  t.after(() => fs.rmSync(other, { recursive: true, force: true }));
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1", PARENTODO_CHECK_ROOT: other });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
});

// A real functions/node_modules made by npm ci (the old Fix text) stayed in use after git merge dev/build bumped the
// lock, and the gate stamped the new tree on the old deps (review of 4f47cdc9, finding 2).
test("a real functions/node_modules folder installed for another package-lock.json is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"], {}, { functions: true });
  const versions = (v) => JSON.stringify({ lockfileVersion: 3, packages: { "": {}, "node_modules/firebase-admin": { version: v } } }) + "\n";
  fs.writeFileSync(path.join(l.repo, "functions/package-lock.json"), versions("2.0.0"));
  git(l.repo, "commit", "-qam", "bump firebase-admin");
  const modules = path.join(l.repo, "functions/node_modules");
  fs.mkdirSync(path.join(modules, "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(modules, "firebase-admin/package.json"), "{}\n");
  fs.writeFileSync(path.join(modules, ".package-lock.json"), versions("1.0.0"));
  const stale = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(stale.status, 2, stale.stdout + stale.stderr);
  assert.match(stale.stderr, /FUNCTIONS:NODE_MODULES_STALE: functions\/node_modules is a folder installed for another package-lock\.json.*Fix: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.ok(fs.existsSync(path.join(modules, "firebase-admin/package.json")), "the folder was deleted");
  fs.writeFileSync(path.join(modules, ".package-lock.json"), versions("2.0.0"));
  const current = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(current.status, 0, current.stdout + current.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), true);
  assert.equal(fs.lstatSync(modules).isSymbolicLink(), false, "a current real folder is used as it is");
});

const npmCalls = (l) => (fs.existsSync(path.join(l.dir, "npm-calls")) ? fs.readFileSync(path.join(l.dir, "npm-calls"), "utf8").trim().split("\n").length : 0);
// signal: a test's t.signal, so a run that waits forever is killed when the test times out, and fails it.
function link(l, volume, signal) {
  return new Promise((resolve) => {
    const child = spawn("bash", ["scripts/verify/checks.d/50-functions-tests.sh", "--link"], { cwd: l.repo, env: { ...l.env, PARENTODO_BUILD_VOLUME_ROOT: volume }, signal });
    child.on("error", () => {});
    let stderr = "";
    child.stderr.on("data", (chunk) => { stderr += chunk; });
    child.on("close", (code) => resolve({ code, stderr }));
  });
}

// Two gates that start together on one lock both installed. In the window between a run's "not installed" check and
// its rm -rf of the broken cache, the other run's fresh copy could be deleted under its link (review of 4f47cdc9).
test("two --link runs at once for the same package-lock.json install once and both link that copy", async (t) => {
  const a = lane(t, [], {}, { functions: true });
  const b = lane(t, [], {}, { functions: true });
  for (const l of [a, b]) {
    const npm = path.join(l.dir, "bin/npm");
    fs.writeFileSync(npm, fs.readFileSync(npm, "utf8").replace("#!/bin/sh\n", "#!/bin/sh\nsleep 2\n"));
  }
  const volume = path.join(a.dir, "volume");
  const runs = await Promise.all([link(a, volume), link(b, volume)]);
  for (const r of runs) assert.equal(r.code, 0, r.stderr);
  assert.equal(npmCalls(a) + npmCalls(b), 1, "both runs installed");
  const target = fs.readlinkSync(path.join(a.repo, "functions/node_modules"));
  assert.equal(fs.readlinkSync(path.join(b.repo, "functions/node_modules")), target);
  assert.ok(fs.existsSync(path.join(target, "firebase-admin/package.json")), "the linked copy is not installed");
});

// The key hashed package.json and package-lock.json joined, so bytes moved from one file to the other kept the key.
test("the install key tells apart two trees whose package.json and package-lock.json differ but join to the same bytes", async (t) => {
  const a = lane(t, [], {}, { functions: true });
  const b = lane(t, [], {}, { functions: true });
  fs.writeFileSync(path.join(b.repo, "functions/package.json"), '{ "name": "functions" }\n{');
  fs.writeFileSync(path.join(b.repo, "functions/package-lock.json"), ' "lockfileVersion": 3 }\n');
  const volume = path.join(a.dir, "volume");
  for (const l of [a, b]) { const r = await link(l, volume); assert.equal(r.code, 0, r.stderr); }
  assert.notEqual(fs.readlinkSync(path.join(a.repo, "functions/node_modules")), fs.readlinkSync(path.join(b.repo, "functions/node_modules")));
  assert.equal(npmCalls(a) + npmCalls(b), 2);
});

// A holder killed with SIGKILL leaves its lock. Two waiters both saw the dead pid and both removed the lock, so one
// removed the other's fresh lock and both installed (review of 2e8c8d06, 4 of 15 loops).
// Any lock, reap or grave entry next to the cache.
const lockFiles = (lock) => fs.readdirSync(path.dirname(lock)).filter((f) => f.includes(".lock"));
async function deadLockLanes(t) {
  const lanes = [lane(t, [], {}, { functions: true }), lane(t, [], {}, { functions: true }), lane(t, [], {}, { functions: true })];
  for (const l of lanes) {
    const npm = path.join(l.dir, "bin/npm");
    fs.writeFileSync(npm, fs.readFileSync(npm, "utf8").replace("#!/bin/sh\n", "#!/bin/sh\nsleep 1\n"));
  }
  const volume = path.join(lanes[0].dir, "volume");
  const first = await link(lanes[0], volume);
  assert.equal(first.code, 0, first.stderr);
  const cache = path.dirname(fs.readlinkSync(path.join(lanes[0].repo, "functions/node_modules")));
  for (const l of lanes) fs.rmSync(path.join(l.dir, "npm-calls"), { force: true });
  return { lanes, volume, cache, lock: cache + ".lock" };
}

test("waiters that find a dead holder's lock install once between them", async (t) => {
  const { lanes, volume, cache, lock } = await deadLockLanes(t);
  const dead = spawnSync("true").pid;
  for (let loop = 0; loop < 10; loop += 1) {
    fs.rmSync(cache, { recursive: true, force: true });
    fs.mkdirSync(lock);
    fs.writeFileSync(path.join(lock, "owner"), `${dead} Thu Jan  1 00:00:00 1970\n`);
    const runs = await Promise.all(lanes.map((l) => link(l, volume)));
    for (const r of runs) assert.equal(r.code, 0, r.stderr);
    assert.equal(lanes.reduce((sum, l) => sum + npmCalls(l), 0), loop + 1, `loop ${loop}: more than one run installed`);
    assert.deepEqual(lockFiles(lock), [], "a lock was left behind");
    for (const l of lanes) assert.ok(fs.existsSync(path.join(l.repo, "functions/node_modules/firebase-admin/package.json")), "a link dangles");
  }
});

// A lock whose pid a new process took looks alive to kill -0, and the waiter waited for that process forever.
test("a lock whose pid now names another process is taken over, not waited for", { timeout: 600000 }, async (t) => {
  const { lanes, volume, cache, lock } = await deadLockLanes(t);
  const other = spawn("sleep", ["600"], { stdio: "ignore" });
  t.after(() => other.kill("SIGKILL"));
  fs.rmSync(cache, { recursive: true, force: true });
  fs.mkdirSync(lock);
  fs.writeFileSync(path.join(lock, "owner"), `${other.pid} Thu Jan  1 00:00:00 1970\n`);
  const r = await link(lanes[1], volume, t.signal);
  assert.equal(r.code, 0, r.stderr);
  assert.equal(npmCalls(lanes[1]), 1);
  assert.deepEqual(lockFiles(lock), [], "the lock was left behind");
});

// The Bash guard refuses a fetch that names refs/gates (a hand-made stamp lands an ungated tree), so this is the one way
// to get the stamps another Mac pushed with --push.
test("--fetch-stamps fetches the stamps on origin and runs no row", (t) => {
  const l = lane(t, ["touch ran"]);
  const origin = path.join(l.dir, "origin.git");
  git(l.dir, "init", "-q", "--bare", origin);
  git(l.repo, "remote", "add", "origin", origin);
  const ref = "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}");
  git(l.repo, "push", "-q", "origin", "HEAD:" + ref);
  assert.equal(stamp(l.repo), "");
  const old = spawnSync("scripts/verify/run-merge-gate.sh", ["--fetch-stamps"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(old.status, 2, old.stdout + old.stderr);
  assert.match(old.stderr, /run scripts\/verify\/fetch-gate-stamps\.sh\.$/m);
  const inGate = spawnSync("bash", ["scripts/verify/fetch-gate-stamps.sh"], { cwd: l.repo, env: { ...l.env, MERGE_GATE: "true" }, encoding: "utf8" });
  assert.equal(inGate.status, 2, inGate.stdout + inGate.stderr);
  assert.match(inGate.stderr, /^fetch-gate-stamps: a merge gate row fetches no gate record/m);
  assert.equal(stamp(l.repo), "", "a merge gate row fetched the stamps");
  const r = spawnSync("bash", ["scripts/verify/fetch-gate-stamps.sh"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(stamp(l.repo), ref);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
});
test("a dirty tree is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"]);
  fs.writeFileSync(path.join(l.repo, "change.js"), "2\n");
  const r = gate(l);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /uncommitted changes/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
});
test("a row that commits leaves no tier stamp, with the row cache off too", (t) => {
  const l = lane(t, ["echo more >> change.js && git commit -qam more"]);
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, /HEAD or a tracked file changed while the gate ran/);
  assert.equal(stamp(l.repo), "");
});

test("gate-runner.js run directly on a dirty tree refuses and runs nothing", (t) => {
  const l = lane(t, ["touch ran"]);
  fs.writeFileSync(path.join(l.repo, "change.js"), "2\n");
  const r = spawnSync("node", ["scripts/verify/gate-runner.js", "--base", "dev/build"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});

// Node passes no inherited fd to a child.
test("gate-runner.js --push is refused, with the script that pushes the stamp", (t) => {
  const l = lane(t, ["touch ran"]);
  const r = spawnSync("node", ["scripts/verify/gate-runner.js", "--base", "dev/build", "--push"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /gate-runner: --push .* Fix: run scripts\/verify\/run-merge-gate\.sh --push/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
});

test("a gate on a lock path of its own runs no row beside the gate that holds the lock of this Mac", async (t) => {
  const l = lane(t, ["touch ../ran"]);
  const noPath = { ...l.env };
  delete noPath.PARENTODO_DEV_LOCK_PATH;
  const holder = spawn("bash", ["-c", '. scripts/build/lib/flock-unit.sh; lock_take gate "the gate of this Mac" && echo held && exec sleep 600'], { cwd: l.repo, env: noPath, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  await once(holder.stdout, "data");
  const r = gate(l);
  assert.equal(r.status, 3, r.stdout + r.stderr);
  assert.match(r.stderr, /^GATE-HOLD: a merge gate session the gate of this Mac holds the M4 /m);
  assert.equal(fs.existsSync(path.join(l.dir, "ran")), false, "the gate ran a row beside the gate of this Mac");
  assert.equal(stamp(l.repo), "");
});

// A gate whose one row says "up" through a FIFO and then waits for a word on another, started in a process group of its own.
function heldGate(t, l, extra = {}) {
  const gate = spawn("scripts/verify/run-merge-gate.sh", [], { cwd: l.repo, env: { ...l.env, ...extra }, stdio: ["ignore", "ignore", "pipe"], detached: true });
  t.after(() => { try { process.kill(-gate.pid, "SIGKILL"); } catch {} });
  return gate;
}
const WAITING_ROW = "echo up > ../up; read -r _ < ../go";
const takeLock = (l, wait) => spawnSync("bash", ["-c", '. scripts/build/lib/flock-unit.sh; lock_take push "the next push"'], { cwd: l.repo, env: { ...l.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: wait }, encoding: "utf8" });

// One gate at a time on a Mac, by a lock and not by a habit.
test("a second gate waits for the first one, names it, and runs once the first has ended", async (t) => {
  const first = lane(t, [WAITING_ROW]);
  const second = lane(t, ["touch ../ran"]);
  const up = fifo(first.dir, "up");
  const go = fifo(first.dir, "go");
  const a = heldGate(t, first);
  await told(a, up);
  const b = heldGate(t, second, { PARENTODO_DEV_LOCK_PATH: first.env.PARENTODO_DEV_LOCK_PATH, PARENTODO_DEV_LOCK_POLL_SECONDS: "1" });
  const said = await firstText(b, b.stderr);
  assert.match(said, new RegExp("^dev-build-lock: 'run-merge-gate.sh --base dev/build' waits for \\S+, held by pid " + a.pid + " \\(kind gate, label run-merge-gate.sh --base dev/build, cwd " + fs.realpathSync(first.repo) + "\\); waited "));
  assert.equal(fs.existsSync(path.join(second.dir, "ran")), false, "the second gate ran a row beside the first");
  const ended = [a, b].map((gate) => once(gate, "exit"));
  fs.writeFileSync(go, "\n");
  assert.deepEqual((await Promise.all(ended)).map(([code]) => code), [0, 0]);
  assert.equal(fs.existsSync(path.join(second.dir, "ran")), true);
});

test("a gate killed with SIGKILL frees the lock", async (t) => {
  const l = lane(t, [WAITING_ROW]);
  const up = fifo(l.dir, "up");
  fifo(l.dir, "go");
  const gate = heldGate(t, l);
  await told(gate, up);
  assert.equal(takeLock(l, "0").status, 2, "a running gate does not hold the lock");
  process.kill(-gate.pid, "SIGKILL");
  const next = takeLock(l, "600");
  assert.equal(next.status, 0, next.stderr);
});

// The stamp push runs under the gate's own lock: push-std.sh takes no second one, and pre-push sees the lock held.
test("--push sends the stamp through pre-push while the gate still holds the lock, without a deadlock", (t) => {
  const l = lane(t, ["echo one"]);
  const origin = path.join(l.dir, "origin.git");
  git(l.dir, "init", "-q", "--bare", origin);
  git(l.repo, "remote", "add", "origin", origin);
  const { hooks } = hookTree(t);
  // A runner that copies the holder record of the lock, as it is while pre-push runs.
  const runner = path.join(hooks, "../../verify/run-checks.sh");
  fs.rmSync(runner);
  fs.writeFileSync(runner, '#!/usr/bin/env bash\ncat "$PARENTODO_DEV_LOCK_PATH" > "$(dirname "$PARENTODO_DEV_LOCK_PATH")/holder-at-push"\n', { mode: 0o755 });
  git(l.repo, "config", "core.hooksPath", hooks);
  const r = spawnSync("scripts/verify/run-merge-gate.sh", ["--push"], { cwd: l.repo, env: { ...l.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "600" }, encoding: "utf8" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const ref = "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}");
  assert.equal(git(l.repo, "ls-remote", "origin", ref).split(/\s/)[0], git(l.repo, "rev-parse", ref));
  assert.equal(git(l.repo, "rev-parse", ref + "^{commit}"), git(l.repo, "rev-parse", "HEAD"), "the stamp does not tag the gated commit");
  assert.match(fs.readFileSync(path.join(l.dir, "holder-at-push"), "utf8"), /^kind=gate\nlabel=run-merge-gate\.sh --base dev\/build$/m);
  assert.match(r.stdout, /^run-merge-gate: on the merging Mac run: scripts\/verify\/fetch-gate-stamps\.sh$/m);
  assert.equal(takeLock(l, "0").status, 0, "the lock is still held after the gate ended");
});

test("a gate session keeps the lock from a failed run to its rerun, and the rerun sends its stamp inside it", async (t) => {
  const l = lane(t, ["test -f ../fixed"]);
  const origin = path.join(l.dir, "origin.git");
  git(l.dir, "init", "-q", "--bare", origin);
  git(l.repo, "remote", "add", "origin", origin);
  git(l.repo, "config", "core.hooksPath", hookTree(t).hooks);
  const build = path.join(__dirname, "../build");
  const holder = spawn("bash", [path.join(build, "gate-hold.sh"), "start", "train-c"], { cwd: l.repo, env: l.env, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  await firstText(holder, holder.stdout);
  const run = (...args) => spawnSync("scripts/verify/run-merge-gate.sh", [...args], { cwd: l.repo, env: { ...l.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" }, encoding: "utf8" });
  // Another lane, in its own worktree, that reuses the label: its gate is no run of this session.
  const other = path.join(l.dir, "other");
  git(l.repo, "worktree", "add", "-q", "-b", "other", other);
  const foreign = spawnSync("scripts/verify/run-merge-gate.sh", ["--session", "train-c", "--push"], { cwd: other, env: { ...l.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" }, encoding: "utf8" });
  assert.equal(foreign.status, 2, foreign.stdout + foreign.stderr);
  assert.match(foreign.stderr, new RegExp("^dev-build-lock: the gate session 'train-c' belongs to the worktree \\S+/repo, and this command runs in \\S+/other\\. "));
  assert.doesNotMatch(foreign.stdout, /\[gate\]/, "a row ran");
  const first = run("--session", "train-c", "--push");
  assert.equal(first.status, 1, first.stdout + first.stderr);
  assert.match(first.stderr, /row failed: test -f \.\.\/fixed/);
  const running = spawnSync("bash", [scratchLockScripts(t).gateRunning], { env: l.env, encoding: "utf8" });
  assert.equal(running.status, 0, running.stderr);
  assert.equal(running.stdout, holder.pid + "\n", "between the runs gate-running.sh does not name the session holder");
  assert.equal(takeLock(l, "0").status, 2, "the lock is free between the failed run and the rerun");
  const outsider = run();
  assert.equal(outsider.status, 2, outsider.stdout + outsider.stderr);
  assert.match(outsider.stderr, new RegExp("gave up after 0s: \\S+ is still held by pid " + holder.pid + " \\(kind gate-session, label train-c, "));
  fs.writeFileSync(path.join(l.dir, "fixed"), "");
  const second = run("--session", "train-c", "--push");
  assert.equal(second.status, 0, second.stdout + second.stderr);
  const ref = "refs/gates/full/" + git(l.repo, "rev-parse", "HEAD^{tree}");
  assert.equal(git(l.repo, "ls-remote", "origin", ref).split(/\s/)[0], git(l.repo, "rev-parse", ref));
  assert.equal(git(l.repo, "rev-parse", ref + "^{commit}"), git(l.repo, "rev-parse", "HEAD"), "the stamp does not tag the gated commit");
  assert.equal(takeLock(l, "0").status, 2, "the rerun released the session's lock at its end");
  const done = spawnSync("bash", [path.join(build, "gate-hold.sh"), "done", "train-c"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(done.status, 0, done.stdout + done.stderr);
  assert.equal(takeLock(l, "0").status, 0, "done left the lock held");
});

test("a variable of the lock scripts' own in the environment makes no gate in another worktree a run of the session", async (t) => {
  const l = lane(t, ["touch ../ran"]);
  const holder = spawn("bash", [path.join(__dirname, "../build/gate-hold.sh"), "start", "train-c"], { cwd: l.repo, env: l.env, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  await firstText(holder, holder.stdout);
  const other = path.join(l.dir, "other");
  git(l.repo, "worktree", "add", "-q", "-b", "other", other);
  const runEnv = { ...l.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" };
  const control = await outputOf(other, "bash", ["scripts/verify/run-merge-gate.sh"], runEnv);
  assert.equal(control.status, 2, control.stdout + control.stderr);
  assert.match(control.stderr, new RegExp("gave up after 0s: \\S+ is still held by pid " + holder.pid + " \\(kind gate-session, label train-c, "));
  const names = lockScriptNames(["build/lib/flock-unit.sh", "build/lib/gate-hold-check.sh", "verify/run-merge-gate.sh"]).own;
  const tried = Object.entries(hostileValues(names, { label: "train-c", unheldLock: path.join(l.dir, "free.lock"), commit: git(l.repo, "rev-parse", "HEAD") }));
  for (let at = 0; at < tried.length; at += 4) {
    await Promise.all(tried.slice(at, at + 4).map(async ([name, value]) => {
      const r = await outputOf(other, "bash", ["scripts/verify/run-merge-gate.sh"], { ...runEnv, [name]: value });
      assert.deepEqual([r.status, r.stderr], [control.status, control.stderr], "with " + name + "=" + value + " in the environment: " + r.stdout);
    }));
  }
  assert.equal(fs.existsSync(path.join(l.dir, "ran")), false, "a gate in another worktree ran a row inside the session");
  assert.equal(stamp(l.repo), "");
});

// run-merge-gate.sh closes the lock fd for the dependency step (195>&-): what npm leaves behind must not keep the lock.
test("a process the dependency install leaves behind does not hold the lock after the gate", (t) => {
  const l = lane(t, ["echo one"], {}, { functions: true });
  const npm = path.join(l.dir, "bin/npm");
  const pidFile = path.join(l.dir, "left.pid");
  fs.writeFileSync(npm, fs.readFileSync(npm, "utf8").replace("#!/bin/sh\n", "#!/bin/sh\nsleep 600 </dev/null >/dev/null 2>&1 &\necho $! > '" + pidFile + "'\n"));
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  const leftPid = Number(fs.readFileSync(pidFile, "utf8"));
  t.after(() => process.kill(leftPid, "SIGKILL"));
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.doesNotThrow(() => process.kill(leftPid, 0), "the process npm left behind is gone, so it proves nothing");
  assert.equal(takeLock(l, "0").status, 0, "a process npm left behind holds the lock after the gate");
});

test("PARENTODO_GATE_JOBS=1 runs the rows one after another", (t) => {
  const l = lane(t, [1, 2].map(() => "echo start >> ../seq; sleep 0.2; echo end >> ../seq"));
  const r = gate(l, { PARENTODO_GATE_JOBS: "1", PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.readFileSync(path.join(l.dir, "seq"), "utf8"), "start\nend\nstart\nend\n");
});

test("Ctrl-C stops every row's process group and writes no stamp", async (t) => {
  const l = lane(t, ["sleep 300 & echo $! > ../child.pid; wait"]);
  const child = spawn("scripts/verify/run-merge-gate.sh", [], { cwd: l.repo, env: l.env, stdio: "ignore" });
  const pidFile = path.join(l.dir, "child.pid");
  for (let i = 0; i < 6000 && !(fs.existsSync(pidFile) && fs.readFileSync(pidFile, "utf8").trim()); i++) await new Promise((r) => setTimeout(r, 50));
  const sleeper = Number(fs.readFileSync(pidFile, "utf8"));
  child.kill("SIGINT");
  const code = await new Promise((r) => child.on("exit", (c) => r(c)));
  assert.equal(code, 130);
  assert.throws(() => process.kill(sleeper, 0), { code: "ESRCH" });
  assert.equal(stamp(l.repo), "");
});

test("a plan whose order names a missing row is refused before any row runs", (t) => {
  const l = lane(t, ["touch ran"], { "touch ran": "no-such-row" });
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /'no-such-row', which is not a row of this gate/);
  assert.equal(fs.existsSync(path.join(l.repo, "ran")), false);
  assert.equal(stamp(l.repo), "");
});

test("a row the plan orders after another starts only once that row has passed", (t) => {
  const rows = ["sleep 0.3; touch ../build.done", "[ -f ../build.done ] || exit 9", "echo beside"];
  const l = lane(t, rows, { [rows[1]]: rows[0] });
  const r = gate(l, { PARENTODO_GATE_NO_CACHE: "1" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^\[gate\] 2 waits for row 1$/m);
  assert.ok(r.stdout.indexOf("[gate] start   3/3") < r.stdout.indexOf("[gate] passed  1/3"), "row 3 waited too:\n" + r.stdout);
});

// The next two tests write no stamp by hand: the gate records it, and MERGE-GATE then looks it up by the same name.
const shortPlan = (rows) => "console.log(" + JSON.stringify(["TIER=T1", "TOKENS=tests", "REASON=Only tests changed (change.js).", "GATE=t1", "ACCEPTS=t1,t2,full", "RECEIPT=self", ...rows.map((row) => "STEP=" + row), "HIT=change.js script-test"].join("\n")) + ");\n";
const mergeGate = (l) => spawnSync("node", ["scripts/verify/merge-gate.js", "--all"], { cwd: l.repo, env: l.env, encoding: "utf8" });

test("a short gate records its stamp under the tree and the base, and the landing merge then passes MERGE-GATE", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortPlan(["echo short-row"]) });
  const base = git(l.repo, "rev-parse", "dev/build");
  const r = gate(l);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /^run-merge-gate: tier=T1 gate=t1 base=[0-9a-f]{12}: Only tests changed/m);
  assert.match(r.stdout, /\[gate\] 1 +passed .* echo short-row/);
  assert.doesNotMatch(r.stdout, /full-row/);
  const ref = "refs/gates/t1/" + git(l.repo, "rev-parse", "HEAD^{tree}") + "/" + base;
  assert.equal(stamp(l.repo), ref);
  git(l.repo, "update-ref", "refs/remotes/origin/dev/build", base);
  git(l.repo, "checkout", "-q", "dev/build");
  git(l.repo, "merge", "-q", "--no-ff", "-m", "Merge lane", "lane");
  const landed = mergeGate(l);
  assert.equal(landed.status, 0, landed.stderr);
  git(l.repo, "update-ref", "-d", ref);
  const bare = mergeGate(l);
  assert.equal(bare.status, 1, "without the stamp the same merge is refused");
  assert.match(bare.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T1 and needs the t1 gate: /);
});

// Owner decision D2. Row A of the t0 gate runs every check, MERGE-GATE among them (the stub below is that check), on
// a dev/build that has the commit and not yet its stamp.
test("a direct docs commit on dev/build gets its t0 stamp from the gate, although the gate's own row runs MERGE-GATE", (t) => {
  const l = lane(t, [], {}, { extra: { "scripts/verify/run-checks.sh": "#!/bin/bash\nexec node scripts/verify/merge-gate.js --all\n" } });
  const base = git(l.repo, "rev-parse", "dev/build");
  git(l.repo, "update-ref", "refs/remotes/origin/dev/build", base);
  git(l.repo, "checkout", "-q", "dev/build");
  fs.mkdirSync(path.join(l.repo, "docs"));
  fs.writeFileSync(path.join(l.repo, "docs/note.md"), "a note\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "docs: a direct note");
  const before = mergeGate(l);
  assert.equal(before.status, 1);
  assert.match(before.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T0 and needs the t0 gate: Only docs changed \(docs\/note\.md\)/);
  const r = spawnSync("bash", ["scripts/verify/run-merge-gate.sh", "--base", "HEAD~1"], { cwd: l.repo, env: l.env, encoding: "utf8" });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /\[gate\] 1 +passed .* PARENTODO_GATE_ROW=1 scripts\/verify\/run-checks\.sh --all/);
  assert.equal(stamp(l.repo), "refs/gates/t0/" + git(l.repo, "rev-parse", "HEAD^{tree}") + "/" + base);
  const after = mergeGate(l);
  assert.equal(after.status, 0, after.stderr);
});

test("the gate refuses a base that is not part of HEAD: base..HEAD would not be what lands", (t) => {
  const l = lane(t, ["echo one"]);
  git(l.repo, "checkout", "-q", "dev/build");
  fs.writeFileSync(path.join(l.repo, "moved.js"), "1\n");
  git(l.repo, "add", ".");
  git(l.repo, "commit", "-qm", "dev/build moved");
  git(l.repo, "checkout", "-q", "lane");
  const r = gate(l);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /^MERGE-GATE: dev\/build is not part of HEAD, .* Fix: git merge dev\/build, then rerun\.$/m);
  assert.equal(stamp(l.repo), "");
});
