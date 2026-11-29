"use strict";
// Git-hook check 11 runs the ArchitectureRules swift test (scripts/verify/arch-rule-tests.sh) with --staged, only when
// a file under parentodo-ios/ArchitectureRules is staged, and shares its pass stamp with verify-arch.sh. The cases run
// the real check and script in a scratch git repo with a fake swift and a fake cached checker that log each call; the
// real toolchain never starts. No past instance: until this change a staged rule edit was judged by the app sources
// only, and its own tests ran at the merge gate.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("../build/lib/test-env");

const REPO = path.resolve(__dirname, "../..");
const REAL = [
  "scripts/verify/checks.d/11-architecture.sh",
  "scripts/verify/arch-rule-tests.sh",
  "scripts/verify/lib/changed-paths.js",
  "scripts/build/build-paths.sh",
  "scripts/build/lib/input-digest.sh",
];
const RULES = "parentodo-ios/ArchitectureRules";
const GIT_ENV = { GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };

// The stubs are written once per file run: macOS checks each new executable the first time it runs.
const BIN = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-arch-tests-bin-"));
process.on("exit", () => fs.rmSync(BIN, { recursive: true, force: true }));
const STUBS = {
  swift: '#!/bin/bash\n[ "$1" = --version ] && { echo "Swift version 6.2"; exit 0; }\necho "swift $1" >> "$FAKE_LOG"\nexit "${FAKE_TEST_RC:-0}"\n',
  xcrun: "#!/bin/bash\necho /sdk\n",
  "xcode-select": "#!/bin/bash\necho /Applications/Xcode.app/Contents/Developer\n",
  "architecture-check": '#!/bin/bash\necho "checker $*" >> "$FAKE_LOG"\nexit "${FAKE_CHECK_RC:-0}"\n',
};
for (const [name, body] of Object.entries(STUBS)) fs.writeFileSync(path.join(BIN, name), body, { mode: 0o755 });

function makeTree(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-arch-tests-")));
  const out = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-arch-tests-out-"));
  t.after(() => {
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(out, { recursive: true, force: true });
  });
  const put = (file, body, mode = 0o644) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), body, { mode });
  };
  for (const file of REAL) put(file, fs.readFileSync(path.join(REPO, file), "utf8"), 0o755);
  put("scripts/verify/arch-ratchet-baseline.json", '{"rules": {}}\n');
  put(RULES + "/Package.swift", "// swift-tools-version: 5.9\n");
  put(RULES + "/Package.resolved", "{}\n");
  put(RULES + "/Sources/architecture-check/main.swift", "print(1)\n");
  put(RULES + "/Tests/ArchitectureRulesTests/RuleTests.swift", "import XCTest\n");
  put("parentodo-ios/Parentodo/Sources/App.swift", "struct App {}\n");
  const git = (...args) => {
    const r = spawnSync("git", args, { cwd: root, encoding: "utf8", env: sealedEnv(GIT_ENV) });
    assert.equal(r.status, 0, "git " + args.join(" ") + ": " + r.stderr);
  };
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const log = path.join(out, "calls.log");
  const note = path.join(out, "fd3.log");
  const env = (extra) => sealedEnv({ ...GIT_ENV, PATH: BIN + ":" + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: out, FAKE_LOG: log, ...extra });
  const run = (mode, extra = {}) => {
    fs.rmSync(log, { force: true });
    fs.rmSync(note, { force: true });
    const fd3 = fs.openSync(note, "w");
    const result = spawnSync("bash", [path.join(root, "scripts/verify/checks.d/11-architecture.sh"), mode], { cwd: root, encoding: "utf8", env: env(extra), stdio: ["ignore", "pipe", "pipe", fd3] });
    fs.closeSync(fd3);
    const calls = fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n") : [];
    return { ...result, calls, note: fs.readFileSync(note, "utf8") };
  };
  // The cached checker for the staged content: check 11 builds none, so the test puts the fake where it looks.
  const cacheChecker = () => {
    const key = spawnSync("bash", [path.join(root, "scripts/verify/checks.d/11-architecture.sh"), "--key"], { cwd: root, encoding: "utf8", env: env({}) }).stdout.trim();
    const dir = path.join(out, "DerivedData", "architecture-check", key);
    fs.mkdirSync(dir, { recursive: true });
    fs.copyFileSync(path.join(BIN, "architecture-check"), path.join(dir, "architecture-check"));
    fs.chmodSync(path.join(dir, "architecture-check"), 0o755);
  };
  const stage = (file, text) => {
    fs.appendFileSync(path.join(root, file), text);
    git("add", file);
    cacheChecker();
  };
  return { run, stage };
}

