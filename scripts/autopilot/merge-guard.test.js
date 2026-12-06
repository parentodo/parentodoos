"use strict";
// scripts/autopilot/merge-guard.js: the merge executor's preflight and the post-merge audit.
// Issue #146 criteria 11 to 14. The guard never reverts and never calls a merge.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const { cardId } = require("./lib/verdict-card.js");
const {
  parseCard, latestCard, expiry, preflight, audit, parsePreflightComment, gateStampOk,
  mergeTree, mergeFacts, prFromMerge, assertGitRead, assertGhAllowed, holdPath,
  OWNER, PREFLIGHT_TTL_MINUTES,
} = require("./merge-guard.js");
const gateStamp = require("../verify/lib/gate-stamp.js");

const BASE = "1".repeat(40);
const HEAD = "2".repeat(40);
const TREE = "3".repeat(40);
const MERGE = "4".repeat(40);
const GATE = "t2 pass stamp=refs/gates/t2/" + TREE;
const RECEIPT = "reviewer=human:reviewer receipt=reviews/7.md range=111111111111..222222222222 verdict=APPROVE";
const PR = 7;
const DESIGNER = "enjay99";
const ALLOWED = [OWNER, DESIGNER];
const PRE_AT = "2026-12-04T00:00:00Z";
const MERGED_AT = "2026-12-04T00:05:00Z";

// A full verdict card, issue #146 criterion 10 plus Card-Id and Stale.
function cardText(over = {}) {
  const fields = { pr: PR, base: BASE, head: HEAD, tree: TREE, gate: GATE, receipt: RECEIPT, recommendation: "MERGE-READY", stale: "no", ...over };
  const stamp = (fields.gate.match(/stamp=(\S+)/) || [])[1] || "";
  const receipt = (fields.receipt.match(/receipt=(\S+)/) || [])[1] || "";
  const id = over.cardId || cardId({ pr: fields.pr, base: fields.base, head: fields.head, tree: fields.tree, gate: stamp, receipt });
  return [
    "Autopilot verdict",
    "Recommendation: " + fields.recommendation,
    "Card-Id: " + id,
    "Base D: " + fields.base,
    "Head H: " + fields.head,
    "Merge tree T2: " + fields.tree,
    "Card time: 2026-12-04T00:00:00Z",
    "Gate: " + fields.gate,
    "Skip: none",
    "Independent test: session=agent:claude:abc cmd=node --test output=/tmp/out",
    "Independent review: " + fields.receipt,
    "Live proof: script artifact=/tmp/proof",
    "Stale: " + fields.stale,
    "",
    "For the designer:",
    "- What changes: the home screen",
    "- Safe to merge: yes",
  ].join("\n");
}

const freshCard = () => parseCard(cardText());
const freshPreflight = (over = {}) => preflight({
  pr: PR, as: OWNER, card: freshCard(), current: { base: BASE, head: HEAD },
  tree: TREE, gateKnown: true, receiptVerified: true, hold: false, allowedActors: ALLOWED, ...over,
});
const freshMerge = (over = {}) => ({ sha: MERGE, tree: TREE, parents: [BASE, HEAD], ...over });
const freshAudit = (over = {}) => audit({
  pr: PR, merge: freshMerge(), card: freshCard(), actor: OWNER,
  preflight: { as: OWNER, at: PRE_AT, author: OWNER }, mergedAt: MERGED_AT, allowedActors: ALLOWED, onBase: true, ...over,
});
const isodate = (base, minutes) => new Date(Date.parse(base) + minutes * 60000).toISOString();

