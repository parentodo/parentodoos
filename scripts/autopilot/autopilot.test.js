"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const {
  SIX_HOURS_MS,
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
const { rank, pickNext } = require("./lib/next");
const {
  defaultExec,
  openBlockerCount,
  laneOf,
  claimIssue,
  triageNeedsInfo,
  tick,
  morningReport,
  main,
} = require("./autopilot");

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

function entry(over = {}) {
  const num = over.number === undefined ? 1 : over.number;
  return {
    issue: makeIssue({ number: num, ...over }),
    spec: { type: "feat", area: "work", slug: "x" },
    claim: null,
    reclaim: false,
  };
}

function capture(fn) {
  const out = [];
  const err = [];
  const realOut = process.stdout.write;
  const realErr = process.stderr.write;
  process.stdout.write = (chunk) => {
    out.push(String(chunk));
    return true;
  };
  process.stderr.write = (chunk) => {
    err.push(String(chunk));
    return true;
  };
  try {
    return { code: fn(), out: out.join(""), err: err.join("") };
  } finally {
    process.stdout.write = realOut;
    process.stderr.write = realErr;
  }
}

// A fake gh: issue list returns the given raw JSON, api returns the blocker count.
function fakeGh(rawIssues, blockers = () => "0") {
  const calls = [];
  const exec = (argv) => {
    calls.push(argv);
    if (argv[1] === "issue" && argv[2] === "list") return JSON.stringify(rawIssues);
    if (argv[1] === "api") return blockers(argv);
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
  assert.equal(claimIsStale(claim, NOW.getTime(), SIX_HOURS_MS), true, "exactly the ttl is stale");
  assert.equal(claimIsStale(claim, NOW.getTime(), SIX_HOURS_MS + 1), false);
  assert.equal(claimIsStale({ createdAt: "bad" }, NOW.getTime(), SIX_HOURS_MS), false);
  assert.equal(claimIsStale(null, NOW.getTime(), SIX_HOURS_MS), false);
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

test("filterIssues skips a stale claim without the running label", () => {
  const issue = makeIssue({
    comments: [{ body: claimText(1), createdAt: "2026-12-04T00:00:00Z" }],
  });
  const result = filterIssues([issue], { now: NOW });
  assert.deepEqual(result.skipped.map((s) => s.reason), ["stale-claim-without-running"]);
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

test("rank oldest sorts by createdAt then number, invalid dates first", () => {
  const items = [entry({ number: 2, createdAt: "2026-12-02T00:00:00Z" }), entry({ number: 1, createdAt: "2026-12-01T00:00:00Z" }), entry({ number: 5, createdAt: null })];
  assert.deepEqual(rank(items, "oldest").map((i) => i.issue.number), [5, 1, 2]);
});

test("rank newest sorts by createdAt descending, invalid dates last", () => {
  const items = [entry({ number: 1, createdAt: "2026-12-01T00:00:00Z" }), entry({ number: 2, createdAt: "2026-12-02T00:00:00Z" }), entry({ number: 5, createdAt: null })];
  assert.deepEqual(rank(items, "newest").map((i) => i.issue.number), [2, 1, 5]);
});

test("rank priority puts high, medium, low first and ties by oldest", () => {
  const items = [
    entry({ number: 1, createdAt: "2026-12-01T00:00:00Z" }),
    entry({ number: 2, createdAt: "2026-12-02T00:00:00Z", labels: ["ready-for-agent", "priority:low"] }),
    entry({ number: 3, createdAt: "2026-12-03T00:00:00Z", labels: ["ready-for-agent", "priority:high"] }),
    entry({ number: 4, createdAt: "2026-12-04T00:00:00Z", labels: ["ready-for-agent", "priority:medium"] }),
  ];
  assert.deepEqual(rank(items, "priority").map((i) => i.issue.number), [3, 4, 2, 1]);
});

test("rank small puts size:small first and ties by oldest", () => {
  const items = [
    entry({ number: 1, createdAt: "2026-12-01T00:00:00Z" }),
    entry({ number: 2, createdAt: "2026-12-02T00:00:00Z", labels: ["ready-for-agent", "size:small"] }),
    entry({ number: 3, createdAt: "2026-12-03T00:00:00Z" }),
  ];
  assert.deepEqual(rank(items, "small").map((i) => i.issue.number), [2, 1, 3]);
});

test("rank rejects an unknown order", () => {
  assert.throws(() => rank([], "bogus"), /unknown order: bogus/);
});

test("pickNext honours capacity and returns the head or null", () => {
  const items = [entry({ number: 2, createdAt: "2026-12-02T00:00:00Z" }), entry({ number: 1, createdAt: "2026-12-01T00:00:00Z" })];
  assert.equal(pickNext(items).issue.number, 1);
  assert.equal(pickNext(items, { order: "newest" }).issue.number, 2);
  assert.equal(pickNext(items, { capacity: false }), null);
  assert.equal(pickNext([]), null);
});

test("openBlockerCount reads the dependency summary and defaults to zero", () => {
  const calls = [];
  const exec = (argv) => {
    calls.push(argv);
    return " 3 \n";
  };
  assert.equal(openBlockerCount(exec, { repo: "owner/repo", number: 12 }), 3);
  assert.equal(calls[0][0], "gh");
  assert.ok(calls[0].includes(".issue_dependencies_summary.blocked_by"));
  assert.equal(openBlockerCount(() => "not-a-number", { repo: "owner/repo", number: 1 }), 0);
});

test("laneOf builds type/area-slug", () => {
  assert.equal(laneOf({ type: "fix", area: "work", slug: "a-b" }), "fix/work-a-b");
});

test("defaultExec returns stdout and throws stderr on a nonzero status", () => {
  assert.equal(defaultExec([process.execPath, "-e", "process.stdout.write('ok')"]), "ok");
  assert.throws(() => defaultExec([process.execPath, "-e", "process.stderr.write('boom'); process.exit(3)"]), /boom/);
});

test("claimIssue comments first, then edits one issue", () => {
  const exec = fakeGh([]);
  const item = entry({ number: 4, body: COMPLETE_BODY });
  const out = claimIssue(exec, { repo: "owner/repo", item, lane: "feat/work-x", machine: "imac" });
  assert.equal(out.claimed, true);
  assert.deepEqual(out.actions, [{ kind: "comment" }, { kind: "edit" }]);
  assert.equal(exec.calls[0][0], "gh");
  assert.equal(exec.calls[0][2], "comment");
  assert.equal(exec.calls[0][3], "4");
  assert.match(exec.calls[0][exec.calls[0].length - 1], /autopilot:claim issue=4 lane=feat\/work-x machine=imac retry=0/);
  const edit = exec.calls.find((c) => c[1] === "issue" && c[2] === "edit");
  assert.ok(edit[0] === "gh" && edit.includes("--add-assignee"));
  assert.ok(edit.includes("--add-label") && edit.includes("agent:running"));
  assert.ok(edit.includes("--remove-label") && edit.includes("ready-for-agent"));
});

test("claimIssue writes nothing when the item is already claimed", () => {
  const exec = fakeGh([]);
  const item = { ...entry({ number: 4 }), claim: { lane: "feat/work-x" }, reclaim: false };
  const out = claimIssue(exec, { repo: "owner/repo", item, lane: "feat/work-x", machine: "imac" });
  assert.deepEqual(out, { claimed: false, reason: "already-claimed", actions: [] });
  assert.equal(exec.calls.length, 0);
});

test("claimIssue removes the ready label only when the issue holds it", () => {
  const exec = fakeGh([]);
  const item = entry({ number: 4, labels: ["agent:running"] });
  claimIssue(exec, { repo: "owner/repo", item, lane: "feat/work-x", machine: "imac" });
  const edit = exec.calls.find((c) => c[1] === "issue" && c[2] === "edit");
  assert.ok(!edit.includes("--remove-label"), "nothing to remove");
});

test("claimIssue prefixes the reclaim line and the old lane", () => {
  const exec = fakeGh([]);
  const item = { ...entry({ number: 4 }), claim: { lane: "old/lane" }, reclaim: true };
  claimIssue(exec, { repo: "owner/repo", item, lane: "feat/work-x", machine: "imac" });
  const body = exec.calls[0][exec.calls[0].length - 1];
  assert.equal(body, "Reclaiming a stale claim (was lane=old/lane).\n\n" + claimText(4));
});

test("triageNeedsInfo is idempotent once the marker exists", () => {
  const exec = fakeGh([]);
  const item = {
    issue: makeIssue({ number: 8, comments: [{ body: "x\n<!-- autopilot:needs-info issue=8 -->\n" }] }),
    missing: ["Acceptance"],
  };
  const out = triageNeedsInfo(exec, { repo: "owner/repo", item, now: NOW });
  assert.deepEqual(out, { actioned: false, reason: "already-triaged", actions: [] });
  assert.equal(exec.calls.length, 0);
});

test("triageNeedsInfo comments the missing fields then edits labels", () => {
  const exec = fakeGh([]);
  const item = { issue: makeIssue({ number: 8 }), missing: ["Slug", "Acceptance"] };
  const out = triageNeedsInfo(exec, { repo: "owner/repo", item, now: NOW });
  assert.equal(out.actioned, true);
  assert.equal(exec.calls[0][2], "comment");
  assert.equal(
    exec.calls[0][exec.calls[0].length - 1],
    "Autopilot cannot start: the issue spec is incomplete.\n\nMissing: Slug, Acceptance\n\n<!-- autopilot:needs-info issue=8 -->",
  );
  const edit = exec.calls.find((c) => c[1] === "issue" && c[2] === "edit");
  assert.ok(edit.includes("--add-label") && edit.includes("needs-info"));
  assert.ok(edit.includes("--remove-label") && edit.includes("ready-for-agent"));
});

test("tick under hold scans but writes nothing", () => {
  const exec = fakeGh([{ number: 1, title: "x", body: "", state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }]);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW, hold: true });
  assert.equal(result.noClaimReason, "hold");
  assert.equal(result.claimed, null);
  assert.equal(exec.calls.length, 1, "only the scan ran");
  assert.equal(exec.calls[0][2], "list");
});

test("tick under no capacity scans but writes nothing", () => {
  const exec = fakeGh([{ number: 1, title: "x", body: "", state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }]);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW, capacity: false });
  assert.equal(result.noClaimReason, "no-capacity");
  assert.ok(exec.calls.every((c) => c[2] !== "edit" && c[2] !== "comment"));
});

