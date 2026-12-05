"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const {
  loadWorkAreas,
  scanIssues,
  parseIssue,
  specOf,
  claimMarker,
  parseClaim,
  findClaim,
  claimIsStale,
  filterIssues,
} = require("./lib/backlog");

const NOW = new Date("2026-12-04T12:00:00Z");
const COMPLETE_BODY = "Area: work\nType: feat\nSlug: add-thing\nAcceptance: it works\n";

function makeIssue(over = {}) {
  return {
    number: 1,
    title: "Do the thing",
    body: "",
    state: "OPEN",
    labels: ["ready-for-agent"],
    assignedTo: [],
    openBlockers: 0,
    comments: [],
    createdAt: "2026-12-01T00:00:00Z",
    url: "https://example.test/1",
    ...over,
  };
}

function claimText(number, { lane = "feat/work-x", machine = "imac", retry = 0 } = {}) {
  return `<!-- autopilot:claim issue=${number} lane=${lane} machine=${machine} retry=${retry} -->`;
}

function nameOf(label) {
  return typeof label === "string" ? label : label.name;
}

function fakeGh(rawIssues) {
  const calls = [];
  const exec = (argv) => {
    calls.push(argv);
    if (argv[1] === "issue" && argv[2] === "list") {
      const at = argv.indexOf("--label");
      const label = at >= 0 ? argv[at + 1] : null;
      return JSON.stringify(rawIssues.filter((issue) => !label || (issue.labels || []).map(nameOf).includes(label)));
    }
    return "";
  };
  exec.calls = calls;
  return exec;
}

test("loadWorkAreas drops comment and blank lines", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "work-areas-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "work-areas.txt");
  fs.writeFileSync(file, "# a comment\nwork\n\n  lane  \ngate # trailing comment\n");
  assert.deepEqual(loadWorkAreas(file), ["work", "lane", "gate"]);
});

test("scanIssues issues one gh argv, no search filter, and parses the JSON", () => {
  const raw = [
    {
      number: 7,
      title: "Add a thing",
      body: "Body",
      state: "OPEN",
      labels: [{ name: "ready-for-agent" }, { name: "size:small" }],
      createdAt: "2026-12-01T00:00:00Z",
      url: "https://example.test/7",
      comments: [{ body: "hello", createdAt: "2026-12-02T00:00:00Z" }],
      assignedTo: [],
    },
  ];
  const exec = fakeGh(raw);
  const issues = scanIssues(exec, { repo: "owner/repo", limit: 5 });
  assert.equal(issues.length, 1);
  assert.equal(issues[0].number, 7);
  assert.deepEqual(issues[0].labels, ["ready-for-agent", "size:small"]);
  assert.deepEqual(issues[0].assignedTo, []);
  assert.deepEqual(issues[0].comments, [{ body: "hello", createdAt: "2026-12-02T00:00:00Z" }]);
  const argv = exec.calls[0];
  assert.equal(argv[0], "gh");
  assert.ok(argv.includes("--label") && argv.includes("ready-for-agent"));
  assert.ok(argv.includes("--limit") && argv.includes("5"));
  assert.ok(!argv.includes("--search"), "the scan must not hide assigned issues");
  const queried = exec.calls.filter((call) => call[2] === "list").map((call) => call[call.indexOf("--label") + 1]);
  assert.deepEqual(queried, ["ready-for-agent", "agent:running"], "a claimed issue leaves the ready list, so scan running too");
});

test("parseIssue defaults missing fields and accepts string labels", () => {
  const parsed = parseIssue({ number: 3, labels: ["ready-for-agent"] });
  assert.equal(parsed.number, 3);
  assert.equal(parsed.title, "");
  assert.equal(parsed.body, "");
  assert.equal(parsed.state, "OPEN");
  assert.deepEqual(parsed.labels, ["ready-for-agent"]);
  assert.deepEqual(parsed.assignedTo, []);
  assert.equal(parsed.openBlockers, 0);
  assert.deepEqual(parsed.comments, []);
  assert.equal(parsed.createdAt, null);
  assert.equal(parsed.url, "");
});