function scratch(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "merge-guard-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "T", GIT_AUTHOR_EMAIL: "t@t.test", GIT_COMMITTER_NAME: "T", GIT_COMMITTER_EMAIL: "t@t.test" };
  const git = (args) => {
    const result = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git(["init", "-q", "-b", "main"]);
  const commit = (files, message = "change") => {
    for (const [rel, body] of Object.entries(files)) {
      const abs = path.join(dir, rel);
      fs.mkdirSync(path.dirname(abs), { recursive: true });
      fs.writeFileSync(abs, body);
    }
    git(["add", "-A"]);
    git(["commit", "-q", "-m", message]);
    return git(["rev-parse", "HEAD"]);
  };
  return { dir, commit, git };
}

// A scratch repo with a base commit on dev/build, a feature head, and origin pointing at the repo itself, so the
// guard's `git fetch origin dev/build` refreshes from a real remote.
function guardRepo(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "merge-guard-cli-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "T", GIT_AUTHOR_EMAIL: "t@t.test", GIT_COMMITTER_NAME: "T", GIT_COMMITTER_EMAIL: "t@t.test" };
  const git = (args) => {
    const result = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git(["init", "-q", "-b", "dev/build"]);
  fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
  git(["add", "-A"]);
  git(["commit", "-q", "-m", "base"]);
  const base = git(["rev-parse", "HEAD"]);
  git(["checkout", "-q", "-b", "feature"]);
  fs.writeFileSync(path.join(dir, "b.txt"), "b\n");
  git(["add", "-A"]);
  git(["commit", "-q", "-m", "feature"]);
  const head = git(["rev-parse", "HEAD"]);
  git(["checkout", "-q", "dev/build"]);
  git(["remote", "add", "origin", dir]);
  git(["fetch", "-q", "origin", "dev/build"]);
  return { dir, env, git, base, head };
}

// A read-only gh that prints one canned `pr view` body, whatever subcommand it gets.
function fakeGhView(dir, view) {
  const bin = path.join(dir, "bin");
  fs.mkdirSync(bin, { recursive: true });
  const file = path.join(dir, "gh-view.json");
  fs.writeFileSync(file, JSON.stringify(view));
  fs.writeFileSync(path.join(bin, "gh"), "#!/bin/sh\nexec cat " + JSON.stringify(file) + "\n", { mode: 0o755 });
  return bin;
}

// A receipt verifier that accepts every receipt, so the fixture tests the gate stamp alone.
function fakeReceiptVerifier(dir) {
  const verifier = path.join(dir, "scripts", "review", "review-receipt.sh");
  fs.mkdirSync(path.dirname(verifier), { recursive: true });
  fs.writeFileSync(verifier, "#!/bin/sh\nexit 0\n", { mode: 0o755 });
}

// Writes a real gate record through gate-stamp.js, with the scratch repo's git settings. A real gate writes the range
// base into the record, so the record reaches the card base unless a test names another base.
function writeStamp(repo, ref, sha, meta = {}) {
  const names = ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL"];
  const saved = Object.fromEntries(names.map((name) => [name, process.env[name]]));
  for (const name of names) process.env[name] = repo.env[name];
  try {
    const tag = gateStamp.write(repo.dir, ref, sha, { base: repo.base, ...meta });
    assert.ok(tag, "gate stamp was not written: " + ref);
    return tag;
  } finally {
    for (const name of names) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
  }
}

function verdictCard({ pr, base, head, tree, gate, receipt }) {
  const stamp = (gate.match(/stamp=(\S+)/) || [])[1] || "";
  const receiptPath = (receipt.match(/receipt=(\S+)/) || [])[1] || "";
  const id = cardId({ pr, base, head, tree, gate: stamp, receipt: receiptPath });
  return [
    "Autopilot verdict",
    "Recommendation: MERGE-READY",
    "Card-Id: " + id,
    "Base D: " + base,
    "Head H: " + head,
    "Merge tree T2: " + tree,
    "Card time: " + PRE_AT,
    "Gate: " + gate,
    "Independent review: " + receipt,
    "Stale: no",
  ].join("\n");
}

function runGuard(repo, bin, args) {
  const env = { ...repo.env, PATH: bin + ":" + (repo.env.PATH || ""), PARENTODO_AUTOPILOT_HOLD: path.join(repo.dir, "no-hold-file") };
  delete env.MERGE_GATE;
  const result = spawnSync(process.execPath, [path.join(__dirname, "merge-guard.js"), ...args], { cwd: repo.dir, env, encoding: "utf8" });
  return { status: result.status, out: result.stdout, err: result.stderr };
}

const receiptLine = (repo, verdict = "APPROVE") => "reviewer=human:x receipt=reviews/7.md range=" + repo.base.slice(0, 7) + ".." + repo.head.slice(0, 7) + " verdict=" + verdict;

test("cardId is 16 hex and changes when any input changes", () => {
  const id = cardId({ pr: PR, base: BASE, head: HEAD, tree: TREE, gate: GATE, receipt: RECEIPT });
  assert.match(id, /^[0-9a-f]{16}$/);
  const variants = [
    cardId({ pr: PR + 1, base: BASE, head: HEAD, tree: TREE, gate: GATE, receipt: RECEIPT }),
    cardId({ pr: PR, base: BASE.replace(/1/g, "a"), head: HEAD, tree: TREE, gate: GATE, receipt: RECEIPT }),
    cardId({ pr: PR, base: BASE, head: HEAD.replace(/2/g, "b"), tree: TREE, gate: GATE, receipt: RECEIPT }),
    cardId({ pr: PR, base: BASE, head: HEAD, tree: TREE.replace(/3/g, "c"), gate: GATE, receipt: RECEIPT }),
    cardId({ pr: PR, base: BASE, head: HEAD, tree: TREE, gate: GATE.replace("pass", "fail"), receipt: RECEIPT }),
    cardId({ pr: PR, base: BASE, head: HEAD, tree: TREE, gate: GATE, receipt: RECEIPT.replace("APPROVE", "REQUEST_CHANGES") }),
  ];
  for (const other of variants) assert.notEqual(other, id);
});

test("parseCard reads the verdict card and ignores the designer block around it", () => {
  const card = parseCard(cardText());
  assert.equal(card.recommendation, "MERGE-READY");
  assert.equal(card.base, BASE);
  assert.equal(card.head, HEAD);
  assert.equal(card.tree, TREE);
  assert.equal(card.gate.kind, "t2");
  assert.equal(card.gate.result, "pass");
  assert.equal(card.gate.stamp, GATE.split("stamp=")[1]);
  assert.equal(card.receipt.verdict, "APPROVE");
  assert.equal(card.stale, "no");
  assert.equal(parseCard("just a normal PR comment"), null);
  assert.equal(parseCard(cardText().replace(/^Stale:.*$/m, "")), null, "a card without Stale is incomplete");
});

test("latestCard takes the newest card the lead wrote and ignores anyone else's", () => {
  const earlier = { author: { login: OWNER }, createdAt: "2026-12-04T00:00:00Z", body: cardText({ recommendation: "BLOCKED", cardId: undefined }) };
  const later = { author: { login: OWNER }, createdAt: "2026-12-04T00:01:00Z", body: cardText() };
  assert.equal(latestCard([earlier, later]).recommendation, "MERGE-READY");
  assert.equal(latestCard([later, earlier]).recommendation, "MERGE-READY", "newest by createdAt, not array order");
  const designerCard = { author: { login: DESIGNER }, createdAt: "2026-12-04T00:02:00Z", body: cardText() };
  assert.equal(latestCard([earlier, designerCard]).recommendation, "BLOCKED");
  assert.equal(latestCard([designerCard]), null);
});

test("expiry: a base move expires the card", () => {
  const moved = expiry(freshCard(), { base: "9".repeat(40), head: HEAD });
  assert.equal(moved.expired, true);
  assert.match(moved.reasons.join("\n"), /base moved to 999999/);
});

test("expiry: a head move invalidates the prior verdict", () => {
  const moved = expiry(freshCard(), { base: BASE, head: "8".repeat(40) });
  assert.equal(moved.expired, true);
  assert.match(moved.reasons.join("\n"), /head moved to 888888/);
});

test("expiry: a card marked stale is expired even when the shas still match", () => {
  const moved = expiry(parseCard(cardText({ stale: "base moved to " + "7".repeat(40) })), { base: BASE, head: HEAD });
  assert.equal(moved.expired, true);
  assert.match(moved.reasons.join("\n"), /marked stale/);
});

test("preflight passes a fresh card for an allowed actor", () => {
  const result = freshPreflight();
  assert.equal(result.verdict, "MERGE-READY");
  assert.equal(result.exit, 0);
  assert.deepEqual(result.reasons, []);
});

test("preflight blocks a card id mismatch", () => {
  const card = parseCard(cardText());
  card.cardId = "0".repeat(16);
  const result = freshPreflight({ card });
  assert.equal(result.verdict, "BLOCKED");
  assert.equal(result.exit, 3);
  assert.match(result.reasons.join("\n"), /card id mismatch/);
});

test("preflight blocks a tree mismatch", () => {
  const result = freshPreflight({ tree: "5".repeat(40) });
  assert.equal(result.verdict, "BLOCKED");
  assert.match(result.reasons.join("\n"), /tree mismatch/);
});

test("preflight blocks a moved base", () => {
  const result = freshPreflight({ current: { base: "9".repeat(40), head: HEAD } });
  assert.equal(result.verdict, "BLOCKED");
  assert.match(result.reasons.join("\n"), /card expired/);
});

test("preflight blocks an actor that is not an allowed executor", () => {
  const result = freshPreflight({ as: "someone-else" });
  assert.equal(result.verdict, "BLOCKED");
  assert.match(result.reasons.join("\n"), /not an allowed executor/);
});

test("preflight blocks while HOLD is set", () => {
  const result = freshPreflight({ hold: true });
  assert.equal(result.verdict, "BLOCKED");
  assert.match(result.reasons.join("\n"), /HOLD/);
});

test("preflight blocks a missing card and a non-MERGE-READY recommendation", () => {
  assert.match(freshPreflight({ card: null }).reasons.join("\n"), /no verdict card/);
  const blockedCard = parseCard(cardText({ recommendation: "BLOCKED" }));
  const result = freshPreflight({ card: blockedCard });
  assert.equal(result.verdict, "BLOCKED");
  assert.match(result.reasons.join("\n"), /not MERGE-READY/);
});

test("preflight blocks a gate stamp that does not name T2 and blocks a non-APPROVE review", () => {
  const badGate = parseCard(cardText({ gate: "t2 pass stamp=refs/heads/main" }));
  assert.equal(gateStampOk(badGate), false);
  assert.match(freshPreflight({ card: badGate }).reasons.join("\n"), /does not name T2/);
  const badReceipt = parseCard(cardText({ receipt: "reviewer=human:x receipt=reviews/7.md range=a..b verdict=REQUEST_CHANGES" }));
  assert.match(freshPreflight({ card: badReceipt }).reasons.join("\n"), /not APPROVE/);
  assert.match(freshPreflight({ receiptVerified: false }).reasons.join("\n"), /did not verify/);
});

test("audit passes a merge whose tree, parents, actor and preflight all match", () => {
  const result = freshAudit();
  assert.equal(result.verdict, "AUDIT-OK");
  assert.equal(result.exit, 0);
  assert.deepEqual(result.mismatches, []);
  assert.equal(result.action, "none");
});

test("audit reports a tree mismatch", () => {
  const result = freshAudit({ merge: freshMerge({ tree: "5".repeat(40) }) });
  assert.equal(result.verdict, "AUDIT-MISMATCH");
  assert.match(result.mismatches.join("\n"), /tree mismatch/);
});

test("audit reports a second-parent mismatch", () => {
  const result = freshAudit({ merge: freshMerge({ parents: [BASE, "6".repeat(40)] }) });
  assert.equal(result.verdict, "AUDIT-MISMATCH");
  assert.match(result.mismatches.join("\n"), /second parent mismatch/);
});

test("audit reports an actor mismatch", () => {
  const result = freshAudit({ actor: "someone-else", preflight: { as: "someone-else", at: PRE_AT, author: "someone-else" } });
  assert.equal(result.verdict, "AUDIT-MISMATCH");
  assert.match(result.mismatches.join("\n"), /actor mismatch/);
});

test("audit reports a merged non-ready card, a stale card, and a non-merge commit", () => {
  assert.match(freshAudit({ card: parseCard(cardText({ recommendation: "BLOCKED" })) }).mismatches.join("\n"), /non-ready card was merged/);
  assert.match(freshAudit({ card: parseCard(cardText({ stale: "base moved to " + "7".repeat(40) })) }).mismatches.join("\n"), /stale when merged/);
  assert.match(freshAudit({ merge: freshMerge({ parents: [BASE] }) }).mismatches.join("\n"), /exactly two parents/);
});

test("audit reports a preflight comment that is missing, by another actor, or older than the window", () => {
  assert.match(freshAudit({ preflight: null }).mismatches.join("\n"), /no preflight comment/);
  assert.match(freshAudit({ preflight: { as: DESIGNER, at: PRE_AT, author: DESIGNER } }).mismatches.join("\n"), /preflight actor mismatch/);
  const old = isodate(MERGED_AT, -(PREFLIGHT_TTL_MINUTES + 1));
  assert.match(freshAudit({ preflight: { as: OWNER, at: old, author: OWNER } }).mismatches.join("\n"), /not within 30 minutes/);
  const afterMerge = isodate(MERGED_AT, 1);
  assert.match(freshAudit({ preflight: { as: OWNER, at: afterMerge, author: OWNER } }).mismatches.join("\n"), /not within 30 minutes/);
  assert.match(freshAudit({ mergedAt: "" }).mismatches.join("\n"), /not within 30 minutes/);
});

test("audit reports a merge commit that is not an ancestor of dev/build", () => {
  const result = freshAudit({ onBase: false });
  assert.equal(result.verdict, "AUDIT-MISMATCH");
  assert.match(result.mismatches.join("\n"), /not an ancestor of origin\/dev\/build/);
});

test("an audit mismatch stops and reports; the guard never reverts", () => {
  const result = freshAudit({ merge: freshMerge({ tree: "5".repeat(40) }) });
  assert.equal(result.verdict, "AUDIT-MISMATCH");
  assert.equal(result.exit, 3);
  assert.equal(result.action, "stop");
  assert.doesNotMatch(result.action, /revert/);
});

test("the git boundary refuses every mutating subcommand", () => {
  for (const args of [["revert", "HEAD"], ["reset", "--hard", "HEAD"], ["push", "origin", "dev/build"], ["merge", "x"], ["commit", "-m", "x"], ["cherry-pick", "abc"]]) {
    assert.throws(() => assertGitRead(args), /read-only/, "refused git " + args.join(" "));
  }
  for (const args of [["rev-parse", "HEAD"], ["merge-tree", "--write-tree", "a", "b"], ["merge-base", "--is-ancestor", "a", "b"]]) {
    assert.doesNotThrow(() => assertGitRead(args));
  }
});

test("the gh boundary allows reading and a preflight comment but never a merge", () => {
  assert.doesNotThrow(() => assertGhAllowed(["pr", "view", "7"]));
  assert.doesNotThrow(() => assertGhAllowed(["pr", "comment", "7"]));
  assert.throws(() => assertGhAllowed(["pr", "merge", "7"]), /refused/);
  assert.throws(() => assertGhAllowed(["pr", "close", "7"]), /refused/);
});

test("parsePreflightComment finds the marker and ignores other comments", () => {
  const body = "Autopilot preflight\n<!-- autopilot:preflight pr=7 as=" + OWNER + " at=" + PRE_AT + " -->\nResult: MERGE-READY";
  const found = parsePreflightComment([{ author: { login: "someone" }, body }, { author: { login: OWNER }, createdAt: PRE_AT, body }], PR, OWNER);
  assert.equal(found.as, OWNER);
  assert.equal(found.at, PRE_AT);
  assert.equal(found.author, OWNER);
  const designerForgingOwner = { author: { login: DESIGNER }, createdAt: PRE_AT, body: body.replace("as=" + OWNER, "as=" + OWNER) };
  assert.equal(parsePreflightComment([designerForgingOwner], PR, OWNER), null, "a designer's comment is not the owner's preflight");
  const noResult = { author: { login: OWNER }, createdAt: PRE_AT, body: body.replace("Result: MERGE-READY", "Result: BLOCKED") };
  assert.equal(parsePreflightComment([noResult], PR, OWNER), null);
});

test("mergeTree computes T2 and reports a conflicting pair", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "a.txt": "a\n" });
  const head = repo.commit({ "b.txt": "b\n" });
  assert.equal(mergeTree(repo.dir, base, head).tree, repo.git(["rev-parse", head + "^{tree}"]));

  repo.git(["checkout", "-q", "-b", "side", base]);
  repo.commit({ "a.txt": "side\n" });
  repo.git(["checkout", "-q", "main"]);
  repo.commit({ "a.txt": "main\n" });
  const conflict = mergeTree(repo.dir, repo.git(["rev-parse", "side"]), repo.git(["rev-parse", "HEAD"]));
  assert.equal(conflict.conflict, true);
  assert.equal(conflict.tree, null);
});

