const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const repo = path.join(__dirname, "..", "..");
const entries = ["70-skill-references.sh", "71-skill-links.sh", "72-claude-settings.sh", "73-raw-xcodebuild.sh", "74-merge-gate.sh"];

for (const entry of entries) {
  const script = path.join(__dirname, "checks.d", entry);

  test(entry + " is executable and passes --all on today's tree within 5 s", () => {
    assert.ok(fs.statSync(script).mode & 0o111, entry + " is not executable");
    const started = Date.now();
    const result = spawnSync(script, ["--all"], { cwd: repo, encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    assert.ok(Date.now() - started < 5000, entry + " took " + (Date.now() - started) + " ms");
  });

  test(entry + " refuses an unknown mode with the contract message", () => {
    const result = spawnSync(script, ["--bogus"], { cwd: repo, encoding: "utf8" });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /^[A-Z-]+: unknown mode '--bogus' at scripts\/verify\/checks\.d\/\S+:1\. Fix: pass --staged or --all\.$/m);
  });
}
