"use strict";
// GUIDE_RULES: scripts/tools/gen-guide-rules.mjs. The bundle passes today, and each planted rule outside the grammar
// (or reaching a known resolver defect) fails --check with a finding that names the file, the line and the fix.
// No commit ever shipped such a rule (the bundle has five commits); the plants are the shapes the M-GUIDE design and
// the owner decisions of 2026-11-22 refuse.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const ROOT = path.resolve(__dirname, "../..");
const TOOL = path.join(__dirname, "gen-guide-rules.mjs");
const BUNDLE = path.join(ROOT, "parentodo-ios/Parentodo/Resources/guides");
const FINDING = /^GUIDE_RULES: .+ at parentodo-ios\/Parentodo\/Resources\/guides\/[\w.]+\.json:\d+\. Fix: .+\.$/;

const run = (...args) => spawnSync(process.execPath, [TOOL, ...args], { encoding: "utf8" });

function plantedBundle(t, file, mutate) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "guide-rules-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const name of fs.readdirSync(BUNDLE)) fs.copyFileSync(path.join(BUNDLE, name), path.join(dir, name));
  const guide = JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"));
  mutate(guide);
  fs.writeFileSync(path.join(dir, file), JSON.stringify(guide, null, 2));
  return dir;
}

test("the app bundle passes --check", () => {
  const result = run("--check");
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /^GUIDE_RULES: ok, \d+ Guides, \d+ rules$/m);
});

const ruleOf = (guide, id) => guide.items.find((item) => item.id === id).schedule_rule;
const PLANTS = [
  ["a school_entry_date Guide without school_system", "kr_grade3_events.json", (g) => { delete g.school_system; }, /no school_system/],
  ["a month target (owner decision: invalid)", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_05").target = { month: 7, day: 20 }; }, /item kr_g3_05: target has month/],
  ["weekOfMonth in a duration (owner decision: refused)", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_01").window_duration = { weekOfMonth: 1 }; }, /item kr_g3_01: window_duration uses weekOfMonth/],
  ["a zero duration", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_01").window_duration = { day: 0 }; }, /window_duration is zero or less/],
  ["a negative duration", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_01").window_duration = { day: -3 }; }, /window_duration has a negative part/],
  ["a calendar other than gregorian", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_01").calendar = "iso8601"; }, /calendar is "iso8601"/],
  ["a weekday target", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_05").target = { weekday: 2 }; }, /target has weekday/],
  ["an unknown rule key", "kr_grade3_events.json", (g) => { ruleOf(g, "kr_g3_01").offset = { day: 1 }; }, /schedule_rule has unknown key "offset"/],
  ["a duplicate item id", "kr_grade3_events.json", (g) => { g.items[1].id = g.items[0].id; }, /item id kr_g3_01 appears twice/],
  ["a birth-kind year+month distance (F1 reachable)", "kr_birth_preparation.json", (g) => { g.items[0].schedule_rule.distance = { year: 1, month: 2 }; }, /reaches finding F1/],
  ["a birth-kind weekOfMonth target (F11 reachable)", "kr_birth_preparation.json", (g) => { g.items[0].schedule_rule.target = { weekOfMonth: 2 }; }, /reaches finding F11/],
  ["a school weekOfMonth target with entry day 5 (F11 reachable)", "kr_grade3_events.json", (g) => { g.school_system.entry_day = 5; }, /item kr_g3_03: .*reaches finding F11/],
];

for (const [name, file, mutate, expected] of PLANTS) {
  test(`--check refuses ${name}`, (t) => {
    const result = run("--check", "--dir", plantedBundle(t, file, mutate));
    assert.equal(result.status, 1, result.stdout + result.stderr);
    const lines = result.stdout.trim().split("\n");
    assert.ok(lines.some((line) => expected.test(line)), result.stdout);
    for (const line of lines) assert.match(line, FINDING);
    assert.ok(lines.every((line) => line.includes(`/${file}:`)), result.stdout);
  });
}

test("--out writes one rule per bundle item with the anchors that reach it", (t) => {
  const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "guide-rules-out-")), "guide-rules.json");
  t.after(() => fs.rmSync(path.dirname(out), { recursive: true, force: true }));
  const result = run("--out", out);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const rules = JSON.parse(fs.readFileSync(out, "utf8"));
  const items = fs.readdirSync(BUNDLE).flatMap((name) => JSON.parse(fs.readFileSync(path.join(BUNDLE, name), "utf8")).items);
  assert.equal(rules.length, items.length);
  const fieldTrip = rules.find((rule) => rule.item_id === "kr_g3_03");
  assert.deepEqual(fieldTrip.reach, { anchor_kind: "school_entry_date", anchor_days: [1], f1_double_clamp: false, f11_week_jump: false });
  assert.deepEqual(fieldTrip.schedule_rule.target, { weekOfMonth: 2 });
  assert.ok(rules.every((rule) => !rule.reach.f1_double_clamp && !rule.reach.f11_week_jump));
});

test("an unknown mode is a usage error, not a pass", () => {
  assert.equal(run().status, 2);
  assert.equal(run("--write").status, 2);
});