test("mergeFacts reads the tree and parents of a real merge commit", (t) => {
  const repo = scratch(t);
  repo.commit({ "a.txt": "a\n" });
  repo.git(["checkout", "-q", "-b", "side"]);
  const head = repo.commit({ "b.txt": "b\n" });
  repo.git(["checkout", "-q", "main"]);
  repo.commit({ "c.txt": "c\n" });
  repo.git(["merge", "--no-ff", "-m", "Merge side", "side"]);
  const merge = repo.git(["rev-parse", "HEAD"]);
  const facts = mergeFacts(repo.dir, merge);
  assert.equal(facts.parents.length, 2);
  assert.equal(facts.parents[1], head);
  assert.equal(facts.tree, repo.git(["rev-parse", merge + "^{tree}"]));
});

test("prFromMerge reads only the canonical GitHub merge subject", (t) => {
  const repo = scratch(t);
  repo.commit({ "a.txt": "a\n" });
  repo.git(["commit", "--allow-empty", "-m", "Merge pull request #7 from owner/branch"]);
  assert.equal(prFromMerge(repo.dir, "HEAD"), 7);
  repo.git(["commit", "--allow-empty", "-m", "Merge fix/scripts-harness-train-1204: work (#162 #160 #159)"]);
  assert.equal(prFromMerge(repo.dir, "HEAD"), null);
  repo.git(["commit", "--allow-empty", "-m", "fix #160 (#161)"]);
  assert.equal(prFromMerge(repo.dir, "HEAD"), null);
});

