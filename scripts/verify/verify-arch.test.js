"use strict";
// verify-arch.sh keeps a swift test pass per digest of its inputs under the DerivedData root and runs SwiftLint and the
// architecture checker as git-hook checks 10 and 11 through run-checks.sh. Check 11 keeps the checker binary per key
// of what it is built from and the toolchain. Lead measurement 2026-11-24 (M4): 6 s warm, 185-576 s after another
// worktree had used the shared scratch path, 348 s in a cold worktree. These cases run the real verify-arch.sh,
// run-checks.sh and checks 10 and 11 in a git repo with a fake swift, swiftlint and checker that log each call. The
// repo always holds an untracked file, so run-checks.sh records and reads no pass and the binary cache is what is
// under test (check-stamps.test.js covers the passes).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawnSync } = require("node:child_process");

const REPO = path.resolve(__dirname, "../..");

const FAKE_SWIFT = [
  "#!/bin/bash",
  'echo "swift $1" >> "$FAKE_LOG"',
  'case "$1" in',
  '  --version) echo "Swift version ${FAKE_SWIFT_VERSION:-6.2}" ;;',
  '  test) exit "${FAKE_TEST_RC:-0}" ;;',
  "  build)",
  '    while [ $# -gt 0 ]; do [ "$1" = --scratch-path ] && scratch="$2"; shift; done',
  '    echo "$scratch" >> "$FAKE_SCRATCH"',
  '    [ "${FAKE_BUILD_RC:-0}" = 0 ] || exit "$FAKE_BUILD_RC"',
  '    mkdir -p "$scratch/release"',
  '    cp "$FAKE_CHECKER" "$scratch/release/architecture-check" ;;',
  "esac",
  "",
].join("\n");

// macOS checks each newly written executable the first time it runs (up to 4 s a file on the loaded Intel imac; see
// build-slot.test.js), so the stubs are written once per file run and every fixture links to them.
const BIN = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-bin-"));
process.on("exit", () => fs.rmSync(BIN, { recursive: true, force: true }));
const STUBS = {
  swift: FAKE_SWIFT,
  swiftlint: "#!/bin/bash\nexit 0\n",
  xcrun: "#!/bin/bash\necho /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk\n",
  "xcode-select": "#!/bin/bash\necho /Applications/Xcode.app/Contents/Developer\n",
  "check-ds-catalog.sh": "#!/bin/bash\nexit 0\n",
  "architecture-check": '#!/bin/bash\necho "checker $*" >> "$FAKE_LOG"\nexit "${FAKE_CHECK_RC:-0}"\n',
};
for (const [name, body] of Object.entries(STUBS)) fs.writeFileSync(path.join(BIN, name), body, { mode: 0o755 });

