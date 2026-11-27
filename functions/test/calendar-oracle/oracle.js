"use strict";
// Calendar oracle consumer for the Node side (design-calendar-v2 sections 5, 8, 9). The expected values are the
// Python oracle's (scripts/tools/calendar-oracle), committed as fixtures under
// parentodo-ios/ParentodoTests/Fixtures/CalendarOracle. This file only enumerates the same inputs, runs them through
// the server's real exports, and formats each row exactly as ops.py does: "<input>><output>", a refusal "!<code>".
// Inputs are parsed with civilNoon and outputs formatted with isoDateString (the production parser and formatter);
// there is no test-side calendar arithmetic. A chunk digest is the first 16 hex of SHA-256 over its rows, each
// followed by "\n". The ledger (functions/test/calendar-oracle-known.json) pins today's exact wrong value of every
// known difference, so a ledgered case goes red when it is fixed and when it changes in a new way.

const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const { addCalendarComponents, civilNoon, isoDateString, isStrictCivilDate, resolveWindow } = require("../../src/lifecycle-dates");
const { earliestCivilToday, planChainShiftCommit } = require("../../src/lifecycle-shift");
const { resolveCustomSelection } = require("../../src/lifecycle-selection");

const REPO = path.join(__dirname, "..", "..", "..");
const FIXTURES = path.join(REPO, "parentodo-ios", "ParentodoTests", "Fixtures", "CalendarOracle");
const DOC = path.join(REPO, "docs", "policies", "domain", "schedule-shift-rules.md");
const LEDGER = path.join(__dirname, "..", "calendar-oracle-known.json");

const FIRST = "1900-01-01";
const LAST = "2100-12-31";
const DAY_MS = 86400000;
const REVISION = "2026-11-10T00:00:00.000Z";

function readFixture(name) {
  return JSON.parse(fs.readFileSync(path.join(FIXTURES, name), "utf8"));
}

function readLedger() {
  return JSON.parse(fs.readFileSync(LEDGER, "utf8"));
}

function sha256(text) {
  return crypto.createHash("sha256").update(text).digest("hex");
}

// The fixtures name the schedule-shift-rules.md they were generated from (design section 4, challenge R5).
function docDigestProblem(header) {
  const actual = sha256(fs.readFileSync(DOC));
  return actual === header.schedule_shift_rules_sha256 ? null
    : "CALENDAR_ORACLE:STALE_FIXTURES: docs/policies/domain/schedule-shift-rules.md has SHA-256 " + actual
      + " but the fixtures were generated from " + header.schedule_shift_rules_sha256
      + ". Fix: python3 -I scripts/tools/calendar-oracle/calendar-oracle.py, then commit the fixtures.";
}

// ---------------------------------------------------------------- inputs (the oracle's enumerations, ops.py)
// FULL: every civil day 1900-01-01..2100-12-31, as the production formatter writes it.
const FULL = (() => {
  const out = [];
  for (let t = civilNoon(FIRST).getTime(), end = civilNoon(LAST).getTime(); t <= end; t += DAY_MS) {
    out.push(isoDateString(new Date(t)));
  }
  return out;
})();
const CORE_CYCLE = FULL.filter((s) => s >= "2020-01-01" && s <= "2047-12-31");
const O9_ANCHORS = CORE_CYCLE.filter((s) => Number(s.slice(8)) >= 28 || s.slice(5) === "02-29");
// TICK (design section 5; calendar-oracle.py TICK_DAYS): 2027-2028 and January-March of 1900, 2000 and 2100.
const TICK = FULL.filter((s) => (s >= "2027-01-01" && s <= "2028-12-31")
  || (["1900", "2000", "2100"].includes(s.slice(0, 4)) && s.slice(5, 7) <= "03"));
const TICK_SET = new Set(TICK);

function decade(s) {
  return s.slice(0, 3) + "0s";
}

// "y1m-1w1d-3" -> {year, month, week_of_year, day} (ops.label, read back).
function parseLabel(label) {
  const o = { year: 0, month: 0, week_of_year: 0, day: 0 };
  const names = { y: "year", m: "month", w: "week_of_year", d: "day" };
  for (const [, k, v] of label.matchAll(/([ymwd])(-?\d+)/g)) o[names[k]] = Number(v);
  return o;
}

// P3 (design section 6): an accepted output is a strict civil date inside 1900-01-01..2100-12-31.
function inRange(s) {
  return isStrictCivilDate(s) && s >= FIRST && s <= LAST;
}

