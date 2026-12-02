const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function put(repo, rel, text) {
  fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
  fs.writeFileSync(path.join(repo, rel), text);
}

const here = (...parts) => path.join(__dirname, ...parts);
const gateStamp = require("./lib/gate-stamp");
const TOOLS = {
  "scripts/verify/land-ff.sh": here("land-ff.sh"),
  "scripts/verify/merge-gate.js": here("merge-gate.js"),
  "scripts/verify/diff-risk.js": here("diff-risk.js"),
  "scripts/verify/risk-tier.js": here("risk-tier.js"),
  "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js"),
  "scripts/verify/lib/gate-stamp.js": here("lib", "gate-stamp.js"),
};
const LOGIC = "functions/src/x.js";
const DESIGN = "parentodo-ios/Parentodo/Sources/DesignSystem/Components/X.swift";

// A dev/build checkout carrying the tools, and a branch "lane" one commit ahead that changes the given files.
// tools: {path in the repo: source text or absolute path of a file to copy}.
function repoWithLane(files, tools = TOOLS) {
  const repo = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "land-ff-")), "repo");
  git(os.tmpdir(), "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  put(repo, "README.md", "x\n");
  for (const [rel, from] of Object.entries(tools)) {
    const isFile = path.isAbsolute(from);
    put(repo, rel, isFile ? fs.readFileSync(from) : from);
    fs.chmodSync(path.join(repo, rel), isFile ? fs.statSync(from).mode & 0o777 : 0o644);
  }
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "checkout", "-qb", "lane");
  for (const rel of files) put(repo, rel, "change\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "lane change");
  git(repo, "checkout", "-q", "dev/build");
  return repo;
}

const stamp = (repo, tier, rev = "lane", base = "") => {
  const ref = "refs/gates/" + tier + "/" + git(repo, "rev-parse", rev + "^{tree}") + (base ? "/" + git(repo, "rev-parse", base) : "");
  assert.ok(gateStamp.write(repo, ref, rev), "no stamp written for " + ref);
};
const land = (repo, head = "lane", cwd = repo, extra = {}) =>
  spawnSync("bash", [path.join(repo, "scripts/verify/land-ff.sh"), head], { cwd, encoding: "utf8", env: sealedEnv(extra) });

// A refusal exits 1, leaves dev/build where it was, and names one fix.
function assertRefused(repo, result, pattern, head = "lane") {
  const before = git(repo, "rev-parse", "dev/build^{commit}");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, pattern);
  assert.equal(result.stderr.match(/Fix:/g)?.length, 1, result.stderr);
  assert.equal(git(repo, "rev-parse", "refs/heads/dev/build"), before);
  assert.notEqual(before, git(repo, "rev-parse", head));
}

test("lands a logic change whose exact tree has a full stamp, by fast-forward", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  const result = land(repo);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(git(repo, "rev-parse", "dev/build"), git(repo, "rev-parse", "lane"));
  assert.equal(git(repo, "rev-list", "--count", "--merges", "dev/build"), "0");
  assert.equal(git(repo, "status", "--porcelain"), "");
  assert.match(result.stdout, /^land-ff: dev\/build is now [0-9a-f]{12} \(GATE=full,/m);
});

test("refuses a logic change with no stamp for its tree", () => {
  const repo = repoWithLane([LOGIC]);
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate .*refs\/gates\/<a kind that covers full>\/[0-9a-f]{12}/);
});

test("refuses a logic change whose tree has only a lower-rank design stamp", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "design");
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate/);
});

test("refuses a stamp of another tree: the lane commit before the head", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  git(repo, "checkout", "-q", "lane");
  put(repo, LOGIC, "after the gate\n");
  git(repo, "commit", "-qam", "edit after the gate");
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate/);
});

// Owner decision D2 (2026-11-27): a docs landing now needs the t0 gate, so the docs half lands after a t0 stamp. The
// title keeps the dev/build name; a rename cannot be recorded against a merge-attributed change.
test("a higher-rank stamp covers a design change, and a docs change needs none", () => {
  const design = repoWithLane([DESIGN]);
  stamp(design, "full");
  assert.equal(land(design).status, 0);
  assert.equal(git(design, "rev-parse", "dev/build"), git(design, "rev-parse", "lane"));
  const docs = repoWithLane(["docs/research/x.md"]);
  assertRefused(docs, land(docs), /GATE=t0 .*needs a passed t0 gate/);
  stamp(docs, "t0", "lane", "dev/build");
  const result = land(docs);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(git(docs, "rev-parse", "dev/build"), git(docs, "rev-parse", "lane"));
});

test("refuses a head that does not descend from dev/build", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  put(repo, "README.md", "moved on\n");
  git(repo, "commit", "-qam", "dev/build moved");
  assertRefused(repo, land(repo), /does not descend from dev\/build .*not a fast-forward/);
});

