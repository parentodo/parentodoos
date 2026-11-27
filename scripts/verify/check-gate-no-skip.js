#!/usr/bin/env node
// GATE-NO-SKIP (check 76): the merge gate runs everything, so no script it runs may read a stamp, a recorded pass or
// a cache without a MERGE_GATE branch. The closure is every script a diff-risk.js GATES row names (a new row joins by
// itself), local-build.sh with scripts/build/lib, preflight, run-checks.sh with checks.d, verify-arch.sh and the release
// gate, plus every file they source. A hit is a line with a stamp, pass, pass-store ref, cache variable, signature or
// "skipped:" word. It passes when its function reads MERGE_GATE or calls a function of the same file that does (outside
// any function: such a line within 20 lines); otherwise ALLOW must name it with a reason. A static check sees that MERGE_GATE is read, not
// that it gates the read: the behavior tests of each reader prove that part.
//   node scripts/verify/check-gate-no-skip.js [--root <dir>]
"use strict";
const fs = require("node:fs");
const path = require("node:path");

const FIXED = [
  "scripts/build/local-build.sh",
  "scripts/build/lib/*.sh",
  "scripts/verify/preflight-doctor.sh",
  "scripts/verify/preflight/*.sh",
  "scripts/verify/run-checks.sh",
  "scripts/verify/checks.d/*.sh",
  "scripts/verify/verify-arch.sh",
  "scripts/release/release-verify.sh",
];