const GIT_ENV = { GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
const REAL = ["scripts/verify/verify-arch.sh", "scripts/verify/run-checks.sh", "scripts/verify/check-stamps.js", "scripts/verify/checks.d/10-swiftlint.sh", "scripts/verify/checks.d/11-architecture.sh", "scripts/build/build-paths.sh", "scripts/build/lib/input-digest.sh"];

function makeWorktree(t, volume) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-")));
  const logs = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-log-"));
  t.after(() => {
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(logs, { recursive: true, force: true });
  });
  const put = (file, body, mode = 0o644) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), body, { mode });
  };
  for (const file of REAL) put(file, fs.readFileSync(path.join(REPO, file), "utf8"), 0o755);
  // Checks 14 and 15 read a tree this fixture does not model; check-ios-source-scans.test.js runs them.
  put("scripts/verify/checks.d/14-symlinks.sh", "#!/bin/bash\n# run-checks: tree\nexit 0\n", 0o755);
  put("scripts/verify/checks.d/15-ios-source-scans.sh", "#!/bin/bash\n# run-checks: tree\nexit 0\n", 0o755);
  fs.symlinkSync(path.join(BIN, "check-ds-catalog.sh"), path.join(root, "scripts/verify/check-ds-catalog.sh"));
  put("scripts/verify/check-arch-ratchet-raise.js", "process.exit(0);\n");
  put("scripts/verify/arch-ratchet-baseline.json", '{"rules": {}}\n');
  const rules = "parentodo-ios/ArchitectureRules";
  put(rules + "/Package.swift", "// swift-tools-version: 5.9\n");
  put(rules + "/Package.resolved", "{}\n");
  put(rules + "/Sources/architecture-check/main.swift", "print(1)\n");
  put(rules + "/Tests/ArchitectureRulesTests/RuleTests.swift", "import XCTest\n");
  put("parentodo-ios/.swiftlint.yml", "included: [Parentodo/Sources]\n");
  put("parentodo-ios/Parentodo/Sources/App.swift", "struct App {}\n");
  const git = (...args) => {
    const r = spawnSync("git", args, { cwd: root, encoding: "utf8", env: sealedEnv(GIT_ENV) });
    assert.equal(r.status, 0, "git " + args.join(" ") + ": " + r.stderr);
  };
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  put("untracked.txt", "keeps the checkout dirty\n");
  const log = path.join(logs, "calls.log");
  const scratchLog = path.join(logs, "scratch.log");
  const run = (env = {}) => {
    fs.rmSync(log, { force: true });
    const result = spawnSync("bash", [path.join(root, "scripts/verify/verify-arch.sh")], {
      encoding: "utf8",
      env: sealedEnv({ ...GIT_ENV, PATH: BIN + ":" + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: volume, FAKE_LOG: log,
        FAKE_SCRATCH: scratchLog, FAKE_CHECKER: path.join(BIN, "architecture-check"), ...env }),
    });
    const calls = fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n") : [];
    return { ...result, calls: calls.filter((line) => line !== "swift --version") };
  };
  const scratches = () => (fs.existsSync(scratchLog) ? fs.readFileSync(scratchLog, "utf8").trim().split("\n") : []);
  return { root, rules: path.join(root, rules), run, put, scratches };
}

function volume(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-volume-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const CHECKER = "checker parentodo-ios/Parentodo/Sources";
const COLD = ["swift test", "swift build", CHECKER];
const binaries = (vol) => {
  const cache = path.join(vol, "DerivedData", "architecture-check");
  return fs.existsSync(cache) ? fs.readdirSync(cache).filter((n) => /^[0-9a-f]{16}$/.test(n) && fs.existsSync(path.join(cache, n, "architecture-check"))) : [];
};

test("a second run reuses the swift test pass and the checker build, and still runs the checker", (t) => {
  const vol = volume(t);
  const tree = makeWorktree(t, vol);
  const first = tree.run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.deepEqual(first.calls, COLD);
  assert.equal(binaries(vol).length, 1, "the checker is kept under the volume of this test");
  const second = tree.run();
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.deepEqual(second.calls, [CHECKER]);
  assert.match(second.stdout, /^architecture tests: cache hit [0-9a-f]{12} /m);
});

test("MERGE_GATE=true runs swift test over a recorded pass and still records its own", (t) => {
  const tree = makeWorktree(t, volume(t));
  const gate = tree.run({ MERGE_GATE: "true" });
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  assert.deepEqual(gate.calls, COLD);
  assert.deepEqual(tree.run().calls, [CHECKER], "a run outside the gate uses the pass the gate recorded");
  const again = tree.run({ MERGE_GATE: "true" });
  assert.equal(again.status, 0, again.stdout + again.stderr);
  assert.deepEqual(again.calls, COLD);
  assert.doesNotMatch(again.stdout, /^architecture tests: cache hit/m);
});

// Pre-review attack of gate-no-stamp F1: a planted binary under the checker cache passed check 11 inside the merge gate.
// A cached binary is a file its own user can write, like a pass, so the gate builds its own and runs that one.
test("MERGE_GATE=true builds the checker over a cached binary, runs its own build, and leaves it in the cache", (t) => {
  const vol = volume(t);
  const tree = makeWorktree(t, vol);
  assert.deepEqual(tree.run().calls, COLD);
  const [key] = binaries(vol);
  const cached = path.join(vol, "DerivedData", "architecture-check", key, "architecture-check");
  fs.writeFileSync(cached, '#!/bin/bash\necho "planted $*" >> "$FAKE_LOG"\nexit 0\n', { mode: 0o755 });
  const gate = tree.run({ MERGE_GATE: "true" });
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  assert.deepEqual(gate.calls, COLD, "the merge gate ran the cached checker");
  assert.deepEqual(binaries(vol), [key]);
  assert.deepEqual(tree.run().calls, [CHECKER], "a lane run does not use the checker the merge gate built");
});

test("another worktree with the same rules hits both caches", (t) => {
  const shared = volume(t);
  assert.deepEqual(makeWorktree(t, shared).run().calls, COLD);
  const other = makeWorktree(t, shared).run();
  assert.equal(other.status, 0, other.stdout + other.stderr);
  assert.deepEqual(other.calls, [CHECKER]);
});

test("a changed or untracked rule source, or another toolchain, runs swift test and the build again", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  fs.appendFileSync(path.join(tree.rules, "Sources/architecture-check/main.swift"), "print(2)\n");
  assert.deepEqual(tree.run().calls, COLD);
  fs.writeFileSync(path.join(tree.rules, "Sources/architecture-check/NewRule.swift"), "struct NewRule {}\n");
  assert.deepEqual(tree.run().calls, COLD);
  assert.deepEqual(tree.run({ FAKE_SWIFT_VERSION: "6.3" }).calls, COLD);
  assert.deepEqual(tree.run().calls, [CHECKER]);
});

