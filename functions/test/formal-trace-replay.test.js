// Replays every formal trace (TLC-generated and hand-written seeds) through the real server shift path and
// compares the whole Todo state after every step. Contract: the "formal trace file" section of the lane brief
// (version 1, model FuzzyDateScheduler). A step the server refuses must leave the state unchanged.
//
// Shift steps run commitChainShift (src/chain-shift.js) end to end: the candidate query (same subscription,
// same subject, pending only), sortChainCandidates, selectShiftScope and planChainShiftCommit with the server's
// own today (earliestCivilToday). Firestore is an in-memory stand-in injected through adapter-core.dbFor; no
// emulator. Only that I/O seam is replaced.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const { civilNoon } = require("../src/lifecycle-dates");
const {
  FAMILY, UNSUPPORTED_ALLOWLIST, ERROR_CODES, normalizeTraceTodo, todoToServer, byId, seedDocs, currentState, runShift,
  stepDifferences,
} = require("./formal-replay-harness");

const TRACE_ROOT = path.join(__dirname, "..", "..", "parentodo-ios", "ParentodoTests", "Fixtures", "FormalTraces");
const TRACE_DIRS = ["tlc", "seed"];

// Every function functions/index.js exports, with why it is not a Complete or Revert path. UNSUPPORTED_ALLOWLIST
// (formal-replay-harness.js) holds only while this is true, so a new export fails the replay until someone classifies it.
const NOT_COMPLETE_OR_REVERT = {
  commitChainShift: "the shift path this replay drives",
  resolveCustomTodoWindow: "resolves a new custom Todo's window; writes no status",
  archiveTodo: "pending, done or skipped to archived",
  restoreTodo: "archived back to its previous status: archive lifecycle, not the model's Revert",
  hardDeleteExpiredTodo: "deletes an expired archived Todo",
  upgradeGuide: "hides or archives Guide Todos on a Guide upgrade",
  unsubscribeGuide: "hides the subscription's Todos",
  archiveMember: "archives a member and cascades archived to its Todos",
  restoreMember: "restores a member's Todos to their previous status",
  createFamilyInvite: "invites; no Todo write",
  lookupFamilyInvite: "invites; no Todo write",
  acceptJoinFamily: "invites; no Todo write",
  purgeExpiredArchivedTodos: "deletes expired archived Todos",
  purgeExpiredTerminalOperations: "deletes operation receipts",
  purgeExpiredDeletedFamilies: "deletes families",
  resumePendingAnchorRecalculations: "moves windows after an anchor change; writes no status",
  purgeExpiredAnchorRecalculations: "deletes anchor recalculation records",
  onTodoCreatedParentodoDev: "notification trigger",
  onTodoCreatedParentodoProd: "notification trigger",
  onTodoCreatedEmulator: "notification trigger",
  onMemberUpdatedParentodoDev: "member cascade trigger: archive and restore",
  onMemberUpdatedParentodoProd: "member cascade trigger: archive and restore",
  onMemberUpdatedEmulator: "member cascade trigger: archive and restore",
  onMemberDeletedParentodoDev: "member delete cascade",
  onMemberDeletedParentodoProd: "member delete cascade",
  onMemberDeletedEmulator: "member delete cascade",
  onGuideUpdatedParentodoDev: "Guide upgrade trigger",
  onGuideUpdatedParentodoProd: "Guide upgrade trigger",
};

// Steps where the real code differs from the contract, as "<trace>#<step>": { reason, differs }. differs lists
// exactly what differs: "outcome:<actual>" (accepted vs refused; <actual> is "accepted" or the server's refusal
// code), "error:<code>" (another refusal code), or "<todo id>.<field>".
// The replay asserts the step still differs in exactly that way (so a fix, or a different failure, shows up as a
// failure), then stops that trace.
// Owner decisions of 2026-11-22 the model states and the server does not do yet (catalog
// docs/policies/domain/schedule-shift-rules.md, "코드 미반영"). A code lane that implements one deletes its entries.
const PINNED_CHAIN = "SR-065 (Q-05): the server must refuse a pinned chain request with invalid_chain_intent; "
  + "chainShiftRequestFields still accepts it";
const CLIENT_TODAY = "SR-006 (Q-03): a shift carries the client's civil today; the server must refuse one more than a day "
  + "from its date (today_out_of_range) and check the past floor with the client today; it has no today field and "
  + "checks with its own date";

