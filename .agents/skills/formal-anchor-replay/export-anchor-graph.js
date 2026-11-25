// Converts the edge tuples AnchorGraph.tla prints (one tuple per generated transition, duplicates allowed; the tuple
// layout is at the top of AnchorGraph.tla) into the anchor graph fixtures the Node and Swift replays read, and checks
// the export before it writes anything:
//   graph.json          the static facts and cfg constants from the header, counts and the sha256 of both tables
//   states.txt.deflate  raw DEFLATE of states.txt: line k is state k, "<context>|<state>"
//   edges.txt.deflate   raw DEFLATE of edges.txt: "<src> <action> <target> <offset> <mode> <op> <outcome> <dst>"
// Text written here (days count from 2031-01-01, day 0):
//   context: "<today> <backfill s1> <backfill s2> <hasRule t1 t2 t3>", backfill o (ok) or c (conflict), hasRule 0/1 each;
//   state:   "<t1> <t2> <t3> <member> <anchors> <ops>":
//     a Todo "x" (absent) or "status,start,end,prev,byCascade,intent,due" with status p|d|a, prev -|p|d,
//       byCascade 0|1, intent - | r<m>:<d> | p<start>:<end>, due - | r (reactivate) | c (create);
//     member "civil,ts,row,archived" (civil - when none); anchors "s1,s2" (a day, or - for none);
//     ops "-" or "id:phase:civil/ts:manifest" joined by ";" in id order (manifest t1t2t3 subset or -);
//   step: "<action> <target> <m>:<d> <mode> <op>": mode is relative|pinned|chain for a shift, the civil date for
//     EditBirth, EditBirthInterrupted, BackfillCivil and SubscribeStale, else none; op is the id a
//     recalculation step ran on, else -;
//   outcome: ok, a refusal (guide_anchor_conflict, past_window) or a recalculation result (advanced,
//     superseded, completed). A refused edge has dst = src.
// Both tables are sorted by their text, so the same model gives the same bytes before compression.
// Checks: one printed tuple per transition TLC generated; one outcome per step from one state; every source
// state holds an edge for each action instance the cfg's Next enables there (enabledActions mirrors the guards);
// the month lengths are the real ones of 2030 and 2031; every day lies in 2030-2031.
//   node export-anchor-graph.js <tlc.log> <out-dir> <cfg-name> <jar-sha256>
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");
const readline = require("node:readline");

const [logPath, outDir, cfgName, jarSha] = process.argv.slice(2);
const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const fail = (message) => { throw new Error(message); };

const TODO_IDS = ["t1", "t2", "t3"];
const REFUSALS = new Set(["guide_anchor_conflict", "past_window"]);
const OUTCOMES = new Set(["ok", "advanced", "superseded", "completed", ...REFUSALS]);
const RECALC = { gen0: "RecalcGenerate", gen1: "RecalcSeal", running: "RecalcApplyFinalize" };
const DAY = "-?\\d+";
const TODO_TEXT = new RegExp("^(x|[pda]," + DAY + "," + DAY + ",[-pd],[01],(-|r-?\\d+:-?\\d+|p" + DAY + ":" + DAY + "),[-rc])$");
const MEMBER_TEXT = /^(-|B1|B2),(T1|T2|T3),(R1|R2),[01]$/;
const SUB_TEXT = new RegExp("^(-|" + DAY + "),(-|" + DAY + ")$");
const OP_TEXT = /^[123]:(gen0|gen1|running):(-|B1|B2)\/(T1|T2|T3):(-|t1|t2|t3|t1t2|t1t3|t2t3|t1t2t3)$/;
const CONTEXT_TEXT = new RegExp("^" + DAY + " [oc] [oc] [01]{3}$");

