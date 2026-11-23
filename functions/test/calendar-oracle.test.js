const test = require("node:test");
const assert = require("node:assert/strict");

const L = require("./calendar-oracle/oracle");

// Calendar oracle, Node side, tier A (design-calendar-v2 sections 8, 9, 11.2): the goldens, the full-row operations
// (O4 strict/supported, O5 month selections, O7's UTC-12 rows, O10's range extras), O1-O3 on the TICK days and
// O6 over every day, each against the Python oracle's committed fixtures. Every known difference is in
// calendar-oracle-known.json with today's exact value; a ledgered case fails when it changes either way.
// Tier B (every chunk over 1900-2100): node test/calendar-oracle/tier-b.js.

const ledger = L.ledgerIndex(L.readLedger());
const digests = L.readFixture("digests.json");
const small = L.readFixture("small.json");

function check(family, results, oracle) {
  const problems = L.compareWithLedger(family, results, oracle, ledger[family] || {});
  assert.equal(problems.length, 0, problems.length + " problems:\n" + problems.slice(0, 40).join("\n"));
}

test("the fixtures were generated from today's schedule-shift-rules.md", () => {
  assert.equal(L.docDigestProblem(digests.header), null);
});

test("goldens: the server's value for each golden it can run equals the oracle or its ledger pin", () => {
  const results = {};
  const oracle = {};
  for (const g of L.goldenResults(L.readFixture("goldens.json").goldens)) {
    results[g.id] = g.value;
    oracle[g.id] = g.expected;
  }
  assert.ok(Object.keys(results).length >= 52, "every golden ran");
  check("goldens", results, oracle);
});

for (const op of Object.keys(L.FULL_ROW_OPS)) {
  test(op + ": every row the server computes equals the oracle's row or its group's ledger pin", () => {
    const { got, want, firstDiff, ran } = L.rowGroups(op, small[op]);
    assert.ok(ran > 0, op + " ran rows");
    const problems = L.compareWithLedger("rows", got, want, ledger.rows || {});
    const detail = problems.map((p) => p + "; first row: " + (firstDiff[p.split(" ")[1].replace(/:$/, "")] || "-"));
    assert.equal(problems.length, 0, problems.length + " problems:\n" + detail.slice(0, 40).join("\n"));
  });
}

function tickResults() {
  const sink = L.newSink();
  for (const lab of digests.deltas.all) L.runO1(sink, lab, L.TICK, () => "TICK|O1|" + lab);
  for (const form of ["O2@soloRelative", "O2@chain", "O3@wire", "O3@raw"]) {
    for (const lab of digests.deltas.window) {
      for (const n of digests.tick.lengths) L.runWindow(sink, form, lab, n, L.TICK, (op) => "TICK|" + op + "|" + lab + "|" + n);
    }
  }
  return L.sinkDigests(sink);
}

test("O1-O3 on the TICK days: every chunk equals the oracle's TICK digest or its ledger pin", () => {
  assert.match(digests.tick.days, new RegExp("\\(" + L.TICK.length + " days\\)"));
  const results = tickResults();
  const oracle = {};
  for (const key of Object.keys(results)) oracle[key] = digests.chunks[L.oracleKey(key)];
  for (const [key, value] of Object.entries(digests.chunks)) {
    if (!key.startsWith("TICK|")) continue;
    for (const form of key.includes("|O3|") ? ["@wire", "@raw"] : key.includes("|O2|") ? ["", "@chain"] : [""]) {
      oracle[key + form] = value;
    }
  }
  check("chunks", results, oracle);
});

test("O6 thisWeek and nextWeek for every day 1900-2100 and every first weekday equal the oracle or the ledger", () => {
  const sink = L.newSink();
  for (let fw = 1; fw <= 7; fw += 1) L.runO6(sink, fw);
  const results = L.sinkDigests(sink);
  const oracle = Object.fromEntries(Object.entries(digests.chunks).filter(([k]) => k.startsWith("O6|")));
  check("chunks", results, oracle);
});