const HIT = [/(?<!time)stamp/i, /\.pass\b/, /refs\/parentodo-checks/, /refs\/gates/, /skipped:/, /\$\{?\w*cache\w*/i, /CACHE_DIR/, /\w\.signature\b/];
const READS_GATE = /\$\{?MERGE_GATE\b|env\.MERGE_GATE\b/;
const TOP_WINDOW = 20;

// file: a path from the top of the repo (* matches within one folder). scope: a function name, or "(top)" for the lines
// outside any function. line: the exact trimmed line. match: a pattern the line must contain. Each entry must still
// match a hit.
const PREFLIGHT_SKIPS = /record \w+ info true false "skipped: (no firestore config|gcloud missing|unreadable config|no functions package|no generated project|not a git checkout|no guard|no xcrun|no checker|source plist missing|no token source|no merge base|no project\.yml)" none/;
const ALLOW = [
  { file: "scripts/build/lib/input-digest.sh", scope: "input_stamp_path", reason: "prints a stamp path; each caller reads it under its own MERGE_GATE branch" },
  { file: "scripts/build/lib/render-skip.sh", scope: "render_stamp_name", reason: "prints a stamp name; render_skip_prepare reads the stamp under MERGE_GATE" },
  { file: "scripts/build/lib/render-skip.sh", scope: "(top)", line: "RENDER_STAMP_GROUPS=()", reason: "declares the groups to stamp" },
  { file: "scripts/build/lib/render-skip.sh", scope: "(top)", line: "RENDER_STAMP_DIGESTS=()", reason: "declares the keys to stamp" },
  { file: "scripts/build/lib/render-skip.sh", scope: "render_skip_record_pass", reason: "writes the render stamp after a pass; the merge gate still records" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "(top)", line: 'REPLAY_CACHE_DIR=""', reason: "declares the cache folder variable" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_estimate", reason: "the last run's seconds only order the replay rows; every row still runs" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_cache_write", reason: "writes a pass file; the merge gate still records" },
  { file: "scripts/build/lib/replay-cache.sh", scope: "replay_cache_record", reason: "writes the replay pass after a run; the merge gate still records" },
  { file: "scripts/build/lib/coverage-gate.sh", scope: "coverage_gate", line: 'log "Coverage gate skipped: --phase did not select both unit and integration"', reason: "a skip by --phase selection, not by a pass" },
  { file: "scripts/verify/checks.d/50-functions-tests.sh", scope: "(top)", match: /\$cache\b/, reason: "accepted toolchain hole: node_modules installed once per package-lock.json is an installed tool, not a pass" },
  { file: "scripts/verify/preflight/*.sh", match: PREFLIGHT_SKIPS, reason: "a preflight check that does not apply because its tool or input file is missing, not a skip over a pass" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "check_simulator_guard", reason: "the boot stamps of sim-guard.sh mark a booted simulator, not a pass" },
  { file: "scripts/verify/preflight/checks-scripts.sh", scope: "script_tests_stamp_path", reason: "prints the stamp path; check_script_tests reads it under MERGE_GATE" },
  { file: "scripts/verify/run-checks.sh", scope: "has_stamp", reason: "reads the hit list lookup() builds; lookup() turns every hit into a run under MERGE_GATE=true" },
  { file: "scripts/verify/run-checks.sh", scope: "run_check", line: 'if has_stamp "$slot hit ${name%.sh}"; then', reason: "under MERGE_GATE=true lookup() leaves no hit to find" },
  { file: "scripts/verify/run-checks.sh", scope: "run_check", line: 'echo "already passed on tree ${stamp_tree:0:12}: ${name%.sh}"', reason: "the message of that hit" },
  { file: "scripts/verify/run-checks.sh", scope: "run_check", line: 'if has_stamp "$slot tree ${name%.sh}"; then', reason: "a check with no pass yet: it runs and gets recorded" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", match: /^(\[ .* \] \|\| )?stamp_(tree|base)=|^stamps=""$/, reason: "picks the tree and base whose passes lookup() reads; lookup() turns each hit into a run under MERGE_GATE=true" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", match: /^record (staged|all) /, reason: "writes the check passes; the merge gate still records" },
  { file: "scripts/verify/run-checks.sh", scope: "(top)", match: /^echo "run-checks: \$ran checks passed and \$hits had already passed on tree /, reason: "the summary line; under MERGE_GATE=true no check is a hit" },
  { file: "scripts/verify/run-checks.sh", scope: "record", reason: "writes the check pass; the merge gate still records" },
];

const glob = (pattern) => new RegExp("^" + pattern.replace(/\./g, "\\.").replace(/\*/g, "[^/]*") + "$");

function expand(root, pattern) {
  if (!pattern.includes("*")) return [pattern];
  const dir = path.dirname(pattern);
  return fs.readdirSync(path.join(root, dir)).map((f) => dir + "/" + f).filter((f) => glob(pattern).test(f)).sort();
}

const isFile = (root, rel) => {
  try {
    return fs.statSync(path.join(root, rel)).isFile();
  } catch {
    return false;
  }
};

// Every script a row names: a scripts/ path, or buildslot (which execs scripts/build-slot.sh's target).
function rowScripts(row) {
  const out = [];
  for (const token of row.split(/\s+/)) {
    if (/^(\.\/)?scripts\//.test(token)) out.push(token.replace(/^\.\//, ""));
    else if (/(^|\/)buildslot$/.test(token)) out.push("scripts/build-slot.sh");
  }
  return out;
}

// The scripts this file pulls in: a shim's implementation, a relative require of a .js file, and each "source"/"." line
// that ends in a .sh path (one that is all variable, such as a generated ports file, is not followed). That path, and
// each tail of it, is tried from the file's folder, its parent and the top of the repo, the folders a $SCRIPT_DIR or
// $root can name.
function pulled(root, rel, text, problems) {
  const out = [];
  const shim = /Entry-point shim\. Implementation: (scripts\/\S+)/.exec(text);
  if (shim) out.push(shim[1]);
  if (rel.endsWith(".js")) {
    for (const m of text.matchAll(/require\(\s*"(\.\.?\/[^"]+)"\s*\)/g)) {
      const p = path.normalize(path.join(path.dirname(rel), m[1]));
      const found = [p, p + ".js"].find((f) => isFile(root, f));
      if (found) out.push(found);
    }
  }
  text.split("\n").forEach((line, i) => {
    const m = /^\s*(?:source|\.)\s+.*?([\w.-]+(?:\/[\w.-]+)*\.sh)"?\s*$/.exec(line);
    if (!m) return;
    const parts = m[1].split("/");
    const dir = path.dirname(rel);
    const tails = parts.map((_, k) => parts.slice(k).join("/"));
    const found = tails.flatMap((tail) => [dir, path.dirname(dir), "."].map((base) => path.normalize(path.join(base, tail)))).find((p) => isFile(root, p));
    if (found) out.push(found);
    else problems.push("GATE-NO-SKIP: " + rel + " sources a script the check cannot find (" + line.trim() + "), so a stamp read there would go unseen, at " + rel + ":" + (i + 1) + ". Fix: source it by a path under scripts/ from the file's folder, its parent or the top of the repo, or update pulled() in scripts/verify/check-gate-no-skip.js.");
  });
  return out;
}

function closure(root, gates, problems) {
  const queue = FIXED.flatMap((p) => expand(root, p));
  for (const row of Object.values(gates).flat()) {
    const scripts = rowScripts(row);
    if (!scripts.length) problems.push("GATE-NO-SKIP: the merge gate row '" + row + "' names no script under scripts/, so the check cannot scan what it runs, at scripts/verify/diff-risk.js:1. Fix: start the row with a script under scripts/ (or node scripts/...), or teach rowScripts() in scripts/verify/check-gate-no-skip.js the command.");
    for (const s of scripts) {
      if (!isFile(root, s)) problems.push("GATE-NO-SKIP: the merge gate row '" + row + "' runs " + s + ", which does not exist, at scripts/verify/diff-risk.js:1. Fix: name a script that exists.");
      else queue.push(s);
    }
  }
  const seen = new Set();
  while (queue.length) {
    const rel = queue.shift();
    if (seen.has(rel)) continue;
    seen.add(rel);
    queue.push(...pulled(root, rel, fs.readFileSync(path.join(root, rel), "utf8"), problems));
  }
  return [...seen].sort();
}

// Top-level functions: name -> [first line, last line] (0-based), shell "name() {" or JS "function name(" up to the
// first "}" at the start of a line.
function functions(lines) {
  const out = new Map();
  for (let i = 0; i < lines.length; i++) {
    const m = /^(?:function\s+)?([A-Za-z_][\w:-]*)\s*\(\)\s*\{/.exec(lines[i]) || /^(?:async\s+)?function\s*\*?\s*([\w$]+)\s*\(/.exec(lines[i]);
    if (!m) continue;
    let end = i;
    const oneLine = /\{.*\}\s*;?\s*$/.test(lines[i].slice(m[0].length - 1));
    while (!oneLine && end < lines.length - 1 && !/^\}/.test(lines[end])) end++;
    out.set(m[1], [i, end]);
    i = end;
  }
  return out;
}

const comment = (rel, line) => (rel.endsWith(".js") ? /^\s*(\/\/|\*)/ : /^\s*#/).test(line);

function scan(root, rel) {
  const lines = fs.readFileSync(path.join(root, rel), "utf8").split("\n");
  const fns = functions(lines);
  const scopeOf = (i) => {
    for (const [name, [a, b]] of fns) if (i >= a && i <= b) return name;
    return "(top)";
  };
  const body = new Map([["(top)", []]]);
  lines.forEach((line, i) => {
    const s = scopeOf(i);
    if (!body.has(s)) body.set(s, []);
    body.get(s).push(line);
  });
  const gateFns = [...body].filter(([s, ls]) => s !== "(top)" && ls.some((l) => !comment(rel, l) && READS_GATE.test(l))).map(([s]) => s);
  const callsGate = (l) => gateFns.some((fn) => new RegExp("(^|[^\\w-])" + fn.replace(/[$]/g, "\\$") + "($|[^\\w-])").test(l));
  const gateLine = (l) => !comment(rel, l) && (READS_GATE.test(l) || callsGate(l));
  // A function counts as a whole; the top level of a long script would hide any read, so there it must be near.
  const readsGate = (s, i) => (s === "(top)"
    ? lines.some((l, j) => Math.abs(i - j) <= TOP_WINDOW && scopeOf(j) === "(top)" && gateLine(l))
    : body.get(s).some(gateLine));
  const hits = [];
  lines.forEach((line, i) => {
    const code = rel.endsWith(".js") ? line : line.replace(/\s+#\s.*$/, "");
    if (comment(rel, line) || !HIT.some((re) => re.test(code))) return;
    const scope = scopeOf(i);
    if (!readsGate(scope, i)) hits.push({ file: rel, n: i + 1, scope, line: line.trim() });
  });
  return hits;
}

function check(root) {
  const problems = [];
  const { GATES } = require(path.join(root, "scripts/verify/diff-risk.js"));
  const files = closure(root, GATES, problems);
  const used = new Set();
  for (const hit of files.flatMap((f) => scan(root, f))) {
    const entry = ALLOW.find((a) => glob(a.file).test(hit.file) && (a.scope === undefined || a.scope === hit.scope) && (a.line === undefined || a.line === hit.line) && (a.match === undefined || a.match.test(hit.line)));
    if (entry) {
      used.add(entry);
      continue;
    }
    problems.push("GATE-NO-SKIP: " + hit.file + " reads a stamp, pass or cache (" + hit.line + ") in " + (hit.scope === "(top)" ? "its top level" : hit.scope + "()") + ", which reads no MERGE_GATE, so the merge gate could skip work on a file its own user can write, at " + hit.file + ":" + hit.n + ". Fix: under MERGE_GATE=true do not read it (run the work and still record the pass), or add an entry with a one-line reason to ALLOW in scripts/verify/check-gate-no-skip.js.");
  }
  for (const a of ALLOW) {
    if (!used.has(a)) problems.push("GATE-NO-SKIP: the ALLOW entry for " + a.file + " " + (a.scope ? a.scope + "() " : "") + (a.line ? "'" + a.line + "' " : "") + (a.match ? a.match + " " : "") + "matches no line any more, at scripts/verify/check-gate-no-skip.js:1. Fix: remove the entry.");
  }
  return { files, problems };
}

module.exports = { check };

if (require.main === module) {
  const at = process.argv.indexOf("--root");
  const root = path.resolve(at >= 0 ? process.argv[at + 1] : path.join(__dirname, "../.."));
  const { problems } = check(root);
  for (const p of problems) console.log(p);
  process.exit(problems.length ? 1 : 0);
}
