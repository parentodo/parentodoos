// Replays every edge of the core pass's state graph through the real server shift path: for every state the
// bounded model reaches (StateGraph.cfg: the core pass constants, MaxSteps 4) and every action it enables there,
// the server must produce the model's successor or the model's refusal. The fixtures are exported by
// .agents/skills/formal-date-scheduler/export-state-graph.sh; check-state-graph-current.sh proves they are current.
//
// Each edge starts from its own model state (seeded into the in-memory Firestore of formal-replay-harness.js), so
// one wrong edge cannot hide another. Complete and Revert have no server path (UNSUPPORTED_ALLOWLIST); their edges
// are counted, not run. Every other edge must match, unless a KNOWN_DIFFERENCES rule matches it: then the step must
// differ in one of the rule's signatures, and the edges of each signature must be exactly the pinned set (count and
// sha256 of their edge numbers). So a fix, a new kind of difference, or one more or one fewer differing edge fails.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");
const zlib = require("node:zlib");

const { UNSUPPORTED_ALLOWLIST, seedDocs, currentState, runShift, stepDifferences } = require("./formal-replay-harness");

const GRAPH_DIR = path.join(__dirname, "..", "..", "parentodo-ios", "ParentodoTests", "Fixtures", "FormalStateGraph");
const sha = (text) => crypto.createHash("sha256").update(text).digest("hex");

// Owner decisions of 2026-11-22 the model states and the server does not do yet (catalog
// docs/policies/domain/schedule-shift-rules.md). A code lane that implements one deletes its rule. The first rule
// whose predicate matches an edge owns it. Both rules are about whether and why a step is refused, so a difference in
// a Todo field under either is unexplained.
const OUTCOME_ONLY = /^(outcome|error):[a-z_]+$/;
const KNOWN_DIFFERENCES = [
  {
    rule: "SR-065 (Q-05)",
    decision: "the server must refuse a pinned chain request with invalid_chain_intent; chainShiftRequestFields still accepts it",
    matches: (edge) => edge.step.action === "ShiftChain" && edge.step.mode === "pinned",
    signatures: {
      "error:target_not_pending": { edges: 6130, sha256: "c62ac06df60dc96c420974ea4fde5b5c1e6c21f04015df253b121f112673edec" },
      "error:window_end_before_today": { edges: 237, sha256: "c28ee3fc10362e28e3b7ceb63b62be457646a190d5878a5250f8280c405c6be3" },
      "outcome:accepted": { edges: 32509, sha256: "f834354288e6d5de08ede27be0537ea6a3440d0ac9b0ed136b0b7389fa4359cb" },
    },
  },
  {
    rule: "SR-006 (Q-03)",
    decision: "a shift carries the client's civil today; the server must refuse one more than a day from its date "
      + "(today_out_of_range) and check the past floor with the client today; it has no today field and checks with its own date",
    matches: (edge) => edge.trace.serverToday !== edge.trace.today,
    signatures: {
      "error:target_not_pending": { edges: 1824, sha256: "556471ca29fbe0660ca0a8b1612cf323f95f5609ca4cc56059ecfe267192cbee" },
      "error:window_end_before_today": { edges: 729, sha256: "5098b8cdb796f4510bac7f07a2dce34a21f7bd1c21594da241112fe290e3a009" },
      "outcome:accepted": { edges: 14957, sha256: "03d3320ffa82d62d9a39fe882ebfa03dad4f6b5413dfa1de678d545cbd95fc6f" },
      "outcome:window_end_before_today": { edges: 16673, sha256: "94988e3be37aa5a513b09b24b4e2667707247d30de2f07cbc61d7eaa61a55e55" },
    },
  },
];

function loadGraph() {
  const header = JSON.parse(fs.readFileSync(path.join(GRAPH_DIR, "graph.json"), "utf8"));
  const table = (name) => {
    const text = zlib.inflateRawSync(fs.readFileSync(path.join(GRAPH_DIR, name + ".txt.deflate"))).toString("utf8");
    assert.equal(sha(text), header.sha256[name], name + ".txt does not match the sha256 in graph.json");
    return text.split("\n").slice(0, -1);
  };
  return { header, states: table("states").map(parseState), edges: table("edges") };
}

function parseOccurrence(text) {
  return text === "-" ? null : Number(text);
}

function parseIntent(text) {
  if (text === "-") return null;
  if (text[0] === "r") return { kind: "relativeOffset", days: Number(text.slice(1)) };
  const [start, end] = text.slice(1).split(":").map(Number);
  return { kind: "pinned", start, end };
}

