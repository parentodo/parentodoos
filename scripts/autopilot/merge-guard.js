#!/usr/bin/env node
"use strict";
// The merge executor's preflight and the post-merge audit for the autopilot train (issue #146 criteria 11 to 14).
//   merge-guard.js --pr <n> --as <login>   expiry and preflight. MERGE-READY (exit 0) or reasons (exit 3).
//   merge-guard.js --audit <merge-sha>     tree, parents, actor and the preflight comment of a landed merge.
// The guard never reverts and never calls a merge. Every git subcommand goes through a read-only allowlist, and every
// gh subcommand through another; a mutating call throws before it runs.
//
// The verdict card is the PR comment issue #146 criterion 10 describes, plus Card-Id and Stale. It counts only when the
// lead (the owner token) wrote it, so a designer cannot author or override one. Its id binds one card to one patch:
// Card-Id = sha256(pr|D|H|T2|gate|receipt), first 16 hex, where gate is the trimmed Gate: line value and receipt the
// trimmed Independent review: line value, both taken verbatim from the card. A producer that writes a card calls
// cardId() with the strings it writes, so the two cannot drift.
//
// D is the base sha (origin/dev/build), H the PR head sha, T2 the merge tree of D and H from
// `git merge-tree --write-tree`. A base move or a head move expires the card; expiry() re-reads both. The gate stamp
// must name T2 and the gate kind, the receipt must verify through review-receipt.sh, and the preflight comment must be
// by the executor no earlier and no more than 30 minutes before the merge.
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const gateStamp = require("../verify/lib/gate-stamp.js");

/** @typedef {{kind:string, result:string, stamp:string, raw:string}} Gate */
/** @typedef {{reviewer:string, path:string, range:string, verdict:string, raw:string}} Receipt */
/** @typedef {{recommendation:string, cardId:string, base:string, head:string, tree:string, cardTime:string, gate:Gate, receipt:Receipt, stale:string}} Card */
/** @typedef {{base:string, head:string}} Current  the base and head read now */
/** @typedef {{verdict:string, exit:number, reasons:string[]}} PreflightResult */
/** @typedef {{sha:string, tree:string, parents:string[]}} MergeFacts */
/** @typedef {{as:string, at:string, author:string}} PreflightComment */
/** @typedef {{verdict:string, exit:number, mismatches:string[], action:string}} AuditResult */

const OWNER = "maceopark";
const DESIGNERS = ["enjay99"];
const PREFLIGHT_TTL_MINUTES = 30;
const PREFLIGHT_MARKER = "autopilot:preflight";
const SHA = /^[0-9a-f]{40}([0-9a-f]{24})?$/;

// Git may read history and write nothing that changes a branch, a commit or a tree. fetch (allowed) updates only the
// remote-tracking refs; it cannot undo a merge. The subcommands that can (revert, reset, merge, commit, push,
// cherry-pick) are refused here, so no later code path can reach them.
const GIT_ALLOWED = new Set(["rev-parse", "rev-list", "merge-tree", "merge-base", "cat-file", "show", "log", "for-each-ref", "show-ref", "ls-remote", "fetch"]);
// gh may read a PR and post the preflight comment. It may not merge, close, or touch anything else.
const GH_ALLOWED = new Set(["view", "comment"]);

/** Boundary. Throws before a mutating git subcommand can run. */
function assertGitRead(args) {
  if (!GIT_ALLOWED.has(args[0])) throw new Error("merge-guard is read-only; refused git " + args.join(" "));
}

/** Boundary. Throws before a gh subcommand other than reading a PR or commenting can run. Never a merge. */
function assertGhAllowed(args) {
  if (args[0] !== "pr" || !GH_ALLOWED.has(args[1])) throw new Error("merge-guard refused gh " + args.join(" "));
}

/** Pure. sha256(pr|D|H|T2|gate|receipt), first 16 hex. @returns {string} */
function cardId(pr, base, head, tree, gate, receipt) {
  return crypto.createHash("sha256").update([pr, base, head, tree, gate, receipt].join("|")).digest("hex").slice(0, 16);
}

