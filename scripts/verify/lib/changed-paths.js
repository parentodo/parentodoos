#!/usr/bin/env node
"use strict";
// The one way a check, a hook or the gate lists what a change touches. Contract: scripts/verify/checks.d/README
// A rename or a copy counts as its old path and its new path (git diff --no-renames): a check that triggers on a path
// has to see the side that left, or a "git mv" out of its folder passes --staged where --all fails (review r5 of
// hooks-targeted, check 46). The CHANGED_PATHS guard (check-repo-guards.js) fails any other git diff --name-only.
//   changedPaths({ root, staged, from, to, side, paths })
//     staged      the index against HEAD (pre-commit, and the pushed range in run-checks.sh --range)
//     from, to    two commits or a range such as "a...b"; from alone compares the working tree with it
//     side        "all" (default, deleted paths too), "present" (paths the new side still has, for a check that
//                 reads them) or "deleted"
//     paths       git pathspecs that limit the list
// isHarness(path): whether a path belongs to the check harness, the code that decides how the checks run rather than
// what they judge. A change to any of it makes a targeted run (run-checks.sh --range, a lane pre-push) unsafe: the
// checks that would judge the change are the ones it changes, and the per-check trigger lists cannot name every helper
// (review r6 of hooks-targeted: a broken scripts/build/build-paths.sh passed a lane push). Such a change gets every
// check with --all on the whole tree. changed-paths.test.js proves that every file a check runs, sources or requires
// is in it.
// Command line, for shell checks (prints one path per line, or NUL-separated with -z; run from the repo root):
//   node scripts/verify/lib/changed-paths.js --staged [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   node scripts/verify/lib/changed-paths.js --from <rev> [--to <rev>] [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   --harness prints only the paths isHarness() accepts.
const { execFileSync } = require("node:child_process");

const HARNESS = [
  { re: /^scripts\/(?!.*\.test\.js$)/, why: "scripts, the hooks, the checks and every helper they load, except the script tests" },
  { re: /^\.githooks\//, why: "the old hook folder" },
  { re: /^(scripts\/)?package(-lock)?\.json$/, why: "the root and scripts package files" },
  { re: /^\.claude\/settings[^/]*\.json$/, why: "the agent settings, whose hooks run the same commands" },
  { re: /^functions\/tools\//, why: "the functions tooling that checks 50, 51 and 52 run" },
];
const isHarness = (rel) => HARNESS.some((rule) => rule.re.test(rel));

const FILTERS = { all: [], present: ["--diff-filter=d"], deleted: ["--diff-filter=D"] };

function changedPaths({ root = process.cwd(), staged = false, from, to, side = "all", paths = [] } = {}) {
  if (!FILTERS[side]) throw new Error(`changedPaths: side is all, present or deleted, not ${side}`);
  if (staged === Boolean(from) || (to && !from)) throw new Error("changedPaths: give staged, or from (and to)");
  const args = ["diff", "--name-only", "-z", "--no-renames", ...FILTERS[side]];
  if (staged) args.push("--cached");
  else args.push(from, ...(to ? [to] : []));
  const out = execFileSync("git", [...args, "--", ...paths], { cwd: root, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
  return out.split("\0").filter(Boolean);
}

function main(argv) {
  const options = { side: "all" };
  let nul = false;
  let harness = false;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--") {
      options.paths = argv.slice(i + 1);
      break;
    }
    if (arg === "--staged") options.staged = true;
    else if (arg === "--present" || arg === "--deleted") options.side = arg.slice(2);
    else if (arg === "-z") nul = true;
    else if (arg === "--harness") harness = true;
    else if ((arg === "--from" || arg === "--to") && argv[i + 1]) options[arg.slice(2)] = argv[++i];
    else throw new Error(`changed-paths.js: unknown argument ${arg}. Usage: --staged | --from <rev> [--to <rev>], then [--present|--deleted] [--harness] [-z] [-- <pathspec>...]`);
  }
  const list = changedPaths(options).filter((rel) => !harness || isHarness(rel));
  if (list.length) process.stdout.write(nul ? list.join("\0") + "\0" : list.join("\n") + "\n");
}

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    console.error(`CHANGED_PATHS: ${error.message.trim()} at scripts/verify/lib/changed-paths.js:1. Fix: run it from the repo root with --staged or --from <rev>.`);
    process.exit(2);
  }
}

module.exports = { changedPaths, isHarness, HARNESS };