test("tick dry run marks the pick without writing", () => {
  const raw = [{ number: 3, title: "Add", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }];
  const exec = fakeGh(raw);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW, dryRun: true });
  assert.deepEqual(result.claimed, { number: 3, title: "Add", lane: "feat/work-add-thing", dryRun: true });
  assert.ok(exec.calls.every((c) => c[2] !== "edit" && c[2] !== "comment"));
});

test("tick claims the oldest eligible issue", () => {
  const raw = [
    { number: 9, title: "Newer", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], createdAt: "2026-12-03T00:00:00Z", assignedTo: [] },
    { number: 2, title: "Older", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], createdAt: "2026-12-01T00:00:00Z", assignedTo: [] },
  ];
  const exec = fakeGh(raw);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW });
  assert.equal(result.claimed.number, 2);
  assert.equal(result.claimed.lane, "feat/work-add-thing");
  assert.equal(result.noClaimReason, null);
  assert.equal(result.scanned, 2);
  assert.deepEqual(result.eligible, [9, 2], "eligible keeps the scan order");
  assert.ok(exec.calls.some((c) => c[2] === "comment" && c[3] === "2"));
  assert.ok(exec.calls.some((c) => c[1] === "issue" && c[2] === "edit" && c[3] === "2"));
});

test("tick triages a needs-info issue", () => {
  const raw = [{ number: 6, title: "Gap", body: "Area: work\nType: feat\nSlug: x\n", state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }];
  const exec = fakeGh(raw);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW });
  assert.equal(result.claimed, null);
  assert.equal(result.noClaimReason, "nothing-eligible");
  assert.deepEqual(result.needsInfo, [{ number: 6, missing: ["Acceptance"] }]);
  assert.deepEqual(result.actions, [{ issue: 6, kind: "needs-info", actioned: true, reason: undefined }]);
  assert.ok(exec.calls.some((c) => c[2] === "comment" && c[3] === "6"));
});

