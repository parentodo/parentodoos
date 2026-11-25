// Shared by the M-ANCHOR graph replay (formal-anchor-graph-replay.test.js): every edge of an anchor graph
// (.agents/skills/formal-anchor-replay, AnchorGraph.tla; fixtures in
// parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/<cfg>/) starts from its own model state, seeded into the
// in-memory Firestore of formal-replay-harness.js, and runs the real server code for its step:
//   ShiftSolo, ShiftChain           commitChainShift (chain-shift.js)
//   EditBirth, EditBirthInterrupted, WriteTimestampOnly, WriteAnchorsRow, BackfillCivil, ArchiveMember
//                                   the member document write, then memberUpdatedHandler (member-triggers.js) with
//                                   the trigger event; EditBirthInterrupted makes the generation hook throw
//   RestoreMember                   restoreMember(restoreTodos: true) (members.js), then memberUpdatedHandler
//   RestoreTodo                     restoreTodo (todo-lifecycle.js), the callable whose field set the iOS client
//                                   restore writes; both recompute a pending Todo's window (Q-07)
//   RecalcGenerate, RecalcSeal, RecalcApplyFinalize
//                                   resumeAnchorRecalculation, one call (anchor-recalculation.js)
// The code's result is read back into the fixture's state text and compared field by field with the model's
// successor. Two kinds of edge run no code here. Complete, Revert and ArchiveTodo are client status writes that
// change no window, and SubscribeStale is a client Guide create; the Swift graph replay drives all of them (NOT_RUN).
// Reanchor has no handler yet (AR-09, AR-10, NO_HANDLER): its edge is compared against the pre-state with the
// trigger consumed, which is what the server does today. So a Reanchor edge either changes nothing in the model too
// (unchanged) or differs under AR-09/AR-10. It is never counted as run or matched.
//
// "due" (a trigger event is pending for the Todo) is not in Firestore. readState computes it from the pre-state and
// the step: a Todo whose status the step moved from archived or done to pending has a reactivation pending; a
// Reanchor step consumes its Todo's. The model computes due by the same rule, so its compare is partly tautological.
// It proves only that the status changes agree.
//
// Edges run in worker threads (replayGraph), each on its share of the edge numbers, so the result does not depend
// on the number of workers.
"use strict";
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const zlib = require("node:zlib");
const { Worker, isMainThread, workerData, parentPort } = require("node:worker_threads");
const { Timestamp } = require("firebase-admin/firestore");

const { memoryDb, realModulesOn, dayToCivil, civilToDay } = require("./formal-replay-harness");
const { civilNoon } = require("../src/lifecycle-dates");
const { anchorFingerprint } = require("../src/lifecycle");
const { digest, targetOrdinal } = require("../src/lifecycle-operations");
const { ANCHOR_RECALC_TYPE } = require("../src/anchor-recalc-config");

const GRAPH_ROOT = path.join(__dirname, "..", "..", "parentodo-ios", "ParentodoTests", "Fixtures", "FormalAnchorGraph");
const DATABASE = "parentodo-dev";
const FAMILY = "family-1";
const UID = "uid-1";
const PARENT = "parent-1";
const CHILD = "child-1";
const TODO_IDS = ["t1", "t2", "t3"];
const SUBSCRIPTIONS = ["s1", "s2"];
const REVISION = "2030-12-01T00:00:00.000Z";
const ARCHIVED_AT = Timestamp.fromDate(new Date("2030-12-15T00:00:00.000Z"));
const MEMBER_REVISION = 3;
const MODULES = ["member-triggers", "members", "anchor-recalculation", "anchor-hooks", "chain-shift", "todo-lifecycle"];
const STATUS = { p: "pending", d: "done", a: "archived" };
const STATUS_CODE = { pending: "p", done: "d", archived: "a" };
const RECALC_ACTIONS = new Set(["RecalcGenerate", "RecalcSeal", "RecalcApplyFinalize"]);
const MEMBER_ACTIONS = new Set(["EditBirth", "EditBirthInterrupted", "WriteTimestampOnly", "WriteAnchorsRow",
  "BackfillCivil", "ArchiveMember", "RestoreMember"]);
const SHIFT_ACTIONS = new Set(["ShiftSolo", "ShiftChain"]);
// Client writes: the server has no path for them, so their edges are counted, not run.
const NOT_RUN = {
  Complete: "client status write (firestore.rules); the Swift graph replay drives it",
  Revert: "client status write (firestore.rules); the Swift graph replay drives it",
  ArchiveTodo: "client status write (firestore.rules); the Swift graph replay drives it",
  SubscribeStale: "client Guide create; the Swift graph replay drives it (FormalAnchorGraphDriver.swift, "
    + "FamilyDataStore.createFromGuide -> TodoRepository.guideCreatePayload)",
};
const NO_HANDLER = { Reanchor: "no server handler yet (AR-09, AR-10)" };
const REFUSALS = { guide_anchor_conflict: "guide_anchor_conflict", window_end_before_today: "past_window" };

