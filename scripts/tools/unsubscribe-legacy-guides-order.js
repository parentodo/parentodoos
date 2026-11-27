"use strict";

// Owner orders for scripts/tools/unsubscribe-legacy-guides.js. An order is scripts/tools/owner-orders/<id>.txt as the
// remote dev/build has it now: it got there through the hooks and an independent review receipt. The worktree, the
// index and local commits are never read, so skip-worktree, a planted file or a local commit cannot stand in for it.
// Only the checkout's origin URL is read from it. ls-remote, fetch and cat-file run by URL in a fresh scratch bare repo,
// so the checkout's objects, refs, replace objects and repo config play no part; both ls-remote calls run outside any
// repository, and a fetch redirected by a write to the scratch config must still hash to the commit ls-remote named; git runs by absolute path with
// --no-replace-objects and an allow-listed environment, and only the exact ref refs/heads/<branch> counts. What this cannot
// stop: an agent that repoints origin, rewrites user-level config (~/.gitconfig, ~/.ssh/config), edits this script or
// opens firebase-admin itself. The order guards
// against mistakes, not intent; the real control is that no prod credentials exist outside the owner's terminal.

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { execFileSync } = require("node:child_process");

const GIT = "/usr/bin/git";
const ORDER_DIR = "scripts/tools/owner-orders";
const ORDER_ID = /^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$/;
const ORDER_KEYS = ["id", "project", "database", "mode", "expires"];
const MAX_ORDER_LIFETIME_MS = 7 * 24 * 60 * 60 * 1000;

const ORDER_SOURCE = Object.freeze({
  repoDir: path.resolve(__dirname, "../.."),
  remote: "origin",
  branch: "dev/build",
  urlPattern: /^(https:\/\/github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)parentodo\/parentodoos(\.git)?$/,
});

// An allow-list, so no variable (GIT_*, XDG_CONFIG_HOME, DEVELOPER_DIR for the /usr/bin/git xcrun shim, one added
// later) can point git at other config or another git. HOME comes from the account, not the environment, and the
// system config (inside Xcode here, and writable by this account) is not read. GH_TOKEN and
// GITHUB_TOKEN stay for the gh credential helper of the private origin: a token authenticates, it cannot move the URL.
const ENV_ALLOWED = new Set(["TMPDIR", "SSH_AUTH_SOCK", "LANG", "USER", "GH_TOKEN", "GITHUB_TOKEN"]);
function cleanEnv(env) {
  const kept = Object.fromEntries(Object.entries(env).filter(([key]) => ENV_ALLOWED.has(key) || key.startsWith("LC_")));
  return { ...kept, HOME: os.userInfo().homedir, PATH: "/usr/bin:/bin:/usr/sbin:/sbin", GIT_CONFIG_NOSYSTEM: "1" };
}

function git(repoDir, args) {
  return execFileSync(GIT, ["--no-replace-objects", "-C", repoDir, ...args], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
    env: cleanEnv(process.env),
  });
}

function scratchGit(scratch, args, options = {}) {
  return execFileSync(GIT, ["--no-replace-objects", `--git-dir=${scratch}`, ...args], {
    encoding: "utf8",
    stdio: [options.input === undefined ? "ignore" : "pipe", "pipe", "ignore"],
    env: cleanEnv(process.env),
    ...options,
  });
}

// Runs with no repository at all (cwd /, GIT_CEILING_DIRECTORIES=/), so no repo config, not even the scratch repo's,
// which another process could write between two calls, can rewrite the URL or pick the commit.
function remoteGit(args) {
  return execFileSync(GIT, ["--no-replace-objects", ...args], {
    cwd: "/",
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
    env: { ...cleanEnv(process.env), GIT_CEILING_DIRECTORIES: "/" },
  });
}

