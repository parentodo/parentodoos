#!/usr/bin/env node
// The pass store of the checks. A check whose result depends only on the git tree (the line "# run-checks: tree" in its
// first 10 lines) and that passed on a tree is not run again on that tree: run-checks.sh (every hook) looks a pass up here
// before it runs a check, and it and gate-runner.js (merge gate rows, which it never looks up) record one after it
// passes. A failure records nothing.
//
// One ref per tree and mode, refs/parentodo-checks/all/<tree> or refs/parentodo-checks/staged/<tree>/<HEAD tree>,
// points to a commit this file makes with git commit-tree: its tree is the checked tree, it has no parent, its author
// and committer are "parentodo-checks <parentodo-checks@localhost>", and its message is
//   parentodo-checks v1
//   mode: all|staged
//   tree: <tree>
//   base: <HEAD tree for staged, - for all>
//   <blank line>
//   pass <sha256 of node and the check's toolchain output> <ISO time> <check id>      one line per pass
// A ref is read only when all of that holds. A hand-written file under .git, or a ref set to any other object, is not
// a pass. The "record" command below writes a real one without running the check; it exists for run-checks.sh, which
// calls it only after the checks passed. An agent's shell command that runs it, writes refs/parentodo-checks with git
// update-ref, or writes the gate-row or checked-tree files is refused as CHECK-PASS-FORGED by the Bash guard
// (scripts/verify/agent-command-rules.js checkPassStore). A person can still forge a pass on purpose; this is not
// cryptographic security, and PARENTODO_GATE_NO_CACHE=1 runs every check again.
// Each record also prunes: a ref whose last pass is older than PRUNE_DAYS, and every ref past the newest PRUNE_KEEP,
// is deleted with its old object id as the expected value, all in one transaction. A ref that a run moves meanwhile
// makes the transaction fail, and nothing is deleted until the next record. A deleted ref only costs a rerun: a lookup
// then finds no pass, and a record that finds its ref gone writes a new one (update-ref with "must not exist").
//   node scripts/verify/check-stamps.js lookup <root> <all|staged> <tree> <base|-> <check id>...
//       prints "hit <id>" for a recorded pass and "tree <id>" for a tree check without one; outside checks print nothing
//   node scripts/verify/check-stamps.js record <root> <all|staged> <tree> <base|-> <check id>...
//       records a pass for each tree check named
// <root> is the tree under check, whose checks say their scope in their first 10 lines (scripts/verify/checks.d/README). git runs in the
// working directory. Refs live in the common git dir, so every worktree of a clone shares them.
"use strict";
const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const CHECKS = "scripts/verify/checks.d";
const PRUNE_DAYS = 14;
const PRUNE_KEEP = 1000;
const FORMAT = "parentodo-checks v1";
const WHO = "parentodo-checks <parentodo-checks@localhost>";
const IDENTITY = { GIT_AUTHOR_NAME: "parentodo-checks", GIT_AUTHOR_EMAIL: "parentodo-checks@localhost", GIT_COMMITTER_NAME: "parentodo-checks", GIT_COMMITTER_EMAIL: "parentodo-checks@localhost" };
const OID = /^[0-9a-f]{40}(?:[0-9a-f]{24})?$/;
const PASS = /^pass ([0-9a-f]{64}) (\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z) (\S.*)$/;

function git(cwd, args, env) {
  const r = spawnSync("git", args, { cwd, encoding: "utf8", maxBuffer: 16 * 1024 * 1024, env: env ? { ...process.env, ...env } : process.env });
  return r.status === 0 ? r.stdout.trim() : null;
}

// slot: what was checked. mode "all" (a commit, or a clean checkout) or "staged" (the index, judged against HEAD).
function slotOf(mode, tree, base) {
  if (!OID.test(tree) || (mode === "staged" ? !OID.test(base) : mode !== "all")) return null;
  return { mode, tree, base: mode === "staged" ? base : "-" };
}
const refOf = (slot) => "refs/parentodo-checks/" + slot.mode + "/" + slot.tree + (slot.mode === "staged" ? "/" + slot.base : "");

// Checks of the tree under check that declare "# run-checks: tree", with the commands each names on a
// "# run-checks: toolchain <command>" line. A check that also declares "outside", or declares neither, or a folder that
// cannot be read, leaves the check out: it runs every time.
function treeChecks(root) {
  const dir = path.join(root, CHECKS);
  let names;
  try {
    names = fs.readdirSync(dir).filter((name) => /^[0-9][0-9]-[a-z0-9-]+\.sh$/.test(name));
  } catch {
    return new Map();
  }
  const out = new Map();
  for (const name of names) {
    let head;
    try {
      head = fs.readFileSync(path.join(dir, name), "utf8").split("\n").slice(0, 10);
    } catch {
      continue;
    }
    if (!head.includes("# run-checks: tree") || head.includes("# run-checks: outside")) continue;
    out.set(name.slice(0, -3), head.filter((line) => line.startsWith("# run-checks: toolchain ")).map((line) => line.slice(24)));
  }
  return out;
}

// What a pass depends on beyond the tree: the node that runs the checks and the output of each declared command.
// seen: outputs already probed in this run, so two checks that name one command run it once.
function toolchainHash(cwd, commands, env = process.env, seen = new Map()) {
  const probe = (command) => {
    if (!seen.has(command)) {
      const r = spawnSync("bash", ["-c", command], { cwd, env, encoding: "utf8" });
      seen.set(command, r.status === 0 ? r.stdout.trim() : "unavailable (" + (r.error ? r.error.code : "exit " + r.status) + ")");
    }
    return seen.get(command);
  };
  const parts = [probe("node --version"), ...commands.map((c) => c + "\n" + probe(c))];
  return crypto.createHash("sha256").update(JSON.stringify(parts)).digest("hex");
}