// The rules the model decides and the server does not do yet. Each names the edges it may own and the difference
// fields it may explain. Each difference of an edge belongs to the first matching rule that explains it (ownerKey);
// an edge with a difference no matching rule explains is unexplained. A code lane that lands a fix deletes its rule's pins (and the rule when no cfg
// pins it), so OPEN_RULES is the list of AR rules still not fixed, plus G36, the contract end of a month-duration
// window that the server does not compute yet (calendar oracle CR-022/CR-043).
const RULES = [
  {
    rule: "AR-11",
    decision: "a shift whose scope holds any Todo of a conflict subscription is refused; chain-shift.js checks only "
      + "the scope Todos with a schedule_rule (anchorConflictTodoIds(anchorTodos))",
    // Only t3 is in the conflict subscription s2, so its scope holds the no-rule Todo exactly when it targets t3.
    matches: (edge) => SHIFT_ACTIONS.has(edge.step.action) && edge.step.target === "t3"
      && !edge.src.context.hasRule[todoIndex("t3")] && edge.src.context.backfill.s2 === "c",
    fields: /^outcome:guide_anchor_conflict>ok$/,
  },
  {
    rule: "AR-07",
    decision: "a recalculation superseded by a newer anchor while the member is live leaves a successor op for "
      + "the current anchor; supersedeAnchorRecalculation creates none",
    matches: (edge) => RECALC_ACTIONS.has(edge.step.action) && edge.outcome === "superseded" && !edge.src.member.archived,
    fields: /^ops$/,
  },
  {
    rule: "AR-08",
    decision: "restoring a member with a civil date recalculates its Todos, and a civil edit while archived moves "
      + "the subscription anchors; the trigger's gate ignores both",
    matches: (edge) => (edge.step.action === "RestoreMember" && edge.src.member.civil !== "-")
      || (["EditBirth", "EditBirthInterrupted"].includes(edge.step.action) && edge.src.member.archived),
    fields: /^(ops|anchors)$/,
  },
  {
    rule: "AR-09",
    decision: "a Todo that a Revert returns to pending is re-resolved from its anchor by a trigger; no server trigger "
      + "exists (a restore recomputes in its own transaction, Q-07, and is run as RestoreTodo)",
    matches: (edge) => edge.step.action === "Reanchor" && edge.src.todos[todoIndex(edge.step.target)].due === "r",
    fields: /^t[123]\.(start|end)$/,
  },
  {
    rule: "AR-10",
    decision: "a created Guide Todo is re-resolved from the member's civil date; no server trigger exists",
    matches: (edge) => edge.step.action === "Reanchor" && edge.src.todos[todoIndex(edge.step.target)].due === "c",
    fields: /^t[123]\.(start|end)$/,
  },
  {
    rule: "G36",
    decision: "the end of a replayed or recomputed window is the rule's duration from the shifted start (SR-023); "
      + "resolveWindow moves the offset-zero end by the offset, which differs for the month-duration rule R2. "
      + "It owns a past_window flip only when R2's end decides it (floorEvidence), and the end of a window a member "
      + "or Todo restore recomputes (Q-07, restore-window.js)",
    matches: (edge) => SHIFT_ACTIONS.has(edge.step.action) || edge.step.action === "RecalcApplyFinalize"
      || (edge.step.action === "RestoreMember" && restoresWithOffset(edge.src.todos[todoIndex("t2")]))
      || (edge.step.action === "RestoreTodo" && edge.step.target === "t2" && restoresWithOffset(edge.src.todos[todoIndex("t2")])),
    fields: /^(t2\.end|outcome:(ok>past_window|past_window>ok))$/,
  },
  {
    rule: "LC-PROV",
    decision: "a manual restore of a Todo the member cascade archived clears that cascade mark; restoreTodo keeps "
      + "member_archive_provenance (owner decision 2026-11-24, issue #103; a code fix lane follows)",
    matches: (edge) => edge.step.action === "RestoreTodo" && edge.src.todos[todoIndex(edge.step.target)].byCascade === "1",
    fields: /^t[123]\.byCascade$/,
  },
];
const OPEN_RULES = RULES.map((known) => known.rule).sort();

// The code's end differs from G36's only when the restored R2 Todo has a non-zero relative offset.
function restoresWithOffset(todo) {
  return todo.status === "a" && todo.prev === "p" && /^r/.test(todo.intent) && todo.intent !== "r0:0";
}