// cat-file does not check what it reads, and a path lookup (rev-parse <commit>:<path>) follows tree entries it never
// hashes. So each object is read once, its bytes are hashed here, and the next id comes from those same bytes: the
// commit's tree line, then each tree's entry, down to the blob.
function verifiedObject(scratch, type, id) {
  const raw = scratchGit(scratch, ["cat-file", type, id], { encoding: "buffer", maxBuffer: 64 * 1024 * 1024 });
  const hashed = createHash("sha1").update(Buffer.concat([Buffer.from(`${type} ${raw.length}\0`), raw])).digest("hex");
  return hashed === id ? raw : null;
}

function treeEntry(raw, name) {
  for (let at = 0; at < raw.length;) {
    const space = raw.indexOf(0x20, at);
    const nul = raw.indexOf(0x00, space);
    if (space < 0 || nul < 0 || nul + 21 > raw.length) return null;
    const mode = raw.subarray(at, space).toString("ascii");
    const entry = raw.subarray(space + 1, nul).toString("utf8");
    const id = raw.subarray(nul + 1, nul + 21).toString("hex");
    if (entry === name) return { mode, id };
    at = nul + 21;
  }
  return null;
}

// Returns { text } for the order blob under commit, { missing } when the path is not there, or { tampered }.
function walkToOrder(scratch, commit, parts) {
  const commitRaw = verifiedObject(scratch, "commit", commit);
  if (!commitRaw) return { tampered: true };
  const treeLine = /^tree ([0-9a-f]{40})\n/.exec(commitRaw.toString("utf8"));
  if (!treeLine) return { tampered: true };
  let id = treeLine[1];
  for (let depth = 0; depth < parts.length; depth += 1) {
    const treeRaw = verifiedObject(scratch, "tree", id);
    if (!treeRaw) return { tampered: true };
    const entry = treeEntry(treeRaw, parts[depth]);
    const last = depth === parts.length - 1;
    if (!entry || (last ? !/^100(644|755)$/.test(entry.mode) : entry.mode !== "40000")) return { missing: true };
    id = entry.id;
  }
  const blob = verifiedObject(scratch, "blob", id);
  return blob ? { text: blob.toString("utf8") } : { tampered: true };
}

const reads = new Map();

// Returns { text, commit } for the order at the remote branch's current commit, or { refusal }.
function readOrderFromOrigin(id, source = ORDER_SOURCE) {
  const fix = `Fix: the owner merges ${ORDER_DIR}/<id>.txt to ${source.remote}/${source.branch} (independent receipt), then pass --owner-order <id>.`;
  if (typeof id !== "string" || !ORDER_ID.test(id)) return { refusal: `--owner-order ${id} is not an order id (letters, digits, . _ -). ${fix}` };
  let url;
  try {
    url = git(source.repoDir, ["remote", "get-url", source.remote]).trim();
  } catch {
    return { refusal: `this checkout has no remote ${source.remote}. ${fix}` };
  }
  if (!source.urlPattern.test(url)) return { refusal: `remote ${source.remote} is ${url}, not the parentodo/parentodoos repository. ${fix}` };
  const key = `${url}\n${source.branch}\n${id}`;
  if (reads.has(key)) return reads.get(key);
  let scratch;
  try {
    scratch = fs.mkdtempSync(path.join(os.tmpdir(), "owner-order-"));
  } catch (error) {
    return { refusal: `could not make a scratch repository in ${os.tmpdir()} (${error.code}). Fix: set TMPDIR to a writable folder.` };
  }
  try {
    scratchGit(scratch, ["init", "--quiet", "--bare", "--template=", scratch]);
    const result = readAt(scratch, url, id, source, fix);
    if (!result.refusal) reads.set(key, result);
    return result;
  } finally {
    try {
      fs.rmSync(scratch, { recursive: true, force: true });
    } catch (error) {
      // a process writing into the scratch repo during the read; the read itself already ended
      process.stderr.write(`owner order: could not remove ${scratch} (${error.code}); remove it by hand\n`);
    }
  }
}

