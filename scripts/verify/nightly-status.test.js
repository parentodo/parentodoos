// nightly-status.sh: one loud line when the last nightly verdict was red, one when no verdict is fresh, nothing
// otherwise, and exit 0 in every case. A verdict is a PASS or FAIL line in last-verdict.txt; a SKIPPED night only
// rewrites latest.txt, so it can neither hide a FAIL nor keep the schedule looking fresh.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const STATUS = path.join(__dirname, "nightly-status.sh");
const SHA = "a".repeat(40);

function put(dir, name, line, ageHours) {
  const file = path.join(dir, name);
  fs.writeFileSync(file, line + "\n");
  const when = new Date(Date.now() - ageHours * 3600 * 1000);
  fs.utimesSync(file, when, when);
}

// latest: the newest line of any kind; verdict: the newest PASS or FAIL line. null leaves the file out.
function status(t, { latest = null, verdict = null, verdictAgeHours = 0 } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-status-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  if (latest !== null) put(dir, "latest.txt", latest, 0);
  if (verdict !== null) put(dir, "last-verdict.txt", verdict, verdictAgeHours);
  const r = spawnSync("bash", [STATUS], { encoding: "utf8", env: { ...process.env, PARENTODO_NIGHTLY_LATEST_DIR: dir } });
  return { ...r, dir };
}
const row = (what) => "2026-11-26T03:30:00 " + what + " " + SHA + " 61s something log=/tmp/n.log";
const RED = "NIGHTLY-RED: " + row("FAIL") + ". Fix: read /tmp/n.log and fix the failing replay suite; the next PASS of scripts/build/nightly-replays-job.sh (the 03:30 schedule, or run it by hand) clears this line.";

test("a FAIL line prints NIGHTLY-RED with the line and the fix on stderr, and exits 0", (t) => {
  const r = status(t, { latest: row("FAIL"), verdict: row("FAIL") });
  assert.equal(r.status, 0);
  assert.equal(r.stdout, "");
  assert.equal(r.stderr.trim(), RED);
});

test("a FAIL stays red after a SKIPPED night, until a later PASS", (t) => {
  const r = status(t, { latest: row("SKIPPED"), verdict: row("FAIL") });
  assert.equal(r.status, 0);
  assert.equal(r.stderr.trim(), RED);
  assert.equal(status(t, { latest: row("PASS"), verdict: row("PASS") }).stderr, "");
});

test("PASS and SKIPPED print nothing", (t) => {
  for (const what of ["PASS", "SKIPPED"]) {
    const r = status(t, { latest: row(what), verdict: row("PASS") });
    assert.equal(r.status, 0);
    assert.equal(r.stderr + r.stdout, "", what);
  }
});

test("no verdict yet (no files, or only SKIPPED nights) prints NIGHTLY-STALE and exits 0", (t) => {
  for (const latest of [null, row("SKIPPED")]) {
    const r = status(t, { latest });
    assert.equal(r.status, 0);
    assert.equal(r.stdout, "");
    const lines = r.stderr.trim().split("\n");
    assert.equal(lines.length, 1, r.stderr);
    assert.match(lines[0], /^NIGHTLY-STALE: no nightly verdict .*Fix: /);
  }
});

test("a verdict older than 48 hours prints NIGHTLY-STALE once, even after a fresh SKIPPED night; a fresh one does not", (t) => {
  const old = status(t, { latest: row("SKIPPED"), verdict: row("PASS"), verdictAgeHours: 49 });
  assert.equal(old.status, 0);
  const lines = old.stderr.trim().split("\n");
  assert.equal(lines.length, 1);
  assert.match(lines[0], /^NIGHTLY-STALE: .*last-verdict\.txt.*Fix: /);
  assert.equal(status(t, { latest: row("SKIPPED"), verdict: row("PASS"), verdictAgeHours: 47 }).stderr, "");
});

test("a stale FAIL prints both lines", (t) => {
  const r = status(t, { verdict: row("FAIL"), verdictAgeHours: 49 });
  assert.equal(r.status, 0);
  assert.match(r.stderr, /NIGHTLY-RED: /);
  assert.match(r.stderr, /NIGHTLY-STALE: /);
});

test("a garbled file never fails the caller", (t) => {
  // Review r2 N5: an empty, garbled or unreadable verdict is red, never silent.
  for (const verdict of ["", "not a verdict line", row("SKIPPED")]) {
    const r = status(t, { verdict });
    assert.equal(r.status, 0);
    assert.match(r.stderr, /^NIGHTLY-RED: \S+last-verdict\.txt holds no PASS or FAIL line .*Fix: run scripts\/build\/nightly-replays-job\.sh/, JSON.stringify(verdict));
  }
  const unreadable = status(t, { verdict: row("PASS") });
  const file = path.join(unreadable.dir, "last-verdict.txt");
  fs.chmodSync(file, 0);
  const r = spawnSync("bash", [STATUS], { encoding: "utf8", env: { ...process.env, PARENTODO_NIGHTLY_LATEST_DIR: unreadable.dir } });
  fs.chmodSync(file, 0o644);
  assert.equal(r.status, 0);
  assert.match(r.stderr, /^NIGHTLY-RED: .*empty or unreadable/);
  assert.doesNotMatch(r.stderr, /Permission denied/);
});