const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const todoIndex = (id) => TODO_IDS.indexOf(id);

// ---------------------------------------------------------------------------------------------------------------
// Fixtures

function lineIndex(text) {
  const starts = [0];
  for (let at = text.indexOf("\n"); at !== -1 && at < text.length - 1; at = text.indexOf("\n", at + 1)) starts.push(at + 1);
  return Int32Array.from(starts);
}

function loadGraph(cfg) {
  const dir = path.join(GRAPH_ROOT, cfg);
  const header = JSON.parse(fs.readFileSync(path.join(dir, "graph.json"), "utf8"));
  const table = (name) => {
    const text = zlib.inflateRawSync(fs.readFileSync(path.join(dir, name + ".txt.deflate"))).toString("utf8");
    assert.equal(sha(text), header.sha256[name], cfg + "/" + name + ".txt does not match the sha256 in graph.json");
    return text;
  };
  const states = table("states");
  const edges = table("edges");
  const stateStarts = lineIndex(states);
  const edgeStarts = lineIndex(edges);
  const line = (text, starts, n) => text.slice(starts[n], (n + 1 < starts.length ? starts[n + 1] : text.length) - 1);
  return {
    header,
    stateCount: stateStarts.length,
    edgeCount: edgeStarts.length,
    stateText: (n) => line(states, stateStarts, n),
    edgeText: (n) => line(edges, edgeStarts, n),
  };
}

function parseTodo(text) {
  if (text === "x") return { status: "x" };
  const [status, start, end, prev, byCascade, intent, due] = text.split(",");
  return { status, start: Number(start), end: Number(end), prev, byCascade, intent, due };
}

function parseState(line) {
  const [contextText, text] = line.split("|");
  const [today, bf1, bf2, rules] = contextText.split(" ");
  const [t1, t2, t3, member, anchors, ops] = text.split(" ");
  const [civil, ts, row, archived] = member.split(",");
  const [s1, s2] = anchors.split(",");
  return {
    contextText,
    text,
    context: { today: Number(today), backfill: { s1: bf1, s2: bf2 }, hasRule: [...rules].map((bit) => bit === "1") },
    todos: [t1, t2, t3].map(parseTodo),
    todoTexts: [t1, t2, t3],
    member: { civil, ts, row, archived: archived === "1" },
    memberText: member,
    anchors: { s1: s1 === "-" ? null : Number(s1), s2: s2 === "-" ? null : Number(s2) },
    anchorsText: anchors,
    ops: ops === "-" ? [] : ops.split(";").map((op) => {
      const [id, phase, fp, manifest] = op.split(":");
      const [opCivil, opTs] = fp.split("/");
      return { id: Number(id), phase, civil: opCivil, ts: opTs, manifest: manifest === "-" ? [] : manifest.match(/t\d/g) };
    }),
    opsText: ops,
  };
}

function parseEdge(graph, number) {
  const [src, action, target, offset, mode, op, outcome, dst] = graph.edgeText(number).split(" ");
  const [months, days] = offset.split(":").map(Number);
  return {
    number,
    step: { action, target, months, days, mode, op: op === "-" ? null : Number(op) },
    outcome,
    src: parseState(graph.stateText(Number(src))),
    dst: parseState(graph.stateText(Number(dst))),
  };
}

// ---------------------------------------------------------------------------------------------------------------
// Model state -> Firestore documents

// Timestamps of birth_date: T1 and T2 are noon UTC of the civil dates B1 and B2 (what current iOS writes with
// them); T3 is a local midnight on another UTC day (2031-01-20 00:00 at UTC+9, a pre-civil client's write).
function timestamps(header) {
  const noon = (name) => Timestamp.fromDate(civilNoon(dayToCivil(header.epoch, header.births[name].day)));
  return { T1: noon("B1"), T2: noon("B2"), T3: Timestamp.fromDate(new Date("2031-01-19T15:00:00.000Z")) };
}

function scheduleRule(rule) {
  const parts = (months, days) => Object.fromEntries([["month", months], ["day", days]].filter(([, value]) => value));
  return {
    calendar: "gregorian",
    distance: parts(rule.distanceMonths, rule.distanceDays),
    ...(rule.targetDay ? { target: { day: rule.targetDay } } : {}),
    window_duration: parts(rule.durationMonths, rule.durationDays),
  };
}

function precisionOf(rule) {
  if (rule.durationMonths) return "month";
  return rule.durationDays === 7 ? "week" : "period";
}