const STATE_LEN = 27;
const digit = (code, radix) => [code % radix, Math.floor(code / radix)];
function todoText(fields) {
  const [code, start, end, offM, offD, pinS, pinE] = fields;
  let rest = code;
  let status; let prev; let cascade; let kind;
  [status, rest] = digit(rest, 4);
  [prev, rest] = digit(rest, 3);
  [cascade, rest] = digit(rest, 2);
  [kind, rest] = digit(rest, 3);
  const due = rest;
  if (status === 3) return "x";
  if (due > 2) fail("Todo code out of contract: " + code);
  const intent = kind === 1 ? "r" + offM + ":" + offD : kind === 2 ? "p" + pinS + ":" + pinE : "-";
  return ["pda"[status], start, end, "-pd"[prev], cascade, intent, "-rc"[due]].join(",");
}
function memberText(code) {
  let rest = code;
  let civil; let ts; let row;
  [civil, rest] = digit(rest, 3);
  [ts, rest] = digit(rest, 4);
  [row, rest] = digit(rest, 3);
  if (rest > 1 || ts === 0 || row === 0) fail("member code out of contract: " + code);
  return [["-", "B1", "B2"][civil], "T" + ts, "R" + row, rest].join(",");
}
function opText(id, code) {
  if ((code - 1) % 2 !== 0) fail("op code out of contract: " + code);
  let rest = (code - 1) / 2;
  let phase; let civil; let ts;
  [phase, rest] = digit(rest, 3);
  [civil, rest] = digit(rest, 3);
  [ts, rest] = digit(rest, 4);
  const manifest = ["t1", "t2", "t3"].filter((_, index) => rest & (1 << index)).join("") || "-";
  if (rest > 7 || ts === 0) fail("op code out of contract: " + code);
  return [id, ["gen0", "gen1", "running"][phase], ["-", "B1", "B2"][civil] + "/T" + ts, manifest].join(":");
}
function stateText(fields, noDay) {
  const todos = [0, 7, 14].map((at) => todoText(fields.slice(at, at + 7)));
  const [member, s1, s2, ...slots] = fields.slice(21);
  const anchor = (day) => (day === noDay ? "-" : String(day));
  const ops = slots.map((code, index) => (code === 0 ? null : opText(index + 1, code))).filter(Boolean);
  return [...todos, memberText(member), anchor(s1) + "," + anchor(s2), ops.length ? ops.join(";") : "-"].join(" ");
}
function contextText(today, flags) {
  const bit = (index) => (flags >> index) & 1;
  if (flags > 31) fail("context flags out of contract: " + flags);
  return [today, bit(0) ? "c" : "o", bit(1) ? "c" : "o", "" + bit(2) + bit(3) + bit(4)].join(" ");
}
// One printed tuple: "<< a, b, ... >>" over one or more lines; strings are JSON-quoted names.
function edgeOf(tupleText, noDay) {
  const values = tupleText.slice(2, -2).split(",").map((item) => JSON.parse(item.trim()));
  if (values.length !== 2 + STATE_LEN + 7 + STATE_LEN) fail("edge tuple out of contract: " + tupleText);
  const before = values.slice(2, 2 + STATE_LEN);
  const [action, target, offM, offD, mode, op, outcome] = values.slice(2 + STATE_LEN, 9 + STATE_LEN);
  const after = values.slice(9 + STATE_LEN);
  for (const value of [...values.slice(0, 2), ...before, ...after, offM, offD, op]) {
    if (!Number.isInteger(value)) fail("edge tuple out of contract: " + tupleText);
  }
  const step = [action, target, offM + ":" + offD, mode, op === 0 ? "-" : String(op)].join(" ");
  return [contextText(values[0], values[1]), stateText(before, noDay), step, outcome, stateText(after, noDay)].join("|");
}

