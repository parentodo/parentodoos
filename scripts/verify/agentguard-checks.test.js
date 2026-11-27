const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");
const { laneClone } = require("./lane-clone.fixture");

const repo = path.join(__dirname, "..", "..");
const entries = ["70-skill-references.sh", "71-skill-links.sh", "72-claude-settings.sh", "73-raw-xcodebuild.sh", "74-merge-gate.sh"];

for (const entry of entries) {
  const script = path.join(__dirname, "checks.d", entry);

  test(entry + " is executable and passes --all on today's tree", () => {
    assert.ok(fs.statSync(script).mode & 0o111, entry + " is not executable");
    // No wall-clock bound (owner order 2026-11-26): 70-skill-references.sh and 73-raw-xcodebuild.sh passed in
    // well under 5 s alone and failed the gate at load 35. The pass on today's tree is the behavior under test.
    const result = spawnSync(script, ["--all"], { cwd: repo, encoding: "utf8", env: sealedEnv() });
    assert.equal(result.status, 0, result.stderr);
  });

  test(entry + " refuses an unknown mode with the contract message", () => {
    const result = spawnSync(script, ["--bogus"], { cwd: repo, encoding: "utf8", env: sealedEnv() });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /^[A-Z-]+: unknown mode '--bogus' at scripts\/verify\/checks\.d\/\S+:1\. Fix: pass --staged or --all\.$/m);
  });
}

const ID = { "70-skill-references.sh": "SKILL-REFS", "71-skill-links.sh": "SKILLS-LINKED", "72-claude-settings.sh": "CLAUDE-SETTINGS", "73-raw-xcodebuild.sh": "RAW-XCODEBUILD", "74-merge-gate.sh": "MERGE-GATE" };

// Past mistakes from 531a63e8, each staged where it was committed.
const pastMistakes = [
  ["70-skill-references.sh", ".agents/skills/verify-custom-todo/SKILL.md", "verify-custom-todo-SKILL-531a63e8.md.fixture"],
  ["72-claude-settings.sh", ".claude/settings.json", "settings-531a63e8.json.fixture"],
  ["73-raw-xcodebuild.sh", ".agents/skills/verify-onboarding/SKILL.md", "verify-onboarding-SKILL-531a63e8.md.fixture"],
];

test("through run-checks.sh, the path of the git hooks: today's tree passes, and each past mistake staged or committed is refused", (t) => {
  // Only this lane's checks, so the run is fast and judges only them. The runner builds its own snapshot, as the git hooks do.
  const lane = laneClone({ checks: entries, branch: "agentguard-lane" });
  t.after(lane.remove);
  const clone = lane.dir;
  const runner = (...args) => lane.sh("scripts/verify/run-checks.sh", args);
  const clean = runner("--commit", "HEAD");
  assert.equal(clean.status, 0, clean.stderr);
  assert.match(clean.stdout, /5 checks passed/);

  const staged = (entry, rel, write) => {
    write(path.join(clone, rel));
    lane.git("add", "-A");
    const result = runner("--staged");
    assert.equal(result.status, 1, entry + " let a staged mistake through: " + result.stdout + result.stderr);
    assert.match(result.stderr, new RegExp("^" + ID[entry] + ": .+ at [^ ]+:\\d+\\. Fix: ", "m"), entry);
    lane.git("reset", "-q", "--hard", "HEAD");
  };
  for (const [entry, rel, fixture] of pastMistakes) {
    staged(entry, rel, (target) => fs.copyFileSync(path.join(__dirname, "fixtures", "agentguard", fixture), target));
  }
  staged("71-skill-links.sh", ".claude/skills/local-dev", (target) => fs.unlinkSync(target));

  fs.copyFileSync(path.join(__dirname, "fixtures", "agentguard", "settings-531a63e8.json.fixture"), path.join(clone, ".claude/settings.json"));
  lane.git("-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "-am", "past settings");
  const pushed = runner("--commit", "HEAD");
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stderr, /^CLAUDE-SETTINGS: /m);
});