test("a changed rule test or ratchet baseline runs swift test again and keeps the checker build", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  fs.appendFileSync(path.join(tree.rules, "Tests/ArchitectureRulesTests/RuleTests.swift"), "// more\n");
  assert.deepEqual(tree.run().calls, ["swift test", CHECKER]);
  tree.put("scripts/verify/arch-ratchet-baseline.json", '{"rules": {"X": {}}}\n');
  assert.deepEqual(tree.run().calls, ["swift test", CHECKER]);
});

test("a failed swift test records no pass, so the next run tests again", (t) => {
  const tree = makeWorktree(t, volume(t));
  const failed = tree.run({ FAKE_TEST_RC: "1" });
  assert.equal(failed.status, 1);
  assert.deepEqual(tree.run().calls, ["swift test", CHECKER]);
});

test("a failed checker build caches nothing and fails the run", (t) => {
  const vol = volume(t);
  const tree = makeWorktree(t, vol);
  const failed = tree.run({ FAKE_BUILD_RC: "1" });
  assert.equal(failed.status, 1);
  assert.match(failed.stdout + failed.stderr, /the architecture checker does not build/);
  assert.deepEqual(binaries(vol), []);
  assert.deepEqual(tree.run().calls, ["swift build", CHECKER]);
});

test("a cached checker that finds a violation still fails the run", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  const result = tree.run({ FAKE_CHECK_RC: "1" });
  assert.equal(result.status, 1);
  assert.deepEqual(result.calls, [CHECKER]);
});

// Every rules version used to build in one shared scratch path: a lane waited 21 minutes on another lane's build lock,
// and a lane could copy the binary another lane had just built.
test("each checker build gets a scratch path of its own, named by its key, and removes it after", (t) => {
  const vol = volume(t);
  const tree = makeWorktree(t, vol);
  tree.run({ FAKE_BUILD_RC: "1" });
  tree.run();
  fs.appendFileSync(path.join(tree.rules, "Sources/architecture-check/main.swift"), "print(2)\n");
  tree.run();
  const used = tree.scratches();
  assert.equal(used.length, 3);
  assert.equal(new Set(used).size, 3, "no two builds share a scratch path");
  const [key] = binaries(vol).filter((k) => used[1].includes("/" + k + "."));
  assert.ok(key, "the scratch path names the key of the binary it built: " + used[1]);
  for (const dir of used) {
    assert.match(dir, new RegExp("^" + vol.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "/DerivedData/architecture-check/scratch/[0-9a-f]{16}\\.\\d+$"));
    assert.ok(!fs.existsSync(dir), dir + " was removed");
  }
});

