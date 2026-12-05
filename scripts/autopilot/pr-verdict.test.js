"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { spawnSync } = require("node:child_process");

const {
  CONDITIONS,
  evaluateConditions,
  recommend,
  recommendWithReason,
  ANGLE_LANES,
  trustHits,
  needsLiveProof,
} = require("./lib/pr-conditions");
const { cardId, buildCard, renderCard, renderDesignerBlock } = require("./lib/verdict-card");

const D = "a".repeat(40);
const H = "b".repeat(40);
const T2 = "c".repeat(40);
const MOVED = "d".repeat(40);
const NOW = "2026-12-04T00:00:00.000Z";
const CLI = path.join(__dirname, "pr-verdict.js");
const PR_URL = "https://github.com/parentodo/parentodoos/pull/162";

function angleLanes(patch = {}) {
  const lanes = {};
  for (const key of ANGLE_LANES) lanes[key] = { status: "PASS", evidence: `${key} reviewed` };
  return { ...lanes, ...patch };
}

function facts(patch = {}) {
  return {
    pr: {
      number: 162,
      url: PR_URL,
      title: "pr-verdict",
      state: "OPEN",
      isDraft: false,
      isCrossRepository: false,
      baseRefName: "dev/build",
      headRefName: "feat/scripts-pr-verdict-writer",
      headRefOid: H,
      author: "maceopark",
      labels: [],
      blockers: [],
    },
    range: {
      base: D,
      head: H,
      headRef: "refs/pull/162/head",
      paths: [{ path: "docs/plans/process/autopilot-merge-train-2026-12-03.md", status: "M" }],
      newTopLevel: [],
      newTargets: [],
    },
    base: { expected: D, current: D },
    merge: { tree: T2, conflict: false },
    gate: {
      kind: "full",
      required: "full",
      pass: true,
      stamp: `refs/gates/full/${T2}`,
      skips: [],
      softFail: [],
    },
    test: {
      session: "session-reviewer",
      author: "session-author",
      cmd: "node --test scripts/autopilot/pr-verdict.test.js",
      output: "34 pass, 0 fail",
      result: "pass",
      ranAt: "H",
    },
    review: {
      reviewer: "reviewer-session-1",
      author: "session-author",
      receipt: "receipt.json",
      range: `${D}..${H}`,
      verdict: "APPROVE",
      requestChangesOpen: false,
    },
    angles: angleLanes(),
    liveProof: { needed: false, kind: null, artifact: null },
    followups: [],
    ownerQuestions: [],
    stop: { hold: false, ownerGate: false, gateBan: null },
    designer: {
      whatChanges: "adds the verdict card CLI",
      screens: "none",
      tested: "unit tests only",
      safeToMerge: "yes",
    },
    cardTime: NOW,
    ...patch,
  };
}

function conditionById(conditions, id) {
  return conditions.find((condition) => condition.id === id);
}

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "pr-verdict-test-"));
}

function runCli(args, options = {}) {
  return spawnSync(process.execPath, [CLI, ...args], { encoding: "utf8", ...options });
}

test("conditions 1-13 are declared with ids, keys, labels, and phases", () => {
  assert.equal(CONDITIONS.length, 13);
  assert.deepEqual(
    CONDITIONS.map((condition) => condition.id),
    [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13],
  );
  assert.equal(CONDITIONS[11].phase, "post-merge");
  assert.equal(CONDITIONS[12].phase, "merge-time");
  for (const condition of CONDITIONS.slice(0, 11)) assert.equal(condition.phase, "pre-merge");
  assert.deepEqual(ANGLE_LANES, [
    "correctness/domain",
    "security/data",
    "tests/evidence",
    "ui/ux/a11y",
    "design/docs",
  ]);
});

test("conditions 1-11 pass on complete facts and 12-13 are pending", () => {
  const evaluated = evaluateConditions(facts());
  for (let id = 1; id <= 11; id += 1) {
    if (id === 10) continue;
    const condition = conditionById(evaluated, id);
    assert.equal(condition.status, "PASS", `condition ${id} ${condition.key}: ${condition.reason}`);
  }
  assert.equal(conditionById(evaluated, 12).status, "PENDING");
  assert.match(conditionById(evaluated, 12).reason, /merge-guard\.js/);
  assert.match(conditionById(evaluated, 12).reason, /MERGED/);
  assert.match(conditionById(evaluated, 12).reason, /ancestor of origin\/dev\/build/);
  assert.equal(conditionById(evaluated, 13).status, "PENDING");
  assert.match(conditionById(evaluated, 13).reason, /scripts\/autopilot\/preflight\.sh 162 --as/);
  assert.match(conditionById(evaluated, 13).reason, /never calls a merge|never runs a merge/);
});

