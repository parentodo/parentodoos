"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { check, swiftlintCalls } = require("./check-verify-arch-parity");

const root = path.resolve(__dirname, "../..");
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
const YML = read("parentodo-ios/project.yml");
const VERIFY_ARCH = read("scripts/verify/verify-arch.sh");
const SWIFTLINT = read("scripts/verify/checks.d/10-swiftlint.sh");
const ARCHITECTURE = read("scripts/verify/checks.d/11-architecture.sh");
const today = (overrides = {}) => [YML, VERIFY_ARCH, SWIFTLINT, ARCHITECTURE].map((text, i) => overrides[i] ?? text);
const lineWith = (text, needle) => text.split("\n").findIndex((line) => line.includes(needle)) + 1;

// scripts/verify/verify-arch.sh as of dev/build 531a63e8: no --strict, and the checker
// binary runs without a build step (a stale binary gave 38 false violations on 2026-11-17).
const VERIFY_ARCH_531A63E8 = `
swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
[ "\${PIPESTATUS[0]}" -eq 0 ] || status=1

./ArchitectureRules/.build/release/architecture-check Parentodo/Sources || status=1

swiftlint --no-cache --config .swiftlint.yml Parentodo/Sources 2>&1 | tail -2
`;

// The SwiftLint call and the checker call moved out of verify-arch.sh into checks 10 and 11, which verify-arch.sh runs
// through run-checks.sh. The names below still say verify-arch.sh because the split-equivalence guard keys tests by
// name; each test now puts its defect back where the code lives.
test("the 531a63e8 verify-arch.sh fails on both flag drift and the stale checker", () => {
  const loose = SWIFTLINT.replace("--strict --quiet", "--quiet");
  const unbuilt = ARCHITECTURE.replace(/^.*swift build .*--product architecture-check.*$/m, "");
  assert.notStrictEqual(loose, SWIFTLINT);
  assert.notStrictEqual(unbuilt, ARCHITECTURE);
  const problems = check(...today({ 2: loose, 3: unbuilt }));
  assert.strictEqual(problems.length, 2, problems.join("\n"));
  assert.match(problems[0], new RegExp(`^VERIFY_ARCH_PARITY: .*"--config \\.swiftlint\\.yml --strict".* at scripts/verify/checks\\.d/10-swiftlint\\.sh:${lineWith(SWIFTLINT, "swiftlint lint")}\\. Fix: `));
  assert.match(problems[1], new RegExp(`without building it first.* at scripts/verify/checks\\.d/11-architecture\\.sh:${lineWith(unbuilt, '"$binary" parentodo-ios')}\\. Fix: `));
});

test("a verify-arch.sh that runs neither check 10 nor 11 fails", () => {
  // The rule tests call is added so that only the missing run-checks.sh call is under test here.
  const problems = check(...today({ 1: VERIFY_ARCH_531A63E8 + '"$SCRIPT_DIR/arch-rule-tests.sh" || status=1\n' }));
  assert.strictEqual(problems.length, 1, problems.join("\n"));
  assert.match(problems[0], /^VERIFY_ARCH_PARITY: verify-arch\.sh does not run 10-swiftlint and 11-architecture through run-checks\.sh.* at scripts\/verify\/verify-arch\.sh:1\. Fix: /);
});

test("today's verify-arch.sh matches today's build phase", () => {
  assert.deepStrictEqual(check(...today()), []);
});

test("a verify-arch.sh that drops check 11 from its run-checks.sh call fails", () => {
  const dropped = VERIFY_ARCH.replace("--only 10-swiftlint,11-architecture", "--only 10-swiftlint");
  assert.notStrictEqual(dropped, VERIFY_ARCH);
  const problems = check(...today({ 1: dropped }));
  assert.strictEqual(problems.length, 1, problems.join("\n"));
  assert.match(problems[0], /does not run 11-architecture through run-checks\.sh/);
});

