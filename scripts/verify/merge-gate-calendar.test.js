const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify, GATES } = require("./diff-risk");
const { checkPush } = require("./merge-gate");
const { git, here, GATE, stamp, repoWithLane } = require("./lib/merge-gate-harness");

// checkPush reads the push target from the environment; a test run inside a pre-push hook must not inherit one.
delete process.env.PARENTODO_PUSH_REF;
delete process.env.PARENTODO_PUSH_BASE;
delete process.env.MERGE_GATE;

const TIER_B = /node functions\/test\/calendar-oracle\/tier-b\.js/;

test("a full stamp does not pass a calendar merge; a calendar stamp passes it and a full-only merge on its tree", () => {
  const calendar = repoWithLane(["functions/src/lifecycle-dates.js", "functions/src/index.js"]);
  git(calendar, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const tree = git(calendar, "rev-parse", "HEAD^{tree}");
  stamp(calendar, "full");
  const [violation] = checkPush(calendar);
  assert.match(violation || "", /needs the calendar gate/);
  git(calendar, "update-ref", "-d", "refs/gates/full/" + tree);
  stamp(calendar, "calendar");
  assert.deepEqual(checkPush(calendar), []);

  const full = repoWithLane(["functions/src/index.js"]);
  git(full, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  stamp(full, "calendar");
  assert.deepEqual(checkPush(full), []);
});

test("a change to calendar code, its oracle or its fixtures adds calendar oracle tier B to the full gate", () => {
  for (const file of [
    "functions/src/lifecycle-dates.js",
    "functions/src/lifecycle-shift.js",
    "functions/src/lifecycle-selection.js",
    "functions/src/lifecycle-operations.js",
    "functions/src/lifecycle-retention.js",
    "functions/test/calendar-oracle/oracle.js",
    "functions/test/calendar-oracle-known.json",
    "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/digests.json",
    "scripts/tools/calendar-oracle/primitives.py",
  ]) {
    const { tier, gate } = classify([file]);
    assert.equal(tier, "calendar", file);
    assert.equal(gate.filter((row) => TIER_B.test(row)).length, 1, file + " lists tier B once: " + gate.join("; "));
    assert.deepEqual(gate.filter((row) => !TIER_B.test(row)), classify(["functions/src/index.js"]).gate, file + " runs every full row");
  }
  assert.equal(classify(["docs/plans/x.md", "functions/src/index.js", "functions/src/lifecycle-dates.js"]).tier, "calendar");
});

test("tier B stays out of a gate whose diff touches no calendar path", () => {
  for (const files of [["functions/src/index.js"], ["scripts/verify/merge-gate.js"], ["functions/test/lifecycle-dates.test.js"], ["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"], ["docs/plans/x.md"]]) {
    assert.ok(!classify(files).gate.some((row) => TIER_B.test(row)), files.join(" "));
  }
});

test("--plan for a calendar change prints the tier B step, after the emulator suite", () => {
  const repo = repoWithLane(["functions/src/lifecycle-dates.js"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") });
  git(repo, "checkout", "-q", "lane");
  const plan = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan"], { cwd: repo, encoding: "utf8" });
  assert.equal(plan.status, 0, plan.stderr);
  const lines = plan.stdout.trim().split("\n");
  assert.ok(lines.includes("TIER=T3"), plan.stdout);
  assert.ok(lines.includes("GATE=calendar"), plan.stdout);
  const at = lines.findIndex((line) => /^STEP=/.test(line) && TIER_B.test(line));
  assert.ok(at >= 0, "no tier B step in the plan:\n" + plan.stdout);
  assert.equal(lines[at], "STEP=node functions/test/calendar-oracle/tier-b.js");
  assert.match(lines[at + 1] || "", /^AFTER=scripts\/verify\/run-functions-emulator-suite\.sh /);
  assert.equal(lines.filter((line) => /^STEP=/.test(line)).length, 6, plan.stdout);
});

// A calendar range that touches no server path drops the emulator row, so tier B must not wait for a row that is gone.
test("--plan for a calendar fixture change drops the emulator row and tier B's wait for it", () => {
  const repo = repoWithLane(["parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/x.json"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") });
  git(repo, "checkout", "-q", "lane");
  const plan = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan"], { cwd: repo, encoding: "utf8" });
  assert.equal(plan.status, 0, plan.stderr);
  const lines = plan.stdout.trim().split("\n").filter(Boolean);
  assert.ok(lines.includes("GATE=calendar"), plan.stdout);
  assert.equal(lines.filter((line) => /^STEP=.*run-functions-emulator-suite\.sh/.test(line)).length, 0, plan.stdout);
  assert.equal(lines.filter((line) => /^AFTER=scripts\/verify\/run-functions-emulator-suite\.sh/.test(line)).length, 0, plan.stdout);
  assert.ok(lines.includes("STEP=node functions/test/calendar-oracle/tier-b.js"), plan.stdout);
});

test("the refusal of an unstamped calendar merge counts and lists tier B in its Fix", () => {
  const repo = repoWithLane(["functions/src/lifecycle-dates.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /needs the calendar gate: .*run-merge-gate\.sh --base [0-9a-f]{40} \(6 steps: .*; node functions\/test\/calendar-oracle\/tier-b\.js\)/);
});

// Pre-review attack r3 of cal-tierb-gate, F3: the refusal named reasons[0], a full-tier file, for a calendar diff.
test("the refusal of a calendar merge that also touches a full file names the calendar file and why", () => {
  const repo = repoWithLane(["functions/src/index.js", "functions/src/lifecycle-dates.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /needs the calendar gate: Calendar code, its oracle or its fixtures changed \(functions\/src\/lifecycle-dates\.js/);
});

const CALENDAR_LINK = { rel: "functions/test/calendar-oracle/c.js", target: "../../../docs/research/c.js" };

test("a file a symlink at a calendar path points at gets the calendar tier, also past the path limit", () => {
  const linked = classify(["functions/src/index.js", "docs/research/c.js"], [CALENDAR_LINK]);
  assert.equal(linked.tier, "calendar");
  assert.deepEqual(linked.gate, GATES.calendar);
  const loops = Array.from({ length: 12 }, (_, i) => ({ rel: "docs/L" + i, target: "." }));
  const many = classify(["docs/x.md", "functions/src/lifecycle-dates.js"], loops);
  assert.equal(many.tier, "calendar", "the path limit never gives less than the tier of a changed path");
  assert.deepEqual(many.gate, GATES.calendar);
});

test("the refusal of a calendar merge through a symlink names the changed file and the calendar why", () => {
  const repo = repoWithLane(["functions/src/index.js", "docs/research/c.js"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") }, { [CALENDAR_LINK.rel]: CALENDAR_LINK.target });
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /needs the calendar gate: docs\/research\/c\.js: calendar code, its oracle or its fixtures \(read as functions\/test\/calendar-oracle\/c\.js through a symlink\)/);
});

// Pre-review attack r3 of cal-tierb-gate, F4: the nightly's tier B command was typed apart from the gate row.
test("the nightly's tier B command is a row of the calendar gate", () => {
  const nightly = fs.readFileSync(here("nightly-replays.sh"), "utf8");
  const m = /^oracle "calendar oracle tier B" "([^"]+)"$/m.exec(nightly);
  assert.ok(m, "nightly-replays.sh has no tier B oracle line");
  assert.ok(GATES.calendar.includes(m[1]), "'" + m[1] + "' is not a row of GATES.calendar: " + GATES.calendar.join("; "));
});

test("every functions/src file the calendar oracle loads is a calendar path", () => {
  const root = fs.realpathSync(path.join(__dirname, "..", ".."));
  const loaded = spawnSync(process.execPath, ["-e", "require(process.argv[1]); console.log(JSON.stringify(Object.keys(require.cache)))", path.join(root, "functions/test/calendar-oracle/tier-b.js")], { encoding: "utf8" });
  assert.equal(loaded.status, 0, loaded.stderr);
  const src = JSON.parse(loaded.stdout).map((file) => path.relative(root, file).split(path.sep).join("/")).filter((rel) => rel.startsWith("functions/src/"));
  assert.ok(src.length > 0, "tier-b.js loaded no functions/src file");
  for (const rel of src) assert.equal(classify([rel]).tier, "calendar", rel + " is loaded by tier-b.js but is not a calendar path in diff-risk.js");
});
