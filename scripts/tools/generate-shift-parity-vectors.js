#!/usr/bin/env node
"use strict";
// Writes parentodo-ios/ParentodoTests/Fixtures/ShiftParity/vectors.json: shift inputs drawn from a fixed seed and
// what the real server code (functions/src/lifecycle-shift.js) returns for each. The iOS side replays the same
// inputs through ScheduleShiftService and compares. Same seed, same code -> byte-identical file.
//
//   node scripts/tools/generate-shift-parity-vectors.js            # write the file
//   node scripts/tools/generate-shift-parity-vectors.js --check    # exit 1 when the file is not what the code gives
//
// Each vector runs the server's path for one request: candidates in sortChainCandidates order (a custom Todo is
// its own only candidate, as in commitChainShift), selectShiftScope, then planChainShiftCommit with the day the
// server judges on: shiftCivilToday(zone, now), the server's own reading of the time_zone the app sends (SR-006).
// localToday is the civil date of now in the vector's zone, the day the iOS side judges on. serverToday is earliestCivilToday(now), the day
// the server falls back to when a request has no time_zone.

const fs = require("node:fs");
const path = require("node:path");
const {
  earliestCivilToday,
  planChainShiftCommit,
  selectShiftScope,
  sortChainCandidates,
} = require("../../functions/src/lifecycle-shift");
const { civilNoon, isoDateString } = require("../../functions/src/lifecycle-dates");
const { shiftCivilToday } = require("../../functions/src/client-civil-today");

const REPO = path.join(__dirname, "..", "..");
const OUT = path.join(REPO, "parentodo-ios", "ParentodoTests", "Fixtures", "ShiftParity", "vectors.json");
const SEED = 20311106;
const COUNT = 2000;
const ZONES = ["UTC", "Asia/Seoul", "America/Los_Angeles", "America/Nuuk", "Pacific/Kiritimati"];
const REVISION = "2024-01-01T00:00:00.000Z";
const LEAP_YEARS = [2028, 2032];