const hasField = (text, key) => new RegExp("^" + key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ":[ \\t]*", "m").test(text);
const readField = (text, key) => {
  const match = text.match(new RegExp("^" + key.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ":[ \\t]*(.*)$", "m"));
  return match ? match[1].trim() : "";
};

/**
 * Pure. The verdict card, or null when the body is not a card, does not start with the card header, or lacks a field
 * criterion 10 requires. @returns {Card|null}
 */
function parseCard(text) {
  if (typeof text !== "string" || !text.trimStart().startsWith("Autopilot verdict")) return null;
  const recommendation = readField(text, "Recommendation");
  const id = readField(text, "Card-Id");
  const base = readField(text, "Base D");
  const head = readField(text, "Head H");
  const tree = readField(text, "Merge tree T2");
  const gateRaw = readField(text, "Gate");
  const receiptRaw = readField(text, "Independent review");
  if (!recommendation || !id || !SHA.test(base) || !SHA.test(head) || !SHA.test(tree) || !gateRaw || !receiptRaw) return null;
  if (!hasField(text, "Card time") || !hasField(text, "Stale")) return null;
  const gateTokens = gateRaw.split(/\s+/);
  const stamp = (gateRaw.match(/stamp=(\S+)/) || [])[1] || "";
  const receiptPath = (receiptRaw.match(/receipt=(\S+)/) || [])[1] || "";
  return {
    recommendation,
    cardId: id,
    base,
    head,
    tree,
    cardTime: readField(text, "Card time"),
    gate: { kind: gateTokens[0] || "", result: gateTokens[1] || "", stamp, raw: gateRaw },
    receipt: {
      reviewer: (receiptRaw.match(/reviewer=(\S+)/) || [])[1] || "",
      path: receiptPath,
      range: (receiptRaw.match(/range=(\S+)/) || [])[1] || "",
      verdict: (receiptRaw.match(/verdict=(\S+)/) || [])[1] || "",
      raw: receiptRaw,
    },
    stale: readField(text, "Stale"),
  };
}

/** Pure. The newest verdict card the lead wrote, or null. A card by anyone else is ignored. @returns {Card|null} */
function latestCard(comments, before) {
  let best = null;
  let bestAt = "";
  for (const comment of comments) {
    const author = comment && comment.author && comment.author.login;
    if (author !== OWNER) continue;
    const card = parseCard(typeof comment === "string" ? comment : comment.body || "");
    if (!card) continue;
    const at = (comment && comment.createdAt) || "";
    if (before && at && at > before) continue;
    if (!best || at >= bestAt) {
      best = card;
      bestAt = at;
    }
  }
  return best;
}

/** Pure. A card is valid for the base and head it names, and only those. @returns {{expired:boolean, reasons:string[]}} */
function expiry(card, current) {
  const reasons = [];
  if (card.stale && !/^no$/i.test(card.stale.trim())) reasons.push("card is marked stale: " + card.stale);
  if (current.base !== card.base) reasons.push("base moved to " + current.base);
  if (current.head !== card.head) reasons.push("head moved to " + current.head);
  return { expired: reasons.length > 0, reasons };
}

/** Pure. A gate stamp names the gate kind and T2, not just any ref. */
function gateStampOk(card) {
  return new RegExp("^refs/gates/" + card.gate.kind.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "/" + card.tree + "(/|$)").test(card.gate.stamp);
}

const blocked = (reasons) => ({ verdict: "BLOCKED", exit: 3, reasons });

/**
 * Pure. Criterion 13. Recomputes D, H, T2, gate, receipt, stop state and actor, then answers MERGE-READY or the reasons.
 * tree is the T2 recomputed from current D and H (null on conflict); gateState is gate-stamp.js's read of the stamp
 * ref and gateKnown says it is a stamp, and receiptVerified says review-receipt.sh verified the receipt. @returns {PreflightResult}
 */