test("a build removes the checker keys unused for 30 days and the scratch paths a killed build left, and keeps the rest", (t) => {
  const vol = volume(t);
  const cache = path.join(vol, "DerivedData", "architecture-check");
  const old = (Date.now() - 31 * 86400 * 1000) / 1000;
  const dir = (rel, at) => {
    fs.mkdirSync(path.join(cache, rel), { recursive: true });
    if (at) fs.utimesSync(path.join(cache, rel), at, at);
    return path.join(cache, rel);
  };
  const stale = dir("0123456789abcdef", old);
  const recent = dir("fedcba9876543210");
  const killed = dir("scratch/0123456789abcdef.1", (Date.now() - 2 * 86400 * 1000) / 1000);
  const building = dir("scratch/fedcba9876543210.2");
  const other = dir("tests", old);
  const tree = makeWorktree(t, vol);
  assert.deepEqual(tree.run().calls, COLD);
  assert.ok(!fs.existsSync(stale) && !fs.existsSync(killed), "old key and killed scratch removed");
  assert.ok(fs.existsSync(recent) && fs.existsSync(building) && fs.existsSync(other), "recent key, a running build's scratch and other folders kept");
});

test("each use of a checker key marks it used, so the 30-day prune keeps it", (t) => {
  const vol = volume(t);
  const tree = makeWorktree(t, vol);
  tree.run();
  const [key] = binaries(vol);
  const dir = path.join(vol, "DerivedData", "architecture-check", key);
  const old = (Date.now() - 31 * 86400 * 1000) / 1000;
  fs.utimesSync(dir, old, old);
  assert.deepEqual(tree.run().calls, [CHECKER]);
  fs.appendFileSync(path.join(tree.rules, "Sources/architecture-check/main.swift"), "print(2)\n");
  assert.deepEqual(tree.run().calls, COLD);
  assert.ok(binaries(vol).includes(key), "the key used a moment ago survived the prune of the next build");
});

// The swift test pass is keyed on the package, its tests and the ratchet baseline. A rule test that reads another file
// outside the package would make a recorded pass stale; testAppSourcesPassEveryRule reads Parentodo/Sources, which
// check 11 checks on every run or stands on a pass recorded for that tree.
test("the rule tests read no file outside the package but the ratchet baseline and Parentodo/Sources", () => {
  const dir = path.join(REPO, "parentodo-ios/ArchitectureRules/Tests");
  const outside = [];
  for (const file of fs.readdirSync(dir, { recursive: true }).filter((f) => f.endsWith(".swift"))) {
    const text = fs.readFileSync(path.join(dir, file), "utf8");
    for (const match of text.matchAll(/#file(?:Path)?\b[\s\S]{0,400}?appendingPathComponent\("([^"]+)"/g)) outside.push(match[1]);
  }
  const allowed = /^(Parentodo\/Sources|(\.\.\/)+scripts\/verify\/arch-ratchet-baseline\.json)$/;
  assert.ok(outside.length >= 2, "found no #filePath read; the pattern in this test no longer matches the rule tests");
  assert.deepEqual(outside.filter((p) => !allowed.test(p)), [],
    "a rule test reads a file outside the package: add it to test_inputs in scripts/verify/verify-arch.sh");
  assert.match(fs.readFileSync(path.join(REPO, "scripts/verify/verify-arch.sh"), "utf8"), /^test_inputs=\(.*arch-ratchet-baseline\.json\)$/m);
});