const CHECKER = "checker parentodo-ios/Parentodo/Sources";
const RULE_TEST = RULES + "/Tests/ArchitectureRulesTests/RuleTests.swift";
const APP = "parentodo-ios/Parentodo/Sources/App.swift";

test("--staged runs the rule tests after the checker when ArchitectureRules is staged, and not for app sources alone", (t) => {
  const tree = makeTree(t);
  tree.stage(APP, "// edit\n");
  const appOnly = tree.run("--staged");
  assert.equal(appOnly.status, 0, appOnly.stdout + appOnly.stderr);
  assert.deepEqual(appOnly.calls, [CHECKER]);

  tree.stage(RULE_TEST, "// more\n");
  const rules = tree.run("--staged");
  assert.equal(rules.status, 0, rules.stdout + rules.stderr);
  assert.deepEqual(rules.calls, [CHECKER, "swift test"]);
  assert.match(rules.note, /^ARCH: running the architecture rule tests once/, "a cold run says so on fd 3");
});

test("--staged reuses a recorded swift test pass, so the same rules are not tested twice", (t) => {
  const tree = makeTree(t);
  tree.stage(RULE_TEST, "// more\n");
  assert.deepEqual(tree.run("--staged").calls, [CHECKER, "swift test"]);
  const again = tree.run("--staged");
  assert.equal(again.status, 0, again.stdout + again.stderr);
  assert.deepEqual(again.calls, [CHECKER]);
  assert.equal(again.note, "", "a stamp hit prints no cold-run note");
  tree.stage(RULE_TEST, "// changed again\n");
  assert.deepEqual(tree.run("--staged").calls, [CHECKER, "swift test"]);
});

test("--staged fails with one ARCH line when the rule tests fail, and records no pass", (t) => {
  const tree = makeTree(t);
  tree.stage(RULE_TEST, "// more\n");
  const failed = tree.run("--staged", { FAKE_TEST_RC: "1" });
  assert.equal(failed.status, 1, failed.stdout + failed.stderr);
  assert.match(failed.stdout, /^ARCH: the architecture rule tests fail.* at parentodo-ios\/ArchitectureRules\/Tests:1\. Fix: run scripts\/verify\/arch-rule-tests\.sh/m);
  assert.deepEqual(tree.run("--staged").calls, [CHECKER, "swift test"], "the failure left no stamp");
});

test("--staged does not run the rule tests when the checker already failed", (t) => {
  const tree = makeTree(t);
  tree.stage(RULE_TEST, "// more\n");
  const failed = tree.run("--staged", { FAKE_CHECK_RC: "1" });
  assert.equal(failed.status, 1);
  assert.deepEqual(failed.calls, [CHECKER]);
  assert.match(failed.stdout, /the Swift sources break an architecture rule/);
});

test("--all, --warm and --key never run swift test, even with ArchitectureRules staged", (t) => {
  const tree = makeTree(t);
  tree.stage(RULE_TEST, "// more\n");
  assert.deepEqual(tree.run("--all").calls, [CHECKER]);
  assert.deepEqual(tree.run("--warm").calls, []);
  assert.deepEqual(tree.run("--key").calls, []);
});
