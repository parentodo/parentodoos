#!/usr/bin/env node
"use strict";
// The one way a check says "nothing staged for me to judge". A check passes the git pathspecs that can change its
// result; nothing staged under them is a skip, which is recorded where a person or the runner reads it, never a silent
// "exit 0". The listing is lib/changed-paths.js, so a rename counts as its old path and its new one.
// Contract: scripts/verify/checks.d/README, "Nothing to judge".
//   selectStaged({ root, id, pathspecs, side, env })
//     id         the check's finding ID, which prefixes every line this prints ("TOKENS")
//     pathspecs  git pathspecs (none: every staged path)
//     side       "all" (default, deleted paths too), "present" or "deleted", as in changedPaths
//     own        the calling check's own script (--own on the command line); with the pathspecs, that script, the
//                scripts it runs or sources (read from its text in root), every file those load in turn with a
//                relative require(), select.js, select.sh and changed-paths.js are always judged too, and so is
//                the test beside one of those once the commit deletes it, so a commit
//                that edits the check, its logic or this helper never skips (no pathspec: every staged path already
//                counts). PARENTODO_CHECK_NAME adds checks.d/<name>.sh when the runner set it.
//     returns    { kind: "run", paths, scope }, or { kind: "skip", reason } already recorded.
//                scope is "all" when the commit stages one of the check's own paths: it then changes how the check
//                judges, so the check must judge the whole tree and not only the staged paths. Else "staged".
//                A deleted own path counts on every side. Under "present" it is not in paths, so a commit that
//                only deletes own paths is a run with no path and scope "all", never a skip.
//     throws     SelectError when git cannot list the staged paths; its message is already the check's finding
//   recordSkip(skip, env): the line "skipped: <reason>" goes to $PARENTODO_CHECK_SKIP_DIR/$PARENTODO_CHECK_NAME (one
//   file per check, overwritten, so a rerun converges) when run-checks.sh set both; else to descriptor 3, else stderr.
// Command line, the engine of lib/select.sh (run from any folder; the root is --root, else $PARENTODO_CHECK_ROOT, else
// the current folder):
//   node scripts/verify/lib/select.js --id <ID> [--root <dir>] [--own <path>]... [--present|--deleted] [-z] [-- <pathspec>...]
//   exit 0: a selection, the paths on stdout (NUL-separated with -z, else one per line)
//   exit 4: the same, and its scope is "all"; then there may be no path
//   exit 3: a skip. Recorded when the runner set its folder; else the "skipped: ..." line is on stdout for the caller
//   exit 1: a SelectError, its one line on stdout
const fs = require("node:fs");
const path = require("node:path");
const { changedPaths } = require("./changed-paths");

class SelectError extends Error {}

function skipLine(skip) {
  return `skipped: ${skip.reason}\n`;
}

// Where a skip goes. Returns false when the caller has to show it itself (the shell adapter owns descriptor 3).
function recordSkip(skip, env = process.env, { fallback = "fd3" } = {}) {
  const dir = env.PARENTODO_CHECK_SKIP_DIR;
  const name = env.PARENTODO_CHECK_NAME;
  if (dir && name) {
    fs.writeFileSync(path.join(dir, name), skipLine(skip));
    return true;
  }
  if (fallback === "none") return false;
  try {
    fs.writeSync(3, skipLine(skip));
  } catch {
    process.stderr.write(skipLine(skip));
  }
  return true;
}

// The helper is this file, its shell adapter and the listing this file loads.
const HELPER_PATHS = ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/changed-paths.js"];
const CHECKS_DIR = "scripts/verify/checks.d";
const SCRIPT_PATH = /(?<![\w.-])(?:scripts|functions)\/[\w./-]*\.(?:js|mjs|sh)(?![\w-])/g;
const BESIDE_CHECK = /\$\(dirname "\$(?:0|\{BASH_SOURCE\[0\]\})"\)\/((?:\.\.\/)*[\w./-]+\.(?:js|mjs|sh))(?![\w-])/g;

