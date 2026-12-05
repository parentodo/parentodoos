"use strict";
// scripts/autopilot/merge-guard.js: the merge executor's preflight and the post-merge audit.
// Issue #146 criteria 11 to 14. The guard never reverts and never calls a merge.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const {
  cardId, parseCard, latestCard, expiry, preflight, audit, parsePreflightComment, gateStampOk,
  mergeTree, mergeFacts, prFromMerge, assertGitRead, assertGhAllowed,
  OWNER, PREFLIGHT_TTL_MINUTES,
} = require("./merge-guard.js");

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
  const id = over.cardId || cardId(fields.pr, fields.base, fields.head, fields.tree, stamp, receipt);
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

test("cardId is 16 hex and changes when any input changes", () => {
  const id = cardId(PR, BASE, HEAD, TREE, GATE, RECEIPT);
  assert.match(id, /^[0-9a-f]{16}$/);
  const variants = [
    cardId(PR + 1, BASE, HEAD, TREE, GATE, RECEIPT),
    cardId(PR, BASE.replace(/1/g, "a"), HEAD, TREE, GATE, RECEIPT),
    cardId(PR, BASE, HEAD.replace(/2/g, "b"), TREE, GATE, RECEIPT),
    cardId(PR, BASE, HEAD, TREE.replace(/3/g, "c"), GATE, RECEIPT),
    cardId(PR, BASE, HEAD, TREE, GATE.replace("pass", "fail"), RECEIPT),
    cardId(PR, BASE, HEAD, TREE, GATE, RECEIPT.replace("APPROVE", "REQUEST_CHANGES")),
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