function readAt(scratch, url, id, source, fix) {
  let resolved;
  try {
    resolved = remoteGit(["ls-remote", "--get-url", url]).trim();
  } catch {
    resolved = null;
  }
  // Catches url.*.insteadOf only; core.sshCommand or http.* in the account's ~/.gitconfig stay a disclosed limit.
  if (resolved !== url) return { refusal: `git config rewrites the origin URL ${url} to ${resolved}. ${fix}` };
  const ref = `refs/heads/${source.branch}`;
  let listing;
  try {
    listing = remoteGit(["ls-remote", url, ref]);
  } catch {
    return { refusal: `could not read ${source.remote}/${source.branch} (network or credentials). ${fix}` };
  }
  // ls-remote matches the pattern against the end of each ref name, so refs/heads/x/refs/heads/dev/build matches too.
  const exact = listing.split("\n").map((line) => line.split("\t")).filter(([, name]) => name === ref);
  const commit = exact.length === 1 ? exact[0][0] : null;
  if (!/^[0-9a-f]{40}$/.test(commit || "")) return { refusal: `${source.remote} has no branch ${source.branch}. ${fix}` };
  try {
    scratchGit(scratch, ["fetch", "--quiet", "--no-tags", "--depth=1", url, commit]);
  } catch {
    return { refusal: `could not fetch ${source.remote}/${source.branch} at ${commit.slice(0, 12)} (network or credentials). ${fix}` };
  }
  if (fs.existsSync(path.join(scratch, "objects", "info", "alternates"))) {
    return { refusal: `the scratch repository gained objects/info/alternates while reading order ${id}. ${fix}` };
  }
  let walked;
  try {
    walked = walkToOrder(scratch, commit, `${ORDER_DIR}/${id}.txt`.split("/"));
  } catch {
    return { refusal: `an object on the path of order ${id} could not be read (missing or over 64 MiB). ${fix}` };
  }
  if (walked.tampered) return { refusal: `an object on the path of order ${id} does not match its hash, so the read was tampered with. ${fix}` };
  if (walked.missing) return { refusal: `order ${id} is not at ${source.remote}/${source.branch} (${commit.slice(0, 12)}). ${fix}` };
  const { text } = walked;
  return { text, commit };
}

// Exactly one line per key, keys counted case-insensitively, so no second line can contradict the order.
function checkOrder(text, id, options, now) {
  const lines = text.split(/\r?\n/).map((line) => line.trim());
  const expected = { id, project: options.project, database: options.database, mode: options.mode };
  const values = {};
  for (const key of ORDER_KEYS) {
    const named = lines.filter((line) => line.toLowerCase().includes(`${key}=`));
    if (named.length !== 1 || !named[0].startsWith(`${key}=`)) {
      return { refusal: `order ${id} must have exactly one ${key}= line. Fix: the owner writes a new order.` };
    }
    values[key] = named[0].slice(key.length + 1);
    if (key in expected && values[key] !== expected[key]) {
      return { refusal: `order ${id} says ${key}=${values[key]}, this run is ${key}=${expected[key]}. Fix: the owner writes an order for this run.` };
    }
  }
  const expires = new Date(values.expires);
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/.test(values.expires) || Number.isNaN(expires.getTime())) {
    return { refusal: `order ${id} has no valid expires= time (ISO 8601 with Z or an offset). Fix: the owner writes a new order.` };
  }
  if (expires.getTime() <= now.getTime()) return { refusal: `order ${id} expired at ${values.expires}. Fix: the owner writes a new order.` };
  if (expires.getTime() - now.getTime() > MAX_ORDER_LIFETIME_MS) {
    return { refusal: `order ${id} expires more than 7 days ahead (${values.expires}); an order is short-lived. Fix: the owner writes a new order.` };
  }
  return { order: { id, text, expires: values.expires } };
}

module.exports = { ORDER_DIR, ORDER_SOURCE, checkOrder, cleanEnv, readOrderFromOrigin };