test("specOf reads a complete spec", () => {
  const spec = specOf(COMPLETE_BODY, ["work"]);
  assert.deepEqual(spec, {
    area: "work",
    type: "feat",
    slug: "add-thing",
    acceptance: "it works",
    missing: [],
    complete: true,
  });
  assert.equal(specOf(COMPLETE_BODY, new Set(["work"])).complete, true);
  assert.equal(specOf(COMPLETE_BODY).complete, true, "an absent work area list accepts any area");
});

test("specOf names every missing reason", () => {
  const cases = [
    ["Area: \nType: feat\nSlug: a\nAcceptance: b\n", ["Area"], ["work"]],
    ["Area: web\nType: feat\nSlug: a\nAcceptance: b\n", ["area-not-in-work-areas"], ["work"]],
    ["Area: work\nType: nope\nSlug: a\nAcceptance: b\n", ["Type"], ["work"]],
    ["Area: work\nSlug: a\nAcceptance: b\n", ["Type"], ["work"]],
    ["Area: work\nType: feat\nSlug: Bad Slug\nAcceptance: b\n", ["Slug"], ["work"]],
    ["Area: work\nType: feat\nSlug: \nAcceptance: b\n", ["Slug"], ["work"]],
    ["Area: work\nType: feat\nSlug: a\n", ["Acceptance"], ["work"]],
  ];
  for (const [body, missing, areas] of cases) {
    const spec = specOf(body, areas);
    assert.deepEqual(spec.missing, missing, body);
    assert.equal(spec.complete, false, body);
  }
});

test("specOf ignores fields inside a fenced example", () => {
  const body = "```text\nArea: work\nType: feat\nSlug: add-thing\nAcceptance: x\n```\n";
  assert.deepEqual(specOf(body, ["work"]).missing, ["Area", "Type", "Slug", "Acceptance"]);
  const real = COMPLETE_BODY + "```text\nArea: wrong\n```\n";
  assert.equal(specOf(real, ["work"]).complete, true);
});

test("specOf reads an Acceptance block below an empty field", () => {
  const body = "Area: work\nType: feat\nSlug: add-thing\nAcceptance:\n- it works\n- it is fast\nArea: work\n";
  const spec = specOf(body, ["work"]);
  assert.equal(spec.acceptance, "- it works\n- it is fast");
  assert.equal(spec.complete, true);
});

test("specOf keeps Given/When/Then and URL lines in an Acceptance block", () => {
  const body = "Area: work\nType: feat\nSlug: a\nAcceptance:\nGiven: a user\nWhen: they tap\nThen: it works\nhttps://example.test/proof\n";
  const spec = specOf(body, ["work"]);
  assert.equal(spec.acceptance, "Given: a user\nWhen: they tap\nThen: it works\nhttps://example.test/proof");
  assert.equal(spec.complete, true);
});

test("specOf does not take a later section as the Acceptance", () => {
  for (const tail of ["Notes: fill this in later", "Context: this issue tracks the poller work"]) {
    const body = `Area: work\nType: feat\nSlug: a\nAcceptance:\n\n${tail}\n`;
    assert.deepEqual(specOf(body, ["work"]).missing, ["Acceptance"], tail);
  }
});

test("specOf keeps a sentence-like Acceptance line", () => {
  const body = "Area: work\nType: feat\nSlug: a\nAcceptance:\nThe command exits 0: see the log\n";
  assert.equal(specOf(body, ["work"]).acceptance, "The command exits 0: see the log");
});

test("specOf does not start an Acceptance block inside a fenced example", () => {
  const body = "Area: work\nType: feat\nSlug: a\n\nSample example:\n```text\nArea: work\nType: feat\nSlug: slug\nAcceptance:\n- describe the criteria\n```\n";
  assert.deepEqual(specOf(body, ["work"]).missing, ["Acceptance"]);
});

