const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { parse, percentile, report } = require("./hook-timing");

const line = (hook, seconds, wait = 0, exit = 0) => ["2026-11-29T10:00:00Z", hook, "0123456789ab", "--staged", "31", seconds.toFixed(2), String(wait), String(exit)].join("\t");

test("percentile is the nearest rank: the smallest value with at least that share of the runs at or below it", () => {
  const values = [5, 1, 4, 2, 3, 10, 9, 8, 7, 6];
  assert.equal(percentile(values, 50), 5);
  assert.equal(percentile(values, 95), 10);
  assert.equal(percentile([3], 50), 3);
  assert.equal(percentile([3], 95), 3);
  assert.equal(percentile([1, 2], 50), 1);
  assert.equal(percentile(Array.from({ length: 100 }, (_, i) => i + 1), 95), 95);
});

test("report prints runs, p50 and p95 of seconds and of slot wait for each hook, in the order pre-commit, commit-msg, pre-push", () => {
  const log = [
    ...[10, 12, 14, 30].map((s) => line("pre-commit", s)),
    line("commit-msg", 2),
    line("pre-push", 100, 0),
    line("pre-push", 200, 60),
    line("pre-push", 900, 600, 1),
  ].join("\n") + "\n";
  assert.equal(report(log), [
    "pre-commit: 4 runs, seconds p50 12.00 p95 30.00, slot wait p50 0.00 p95 0.00",
    "commit-msg: 1 runs, seconds p50 2.00 p95 2.00, slot wait p50 0.00 p95 0.00",
    "pre-push: 3 runs (1 failed), seconds p50 200.00 p95 900.00, slot wait p50 60.00 p95 600.00",
    "",
  ].join("\n"));
});

test("report lists a hook-slot.sh run (slot:<class>) after the three hooks", () => {
  const log = [line("slot:long", 300, 120), line("pre-commit", 10)].join("\n") + "\n";
  assert.equal(report(log), "pre-commit: 1 runs, seconds p50 10.00 p95 10.00, slot wait p50 0.00 p95 0.00\nslot:long: 1 runs, seconds p50 300.00 p95 300.00, slot wait p50 120.00 p95 120.00\n");
});

test("report counts the lines it cannot read and says so, and an empty log has no runs", () => {
  const log = [line("pre-commit", 10), "not a line", line("pre-commit", 20).replace("20.00", "fast"), ""].join("\n");
  assert.equal(report(log), "pre-commit: 1 runs, seconds p50 10.00 p95 10.00, slot wait p50 0.00 p95 0.00\nhook-timing: 2 lines are not hook runs and were left out\n");
  assert.equal(report(""), "hook-timing: no hook run is logged yet\n");
  assert.deepEqual(parse(line("pre-push", 3.5, 2, 1)).rows, [{ time: "2026-11-29T10:00:00Z", hook: "pre-push", tree: "0123456789ab", mode: "--staged", checks: 31, seconds: 3.5, wait: 2, exit: 1 }]);
});

test("the command reads --log <file>, and fails with the path when the file is missing", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-timing-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const log = path.join(dir, "timing.log");
  fs.writeFileSync(log, line("pre-commit", 14) + "\n");
  const run = (...args) => spawnSync("node", [path.join(__dirname, "hook-timing.js"), ...args], { encoding: "utf8" });
  const ok = run("report", "--log", log);
  assert.equal(ok.status, 0, ok.stderr);
  assert.equal(ok.stdout, "pre-commit: 1 runs, seconds p50 14.00 p95 14.00, slot wait p50 0.00 p95 0.00\n");
  const missing = run("report", "--log", path.join(dir, "none.log"));
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /HOOK-TIMING: .*none\.log.* Fix: /);
  assert.equal(run("--what").status, 2);
});
