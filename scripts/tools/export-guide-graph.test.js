// Tests the M-GUIDE graph converter (.agents/skills/formal-guide-generation/export-guide-graph.js) on hand-made TLC
// output in the tuple layout of GuideGraph.tla, and the committed fixtures against their graph.json.
//   node --test scripts/tools/export-guide-graph.test.js
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const zlib = require("node:zlib");
const crypto = require("node:crypto");
const { spawnSync } = require("node:child_process");

const ROOT = path.join(__dirname, "../..");
const CONVERTER = path.join(ROOT, ".agents/skills/formal-guide-generation/export-guide-graph.js");
const FIXTURES = path.join(ROOT, "parentodo-ios/ParentodoTests/Fixtures/FormalGuideGraph");
const { parseHeader, parseState, stateText, enabledActions, convertLines, coverage, PATHS } = require(CONVERTER);
const JAR_SHA = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88";
const SCEN = "create-birth-fresh-current";

const HEADER = [
  "#header", "epoch=2031-01-01", "items1=i1:RA,i2:RB,i3:RC", "items2=i1:RA2,i3:RC,i4:RD",
  "anchors=B:2031-01-20:19,S0:2031-03-01:59,S1:2032-03-01:425",
  "rules=RA/calendar:gregorian,distance:month=1,target:day=31,duration:month=1;RB/calendar:gregorian,distance:month=2,target:-,duration:late",
  "portion=RB",
  "scenarios=" + SCEN + ":create:B:19:current:d1=B/d2=-",
  "families=create:Tap+Drain+Sync+CreateTrigger+UserWrite+Purge+Unsubscribe+DayPasses:complete+shift1d+pin1d:d1:1:6;"
    + "upgrade:Tap+Drain+CreateTrigger+UserWrite+Purge+Unsubscribe+UpgradeCall+UpgradeInterrupted+UpgradeResume+UpgradeRacing+DayPasses:complete+revert+shift1d+shift1m+archive:d1:1+2:5",
  "racing=complete+pin1d+shift1m",
  "flags=Q11Filter:1,ResubRefuse:1,UpgradeSkipsEnded:1,FinalizerRereads:1,InactiveSkip:1,ReanchorOnCreate:1",
  "table=B/RC/0/0/33/42,B/RA/0/1/60/90,B/RA/0/0/59/89",
].join(" ");

// A state as GuideGraph.tla prints it: 32 integers (layout at the top of GuideGraph.tla).
const blank = () => new Array(32).fill(0);
const S0 = Object.assign(blank(), { 30: 19 });
const OP_QUEUED_B = 1 + 4 * 1 + 16 * 1 + 48 * 1; // queued, anchor B, client current, bundle 1
const S1 = Object.assign(blank(), { 17: OP_QUEUED_B, 30: 19 });
const S2 = Object.assign(blank(), { 30: 20 });
const S3 = Object.assign(blank(), { 17: OP_QUEUED_B, 30: 20 }); // tapped after the day passed
const STEP_TAP = ["Tap", "d1", "v1", "current", "B"];
const STEP_DAY = ["DayPasses", "-", "-", "-", "-"];
// TLC prints a long tuple one element per line.
const tuple = (src, step, outcome, shown, dst) =>
  ["<< " + JSON.stringify(SCEN) + ","].concat([...src, ...step.map((s) => JSON.stringify(s)), JSON.stringify(outcome), shown, ...dst]
    .map((value, index, all) => "    " + value + (index === all.length - 1 ? " >>" : ","))).join("\n");
