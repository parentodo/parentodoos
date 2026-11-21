const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync, execFileSync } = require("node:child_process");

const SCRIPT = path.join(__dirname, "check-project-config.sh");
const REPO_ROOT = path.resolve(__dirname, "../..");

// Lines copied from parentodo-ios/project.yml at the commits that introduced each mistake.
// ead6ea9d:29 added the Swift 5-era concurrency setting; 6551615e:20,130,135 widened the
// product to iPad and to the upside-down orientation.
const EAD6EA9D = [
  "settings:",
  "  base:",
  '    SWIFT_VERSION: "6.0"',
  "targets:",
  "  Parentodo:",
  "    settings:",
  "      base:",
  "        SWIFT_STRICT_CONCURRENCY: minimal",
].join("\n");
const S6551615E = [
  "settings:",
  "  base:",
  '    SWIFT_VERSION: "6.0"',
  '    TARGETED_DEVICE_FAMILY: "1,2"',
  "targets:",
  "  Parentodo:",
  "    settings:",
  "      base:",
  '        TARGETED_DEVICE_FAMILY: "1,2"',
  '        INFOPLIST_KEY_UISupportedInterfaceOrientations: "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
].join("\n");

function tree(projectYml, extra = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "project-config-"));
  fs.mkdirSync(path.join(root, "parentodo-ios"));
  fs.writeFileSync(path.join(root, "parentodo-ios/project.yml"), projectYml + "\n");
  for (const [name, body] of Object.entries(extra)) fs.writeFileSync(path.join(root, "parentodo-ios", name), body + "\n");
  return root;
}

function run(args, env = {}) {
  const clean = { ...process.env };
  delete clean.XCODE_VERSION_ACTUAL;
  delete clean.SWIFT_VERSION;
  delete clean.TARGETED_DEVICE_FAMILY;
  return spawnSync("/bin/bash", [SCRIPT, ...args], { encoding: "utf8", env: { ...clean, ...env } });
}

test("today's project files pass", () => {
  const out = run(["--all"], { PROJECT_CONFIG_ROOT: REPO_ROOT });
  assert.equal(out.status, 0, out.stderr);
});

test("ead6ea9d: SWIFT_STRICT_CONCURRENCY minimal fails with the line and the fix", () => {
  const out = run(["--all"], { PROJECT_CONFIG_ROOT: tree(EAD6EA9D) });
  assert.equal(out.status, 1);
  assert.match(out.stderr, /^CONFIG:SWIFT6_REQUIRED: SWIFT_STRICT_CONCURRENCY is minimal at parentodo-ios\/project\.yml:8\. Fix: delete the line\./m);
});

test("6551615e: iPad device family and the upside-down orientation fail", () => {
  const out = run(["--all"], { PROJECT_CONFIG_ROOT: tree(S6551615E) });
  assert.equal(out.status, 1);
  assert.match(out.stderr, /CONFIG:PRODUCT_SCOPE: TARGETED_DEVICE_FAMILY is 1,2 at parentodo-ios\/project\.yml:4\. Fix: set TARGETED_DEVICE_FAMILY: "1"/);
  assert.match(out.stderr, /CONFIG:PRODUCT_SCOPE: TARGETED_DEVICE_FAMILY is 1,2 at parentodo-ios\/project\.yml:9\./);
  assert.match(out.stderr, /CONFIG:PRODUCT_SCOPE: the upside-down orientation is listed at parentodo-ios\/project\.yml:10\. Fix: remove UIInterfaceOrientationPortraitUpsideDown/);
});

test("lowering the language mode fails, in a setting, a flag, another project file or a missing line", () => {
  const swift5 = run(["--all"], { PROJECT_CONFIG_ROOT: tree('settings:\n  base:\n    SWIFT_VERSION: "5.0"') });
  assert.equal(swift5.status, 1);
  assert.match(swift5.stderr, /CONFIG:SWIFT6_REQUIRED: SWIFT_VERSION is 5\.0 at parentodo-ios\/project\.yml:3\. Fix: set SWIFT_VERSION: "6\.0"/);
  const flag = run(["--all"], { PROJECT_CONFIG_ROOT: tree('settings:\n  base:\n    SWIFT_VERSION: "6.0"\n    OTHER_SWIFT_FLAGS: "-swift-version 5"') });
  assert.match(flag.stderr, /CONFIG:SWIFT6_REQUIRED: a compiler flag sets the Swift language mode at parentodo-ios\/project\.yml:4\./);
  const ci = run(["--all"], { PROJECT_CONFIG_ROOT: tree('settings:\n  base:\n    SWIFT_VERSION: "6.0"', { "project.xcode-cloud.yml": "targets:\n  Parentodo:\n    settings:\n      base:\n        SWIFT_VERSION: 5" }) });
  assert.match(ci.stderr, /SWIFT_VERSION is 5 at parentodo-ios\/project\.xcode-cloud\.yml:5\./);
  const missing = run(["--all"], { PROJECT_CONFIG_ROOT: tree("settings:\n  base:\n    FUSE_BUILD_SCRIPT_PHASES: YES") });
  assert.match(missing.stderr, /no SWIFT_VERSION at parentodo-ios\/project\.yml:1\. Fix: add SWIFT_VERSION: "6\.0"/);
});

test("inside an Xcode build phase a command-line override fails with an Xcode error line", () => {
  const out = run(["--all"], { PROJECT_CONFIG_ROOT: REPO_ROOT, XCODE_VERSION_ACTUAL: "2700", SWIFT_VERSION: "5.0", TARGETED_DEVICE_FAMILY: "1,2" });
  assert.equal(out.status, 1);
  assert.match(out.stderr, /^error: CONFIG:SWIFT6_REQUIRED: the build runs with SWIFT_VERSION=5\.0/m);
  assert.match(out.stderr, /^error: CONFIG:PRODUCT_SCOPE: the build runs with TARGETED_DEVICE_FAMILY=1,2/m);
  const ok = run(["--all"], { PROJECT_CONFIG_ROOT: REPO_ROOT, XCODE_VERSION_ACTUAL: "2700", SWIFT_VERSION: "6.0", TARGETED_DEVICE_FAMILY: "1" });
  assert.equal(ok.status, 0, ok.stderr);
});

test("--staged reads the staged copy, not the work tree", () => {
  const root = tree('settings:\n  base:\n    SWIFT_VERSION: "6.0"');
  const git = (...args) => execFileSync("git", ["-C", root, ...args], { encoding: "utf8" });
  git("init", "-q");
  fs.writeFileSync(path.join(root, "parentodo-ios/project.yml"), EAD6EA9D + "\n");
  git("add", "parentodo-ios/project.yml");
  fs.writeFileSync(path.join(root, "parentodo-ios/project.yml"), 'settings:\n  base:\n    SWIFT_VERSION: "6.0"\n');
  const staged = run(["--staged"], { PROJECT_CONFIG_ROOT: root });
  assert.equal(staged.status, 1);
  assert.match(staged.stderr, /SWIFT_STRICT_CONCURRENCY is minimal at parentodo-ios\/project\.yml:8/);
  git("add", "parentodo-ios/project.yml");
  assert.equal(run(["--staged"], { PROJECT_CONFIG_ROOT: root }).status, 0);
});
