// Replays every formal trace (TLC-generated and hand-written seeds) through the real server shift path and
// compares the whole Todo state after every step. Contract: the "formal trace file" section of the lane brief
// (version 1, model FuzzyDateScheduler). A step the server refuses must leave the state unchanged.
//
// Shift steps run commitChainShift (src/chain-shift.js) end to end: the candidate query (same subscription,
// same subject, pending only), sortChainCandidates, selectShiftScope and planChainShiftCommit with the trace's civil today, which
// the request carries (Q-03). Firestore is an in-memory stand-in injected through adapter-core.dbFor; no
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
  deleteAccount: "account deletion: archives the leaving parent's Todos through the member archive cascade",
  sweepAccountDeletions: "account deletion: finishes deletions; archives through the member archive cascade",
  purgeExpiredArchivedTodos: "deletes expired archived Todos",
  purgeExpiredTerminalOperations: "deletes operation receipts",
  purgeExpiredDeletedFamilies: "deletes families",
  purgeExpiredInvites: "deletes expired invites and their short codes; no Todo write",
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
// Owner decisions the model states and the server does not do yet (catalog docs/policies/domain/schedule-shift-rules.md,
// "코드 미반영") get an entry here. A code lane that implements one deletes its entries. None is open now.
const KNOWN_DIFFERENCES = {};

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