test("morningReport renders every line in a fixed order", () => {
  const result = {
    at: "2026-12-04T12:00:00.000Z",
    repo: "owner/repo",
    machine: "imac",
    hold: false,
    capacity: true,
    scanned: 3,
    eligible: [5, 2],
    needsInfo: [{ number: 4, missing: ["Slug", "Acceptance"] }],
    skipped: [
      { number: 3, reason: "assigned" },
      { number: 1, reason: "closed" },
    ],
    claimed: { number: 2, title: "Do", lane: "feat/work-x" },
    noClaimReason: null,
    actions: [],
  };
  assert.deepEqual(morningReport(result).split("\n"), [
    "Autopilot morning report 2026-12-04T12:00:00.000Z",
    "HOLD: no",
    "Capacity: ok",
    "Scanned: 3",
    "Claimed: #2 Do lane=feat/work-x",
    "Needs info: #4 (Slug, Acceptance)",
    "Skipped: #1 closed; #3 assigned",
    "Eligible left: #2, #5",
  ]);
});

test("morningReport says none for an empty, held run", () => {
  const result = {
    at: "2026-12-04T12:00:00.000Z",
    hold: true,
    capacity: false,
    scanned: 0,
    eligible: [],
    needsInfo: [],
    skipped: [],
    claimed: null,
    noClaimReason: "hold",
    actions: [],
  };
  assert.deepEqual(morningReport(result).split("\n"), [
    "Autopilot morning report 2026-12-04T12:00:00.000Z",
    "HOLD: yes",
    "Capacity: none",
    "Scanned: 0",
    "Claimed: none (hold)",
    "Needs info: none",
    "Skipped: none",
    "Eligible left: none",
  ]);
});