test("each condition has a non-PASS case", () => {
  const cases = [
    [1, "draft", (f) => { f.pr.isDraft = true; }, "BLOCK"],
    [1, "cross repository", (f) => { f.pr.isCrossRepository = true; }, "BLOCK"],
    [1, "wrong base", (f) => { f.pr.baseRefName = "main"; }, "BLOCK"],
    [1, "open blocker", (f) => { f.pr.blockers = [7]; }, "BLOCK"],
    [1, "bad head sha", (f) => { f.pr.headRefOid = "short"; }, "BLOCK"],
    [1, "wrong actor", (f) => { f.actor = "mallory"; }, "BLOCK"],
    [1, "designer actor on owner PR", (f) => { f.actor = "enjay99"; }, "BLOCK"],
    [2, "trust path", (f) => { f.range.paths = [{ path: "scripts/verify/run-checks.sh", status: "M" }]; }, "OWNER-GATE"],
    [2, "new top-level", (f) => { f.range.newTopLevel = ["new-area"]; }, "OWNER-GATE"],
    [2, "new target", (f) => { f.range.newTargets = ["ParentodoWidgets"]; }, "OWNER-GATE"],
    [3, "branch head ref", (f) => { f.range.headRef = "refs/heads/feat/x"; }, "BLOCK"],
    [3, "missing head ref", (f) => { delete f.range.headRef; }, "UNKNOWN"],
    [3, "short base sha", (f) => { f.range.base = "abc"; }, "UNKNOWN"],
    [4, "conflict", (f) => { f.merge.conflict = true; }, "BLOCK"],
    [4, "missing merge", (f) => { delete f.merge; }, "UNKNOWN"],
    [5, "gate failed", (f) => { f.gate.pass = false; }, "BLOCK"],
    [5, "gate skipped a row", (f) => { f.gate.skips = ["app"]; }, "BLOCK"],
    [5, "gate soft failure", (f) => { f.gate.softFail = ["render"]; }, "BLOCK"],
    [5, "gate kind does not cover required", (f) => { f.gate.kind = "design"; }, "BLOCK"],
    [5, "missing gate", (f) => { delete f.gate; }, "UNKNOWN"],
    [6, "test session is the author", (f) => { f.test.session = f.test.author; }, "BLOCK"],
    [6, "test failed", (f) => { f.test.result = "fail"; }, "BLOCK"],
    [6, "test ran at the base", (f) => { f.test.ranAt = D; }, "BLOCK"],
    [6, "missing test", (f) => { delete f.test; }, "UNKNOWN"],
    [7, "reviewer is the author", (f) => { f.review.reviewer = f.review.author; }, "BLOCK"],
    [7, "request changes still open", (f) => { f.review.requestChangesOpen = true; }, "BLOCK"],
    [7, "review range mismatch", (f) => { f.review.range = `${MOVED}..${H}`; }, "BLOCK"],
    [7, "review not approved", (f) => { f.review.verdict = "REQUEST_CHANGES"; }, "BLOCK"],
    [7, "missing review", (f) => { delete f.review; }, "UNKNOWN"],
    [8, "needed live proof missing", (f) => {
      f.range.paths = [{ path: "parentodo-web/src/app.tsx", status: "M" }];
      f.liveProof = { needed: true, kind: null, artifact: null };
    }, "UNKNOWN"],
    [8, "needed live proof has a bad kind", (f) => {
      f.range.paths = [{ path: "parentodo-ios/Parentodo/Sources/Home.swift", status: "M" }];
      f.liveProof = { needed: true, kind: "manual", artifact: "clip.mov" };
    }, "UNKNOWN"],
    [9, "hold set", (f) => { f.stop.hold = true; }, "BLOCK"],
    [9, "gate ban set", (f) => { f.stop.gateBan = "frozen"; }, "BLOCK"],
    [9, "owner gate set", (f) => { f.stop.ownerGate = true; }, "OWNER-GATE"],
    [11, "base moved", (f) => { f.base.current = MOVED; }, "STALE"],
    [11, "missing current base", (f) => { delete f.base.current; }, "UNKNOWN"],
  ];

  for (const [id, name, apply, status] of cases) {
    const input = facts();
    apply(input);
    const condition = conditionById(evaluateConditions(input), id);
    assert.equal(condition.status, status, `condition ${id} (${name}) expected ${status}, got ${condition.status}: ${condition.reason}`);
  }
});