function parseHeader(line) {
  const fields = {};
  for (const token of line.split(" ").slice(1)) {
    const at = token.indexOf("=");
    if (at < 1) fail("header token out of contract: " + token);
    fields[token.slice(0, at)] = token.slice(at + 1);
  }
  const list = (value) => (value ? value.split(",") : []);
  const [minDay, maxDay] = fields.days.split(":").map(Number);
  const header = {
    epoch: fields.epoch,
    noDay: Number(fields.noDay),
    days: { min: minDay, max: maxDay },
    monthLengths: fields.months.split(",").map(Number),
    todos: fields.todos.split(";").map((todo) => {
      const [id, subscription, rule, anchorKind, sortOrder, idRank] = todo.split(",");
      return { id, subscription, rule, anchorKind, sortOrder: Number(sortOrder), idRank: Number(idRank) };
    }),
    rules: fields.rules.split(";").map((rule) => {
      const [name, distanceMonths, distanceDays, targetDay, durationMonths, durationDays] = rule.split(",");
      return { name, distanceMonths: +distanceMonths, distanceDays: +distanceDays, targetDay: +targetDay,
        durationMonths: +durationMonths, durationDays: +durationDays };
    }),
    births: Object.fromEntries(fields.births.split(",").map((birth) => {
      const [name, day, timestamp] = birth.split(":");
      return [name, { day: Number(day), timestamp }];
    })),
    schoolAnchor: Number(fields.school),
    offsets: Object.fromEntries(fields.offsets.split(",").map((pair) => pair.split("="))),
    constants: {
      actions: list(fields.actions),
      shiftOffsets: list(fields.shiftOffsets),
      soloModes: list(fields.soloModes),
      births: list(fields.cfgBirths),
      maxSteps: Number(fields.maxSteps),
      flags: Object.fromEntries(fields.flags.split(",").map((flag) => {
        const [name, bit] = flag.split(":");
        return [name, bit === "1"];
      })),
    },
  };
  if (header.epoch !== "2031-01-01") fail("epoch out of contract: " + header.epoch);
  if (JSON.stringify(header.todos.map((todo) => todo.id)) !== JSON.stringify(TODO_IDS)) fail("header Todos out of contract");
  for (const year of [2030, 2031]) {
    const real = Array.from({ length: 12 }, (_, month) => new Date(Date.UTC(year, month + 1, 0)).getUTCDate());
    if (JSON.stringify(real) !== JSON.stringify(header.monthLengths)) {
      fail("the model's month lengths " + header.monthLengths + " are not those of " + year + ": " + real);
    }
  }
  const dayOf = (iso) => (Date.UTC(...iso.split("-").map((part, index) => Number(part) - (index === 1 ? 1 : 0))) - Date.UTC(2031, 0, 1)) / 86400000;
  if (minDay !== dayOf("2030-01-01") || maxDay !== dayOf("2031-12-31")) fail("day range out of contract: " + fields.days);
  return header;
}

function parseState(text) {
  const parts = text.split(" ");
  if (parts.length !== 6) fail("state out of contract: " + text);
  const [t1, t2, t3, member, subs, ops] = parts;
  const todos = [t1, t2, t3].map((todo) => {
    if (!TODO_TEXT.test(todo)) fail("Todo out of contract: " + todo + " in " + text);
    if (todo === "x") return { status: "absent", days: [] };
    const [status, start, end, , , intent, due] = todo.split(",");
    const days = [Number(start), Number(end)];
    if (intent.startsWith("p")) days.push(...intent.slice(1).split(":").map(Number));
    return { status, due, days };
  });
  if (!MEMBER_TEXT.test(member)) fail("member out of contract: " + text);
  if (!SUB_TEXT.test(subs)) fail("subscription anchors out of contract: " + text);
  const [civil, ts, , archived] = member.split(",");
  const opList = ops === "-" ? [] : ops.split(";");
  for (const op of opList) if (!OP_TEXT.test(op)) fail("op out of contract: " + op + " in " + text);
  const days = todos.flatMap((todo) => todo.days).concat(subs.split(",").filter((day) => day !== "-").map(Number));
  return { todos, civil, ts, archived: archived === "1",
    ops: opList.map((op) => ({ id: op.split(":")[0], phase: op.split(":")[1] })), days };
}