function context(header) {
  const ts = timestamps(header);
  const civil = (name) => (name === "-" ? null : dayToCivil(header.epoch, header.births[name].day));
  const memberDoc = (member) => ({
    role: "child",
    display_name: "Child",
    birth_date: ts[member.ts],
    birth_civil_date: civil(member.civil),
    // The dead anchors[] row (LC-ROW): R1 and R2 are two values of it.
    anchors: [{ member_id: CHILD, kind: "birth_date", date: member.row === "R1" ? ts.T1 : ts.T2 }],
    archived_at: member.archived ? ARCHIVED_AT : null,
    deleted_at: null,
    revision: MEMBER_REVISION,
  });
  const fingerprints = new Map();
  for (const civilName of ["-", "B1", "B2"]) {
    for (const tsName of ["T1", "T2", "T3"]) {
      const fp = anchorFingerprint(memberDoc({ civil: civilName, ts: tsName, row: "R1", archived: false }));
      fingerprints.set(fp, civilName + "/" + tsName);
    }
  }
  const tsNames = new Map(Object.entries(ts).map(([name, value]) => [value.toMillis(), name]));
  const rowNames = new Map([[ts.T1.toMillis(), "R1"], [ts.T2.toMillis(), "R2"]]);
  const civilNames = new Map(Object.entries(header.births).map(([name, birth]) => [dayToCivil(header.epoch, birth.day), name]));
  const rules = Object.fromEntries(header.rules.map((rule) => [rule.name, rule]));
  return { header, ts, civil, memberDoc, fingerprints, tsNames, rowNames, civilNames, rules,
    fingerprint: (civilName, tsName) => anchorFingerprint(memberDoc({ civil: civilName, ts: tsName, row: "R1", archived: false })) };
}

function intentDoc(ctx, text) {
  if (text === "-") return { kind: "none" };
  if (text[0] === "r") {
    const [month, day] = text.slice(1).split(":").map(Number);
    return { kind: "relativeOffset", offset: { year: 0, month, week_of_year: 0, day } };
  }
  const [start, end] = text.slice(1).split(":").map(Number);
  return { kind: "pinned", start: dayToCivil(ctx.header.epoch, start), end: dayToCivil(ctx.header.epoch, end), precision: "day" };
}

function todoDoc(ctx, state, index) {
  const todo = state.todos[index];
  const fact = ctx.header.todos[index];
  const rule = ctx.rules[fact.rule];
  const doc = {
    title: fact.id,
    status: STATUS[todo.status],
    subject_kind: "member",
    subject_member_id: CHILD,
    guide_id: "guide-1",
    subscription_id: fact.subscription,
    sort_order: fact.sortOrder,
    window_start: dayToCivil(ctx.header.epoch, todo.start),
    window_end: dayToCivil(ctx.header.epoch, todo.end),
    precision: precisionOf(rule),
    anchor_ref: { kind: fact.anchorKind === "birth" ? "birth_date" : "school_entry_date", owner_member_id: CHILD },
    shift_intent: intentDoc(ctx, todo.intent),
    updated_at: REVISION,
  };
  if (state.context.hasRule[index]) doc.schedule_rule = scheduleRule(rule);
  if (todo.prev !== "-") doc.previous_status = STATUS[todo.prev];
  if (todo.status === "a") doc.archived_at = ARCHIVED_AT;
  if (todo.byCascade === "1") doc.member_archive_provenance = { member_id: CHILD, operation_id: "seed-archive" };
  return doc;
}

const family = (rest) => "family/" + FAMILY + "/" + rest;
const opDocId = (id) => "op-" + id;