// ---------------------------------------------------------------- the server's real paths
const NOW = civilNoon("2026-11-22");

function planOne(todo, offset, mode, { anchorDates = {}, today = null, chainIntent = null } = {}) {
  return planChainShiftCommit({
    actorMemberId: "parent-1",
    now: NOW,
    today,
    targetTodoId: todo.id,
    chainIntent: chainIntent || { kind: "relativeOffset", offset },
    mode,
    anchorDates,
    beforeTodos: [todo],
    expectedUpdatedAtByTodoId: { [todo.id]: REVISION },
  }).todoUpdates[0].fields;
}

function guideTodo(start, end, extra = {}) {
  return { id: "t", status: "pending", updated_at: REVISION, precision: "day", guide_id: "g1", subscription_id: "s1",
    window_start: start, window_end: end, ...extra };
}

function customTodo(start, end) {
  return { id: "c", status: "pending", updated_at: REVISION, precision: "day", window_start: start, window_end: end,
    shift_intent: { kind: "pinned", start, end, precision: "day" } };
}

// The Custom request the app sends (FamilyDataStoreScheduleShift applyCustomShift): the day count from the old
// start to the new start, soloPinned. The new start is the stepper's CR-014 add; here the server's own add.
function wireOffset(start, delta) {
  const newStart = civilNoon(isoDateString(addCalendarComponents(civilNoon(start), delta)));
  return { day: Math.round((newStart.getTime() - civilNoon(start).getTime()) / DAY_MS), month: 0, year: 0, week_of_year: 0 };
}

function attempt(fn) {
  try {
    return fn();
  } catch (error) {
    return { refused: error.message };
  }
}

// One move -> [output text, accepted in range]. A refusal is "!code".
function moveRow(fn) {
  const r = attempt(fn);
  if (r.refused) return ["!" + r.refused, false];
  return [r.window_start + "," + r.window_end, inRange(r.window_start) && inRange(r.window_end)];
}

const WINDOW_MOVES = {
  // O2: an anchorless Guide Todo with no shift intent; soloRelative and chain must write the same window.
  "O2@soloRelative": (s, e, d) => planOne(guideTodo(s, e), d, "soloRelative"),
  "O2@chain": (s, e, d) => planOne(guideTodo(s, e), d, "chain"),
  // O3: a Custom Todo moved by the request the app sends (wire) and by the raw gesture offset (direct callable).
  "O3@wire": (s, e, d) => planOne(customTodo(s, e), wireOffset(s, d), "soloPinned"),
  "O3@raw": (s, e, d) => planOne(customTodo(s, e), d, "soloPinned"),
};

// ---------------------------------------------------------------- chunked operations
// A sink receives (chunk key, row) in input order. Keys carry the form after "@" when one op has several.
function addRow(sink, key, row) {
  let c = sink.get(key);
  if (!c) {
    c = { hash: crypto.createHash("sha256"), count: 0, rows: sink.keepRows ? [] : null };
    sink.set(key, c);
  }
  c.hash.update(row + "\n");
  c.count += 1;
  if (c.rows) c.rows.push(row);
}

function newSink(keepRows = false) {
  const sink = new Map();
  sink.keepRows = keepRows;
  return sink;
}

function sinkDigests(sink) {
  const out = {};
  for (const [k, c] of sink) out[k] = c.hash.digest("hex").slice(0, 16);
  return out;
}

// soloRelative is O2's main form and carries no suffix; the other forms do (O2@chain, O3@wire, O3@raw).
function withForm(key, form) {
  return form && form !== "soloRelative" ? key + "@" + form : key;
}

// A row whose output leaves the range goes to the O10 chunk with the same suffix (ops.py); TICK keys keep TICK first.
function o10(key) {
  return key.startsWith("TICK|") ? "TICK|O10|" + key.slice(5) : "O10|" + key;
}

// The fixture key a result key is compared with (the form suffix removed).
function oracleKey(key) {
  return key.split("@")[0];
}

// O1 over days (FULL or TICK). keyOf(s) gives the chunk key without the O10 prefix.
function runO1(sink, label, days, keyOf) {
  const delta = parseLabel(label);
  for (const s of days) {
    const r = isoDateString(addCalendarComponents(civilNoon(s), delta));
    const key = keyOf(s);
    addRow(sink, inRange(r) ? key : o10(key), s + ">" + r);
  }
}