// The action instances Next enables in a state (AnchorReplay's guards with Ghosts TRUE, so the write bounds are off).
function enabledActions(constants, offsets, births, state) {
  const on = new Set(constants.actions);
  const actions = [];
  const add = (action, target, offset, mode, op) => actions.push([action, target, offset, mode, op].join(" "));
  TODO_IDS.forEach((id, index) => {
    const { status, due } = state.todos[index];
    if (status === "p") {
      if (on.has("ShiftSolo")) for (const n of constants.shiftOffsets) for (const m of constants.soloModes) add("ShiftSolo", id, offsets[n], m, "-");
      if (on.has("ShiftChain")) for (const n of constants.shiftOffsets) add("ShiftChain", id, offsets[n], "chain", "-");
      if (on.has("Complete")) add("Complete", id, "0:0", "none", "-");
    }
    if (status === "d" && on.has("Revert")) add("Revert", id, "0:0", "none", "-");
    if ((status === "p" || status === "d") && on.has("ArchiveTodo")) add("ArchiveTodo", id, "0:0", "none", "-");
    if (status === "a" && on.has("RestoreTodo")) add("RestoreTodo", id, "0:0", "none", "-");
    if (status !== "absent" && due !== "-" && on.has("Reanchor")) add("Reanchor", id, "0:0", "none", "-");
  });
  const roomForOp = state.ops.length < 2;
  // memberAnchorRecalculationGate for an edit to civil b with its Timestamp (Tag(b)).
  const editRuns = (b) => !state.archived && !(state.civil === "-" && state.ts === births[b].timestamp);
  for (const name of ["EditBirth", "EditBirthInterrupted"]) {
    if (!on.has(name)) continue;
    for (const b of constants.births) if (b !== state.civil && (!editRuns(b) || roomForOp)) add(name, "t1", "0:0", b, "-");
  }
  if (on.has("WriteTimestampOnly") && state.ts !== "T3") add("WriteTimestampOnly", "t1", "0:0", "none", "-");
  if (on.has("WriteAnchorsRow")) add("WriteAnchorsRow", "t1", "0:0", "none", "-");
  if (on.has("BackfillCivil") && state.civil === "-") for (const b of constants.births) add("BackfillCivil", "t1", "0:0", b, "-");
  if (on.has("ArchiveMember") && !state.archived) add("ArchiveMember", "t1", "0:0", "none", "-");
  const restoreRuns = constants.flags.RecalcOnRestore && state.civil !== "-";
  if (on.has("RestoreMember") && state.archived && (!restoreRuns || roomForOp)) add("RestoreMember", "t1", "0:0", "none", "-");
  if (on.has("SubscribeStale") && state.todos[1].status === "absent") for (const c of constants.births) add("SubscribeStale", "t2", "0:0", c, "-");
  if (on.has("Recalc")) for (const op of state.ops) add(RECALC[op.phase], "t1", "0:0", "none", op.id);
  return actions.sort();
}