test("preflight counts a gate stamp only when gate-stamp.js reads it as a stamp for that ref", (t) => {
  const repo = guardRepo(t);
  fakeReceiptVerifier(repo.dir);
  const tree = mergeTree(repo.dir, repo.base, repo.head).tree;
  const stampRef = "refs/gates/full/" + tree;
  const gate = "full pass stamp=" + stampRef;
  const body = verdictCard({ pr: PR, base: repo.base, head: repo.head, tree, gate, receipt: receiptLine(repo) });
  const view = { headRefOid: repo.head, author: { login: OWNER }, labels: [], comments: [{ author: { login: OWNER }, createdAt: PRE_AT, body }] };
  const bin = fakeGhView(repo.dir, view);
  const args = ["--pr", String(PR), "--as", OWNER, "--no-comment"];

  writeStamp(repo, stampRef, repo.head);
  let result = runGuard(repo, bin, args);
  assert.equal(result.status, 0, result.out + result.err);
  assert.match(result.out, /^MERGE-READY$/m);

  repo.git(["update-ref", stampRef, repo.head]);
  result = runGuard(repo, bin, args);
  assert.equal(result.status, 3, result.out + result.err);
  assert.match(result.out, /^BLOCKED$/m, "a plain update-ref is not a gate stamp");

  const design = writeStamp(repo, "refs/gates/design/" + tree, repo.head);
  repo.git(["update-ref", stampRef, design]);
  result = runGuard(repo, bin, args);
  assert.equal(result.status, 3, result.out + result.err);
  assert.match(result.out, /^BLOCKED$/m, "a design stamp copied to the full name is not a full stamp");

  repo.git(["update-ref", "-d", stampRef]);
  result = runGuard(repo, bin, args);
  assert.equal(result.status, 3, result.out + result.err);
  assert.match(result.out, /^BLOCKED$/m, "a deleted stamp ref is missing, not a pass");
  assert.match(result.out, /gate stamp is missing/, result.out);
});