function runWindow(sink, opForm, label, length, days, keyOf) {
  const [op, form] = opForm.split("@");
  const move = WINDOW_MOVES[opForm];
  const delta = parseLabel(label);
  for (const s of days) {
    const i = DAY_INDEX.get(s);
    if (i + length >= FULL.length) continue;
    const e = FULL[i + length];
    const [out, ok] = moveRow(() => move(s, e, delta));
    const key = withForm(keyOf(op, s), form);
    addRow(sink, ok ? key : o10(key), s + "," + e + ">" + out);
  }
}
const DAY_INDEX = new Map(FULL.map((s, i) => [s, i]));

function runO6(sink, fw) {
  for (const t of FULL) {
    const outs = ["thisWeek", "nextWeek"].map((kind) => {
      const r = attempt(() => resolveCustomSelection({ selection: { kind }, today: t, firstWeekday: fw, now: civilNoon(t) }));
      return r.refused ? "!" + r.refused : r.window_start + "," + r.window_end;
    });
    addRow(sink, "O6|fw" + fw + "|" + decade(t), t + ">" + outs.join(";"));
  }
}

// O8: an on-grid anchored Guide Todo (no shift intent) at its first window, moved soloRelative with its anchor.
function anchoredTodo(anchor, rule) {
  const first = resolveWindow(civilNoon(anchor), rule, 0);
  return guideTodo(first.window_start, first.window_end, { schedule_rule: rule });
}

function runO8(sink, ruleIndex, rule, label) {
  const delta = parseLabel(label);
  const r = String(ruleIndex).padStart(2, "0");
  for (const a of CORE_CYCLE) {
    const [out, ok] = moveRow(() => planOne(anchoredTodo(a, rule), delta, "soloRelative", { anchorDates: { t: a } }));
    const key = "O8|r" + r + "|" + decade(a) + "|" + label;
    addRow(sink, ok ? key : o10(key), a + ">" + out);
  }
}

// O9: two soloRelative moves, the second from the first's written row; anchored (anchor known) | stored (none).
function sequence(anchor, rule, deltas, anchored) {
  let todo = anchoredTodo(anchor, rule);
  const out = [];
  for (const d of deltas) {
    const r = attempt(() => planOne(todo, d, "soloRelative", { anchorDates: anchored ? { t: anchor } : {} }));
    if (r.refused) {
      out.push("!" + r.refused);
      break;
    }
    out.push(r.window_start + "," + r.window_end);
    todo = { ...todo, window_start: r.window_start, window_end: r.window_end, shift_intent: r.shift_intent };
  }
  return out.join(";");
}

function runO9(sink, ruleIndex, rule, pair) {
  const deltas = pair.split("+").map(parseLabel);
  const key = "O9|r" + String(ruleIndex).padStart(2, "0") + "|" + pair;
  for (const a of O9_ANCHORS) addRow(sink, key, a + ">" + sequence(a, rule, deltas, true) + "|" + sequence(a, rule, deltas, false));
}

// ---------------------------------------------------------------- full-row operations (small.json)
function o4Row(row) {
  const s = row.split(">")[0];
  // The server has no supported-range check yet; it accepts every strict date. CS1 (step 11a) adds
  // isSupportedCivilDate: use it here and remove the O4/G44 range entries from the ledger in that commit.
  const supported = isStrictCivilDate;
  return s + ">" + (isStrictCivilDate(s) ? 1 : 0) + (supported(s) ? 1 : 0);
}

function o5Row(row) {
  const [input] = row.split(">");
  const [ym, part] = input.split(":");
  const r = attempt(() => resolveCustomSelection({
    selection: { kind: "month", year: Number(ym.slice(0, 4)), month: Number(ym.slice(5, 7)), portion: part },
    today: FIRST, firstWeekday: 2, now: civilNoon(FIRST),
  }));
  return input + ">" + (r.refused ? "!" + r.refused : r.window_start + "," + r.window_end);
}

// O7: the server computes only the earliest civil today (UTC-12). Zone rows and UTC+14 are device facts (iOS).
function o7Row(row) {
  const input = row.split(">")[0];
  if (!input.startsWith("UTC-12|")) return null;
  return input + ">" + earliestCivilToday(new Date(Number(input.split("|")[1]) * 1000));
}