// The passes recorded for slot, as "<hash> <id>" -> time, or an empty map when the ref is missing or is not a
// commit this file made for exactly this slot.
function read(cwd, slot) {
  // show-ref --verify takes the full ref name only; rev-parse would also find a branch of that name (refs/heads/refs/...).
  const oid = git(cwd, ["show-ref", "--verify", "--hash", refOf(slot)]);
  if (!oid || git(cwd, ["cat-file", "-t", oid]) !== "commit") return { oid, passes: new Map() };
  const body = git(cwd, ["cat-file", "commit", oid]);
  const blank = body === null ? -1 : body.indexOf("\n\n");
  if (blank === -1) return { oid, passes: new Map() };
  const headers = body.slice(0, blank).split("\n");
  const lines = body.slice(blank + 2).split("\n");
  const madeHere = headers.length === 3 && headers[0] === "tree " + slot.tree &&
    headers[1].startsWith("author " + WHO + " ") && headers[2].startsWith("committer " + WHO + " ");
  const head = [FORMAT, "mode: " + slot.mode, "tree: " + slot.tree, "base: " + slot.base, ""];
  if (!madeHere || head.some((line, i) => lines[i] !== line)) return { oid, passes: new Map() };
  const passes = new Map();
  for (const line of lines.slice(head.length)) {
    const m = PASS.exec(line);
    if (!m) return { oid, passes: new Map() };
    passes.set(m[1] + " " + m[3], m[2]);
  }
  return { oid, passes };
}

// The time of the recorded pass of id under toolchain hash, or null.
function lookup(cwd, slot, id, hash) {
  return read(cwd, slot).passes.get(hash + " " + id) || null;
}

// Adds a pass for each { id, hash } and moves the ref only if nobody moved it meanwhile; a run that loses that race
// reads the winner's passes and tries again. Returns false when the passes could not be written.
function record(cwd, slot, entries) {
  if (!entries.length) return true;
  for (let attempt = 0; attempt < 5; attempt++) {
    const { oid, passes } = read(cwd, slot);
    const now = new Date().toISOString();
    for (const { id, hash } of entries) {
      if (/[\n\r]/.test(id)) throw new Error("check id with a line break: " + JSON.stringify(id));
      passes.set(hash + " " + id, now);
    }
    const lines = [...passes].map(([key, time]) => { const at = key.indexOf(" "); return "pass " + key.slice(0, at) + " " + time + " " + key.slice(at + 1); });
    const message = [FORMAT, "mode: " + slot.mode, "tree: " + slot.tree, "base: " + slot.base, "", ...lines.sort(), ""].join("\n");
    const commit = git(cwd, ["commit-tree", "--no-gpg-sign", slot.tree, "-m", message], IDENTITY);
    if (!commit) return false;
    if (git(cwd, ["update-ref", "-m", "parentodo-checks: record", refOf(slot), commit, oid || ""]) !== null) {
      prune(cwd);
      return true;
    }
  }
  return false;
}

// The refs a prune at time now (ms) deletes, as { ref, oid }: older than PRUNE_DAYS by committer time (a ref that is not
// a commit counts as oldest), or past the newest keep.
function staleRefs(cwd, now = Date.now(), { days = PRUNE_DAYS, keep = PRUNE_KEEP } = {}) {
  const listed = git(cwd, ["for-each-ref", "--format=%(refname) %(objectname) %(committerdate:unix)", "refs/parentodo-checks/"]);
  if (!listed) return [];
  const refs = listed.split("\n").map((line) => {
    const [ref, oid, at] = line.split(" ");
    return { ref, oid, at: Number(at) || 0 };
  });
  refs.sort((a, b) => b.at - a.at);
  const cutoff = now / 1000 - days * 86400;
  return refs.filter((r, i) => i >= keep || r.at < cutoff).map(({ ref, oid }) => ({ ref, oid }));
}

// Deletes refs only if each still names the object staleRefs saw. Returns false when nothing was deleted because one moved.
function dropRefs(cwd, refs) {
  if (!refs.length) return true;
  const r = spawnSync("git", ["update-ref", "--stdin"], { cwd, encoding: "utf8", input: refs.map(({ ref, oid }) => "delete " + ref + " " + oid + "\n").join("") });
  return r.status === 0;
}

const prune = (cwd, now) => dropRefs(cwd, staleRefs(cwd, now));

function main(argv) {
  const [command, root, mode, tree, base, ...ids] = argv;
  const slot = slotOf(mode, tree, base);
  if (!["lookup", "record"].includes(command) || !root || !slot) {
    console.error("usage: check-stamps.js lookup|record <root> <all|staged> <tree> <base|-> <check id>...");
    return 2;
  }
  const scopes = treeChecks(root);
  const cwd = process.cwd();
  const seen = new Map();
  const named = ids.filter((id) => scopes.has(id)).map((id) => ({ id, hash: toolchainHash(root, scopes.get(id), process.env, seen) }));
  if (command === "record") return record(cwd, slot, named) ? 0 : 1;
  const { passes } = read(cwd, slot);
  for (const { id, hash } of named) console.log((passes.has(hash + " " + id) ? "hit " : "tree ") + id);
  return 0;
}

module.exports = { slotOf, refOf, treeChecks, toolchainHash, lookup, record, staleRefs, dropRefs, PRUNE_DAYS, PRUNE_KEEP };

if (require.main === module) process.exit(main(process.argv.slice(2)));
