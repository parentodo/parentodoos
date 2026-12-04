// Converts the TLC output of SyncGraph.tla (one landed scenario) into the sync-graph fixtures the Node and Swift
// replays read, and checks the export before it writes anything. Usage:
//   node export-sync-graph.js <tlc.log> <out-dir> <jar-sha256> landed/<scenario>.cfg
//
// Input lines (TLC strings, read with JSON.parse; the rest of the log is ignored):
//   "H ## <header>"   scenario, FIX, Todos (Rank), devices (uid), scripts, initial rows, fault budgets
//   "I ## <state>"    the initial state
//   "S ## <state>"    a source: TLC is about to compute its successors (printed once per explored state)
//   "E ## <step> ## <outcome> ## <changed>"   an edge of the last source; changed holds the variables the step
//                     changed, with their new values
// A state is TLC's ToString of SyncGraph's View record. TLC must run with one worker, so each E line follows its S.
// An edge may be printed more than once (an \E in a guard, such as DeliverOps', gives one branch per witness);
// copies with the same outcome and successor are one edge.
//
// Output, every table sorted by code unit so the same model gives the same bytes:
//   graph.json            header, counts and the sha256 of each uncompressed table
//   states.txt.deflate    line k: state k as canonical JSON (keys sorted)
//   edges.txt.deflate     "<src>|<step>|<outcome>|<dst>", by src then step
//   witness.txt.deflate   line k: "<depth>|<parent>|<step>": the last edge of state k's witness path, the shortest
//                         path from the initial state; ties go to the smallest (parent, step). "0|-|-" for the initial
//                         state. Following parents back gives the whole path.
// Checks: every state is a source, reachable, and holds exactly one edge for each action instance its guards enable
// (enabledActions mirrors SyncScheduler's guards); one step from one state has one outcome and one successor; a Send
// the server or the transaction refused (or that never left the device) changes only its slot and the loss counter.
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");
const readline = require("node:readline");

const SEP = " ## ";
const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");
const fail = (message) => { throw new Error(message); };
const byCodeUnit = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

// TLC value text -> JSON value. A record (or a function over strings) is an object; a tuple, a sequence or a
// function over 1..n is an array; a set is an array in TLC's order. An empty function prints as << >>, an empty array.
const TOKEN = /\s*(<<|>>|\|->|[[\]{},]|"(?:[^"\\]|\\.)*"|-?\d+|TRUE|FALSE|[A-Za-z_][A-Za-z0-9_]*)/y;
function parseTlc(text) {
  const tokens = [];
  TOKEN.lastIndex = 0;
  while (TOKEN.lastIndex < text.length) {
    const start = TOKEN.lastIndex;
    const match = TOKEN.exec(text);
    if (!match) {
      if (/^\s*$/.test(text.slice(start))) break;
      fail("TLC value out of contract at " + start + ": " + text.slice(start, start + 40));
    }
    tokens.push(match[1]);
  }
  let at = 0;
  const next = () => tokens[at++];
  const expect = (token) => { if (next() !== token) fail("TLC value out of contract: expected " + token + " in " + text.slice(0, 80)); };
  function list(close) {
    const items = [];
    if (tokens[at] === close) { at += 1; return items; }
    for (;;) {
      items.push(value());
      const token = next();
      if (token === close) return items;
      if (token !== ",") fail("TLC value out of contract: expected , or " + close + " in " + text.slice(0, 80));
    }
  }
  function value() {
    const token = next();
    if (token === "<<") return list(">>");
    if (token === "{") return list("}");
    if (token === "[") {
      const record = {};
      if (tokens[at] === "]") { at += 1; return record; }
      for (;;) {
        const key = next();
        if (!/^[A-Za-z_]/.test(key || "")) fail("TLC record key out of contract: " + key);
        expect("|->");
        record[key] = value();
        const sep = next();
        if (sep === "]") return record;
        if (sep !== ",") fail("TLC value out of contract: expected , or ] in " + text.slice(0, 80));
      }
    }
    if (token === "TRUE") return true;
    if (token === "FALSE") return false;
    if (/^-?\d+$/.test(token || "")) return Number(token);
    if (token && token.startsWith('"')) return JSON.parse(token);
    return fail("TLC value out of contract: " + token);
  }
  const result = value();
  if (at !== tokens.length) fail("TLC value has trailing text: " + text.slice(0, 80));
  return result;
}

function canonical(value) {
  if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
  if (value && typeof value === "object") {
    return "{" + Object.keys(value).sort(byCodeUnit).map((key) => JSON.stringify(key) + ":" + canonical(value[key])).join(",") + "}";
  }
  return JSON.stringify(value);
}