function seedDocs(ctx, state, now) {
  const docs = new Map();
  docs.set("users/" + UID, { family_id: FAMILY, member_id: PARENT });
  docs.set("family/" + FAMILY, { user_ids: [UID], active_parent_user_ids: [UID], deleted_at: null });
  docs.set(family("members/" + PARENT), { role: "parent", user_id: UID, archived_at: null, deleted_at: null });
  docs.set(family("members/" + CHILD), ctx.memberDoc(state.member));
  for (const name of SUBSCRIPTIONS) {
    const day = state.anchors[name];
    const kind = name === "s1" ? "birth_date" : "school_entry_date";
    docs.set(family("guideSubscriptions/" + name), {
      subject_member_id: CHILD,
      guide_id: "guide-1",
      anchor_ref: { kind, owner_member_id: CHILD },
      anchor: day == null ? null : { kind, date: dayToCivil(ctx.header.epoch, day) },
      ...(state.context.backfill[name] === "c" ? { anchor_backfill: "conflict" } : {}),
    });
  }
  TODO_IDS.forEach((id, index) => {
    if (state.todos[index].status !== "x") docs.set(family("todos/" + id), todoDoc(ctx, state, index));
  });
  // A live op as the code leaves it: gen0 = the generation call failed (retryable, nothing written); gen1 = the one
  // generation page written (cursor at the last Todo, t3); running = sealed. The manifest items are the model's.
  for (const op of state.ops) {
    const id = opDocId(op.id);
    const written = op.phase !== "gen0";
    docs.set(family("lifecycleOperations/" + id), {
      operation_id: id, type: ANCHOR_RECALC_TYPE, family_id: FAMILY, member_id: CHILD, event_id: "seed-" + op.id,
      anchor_fingerprint: ctx.fingerprint(op.civil, op.ts),
      state: { gen0: "retryable", gen1: "generatingTargets", running: "running" }[op.phase],
      sealed: op.phase === "running", generation_cursor: written ? "t3" : null,
      targetCount: written ? op.manifest.length : 0, cursor: 0, manifestDigest: digest([]),
      next_retry_at: Timestamp.fromDate(now), lease: null, attempt: op.phase === "gen0" ? 1 : 0,
      created_at: Timestamp.fromDate(now), updated_at: Timestamp.fromDate(now),
      ...(op.phase === "running" ? { sealed_at: Timestamp.fromDate(now) } : {}),
    });
    if (written) {
      docs.set(family("lifecycleOperationTargets/" + id), { operation_id: id });
      op.manifest.forEach((targetId, ordinal) => {
        docs.set(family("lifecycleOperationTargets/" + id + "/items/" + targetOrdinal(ordinal)), {
          operation_id: id, ordinal, targetId, hash: digest(docs.get(family("todos/" + targetId)) || null),
        });
      });
    }
  }
  return docs;
}

// ---------------------------------------------------------------------------------------------------------------
// Firestore documents -> model state text

function intentText(ctx, intent) {
  if (!intent || intent.kind === "none") return "-";
  if (intent.kind === "relativeOffset") {
    const offset = intent.offset || {};
    if ((offset.year || 0) || (offset.week_of_year || 0) || (offset.weekOfYear || 0)) return "?" + JSON.stringify(offset);
    return "r" + (offset.month || 0) + ":" + (offset.day || 0);
  }
  if (intent.kind === "pinned") return "p" + civilToDay(ctx.header.epoch, intent.start) + ":" + civilToDay(ctx.header.epoch, intent.end);
  return "?" + JSON.stringify(intent);
}

function readState(ctx, docs, src, step) {
  const todoTexts = TODO_IDS.map((id, index) => {
    const doc = docs.get(family("todos/" + id));
    if (!doc) return "x";
    const status = STATUS_CODE[doc.status] || "?" + doc.status;
    const before = src.todos[index];
    let due = before.status === "x" ? "-" : before.due;
    if (step.action === "Reanchor" && step.target === id) due = "-";
    if (status === "p" && (before.status === "a" || before.status === "d") && due !== "c") due = "r";
    return [status, civilToDay(ctx.header.epoch, doc.window_start), civilToDay(ctx.header.epoch, doc.window_end),
      doc.previous_status ? STATUS_CODE[doc.previous_status] || "?" : "-", doc.member_archive_provenance ? "1" : "0",
      intentText(ctx, doc.shift_intent), due].join(",");
  });
  const member = docs.get(family("members/" + CHILD));
  const civil = member.birth_civil_date == null ? "-" : ctx.civilNames.get(member.birth_civil_date) || "?" + member.birth_civil_date;
  const ts = ctx.tsNames.get(member.birth_date.toMillis()) || "?";
  const row = ctx.rowNames.get(member.anchors?.[0]?.date?.toMillis()) || "?";
  const memberText = [civil, ts, row, member.archived_at != null ? "1" : "0"].join(",");
  const anchorsText = SUBSCRIPTIONS.map((name) => {
    const anchor = docs.get(family("guideSubscriptions/" + name)).anchor;
    return anchor?.date ? String(civilToDay(ctx.header.epoch, anchor.date)) : "-";
  }).join(",");
  // Live recalculation ops. A seeded op keeps its model id; an op the step created takes the lowest free id, as
  // NewOpId does.
  const live = [];
  const prefix = family("lifecycleOperations/");
  for (const [key, doc] of docs) {
    if (!key.startsWith(prefix) || doc.type !== ANCHOR_RECALC_TYPE) continue;
    if (["completed", "superseded", "failedPermanent"].includes(doc.state)) continue;
    const docId = key.slice(prefix.length);
    const unwritten = doc.state === "retryable" ? !doc.sealed && doc.generation_cursor == null
      : doc.state === "generatingTargets" && doc.generation_cursor == null;
    const phase = unwritten ? "gen0" : doc.state === "generatingTargets" ? "gen1" : doc.state === "running" ? "running" : "?" + doc.state;
    const items = [...docs.keys()].filter((path) => path.startsWith(family("lifecycleOperationTargets/" + docId + "/items/"))).sort()
      .map((path) => docs.get(path).targetId);
    const seeded = /^op-(\d)$/.exec(docId);
    live.push({ id: seeded ? Number(seeded[1]) : null, docId, phase, fp: ctx.fingerprints.get(doc.anchor_fingerprint) || "?",
      manifest: phase === "gen0" ? "-" : items.join("") || "-" });
  }
  const used = new Set(live.filter((op) => op.id != null).map((op) => op.id));
  for (const op of live.filter((candidate) => candidate.id == null).sort((a, b) => (a.docId < b.docId ? -1 : 1))) {
    op.id = [1, 2, 3].find((id) => !used.has(id)) ?? 0;
    used.add(op.id);
  }
  const opsText = live.length ? live.sort((a, b) => a.id - b.id).map((op) => [op.id, op.phase, op.fp, op.manifest].join(":")).join(";") : "-";
  return { todoTexts, memberText, anchorsText, opsText };
}

