"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { rank, pickNext } = require("./lib/next");
const {
  defaultExec,
  hasHoldLabel,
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
  return {
    issue: makeIssue({ number: over.number === undefined ? 1 : over.number, ...over }),
    spec: { type: "feat", area: "work", slug: "x" },
    claim: null,
    reclaim: false,
  };
}

function nameOf(label) {
  return typeof label === "string" ? label : label.name;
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

function fakeGh(rawIssues, blockers = () => "0") {
  const calls = [];
  const exec = (argv) => {
    calls.push(argv);
    if (argv[1] === "issue" && argv[2] === "list") {
      const at = argv.indexOf("--label");
      const label = at >= 0 ? argv[at + 1] : null;
      return JSON.stringify(rawIssues.filter((issue) => !label || (issue.labels || []).map(nameOf).includes(label)));
    }
    if (argv[1] === "api") return blockers(argv);
    return "";
  };
  exec.calls = calls;
  return exec;
}

// A gh that remembers claim comments and label edits, so two ticks can run against the same backlog.
function statefulGh(issues) {
  const calls = [];
  let clock = null;
  const exec = (argv) => {
    calls.push(argv);
    if (argv[1] === "issue" && argv[2] === "list") {
      const at = argv.indexOf("--label");
      const label = at >= 0 ? argv[at + 1] : null;
      return JSON.stringify(issues.filter((issue) => issue.state === "OPEN" && (!label || issue.labels.includes(label))).map((issue) => ({ ...issue, labels: issue.labels.map((name) => ({ name })) })));
    }
    if (argv[1] === "api") return "0";
    const issue = issues.find((row) => row.number === Number(argv[3]));
    if (argv[2] === "comment") issue.comments.push({ body: argv[argv.length - 1], createdAt: clock });
    if (argv[2] === "edit") {
      for (let i = 0; i < argv.length; i += 1) {
        if (argv[i] === "--add-label" && !issue.labels.includes(argv[i + 1])) issue.labels.push(argv[i + 1]);
        if (argv[i] === "--remove-label") issue.labels = issue.labels.filter((label) => label !== argv[i + 1]);
      }
    }
    return "";
  };
  exec.calls = calls;
  exec.setClock = (iso) => {
    clock = iso;
  };
  return exec;
}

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

test("defaultExec reads more than a one MiB buffer", () => {
  const out = defaultExec([process.execPath, "-e", "process.stdout.write('a'.repeat(2 * 1024 * 1024))"]);
  assert.equal(out.length, 2 * 1024 * 1024);
});

test("hasHoldLabel reads the open HOLD label", () => {
  assert.equal(hasHoldLabel(fakeGh([{ number: 1, state: "OPEN", labels: [{ name: "HOLD" }] }]), "owner/repo"), true);
  assert.equal(hasHoldLabel(fakeGh([]), "owner/repo"), false);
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

test("triageNeedsInfo converges labels once the marker exists", () => {
  const exec = fakeGh([]);
  const item = {
    issue: makeIssue({ number: 8, comments: [{ body: "x\n<!-- autopilot:needs-info issue=8 -->\n" }] }),
    missing: ["Acceptance"],
  };
  const out = triageNeedsInfo(exec, { repo: "owner/repo", item, now: NOW });
  assert.equal(out.actioned, true);
  assert.equal(out.reason, "labels-converged");
  assert.equal(exec.calls.length, 1);
  assert.equal(exec.calls[0][2], "edit");
  assert.ok(exec.calls[0].includes("needs-info"));
  assert.ok(exec.calls[0].includes("--remove-label") && exec.calls[0].includes("ready-for-agent"));
});

test("triageNeedsInfo is idempotent once the marker exists", () => {
  const exec = fakeGh([]);
  const item = {
    issue: makeIssue({ number: 8, labels: ["needs-info"], comments: [{ body: "<!-- autopilot:needs-info issue=8 -->" }] }),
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
  assert.equal(exec.calls.length, 2, "only the two scans ran");
  assert.ok(exec.calls.every((call) => call[2] === "list"));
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

test("a stale claim is reclaimed on a later tick after the claim moved the labels", () => {
  const issues = [{ number: 1, title: "Do", body: COMPLETE_BODY, state: "OPEN", labels: ["ready-for-agent"], assignedTo: [], openBlockers: 0, comments: [], createdAt: "2026-12-01T00:00:00Z", url: "" }];
  const exec = statefulGh(issues);
  exec.setClock("2026-12-04T00:00:00Z");
  const first = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: new Date("2026-12-04T00:00:00Z") });
  assert.equal(first.claimed.number, 1);
  assert.deepEqual(issues[0].labels, ["agent:running"]);
  const again = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: new Date("2026-12-04T08:00:00Z") });
  assert.equal(again.claimed.number, 1, "the running label puts it back in the scan and the stale claim is reclaimed");
});

test("tick keeps the retry count on a reclaim", () => {
  const raw = [
    {
      number: 4,
      title: "R",
      body: COMPLETE_BODY,
      state: "OPEN",
      labels: [{ name: "agent:running" }],
      comments: [{ body: claimText(4, { lane: "feat/work-x", retry: 1 }), createdAt: "2026-12-04T00:00:00Z" }],
      assignedTo: ["dead-lead"],
      createdAt: "2026-12-01T00:00:00Z",
    },
  ];
  const exec = fakeGh(raw);
  const result = tick({ exec, repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW });
  assert.equal(result.claimed.number, 4);
  const comment = exec.calls.find((call) => call[2] === "comment");
  assert.match(comment[comment.length - 1], /retry=1/);
});

test("tick accepts a numeric now", () => {
  const result = tick({ exec: fakeGh([]), repo: "owner/repo", machine: "imac", workAreas: ["work"], now: NOW.getTime() });
  assert.equal(result.at, NOW.toISOString());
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

test("main stops on the HOLD label without writing", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-hold-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-home-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  t.mock.method(os, "homedir", () => home);
  const areas = path.join(dir, "work-areas.txt");
  fs.writeFileSync(areas, "work\n");
  const raw = [
    { number: 5, title: "Stop", state: "OPEN", labels: [{ name: "HOLD" }], comments: [], assignedTo: [] },
    { number: 7, title: "Do", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] },
  ];
  const exec = fakeGh(raw);
  const run = capture(() => main(["--repo", "owner/repo", "--machine", "imac", "--work-areas", areas], { exec, env: {}, now: NOW }));
  assert.equal(run.code, 0);
  assert.match(run.out, /HOLD: yes/);
  assert.match(run.out, /Claimed: none \(hold\)/);
  assert.ok(exec.calls.every((call) => call[2] !== "edit" && call[2] !== "comment"));
});

// S2: the autopilot honors the same HOLD file train.sh and the guard read, including a relocated autopilot dir.
test("main stops on a HOLD file in PARENTODO_AUTOPILOT_DIR", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-dirhold-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "autopilot-home-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  t.mock.method(os, "homedir", () => home);
  const areas = path.join(dir, "work-areas.txt");
  fs.writeFileSync(areas, "work\n");
  const auto = path.join(dir, "auto");
  fs.mkdirSync(auto);
  fs.writeFileSync(path.join(auto, "HOLD"), "stop\n");
  const raw = [{ number: 7, title: "Do", body: COMPLETE_BODY, state: "OPEN", labels: [{ name: "ready-for-agent" }], comments: [], assignedTo: [] }];
  const exec = fakeGh(raw);
  const run = capture(() => main(["--repo", "owner/repo", "--machine", "imac", "--work-areas", areas], { exec, env: { PARENTODO_AUTOPILOT_DIR: auto }, now: NOW }));
  assert.equal(run.code, 0);
  assert.match(run.out, /HOLD: yes/);
  assert.ok(exec.calls.every((call) => call[2] !== "edit" && call[2] !== "comment"));
});