test("condition 10 judges a built card", () => {
  const built = buildCard(facts());
  assert.equal(conditionById(built.conditions, 10).status, "PASS");

  const missingInput = facts();
  missingInput.card = { missing: ["head H"], angles: built.angles, unknownAngles: [] };
  const missing = conditionById(evaluateConditions(missingInput), 10);
  assert.equal(missing.status, "UNKNOWN");
  assert.match(missing.reason, /missing: head H/);

  const unknownInput = facts();
  unknownInput.angles = { ...facts().angles, "extra/lane": { status: "PASS", evidence: "x" } };
  unknownInput.card = { missing: [], angles: built.angles };
  const unknown = conditionById(evaluateConditions(unknownInput), 10);
  assert.equal(unknown.status, "BLOCK");
  assert.match(unknown.reason, /extra\/lane/);
});

test("condition 1 checks the merge actor when one is present", () => {
  const allowed = facts({ actor: "maceopark" });
  assert.equal(conditionById(evaluateConditions(allowed), 1).status, "PASS");

  const designer = facts();
  designer.pr.author = "enjay99";
  designer.actor = "enjay99";
  assert.equal(conditionById(evaluateConditions(designer), 1).status, "PASS");

  const missing = facts();
  delete missing.actor;
  const condition = conditionById(evaluateConditions(missing), 1);
  assert.equal(condition.status, "PASS");
  assert.match(condition.reason, /actor checked at preflight \(criterion 13\)/);
});

test("trust hits and live proof needs follow the path set", () => {
  const hits = trustHits(facts({
    range: {
      ...facts().range,
      paths: [
        { path: "scripts/verify/run-checks.sh", status: "M" },
        { path: "docs/policies/operations/autopilot-train.md", status: "M" },
        { path: "docs/plans/process/x.md", status: "M" },
      ],
      newTopLevel: ["widgets"],
      newTargets: ["WidgetTarget"],
    },
  }));
  assert.deepEqual(hits.sort(), [
    "WidgetTarget",
    "docs/policies/operations/autopilot-train.md",
    "scripts/verify/run-checks.sh",
    "widgets",
  ].sort());

  assert.equal(needsLiveProof(facts()), false);
  assert.equal(needsLiveProof(facts({
    range: { ...facts().range, paths: [{ path: "parentodo-web/src/app.tsx", status: "M" }] },
  })), true);
  assert.equal(needsLiveProof(facts({
    range: { ...facts().range, paths: [{ path: "parentodo-ios/Parentodo/Sources/Home.swift", status: "M" }] },
  })), true);
  assert.equal(needsLiveProof(facts({
    range: { ...facts().range, paths: [{ path: "parentodo-ios/Parentodo/Resources/Localizable.xcstrings", status: "M" }] },
  })), true);
});

test("recommendation precedence is BLOCKED over OWNER-GATE over UNKNOWN over MERGE-READY", () => {
  const ready = buildCard(facts());
  assert.equal(ready.recommendation, "MERGE-READY");

  const blockedFacts = facts();
  blockedFacts.pr.isDraft = true;
  blockedFacts.range.paths = [{ path: "scripts/verify/run-checks.sh", status: "M" }];
  const blocked = buildCard(blockedFacts);
  assert.equal(blocked.recommendation, "BLOCKED");
  assert.match(blocked.reason, /draft|scope/i);

  const ownerFacts = facts();
  ownerFacts.range.paths = [{ path: "scripts/verify/run-checks.sh", status: "M" }];
  assert.equal(buildCard(ownerFacts).recommendation, "OWNER-GATE");

  const unknownFacts = facts();
  delete unknownFacts.gate;
  assert.equal(buildCard(unknownFacts).recommendation, "UNKNOWN");

  assert.equal(recommend(ready.conditions, facts().angles), "MERGE-READY");
  const { recommendation, reason } = recommendWithReason(blocked.conditions, blockedFacts.angles);
  assert.equal(recommendation, "BLOCKED");
  assert.equal(typeof reason, "string");
  assert.notEqual(reason, "");
});