const TODO_FIELDS = ["status", "start", "end", "prev", "byCascade", "intent", "due"];
function stateDifferences(actual, expected) {
  const out = [];
  TODO_IDS.forEach((id, index) => {
    const a = actual.todoTexts[index]; const e = expected.todoTexts[index];
    if (a === e) return;
    if (a === "x" || e === "x") { out.push(id); return; }
    const af = a.split(","); const ef = e.split(",");
    TODO_FIELDS.forEach((field, at) => { if (af[at] !== ef[at]) out.push(id + "." + field); });
  });
  if (actual.memberText !== expected.memberText) out.push("member");
  if (actual.anchorsText !== expected.anchorsText) out.push("anchors");
  if (actual.opsText !== expected.opsText) out.push("ops");
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// One edge through the real code

// chain-shift.js derives the scope itself (selectShiftScope, scopedRevisions) and refuses a request that does not
// match it, so a wrong order here shows as a difference, not as a false match.
function chainRequestIds(state, target) {
  const order = TODO_IDS.map((id, index) => ({ id, index, todo: state.todos[index] }))
    .filter(({ todo }) => todo.status === "p");
  const fact = (id) => state.header.todos[todoIndex(id)];
  const targetTodo = state.todos[todoIndex(target)];
  return order.filter(({ id, todo, index }) => fact(id).subscription === fact(target).subscription
    && (todo.start > targetTodo.start || (todo.start === targetTodo.start
      && (fact(id).sortOrder > fact(target).sortOrder || (fact(id).sortOrder === fact(target).sortOrder && index >= todoIndex(target))))))
    .map(({ id }) => id);
}

const SHIFT_MODE = { relative: "soloRelative", pinned: "soloPinned", chain: "chain" };

function quietly(modules) {
  const logger = require("firebase-functions/logger");
  for (const name of ["info", "log", "warn", "debug", "write"]) if (typeof logger[name] === "function") logger[name] = () => {};
  console.warn = () => {};
  console.info = () => {};
  console.log = () => {};
  return modules;
}

// shiftNow, when given, is the now of commitChainShift alone; the seed documents keep the model's today.
async function runEdge(ctx, edge, shiftNow) {
  const { step } = edge;
  const src = edge.src;
  if (step.action === "Reanchor") {
    return { outcome: "ok", state: readState(ctx, seedDocs(ctx, src, civilNoon(dayToCivil(ctx.header.epoch, src.context.today))), src, step) };
  }
  const now = civilNoon(dayToCivil(ctx.header.epoch, src.context.today));
  const docs = seedDocs(ctx, src, now);
  const db = memoryDb(docs);
  const modules = realModulesOn(db, MODULES);
  let outcome = "ok";
  if (SHIFT_ACTIONS.has(step.action)) {
    const ids = step.action === "ShiftSolo" ? [step.target] : chainRequestIds({ ...src, header: ctx.header }, step.target);
    const revisions = Object.fromEntries(ids.map((id) => [id, REVISION]));
    const intent = { kind: "relativeOffset", offset: { month: step.months, day: step.days } };
    try {
      const result = await modules["chain-shift"].commitChainShift(DATABASE, UID, step.target, intent, revisions,
        "replay-" + edge.number, SHIFT_MODE[step.mode], shiftNow || now);
      outcome = result.ok ? "ok" : (REFUSALS[result.reason] || result.reason);
    } catch (error) {
      outcome = REFUSALS[error.message] || error.message;
    }
  } else if (MEMBER_ACTIONS.has(step.action)) {
    const memberRef = db.doc(family("members/" + CHILD));
    const before = docs.get(family("members/" + CHILD));
    if (step.action === "RestoreMember") {
      const restored = await modules.members.restoreMember(DATABASE, UID, FAMILY, PARENT, CHILD, true, MEMBER_REVISION, now);
      if (!restored.ok) outcome = "restore_" + restored.state;
    } else {
      const member = { ...src.member };
      if (step.action === "EditBirth" || step.action === "EditBirthInterrupted") Object.assign(member, { civil: step.mode, ts: ctx.header.births[step.mode].timestamp });
      if (step.action === "WriteTimestampOnly") member.ts = "T3";
      if (step.action === "WriteAnchorsRow") member.row = member.row === "R1" ? "R2" : "R1";
      if (step.action === "BackfillCivil") member.civil = step.mode;
      if (step.action === "ArchiveMember") member.archived = true;
      await memberRef.set(ctx.memberDoc(member));
    }
    const after = docs.get(family("members/" + CHILD));
    const event = { id: "edge-" + edge.number, params: { familyId: FAMILY, memberId: CHILD },
      data: { before: { data: () => before }, after: { data: () => after } } };
    if (step.action === "EditBirthInterrupted") {
      modules["anchor-hooks"].set({ generation: () => { throw new Error("replay_generation_interrupted"); } });
    }
    try {
      await modules["member-triggers"].memberUpdatedHandler(DATABASE)(event);
    } finally {
      modules["anchor-hooks"].set({});
    }
  } else if (step.action === "RestoreTodo") {
    try {
      await modules["todo-lifecycle"].restoreTodo(DATABASE, UID, FAMILY, PARENT, step.target, REVISION, "replay-" + edge.number, now);
    } catch (error) {
      outcome = error.message;
    }
  } else if (RECALC_ACTIONS.has(step.action)) {
    const result = await modules["anchor-recalculation"].resumeAnchorRecalculation(DATABASE, FAMILY, opDocId(step.op), now);
    outcome = { generatingTargets: "advanced", running: "advanced" }[result.state] || result.state;
  } else {
    throw new Error("UNSUPPORTED " + step.action + " at edge " + edge.number);
  }
  return { outcome, state: readState(ctx, docs, src, step) };
}

function expectedState(dst) {
  return { todoTexts: dst.todoTexts, memberText: dst.memberText, anchorsText: dst.anchorsText, opsText: dst.opsText };
}

// The differences of one edge: the outcome when it differs (model>actual), with floorEvidence on a shift, else the
// differing fields of the post-state.
async function edgeDifferences(ctx, edge) {
  const actual = await runEdge(ctx, edge);
  if (actual.outcome === edge.outcome) return stateDifferences(actual.state, expectedState(edge.dst));
  const flip = "outcome:" + edge.outcome + ">" + actual.outcome;
  return SHIFT_ACTIONS.has(edge.step.action) ? [flip, ...await floorEvidence(ctx, edge, actual)] : [flip];
}

// A now before every graph day, so the past-window floor (window_end_before_today) cannot refuse.
const FLOORLESS_NOW = new Date("2000-01-01T12:00:00.000Z");

// Why a past_window flip is not G36's: empty when R2's end decides it, else fields the G36 regex rejects.
//   ok>past_window (the code refused): rerun without the floor; the code must then differ from the model in t2.end
//     alone, and its t2 end must be before today.
//   past_window>ok (the code applied): the code moved t2, and no Todo it moved ends before today.
async function floorEvidence(ctx, edge, actual) {
  const today = edge.src.context.today;
  const todosOf = (state) => state.todoTexts.map(parseTodo);
  if (edge.outcome === "ok" && actual.outcome === "past_window") {
    const floorless = await runEdge(ctx, edge, FLOORLESS_NOW);
    if (floorless.outcome !== "ok") return ["floor:outcome>" + floorless.outcome];
    const differs = stateDifferences(floorless.state, expectedState(edge.dst));
    if (differs.join(",") !== "t2.end") return differs.length ? differs.map((field) => "floor:" + field) : ["floor:matches"];
    return todosOf(floorless.state)[todoIndex("t2")].end < today ? [] : ["floor:t2.end>=today"];
  }
  if (edge.outcome === "past_window" && actual.outcome === "ok") {
    const before = edge.src.todos;
    const moved = todosOf(actual.state).map((todo, index) => ({ id: TODO_IDS[index], todo }))
      .filter(({ todo, id }) => todo.status !== "x"
        && (todo.start !== before[todoIndex(id)].start || todo.end !== before[todoIndex(id)].end));
    const evidence = moved.filter(({ todo }) => todo.end < today).map(({ id }) => "floor:" + id + ".end<today");
    if (!moved.some(({ id }) => id === "t2")) evidence.push("floor:t2.unmoved");
    return evidence;
  }
  return [];
}

// The pin key of an edge's differences: each field goes to the first matching rule whose fields explain it, so a
// member restore can differ under AR-08 (ops) and G36 (t2.end) at once ("AR-08+G36 ops,t2.end"). Null when a field
// has no owner.
function ownerKey(edge, differs) {
  const matching = RULES.filter((known) => known.matches(edge));
  const owners = [];
  for (const field of differs) {
    const rule = matching.find((known) => known.fields.test(field));
    if (!rule) return null;
    if (!owners.includes(rule.rule)) owners.push(rule.rule);
  }
  return owners.join("+") + " " + differs.join(",");
}

async function replayShard(cfg, shard, shards) {
  const graph = loadGraph(cfg);
  const ctx = context(graph.header);
  quietly();
  const result = { ran: 0, matched: 0, notRun: {}, noHandler: {}, unchanged: 0, known: {}, unexplained: [], unexplainedCount: 0 };
  for (let number = shard; number < graph.edgeCount; number += shards) {
    const edge = parseEdge(graph, number);
    if (NOT_RUN[edge.step.action]) {
      result.notRun[edge.step.action] = (result.notRun[edge.step.action] || 0) + 1;
      continue;
    }
    const noHandler = Boolean(NO_HANDLER[edge.step.action]);
    if (noHandler) result.noHandler[edge.step.action] = (result.noHandler[edge.step.action] || 0) + 1;
    else result.ran += 1;
    let differs;
    try {
      differs = await edgeDifferences(ctx, edge);
    } catch (error) {
      differs = ["error:" + String(error?.message || error).slice(0, 120)];
    }
    if (!differs.length) {
      if (noHandler) result.unchanged += 1;
      else result.matched += 1;
      continue;
    }
    const key = ownerKey(edge, differs);
    if (key) {
      (result.known[key] ||= []).push(number);
    } else {
      result.unexplainedCount += 1;
      if (result.unexplained.length < 20) {
        result.unexplained.push("edge " + number + " (" + graph.edgeText(number) + "): " + differs.join(",")
          + "\n  src " + graph.stateText(Number(graph.edgeText(number).split(" ")[0]))
          + "\n  dst " + graph.stateText(Number(graph.edgeText(number).split(" ")[7])));
      }
    }
  }
  return result;
}

// Runs every edge of cfg in worker threads and merges their results.
async function replayGraph(cfg, workers = Math.max(1, Math.min(8, (os.availableParallelism?.() ?? os.cpus().length) - 2))) {
  const shards = Number(process.env.FORMAL_ANCHOR_REPLAY_WORKERS || workers);
  const started = performance.now();
  const parts = await Promise.all(Array.from({ length: shards }, (_, shard) => new Promise((resolve, reject) => {
    const worker = new Worker(__filename, { workerData: { anchorGraphReplay: { cfg, shard, shards } } });
    worker.once("message", resolve);
    worker.once("error", reject);
    worker.once("exit", (code) => { if (code !== 0) reject(new Error("anchor graph replay worker exited " + code)); });
  })));
  const merged = { ran: 0, matched: 0, notRun: {}, noHandler: {}, unchanged: 0, known: {}, unexplained: [], unexplainedCount: 0, shards,
    seconds: Math.round((performance.now() - started) / 1000) };
  for (const part of parts) {
    merged.ran += part.ran;
    merged.matched += part.matched;
    merged.unchanged += part.unchanged;
    merged.unexplainedCount += part.unexplainedCount;
    merged.unexplained.push(...part.unexplained);
    for (const [action, count] of Object.entries(part.notRun)) merged.notRun[action] = (merged.notRun[action] || 0) + count;
    for (const [action, count] of Object.entries(part.noHandler)) merged.noHandler[action] = (merged.noHandler[action] || 0) + count;
    for (const [key, numbers] of Object.entries(part.known)) (merged.known[key] ||= []).push(...numbers);
  }
  merged.unexplained = merged.unexplained.slice(0, 20);
  return merged;
}

function knownSummary(result) {
  return Object.fromEntries(Object.entries(result.known).sort(([a], [b]) => (a < b ? -1 : 1)).map(([key, numbers]) => {
    const sorted = [...numbers].sort((a, b) => a - b);
    return [key, { edges: sorted.length, sha256: sha(sorted.join("\n")) }];
  }));
}

if (!isMainThread && workerData?.anchorGraphReplay) {
  const { cfg, shard, shards } = workerData.anchorGraphReplay;
  replayShard(cfg, shard, shards).then((result) => parentPort.postMessage(result), (error) => { throw error; });
}

module.exports = {
  OPEN_RULES,
  RULES,
  NOT_RUN,
  NO_HANDLER,
  loadGraph,
  parseEdge,
  replayGraph,
  knownSummary,
  context,
  seedDocs,
  readState,
  runEdge,
  quietly,
};