// B1: the guard's gate check must apply the record's own range, as merge-gate.covered() does. A full stamp whose
// recorded range starts above the card base gated some other range, so preflight blocks the card.
test("B1: a full stamp whose recorded range starts above the card base blocks preflight", (t) => {
  const repo = guardRepo(t);
  fakeReceiptVerifier(repo.dir);
  const tree = mergeTree(repo.dir, repo.base, repo.head).tree;
  const stampRef = "refs/gates/full/" + tree;
  const gate = "full pass stamp=" + stampRef;
  const body = verdictCard({ pr: PR, base: repo.base, head: repo.head, tree, gate, receipt: receiptLine(repo) });
  const view = { headRefOid: repo.head, author: { login: OWNER }, labels: [], comments: [{ author: { login: OWNER }, createdAt: PRE_AT, body }] };
  const bin = fakeGhView(repo.dir, view);
  writeStamp(repo, stampRef, repo.head, { base: repo.head });
  const result = runGuard(repo, bin, ["--pr", String(PR), "--as", OWNER, "--no-comment"]);
  assert.equal(result.status, 3, result.out + result.err);
  assert.match(result.out, /^BLOCKED$/m);
  assert.equal(gateStamp.state(repo.dir, stampRef), "stamp");
  assert.equal(gateStamp.recordDeltaCovers(repo.dir, stampRef, repo.base), false);
});