test("a stale base maps to UNKNOWN and renders the moved sha", () => {
  const input = facts();
  input.base.current = MOVED;
  const card = buildCard(input);
  assert.equal(card.recommendation, "UNKNOWN");
  assert.deepEqual(card.stale, { isStale: true, current: MOVED });
  const text = renderCard(card);
  assert.match(text, new RegExp(`^Stale: base moved to ${MOVED}$`, "m"));
});

test("a valid omitted angle lane is neutral, a missing or empty one is UNKNOWN, a BLOCK is BLOCKED", () => {
  const omitted = facts();
  omitted.angles["design/docs"] = { omitted: "no docs changed: scripts/autopilot/pr-verdict.js" };
  assert.equal(buildCard(omitted).recommendation, "MERGE-READY");

  const emptyOmitted = facts();
  emptyOmitted.angles["design/docs"] = { omitted: "  " };
  assert.equal(buildCard(emptyOmitted).recommendation, "UNKNOWN");

  const missing = facts();
  delete missing.angles["ui/ux/a11y"];
  assert.equal(buildCard(missing).recommendation, "UNKNOWN");

  const blocked = facts();
  blocked.angles["security/data"] = { status: "BLOCK", evidence: "secret in the diff" };
  const blockedCard = buildCard(blocked);
  assert.equal(blockedCard.recommendation, "BLOCKED");
  assert.match(blockedCard.reason, /security\/data/);
});

test("card id is the first 16 hex of an independent sha256", () => {
  const expected = createHash("sha256")
    .update(`162|${D}|${H}|${T2}|refs/gates/x|receipt.json`)
    .digest("hex")
    .slice(0, 16);
  const actual = cardId({ pr: 162, base: D, head: H, tree: T2, gate: "refs/gates/x", receipt: "receipt.json" });
  assert.equal(actual, expected);
  assert.match(actual, /^[0-9a-f]{16}$/);

  const empty = createHash("sha256").update("|||||").digest("hex").slice(0, 16);
  assert.equal(cardId({}), empty);
  const built = buildCard(facts());
  assert.equal(built.cardId, cardId({
    pr: 162, base: D, head: H, tree: T2, gate: `refs/gates/full/${T2}`, receipt: "receipt.json",
  }));
});

test("the designer merge actor is appended only for the designer author without trust or owner gate", () => {
  assert.equal(buildCard(facts()).mergeActor, "owner (maceopark)");

  const designer = facts();
  designer.pr.author = "enjay99";
  assert.equal(buildCard(designer).mergeActor, "owner (maceopark) | designer (enjay99)");

  const trusted = facts();
  trusted.pr.author = "enjay99";
  trusted.range.paths = [{ path: "scripts/verify/run-checks.sh", status: "M" }];
  assert.equal(buildCard(trusted).mergeActor, "owner (maceopark)");

  const gated = facts();
  gated.pr.author = "enjay99";
  gated.stop.ownerGate = true;
  assert.equal(buildCard(gated).mergeActor, "owner (maceopark)");
});

test("renderDesignerBlock writes the four designer lines", () => {
  const lines = renderDesignerBlock({ whatChanges: "a", screens: "b", tested: "c", safeToMerge: "yes" });
  assert.deepEqual(lines, [
    "- What changes: a",
    "- Screens / Figma: b",
    "- Tested / Not covered: c",
    "- Safe to merge: yes",
  ]);
});