const KNOWN_DIFFERENCES = {
  "tlc/tlc-000325e3cddbf71c.json#0": { reason: PINNED_CHAIN, differs: ["error:window_end_before_today"] },
  "tlc/tlc-001767f240a5c91d.json#3": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-00296090f40a8621.json#1": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-003203747a2702fd.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-003898e6856cd10c.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-003b083524dc8bd8.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-00465d63fd39df76.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-0048bc2657a08f51.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-005d4d2cc85798ed.json#1": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-009a50f98466afd2.json#3": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-00a49376ebde773d.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-00a5955af762e72a.json#1": { reason: CLIENT_TODAY, differs: ["error:target_not_pending"] },
  "tlc/tlc-00b46a420eb7ce5d.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-00b8724e7cb906c9.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-00e1f6a3b9b6dde8.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-00f6629706f87ab8.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-00ff40e0763821e5.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-010487b80fb56823.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-0132cc5d4ac35592.json#1": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-017f5c531fa0ea8e.json#2": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-01903b9c18475ac0.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-01946183583965d4.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-01a54d20af1817f7.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-01dc97d5a46a1623.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-01e694937c05519f.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-024fc6a852717aa9.json#2": { reason: CLIENT_TODAY, differs: ["error:target_not_pending"] },
  "tlc/tlc-02aed168ac3a24e6.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-02b2d3e4afaed7d1.json#1": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-02d95fdd3b295f72.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-02e19a9fef3bf452.json#3": { reason: PINNED_CHAIN, differs: ["error:target_not_pending"] },
  "tlc/tlc-02ecb21b4c234286.json#1": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-02fc93541747c729.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-02fd43047f4c5a9f.json#2": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-031231a72d507900.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-034fa4d476eb5748.json#2": { reason: PINNED_CHAIN, differs: ["error:target_not_pending"] },
  "tlc/tlc-03826263f3a8dbc6.json#3": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-038998ba3fbd2d90.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-03a5c74dfed6dcee.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-03b27a9028496052.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-03c16b6502db78a9.json#2": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-03fbc7a7d97bc673.json#2": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-048329ddbe4c0c32.json#3": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-04896ad35de9cc1b.json#1": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-04b621708a0bf254.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-04cd231dcafd0412.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-04ce9449fa464c90.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-050978aeabb69fc3.json#1": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-053c3d405a5ea11e.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-058cb84b01e2b9af.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-05b5b7e0e02ef6e8.json#1": { reason: PINNED_CHAIN, differs: ["error:target_not_pending"] },
  "tlc/tlc-05d15b662bc64384.json#1": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-05d2377f5db036d1.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-05dbdc128214017e.json#3": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-05f12c4476d1d7f4.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-064900cae3947011.json#0": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-06dad8c94da726af.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-072d422c0756e968.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-08e9527d5ff09675.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-08f43fd1272811c9.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-095077d1b404b1eb.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-097d60f73868dc2a.json#2": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-09c6abc998e406f4.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-0a0116ad106b3193.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0a0919874c6677d2.json#1": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0a7a35a4392e5586.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0a7e20556d0596c2.json#0": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-0ac022d2f0767f62.json#0": { reason: CLIENT_TODAY, differs: ["error:window_end_before_today"] },
  "tlc/tlc-0acbec642a393daf.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0b5e358caae2c3ce.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-0bccadd3546b178f.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0e640ffbcfc6ce61.json#1": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-0e8d22160b098386.json#0": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-0f105f55f9a27789.json#0": { reason: CLIENT_TODAY, differs: ["outcome:window_end_before_today"] },
  "tlc/tlc-11185b7ab41ddbea.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
  "tlc/tlc-12647ac00efab581.json#2": { reason: CLIENT_TODAY, differs: ["outcome:accepted"] },
  "tlc/tlc-13e41fbe53e66896.json#0": { reason: PINNED_CHAIN, differs: ["outcome:accepted"] },
};

function checkStep(trace, docs, step, outcome, before) {
  const label = `${step.action} ${step.target}${step.delta === undefined ? "" : ` delta ${step.delta}`}`;
  if (step.expect.ok === false) {
    assert.equal(outcome.ok, false, `${label}: expected a refusal${step.expect.error ? ` (${step.expect.error})` : ""}, the server accepted it`);
    if (step.expect.error) {
      assert.equal(ERROR_CODES[outcome.code] ?? `unmapped:${outcome.code}`, step.expect.error, `${label}: refusal code`);
    }
    assert.deepEqual(currentState(trace, docs), before, `${label}: a refused step changed the state`);
    return;
  }
  assert.equal(outcome.ok, true, `${label}: the server refused it with ${outcome.code}`);
  assert.deepEqual(currentState(trace, docs), step.expect.todos.map(normalizeTraceTodo).sort(byId), `${label}: state after the step`);
}

