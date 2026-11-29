// Tests the sync-graph converter (.agents/skills/formal-sync-scheduler/export-sync-graph.js) on hand-made TLC output:
// a 5-state graph where one chain shift is sent once, refused as stale, and its reply may be lost, plus a 4-state
// diamond for the witness tie-break. Each negative case breaks one export check and expects the converter to stop.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const zlib = require("node:zlib");
const { spawnSync } = require("node:child_process");

const CONVERTER = path.join(__dirname, "../../.agents/skills/formal-sync-scheduler/export-sync-graph.js");
const { parseTlc, canonical, enabledActions, convertLines } = require(CONVERTER);
const JAR_SHA = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88";

// JS value -> TLC ToString text (arrays as tuples, objects as records).
function tlc(value) {
  if (Array.isArray(value)) return "<<" + value.map(tlc).join(", ") + ">>";
  if (value && typeof value === "object") return "[" + Object.entries(value).map(([k, v]) => k + " |-> " + tlc(v)).join(", ") + "]";
  if (typeof value === "string") return JSON.stringify(value);
  if (typeof value === "boolean") return value ? "TRUE" : "FALSE";
  return String(value);
}
const line = (...parts) => JSON.stringify(parts.join(" ## "));
const clone = (value) => JSON.parse(JSON.stringify(value));

const HEADER = {
  scenario: "ShiftOnly", fix: [], todos: { t1: 1, t2: 2 }, devices: { d1: "u1" },
  script: { d1: [{ todo: "t1", kind: "chain", delta: 1 }] },
  initStart: { t1: -1, t2: 5 }, initStatus: { t1: "pending", t2: "pending" }, today0: 0,
  budgets: { loss: 1, ackFail: 0, restart: 0, day: 0, rewrite: 0, deact: 0, offline: 0 },
};
const NO_SLOT = { out: "none", op: 0, rows: [], tok: [], ph: "none", ack: "none" };
const row = (start, rev) => ({ start, status: "pending", rev });
const rows = { t1: row(-1, 1), t2: row(5, 1) };

// S0: the user's chain shift (op 1) is queued on the server and its direct call is about to be sent, but the server
// already holds revision 1 for both Todos while the op expects 0, so the server refuses it as stale.
const S0 = {
  srv: { t1: { start: -1, status: "pending", rev: 1, tok: 0, missed: 0 }, t2: { start: 5, status: "pending", rev: 1, tok: 0, missed: 0 } },
  rev: 1, today: 0, active: ["u1"],
  srvOps: [{ st: "queued", code: "" }],
  receipt: [{ out: "none", rows: [] }],
  ops: [{ todo: "t1", kind: "chain", ids: ["t1", "t2"], dev: "d1", exp: { t1: 0, t2: 0 }, delta: 1, cur: "pending" }],
  nextOp: 2, online: { d1: true }, pc: { d1: 2 },
  auth: { d1: rows }, view: { d1: { t1: row(0, 1), t2: row(6, 1) } },
  lin: { d1: { t1: [], t2: [] } }, own: { d1: { t1: 1, t2: 1 } }, pend: { d1: [] },
  cacheOps: { d1: ["queued"] }, base: { d1: false }, reported: { d1: [] },
  direct: { d1: { ...NO_SLOT, op: 1, ph: "call" } },
  drain: { d1: { slot: NO_SLOT, run: false, again: false, conf: [], loaded: false, list: [] } },
  sched: { d1: 0 }, retry: { d1: false },
  used: { loss: 0, ackFail: 0, restart: 0, day: 0, rewrite: 0, deact: 0, offline: 0 },
};
const STALE = "400 failed-precondition stale_updated_at";
const refusedSlot = { d1: { ...S0.direct.d1, ph: "store", out: "stale" } };
const lostSlot = { d1: { ...S0.direct.d1, ph: "store", out: "network" } };
const rolledBack = { d1: { t1: row(-1, 1), t2: row(5, 1) } };
const S1 = { ...clone(S0), direct: refusedSlot };
const S2 = { ...clone(S0), direct: lostSlot, used: { ...S0.used, loss: 1 } };
const S3 = { ...clone(S1), direct: { d1: NO_SLOT }, view: rolledBack, own: { d1: { t1: 0, t2: 0 } } };
const S4 = { ...clone(S2), direct: { d1: NO_SLOT }, view: rolledBack, own: { d1: { t1: 0, t2: 0 } } };
const STORE = { direct: { d1: NO_SLOT }, view: rolledBack, own: { d1: { t1: 0, t2: 0 } } };