const EDGES = [
  tuple(S0, STEP_TAP, "ok", 7, S1),
  tuple(S0, STEP_DAY, "ok", -1, S2),
  tuple(S2, STEP_TAP, "ok", 7, S3),
];
const logOf = (edges, { generated = edges.length + 1, noError = true, header = HEADER } = {}) => [
  "TLC2 Version 2.19 of 08 August 2024 (rev: 5a47802)",
  "Finished computing initial states: 1 distinct state generated at 2026-11-23 10:20:13.",
  JSON.stringify(header),
  ...edges.flatMap((edge) => edge.split("\n")),
  ...(noError ? ["Model checking completed. No error has been found."] : []),
  generated + " states generated, " + (generated - 1) + " distinct states found, 0 states left on queue.",
];
const convert = (lines) => convertLines(lines);

test("stateText reads every field and refuses a value outside its code", () => {
  const todo = [1 + 16 * 1 + 384 * 1 + 768 * 1 + 3072, 59 + 1024 * 89, 1 + 64 * (1 + 6 * 1 + 18 * 1 + 1152 * 1), 0];
  const state = Object.assign(blank(), { 0: todo[0], 1: todo[1], 2: todo[2], 3: todo[3], 16: 1 + 3 * 1 + 12 * 1, 19: 1 + 3 + 12 * 1, 30: 19, 31: 1 });
  assert.equal(stateText(state), "a,B,1,- p,59,89,-,r1:0,RA,1,t,c,1,1 x x x - - a,B,1 n,-,- - 19 m,-");
  const parsed = parseState(stateText(state));
  assert.deepEqual(parsed.todos.i1.off, [1, 0]);
  assert.equal(parsed.todos.i1.trig, true);
  assert.throws(() => stateText(Object.assign(blank(), { 1: 5 })), /absent Todo carries fields/);
  assert.throws(() => stateText(Object.assign(blank(), { 0: 1 + 16 * 2 + 768 + 3072, 2: 1 + 64 })), /intent out of contract/);
  assert.throws(() => stateText(Object.assign(blank(), { 17: 3 * 144 })), /op out of contract|absent op/);
  assert.throws(() => stateText(blank().slice(1)), /state out of contract/);
});

test("parseHeader gives the rules in schedule_rule shape, the scenarios and the Table sorted", () => {
  const header = parseHeader(HEADER);
  assert.deepEqual(header.rules.RA, { calendar: "gregorian", distance: { month: 1 }, target: { day: 31 }, window_duration: { month: 1 } });
  assert.deepEqual(header.rules.RB, { calendar: "gregorian", distance: { month: 2 }, target: null, window_duration: "late" });
  assert.deepEqual(header.scenarios[SCEN], { family: "create", anchor: "B", today: 19, client: "current", tapAnchors: { d1: ["B"] } });
  assert.deepEqual(header.table, ["B RA 0 0 59 89", "B RA 0 1 60 90", "B RC 0 0 33 42"]);
  assert.throws(() => parseHeader(HEADER.replace("B:2031-01-20:19", "B:2031-01-20:20")), /anchor B day out of contract/);
});

test("enabledActions mirrors the guards, including the refused upgrade of an unsubscribed subscription", () => {
  const header = parseHeader(HEADER.replace(SCEN + ":create:B:19:current:d1=B/d2=-", SCEN + ":create:B:19:current:d1=B/d2=-;up:upgrade:B:19:current:d1=B/d2=-"));
  assert.deepEqual(enabledActions(header, SCEN, parseState(stateText(S0))), ["DayPasses - - - -", "Tap d1 v1 current B"]);
  assert.deepEqual(enabledActions(header, SCEN, parseState(stateText(S1))), ["DayPasses - - - -", "Drain d1 - - B"]);
  const unsubscribed = Object.assign(blank(), { 16: 2 + 3 * 1 + 12 * 1, 30: 50 });
  assert.deepEqual(enabledActions(header, "up", parseState(stateText(unsubscribed))),
    ["Tap d1 v1 current B", "Tap d1 v2 current B", "UpgradeCall - - - -"]);
});

