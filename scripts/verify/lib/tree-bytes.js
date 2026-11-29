#!/usr/bin/env node
// The one place that decides whether a checkout holds exactly its index. A filter, ident, eol or encoding attribute,
// the stat cache, core.fsmonitor or an index bit can each make git status call rewritten bytes clean, so the last word
// is a hash of the raw bytes on disk, taken in Node, against each index blob.
//   node scripts/verify/lib/tree-bytes.js [--bytes-only] [<dir>]
// Prints one line per offender. Exit 0: clean (and nothing printed), 1: offenders, 2: git failed ("? ..." line).
// Full mode also lists git status --porcelain, assume-unchanged and skip-worktree entries, every tracked file with
// a filter attribute of any value, a driver that has not rewritten anything yet included, and every index entry that
// is not HEAD's (git status trusts the index's cached tree). --bytes-only compares only the bytes, for a fresh
// checkout such as the run-checks.sh snapshot. Both refuse (exit 2) when core.worktree is set or git reads another
// folder than the checkout's own as the work tree. The exec bit counts only when core.fileMode is true.
"use strict";
const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

// unset: git config's exit 1 for a key that is not set gives null.
function git(cwd, env, args, { input, unset = false } = {}) {
  const r = spawnSync("git", args, { cwd, env, input, maxBuffer: 1024 * 1024 * 1024 });
  if (unset && !r.error && r.status === 1) return null;
  if (r.error || r.status !== 0) {
    const why = r.error ? r.error.message : String(r.stderr).trim().split("\n")[0];
    throw new Error("git " + args.join(" ") + " failed" + (why ? ": " + why : ""));
  }
  return r.stdout;
}

function records(buf) {
  const out = [];
  for (let at = 0; at < buf.length; ) {
    const end = buf.indexOf(0, at);
    if (end < 0) throw new Error("git printed a record with no NUL end");
    out.push(buf.subarray(at, end));
    at = end + 1;
  }
  return out;
}