function o10Row(row) {
  const input = row.split(">")[0];
  const [kind, win, label] = input.split("|");
  const [s, e] = win.split(",");
  const delta = parseLabel(label);
  const move = {
    custom: () => planOne(customTodo(s, e), delta, "soloPinned"),
    guide: () => planOne(guideTodo(s, e), delta, "soloRelative"),
    "pinned-chain": () => planOne(guideTodo(s, e, { shift_intent: { kind: "pinned", start: s, end: e, precision: "day" } }), delta, "chain"),
  }[kind];
  const [out, ok] = moveRow(move);
  return input + ">" + (ok || out.startsWith("!") ? out : out + " (outside 1900-01-01..2100-12-31)");
}

const FULL_ROW_OPS = { O4: o4Row, O5: o5Row, O7: o7Row, O10: o10Row };

// Full rows are compared in groups, so one ledger entry pins one group: O4 and O5 by year, O7 by zone, O10 by kind
// and window. Returns {got, want: {group key: digest}, firstDiff: {group key: row}, ran}.
const ROW_GROUP = {
  O4: (input) => input.slice(0, 4),
  O5: (input) => input.slice(0, 4),
  O7: (input) => input.split("|")[0],
  O10: (input) => input.split("|").slice(0, 2).join("|"),
};

function rowGroups(op, oracleRows) {
  const got = {};
  const want = {};
  const firstDiff = {};
  let ran = 0;
  for (const row of oracleRows) {
    const mine = FULL_ROW_OPS[op](row);
    if (mine === null) continue;
    ran += 1;
    const key = op + "|" + ROW_GROUP[op](row.split(">")[0]);
    (got[key] ||= []).push(mine);
    (want[key] ||= []).push(row);
    if (mine !== row && !firstDiff[key]) firstDiff[key] = mine + " (oracle " + row + ")";
  }
  const digest = (m) => Object.fromEntries(Object.entries(m).map(([k, rows]) => [k, sha256(rows.join("\n") + "\n").slice(0, 16)]));
  return { got: digest(got), want: digest(want), firstDiff, ran };
}

// ---------------------------------------------------------------- goldens (goldens.py evaluate, on the server)
function win(r) {
  return r.window_start + ".." + r.window_end;
}

function tryWin(fn) {
  const r = attempt(fn);
  return r.refused ? "refused:" + r.refused : win(r);
}

function select(selection, today, fw) {
  const sel = selection.kind === "month"
    ? { kind: "month", year: selection.year, month: selection.month, portion: selection.part }
    : { kind: selection.kind };
  return tryWin(() => resolveCustomSelection({ selection: sel, today, firstWeekday: fw, now: civilNoon(today) }));
}

function ruleFromBaseline(b) {
  return { distance: {}, target: null, window_duration: b.duration };
}

// Each returns [Node value, the part of the expected value it is compared with]. Zone, device calendar and
// minimumDaysInFirstWeek inputs are iOS facts; the server computes civil dates without them.
const GOLDEN_KINDS = {
  add: (i) => [isoDateString(addCalendarComponents(civilNoon(i.date), i.offset))],
  guide_stored: (i) => [tryWin(() => planOne(guideTodo(i.window.start, i.window.end), i.offset, "soloRelative"))],
  "custom@raw": (i) => [tryWin(() => planOne(customTodo(i.window.start, i.window.end), i.offset, "soloPinned"))],
  "custom@wire": (i) => {
    const offset = i.picked
      ? { day: Math.round((civilNoon(i.picked).getTime() - civilNoon(i.window.start).getTime()) / DAY_MS), month: 0, year: 0, week_of_year: 0 }
      : wireOffset(i.window.start, i.offset);
    return [tryWin(() => planOne(customTodo(i.window.start, i.window.end), offset, "soloPinned"))];
  },
  select: (i) => [i.selections.map((s) => select(s, i.today, i.first_weekday || 2)).join(" / ")],
  weeks: (i) => [i.cases.map((c) => c.kinds.map((kind) => select({ kind }, c.today, c.first_weekday)).join(" ; ")).join(" / ")],
  guide_sequence: (i) => {
    const b = i.baseline;
    let todo = guideTodo(i.window.start, i.window.end, b ? { schedule_rule: ruleFromBaseline(b) } : {});
    const anchorDates = b ? { t: b.start } : {};
    return [i.deltas.map((d) => {
      const r = planOne(todo, d, "soloRelative", { anchorDates });
      todo = { ...todo, window_start: r.window_start, window_end: r.window_end, shift_intent: r.shift_intent };
      return win(r);
    }).join(" ; ")];
  },
  bridge: (i) => {
    const b = i.baseline;
    const anchorDates = { t: b.start };
    let todo = guideTodo(b.start, b.end, { schedule_rule: ruleFromBaseline(b) });
    const r1 = planOne(todo, i.pinned_delta, "soloPinned", { anchorDates });
    todo = { ...todo, window_start: r1.window_start, window_end: r1.window_end, shift_intent: r1.shift_intent };
    return [win(planOne(todo, i.relative_delta, "soloRelative", { anchorDates }))];
  },
  strict: (i) => [i.strings.map((s) => (isStrictCivilDate(s) ? "valid" : "invalid")).join(" / ")],
  supported: (i) => [i.strings.map((s) => {
    const [, yesNo] = o4Row(s + ">").split(">");
    return "strict=" + (yesNo[0] === "1" ? "yes" : "no") + " supported=" + (yesNo[1] === "1" ? "yes" : "no");
  }).join(" / ")],
  // The past check runs inside planChainShiftCommit: a pinned move to [end, end] with today.
  past_check: (i) => [i.ends.map((end) => {
    const r = attempt(() => planOne(customTodo("2026-11-01", "2026-11-01"), null, "soloPinned",
      { today: i.today, chainIntent: { kind: "pinned", window_start: end, window_end: end } }));
    return r.refused ? "refused:" + r.refused : "accepted";
  }).join(" / ")],
  // The server's part of G39 is the earliest civil today; the device dates and the client check are iOS / step 8.
  zone_facts: (i, expected) => [
    "utc-12=" + i.instants.map((t) => earliestCivilToday(new Date(t * 1000))).join("/"),
    expected.split(", ")[0],
  ],
  solo_shift: (i) => {
    const { start, end, ...rest } = i.todo;
    const todo = rest.guide_id ? guideTodo(start, end, rest) : { ...customTodo(start, end), shift_intent: undefined };
    return [tryWin(() => planOne(todo, i.delta, "soloRelative", { today: i.today }))];
  },
};