function parseState(line) {
  const [context, todos] = line.split("|");
  const [today, serverToday, ...subscriptions] = context.split(" ");
  return {
    today: Number(today),
    serverToday: Number(serverToday),
    todos: todos.split(" ").map((text, index) => {
      const [start, end, status, occurredOn, intent] = text.split(",");
      return {
        index,
        subscription: subscriptions[index] === "-" ? null : subscriptions[index],
        window: { start: Number(start), end: Number(end) },
        status: status === "p" ? "pending" : "done",
        occurredOn: parseOccurrence(occurredOn),
        intent: parseIntent(intent),
      };
    }),
  };
}

function traceTodos(header, state) {
  return state.todos.map((todo) => ({ ...header.todos[todo.index], subscription: todo.subscription, window: todo.window,
    status: todo.status, occurredOn: todo.occurredOn, intent: todo.intent }));
}

function parseEdge(graph, number) {
  const [src, action, target, delta, mode, occurredOn, outcome, dst] = graph.edges[number].split(" ");
  const from = graph.states[Number(src)];
  const trace = { epoch: graph.header.epoch, today: from.today, serverToday: from.serverToday,
    todos: traceTodos(graph.header, from) };
  const expect = outcome === "ok" ? { ok: true, todos: traceTodos(graph.header, graph.states[Number(dst)]) }
    : { ok: false, error: outcome };
  const step = { action, target, expect };
  if (delta !== "-") Object.assign(step, { delta: Number(delta), mode });
  if (occurredOn !== "-") step.occurredOn = Number(occurredOn);
  return { number, trace, step };
}

async function replayEdge(edge) {
  const docs = seedDocs(edge.trace);
  const before = currentState(edge.trace, docs);
  const outcome = await runShift(edge.trace, docs, edge.step);
  return stepDifferences(edge.trace, docs, edge.step, outcome, before);
}

// Runs every edge and sorts the result: not run (Complete, Revert), matched, a known difference per rule and
// signature, or an unexplained difference.
async function replayGraph(graph, knownDifferences) {
  const result = { notRun: {}, matched: 0, known: new Map(), unexplained: [] };
  for (let number = 0; number < graph.edges.length; number += 1) {
    const edge = parseEdge(graph, number);
    if (!["ShiftSolo", "ShiftChain"].includes(edge.step.action)) {
      if (!UNSUPPORTED_ALLOWLIST[edge.step.action]) assert.fail(`UNSUPPORTED ${edge.step.action} at edge ${number}`);
      result.notRun[edge.step.action] = (result.notRun[edge.step.action] || 0) + 1;
      continue;
    }
    const differs = await replayEdge(edge);
    const rule = knownDifferences.find((known) => known.matches(edge));
    if (!differs.length) {
      result.matched += 1;
    } else if (rule && differs.every((signature) => OUTCOME_ONLY.test(signature))) {
      const key = rule.rule + " " + differs.join(",");
      if (!result.known.has(key)) result.known.set(key, []);
      result.known.get(key).push(number);
    } else {
      result.unexplained.push(`edge ${number} (${graph.edges[number]}): ${differs.join(",")}`);
    }
  }
  return result;
}

function signatureSummary(result) {
  const summary = {};
  for (const [key, numbers] of [...result.known.entries()].sort()) {
    summary[key] = { edges: numbers.length, sha256: sha(numbers.join("\n")) };
  }
  return summary;
}

function pinnedSummary(knownDifferences) {
  const summary = {};
  for (const known of knownDifferences) {
    for (const [signature, pinned] of Object.entries(known.signatures)) summary[known.rule + " " + signature] = pinned;
  }
  return Object.fromEntries(Object.entries(summary).sort());
}

const graph = loadGraph();

test("the state graph fixtures hold every edge graph.json counts", () => {
  const { counts } = graph.header;
  assert.equal(graph.header.model, "FuzzyDateScheduler");
  assert.equal(graph.states.length, counts.states);
  assert.equal(graph.edges.length, counts.edges);
  assert.equal(new Set(graph.edges.map((line) => line.split(" ")[0])).size, counts.sources);
});

test("every edge of the core state graph replays through the server shift path", async (t) => {
  const result = await replayGraph(graph, KNOWN_DIFFERENCES);
  const found = signatureSummary(result);
  const run = result.matched + [...result.known.values()].reduce((sum, numbers) => sum + numbers.length, 0)
    + result.unexplained.length;
  t.diagnostic("STATE-GRAPH node edges=" + graph.edges.length + " run=" + run + " matched=" + result.matched
    + " notRun=" + JSON.stringify(result.notRun) + " known=" + JSON.stringify(found));
  assert.deepEqual(result.unexplained.slice(0, 20), [], result.unexplained.length + " edges differ from the model with no "
    + "KNOWN_DIFFERENCES rule (first 20 shown)");
  assert.deepEqual(found, pinnedSummary(KNOWN_DIFFERENCES), "the edges that differ under a KNOWN_DIFFERENCES rule are not "
    + "the pinned set. A fix moves edges out of it (shrink or delete the rule); a new difference moves edges in");
});