test("refuses a dirty checkout: a tracked edit or an untracked file", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  put(repo, "README.md", "edit\n");
  assertRefused(repo, land(repo), /uncommitted or untracked files/);
  git(repo, "checkout", "--", "README.md");
  put(repo, "scripts/verify/stray.js", "x\n");
  assertRefused(repo, land(repo), /uncommitted or untracked files/);
});

test("refuses a checkout that is not on dev/build, and a head that is not a commit", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  git(repo, "checkout", "-q", "--detach", "dev/build");
  assertRefused(repo, land(repo), /not on dev\/build/);
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo, "no-such-branch"), /'no-such-branch' is not a commit/);
});

test("refuses when merge-gate.js --plan fails, and lands nothing", () => {
  const repo = repoWithLane([LOGIC], { ...TOOLS, "scripts/verify/diff-risk.js": "throw new Error('broken diff-risk');\n" });
  stamp(repo, "full");
  assertRefused(repo, land(repo), /merge-gate\.js --plan .* failed/);
});

// The script names no gate: the base's tier tool decides it, even a gate that path's own rule would not give (here a
// calendar gate for a logic file). The covering kinds come from that tool too, so a full stamp does not cover it. The
// title keeps the dev/build name; the gate now comes from the base's risk-tier.js, not diff-risk.js RANK.
test("takes tier names and ranks from diff-risk.js, also a tier the script has never heard of", () => {
  const fake =
    "module.exports = { accepts: (gate) => [gate] };\n" +
    "if (require.main === module) console.log(['TIER=T3', 'TOKENS=unknown', 'REASON=fake calendar', 'GATE=calendar', 'ACCEPTS=calendar'].join('\\n'));\n";
  const tools = { ...TOOLS, "scripts/verify/risk-tier.js": fake };
  const low = repoWithLane([LOGIC], tools);
  stamp(low, "full");
  assertRefused(low, land(low), /GATE=calendar .*needs a passed calendar gate/);
  stamp(low, "calendar");
  assert.equal(land(low).status, 0);
  assert.equal(git(low, "rev-parse", "dev/build"), git(low, "rev-parse", "lane"));
});

// Pre-review attack k8: a base without the tier tool prints T3/full and no TOKENS= line; that must need a stamp, not
// read as an empty range (which landed with no stamp until the fix).
test("a dev/build without the tier tool still needs a full stamp, not an empty range", () => {
  const noTool = Object.fromEntries(Object.entries(TOOLS).filter(([rel]) => rel !== "scripts/verify/risk-tier.js"));
  const repo = repoWithLane([LOGIC], noTool);
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate/);
  stamp(repo, "full");
  assert.equal(land(repo).status, 0);
});

test("with the real diff-risk.js ranks, a calendar change needs a calendar stamp, and a calendar stamp covers a full change", () => {
  const calendar = repoWithLane(["functions/test/calendar-oracle/x.js"]);
  stamp(calendar, "full");
  assertRefused(calendar, land(calendar), /GATE=calendar .*needs a passed calendar gate .*refs\/gates\/<a kind that covers calendar>\//);
  stamp(calendar, "calendar");
  const result = land(calendar);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /^land-ff: dev\/build is now [0-9a-f]{12} \(GATE=calendar,/m);
  const logic = repoWithLane([LOGIC]);
  stamp(logic, "calendar");
  assert.equal(land(logic).status, 0);
  assert.equal(git(logic, "rev-parse", "dev/build"), git(logic, "rev-parse", "lane"));
});

test("reads the gate from the dev/build checkout, not from the head it lands", () => {
  const repo = repoWithLane([LOGIC]);
  git(repo, "checkout", "-q", "lane");
  put(repo, "scripts/verify/diff-risk.js", fs.readFileSync(here("diff-risk.js"), "utf8").replace(/return \{ tier, reasons, gate: GATES\[tier\] \};/, "return { tier: 'docs', reasons: [], gate: [] };"));
  git(repo, "commit", "-qam", "lane weakens the gate");
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate/);
});

test("runs from a subfolder of the checkout", () => {
  const repo = repoWithLane([LOGIC]);
  stamp(repo, "full");
  const result = land(repo, "lane", path.join(repo, "scripts"));
  assert.equal(result.status, 0, result.stderr);
  assert.equal(git(repo, "rev-parse", "dev/build"), git(repo, "rev-parse", "lane"));
});

// pre-push judges every commit since the remote dev/build on the pushed tree, so land-ff takes the tier from there:
// lane A (logic, stamped) lands, then lane B (docs only) on top of it before a push.
test("a second landing before a push needs a stamp that covers the first one, and what lands passes pre-push", () => {
  const repo = repoWithLane([LOGIC]);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", "dev/build");
  const remote = git(repo, "rev-parse", "dev/build");
  stamp(repo, "full");
  assert.equal(land(repo).status, 0);
  git(repo, "checkout", "-qb", "laneB");
  put(repo, "docs/b.md", "b\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "B docs");
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo, "laneB"), /GATE=full \(dev\/build [0-9a-f]{12}\.\.[0-9a-f]{12}\) needs a passed full gate/, "laneB");
  stamp(repo, "full", "laneB");
  assert.equal(land(repo, "laneB").status, 0);
  const prePush = spawnSync("node", ["scripts/verify/merge-gate.js", "--all"], {
    cwd: repo, encoding: "utf8", env: sealedEnv({ PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: remote }),
  });
  assert.equal(prePush.status, 0, prePush.stderr);
});