test("specOf keeps a fenced Acceptance block without the fence lines", () => {
  const body = "Area: work\nType: feat\nSlug: a\nAcceptance:\n```text\nnpm test passes\n```\n";
  assert.equal(specOf(body, ["work"]).acceptance, "npm test passes");
});

test("claimMarker and parseClaim round-trip the durable marker", () => {
  const marker = claimMarker({ number: 9, lane: "fix/work-y", machine: "m4", retry: 2 });
  assert.equal(marker, "<!-- autopilot:claim issue=9 lane=fix/work-y machine=m4 retry=2 -->");
  assert.deepEqual(parseClaim(marker), { number: 9, lane: "fix/work-y", machine: "m4", retry: 2 });
  assert.equal(parseClaim("no marker here"), null);
});

test("findClaim takes the latest claim and breaks ties by later position", () => {
  const issue = makeIssue({
    createdAt: "2026-01-01T00:00:00Z",
    body: claimText(1, { lane: "body" }),
    comments: [
      { body: claimText(1, { lane: "old" }), createdAt: "2026-01-02T00:00:00Z" },
      { body: claimText(1, { lane: "new" }), createdAt: "2026-01-03T00:00:00Z" },
    ],
  });
  const claim = findClaim(issue);
  assert.equal(claim.lane, "new");
  assert.equal(claim.createdAt, "2026-01-03T00:00:00Z");

  const tie = makeIssue({
    createdAt: "2026-01-01T00:00:00Z",
    body: claimText(1, { lane: "body" }),
    comments: [{ body: claimText(1, { lane: "comment" }), createdAt: "2026-01-01T00:00:00Z" }],
  });
  assert.equal(findClaim(tie).lane, "comment");
});

test("findClaim puts an invalid timestamp last", () => {
  const issue = makeIssue({
    createdAt: "2026-01-01T00:00:00Z",
    body: claimText(1, { lane: "body" }),
    comments: [{ body: claimText(1, { lane: "bad" }), createdAt: "not-a-date" }],
  });
  assert.equal(findClaim(issue).lane, "body");
});

test("claimIsStale needs a parsesable timestamp and the full ttl", () => {
  const claim = { createdAt: "2026-12-04T06:00:00Z" };
  assert.equal(claimIsStale(claim, NOW.getTime(), 6 * 60 * 60 * 1000), true, "exactly the ttl is stale");
  assert.equal(claimIsStale(claim, NOW.getTime(), 6 * 60 * 60 * 1000 + 1), false);
  assert.equal(claimIsStale({ createdAt: "bad" }, NOW.getTime(), 6 * 60 * 60 * 1000), false);
  assert.equal(claimIsStale(null, NOW.getTime(), 6 * 60 * 60 * 1000), false);
});

test("filterIssues skips closed and not-ready issues", () => {
  const closed = filterIssues([makeIssue({ state: "CLOSED" })], { now: NOW });
  assert.equal(closed.skipped[0].reason, "closed");
  const notReady = filterIssues([makeIssue({ labels: [] })], { now: NOW });
  assert.equal(notReady.skipped[0].reason, "not-ready-for-agent");
});

test("filterIssues skips a fresh running claim", () => {
  const issue = makeIssue({
    labels: ["ready-for-agent", "agent:running"],
    comments: [{ body: claimText(1), createdAt: "2026-12-04T10:00:00Z" }],
  });
  const result = filterIssues([issue], { now: NOW });
  assert.deepEqual(result.eligible, []);
  assert.deepEqual(result.skipped.map((s) => s.reason), ["claimed"]);
});

