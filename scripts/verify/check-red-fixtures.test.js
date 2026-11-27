"use strict";
// Check 65 at commit time (65-red-fixtures.sh --staged), run on a lane clone whose setup commit holds a check with no
// red entry. A run that judges must refuse that check; a run that skips, or a check replaced by "exit 0", passes it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { test, after } = require("node:test");
const { laneClone } = require("./lane-clone.fixture");

const UNPROVEN = "99-unproven.sh";
let clone = null;
const lane = () => (clone ||= laneClone({ branch: "red-fixture-hook-lane", plant: (dir) => fs.writeFileSync(path.join(dir, "scripts/verify/checks.d", UNPROVEN), "#!/usr/bin/env bash\n# run-checks: tree\nexit 0\n", { mode: 0o755 }) }));
after(() => clone && clone.remove());

// The check on a commit that stages one edited file. skipped: the line the check recorded for the runner, or null.
function commitOf(file) {
  const one = lane();
  one.reset();
  fs.appendFileSync(path.join(one.dir, file), "\n");
  one.git("add", "--", file);
  const skips = fs.mkdtempSync(path.join(path.dirname(one.dir), "skips-"));
  const result = one.sh("scripts/verify/checks.d/65-red-fixtures.sh", ["--staged"], { env: { PARENTODO_CHECK_ROOT: one.dir, PARENTODO_CHECK_SKIP_DIR: skips, PARENTODO_CHECK_NAME: "65-red-fixtures" } });
  const record = path.join(skips, "65-red-fixtures");
  return { status: result.status, out: result.stdout + result.stderr, skipped: fs.existsSync(record) ? fs.readFileSync(record, "utf8") : null };
}

const OWN = [
  "scripts/verify/check-red-fixtures.js",
  "scripts/verify/lib/red-proof.js",
  "scripts/verify/lane-clone.fixture.js",
  "scripts/verify/lib/test-events-reporter.mjs",
  "scripts/verify/preflight/script-test-files.sh",
];
for (const file of OWN) {
  test(`65 judges a commit that stages only ${file}, and proves no delegated row for it`, () => {
    const run = commitOf(file);
    assert.equal(run.skipped, null, "the check skipped a commit that changes what it says");
    assert.equal(run.status, 1, run.out);
    assert.match(run.out, new RegExp("^RED-FIXTURE: " + UNPROVEN.replace(".", "\\.") + " has no red entry.* at scripts/verify/checks\\.d/" + UNPROVEN.replace(".", "\\.") + ":1\\. Fix: ", "m"));
    assert.doesNotMatch(run.out, /proving the red test/);
  });
}

test("65 records a skip for a commit that stages none of its inputs", () => {
  const run = commitOf("docs/INDEX.md");
  assert.equal(run.status, 0, run.out);
  assert.match(run.skipped || "", /^skipped: RED-FIXTURE: nothing staged under /);
});