// A legacy record with no base is a stamp to merge-gate.covered() and to the train, so the guard must read it the
// same way; otherwise the train can label a card MERGE-READY on a stamp the guard calls missing.
test("a legacy gate record with no base is a stamp to the guard and the train alike", (t) => {
  const repo = guardRepo(t);
  fakeReceiptVerifier(repo.dir);
  const tree = mergeTree(repo.dir, repo.base, repo.head).tree;
  const stampRef = "refs/gates/full/" + tree;
  const gate = "full pass stamp=" + stampRef;
  const body = verdictCard({ pr: PR, base: repo.base, head: repo.head, tree, gate, receipt: receiptLine(repo) });
  const view = { headRefOid: repo.head, author: { login: OWNER }, labels: [], comments: [{ author: { login: OWNER }, createdAt: PRE_AT, body }] };
  const bin = fakeGhView(repo.dir, view);
  writeStamp(repo, stampRef, repo.head, { base: undefined });
  assert.equal(gateStamp.read(repo.dir, stampRef).base, "");
  const result = runGuard(repo, bin, ["--pr", String(PR), "--as", OWNER, "--no-comment"]);
  assert.equal(result.status, 0, result.out + result.err);
  assert.match(result.out, /^MERGE-READY$/m);
});

// S2: the HOLD path is one source across the landing path, checked in this order: an explicit file, the autopilot
// dir, then the default dir.
test("holdPath resolves the explicit file, then the autopilot dir, then the default", () => {
  const home = "/home/x";
  assert.equal(holdPath({}, home), path.join(home, ".claude/orchestrate/parentodo-autopilot", "HOLD"));
  assert.equal(holdPath({ PARENTODO_AUTOPILOT_DIR: "/tmp/auto" }, home), "/tmp/auto/HOLD");
  assert.equal(holdPath({ PARENTODO_AUTOPILOT_DIR: "/tmp/auto", PARENTODO_AUTOPILOT_HOLD: "/tmp/stop" }, home), "/tmp/stop");
});