test("filterIssues reclaims a stale running claim", () => {
  const issue = makeIssue({
    body: COMPLETE_BODY,
    labels: ["ready-for-agent", "agent:running"],
    comments: [{ body: claimText(1), createdAt: "2026-12-04T00:00:00Z" }],
  });
  const result = filterIssues([issue], { now: NOW });
  assert.equal(result.eligible.length, 1);
  assert.equal(result.eligible[0].reclaim, true);
  assert.equal(result.eligible[0].claim.lane, "feat/work-x");
});

test("filterIssues reclaims a stale running claim even when assigned", () => {
  const issue = makeIssue({
    body: COMPLETE_BODY,
    labels: ["ready-for-agent", "agent:running"],
    assignedTo: ["dead-lead"],
    comments: [{ body: claimText(1), createdAt: "2026-12-04T00:00:00Z" }],
  });
  const result = filterIssues([issue], { now: NOW });
  assert.equal(result.eligible.length, 1);
  assert.equal(result.eligible[0].reclaim, true);
  assert.deepEqual(result.skipped, []);
});

test("filterIssues reclaims a stale claim that never got the running label", () => {
  const issue = makeIssue({
    body: COMPLETE_BODY,
    comments: [{ body: claimText(1), createdAt: "2026-12-04T00:00:00Z" }],
  });
  const result = filterIssues([issue], { now: NOW });
  assert.equal(result.eligible.length, 1);
  assert.equal(result.eligible[0].reclaim, true);
});

test("filterIssues skips a stale claim without the running label", () => {
  const issue = makeIssue({
    labels: [],
    comments: [{ body: claimText(1), createdAt: "2026-12-04T00:00:00Z" }],
  });
  assert.deepEqual(filterIssues([issue], { now: NOW }).skipped.map((s) => s.reason), ["stale-claim-without-running"]);
});

test("filterIssues treats a fresh claim without running as claimed", () => {
  const issue = makeIssue({
    comments: [{ body: claimText(1), createdAt: "2026-12-04T10:00:00Z" }],
  });
  assert.deepEqual(filterIssues([issue], { now: NOW }).skipped.map((s) => s.reason), ["claimed"]);
});

test("filterIssues skips running without a claim", () => {
  const issue = makeIssue({ labels: ["ready-for-agent", "agent:running"] });
  assert.deepEqual(filterIssues([issue], { now: NOW }).skipped.map((s) => s.reason), ["running-without-claim"]);
});

test("filterIssues skips a plain assigned issue", () => {
  const issue = makeIssue({ assignedTo: ["someone"] });
  assert.deepEqual(filterIssues([issue], { now: NOW }).skipped.map((s) => s.reason), ["assigned"]);
});

test("filterIssues sends an incomplete spec to needs info", () => {
  const issue = makeIssue({ body: "Area: work\nType: feat\nSlug: add-thing\n" });
  const result = filterIssues([issue], { now: NOW });
  assert.equal(result.needsInfo.length, 1);
  assert.deepEqual(result.needsInfo[0].missing, ["Acceptance"]);
});

test("filterIssues skips a blocked issue and calls the blocker count lazily", () => {
  const seen = [];
  const issues = [makeIssue({ number: 1, state: "CLOSED", body: COMPLETE_BODY }), makeIssue({ number: 2, body: COMPLETE_BODY })];
  const result = filterIssues(issues, {
    now: NOW,
    openBlockers: (issue) => {
      seen.push(issue.number);
      return issue.number === 2 ? 1 : 0;
    },
  });
  assert.deepEqual(seen, [2], "closed issues never reach the blocker count");
  assert.deepEqual(result.skipped.map((s) => s.reason), ["closed", "blocked"]);
});

test("filterIssues accepts a complete unclaimed issue", () => {
  const result = filterIssues([makeIssue({ body: COMPLETE_BODY })], { now: NOW, workAreas: ["work"] });
  assert.equal(result.eligible.length, 1);
  assert.equal(result.eligible[0].reclaim, false);
  assert.equal(result.eligible[0].claim, null);
  assert.equal(result.eligible[0].spec.slug, "add-thing");
});
