"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { ANGLE_LANES } = require("./lib/pr-conditions");

const D = "a".repeat(40);
const H = "b".repeat(40);
const T2 = "c".repeat(40);
const NOW = "2026-12-04T00:00:00.000Z";
const CLI = path.join(__dirname, "pr-verdict.js");
const PR_URL = "https://github.com/parentodo/parentodoos/pull/162";

function angleLanes() {
  const lanes = {};
  for (const key of ANGLE_LANES) lanes[key] = { status: "PASS", evidence: `${key} reviewed` };
  return lanes;
}

function facts() {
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
  };
}

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), "pr-verdict-test-"));
}

function runCli(args, options = {}) {
  return spawnSync(process.execPath, [CLI, ...args], { encoding: "utf8", ...options });
}

function makeRepo(dir, { conflict = false, newArea = false, trustPath = false, nonAscii = false } = {}) {
  const repo = path.join(dir, "repo");
  fs.mkdirSync(repo);
  const git = (args) => {
    const result = spawnSync("git", ["-c", "user.name=t", "-c", "user.email=t@t", ...args], { cwd: repo, encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  git(["init", "-q", "-b", "dev/build"]);
  fs.mkdirSync(path.join(repo, "docs"));
  fs.writeFileSync(path.join(repo, "docs", "README.md"), "base\n");
  fs.writeFileSync(path.join(repo, "README.md"), "base\n");
  if (nonAscii) {
    fs.mkdirSync(path.join(repo, "scripts"));
    fs.writeFileSync(path.join(repo, "scripts", "ok.sh"), "ok\n");
  }
  git(["add", "."]);
  git(["commit", "-q", "-m", "base"]);
  let base;
  let head;
  if (conflict) {
    git(["checkout", "-q", "-b", "side"]);
    fs.writeFileSync(path.join(repo, "docs", "README.md"), "side\n");
    git(["add", "."]);
    git(["commit", "-q", "-m", "side"]);
    head = git(["rev-parse", "HEAD"]);
    git(["checkout", "-q", "dev/build"]);
    fs.writeFileSync(path.join(repo, "docs", "README.md"), "main\n");
    git(["add", "."]);
    git(["commit", "-q", "-m", "main"]);
    base = git(["rev-parse", "HEAD"]);
  } else {
    fs.writeFileSync(path.join(repo, "docs", "README.md"), "head\n");
    if (newArea) {
      fs.mkdirSync(path.join(repo, "newarea"));
      fs.writeFileSync(path.join(repo, "newarea", "file.txt"), "new\n");
      fs.writeFileSync(path.join(repo, "TOPFILE"), "top\n");
    }
    if (trustPath) {
      fs.mkdirSync(path.join(repo, "scripts"));
      fs.writeFileSync(path.join(repo, "scripts", "x.sh"), "x\n");
    }
    if (nonAscii) fs.writeFileSync(path.join(repo, "scripts", "é.sh"), "x\n");
    git(["add", "."]);
    git(["commit", "-q", "-m", "head"]);
    head = git(["rev-parse", "HEAD"]);
    base = git(["rev-parse", "HEAD~1"]);
  }
  git(["update-ref", "refs/remotes/origin/dev/build", base]);
  git(["update-ref", "refs/pull/162/head", head]);
  const merged = spawnSync("git", ["merge-tree", "--write-tree", base, head], { cwd: repo, encoding: "utf8" });
  const tree = merged.status === 0 ? merged.stdout.trim().split("\n")[0] : null;
  return { repo, base, head, tree, git };
}

function fakeGh(dir, head, options = {}) {
  const bin = path.join(dir, "bin");
  fs.mkdirSync(bin, { recursive: true });
  const log = path.join(dir, "gh.log");
  const gh = path.join(bin, "gh");
  const pr = {
    number: 162,
    url: PR_URL,
    title: "pr-verdict",
    state: "OPEN",
    isDraft: false,
    isCrossRepository: false,
    baseRefName: "dev/build",
    headRefName: "feat/x",
    headRefOid: head,
    author: "maceopark",
    labels: [],
    closingIssuesReferences: [],
    ...options.pr,
  };
  const blockersByIssue = options.blockersByIssue || {};
  const script = `#!${process.execPath}
const fs = require("node:fs");
const args = process.argv.slice(2);
fs.appendFileSync(process.env.GH_LOG, args.join(" ") + "\\n");
const pr = ${JSON.stringify(pr)};
const blockers = ${JSON.stringify(blockersByIssue)};
const failIssue = ${Boolean(options.failIssueView)};
if (args[0] === "pr" && args[1] === "view") {
  const fields = args[args.indexOf("--json") + 1].split(",");
  const out = {};
  for (const field of fields) {
    if (field === "author") out.author = { login: pr.author };
    else if (field === "labels") out.labels = pr.labels.map((name) => ({ name }));
    else out[field] = pr[field];
  }
  process.stdout.write(JSON.stringify(out));
} else if (args[0] === "issue" && args[1] === "view") {
  if (failIssue) {
    process.stderr.write("gh: issue view failed\\n");
    process.exit(1);
  }
  const nodes = blockers[Number(args[2])] || [];
  process.stdout.write(JSON.stringify({ blockedBy: { nodes, totalCount: nodes.length } }));
} else {
  process.exit(1);
}
`;
  fs.writeFileSync(gh, script);
  fs.chmodSync(gh, 0o755);
  return { bin, log };
}

function cliEnv(bin, log, dir) {
  return { ...process.env, PATH: `${bin}:${process.env.PATH}`, GH_LOG: log, PARENTODO_AUTOPILOT_DIR: dir };
}

test("the CLI calls only gh pr view and never a merge", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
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
    const result = runCli(["--pr", "162"], { env: { ...process.env, PARENTODO_AUTOPILOT_DIR: dir } });
    assert.equal(result.status, 3);
    assert.match(result.stderr, new RegExp(`HOLD: ${hold} exists; pr-verdict writes no card`));
    assert.doesNotMatch(result.stdout, /Autopilot verdict/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("the CLI exits 2 on unreadable evidence", () => {
  const dir = tempDir();
  try {
    const bad = path.join(dir, "evidence.json");
    fs.writeFileSync(bad, "{");
    const result = runCli(["--pr", "162", "--evidence", bad], { env: { ...process.env, PARENTODO_AUTOPILOT_DIR: dir } });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /cannot read evidence/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("the CLI renders a full MERGE-READY card from evidence", () => {
  const dir = tempDir();
  try {
    const { repo, base, head, tree } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const evidence = facts();
    evidence.base = { expected: base };
    evidence.gate = { ...evidence.gate, stamp: `refs/gates/full/${tree}` };
    evidence.review = { ...evidence.review, range: `${base}..${head}` };
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify(evidence));
    const result = runCli(["--pr", "162", "--evidence", evidencePath, "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    const text = result.stdout;

    assert.match(text, /^Autopilot verdict$/m);
    assert.match(text, /^Recommendation: MERGE-READY$/m);
    assert.match(text, /^Card-Id: [0-9a-f]{16}$/m);
    assert.match(text, new RegExp(`^Base D: ${base}$`, "m"));
    assert.match(text, new RegExp(`^Head H: ${head}$`, "m"));
    assert.match(text, new RegExp(`^Merge tree T2: ${tree}$`, "m"));
    assert.match(text, new RegExp(`^Card time: ${NOW}$`, "m"));
    assert.match(text, new RegExp(`^Gate: full pass stamp=refs/gates/full/${tree}$`, "m"));
    assert.match(text, /^Skip: none$/m);
    assert.match(text, /^Independent test: session=session-reviewer cmd=.+ output=.+$/m);
    assert.match(text, new RegExp(`^Independent review: reviewer=reviewer-session-1 receipt=receipt\\.json range=${base}\\.\\.${head} verdict=APPROVE$`, "m"));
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

test("the CLI derives D, H, T2, and new top-level folders from git when evidence omits them", () => {
  const dir = tempDir();
  try {
    const { repo, base, head } = makeRepo(dir, { newArea: true });
    const { bin, log } = fakeGh(dir, head);
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    const text = result.stdout;
    assert.match(text, new RegExp(`^Base D: ${base}$`, "m"));
    assert.match(text, new RegExp(`^Head H: ${head}$`, "m"));
    assert.match(text, /^Merge tree T2: [0-9a-f]{40}$/m);
    assert.match(text, /^- 2 trust-boundary OWNER-GATE owner-only paths: newarea$/m);
    assert.doesNotMatch(text, /TOPFILE/);
    assert.match(text, /^- 11 stale PASS no$/m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a real merge conflict blocks the card", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir, { conflict: true });
    const { bin, log } = fakeGh(dir, head);
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: BLOCKED$/m);
    assert.match(result.stdout, /^- 4 clean-merge BLOCK merge would conflict$/m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("evidence cannot relabel the PR", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify({ pr: { number: 999 } }));
    const result = runCli(["--pr", "162", "--evidence", evidencePath], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 2);
    assert.match(result.stderr, /does not match --pr 162/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("evidence cannot redirect git or write a file", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const target = path.join(dir, "injected");
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify({ range: { base: `--output=${target}`, head: "--output", paths: [] } }));
    const result = runCli(["--pr", "162", "--evidence", evidencePath], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.existsSync(target), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("evidence cannot hide changed paths from the trust boundary", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir, { trustPath: true });
    const { bin, log } = fakeGh(dir, head);
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify({ range: { paths: [] } }));
    const result = runCli(["--pr", "162", "--evidence", evidencePath, "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: OWNER-GATE$/m);
    assert.match(result.stdout, /^- 2 trust-boundary OWNER-GATE owner-only paths: scripts\/x\.sh, scripts$/m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a trust path with a non-ASCII name is still a trust hit", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir, { nonAscii: true });
    const { bin, log } = fakeGh(dir, head);
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: OWNER-GATE$/m);
    assert.match(result.stdout, /^- 2 trust-boundary OWNER-GATE owner-only paths: scripts\/é\.sh$/m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a recorded base that moved after the card is STALE", () => {
  const dir = tempDir();
  try {
    const { repo, base, head, tree, git } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const evidence = facts();
    evidence.base = { expected: base };
    evidence.gate = { ...evidence.gate, stamp: `refs/gates/full/${tree}` };
    evidence.review = { ...evidence.review, range: `${base}..${head}` };
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify(evidence));
    const env = cliEnv(bin, log, dir);

    const fresh = runCli(["--pr", "162", "--evidence", evidencePath, "--now", NOW], { cwd: repo, env });
    assert.equal(fresh.status, 0, fresh.stderr);
    assert.match(fresh.stdout, /^Recommendation: MERGE-READY$/m);
    assert.match(fresh.stdout, /^Stale: no$/m);

    git(["checkout", "-q", base]);
    fs.writeFileSync(path.join(repo, "docs", "MOVED.md"), "moved\n");
    git(["add", "."]);
    git(["commit", "-q", "-m", "move base"]);
    const moved = git(["rev-parse", "HEAD"]);
    git(["update-ref", "refs/remotes/origin/dev/build", moved]);

    const stale = runCli(["--pr", "162", "--evidence", evidencePath, "--now", NOW], { cwd: repo, env });
    assert.equal(stale.status, 0, stale.stderr);
    assert.match(stale.stdout, /^Recommendation: UNKNOWN$/m);
    assert.match(stale.stdout, new RegExp(`^Stale: base moved to ${moved}$`, "m"));
    assert.match(stale.stdout, /^- 11 stale STALE base moved to /m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("evidence cannot supply blockers", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const evidencePath = path.join(dir, "evidence.json");
    fs.writeFileSync(evidencePath, JSON.stringify({ pr: { blockers: ["#7 open"] } }));
    const result = runCli(["--pr", "162", "--evidence", evidencePath, "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^- 1 scope PASS /m);
    assert.doesNotMatch(result.stdout, /#7 open/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("an open blockedBy issue blocks the card", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head, {
      pr: { closingIssuesReferences: [{ number: 7, state: "OPEN" }] },
      blockersByIssue: { 7: [{ number: 70, state: "OPEN", title: "blocker" }] },
    });
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: BLOCKED$/m);
    assert.match(result.stdout, /^- 1 scope BLOCK open blockers: #70$/m);
    const logged = fs.readFileSync(log, "utf8").trim().split("\n");
    assert.ok(logged.some((line) => /^issue view 7 --json blockedBy$/.test(line)));
    assert.doesNotMatch(logged.join("\n"), /merge/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("an unreadable blocker source leaves the card UNKNOWN", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head, {
      pr: { closingIssuesReferences: [{ number: 7, state: "OPEN" }] },
      failIssueView: true,
    });
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: UNKNOWN$/m);
    assert.match(result.stdout, /^- 1 scope UNKNOWN blocker facts unavailable; preflight checks them$/m);
    assert.doesNotMatch(result.stdout, /^Recommendation: MERGE-READY$/m);
    const logged = fs.readFileSync(log, "utf8").trim().split("\n");
    assert.equal(logged.filter((line) => /^issue view 7 --json blockedBy$/.test(line)).length, 3);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("an owner-gate label names only the owner as the merge actor", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head, { pr: { author: "enjay99", labels: ["owner-gate"] } });
    const result = runCli(["--pr", "162", "--now", NOW], {
      cwd: repo,
      env: cliEnv(bin, log, dir),
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: OWNER-GATE$/m);
    assert.match(result.stdout, /^Merge actor: owner \(maceopark\)$/m);
    assert.doesNotMatch(result.stdout, /designer \(enjay99\)/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("--as checks the merge actor named for the card", () => {
  const dir = tempDir();
  try {
    const { repo, head } = makeRepo(dir);
    const { bin, log } = fakeGh(dir, head);
    const env = cliEnv(bin, log, dir);
    const result = runCli(["--pr", "162", "--as", "mallory", "--now", NOW], { cwd: repo, env });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Recommendation: BLOCKED$/m);
    assert.match(result.stdout, /^- 1 scope BLOCK actor mallory may not merge a PR by maceopark$/m);

    const sneaky = path.join(dir, "evidence.json");
    fs.writeFileSync(sneaky, JSON.stringify({ actor: "enjay99" }));
    const ignored = runCli(["--pr", "162", "--evidence", sneaky, "--now", NOW], { cwd: repo, env });
    assert.equal(ignored.status, 0, ignored.stderr);
    assert.doesNotMatch(ignored.stdout, /actor enjay99/);
    assert.match(ignored.stdout, /^- 1 scope PASS open, not draft, dev\/build base; actor checked at preflight \(criterion 13\)$/m);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
