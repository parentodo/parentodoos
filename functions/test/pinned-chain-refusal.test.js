"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");

const { chainShiftRequestFields } = require("../src/chain-shift");

const revisions = { t1: "2031-01-01T00:00:00.000Z", t2: "2031-01-01T00:00:00.000Z" };
const pinned = { kind: "pinned", window_start: "2031-02-01", window_end: "2031-02-07" };

test("SR-065 (Q-05): a chain shift with a pinned chainIntent is refused with invalid_chain_intent", () => {
  assert.throws(() => chainShiftRequestFields("t1", pinned, revisions, "chain"), /^Error: invalid_chain_intent$/);
  assert.throws(() => chainShiftRequestFields("t1", pinned, revisions), /^Error: invalid_chain_intent$/);
});

test("a solo pinned shift and a relative chain shift are still accepted", () => {
  assert.deepEqual(chainShiftRequestFields("t1", pinned, { t1: revisions.t1 }, "soloPinned").chain_intent, pinned);
  assert.equal(chainShiftRequestFields("t1", { kind: "relativeOffset", offset: { day: 1 } }, revisions, "chain").mode, "chain");
});