function preflight(input) {
  if (input.hold) return blocked(["HOLD is set; no new card and no merge"]);
  const card = input.card;
  if (!card) return blocked(["no verdict card on the PR"]);
  if (card.recommendation !== "MERGE-READY") {
    const verdict = card.recommendation === "UNKNOWN" || card.recommendation === "OWNER-GATE" ? card.recommendation : "BLOCKED";
    return { verdict, exit: 3, reasons: ["card recommendation is " + card.recommendation + ", not MERGE-READY"] };
  }
  const reasons = [];
  const expected = cardId(input.pr, card.base, card.head, card.tree, card.gate.stamp, card.receipt.path);
  if (expected !== card.cardId) reasons.push("card id mismatch: card says " + card.cardId + ", recomputed " + expected);
  const stale = expiry(card, input.current);
  if (stale.expired) for (const reason of stale.reasons) reasons.push("card expired: " + reason);
  if (input.tree === null || input.tree === undefined) reasons.push("cannot compute T2: the merge conflicts");
  else if (input.tree !== card.tree) reasons.push("tree mismatch: card T2 " + card.tree + ", merged " + input.tree);
  if (!gateStampOk(card)) reasons.push("gate stamp does not name T2 and gate " + card.gate.kind + ": " + (card.gate.stamp || "(none)"));
  else if (input.gateState === "foreign") reasons.push("gate stamp is not a record for " + card.gate.stamp);
  else if (!input.gateKnown) reasons.push("gate stamp is missing: " + card.gate.stamp);
  else if (card.gate.result !== "pass") reasons.push("gate is " + card.gate.result + ", not pass");
  if (card.receipt.verdict !== "APPROVE") reasons.push("card review is " + (card.receipt.verdict || "missing") + ", not APPROVE");
  else if (!input.receiptVerified) reasons.push("independent review receipt did not verify for " + card.head);
  if (!input.allowedActors.includes(input.as)) reasons.push("actor " + input.as + " is not an allowed executor of this PR");
  return reasons.length ? blocked(reasons) : { verdict: "MERGE-READY", exit: 0, reasons: [] };
}

/**
 * Pure. Criteria 12 and 14. The merge commit must be on origin/dev/build, its tree must equal T2, its second parent
 * must be H, its first parent must still be D, its actor must be allowed, and its preflight must be by that actor no
 * earlier than, and no more than 30 minutes before, the merge. Any mismatch stops and reports. The guard does not
 * revert: the action is only "none" or "stop".
 * @returns {AuditResult}
 */
function audit(input) {
  const mismatches = [];
  const card = input.card;
  if (!card) {
    mismatches.push("no verdict card on the PR");
  } else {
    const expected = cardId(input.pr, card.base, card.head, card.tree, card.gate.stamp, card.receipt.path);
    if (expected !== card.cardId) mismatches.push("card id mismatch: card says " + card.cardId + ", recomputed " + expected);
    if (card.recommendation !== "MERGE-READY") mismatches.push("card recommendation is " + card.recommendation + ", not MERGE-READY (a non-ready card was merged)");
    if (card.stale && !/^no$/i.test(card.stale.trim())) mismatches.push("card was stale when merged: " + card.stale);
    if (!gateStampOk(card)) mismatches.push("gate stamp does not name T2 and gate " + card.gate.kind + ": " + (card.gate.stamp || "(none)"));
    else if (card.gate.result !== "pass") mismatches.push("card gate is " + card.gate.result + ", not pass");
    if (input.merge.parents.length !== 2) mismatches.push("merge commit does not have exactly two parents (" + input.merge.parents.length + ")");
    if (input.merge.parents[0] !== card.base) mismatches.push("first parent (base) mismatch: merge parent " + input.merge.parents[0] + ", card base " + card.base + " (an expired card was merged)");
    if (input.merge.parents[1] !== card.head) mismatches.push("second parent mismatch: merge parent " + (input.merge.parents[1] || "(none)") + ", card head " + card.head);
    if (input.merge.tree !== card.tree) mismatches.push("tree mismatch: merge tree " + input.merge.tree + ", card T2 " + card.tree);
  }
  if (input.merged === false) mismatches.push("PR state is not MERGED");
  if (!input.onBase) mismatches.push("merge commit is not an ancestor of origin/dev/build");
  if (!input.allowedActors.includes(input.actor)) mismatches.push("actor mismatch: " + (input.actor || "(none)") + " is not an allowed executor");
  const pf = input.preflight;
  if (!pf) mismatches.push("no preflight comment by the merge executor");
  else {
    if (pf.author !== input.actor || pf.as !== input.actor) mismatches.push("preflight actor mismatch: preflight by " + (pf.author || pf.as) + " as " + pf.as + ", merge by " + input.actor);
    const minutes = (Date.parse(input.mergedAt) - Date.parse(pf.at)) / 60000;
    if (!(minutes >= 0 && minutes <= PREFLIGHT_TTL_MINUTES)) mismatches.push("preflight comment is not within " + PREFLIGHT_TTL_MINUTES + " minutes before the merge (preflight " + pf.at + ", merged " + (input.mergedAt || "(none)") + ")");
  }
  return mismatches.length ? { verdict: "AUDIT-MISMATCH", exit: 3, mismatches, action: "stop" } : { verdict: "AUDIT-OK", exit: 0, mismatches: [], action: "none" };
}

