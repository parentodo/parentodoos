const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check } = require("./check-skill-references");

const repo = path.join(__dirname, "..", "..");
const fixtures = path.join(__dirname, "fixtures", "agentguard");

// Skill files as of 531a63e8. 464e54c0 (2026-11-13) deleted LoginOnboardingUITests,
// TodoLifecycleUITests and HomeTodoExpansionUITests, and these files kept the dead ids.
function pastTree() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "skill-refs-"));
  for (const dir of ["parentodo-ios", "scripts", "functions", "docs"]) fs.symlinkSync(path.join(repo, dir), path.join(root, dir));
  const place = (fixture, rel) => {
    const target = path.join(root, ".agents", "skills", rel);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.copyFileSync(path.join(fixtures, fixture), target);
  };
  place("verify-onboarding-531a63e8.sh.fixture", "verify-onboarding/scripts/verify-onboarding.sh");
  place("verify-onboarding-guide-selection-531a63e8.md.fixture", "verify-onboarding/features/guide-selection.md");
  place("verify-todo-lifecycle-531a63e8.sh.fixture", "verify-todo-lifecycle/scripts/verify-todo-lifecycle.sh");
  place("verify-custom-todo-SKILL-531a63e8.md.fixture", "verify-custom-todo/SKILL.md");
  return root;
}

test("fails on the dead ids the skills kept after 464e54c0", () => {
  const violations = check(pastTree()).join("\n");
  assert.match(violations, /the test selector LoginOnboardingUITests\/testFullOnboarding names the type LoginOnboardingUITests, which no ParentodoUITests file defines at \.agents\/skills\/verify-onboarding\/scripts\/verify-onboarding\.sh:21\. Fix: /);
  assert.match(violations, /TodoLifecycleUITests\/testCompleteTodoWritesDoneAndUndoRestoresPending .* at \.agents\/skills\/verify-todo-lifecycle\/scripts\/verify-todo-lifecycle\.sh:23/);
  assert.match(violations, /LoginOnboardingUITests\.swift:57 points into a Swift file that does not exist/);
  assert.match(violations, /the simulator iPhone 17 Pro is not a UI test device.*verify-onboarding\.sh:148/);
  assert.match(violations, /the UDID AAD7F7FD-176E-43CC-B4-E95740162DFB is malformed at \.agents\/skills\/verify-custom-todo\/SKILL\.md:30/);
  for (const line of violations.split("\n")) assert.match(line, /^SKILL-REFS: .+ at \S+:\d+\. Fix: .+\.$/);
});

test("fails on a script path that does not exist", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "skill-refs-"));
  fs.mkdirSync(path.join(root, ".agents", "skills", "local-x"), { recursive: true });
  fs.writeFileSync(path.join(root, ".agents", "skills", "local-x", "SKILL.md"), "Run `./scripts/gone.sh` first.\n");
  assert.match(check(root).join("\n"), /the path \.\/scripts\/gone\.sh does not exist .* at \.agents\/skills\/local-x\/SKILL\.md:1/);
});

test("passes on today's tree", () => {
  assert.deepEqual(check(repo), []);
});