const show = (name) => {
  const s = name.toString("utf8");
  return /[\x00-\x1f\x7f"\\]/.test(s) || !Buffer.from(s).equals(name) ? JSON.stringify(s) : s;
};

function entry(rec) {
  const tab = rec.indexOf(9);
  const [mode, oid, stage] = rec.subarray(0, tab).toString().split(" ");
  return { mode, oid, stage, name: rec.subarray(tab + 1) };
}

function onDisk(top, { mode, name }, execBit) {
  const at = Buffer.concat([Buffer.from(top + "/"), name]);
  let st;
  try {
    st = fs.lstatSync(at);
  } catch (e) {
    return { why: "is not on disk (" + e.code + ")" };
  }
  if (mode === "120000") return st.isSymbolicLink() ? { bytes: fs.readlinkSync(at, { encoding: "buffer" }) } : { why: "is not a symlink" };
  if (mode !== "100644" && mode !== "100755") return { why: "has index mode " + mode + ", which no checkout writes" };
  if (!st.isFile()) return { why: "is not a regular file" };
  if (execBit && ((st.mode & 0o100) !== 0) !== (mode === "100755")) return { why: "has an exec bit that is not its index mode " + mode };
  return { bytes: fs.readFileSync(at) };
}

function inspect(dir, env, { untracked = "normal", bytesOnly = false } = {}) {
  const top = git(dir, env, ["rev-parse", "--show-toplevel"]).toString().replace(/\n$/, "");
  if (git(dir, env, ["config", "--get", "core.worktree"], { unset: true }) !== null) throw new Error("core.worktree is set, so git may read another folder as the work tree");
  if (ownTop(dir) !== fs.realpathSync(top)) throw new Error("git reads another folder than " + dir + " as its work tree (GIT_WORK_TREE or --work-tree)");
  const execBit = git(dir, env, ["config", "--type=bool", "--get", "core.fileMode"], { unset: true })?.toString().trim() !== "false";
  const algo = git(top, env, ["rev-parse", "--show-object-format"]).toString().trim();
  const entries = records(git(top, env, ["ls-files", "-s", "-z"])).map(entry);
  const lines = [];
  if (!bytesOnly) {
    lines.push(...git(top, env, ["-c", "core.fsmonitor=false", "status", "--porcelain", "--untracked-files=" + untracked, "--ignore-submodules=none"]).toString().split("\n").filter(Boolean));
    for (const rec of records(git(top, env, ["ls-files", "-v", "-z"]))) {
      if (/^[a-zS] /.test(rec.subarray(0, 2).toString("latin1"))) lines.push(rec.subarray(0, 2).toString() + show(rec.subarray(2)));
    }
    const attrs = records(git(top, env, ["check-attr", "--stdin", "-z", "--all"], { input: Buffer.concat(entries.flatMap((e) => [e.name, Buffer.alloc(1)])) }));
    for (let i = 0; i + 2 < attrs.length; i += 3) {
      if (attrs[i + 1].toString() === "filter") lines.push(show(attrs[i]) + ": filter: " + attrs[i + 2].toString());
    }
  }
  for (const e of entries) {
    if (e.stage !== "0") {
      lines.push(show(e.name) + ": unmerged (stage " + e.stage + ")");
      continue;
    }
    if (e.mode === "160000") continue;
    const disk = onDisk(top, e, execBit);
    if (disk.why) {
      lines.push(show(e.name) + " " + disk.why);
      continue;
    }
    const oid = crypto.createHash(algo).update("blob " + disk.bytes.length + "\0").update(disk.bytes).digest("hex");
    if (oid !== e.oid) lines.push(show(e.name) + ": the bytes on disk are not its index blob " + e.oid.slice(0, 12));
  }
  if (!bytesOnly) lines.push(...notHead(top, env, entries));
  return lines;
}

// The checkout that holds dir, found on disk the way git finds it with no core.worktree and no GIT_WORK_TREE.
function ownTop(dir) {
  for (let at = fs.realpathSync(dir); ; at = path.dirname(at)) {
    if (fs.existsSync(path.join(at, ".git"))) return at;
    if (at === path.dirname(at)) return null;
  }
}

function notHead(top, env, entries) {
  const head = new Map();
  for (const rec of records(git(top, env, ["ls-tree", "-r", "-z", "--full-tree", "HEAD"]))) {
    const tab = rec.indexOf(9);
    const [mode, , oid] = rec.subarray(0, tab).toString().split(" ");
    head.set(rec.subarray(tab + 1).toString("latin1"), mode + " " + oid);
  }
  const lines = [];
  for (const e of entries.filter((e) => e.stage === "0")) {
    const key = e.name.toString("latin1");
    if (head.get(key) !== e.mode + " " + e.oid) lines.push(show(e.name) + ": the index entry is not HEAD's");
    head.delete(key);
  }
  for (const key of head.keys()) lines.push(show(Buffer.from(key, "latin1")) + ": HEAD has it and the index does not");
  return lines;
}

// The offender lines, or null when git or the file system fails.
function treeChanges(dir, env = process.env, opts = {}) {
  try {
    return inspect(dir, env, opts);
  } catch {
    return null;
  }
}

if (require.main === module) {
  const args = process.argv.slice(2);
  const bytesOnly = args[0] === "--bytes-only";
  const rest = bytesOnly ? args.slice(1) : args;
  if (rest.length > 1 || (rest[0] || "").startsWith("-")) {
    process.stdout.write("? usage: tree-bytes.js [--bytes-only] [<dir>]\n");
    process.exit(2);
  }
  try {
    const lines = inspect(rest[0] || process.cwd(), process.env, { bytesOnly });
    if (lines.length) process.stdout.write(lines.join("\n") + "\n");
    process.exitCode = lines.length ? 1 : 0;
  } catch (e) {
    process.stdout.write("? " + e.message + "\n");
    process.exitCode = 2;
  }
}

module.exports = { treeChanges };