// One block per source: its S line, then its edges.
const BLOCKS = [
  [line("S", tlc(S0)),
    line("E", "Send d1 direct keep", STALE, tlc({ direct: refusedSlot })),
    line("E", "Send d1 direct lose", STALE, tlc({ direct: lostSlot, used: S2.used }))],
  [line("S", tlc(S1)), line("E", "StoreResult d1 - -", "-", tlc(STORE))],
  [line("S", tlc(S2)), line("E", "StoreResult d1 - -", "-", tlc(STORE))],
  [line("S", tlc(S3))],
  [line("S", tlc(S4))],
];
const logOf = (blocks, header = HEADER, init = S0) => [
  "TLC2 Version 2.19 (this line and other unquoted lines are ignored)",
  line("H", tlc(header)), line("I", tlc(init)), ...blocks.flat(),
  "Model checking completed. No error has been found.",
];
const convert = (lines) => convertLines(lines);
const idOf = (graph, state) => graph.statesText.split("\n").indexOf(canonical(parseTlc(tlc(state))));

test("parseTlc reads records, tuples, sets, empty functions, negatives, strings and booleans", () => {
  assert.deepEqual(parseTlc('[a |-> <<1, -2>>, b |-> {"x", "y"}, c |-> << >>, d |-> <<>>, e |-> "q\\"r", f |-> TRUE, g |-> []]'),
    { a: [1, -2], b: ["x", "y"], c: [], d: [], e: 'q"r', f: true, g: {} });
  assert.throws(() => parseTlc("(1 :> 2 @@ 3 :> 4)"), /out of contract/);
  assert.throws(() => parseTlc("<<1, 2>> 3"), /trailing/);
});

test("enabledActions mirrors the guards: a call slot online offers keep and, under the loss budget, lose", () => {
  assert.deepEqual(enabledActions(HEADER, S0), ["Send d1 direct keep", "Send d1 direct lose"]);
  assert.deepEqual(enabledActions(HEADER, S2), ["StoreResult d1 - -"]);
  assert.deepEqual(enabledActions(HEADER, { ...S0, online: { d1: false } }), ["GoOnline d1 - -", "Send d1 direct -"]);
  assert.deepEqual(enabledActions(HEADER, S3), []);
});

test("the 5-state graph converts: every edge, the wire outcomes and the witness paths", async () => {
  const graph = await convert(logOf(BLOCKS));
  assert.equal(graph.counts.states, 5);
  assert.equal(graph.counts.edges, 4);
  assert.equal(graph.counts.maxDepth, 2);
  assert.deepEqual(graph.counts.actions, { Send: 2, StoreResult: 2 });
  assert.deepEqual(graph.counts.outcomes, { [STALE]: 2 });
  const [s0, s1, s2, s3, s4] = [S0, S1, S2, S3, S4].map((state) => idOf(graph, state));
  assert.equal(graph.init, s0);
  assert.deepEqual(new Set(graph.edgesText.trim().split("\n")), new Set([
    s0 + "|Send d1 direct keep|" + STALE + "|" + s1,
    s0 + "|Send d1 direct lose|" + STALE + "|" + s2,
    s1 + "|StoreResult d1 - -|-|" + s3,
    s2 + "|StoreResult d1 - -|-|" + s4,
  ]));
  const witness = graph.witnessText.trim().split("\n");
  assert.equal(witness[s0], "0|-|-");
  assert.equal(witness[s1], "1|" + s0 + "|Send d1 direct keep");
  assert.equal(witness[s2], "1|" + s0 + "|Send d1 direct lose");
  assert.equal(witness[s3], "2|" + s1 + "|StoreResult d1 - -");
  assert.equal(witness[s4], "2|" + s2 + "|StoreResult d1 - -");
});