test("main ticks over a fake gh and prints the report", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-main-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-home-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  t.mock.method(os, "homedir", () => home);
  const areas = path.join(dir, "work-areas.txt");
  fs.writeFileSync(areas, "work\n");
  const raw = [{ number: 7, title: "Do", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }];
  const exec = fakeGh(raw);
  const run = capture(() =>
    main(["--dry-run", "--repo", "owner/repo", "--machine", "imac", "--work-areas", areas], { exec, env: {}, now: NOW }),
  );
  assert.equal(run.code, 0);
  assert.match(run.out, /^Autopilot morning report 2026-12-04T12:00:00\.000Z/);
  assert.match(run.out, /Claimed: #7 Do lane=feat\/work-add-thing/);
  assert.ok(exec.calls.every((c) => c[2] !== "edit" && c[2] !== "comment"), "dry run writes nothing");
});

test("main prints JSON with --json", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-json-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-home-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  t.mock.method(os, "homedir", () => home);
  const areas = path.join(dir, "work-areas.txt");
  fs.writeFileSync(areas, "work\n");
  const exec = fakeGh([]);
  const run = capture(() => main(["--dry-run", "--json", "--machine", "imac", "--work-areas", areas], { exec, env: {}, now: NOW }));
  assert.equal(run.code, 0);
  const parsed = JSON.parse(run.out);
  assert.equal(parsed.repo, "parentodo/parentodoos");
  assert.equal(parsed.at, "2026-12-04T12:00:00.000Z");
});

test("main reports a thrown error and returns 1", (t) => {
  const run = capture(() => main(["bogus"], { exec: () => "[]", env: {}, now: NOW }));
  assert.equal(run.code, 1);
  assert.equal(run.err, "autopilot: unknown subcommand: bogus\n");
});