test("no source file can call a GitHub merge", () => {
  const sources = [
    path.join(__dirname, "pr-verdict.js"),
    path.join(__dirname, "lib", "pr-conditions.js"),
    path.join(__dirname, "lib", "verdict-card.js"),
  ];
  const forbidden = /gh["'`\s,]+pr["'`\s,]+merge/;
  for (const source of sources) {
    const text = fs.readFileSync(source, "utf8");
    assert.doesNotMatch(text, forbidden, `${path.basename(source)} must not call a merge`);
  }
});

test("the CLI calls only gh pr view and never a merge", () => {
  const dir = tempDir();
  try {
    const bin = path.join(dir, "bin");
    fs.mkdirSync(bin);
    const log = path.join(dir, "gh.log");
    const gh = path.join(bin, "gh");
    const prJson = JSON.stringify({
      number: 162,
      url: PR_URL,
      title: "pr-verdict",
      state: "OPEN",
      isDraft: false,
      isCrossRepository: false,
      baseRefName: "dev/build",
      headRefName: "feat/scripts-pr-verdict-writer",
      headRefOid: H,
      author: { login: "maceopark" },
      labels: [],
    });
    fs.writeFileSync(gh, [
      "#!/bin/sh",
      'printf \'%s\\n\' "$*" >> "$GH_LOG"',
      "cat <<'JSON'",
      prJson,
      "JSON",
      "",
    ].join("\n"));
    fs.chmodSync(gh, 0o755);

    const evidence = facts({
      pr: undefined,
      range: {
        base: D,
        head: H,
        headRef: "refs/pull/162/head",
        paths: [],
        newTopLevel: [],
        newTargets: [],
      },
    });
    delete evidence.pr;
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify(evidence));

    const result = runCli(["--pr", "162", "--evidence", evidencePath, "--hold", path.join(dir, "no-hold"), "--now", NOW], {
      cwd: dir,
      env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, GH_LOG: log },
    });
    assert.equal(result.status, 0, result.stderr);
    const logged = fs.readFileSync(log, "utf8").trim().split("\n");
    assert.equal(logged.length, 1);
    assert.match(logged[0], /^pr view 162 --json /);
    assert.doesNotMatch(logged[0], /merge/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("the CLI prints usage and exits 0 on --help", () => {
  const result = runCli(["--help"]);
  assert.equal(result.status, 0);
  assert.match(result.stdout, /Usage: node scripts\/autopilot\/pr-verdict\.js --pr <n>/);
});

test("the CLI exits 2 without a valid --pr", () => {
  const missing = runCli([]);
  assert.equal(missing.status, 2);
  assert.match(missing.stderr, /--pr/);
  assert.match(missing.stderr, /Usage:/);

  const invalid = runCli(["--pr", "abc"]);
  assert.equal(invalid.status, 2);
  assert.match(invalid.stderr, /positive integer/);
});

test("the CLI exits 3 on a HOLD file and writes no card", () => {
  const dir = tempDir();
  try {
    const hold = path.join(dir, "HOLD");
    fs.writeFileSync(hold, "stop\n");
    const result = runCli(["--pr", "162", "--hold", hold]);
    assert.equal(result.status, 3);
    assert.match(result.stderr, new RegExp(`HOLD: ${hold} exists; pr-verdict writes no card`));
    assert.doesNotMatch(result.stdout, /Autopilot verdict/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("the CLI renders a full MERGE-READY card from evidence", () => {
  const dir = tempDir();
  try {
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify(facts()));
    const result = runCli(["--pr", "162", "--evidence", evidencePath, "--hold", path.join(dir, "no-hold"), "--now", NOW], { cwd: dir });
    assert.equal(result.status, 0, result.stderr);
    const text = result.stdout;

    assert.match(text, /^Autopilot verdict$/m);
    assert.match(text, /^Recommendation: MERGE-READY$/m);
    assert.match(text, /^Card-Id: [0-9a-f]{16}$/m);
    assert.match(text, new RegExp(`^Base D: ${D}$`, "m"));
    assert.match(text, new RegExp(`^Head H: ${H}$`, "m"));
    assert.match(text, new RegExp(`^Merge tree T2: ${T2}$`, "m"));
    assert.match(text, new RegExp(`^Card time: ${NOW}$`, "m"));
    assert.match(text, /^Gate: full pass stamp=refs\/gates\/full\/c+$/m);
    assert.match(text, /^Skip: none$/m);
    assert.match(text, /^Independent test: session=session-reviewer cmd=.+ output=.+$/m);
    assert.match(text, new RegExp(`^Independent review: reviewer=reviewer-session-1 receipt=receipt\\.json range=${D}\\.\\.${H} verdict=APPROVE$`, "m"));
    assert.match(text, /^Live proof: none artifact=none$/m);
    assert.match(text, /^Angles:$/m);
    for (const key of ANGLE_LANES) assert.match(text, new RegExp(`^- ${key}: PASS `, "m"));
    assert.match(text, /^Follow-ups: none$/m);
    assert.match(text, /^Open owner questions: none$/m);
    assert.match(text, /^Stale: no$/m);
    assert.match(text, /^Checks:$/m);
    assert.match(text, /^Merge actor: owner \(maceopark\)$/m);
    assert.match(text, /^For the designer:$/m);
    assert.match(text, /^- What changes: adds the verdict card CLI$/m);
    assert.match(text, /^- Screens \/ Figma: none$/m);
    assert.match(text, /^- Tested \/ Not covered: unit tests only$/m);
    assert.match(text, /^- Safe to merge: yes$/m);

    const checkLines = text.match(/^- \d+ /gm) || [];
    assert.equal(checkLines.length, 13);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