test("audit fails closed when origin/dev/build cannot be fetched, instead of reading a stale ref", (t) => {
  const repo = guardRepo(t);
  repo.git(["merge", "--no-ff", "-m", "Merge feature", "feature"]);
  const merge = repo.git(["rev-parse", "HEAD"]);
  const tree = repo.git(["rev-parse", merge + "^{tree}"]);
  repo.git(["fetch", "-q", "origin", "dev/build"]);
  const gate = "full pass stamp=refs/gates/full/" + tree;
  const card = verdictCard({ pr: PR, base: repo.base, head: repo.head, tree, gate, receipt: receiptLine(repo) });
  const preflightBody = "Autopilot preflight\n<!-- autopilot:preflight pr=" + PR + " as=" + OWNER + " at=" + PRE_AT + " -->\nResult: MERGE-READY";
  const view = {
    state: "MERGED",
    author: { login: OWNER },
    labels: [],
    comments: [
      { author: { login: OWNER }, createdAt: PRE_AT, body: card },
      { author: { login: OWNER }, createdAt: PRE_AT, body: preflightBody },
    ],
    mergedBy: { login: OWNER },
    mergedAt: MERGED_AT,
  };
  const bin = fakeGhView(repo.dir, view);
  const args = ["--audit", merge, "--pr", String(PR)];

  let result = runGuard(repo, bin, args);
  assert.equal(result.status, 0, result.out + result.err);
  assert.match(result.out, /^AUDIT-OK$/m);

  repo.git(["remote", "set-url", "origin", path.join(repo.dir, "broken-remote")]);
  result = runGuard(repo, bin, args);
  assert.equal(result.status, 3, result.out + result.err);
  assert.match(result.out, /^AUDIT-MISMATCH$/m);
  assert.match(result.out, /Action: stop/);
});


