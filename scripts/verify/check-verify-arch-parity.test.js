"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { check, swiftlintCalls } = require("./check-verify-arch-parity");

const root = path.resolve(__dirname, "../..");
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");

// scripts/verify/verify-arch.sh as of dev/build 531a63e8: no --strict, and the checker
// binary runs without a build step (a stale binary gave 38 false violations on 2026-11-17).
const VERIFY_ARCH_531A63E8 = `
swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
[ "\${PIPESTATUS[0]}" -eq 0 ] || status=1

./ArchitectureRules/.build/release/architecture-check Parentodo/Sources || status=1

swiftlint --no-cache --config .swiftlint.yml Parentodo/Sources 2>&1 | tail -2
`;

test("the 531a63e8 verify-arch.sh fails on both flag drift and the stale checker", () => {
  const problems = check(read("parentodo-ios/project.yml"), VERIFY_ARCH_531A63E8);
  assert.strictEqual(problems.length, 2, problems.join("\n"));
  assert.match(problems[0], /^VERIFY_ARCH_PARITY: .*"--config \.swiftlint\.yml --strict".* at scripts\/verify\/verify-arch\.sh:7\. Fix: /);
  assert.match(problems[1], /without building it first.* at scripts\/verify\/verify-arch\.sh:5\. Fix: /);
});

test("today's verify-arch.sh matches today's build phase", () => {
  assert.deepStrictEqual(check(read("parentodo-ios/project.yml"), read("scripts/verify/verify-arch.sh")), []);
});

// Review of 6d489a6d: a rewritten checker call ("$BIN" "$SOURCES") made the stale-binary check pass silently.
test("a checker call the check cannot find fails", () => {
  const rewritten = read("scripts/verify/verify-arch.sh").replace(/"\$scratch\/release\/architecture-check" Parentodo\/Sources/, '"$BIN" "$SOURCES"');
  const problems = check(read("parentodo-ios/project.yml"), rewritten);
  assert.strictEqual(problems.length, 1, problems.join("\n"));
  assert.match(problems[0], /^VERIFY_ARCH_PARITY: cannot find the architecture-check call.* at scripts\/verify\/verify-arch\.sh:1\. Fix: /);
});

test("the build phase flags are read across a line continuation", () => {
  const yml = "scripts/gate-stamp.sh run swiftlint Parentodo/Sources .swiftlint.yml -- \\\n    swiftlint lint --strict --config .swiftlint.yml\n";
  assert.deepStrictEqual(swiftlintCalls(yml).map((call) => call.flags), [["--config .swiftlint.yml", "--strict"]]);
});

test("a build phase flag added later must reach verify-arch.sh too", () => {
  const yml = read("parentodo-ios/project.yml").replace("swiftlint lint --strict", "swiftlint lint --strict --baseline .swiftlint-baseline.json");
  const problems = check(yml, read("scripts/verify/verify-arch.sh"));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /--baseline \.swiftlint-baseline\.json/);
});
