"use strict";
// verify-arch.sh keeps the architecture checker and a swift test pass per digest of their inputs under the DerivedData
// root. Lead measurement 2026-11-24 (M4): 6 s warm, 185-576 s after another worktree had used the shared scratch path,
// 348 s in a cold worktree. These cases run the script with a fake swift that logs each call.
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
  '    [ "${FAKE_BUILD_RC:-0}" = 0 ] || exit "$FAKE_BUILD_RC"',
  '    while [ $# -gt 0 ]; do [ "$1" = --scratch-path ] && scratch="$2"; shift; done',
  '    mkdir -p "$scratch/release"',
  '    ln -sf "$FAKE_CHECKER" "$scratch/release/architecture-check" ;;',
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
  "xcode-select": "#!/bin/bash\necho /Applications/Xcode.app/Contents/Developer\n",
  "check-ds-catalog.sh": "#!/bin/bash\nexit 0\n",
  "architecture-check": '#!/bin/bash\necho "checker $*" >> "$FAKE_LOG"\nexit "${FAKE_CHECK_RC:-0}"\n',
};
for (const [name, body] of Object.entries(STUBS)) fs.writeFileSync(path.join(BIN, name), body, { mode: 0o755 });

function makeWorktree(t, volume) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const put = (file, body, mode = 0o644) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), body, { mode });
  };
  for (const file of ["scripts/verify/verify-arch.sh", "scripts/build/build-paths.sh", "scripts/build/lib/input-digest.sh"]) {
    put(file, fs.readFileSync(path.join(REPO, file), "utf8"), 0o755);
  }
  fs.symlinkSync(path.join(BIN, "check-ds-catalog.sh"), path.join(root, "scripts/verify/check-ds-catalog.sh"));
  put("scripts/verify/check-arch-ratchet-raise.js", "process.exit(0);\n");
  put("scripts/verify/arch-ratchet-baseline.json", '{"rules": {}}\n');
  const rules = "parentodo-ios/ArchitectureRules";
  put(rules + "/Package.swift", "// swift-tools-version: 5.9\n");
  put(rules + "/Package.resolved", "{}\n");
  put(rules + "/Sources/architecture-check/main.swift", "print(1)\n");
  put(rules + "/Tests/ArchitectureRulesTests/RuleTests.swift", "import XCTest\n");
  put("parentodo-ios/Parentodo/Sources/App.swift", "struct App {}\n");
  const log = path.join(root, "calls.log");
  const run = (env = {}) => {
    fs.rmSync(log, { force: true });
    const result = spawnSync("bash", [path.join(root, "scripts/verify/verify-arch.sh")], {
      encoding: "utf8",
      env: sealedEnv({ PATH: BIN + ":" + process.env.PATH, PARENTODO_BUILD_VOLUME_ROOT: volume, FAKE_LOG: log,
        FAKE_CHECKER: path.join(BIN, "architecture-check"), ...env }),
    });
    const calls = fs.existsSync(log) ? fs.readFileSync(log, "utf8").trim().split("\n") : [];
    return { ...result, calls: calls.filter((line) => line !== "swift --version") };
  };
  return { root, rules: path.join(root, rules), run, put };
}

function volume(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-verify-arch-volume-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const COLD = ["swift test", "swift build", "checker Parentodo/Sources"];

test("a second run reuses the swift test pass and the checker build, and still runs the checker", (t) => {
  const tree = makeWorktree(t, volume(t));
  const first = tree.run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.deepEqual(first.calls, COLD);
  const second = tree.run();
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.deepEqual(second.calls, ["checker Parentodo/Sources"]);
  assert.match(second.stdout, /^architecture tests: cache hit [0-9a-f]{12} /m);
  assert.match(second.stdout, /^architecture-check: cache hit [0-9a-f]{12}$/m);
});

test("another worktree with the same rules hits both caches", (t) => {
  const shared = volume(t);
  assert.deepEqual(makeWorktree(t, shared).run().calls, COLD);
  const other = makeWorktree(t, shared).run();
  assert.equal(other.status, 0, other.stdout + other.stderr);
  assert.deepEqual(other.calls, ["checker Parentodo/Sources"]);
});

test("a changed or untracked rule source, or another toolchain, runs swift test and the build again", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  fs.appendFileSync(path.join(tree.rules, "Sources/architecture-check/main.swift"), "print(2)\n");
  assert.deepEqual(tree.run().calls, COLD);
  fs.writeFileSync(path.join(tree.rules, "Sources/architecture-check/NewRule.swift"), "struct NewRule {}\n");
  assert.deepEqual(tree.run().calls, COLD);
  assert.deepEqual(tree.run({ FAKE_SWIFT_VERSION: "6.3" }).calls, COLD);
  assert.deepEqual(tree.run().calls, ["checker Parentodo/Sources"]);
});

test("a changed rule test or ratchet baseline runs swift test again and keeps the checker build", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  fs.appendFileSync(path.join(tree.rules, "Tests/ArchitectureRulesTests/RuleTests.swift"), "// more\n");
  assert.deepEqual(tree.run().calls, ["swift test", "checker Parentodo/Sources"]);
  tree.put("scripts/verify/arch-ratchet-baseline.json", '{"rules": {"X": {}}}\n');
  assert.deepEqual(tree.run().calls, ["swift test", "checker Parentodo/Sources"]);
});

test("a failed swift test records no pass, so the next run tests again", (t) => {
  const tree = makeWorktree(t, volume(t));
  const failed = tree.run({ FAKE_TEST_RC: "1" });
  assert.equal(failed.status, 1);
  assert.deepEqual(tree.run().calls, ["swift test", "checker Parentodo/Sources"]);
});

test("a failed checker build caches nothing and fails the run", (t) => {
  const tree = makeWorktree(t, volume(t));
  const failed = tree.run({ FAKE_BUILD_RC: "1" });
  assert.equal(failed.status, 1);
  assert.match(failed.stdout, /The architecture checker does not build/);
  assert.deepEqual(tree.run().calls, ["swift build", "checker Parentodo/Sources"]);
});

test("a cached checker that finds a violation still fails the run", (t) => {
  const tree = makeWorktree(t, volume(t));
  tree.run();
  const result = tree.run({ FAKE_CHECK_RC: "1" });
  assert.equal(result.status, 1);
  assert.deepEqual(result.calls, ["checker Parentodo/Sources"]);
});

// The swift test pass is keyed on the package, its tests and the ratchet baseline. A rule test that reads another file
// outside the package would make a recorded pass stale; testAppSourcesPassEveryRule reads Parentodo/Sources, which the
// checker call reruns on every run.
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
