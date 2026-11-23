// Converts the TLC edge lines of StateGraph.tla (one quoted line per edge, duplicates allowed) into the state-graph
// fixtures the Node and Swift replays read, and checks the export before it writes anything:
//   graph.json          header: contract version, epoch, the static Todos, counts and the sha256 of both tables
//   states.txt.deflate  raw DEFLATE of states.txt: line k is state k, "<context>|<t1> <t2> <t3> <t4>"
//   edges.txt.deflate   raw DEFLATE of edges.txt: "<src> <action> <target> <delta> <mode> <occurredOn> <outcome> <dst>"
// A context is "<today> <serverToday> <subscription of t1..t4>" ("-" for none). A Todo is
// "start,end,status,occurredOn,intent": status p or d, occurredOn a day or "-", intent "-", r<offset> or
// p<start>:<end>. outcome is "ok" or the refusal reason; a refused edge has dst = src.
// Both tables are sorted by their text, so the same model gives the same bytes before compression.
//   node export-state-graph.js <tlc.log> <out-dir> <jar-sha256>
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");
const readline = require("node:readline");

const [logPath, outDir, jarSha] = process.argv.slice(2);
const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const fail = (message) => { throw new Error(message); };

const OCCURRENCES = ["-", "0", "5"];
const DELTAS = ["-7", "-1", "1", "7"];
const REFUSALS = new Set(["past_window", "not_pending", "invalid_chain_intent", "today_out_of_range", "future_occurrence"]);
const TODO_TEXT = /^-?\d+,-?\d+,[pd],(-|-?\d+),(-|r-?\d+|p-?\d+:-?\d+)$/;

// The action instances the core pass enables in a state (CoreNext's guards). The export must hold an edge for
// every one of them, so a missing edge fails here instead of silently shrinking the replay.
function enabledActions(ids, todos) {
  const actions = [];
  todos.forEach((todo, index) => {
    const id = ids[index];
    const pending = todo.split(",")[2] === "p";
    if (pending) for (const occ of OCCURRENCES) actions.push(`Complete ${id} - - ${occ}`);
    else actions.push(`Revert ${id} - - -`);
    if (pending) for (const d of DELTAS) for (const m of ["relative", "pinned"]) actions.push(`ShiftSolo ${id} ${d} ${m} -`);
    for (const d of DELTAS) actions.push(`ShiftChain ${id} ${d} relative -`);
  });
  actions.push("ShiftChain t2 7 pinned -");
  return actions.sort();
}

async function main() {
  const edges = new Set();
  const headers = new Set();
  let printed = 0;
  const input = readline.createInterface({ input: fs.createReadStream(logPath), crlfDelay: Infinity });
  for await (const line of input) {
    if (!line.startsWith('"')) continue;
    const text = JSON.parse(line);
    if (text.startsWith("#header ")) {
      headers.add(text);
      continue;
    }
    printed += 1;
    edges.add(text);
  }
  if (!edges.size) fail("no edge lines in " + logPath);
  if (headers.size !== 1) fail("expected one header line, found " + headers.size);
  const [, epoch, ...todoFields] = [...headers][0].split(" ");
  const todos = todoFields.map((field) => {
    const [id, kind, sortOrder] = field.split(",");
    if (!["guide", "custom"].includes(kind) || !/^\d+$/.test(sortOrder)) fail("header todo out of contract: " + field);
    return { id, kind, sortOrder: Number(sortOrder) };
  });
  const ids = todos.map((todo) => todo.id);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(epoch) || todos.length !== 4) fail("header out of contract: " + [...headers][0]);

  const states = new Set();
  const parsed = [];
  for (const text of edges) {
    const parts = text.split("|");
    if (parts.length !== 5) fail("edge out of contract: " + text);
    const [context, before, step, outcome, after] = parts;
    const target = step.split(" ")[1];
    if (!ids.includes(target)) fail("step target out of contract: " + text);
    if (!/^-?\d+ -?\d+( (s1|s2|-)){4}$/.test(context)) fail("context out of contract: " + text);
    for (const state of [before, after]) {
      const todos = state.split(" ");
      if (todos.length !== 4 || !todos.every((todo) => TODO_TEXT.test(todo))) fail("state out of contract: " + text);
    }
    if (outcome !== "ok" && !REFUSALS.has(outcome)) fail("outcome out of contract: " + text);
    if (outcome !== "ok" && before !== after) fail("a refused edge changed the state: " + text);
    if (step.split(" ").length !== 5) fail("step out of contract: " + text);
    if (step.endsWith(" pinned -") && step.startsWith("ShiftChain") !== (outcome === "invalid_chain_intent")) {
      if (step.startsWith("ShiftChain")) fail("a pinned chain step must be refused with invalid_chain_intent: " + text);
    }
    const from = context + "|" + before;
    const to = context + "|" + after;
    states.add(from);
    states.add(to);
    parsed.push({ from, step, outcome, to });
  }

  const stateList = [...states].sort();
  const stateId = new Map(stateList.map((state, index) => [state, index]));
  const bySource = new Map();
  for (const edge of parsed) {
    const src = stateId.get(edge.from);
    if (!bySource.has(src)) bySource.set(src, new Map());
    const steps = bySource.get(src);
    if (steps.has(edge.step)) fail("two outcomes for one step from one state: " + edge.from + " " + edge.step);
    steps.set(edge.step, edge.outcome + " " + stateId.get(edge.to));
  }
  const lines = [];
  for (const src of [...bySource.keys()].sort((a, b) => a - b)) {
    const steps = bySource.get(src);
    const expected = enabledActions(ids, stateList[src].split("|")[1].split(" "));
    const found = [...steps.keys()].sort();
    if (JSON.stringify(found) !== JSON.stringify(expected)) {
      fail("state " + src + " (" + stateList[src] + ") lacks or has extra edges: found " + found.length + ", enabled " + expected.length);
    }
    for (const step of found) lines.push(src + " " + step + " " + steps.get(step));
  }

  const statesText = stateList.join("\n") + "\n";
  const edgesText = lines.join("\n") + "\n";
  const outcomes = {};
  const actions = {};
  for (const line of lines) {
    const fields = line.split(" ");
    outcomes[fields[6]] = (outcomes[fields[6]] || 0) + 1;
    actions[fields[1]] = (actions[fields[1]] || 0) + 1;
  }
  const header = {
    version: 1,
    model: "FuzzyDateScheduler",
    cfg: "StateGraph.cfg",
    epoch,
    todos,
    tla2toolsSha256: jarSha,
    counts: { states: stateList.length, sources: bySource.size, edges: lines.length, actions, outcomes },
    sha256: { states: sha(statesText), edges: sha(edgesText) },
  };
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(path.join(outDir, "graph.json"), JSON.stringify(header, null, 2) + "\n");
  fs.writeFileSync(path.join(outDir, "states.txt.deflate"), zlib.deflateRawSync(statesText, { level: 9 }));
  fs.writeFileSync(path.join(outDir, "edges.txt.deflate"), zlib.deflateRawSync(edgesText, { level: 9 }));
  console.log("EXPORT: " + printed + " edge lines, " + lines.length + " distinct edges from " + bySource.size
    + " source states, " + stateList.length + " states; " + JSON.stringify(outcomes) + " -> " + outDir);
}

main().catch((error) => { console.error("ERROR: " + error.message); process.exit(1); });