// The action instances SyncScheduler's Next enables in a state, as step texts (SyncGraph.tla, "step"). A guard
// added to the model must be added here, or the export fails on the first state where they differ.
function enabledActions(header, s) {
  const steps = [];
  const budgets = header.budgets;
  const srvRows = {};
  for (const t of Object.keys(s.srv)) srvRows[t] = { rev: s.srv[t].rev, start: s.srv[t].start, status: s.srv[t].status };
  for (const d of Object.keys(header.devices).sort(byCodeUnit)) {
    const online = s.online[d];
    const script = header.script[d];
    const pc = s.pc[d];
    if (pc <= script.length) {
      const kind = script[pc - 1].kind;
      if (kind === "chain" || kind === "solo") steps.push("UserShift " + d + " - -");
      if (kind === "complete" || kind === "revert") steps.push("UserToggle " + d + " - -");
    }
    if (online && s.pend[d].length) steps.push("SyncOpWrite " + d + " - -");
    if (s.sched[d] > 0) steps.push("DrainStart " + d + " - -");
    if (s.retry[d]) steps.push("RetryFires " + d + " - -");
    if (s.drain[d].run && s.drain[d].slot.ph === "none") steps.push("DrainPick " + d + " - -");
    for (const [p, slot] of [["direct", s.direct[d]], ["drain", s.drain[d].slot]]) {
      if (slot.ph === "call") {
        if (!online) steps.push("Send " + d + " " + p + " -");
        else {
          steps.push("Send " + d + " " + p + " keep");
          if (s.used.loss < budgets.loss) steps.push("Send " + d + " " + p + " lose");
          // DenyChoice: an active parent's shift refused actor_member_mismatch (review r1 of sync-d-d7), or its status write
          // denied by the Rules (review sync-d7 r2 F1; StatusWrites). The landed cfgs have no QA, so no receipt or terminal
          // op doc can stand in the way. A status denial has no wire text (SyncGraph StatusWire asserts), so a landed cfg
          // that reaches one fails there.
          if (header.fix.includes("QA")) fail("enabledActions: DenyChoice with QA receipts is not mirrored here");
          const op = Array.isArray(s.ops) ? s.ops[slot.op - 1] : s.ops[slot.op];
          const status = op.kind === "complete" || op.kind === "revert";
          if ((op.kind === "chain" || op.kind === "solo" || (status && s.srv[op.todo].status === op.cur))
            && s.active.includes(header.devices[d])
            && s.used.deny < (budgets.otherDenial || 0)) steps.push("Send " + d + " " + p + " deny");
        }
      }
      if (slot.ph === "replied" && slot.out === "ok") {
        steps.push("Ack " + d + " " + p + " ok");
        if (slot.ack !== "inTxn" && s.used.ackFail < budgets.ackFail && online) steps.push("Ack " + d + " " + p + " fail");
      }
    }
    if (s.drain[d].slot.ph === "replied" && s.drain[d].slot.out !== "ok") steps.push("DrainFail " + d + " - -");
    if (s.direct[d].ph === "store") steps.push("StoreResult " + d + " - -");
    const reads = online && s.active.includes(header.devices[d]);
    if (reads && canonical(s.auth[d]) !== canonical(srvRows)) steps.push("DeliverTodos " + d + " - -");
    // An op the device ended (LC5e) stays "ended" in its cache and is no longer a difference to deliver.
    if (reads && (s.base[d] || s.cacheOps[d].some((st, k) => st !== s.srvOps[k].st && st !== "ended"))) steps.push("DeliverOps " + d + " - -");
    if (online && s.used.offline < budgets.offline) steps.push("GoOffline " + d + " - -");
    if (!online) steps.push("GoOnline " + d + " - -");
    if (s.used.restart < budgets.restart) steps.push("Restart " + d + " - -");
  }
  if (s.used.day < budgets.day) steps.push("DayPasses - - -");
  for (const t of Object.keys(header.todos).sort(byCodeUnit)) {
    const pending = s.srv[t].status === "pending";
    if (s.used.rewrite < budgets.rewrite && pending) steps.push("ServerRewrite " + t + " - -");
    if (header.fix.includes("QG") && pending && s.srv[t].missed !== 0) steps.push("Reactivate " + t + " - -");
  }
  for (const u of [...new Set(Object.values(header.devices))].sort(byCodeUnit)) {
    if (s.used.deact < budgets.deact && s.active.includes(u)) steps.push("Deactivate " + u + " - -");
    const queued = s.ops.some((op, k) => header.devices[op.dev] === u && s.srvOps[k].st === "queued");
    if (header.fix.includes("LC5s") && !s.active.includes(u) && queued) steps.push("Sweep " + u + " - -");
  }
  return steps.sort(byCodeUnit);
}