async function replay(t, relativeName, trace, knownDifferences = KNOWN_DIFFERENCES) {
  const docs = seedDocs(trace);
  for (const [index, step] of trace.steps.entries()) {
    const key = `${relativeName}#${index}`;
    const before = currentState(trace, docs);
    if (!["ShiftSolo", "ShiftChain"].includes(step.action)) {
      if (!UNSUPPORTED_ALLOWLIST[step.action]) assert.fail(`UNSUPPORTED ${step.action} at ${key}`);
      if (step.expect.ok === false) {
        t.diagnostic(`${key} ${step.action} refused by the contract (${step.expect.error}), not verified on the server `
          + `(${UNSUPPORTED_ALLOWLIST[step.action]}); state kept`);
        continue;
      }
      t.diagnostic(`${key} ${step.action} not verified on the server (${UNSUPPORTED_ALLOWLIST[step.action]}); expected state adopted`);
      for (const todo of step.expect.todos) docs.set(`family/${FAMILY}/todos/${todo.id}`, todoToServer(trace.epoch, todo));
      continue;
    }
    const outcome = await runShift(trace, docs, step);
    const known = knownDifferences[key];
    if (known) {
      const found = stepDifferences(trace, docs, step, outcome, before);
      assert.notDeepEqual(found, [], `${key} matches the contract now; remove its KNOWN_DIFFERENCES entry (${known.reason})`);
      assert.deepEqual(found, known.differs, `${key} differs from the contract in another way than its KNOWN_DIFFERENCES entry says (${known.reason})`);
      t.diagnostic(`${key} known difference: ${known.reason}; trace stops here`);
      return;
    }
    checkStep(trace, docs, step, outcome, before);
  }
}

function loadTraces() {
  const traces = [];
  for (const dir of TRACE_DIRS) {
    const full = path.join(TRACE_ROOT, dir);
    if (!fs.existsSync(full)) continue;
    for (const name of fs.readdirSync(full).filter((file) => file.endsWith(".json")).sort()) {
      traces.push({ relativeName: `${dir}/${name}`, trace: JSON.parse(fs.readFileSync(path.join(full, name), "utf8")) });
    }
  }
  return traces;
}

const traces = loadTraces();

test("the trace folders hold the seed-node traces and every trace has the contract header", () => {
  assert.ok(traces.filter(({ relativeName }) => /^seed\/seed-node-.*\.json$/.test(relativeName)).length >= 6);
  for (const { relativeName, trace } of traces) {
    assert.equal(trace.version, 1, relativeName);
    assert.equal(trace.model, "FuzzyDateScheduler", relativeName);
    assert.equal(trace.source, relativeName.startsWith("tlc/") ? "tlc" : "seed", relativeName);
    assert.equal(civilNoon(trace.epoch).getUTCDay(), 1, `${relativeName}: epoch must be a Monday`);
    assert.ok(Number.isInteger(trace.today), relativeName);
  }
});

test("no server entry point completes or reverts a Todo, so the Complete and Revert allowlist still holds", () => {
  const source = fs.readFileSync(path.join(__dirname, "..", "index.js"), "utf8");
  const exported = [...source.matchAll(/^\s*exports\.(\w+)\s*=/gm)].map((match) => match[1]);
  assert.ok(exported.includes("commitChainShift"), "functions/index.js exports no commitChainShift; the export pattern is stale");
  for (const name of exported) {
    assert.ok(NOT_COMPLETE_OR_REVERT[name], `functions/index.js exports ${name}, which NOT_COMPLETE_OR_REVERT does not classify. `
      + "Fix: if it completes or reverts a Todo, replay Complete/Revert through it and remove them from UNSUPPORTED_ALLOWLIST; "
      + "otherwise add it with the reason it does neither");
  }
  for (const name of Object.keys(NOT_COMPLETE_OR_REVERT)) {
    assert.ok(exported.includes(name), `NOT_COMPLETE_OR_REVERT names ${name}, which functions/index.js no longer exports. Fix: delete the entry`);
  }
});

test("every allowlist entry points at a trace step that exists", () => {
  const steps = new Set(traces.flatMap(({ relativeName, trace }) => trace.steps.map((_, index) => `${relativeName}#${index}`)));
  for (const [key, entry] of Object.entries(KNOWN_DIFFERENCES)) {
    assert.ok(steps.has(key), `KNOWN_DIFFERENCES ${key} names no trace step`);
    assert.ok(Array.isArray(entry.differs) && entry.differs.length, `KNOWN_DIFFERENCES ${key} must list what differs`);
  }
});

for (const { relativeName, trace } of traces) {
  test(`replay ${relativeName}`, async (t) => replay(t, relativeName, trace));
}

test("a known difference must still differ, and in exactly the way its entry names", async (t) => {
  const name = "seed/seed-node-custom-past-window.json";
  const { trace } = traces.find(({ relativeName }) => relativeName === name);
  const oldContract = structuredClone(trace);
  oldContract.steps[2].expect.todos[0].intent = { kind: "relativeOffset", days: 1 };
  const entry = (differs) => ({ [`${name}#2`]: { reason: "custom solo relative shift", differs } });

  await replay(t, name, oldContract, entry(["c1.intent"]));
  await assert.rejects(replay(t, name, oldContract, entry(["c1.window"])), /differs from the contract in another way/);
  await assert.rejects(replay(t, name, trace, entry(["c1.intent"])), /matches the contract now/);

  const accepts = structuredClone(trace);
  accepts.steps[0].expect = { ok: true, todos: trace.todos };
  const refusal = (differs) => ({ [`${name}#0`]: { reason: "past-window refusal", differs } });
  await replay(t, name, accepts, refusal(["outcome:window_end_before_today"]));
  await assert.rejects(replay(t, name, accepts, refusal(["outcome:target_not_pending"])), /differs from the contract in another way/);
});
