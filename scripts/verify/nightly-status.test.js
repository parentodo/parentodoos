// nightly-status.sh: one loud line when the nightly replay run was red, one when the schedule is not running, nothing
// otherwise, and exit 0 in every case.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const STATUS = path.join(__dirname, "nightly-status.sh");
const SHA = "a".repeat(40);

function status(t, line, { ageHours = 0 } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-status-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  if (line !== null) {
    const file = path.join(dir, "latest.txt");
    fs.writeFileSync(file, line + "\n");
    const when = new Date(Date.now() - ageHours * 3600 * 1000);
    fs.utimesSync(file, when, when);
  }
  const r = spawnSync("bash", [STATUS], { encoding: "utf8", env: { ...process.env, PARENTODO_NIGHTLY_LATEST_DIR: dir } });
  return { ...r, dir };
}
const row = (what) => "2026-11-26T03:30:00 " + what + " " + SHA + " 61s something log=/tmp/n.log";

test("a FAIL line prints NIGHTLY-RED with the line and the fix on stderr, and exits 0", (t) => {
  const r = status(t, row("FAIL"));
  assert.equal(r.status, 0);
  assert.equal(r.stdout, "");
  assert.equal(r.stderr.trim(), "NIGHTLY-RED: " + row("FAIL") + ". Fix: read /tmp/n.log, fix the failing replay suite, or rerun scripts/verify/nightly-replays.sh.");
});

test("PASS and SKIPPED print nothing", (t) => {
  for (const what of ["PASS", "SKIPPED"]) {
    const r = status(t, row(what));
    assert.equal(r.status, 0);
    assert.equal(r.stderr + r.stdout, "", what);
  }
});

test("a missing latest.txt prints nothing and exits 0", (t) => {
  const r = status(t, null);
  assert.equal(r.status, 0);
  assert.equal(r.stderr + r.stdout, "");
});

test("a latest.txt older than 48 hours prints NIGHTLY-STALE once, a fresh one does not", (t) => {
  const old = status(t, row("PASS"), { ageHours: 49 });
  assert.equal(old.status, 0);
  const lines = old.stderr.trim().split("\n");
  assert.equal(lines.length, 1);
  assert.match(lines[0], /^NIGHTLY-STALE: .*latest\.txt.*Fix: /);
  assert.equal(status(t, row("PASS"), { ageHours: 47 }).stderr, "");
});

test("a stale FAIL prints both lines", (t) => {
  const r = status(t, row("FAIL"), { ageHours: 49 });
  assert.equal(r.status, 0);
  assert.match(r.stderr, /NIGHTLY-RED: /);
  assert.match(r.stderr, /NIGHTLY-STALE: /);
});

test("a garbled file never fails the caller", (t) => {
  const r = status(t, "");
  assert.equal(r.status, 0);
  assert.equal(r.stderr, "");
});