/**
 * Pure. The newest preflight marker the given actor wrote, or null. The comment's author is authoritative: the marker's
 * `as` must match it, and the comment's createdAt is the time used for the window.
 * @returns {PreflightComment|null}
 */
function parsePreflightComment(comments, pr, actor) {
  let best = null;
  for (const comment of comments) {
    const author = comment && comment.author && comment.author.login;
    if (author !== actor) continue;
    const body = typeof comment === "string" ? comment : comment.body || "";
    const marker = body.match(new RegExp("<!--\\s*" + PREFLIGHT_MARKER + "\\s+([^>]*?)-->"));
    if (!marker || !/^Result:[ \t]*MERGE-READY[ \t]*$/m.test(body)) continue;
    const fields = {};
    for (const token of marker[1].trim().split(/\s+/)) {
      const at = token.indexOf("=");
      if (at > 0) fields[token.slice(0, at)] = token.slice(at + 1);
    }
    if (!fields.as || fields.pr === undefined || String(fields.pr) !== String(pr)) continue;
    if (fields.as !== author) continue;
    const at = (comment && comment.createdAt) || fields.at;
    if (!at) continue;
    if (!best || (Date.parse(at) || 0) >= (Date.parse(best.at) || 0)) best = { as: author, at, author };
  }
  return best;
}