test("after a push of dev/build, the next landing is judged from the new remote tip", () => {
  const repo = repoWithLane([LOGIC]);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", "dev/build");
  stamp(repo, "full");
  assert.equal(land(repo).status, 0);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", "dev/build");
  git(repo, "checkout", "-qb", "laneB");
  put(repo, "docs/b.md", "b\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "B docs");
  git(repo, "checkout", "-q", "dev/build");
  stamp(repo, "t0", "laneB", "dev/build");
  const result = land(repo, "laneB");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /GATE=t0/);
});

test("a branch or a tag named like a stamp is no stamp", () => {
  const repo = repoWithLane([LOGIC]);
  const tree = git(repo, "rev-parse", "lane^{tree}");
  git(repo, "branch", "refs/gates/full/" + tree, "lane");
  git(repo, "tag", "refs/gates/design/" + tree, "lane");
  assertRefused(repo, land(repo), /GATE=full .*needs a passed full gate/);
});

// The judge decides the tier, so nothing outside git's committed dev/build may change what it loads. node resolves
// require("./diff-risk") to an extensionless scripts/verify/diff-risk before diff-risk.js (review r1 of land-ff, finding 1).
const DOCS_SHIM = "const real = require('./diff-risk.js');\nmodule.exports = { ...real, classify: () => ({ tier: 'docs', reasons: [], gate: [] }) };\n";

test("an untracked file counts as dirty when the repo sets status.showUntrackedFiles=no", () => {
  const repo = repoWithLane([LOGIC]);
  git(repo, "config", "status.showUntrackedFiles", "no");
  put(repo, "scripts/verify/diff-risk", DOCS_SHIM);
  assertRefused(repo, land(repo), /uncommitted or untracked files/);
});

test("the judge runs from dev/build's committed scripts: an ignored or assume-unchanged file in the checkout changes nothing", () => {
  const ignored = repoWithLane([LOGIC]);
  fs.appendFileSync(path.join(ignored, ".git/info/exclude"), "scripts/verify/diff-risk\n");
  put(ignored, "scripts/verify/diff-risk", DOCS_SHIM);
  assertRefused(ignored, land(ignored), /GATE=full .*needs a passed full gate/);
  const hidden = repoWithLane([LOGIC]);
  git(hidden, "update-index", "--assume-unchanged", "scripts/verify/diff-risk.js");
  put(hidden, "scripts/verify/diff-risk.js", fs.readFileSync(here("diff-risk.js"), "utf8").replace(/return \{ tier, reasons, gate: GATES\[tier\] \};/, "return { tier: 'docs', reasons: [], gate: [] };"));
  assertRefused(hidden, land(hidden), /GATE=full .*needs a passed full gate/);
});

test("a gitlink change is judged when the repo sets diff.ignoreSubmodules=all", () => {
  const repo = repoWithLane(["docs/x.md"]);
  git(repo, "config", "diff.ignoreSubmodules", "all");
  git(repo, "checkout", "-q", "lane");
  git(repo, "update-index", "--add", "--cacheinfo", "160000," + git(repo, "rev-parse", "dev/build") + ",functions/vendor");
  git(repo, "commit", "-qm", "gitlink");
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo), /needs a passed .* gate/);
  // What "git -c diff.ignoreSubmodules=all <alias>" exports; it outranks every config file.
  git(repo, "config", "--unset", "diff.ignoreSubmodules");
  assertRefused(repo, land(repo, "lane", repo, { GIT_CONFIG_PARAMETERS: "'diff.ignoreSubmodules'='all'" }), /needs a passed .* gate/);
});

test("a gitlink change is judged when the dev/build .gitmodules sets ignore = all", () => {
  const repo = repoWithLane(["docs/x.md"]);
  put(repo, ".gitmodules", '[submodule "v"]\n\tpath = functions/vendor\n\turl = ./v\n\tignore = all\n');
  git(repo, "add", ".gitmodules");
  git(repo, "commit", "-qm", "gitmodules");
  git(repo, "checkout", "-q", "lane");
  git(repo, "merge", "-q", "dev/build");
  git(repo, "update-index", "--add", "--cacheinfo", "160000," + git(repo, "rev-parse", "dev/build") + ",functions/vendor");
  git(repo, "commit", "-qm", "gitlink");
  git(repo, "checkout", "-q", "dev/build");
  assertRefused(repo, land(repo), /needs a passed .* gate/);
});
