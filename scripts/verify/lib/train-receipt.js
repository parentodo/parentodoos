#!/usr/bin/env node
"use strict";
// The receipt rules the train applies on add, review and close, matching review-receipt.sh verify: a full headSha, a
// real reviewer, self-eligibility for a self receipt, and a full-range receipt (never a merge-scope one). A grafts file
// or a shallow clone rewrites ancestry, so it is refused as review-receipt.sh refuses it.
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const AGENT_ID = /^agent:[a-z0-9][a-z0-9._-]*:[A-Za-z0-9][A-Za-z0-9._-]{5,}$/;
const HUMAN_ID = /^human:[A-Za-z0-9][A-Za-z0-9._-]*$/;
const validIdentity = (id) => typeof id === "string" && (AGENT_ID.test(id) || HUMAN_ID.test(id));

function run(cwd, command, args) {
  return spawnSync(command, args, { cwd, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
}
function git(cwd, args) {
  const result = run(cwd, "git", args);
  return result.status === 0 ? String(result.stdout).trim() : null;
}
function commonDir(cwd) {
  const out = git(cwd, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
  return out ? (path.isAbsolute(out) ? out : path.resolve(cwd, out)) : null;
}
function receiptsDir(cwd) {
  return process.env.PARENTODO_REVIEW_RECEIPTS_DIR || path.join(commonDir(cwd), "parentodo-review-receipts");
}
function readReceipt(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}
function fullShaAncestor(cwd, ancestor, commit) {
  if (!/^[0-9a-f]{40}$/.test(ancestor || "") || !/^[0-9a-f]{40}$/.test(commit || "")) return false;
  return run(cwd, "git", ["merge-base", "--is-ancestor", ancestor, commit]).status === 0;
}

function ancestryTrusted(cwd) {
  const grafts = git(cwd, ["rev-parse", "--path-format=absolute", "--git-path", "info/grafts"]);
  if (grafts && fs.existsSync(grafts)) return "a grafts file at " + grafts + " rewrites commit parents, so no receipt ancestry can be trusted";
  if (git(cwd, ["rev-parse", "--is-shallow-repository"]) === "true") return "this is a shallow clone, so no receipt ancestry can be trusted";
  return null;
}

// A self receipt covers only what review-receipt.sh's self_eligible accepts: docs or tests, no policy path, no removed test.
function selfEligible(cwd, from, to) {
  const lib = path.resolve(__dirname, "../../review/lib/self-eligible.sh");
  const splitCheck = path.resolve(__dirname, "../check-split-equivalence.js");
  if (!fs.existsSync(lib)) return { ok: false, reason: "independent receipt is required: " + lib + " is missing" };
  const script = 'source "$SELF_ELIGIBLE"; SPLIT_CHECK="$SELF_SPLIT"; if self_eligible "$1" "$2"; then exit 0; else printf "%s" "$SELF_REASON" >&2; exit 1; fi';
  const result = spawnSync("bash", ["-c", script, "self-eligible", from, to], {
    cwd,
    env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1", SELF_ELIGIBLE: lib, SELF_SPLIT: splitCheck },
    encoding: "utf8",
  });
  if (result.status === 0) return { ok: true };
  const why = String(result.stderr || result.stdout || "").trim();
  return { ok: false, reason: why || "not self-eligible" };
}

// A receipt covers one merged lane per merge, so it cannot cover a range with a commit of more than two parents.
// review-receipt.sh verify runs the same walk and names the commit.
function octopusProblem(cwd, sha, base) {
  const octopus = git(cwd, ["rev-list", "--min-parents=3", "-n", "1", sha, "^" + base]);
  if (octopus === null) return "the receipt range " + base + ".." + sha + " cannot be walked, so no merge of more than two parents in it can be ruled out";
  if (octopus) return "OCTOPUS: commit " + octopus + " has more than two parents, and a receipt covers one merged lane per merge";
  return null;
}

function receiptProblem(cwd, receipt, file, sha, base, kind) {
  if (receipt.verdict !== "APPROVE") return "the " + kind + " receipt at " + file + " is " + (receipt.verdict || "not APPROVE");
  if (!/^[0-9a-f]{40}$/.test(receipt.headSha || "")) return "the " + kind + " receipt at " + file + " has no full headSha";
  if (receipt.headSha !== sha) return "the " + kind + " receipt at " + file + " names head " + receipt.headSha + ", not " + sha;
  if (typeof receipt.reviewer !== "string" || !receipt.reviewer.trim()) return "the " + kind + " receipt at " + file + " names no reviewer";
  if (kind === "independent" && !validIdentity(receipt.reviewer)) {
    return "the independent receipt at " + file + " names reviewer " + receipt.reviewer + ", not agent:<runtime>:<id> or human:<name>";
  }
  if (receipt.scope !== undefined) {
    return "the " + kind + " receipt at " + file + " has scope " + receipt.scope + ", and the train needs a full-range receipt (record without --merge-only)";
  }
  if (!fullShaAncestor(cwd, receipt.baseSha, sha) || !fullShaAncestor(cwd, receipt.baseSha, base)) {
    return "the " + kind + " receipt base " + (receipt.baseSha || "(none)") + " does not reach from " + base + " to " + sha;
  }
  const octopus = octopusProblem(cwd, sha, base);
  if (octopus) return octopus;
  if (kind === "self") {
    const eligible = selfEligible(cwd, receipt.baseSha, sha);
    if (!eligible.ok) return "BLOCKED: independent review: " + eligible.reason;
  }
  return null;
}

// The APPROVE receipt at sha. An independent receipt is read first, so an independent REQUEST_CHANGES is not bypassed
// by a self APPROVE; the receipt's base must reach from the train base to sha.
function approval(cwd, sha, base) {
  const untrusted = ancestryTrusted(cwd);
  if (untrusted) return { ok: false, reason: untrusted };
  const independentFile = path.join(receiptsDir(cwd), sha + ".json");
  const independent = readReceipt(independentFile);
  if (independent && typeof independent === "object") {
    const kind = independent.kind === "self" ? "self" : "independent";
    const problem = receiptProblem(cwd, independent, independentFile, sha, base, kind);
    if (problem) return { ok: false, reason: problem };
    return { ok: true, path: independentFile, kind, data: independent };
  }
  const selfFile = path.join(receiptsDir(cwd), sha + ".self.json");
  const selfReceipt = readReceipt(selfFile);
  if (selfReceipt && typeof selfReceipt === "object") {
    const problem = receiptProblem(cwd, selfReceipt, selfFile, sha, base, "self");
    if (problem) return { ok: false, reason: problem };
    return { ok: true, path: selfFile, kind: "self", data: selfReceipt };
  }
  return { ok: false, reason: "no receipt at " + sha + " (" + independentFile + " or " + selfFile + ")" };
}

module.exports = { approval, ancestryTrusted, fullShaAncestor };
