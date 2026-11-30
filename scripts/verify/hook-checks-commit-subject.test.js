const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const root = path.join(__dirname, "..", "..");
const realCheck = (check, mode) => spawnSync("bash", [path.join(root, "scripts/verify/checks.d", check), mode], { cwd: root, encoding: "utf8", env: { ...process.env } });

test("80-commit-subject reads only a commit message: it passes --staged and --all, and declares itself to the runner", () => {
  assert.equal(realCheck("80-commit-subject.sh", "--staged").status, 0);
  assert.equal(realCheck("80-commit-subject.sh", "--all").status, 0);
  assert.match(fs.readFileSync(path.join(root, "scripts/verify/checks.d/80-commit-subject.sh"), "utf8").split("\n").slice(0, 10).join("\n"), /^# run-checks: commit-msg$/m);
});