// Issue #165: a receipt path with a space split the Card-Id between the producer and the guard.
test("a verdict-card producer card with a spaced receipt path passes the guard's card id check", () => {
  const { buildCard, renderCard } = require("./lib/verdict-card.js");
  const stamp = "refs/gates/t2/" + TREE;
  for (const receipt of ["reviews/a b.md", "reviews/50%.md", "reviews/a%20b.md", "reviews/tab\there.md"]) {
    const facts = {
      pr: { number: PR }, range: { base: BASE, head: HEAD }, merge: { tree: TREE }, cardTime: PRE_AT,
      gate: { kind: "t2", pass: true, stamp },
      review: { reviewer: "human:reviewer", receipt, verdict: "APPROVE" },
    };
    const parsed = parseCard(renderCard(buildCard(facts)));
    assert.ok(parsed, "the producer card parses for " + receipt);
    assert.equal(parsed.receipt.path, receipt);
    assert.equal(parsed.receipt.verdict, "APPROVE");
    const result = preflight({
      pr: PR, as: OWNER, card: { ...parsed, recommendation: "MERGE-READY" }, current: { base: BASE, head: HEAD },
      tree: TREE, gateKnown: true, receiptVerified: true, hold: false, allowedActors: ALLOWED,
    });
    assert.deepEqual(result.reasons.filter((reason) => /card id mismatch/.test(reason)), [], receipt);
  }
});