test("check 10 without --strict fails at its swiftlint line", () => {
  const loose = SWIFTLINT.replace("--strict --quiet", "--quiet");
  assert.notStrictEqual(loose, SWIFTLINT);
  const problems = check(...today({ 2: loose }));
  assert.strictEqual(problems.length, 1, problems.join("\n"));
  assert.match(problems[0], new RegExp('^VERIFY_ARCH_PARITY: check 10 runs SwiftLint with "--config \\.swiftlint\\.yml" but the Xcode build uses "--config \\.swiftlint\\.yml --strict", at scripts/verify/checks\\.d/10-swiftlint\\.sh:' + lineWith(SWIFTLINT, "swiftlint lint") + "\\. Fix: "));
});

// Review of 6d489a6d: a rewritten checker call ("$BIN" "$SOURCES") made the stale-binary check pass silently. The call
// is in check 11 now.
test("a checker call the check cannot find fails", () => {
  const rewritten = ARCHITECTURE.replace('"$binary" parentodo-ios/Parentodo/Sources', '"$BIN" "$SOURCES"');
  assert.notStrictEqual(rewritten, ARCHITECTURE);
  const problems = check(...today({ 3: rewritten }));
  assert.strictEqual(problems.length, 1, problems.join("\n"));
  assert.match(problems[0], /^VERIFY_ARCH_PARITY: cannot find the architecture-check call.* at scripts\/verify\/checks\.d\/11-architecture\.sh:1\. Fix: /);
});

test("the build phase flags are read across a line continuation", () => {
  const yml = "scripts/gate-stamp.sh run swiftlint Parentodo/Sources .swiftlint.yml -- \\\n    swiftlint lint --strict --config .swiftlint.yml\n";
  assert.deepStrictEqual(swiftlintCalls(yml).map((call) => call.flags), [["--config .swiftlint.yml", "--strict"]]);
});

// The flags live in check 10 now; see the note above the 531a63e8 test.
test("a build phase flag added later must reach verify-arch.sh too", () => {
  const yml = YML.replace("swiftlint lint --strict", "swiftlint lint --strict --baseline .swiftlint-baseline.json");
  const problems = check(...today({ 0: yml }));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /--baseline \.swiftlint-baseline\.json/);
});

// Review of d2198e78, nit 2: the routed-call pattern was not anchored and the exit status was not read, so a call that
// ignores the result ("|| true"), or a commented-out call, passed.
test("a verify-arch.sh whose run-checks.sh call ignores the result or is commented out fails", () => {
  const line = '"$SCRIPT_DIR/run-checks.sh" --all --only 10-swiftlint,11-architecture || status=1';
  assert.ok(VERIFY_ARCH.includes(line));
  for (const broken of [
    line.replace("|| status=1", "|| true"),
    line.replace(" || status=1", ""),
    "# " + line,
    'echo "' + line.replaceAll('"', "") + '"',
  ]) {
    const problems = check(...today({ 1: VERIFY_ARCH.replace(line, broken) }));
    assert.strictEqual(problems.length, 1, broken + "\n" + problems.join("\n"));
    assert.match(problems[0], /does not run 10-swiftlint and 11-architecture through run-checks\.sh/, broken);
  }
});

// No past instance: the rule tests moved out of verify-arch.sh into a script that two callers share; a caller that
// drops the call would leave the rules untested at the gate or at the commit.
test("a verify-arch.sh or check 11 that stops calling the shared rule tests fails", () => {
  const noTests = VERIFY_ARCH.replace('"$SCRIPT_DIR/arch-rule-tests.sh" || status=1', "");
  assert.notStrictEqual(noTests, VERIFY_ARCH);
  const gate = check(...today({ 1: noTests }));
  assert.strictEqual(gate.length, 1, gate.join("\n"));
  assert.match(gate[0], /^VERIFY_ARCH_PARITY: verify-arch\.sh does not run the architecture rule tests.* at scripts\/verify\/verify-arch\.sh:1\. Fix: /);
  const noHook = ARCHITECTURE.replace(/^ {2}output="\$\(ARCH_TESTS_SCRATCH_PATH=.*$/m, "");
  assert.notStrictEqual(noHook, ARCHITECTURE);
  const hook = check(...today({ 3: noHook }));
  assert.strictEqual(hook.length, 1, hook.join("\n"));
  assert.match(hook[0], /^VERIFY_ARCH_PARITY: check 11 --staged does not run scripts\/verify\/arch-rule-tests\.sh.* at scripts\/verify\/checks\.d\/11-architecture\.sh:1\. Fix: /);
});