function mulberry32(seed) {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function picker(random) {
  const int = (min, max) => min + Math.floor(random() * (max - min + 1));
  const nonZero = (min, max) => {
    const value = int(min, max - 1);
    return value >= 0 ? value + 1 : value;
  };
  const one = (items) => items[int(0, items.length - 1)];
  return { int, nonZero, one, chance: (p) => random() < p };
}

function addDays(civil, days) {
  const date = civilNoon(civil);
  date.setUTCDate(date.getUTCDate() + days);
  return isoDateString(date);
}

function baseDate(pick) {
  const style = pick.int(1, 20);
  if (style <= 2) return `${pick.one(LEAP_YEARS)}-02-29`;
  const year = pick.int(2025, 2035);
  const month = pick.int(1, 12);
  const lastDay = new Date(Date.UTC(year, month, 0, 12)).getUTCDate();
  const day = style <= 7 ? lastDay : pick.int(1, lastDay);
  return `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

function intentFor(pick, start, end) {
  const roll = pick.int(1, 20);
  if (roll <= 8) return null;
  if (roll <= 13) return { kind: "relativeOffset", offset: { year: 0, month: 0, week_of_year: 0, day: pick.int(-20, 20) } };
  if (roll <= 15) return { kind: "relativeOffset", offset: { year: 0, month: pick.nonZero(-2, 2), week_of_year: 0, day: pick.int(-5, 5) } };
  return { kind: "pinned", start, end, precision: "day" };
}

function deltaFor(pick) {
  const roll = pick.int(1, 10);
  if (roll <= 5) return { day: pick.nonZero(-45, 45) };
  if (roll <= 8) return { month: pick.nonZero(-3, 3) };
  return { year: pick.chance(0.75) ? 1 : -1 };
}

function localCivilDate(instant, zone) {
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit" })
    .formatToParts(instant);
  const part = (type) => parts.find((entry) => entry.type === type).value;
  return `${part("year")}-${part("month")}-${part("day")}`;
}

function todosFor(pick, kind) {
  const count = kind === "custom" ? 1 : pick.int(1, 4);
  let start = baseDate(pick);
  const todos = [];
  for (let index = 0; index < count; index += 1) {
    if (index > 0) start = addDays(start, pick.int(0, 20));
    const end = addDays(start, pick.one([0, 0, 1, 2, 6, pick.int(0, 30)]));
    const todo = {
      id: `t${index + 1}`,
      kind,
      sort_order: pick.int(1, 3),
      window_start: start,
      window_end: end,
      shift_intent: intentFor(pick, start, end),
    };
    todos.push(todo);
  }
  return todos;
}

function serverTodo(todo) {
  const row = {
    id: todo.id,
    status: "pending",
    sort_order: todo.sort_order,
    window_start: todo.window_start,
    window_end: todo.window_end,
    precision: "day",
    shift_intent: todo.shift_intent,
    updated_at: REVISION,
  };
  if (todo.kind === "guide") Object.assign(row, { guide_id: "guide-1", subscription_id: "sub-1" });
  return row;
}

function runServer({ todos, kind, mode, target, delta, now, zone }) {
  const today = shiftCivilToday(zone, now);
  const rows = todos.map(serverTodo);
  const targetRow = rows.find((row) => row.id === target);
  const candidates = kind === "custom" ? [targetRow] : sortChainCandidates(rows);
  const targetIndex = candidates.indexOf(targetRow);
  const requestedIds = mode === "chain" ? candidates.slice(targetIndex).map((row) => row.id) : [target];
  try {
    const scope = selectShiftScope({ candidates, targetTodoId: target, requestedIds, mode });
    if (!scope.ok) return { ok: false, error: scope.reason };
    const plan = planChainShiftCommit({
      beforeTodos: scope.beforeTodos,
      predecessorTodo: scope.predecessorTodo,
      targetTodoId: target,
      chainIntent: { kind: "relativeOffset", offset: delta },
      expectedUpdatedAtByTodoId: Object.fromEntries(scope.beforeTodos.map((row) => [row.id, REVISION])),
      mode,
      now,
      today,
    });
    if (!plan.ok) return { ok: false, error: plan.reason };
    const moved = new Map(plan.todoUpdates.map((update) => [update.id, update.fields]));
    return {
      ok: true,
      todos: todos.map((todo) => {
        const fields = moved.get(todo.id);
        return fields
          ? { id: todo.id, window_start: fields.window_start, window_end: fields.window_end, shift_intent: fields.shift_intent }
          : { id: todo.id, window_start: todo.window_start, window_end: todo.window_end, shift_intent: todo.shift_intent };
      }),
    };
  } catch (error) {
    return { ok: false, error: error.message };
  }
}

function generateVectors({ seed = SEED, count = COUNT } = {}) {
  const pick = picker(mulberry32(seed));
  const vectors = [];
  for (let index = 0; index < count; index += 1) {
    const kind = pick.chance(0.15) ? "custom" : "guide";
    const mode = kind === "guide" && pick.chance(0.5) ? "chain" : pick.one(["soloRelative", "soloPinned"]);
    const todos = todosFor(pick, kind);
    const target = pick.one(todos).id;
    const delta = deltaFor(pick);
    const zone = pick.one(ZONES);
    const anchor = civilNoon(todos.find((todo) => todo.id === target).window_start).getTime();
    // From 40 days before the target window to 20 days after it, to the minute, so some shifts land in the past
    // and some instants sit near a civil midnight in one zone and not another.
    const now = new Date(anchor + pick.int(-40 * 1440, 20 * 1440) * 60000);
    vectors.push({
      id: `v${String(index + 1).padStart(4, "0")}`,
      zone,
      now: now.toISOString(),
      localToday: localCivilDate(now, zone),
      serverToday: earliestCivilToday(now),
      kind,
      mode,
      target,
      delta,
      todos,
      result: runServer({ todos, kind, mode, target, delta, now, zone }),
    });
  }
  return vectors;
}

function serialize(vectors, seed = SEED) {
  const header = [
    "{",
    `  "version": 1,`,
    `  "generator": "scripts/tools/generate-shift-parity-vectors.js",`,
    `  "seed": ${seed},`,
    `  "zones": ${JSON.stringify(ZONES)},`,
    `  "count": ${vectors.length},`,
    `  "vectors": [`,
  ];
  const body = vectors.map((vector, index) => `    ${JSON.stringify(vector)}${index < vectors.length - 1 ? "," : ""}`);
  return [...header, ...body, "  ]", "}", ""].join("\n");
}

function main(argv = process.argv.slice(2)) {
  const text = serialize(generateVectors());
  if (argv.includes("--check")) {
    const current = fs.existsSync(OUT) ? fs.readFileSync(OUT, "utf8") : null;
    if (current === text) return 0;
    console.error(`SHIFT_PARITY_STALE: ${path.relative(REPO, OUT)} is not what the server code gives now `
      + `(node ${process.version}, tz ${process.versions.tz}), at ${path.relative(REPO, OUT)}:1. `
      + "Fix: node scripts/tools/generate-shift-parity-vectors.js and commit the file.");
    return 1;
  }
  fs.mkdirSync(path.dirname(OUT), { recursive: true });
  fs.writeFileSync(OUT, text);
  console.log(`wrote ${COUNT} vectors to ${path.relative(REPO, OUT)} (${Buffer.byteLength(text)} bytes)`);
  return 0;
}

if (require.main === module) process.exitCode = main();

module.exports = { OUT, SEED, COUNT, ZONES, generateVectors, serialize, mulberry32 };