// Every golden the server can run, as [id, cr, Node value, expected].
function goldenResults(goldens) {
  const out = [];
  for (const g of goldens) {
    const forms = g.kind === "custom" ? ["custom@raw", "custom@wire"] : [g.kind];
    for (const form of forms) {
      if (form === "custom@raw" && g.input.picked) continue; // a picked date reaches the server only as a day count
      const [value, expected = g.expected] = GOLDEN_KINDS[form](g.input, g.expected);
      out.push({ id: form.includes("@") ? g.id + "@" + form.split("@")[1] : g.id, cr: g.cr, value, expected });
    }
  }
  return out;
}

// ---------------------------------------------------------------- ledger
// Returns the problems of one family of results. results: {key: today's value}; oracle: {key: expected};
// ledger: {key: {today, cr, fix, why}}. A key is fine when it equals the oracle and is not ledgered, or when it is
// ledgered and equals the pinned value while still differing from the oracle.
function compareWithLedger(family, results, oracle, ledger) {
  const problems = [];
  const keys = [...new Set([...Object.keys(results), ...Object.keys(oracle)])].sort();
  for (const key of keys) {
    const got = results[key] ?? "(none)";
    const want = oracle[key] ?? "(none)";
    const pin = ledger[key];
    if (!pin) {
      if (got !== want) problems.push(family + " " + key + ": oracle " + want + ", server " + got + " (not in the ledger)");
    } else if (got === want) {
      problems.push(family + " " + key + ": now equals the oracle (" + pin.cr + ", " + pin.fix + "); remove its ledger entry");
    } else if (got !== pin.today) {
      problems.push(family + " " + key + ": server " + got + ", ledger pins " + pin.today + " (" + pin.cr + "): a new difference");
    }
  }
  return problems;
}

// The ledger as {family: {key: entry}}; a group entry lists its keys with one value each.
function ledgerIndex(ledger) {
  const out = {};
  for (const g of ledger.groups) {
    const family = (out[g.family] ||= {});
    for (const [key, today] of Object.entries(g.today)) {
      if (family[key]) throw new Error("ledger key " + g.family + " " + key + " listed twice");
      family[key] = { today, cr: g.cr, fix: g.fix, why: g.why, group: g.id };
    }
  }
  return out;
}

module.exports = {
  CORE_CYCLE, FULL, FULL_ROW_OPS, O9_ANCHORS, TICK, TICK_SET, WINDOW_MOVES,
  addRow, compareWithLedger, o10, oracleKey, decade, docDigestProblem, goldenResults, ledgerIndex, newSink, parseLabel,
  readFixture, readLedger, rowGroups, runO1, runO6, runO8, runO9, runWindow, sha256, sinkDigests, withForm,
};