async function main() {
  const headers = new Set();
  let header = null;
  let printed = 0;
  let generated = null;
  let initial = null;
  // States get a provisional number as they appear; an edge is "<src> <step> <outcome> <dst>" over those numbers.
  const stateIds = new Map();
  const edgeKeys = new Set();
  const intern = (state) => {
    let id = stateIds.get(state);
    if (id === undefined) {
      const [context, text] = state.split("|");
      if (!CONTEXT_TEXT.test(context)) fail("context out of contract: " + state);
      const today = Number(context.split(" ")[0]);
      for (const day of [today, ...parseState(text).days]) {
        if (day < header.days.min || day > header.days.max) fail("day " + day + " outside 2030-2031: " + state);
      }
      id = stateIds.size;
      stateIds.set(state, id);
    }
    return id;
  };
  const addEdge = (tupleText) => {
    const text = edgeOf(tupleText, header.noDay);
    const [context, before, step, outcome, after] = text.split("|");
    if (!OUTCOMES.has(outcome)) fail("outcome out of contract: " + text);
    if (REFUSALS.has(outcome) && before !== after) fail("a refused edge changed the state: " + text);
    edgeKeys.add(intern(context + "|" + before) + " " + step + " " + outcome + " " + intern(context + "|" + after));
  };
  const pending = [];
  let tuple = null;
  const input = readline.createInterface({ input: fs.createReadStream(logPath), crlfDelay: Infinity });
  for await (const line of input) {
    if (tuple !== null || line.startsWith("<<")) {
      tuple = tuple === null ? line : tuple + " " + line;
      if (line.endsWith(">>")) {
        printed += 1;
        if (header) addEdge(tuple); else pending.push(tuple);
        tuple = null;
      }
      continue;
    }
    if (line.startsWith('"')) {
      const text = JSON.parse(line);
      if (!text.startsWith("#header ")) fail("unexpected printed line: " + line);
      headers.add(text);
      if (headers.size > 1) fail("expected one header line, found " + headers.size);
      header = parseHeader(text);
      for (const waiting of pending.splice(0)) addEdge(waiting);
      continue;
    }
    const total = /^(\d+) states generated, \d+ distinct states found, 0 states left on queue\.$/.exec(line);
    if (total) generated = Number(total[1]);
    const init = /^Finished computing initial states: (\d+) distinct states? generated/.exec(line);
    if (init) initial = Number(init[1]);
  }
  if (tuple !== null) fail("the log ends inside an edge tuple");
  if (!header) fail("no header line in " + logPath);
  if (!edgeKeys.size) fail("no edge tuples in " + logPath);
  if (generated === null || initial === null) fail("no TLC state counts in " + logPath);
  // Each generated state but the initial ones is one transition, and ExportEdge prints each transition once.
  if (printed !== generated - initial) fail("printed " + printed + " edge tuples for " + (generated - initial) + " generated transitions");
  const { constants } = header;

  const stateList = [...stateIds.keys()].sort();
  const finalId = new Int32Array(stateIds.size);
  stateList.forEach((state, index) => { finalId[stateIds.get(state)] = index; });
  stateIds.clear();
  const bySource = new Map();
  for (const key of edgeKeys) {
    const fields = key.split(" ");
    const src = finalId[Number(fields[0])];
    const step = fields.slice(1, 6).join(" ");
    if (!bySource.has(src)) bySource.set(src, new Map());
    const steps = bySource.get(src);
    if (steps.has(step)) fail("two outcomes for one step from one state: " + stateList[src] + " " + step);
    steps.set(step, fields[6] + " " + finalId[Number(fields[7])]);
  }
  edgeKeys.clear();
  const lines = [];
  for (const src of [...bySource.keys()].sort((a, b) => a - b)) {
    const steps = bySource.get(src);
    const expected = enabledActions(constants, header.offsets, header.births, parseState(stateList[src].split("|")[1]));
    const found = [...steps.keys()].sort();
    if (JSON.stringify(found) !== JSON.stringify(expected)) {
      const missing = expected.filter((step) => !steps.has(step));
      const extra = found.filter((step) => !expected.includes(step));
      fail("state " + src + " (" + stateList[src] + ") lacks " + JSON.stringify(missing) + ", has extra " + JSON.stringify(extra));
    }
    for (const step of found) lines.push(src + " " + step + " " + steps.get(step));
  }

  const statesText = stateList.join("\n") + "\n";
  const edgesText = lines.join("\n") + "\n";
  const outcomes = {};
  const actions = {};
  for (const line of lines) {
    const fields = line.split(" ");
    actions[fields[1]] = (actions[fields[1]] || 0) + 1;
    outcomes[fields[6]] = (outcomes[fields[6]] || 0) + 1;
  }
  const sortKeys = (object) => Object.fromEntries(Object.entries(object).sort(([a], [b]) => (a < b ? -1 : 1)));
  const graph = {
    version: 1,
    model: "AnchorReplay",
    cfg: cfgName + ".cfg",
    ...header,
    tla2toolsSha256: jarSha,
    counts: { states: stateList.length, sources: bySource.size, edges: lines.length, transitions: printed,
      actions: sortKeys(actions), outcomes: sortKeys(outcomes) },
    sha256: { states: sha(statesText), edges: sha(edgesText) },
  };
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(path.join(outDir, "graph.json"), JSON.stringify(graph, null, 2) + "\n");
  fs.writeFileSync(path.join(outDir, "states.txt.deflate"), zlib.deflateRawSync(statesText, { level: 9 }));
  fs.writeFileSync(path.join(outDir, "edges.txt.deflate"), zlib.deflateRawSync(edgesText, { level: 9 }));
  console.log("EXPORT " + cfgName + ": " + printed + " transitions, " + lines.length + " distinct edges from " + bySource.size
    + " source states, " + stateList.length + " states; " + JSON.stringify(graph.counts.outcomes) + " -> " + outDir);
}

main().catch((error) => { console.error("ERROR: " + error.message); process.exit(1); });