const SEND_OUTCOME = new RegExp("^(network|txn (ok|stale|permission)|200 ok( [a-z0-9]+,-?\\d+,(pending|done),\\d+)+"
  + "|400 failed-precondition (stale_updated_at|target_not_pending|window_end_before_today|operation_terminal)"
  + "|400 invalid-argument incomplete_chain_scope|403 permission-denied (not_active_parent|actor_member_mismatch)"
  + "|500 internal The operation could not be completed\\.)$");
const accepted = (outcome) => outcome.startsWith("200 ok") || outcome === "txn ok";

// A Send that was refused, or that never reached the server, changes only its own slot and the loss counter.
function refusedSendError(step, outcome, src, dst) {
  const [action, d, p] = step.split(" ");
  if (action !== "Send" || accepted(outcome)) return null;
  for (const key of Object.keys(src)) {
    if (canonical(src[key]) === canonical(dst[key])) continue;
    const others = (a, b, keep) => Object.keys(a).every((k) => keep(k) || canonical(a[k]) === canonical(b[k]));
    // The loss counter, and the deny counter on the actor_member_mismatch refusal that used it (review r1 of sync-d-d7).
    const ok = key === "used"
      ? others(src.used, dst.used, (k) => k === "loss" || (k === "deny" && outcome === "403 permission-denied actor_member_mismatch"))
      : key === "direct" && p === "direct" ? others(src.direct, dst.direct, (k) => k === d)
      : key === "drain" && p === "drain"
        ? others(src.drain, dst.drain, (k) => k === d) && others(src.drain[d], dst.drain[d], (k) => k === "slot")
      // LC5e: a direct membership refusal ends the op on the device (cacheOps "ended") as it returns (review r1).
      : key === "cacheOps" && p === "direct" && outcome === "403 permission-denied not_active_parent"
        ? others(src.cacheOps, dst.cacheOps, (k) => k === d)
          && src.cacheOps[d].every((v, k) => v === dst.cacheOps[d][k] || dst.cacheOps[d][k] === "ended")
        : false;
    if (!ok) return "a refused Send changed " + key + ": " + step + " " + outcome;
  }
  return null;
}

// lines: the TLC log lines, in order. Returns the tables and counts; throws on any contract break.
async function convertLines(lines) {
  let headerText = null;
  let initText = null;
  const ids = new Map();
  const texts = [];
  const intern = (text) => {
    let id = ids.get(text);
    if (id === undefined) { id = texts.length; ids.set(text, id); texts.push(text); }
    return id;
  };
  const sources = new Set();
  const steps = new Map();
  let src = null;
  let printed = 0;
  for await (const line of lines) {
    if (!line.startsWith('"')) continue;
    const text = JSON.parse(line);
    const [kind, ...parts] = text.split(SEP);
    if (kind === "H") {
      if (headerText !== null && headerText !== parts[0]) fail("two different header lines");
      headerText = parts[0];
    } else if (kind === "I") {
      const state = canonical(parseTlc(parts[0]));
      if (initText !== null && initText !== state) fail("two different initial states");
      initText = state;
    } else if (kind === "S") {
      const object = parseTlc(parts[0]);
      src = { object, id: intern(canonical(object)) };
      sources.add(src.id);
    } else if (kind === "E") {
      if (!src) fail("an edge line before any source line");
      if (parts.length !== 3) fail("edge line out of contract: " + text.slice(0, 120));
      const [step, outcome, changedText] = parts;
      const changed = parseTlc(changedText);
      const dst = { ...src.object, ...(Array.isArray(changed) ? {} : changed) };
      if (Array.isArray(changed) && changed.length) fail("changed variables out of contract: " + changedText.slice(0, 80));
      for (const key of Object.keys(dst)) if (!(key in src.object)) fail("an edge changed an unknown variable " + key);
      if (step.split(" ").length !== 4) fail("step out of contract: " + step);
      if (step.startsWith("Send ") ? !SEND_OUTCOME.test(outcome) : outcome !== "-") fail("outcome out of contract: " + step + " " + outcome);
      const refused = refusedSendError(step, outcome, src.object, dst);
      if (refused) fail(refused);
      printed += 1;
      const key = src.id + "|" + step;
      const value = outcome + "|" + intern(canonical(dst));
      const seen = steps.get(key);
      if (seen !== undefined && seen !== value) fail("two outcomes for one step from one state: " + texts[src.id] + " " + step);
      steps.set(key, value);
    }
  }
  if (headerText === null) fail("no header line");
  if (initText === null) fail("no initial state line");
  const header = parseTlc(headerText);
  intern(initText);

  const order = texts.map((text, id) => id).sort((a, b) => byCodeUnit(texts[a], texts[b]));
  const finalId = new Array(texts.length);
  order.forEach((id, k) => { finalId[id] = k; });
  const out = order.map(() => []);
  for (const [key, value] of steps) {
    const bar = key.indexOf("|");
    const [outcome, dst] = value.split("|");
    out[finalId[Number(key.slice(0, bar))]].push({ step: key.slice(bar + 1), outcome, dst: finalId[Number(dst)] });
  }
  for (let k = 0; k < order.length; k += 1) {
    if (!sources.has(order[k])) fail("state " + k + " was never a source (TLC did not explore it): " + texts[order[k]].slice(0, 120));
    out[k].sort((a, b) => byCodeUnit(a.step, b.step));
    const found = out[k].map((edge) => edge.step);
    const expected = enabledActions(header, JSON.parse(texts[order[k]]));
    if (found.join("\n") !== expected.join("\n")) {
      const missing = expected.filter((step) => !found.includes(step));
      const extra = found.filter((step) => !expected.includes(step));
      fail("state " + k + " lacks or has extra edges: missing [" + missing + "], extra [" + extra + "]");
    }
  }

  const init = finalId[ids.get(initText)];
  const depth = new Array(order.length).fill(-1);
  const witness = new Array(order.length);
  depth[init] = 0;
  witness[init] = "0|-|-";
  let level = [init];
  let maxDepth = 0;
  while (level.length) {
    const nextLevel = [];
    for (const s of level.sort((a, b) => a - b)) {
      for (const edge of out[s]) {
        if (depth[edge.dst] !== -1) continue;
        depth[edge.dst] = depth[s] + 1;
        witness[edge.dst] = depth[edge.dst] + "|" + s + "|" + edge.step;
        nextLevel.push(edge.dst);
      }
    }
    if (nextLevel.length) maxDepth += 1;
    level = nextLevel;
  }
  const unreachable = depth.indexOf(-1);
  if (unreachable !== -1) fail("state " + unreachable + " is not reachable from the initial state");

  const edgeLines = [];
  const actions = {};
  const outcomes = {};
  out.forEach((edges, s) => {
    for (const edge of edges) {
      edgeLines.push(s + "|" + edge.step + "|" + edge.outcome + "|" + edge.dst);
      const action = edge.step.split(" ")[0];
      actions[action] = (actions[action] || 0) + 1;
      if (edge.outcome !== "-") {
        const key = edge.outcome.startsWith("200 ok") ? "200 ok" : edge.outcome;
        outcomes[key] = (outcomes[key] || 0) + 1;
      }
    }
  });
  const sortKeys = (object) => Object.fromEntries(Object.keys(object).sort(byCodeUnit).map((key) => [key, object[key]]));
  return {
    header,
    init,
    printed,
    statesText: order.map((id) => texts[id]).join("\n") + "\n",
    edgesText: edgeLines.join("\n") + "\n",
    witnessText: witness.join("\n") + "\n",
    counts: { states: order.length, edges: edgeLines.length, maxDepth, actions: sortKeys(actions), outcomes: sortKeys(outcomes) },
  };
}