test("a small graph converts: every edge, the shown count and sorted tables", async () => {
  const graph = await convert(logOf(EDGES));
  assert.equal(graph.counts.states, 4);
  assert.equal(graph.counts.sources, 2);
  assert.equal(graph.counts.edges, 3);
  assert.deepEqual(graph.counts.actions, { DayPasses: 1, Tap: 2 });
  assert.deepEqual(graph.tlc, { initial: 1, generated: 4, distinct: 3 });
  const states = graph.statesText.trim().split("\n");
  assert.deepEqual(states, [...states].sort());
  const id = (s) => states.indexOf(SCEN + "|" + stateText(s));
  assert.deepEqual(graph.edgesText.trim().split("\n"), [
    id(S0) + " DayPasses - - - - ok - " + id(S2),
    id(S0) + " Tap d1 v1 current B ok 123 " + id(S1),
    id(S2) + " Tap d1 v1 current B ok 123 " + id(S3),
  ].sort((a, b) => Number(a.split(" ")[0]) - Number(b.split(" ")[0]) || (a < b ? -1 : 1)));
  assert.equal(graph.paths["tap.firstAdd"], 2);
});

test("the output bytes do not depend on tuple order or repeated tuples", () => {
  const dirs = [0, 1].map(() => fs.mkdtempSync(path.join(os.tmpdir(), "guide-graph-test-")));
  const shuffled = [EDGES[2], EDGES[0], EDGES[2], EDGES[1]];
  try {
    for (const [dir, edges] of [[dirs[0], EDGES], [dirs[1], shuffled]]) {
      const log = path.join(dir, "tlc.log");
      fs.writeFileSync(log, logOf(edges).join("\n") + "\n");
      const run = spawnSync(process.execPath, [CONVERTER, log, path.join(dir, "out"), "create", JAR_SHA], { encoding: "utf8" });
      assert.equal(run.status, 0, run.stderr);
      assert.match(run.stdout, /^EXPORT create: \d+ transitions, 3 edges from 2 source states, 4 states/);
    }
    const names = fs.readdirSync(path.join(dirs[0], "out")).sort();
    assert.deepEqual(names, ["edges.txt.deflate", "graph.json", "states.txt.deflate"]);
    for (const name of ["edges.txt.deflate", "states.txt.deflate"]) {
      assert.ok(fs.readFileSync(path.join(dirs[0], "out", name)).equals(fs.readFileSync(path.join(dirs[1], "out", name))), name);
    }
    const graph = JSON.parse(fs.readFileSync(path.join(dirs[0], "out", "graph.json"), "utf8"));
    const edges = zlib.inflateRawSync(fs.readFileSync(path.join(dirs[0], "out", "edges.txt.deflate"))).toString();
    assert.equal(graph.sha256.edges, crypto.createHash("sha256").update(edges).digest("hex"));
    assert.equal(graph.cfg, "create.cfg");
  } finally {
    for (const dir of dirs) fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a missing edge fails the export (enabled-action check)", async () => {
  await assert.rejects(convert(logOf([EDGES[0], EDGES[2]])), /lacks \["DayPasses - - - -"\]/);
});

test("an edge the guards do not enable fails the export", async () => {
  const sync = tuple(S0, ["Sync", "d1", "-", "-", "-"], "ok", -1, S0);
  await assert.rejects(convert(logOf([...EDGES, sync])), /has extra \["Sync d1 - - -"\]/);
});

test("one step from one state with two results fails the export", async () => {
  await assert.rejects(convert(logOf([...EDGES, tuple(S0, STEP_TAP, "ok", 3, S1)])), /two outcomes for one step from one state/);
  await assert.rejects(convert(logOf([...EDGES, tuple(S0, STEP_TAP, "ok", 7, S3)])), /two outcomes for one step from one state/);
});

test("a refused step that changes more than its op and alerts fails the export", async () => {
  await assert.rejects(convert(logOf([...EDGES, tuple(S0, STEP_TAP, "anchor_mismatch", -1, S2)])), /a refused step changed the state/);
  await assert.rejects(convert(logOf([tuple(S0, ["UpgradeCall", "-", "-", "-", "-"], "subscription_inactive", -1, S2)])), /a refused step changed the state/);
});

test("a superseded resume that writes fails the export, a superseded call that stages does not trip the refusal check", async () => {
  const resume = ["UpgradeResume", "-", "-", "-", "-"];
  await assert.rejects(convert(logOf([tuple(S0, resume, "guide_upgrade_superseded", -1, S2)])), /a refused step changed the state/);
  await assert.rejects(convert(logOf([tuple(S0, ["UpgradeCall", "-", "-", "-", "-"], "guide_upgrade_superseded", -1, S2)])),
    (error) => !/a refused step changed the state/.test(error.message));
});

test("an outcome or a shown value outside the contract fails the export", async () => {
  await assert.rejects(convert(logOf([tuple(S0, STEP_TAP, "accepted", 7, S1)])), /outcome out of contract/);
  await assert.rejects(convert(logOf([tuple(S0, STEP_DAY, "ok", 7, S2)])), /shown out of contract/);
  await assert.rejects(convert(logOf([tuple(S0, STEP_TAP, "ok", -1, S1)])), /shown out of contract/);
});

test("a tuple count that differs from TLC's transitions, a TLC error or a day outside 2031-2033 fails", async () => {
  await assert.rejects(convert(logOf(EDGES, { generated: 5 })), /printed 3 edge tuples for 4 generated transitions/);
  await assert.rejects(convert(logOf(EDGES, { noError: false })), /No error has been found/);
  const far = Object.assign(blank(), { 30: 1100 });
  await assert.rejects(convert(logOf([tuple(far, STEP_DAY, "ok", -1, far)])), /day 1100 outside 2031-2033/);
});

test("coverage names every code path no cfg reaches", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "guide-graph-cov-"));
  try {
    for (const cfg of ["create", "resub", "upgrade"]) {
      const paths = Object.fromEntries(PATHS.map(([id]) => [id, id === "user.revert" ? 0 : 1]));
      fs.mkdirSync(path.join(dir, cfg));
      fs.writeFileSync(path.join(dir, cfg, "graph.json"), JSON.stringify({ cfg: cfg + ".cfg", paths }));
    }
    assert.deepEqual(coverage(dir).missing, ["user.revert"]);
    const run = spawnSync(process.execPath, [CONVERTER, "--coverage", dir], { encoding: "utf8" });
    assert.equal(run.status, 1);
    assert.match(run.stderr, /no edge reaches user.revert/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("the CLI refuses a call without a known cfg or a jar sha256", () => {
  for (const args of [["tlc.log", "out", "create"], ["tlc.log", "out", "codetoday", JAR_SHA]]) {
    const run = spawnSync(process.execPath, [CONVERTER, ...args], { encoding: "utf8" });
    assert.equal(run.status, 1);
    assert.match(run.stderr, /usage: export-guide-graph.js/);
  }
});

test("the committed fixtures match their graph.json and reach every code path", () => {
  for (const cfg of ["create", "resub", "upgrade"]) {
    const dir = path.join(FIXTURES, cfg);
    const graph = JSON.parse(fs.readFileSync(path.join(dir, "graph.json"), "utf8"));
    for (const table of ["states", "edges"]) {
      const text = zlib.inflateRawSync(fs.readFileSync(path.join(dir, table + ".txt.deflate"))).toString();
      assert.equal(crypto.createHash("sha256").update(text).digest("hex"), graph.sha256[table], cfg + " " + table);
      assert.equal(text.split("\n").length - 1, graph.counts[table], cfg + " " + table + " count");
    }
    assert.equal(graph.tla2toolsSha256, JAR_SHA);
    assert.equal(graph.counts.transitions, graph.tlc.generated - graph.tlc.initial);
  }
  assert.deepEqual(coverage(FIXTURES).missing, []);
});