const TEST_BESIDE = /\.test\.m?js$/;
const REQUIRED = /\brequire\(\s*(["'])(\.{1,2}\/[^"']+)\1\s*\)/g;

// Adds file to seen, and every file of root it loads with a relative require(), followed in turn. A require() of no
// file in root (a path built at run time, the text of a pattern) adds nothing. gone: the paths the commit deletes,
// which a file still on disk may load.
function addLoaded(root, file, seen, gone) {
  if (seen.has(file)) return;
  seen.add(file);
  if (!/\.[cm]?js$/.test(file)) return;
  let text;
  try {
    text = fs.readFileSync(path.join(root, file), "utf8");
  } catch {
    return;
  }
  for (const found of text.matchAll(REQUIRED)) {
    const base = path.posix.join(path.posix.dirname(file), found[2]);
    if (base.startsWith("..")) continue;
    const to = [base, base + ".js", base + ".json"].find((one) => gone.has(one) || fs.statSync(path.join(root, one), { throwIfNoEntry: false })?.isFile());
    if (to) addLoaded(root, to, seen, gone);
  }
}

// The scripts a check runs or sources, read from the check's own text: every scripts/... or functions/... path that
// ends in .js, .mjs or .sh, and every such path written from the check's folder ("$(dirname "$0")/../x.js"), outside
// a comment line, then every file those load in turn (addLoaded). A path that only a message names is listed too,
// which costs one more run and never a skip.
function logicFiles(root, check, gone = new Set()) {
  let text;
  try {
    text = fs.readFileSync(path.join(root, check), "utf8");
  } catch {
    return [];
  }
  const code = text.split("\n").filter((line) => !/^\s*#/.test(line)).join("\n");
  const beside = [...code.matchAll(BESIDE_CHECK)].map((found) => path.posix.join(path.posix.dirname(check), found[1]));
  const seen = new Set();
  for (const named of [...(code.match(SCRIPT_PATH) || []), ...beside]) addLoaded(root, named, seen, gone);
  return [...seen];
}

// The paths whose change changes what the check says: the check itself, the scripts it runs, sources or loads, and
// the helper that selects for it. gone: the paths the commit deletes. A deleted test beside one of those paths
// (x.test.js beside x.js) is own too; an edited one is not, so editing a test never widens a check.
function ownPaths(own, env, root, gone = []) {
  const named = env.PARENTODO_CHECK_NAME ? [`${CHECKS_DIR}/${env.PARENTODO_CHECK_NAME}.sh`] : [];
  const checks = [...new Set([...own, ...named])];
  const mine = [...new Set([...checks, ...checks.flatMap((check) => logicFiles(root, check, new Set(gone))), ...HELPER_PATHS])];
  const tested = (test) => [".js", ".mjs"].some((end) => mine.includes(test.replace(TEST_BESIDE, end)));
  return [...mine, ...gone.filter((one) => TEST_BESIDE.test(one) && tested(one))];
}

function selectStaged({ root = process.cwd(), id, pathspecs = [], own = [], side = "all", env = process.env, record = true } = {}) {
  if (!id) throw new SelectError("SELECT: selectStaged needs the check's ID at scripts/verify/lib/select.js:1. Fix: pass id, the ID the check prints before every finding.");
  let paths, mine, gone;
  try {
    gone = changedPaths({ root, staged: true, side: "deleted" });
    mine = ownPaths(own, env, root, gone);
    paths = changedPaths({ root, staged: true, side, paths: pathspecs.length > 0 ? [...pathspecs, ...mine] : pathspecs });
  } catch (error) {
    const why = String(error.stderr || error.message || error).trim().split("\n")[0];
    throw new SelectError(`${id}: the staged paths could not be listed (${why}) at scripts/verify/lib/select.js:1. Fix: run git status in ${root}, repair the error it prints, then run the same git command again.`);
  }
  const all = [...paths, ...gone].some((one) => mine.includes(one));
  if (paths.length > 0 || all) return { kind: "run", paths, scope: all ? "all" : "staged" };
  const under = pathspecs.length > 0 ? `nothing staged under ${pathspecs.join(" ")}` : "nothing staged";
  const skip = { kind: "skip", reason: `${id}: ${under}` };
  if (record) recordSkip(skip, env);
  return skip;
}

function main(argv) {
  const options = { pathspecs: [], own: [], side: "all" };
  let nul = false;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--") {
      options.pathspecs = argv.slice(i + 1);
      break;
    }
    if (arg === "--id" || arg === "--root") options[arg.slice(2)] = argv[++i];
    else if (arg === "--own") options.own.push(argv[++i]);
    else if (arg === "--present" || arg === "--deleted") options.side = arg.slice(2);
    else if (arg === "-z") nul = true;
    else if (arg === "--staged") continue;
    else throw new SelectError(`SELECT: unknown argument ${arg} at scripts/verify/lib/select.js:1. Fix: usage is --id <ID> [--root <dir>] [--own <path>]... [--present|--deleted] [-z] [-- <pathspec>...].`);
  }
  options.root = options.root || process.env.PARENTODO_CHECK_ROOT || process.cwd();
  const selection = selectStaged({ ...options, record: false });
  if (selection.kind === "skip") {
    // The shell adapter owns descriptor 3, so only the runner's folder is written here.
    if (!recordSkip(selection, process.env, { fallback: "none" })) process.stdout.write(skipLine(selection));
    return 3;
  }
  if (selection.paths.length > 0) process.stdout.write(selection.paths.join(nul ? "\0" : "\n") + (nul ? "\0" : "\n"));
  return selection.scope === "all" ? 4 : 0;
}

if (require.main === module) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof SelectError)) throw error;
    process.stdout.write(`${error.message}\n`);
    process.exitCode = 1;
  }
}

module.exports = { selectStaged, recordSkip, logicFiles, ownPaths, SelectError };