test("the output bytes do not depend on line order or repeated lines", async () => {
  const dirs = [0, 1].map(() => fs.mkdtempSync(path.join(os.tmpdir(), "sync-graph-test-")));
  const shuffled = [BLOCKS[4], BLOCKS[2], [...BLOCKS[0], BLOCKS[0][1]], BLOCKS[3], BLOCKS[1], BLOCKS[2]];
  try {
    for (const [dir, blocks] of [[dirs[0], BLOCKS], [dirs[1], shuffled]]) {
      const log = path.join(dir, "tlc.log");
      fs.writeFileSync(log, logOf(blocks).join("\n") + "\n");
      const run = spawnSync(process.execPath, [CONVERTER, log, path.join(dir, "out"), JAR_SHA, "landed/ShiftOnly.cfg"], { encoding: "utf8" });
      assert.equal(run.status, 0, run.stderr);
      assert.match(run.stdout, /^EXPORT ShiftOnly: \d+ edge lines, 4 edges, 5 states, depth 2/);
    }
    const names = fs.readdirSync(path.join(dirs[0], "out")).sort();
    assert.deepEqual(names, ["edges.txt.deflate", "graph.json", "states.txt.deflate", "witness.txt.deflate"]);
    for (const name of names) {
      assert.ok(fs.readFileSync(path.join(dirs[0], "out", name)).equals(fs.readFileSync(path.join(dirs[1], "out", name))), name);
    }
    const graphJson = JSON.parse(fs.readFileSync(path.join(dirs[0], "out", "graph.json"), "utf8"));
    const edges = zlib.inflateRawSync(fs.readFileSync(path.join(dirs[0], "out", "edges.txt.deflate"))).toString();
    assert.equal(graphJson.sha256.edges, require("node:crypto").createHash("sha256").update(edges).digest("hex"));
    assert.equal(graphJson.cfg, "landed/ShiftOnly.cfg");
  } finally {
    for (const dir of dirs) fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a missing edge fails the export (enabled-action check)", async () => {
  const blocks = clone(BLOCKS);
  blocks[0].splice(2, 1);
  await assert.rejects(convert(logOf(blocks)), /lacks or has extra edges: missing \[Send d1 direct lose\], extra \[\]/);
});

test("an edge the guards do not enable fails the export", async () => {
  const blocks = clone(BLOCKS);
  blocks[3].push(line("E", "DayPasses - - -", "-", tlc({ today: 1 })));
  await assert.rejects(convert(logOf(blocks)), /extra \[DayPasses - - -\]/);
});

test("a refused Send that changes more than its slot and the loss counter fails the export", async () => {
  const blocks = clone(BLOCKS);
  const moved = { ...S0.srv, t1: { ...S0.srv.t1, start: 0, rev: 2 } };
  blocks[0][1] = line("E", "Send d1 direct keep", STALE, tlc({ direct: refusedSlot, srv: moved }));
  await assert.rejects(convert(logOf(blocks)), /a refused Send changed srv/);
  blocks[0][1] = line("E", "Send d1 direct keep", STALE, tlc({ direct: refusedSlot, used: { ...S0.used, day: 1 } }));
  await assert.rejects(convert(logOf(blocks)), /a refused Send changed used/);
});

test("one step from one state with two outcomes or two successors fails the export", async () => {
  const blocks = clone(BLOCKS);
  blocks[0].push(line("E", "Send d1 direct keep", "400 failed-precondition target_not_pending", tlc({ direct: refusedSlot })));
  await assert.rejects(convert(logOf(blocks)), /two outcomes for one step from one state/);
});

test("an outcome outside the wire contract fails the export", async () => {
  const blocks = clone(BLOCKS);
  blocks[0][1] = line("E", "Send d1 direct keep", "400 failed-precondition something_else", tlc({ direct: refusedSlot }));
  await assert.rejects(convert(logOf(blocks)), /outcome out of contract/);
  blocks[0][1] = line("E", "Send d1 direct keep", STALE, tlc({ direct: refusedSlot }));
  blocks[1][1] = line("E", "StoreResult d1 - -", "ok", tlc(STORE));
  await assert.rejects(convert(logOf(blocks)), /outcome out of contract: StoreResult/);
});

test("a successor TLC never explored, or a state no path reaches, fails the export", async () => {
  await assert.rejects(convert(logOf(BLOCKS.slice(0, 4))), /was never a source/);
  const island = { ...clone(S4), today: 3 };
  await assert.rejects(convert(logOf([...BLOCKS, [line("S", tlc(island))]])), /is not reachable from the initial state/);
});

test("a witness tie goes to the smallest (parent, step)", async () => {
  const header = { ...HEADER, scenario: "Diamond", devices: {}, script: {}, todos: { t1: 1 },
    budgets: { ...HEADER.budgets, loss: 0, day: 1, rewrite: 1 } };
  const base = { srv: { t1: { start: 0, status: "pending", rev: 0, tok: 0, missed: 0 } }, rev: 0, today: 0, active: [],
    srvOps: [], receipt: [], ops: [], nextOp: 1, online: [], pc: [], auth: [], view: [], lin: [], own: [], pend: [],
    cacheOps: [], base: [], reported: [], direct: [], drain: [], sched: [], retry: [], used: { ...S0.used } };
  const day = { today: 1, used: { ...base.used, day: 1 } };
  const rewritten = { srv: { t1: { ...base.srv.t1, start: 1, rev: 1 } }, rev: 1 };
  const a = { ...base, ...day };
  const b = { ...base, ...rewritten, used: { ...base.used, rewrite: 1 } };
  const c = { ...base, ...rewritten, today: 1, used: { ...base.used, day: 1, rewrite: 1 } };
  const blocks = [
    [line("S", tlc(base)), line("E", "DayPasses - - -", "-", tlc(day)),
      line("E", "ServerRewrite t1 - -", "-", tlc({ ...rewritten, used: b.used }))],
    [line("S", tlc(a)), line("E", "ServerRewrite t1 - -", "-", tlc({ ...rewritten, used: c.used }))],
    [line("S", tlc(b)), line("E", "DayPasses - - -", "-", tlc({ today: 1, used: c.used }))],
    [line("S", tlc(c))],
  ];
  const graph = await convert(logOf(blocks, header, base));
  const [ia, ib, ic] = [a, b, c].map((state) => idOf(graph, state));
  const parent = Math.min(ia, ib);
  const step = parent === ia ? "ServerRewrite t1 - -" : "DayPasses - - -";
  assert.equal(graph.witnessText.trim().split("\n")[ic], "2|" + parent + "|" + step);
});

test("the CLI refuses a call without a jar sha256", () => {
  const run = spawnSync(process.execPath, [CONVERTER, "tlc.log", "out"], { encoding: "utf8" });
  assert.equal(run.status, 1);
  assert.match(run.stderr, /usage: export-sync-graph.js/);
});

test("the CLI refuses a cfg that is not landed/<scenario>.cfg", () => {
  for (const cfg of [undefined, "ShiftOnly.cfg", "landed/out", "landed/../ShiftOnly.cfg"]) {
    const args = [CONVERTER, "tlc.log", "out", JAR_SHA, ...(cfg === undefined ? [] : [cfg])];
    const run = spawnSync(process.execPath, args, { encoding: "utf8" });
    assert.equal(run.status, 1, String(cfg));
    assert.match(run.stderr, /usage: export-sync-graph.js/, String(cfg));
  }
});