function writeFixtures(graph, outDir, jarSha, cfg) {
  const header = {
    version: 1,
    model: "SyncScheduler",
    graph: "SyncGraph.tla",
    cfg,
    scenario: graph.header.scenario,
    constants: JSON.parse(canonical(graph.header)),
    initialState: graph.init,
    tla2toolsSha256: jarSha,
    counts: graph.counts,
    sha256: { states: sha(graph.statesText), edges: sha(graph.edgesText), witness: sha(graph.witnessText) },
  };
  fs.mkdirSync(outDir, { recursive: true });
  fs.writeFileSync(path.join(outDir, "graph.json"), JSON.stringify(header, null, 2) + "\n");
  for (const [name, text] of [["states", graph.statesText], ["edges", graph.edgesText], ["witness", graph.witnessText]]) {
    fs.writeFileSync(path.join(outDir, name + ".txt.deflate"), zlib.deflateRawSync(text, { level: 9 }));
  }
}

async function main() {
  const [logPath, outDir, jarSha, cfg] = process.argv.slice(2);
  if (!logPath || !outDir || !/^[0-9a-f]{64}$/.test(jarSha || "") || !/^landed\/[A-Za-z0-9]+\.cfg$/.test(cfg || "")) {
    fail("usage: export-sync-graph.js <tlc.log> <out-dir> <jar-sha256> landed/<scenario>.cfg");
  }
  const lines = readline.createInterface({ input: fs.createReadStream(logPath), crlfDelay: Infinity });
  const graph = await convertLines(lines);
  writeFixtures(graph, outDir, jarSha, cfg);
  console.log("EXPORT " + graph.header.scenario + ": " + graph.printed + " edge lines, " + graph.counts.edges + " edges, "
    + graph.counts.states + " states, depth " + graph.counts.maxDepth + "; " + JSON.stringify(graph.counts.outcomes) + " -> " + outDir);
}

module.exports = { parseTlc, canonical, enabledActions, convertLines, writeFixtures };

if (require.main === module) main().catch((error) => { console.error("ERROR: " + error.message); process.exit(1); });
