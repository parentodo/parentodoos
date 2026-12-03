#!/usr/bin/env node
// The flaky quarantine: a registry of tests skipped instead of failing, one entry per line. It is read-only at run
// time; only an owner edit changes it, and landing such an edit is a harness change. An entry expired before today
// runs the test normally. A malformed entry refuses the run; nothing here retries a failure.
//   <repo-relative scripts/**/*.test.js or parentodo-ios/scripts/**/*.test.js><TAB><owner><TAB><YYYY-MM-DD><TAB><reason>
// Owner: human:<name> or agent:<runtime>:<id> (the same forms as a review receipt).
//   node scripts/verify/lib/flaky-quarantine.js active <root> [<today>]   id<TAB>expiry<TAB>owner<TAB>reason, active only
//   node scripts/verify/lib/flaky-quarantine.js entries <root>            id<TAB>owner<TAB>expiry<TAB>reason, all, sorted
//   node scripts/verify/lib/flaky-quarantine.js expired <root> [<today>]  id<TAB>expiry, expired only
//   node scripts/verify/lib/flaky-quarantine.js key <root> [<today>]      id<TAB>expiry for the active set, sorted
// <today> defaults to the UTC date, or PARENTODO_QUARANTINE_TODAY (a documented test override). The registry is
// <root>/scripts/verify/flaky-quarantine.txt; absent means empty.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const REGISTRY = "scripts/verify/flaky-quarantine.txt";
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const TEST = /^(?:scripts|parentodo-ios\/scripts)\/.*\.test\.js$/;
const OWNER = /^(?:agent:[a-z0-9][a-z0-9._-]*:[A-Za-z0-9][A-Za-z0-9._-]{5,}|human:[A-Za-z0-9][A-Za-z0-9._-]*)$/;
const FIX = "write one entry per line as <tracked scripts/**/*.test.js path><TAB><owner><TAB><YYYY-MM-DD><TAB><reason>, or delete the line";

const malformed = (line, why) => new Error("FLAKY-QUARANTINE: " + why + " at " + REGISTRY + ":" + line + ". Fix: " + FIX + ".");

function isDate(value) {
  if (!DATE.test(value)) return false;
  const [year, month, day] = value.split("-").map(Number);
  const at = new Date(Date.UTC(year, month - 1, day));
  return at.getUTCFullYear() === year && at.getUTCMonth() === month - 1 && at.getUTCDate() === day;
}

// text -> [{ id, owner, expiry, reason }]. exists(id) says the id is a tracked test file in the tree under check.
function parse(text, { exists } = {}) {
  const entries = [];
  const seen = new Set();
  text.split("\n").forEach((line, index) => {
    const at = index + 1;
    if (line === "" || line.startsWith("#")) return;
    const fields = line.split("\t");
    if (fields.length !== 4 || fields.some((field) => field === "")) throw malformed(at, "does not hold four non-empty tab-separated fields");
    const [id, owner, expiry, reason] = fields;
    if (!TEST.test(id)) throw malformed(at, JSON.stringify(id) + " is not a scripts/**/*.test.js or parentodo-ios/scripts/**/*.test.js path");
    if (id.split("/").includes("..") || path.posix.normalize(id) !== id) throw malformed(at, JSON.stringify(id) + " is not a normalized path inside the tree");
    // A comma separates the ids of the tag's skipped= line, so an id holding one could never be recorded there.
    if (id.includes(",")) throw malformed(at, JSON.stringify(id) + " holds a comma, which the gate record's skipped list cannot hold");
    if (!OWNER.test(owner)) throw malformed(at, JSON.stringify(owner) + " is not an owner (human:<name> or agent:<runtime>:<id>)");
    if (!isDate(expiry)) throw malformed(at, JSON.stringify(expiry) + " is not a YYYY-MM-DD date");
    if (seen.has(id)) throw malformed(at, id + " is listed twice");
    if (exists && !exists(id)) throw malformed(at, id + " is not a tracked test file in the tree under check");
    seen.add(id);
    entries.push({ id, owner, expiry, reason });
  });
  return entries;
}

// PARENTODO_QUARANTINE_TODAY is the documented test override for crossing an expiry without waiting; production leaves
// it unset and takes the UTC date.
const todayUtc = (now = new Date()) => process.env.PARENTODO_QUARANTINE_TODAY || now.toISOString().slice(0, 10);
const active = (entries, today = todayUtc()) => entries.filter((entry) => entry.expiry >= today);
const activeIds = (entries, today = todayUtc()) => [...new Set(active(entries, today).map((entry) => entry.id))].sort();
const expired = (entries, today = todayUtc()) => entries.filter((entry) => entry.expiry < today);

function registryText(root) {
  const file = path.join(root, REGISTRY);
  return fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "";
}

// A tracked test file in the tree under check: the snapshot holds tracked files only; a plain checkout also needs it
// to exist. A folder that is not a git repo (a fixture) falls back to the file alone.
function existsIn(root) {
  // A hook exports the index and git dir of the repo it runs for; this lister asks the tree under check instead.
  const env = { ...process.env };
  for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete env[name];
  const top = spawnSync("git", ["rev-parse", "--show-toplevel"], { cwd: root, env, encoding: "utf8" });
  if (top.status === 0) return (id) => fs.existsSync(path.join(root, id)) && spawnSync("git", ["ls-files", "--error-unmatch", "--", id], { cwd: root, env, encoding: "utf8" }).status === 0;
  return (id) => fs.existsSync(path.join(root, id));
}

const entriesOf = (root) => parse(registryText(root), { exists: existsIn(root) });

function main(argv) {
  const [mode, root = ".", today = todayUtc()] = argv;
  if (!["active", "entries", "expired", "key"].includes(mode)) {
    console.error("usage: flaky-quarantine.js active|entries|expired|key <root> [<today>]");
    return 2;
  }
  let entries;
  try {
    entries = entriesOf(root);
  } catch (error) {
    console.error(error.message);
    return 1;
  }
  if (mode === "entries") {
    for (const entry of [...entries].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))) console.log([entry.id, entry.owner, entry.expiry, entry.reason].join("\t"));
  } else if (mode === "expired") {
    for (const entry of expired(entries, today)) console.log(entry.id + "\t" + entry.expiry);
  } else if (mode === "key") {
    for (const entry of active(entries, today).sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))) console.log(entry.id + "\t" + entry.expiry);
  } else {
    for (const entry of active(entries, today)) console.log([entry.id, entry.expiry, entry.owner, entry.reason].join("\t"));
  }
  return 0;
}

module.exports = { REGISTRY, existsIn, parse, active, activeIds, expired, todayUtc };

if (require.main === module) process.exit(main(process.argv.slice(2)));