/** Boundary. One git call, refused unless it is on the read-only allowlist. */
function runGit(cwd, args) {
  assertGitRead(args);
  const result = spawnSync("git", ["-c", "core.quotePath=false", ...args], { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  if (result.error) throw result.error;
  return result;
}

/** Boundary. One gh call through the gh allowlist. @returns {string} */
function runGh(cwd, args) {
  assertGhAllowed(args);
  const result = spawnSync("gh", args, { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  if (result.status !== 0) throw new Error("gh " + args.join(" ") + ": " + (result.stderr || "").trim());
  return result.stdout;
}

const revParse = (cwd, rev) => runGit(cwd, ["rev-parse", "--verify", "--quiet", "--end-of-options", rev + "^{commit}"]).stdout.trim();

/** Boundary. The T2 merge tree of base and head, or a conflict. @returns {{tree:string|null, conflict:boolean}} */
function mergeTree(cwd, base, head) {
  const result = runGit(cwd, ["merge-tree", "--write-tree", base, head]);
  if (result.status === 0) return { tree: result.stdout.split("\n")[0].trim(), conflict: false };
  if (result.status === 1) return { tree: null, conflict: true };
  throw new Error("git merge-tree failed: " + (result.stderr || "").trim());
}

/** Boundary. The tree and parents of a commit. @returns {MergeFacts} */
function mergeFacts(cwd, sha) {
  const tree = runGit(cwd, ["rev-parse", sha + "^{tree}"]).stdout.trim();
  const parents = runGit(cwd, ["rev-list", "--parents", "-n", "1", sha]).stdout.trim().split(/\s+/).slice(1);
  return { sha, tree, parents };
}

/** Boundary. The stamp state of a ref through the one stamp reader: "stamp", "foreign" or "none". */
const gateStampState = (cwd, ref) => (ref ? gateStamp.state(cwd, ref) : "none");

/** Boundary. Runs the repo's own receipt verifier; a receipt counts only when it covers this base and head. */
function receiptVerified(cwd, card) {
  const verifier = path.join(cwd, "scripts/review/review-receipt.sh");
  if (!card || !card.receipt.path || !fs.existsSync(verifier)) return false;
  const result = spawnSync("bash", [verifier, "verify", "--base", card.base, card.head], { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
  return result.status === 0;
}

const isAncestor = (cwd, maybeAncestor, descendant) => runGit(cwd, ["merge-base", "--is-ancestor", maybeAncestor, descendant]).status === 0;

const holdPath = () => process.env.PARENTODO_AUTOPILOT_HOLD || path.join(os.homedir(), ".claude/orchestrate/parentodo-autopilot", "HOLD");

/** Boundary. The executors criterion 1 allows: the owner, and a designer only on a PR that carries no owner-gate. */
function allowedActorsFor(author, labels) {
  const actors = [OWNER];
  if (author && DESIGNERS.includes(author) && !labels.includes("owner-gate")) actors.push(author);
  return actors;
}

function prView(cwd, pr, fields) {
  return JSON.parse(runGh(cwd, ["pr", "view", String(pr), "--json", fields]));
}

/** Boundary. Refreshes origin/dev/build and fails closed when the fetch fails, so a stale ref is never used as D. */
function remoteBase(cwd) {
  const fetched = runGit(cwd, ["fetch", "--quiet", "origin", "dev/build"]);
  if (fetched.status !== 0) throw new Error("cannot refresh origin/dev/build: " + (fetched.stderr || "").trim());
  const base = revParse(cwd, "refs/remotes/origin/dev/build");
  if (!base) throw new Error("origin/dev/build is not fetched; run git fetch origin dev/build");
  return base;
}

/** Boundary. The PR number of a GitHub merge commit, from its canonical subject. */
function prFromMerge(cwd, sha) {
  const subject = runGit(cwd, ["log", "-1", "--format=%s", sha]).stdout.trim();
  const match = subject.match(/^Merge pull request #(\d+) from /);
  return match ? Number(match[1]) : null;
}

function postPreflight(cwd, pr, as, at) {
  const body = ["Autopilot preflight", "<!-- " + PREFLIGHT_MARKER + " pr=" + pr + " as=" + as + " at=" + at + " -->", "Result: MERGE-READY"].join("\n");
  runGh(cwd, ["pr", "comment", String(pr), "--body", body]);
}

function runPreflight(cwd, options) {
  const base = remoteBase(cwd);
  const view = prView(cwd, options.pr, "headRefOid,author,labels,comments");
  const head = view.headRefOid;
  const tree = base && head ? mergeTree(cwd, base, head) : { tree: null, conflict: true };
  const card = latestCard(view.comments || []);
  const gateState = card ? gateStampState(cwd, card.gate.stamp) : "none";
  const result = preflight({
    pr: Number(options.pr),
    as: options.as,
    card,
    current: { base, head },
    tree: tree.tree,
    gateState,
    gateKnown: gateState === "stamp",
    receiptVerified: card ? receiptVerified(cwd, card) : false,
    hold: fs.existsSync(holdPath()),
    allowedActors: allowedActorsFor(view.author && view.author.login, (view.labels || []).map((label) => label.name)),
  });
  if (result.exit === 0 && !options["no-comment"]) postPreflight(cwd, options.pr, options.as, new Date().toISOString());
  return { ...result, card, hold: fs.existsSync(holdPath()) };
}

function runAudit(cwd, options) {
  const fetched = runGit(cwd, ["fetch", "--quiet", "origin", "dev/build"]);
  if (fetched.status !== 0) {
    return { verdict: "AUDIT-MISMATCH", exit: 3, mismatches: ["cannot refresh origin/dev/build: " + (fetched.stderr || "").trim()], action: "stop" };
  }
  const sha = revParse(cwd, options.audit);
  if (!sha) return { verdict: "AUDIT-MISMATCH", exit: 3, mismatches: ["unknown merge commit " + options.audit], action: "stop" };
  const facts = mergeFacts(cwd, sha);
  const onBase = isAncestor(cwd, sha, "refs/remotes/origin/dev/build");
  const pr = options.pr ? Number(options.pr) : prFromMerge(cwd, sha);
  if (!pr) return { verdict: "AUDIT-MISMATCH", exit: 3, mismatches: ["cannot find the PR for merge commit " + sha], action: "stop" };
  const view = prView(cwd, pr, "state,author,labels,comments,mergedBy,mergedAt");
  const actor = (view.mergedBy && view.mergedBy.login) || "";
  return audit({
    pr,
    merge: { sha, tree: facts.tree, parents: facts.parents },
    card: latestCard(view.comments || [], view.mergedAt || ""),
    actor,
    preflight: parsePreflightComment(view.comments || [], pr, actor),
    mergedAt: view.mergedAt || "",
    allowedActors: allowedActorsFor(view.author && view.author.login, (view.labels || []).map((label) => label.name)),
    merged: view.state === "MERGED",
    onBase,
  });
}

const USAGE = [
  "usage: merge-guard.js --pr <n> --as <login> [--no-comment]   expiry and preflight",
  "       merge-guard.js --audit <merge-sha> [--pr <n>]          post-merge audit",
].join("\n");

function parseOptions(argv) {
  const options = {};
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--pr" || arg === "--as" || arg === "--audit") {
      if (i + 1 >= argv.length) throw new Error(arg + " needs a value");
      options[arg.slice(2)] = argv[(i += 1)];
    } else if (arg === "--no-comment") options["no-comment"] = true;
    else if (arg === "--help" || arg === "-h") options.help = true;
    else throw new Error("unknown option " + arg);
  }
  return options;
}

const firstLine = (error) => String((error && error.message) || error).split("\n")[0];

function main(argv = process.argv.slice(2), cwd = process.cwd()) {
  let options;
  try {
    options = parseOptions(argv);
  } catch (error) {
    console.error(error.message + "\n" + USAGE);
    return 2;
  }
  if (options.help) {
    console.log(USAGE);
    return 0;
  }
  if (options.pr !== undefined && options.as !== undefined && options.audit === undefined) {
    let result;
    try {
      result = runPreflight(cwd, options);
    } catch (error) {
      result = { verdict: "BLOCKED", exit: 3, reasons: ["preflight could not run: " + firstLine(error)] };
    }
    if (result.card) {
      const c = result.card;
      console.log("Recommendation: " + c.recommendation);
      console.log("Card-Id: " + c.cardId);
      console.log("Base D: " + c.base);
      console.log("Head H: " + c.head);
      console.log("Merge tree T2: " + c.tree);
      console.log("Card time: " + c.cardTime);
      console.log("Stale: " + c.stale);
      console.log("Gate: " + c.gate.raw);
      console.log("Independent review: " + c.receipt.raw);
      console.log("Hold: " + (result.hold ? "HOLD is set" : "none"));
    }
    console.log(result.verdict);
    for (const reason of result.reasons) console.log("- " + reason);
    return result.exit;
  }
  if (options.audit !== undefined) {
    let result;
    try {
      result = runAudit(cwd, options);
    } catch (error) {
      result = { verdict: "AUDIT-MISMATCH", exit: 3, mismatches: ["the audit could not run: " + firstLine(error)], action: "stop" };
    }
    console.log(result.verdict);
    for (const reason of result.mismatches) console.log("- " + reason);
    if (result.exit !== 0) console.log("Action: stop. Set HOLD and report to the owner and designer. The guard does not revert.");
    return result.exit;
  }
  console.error(USAGE);
  return 2;
}

module.exports = {
  cardId, parseCard, latestCard, expiry, preflight, audit, parsePreflightComment, gateStampOk,
  mergeTree, mergeFacts, prFromMerge, assertGitRead, assertGhAllowed, gateStampState,
  allowedActorsFor, holdPath,
  OWNER, DESIGNERS, PREFLIGHT_TTL_MINUTES, GIT_ALLOWED, GH_ALLOWED,
};

if (require.main === module) process.exit(main());
