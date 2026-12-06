#!/usr/bin/env node
"use strict";
// The one way a check, a hook or the gate lists what a change touches. Contract: scripts/verify/checks.d/README
// A rename or a copy counts as its old path and its new path (git diff --no-renames): a check that triggers on a path
// has to see the side that left, or a "git mv" out of its folder passes --staged where --all fails (review r5 of
// hooks-targeted, check 46). --ignore-submodules=none and --no-relative outrank every config source (diff.*, a
// .gitmodules ignore, git -c), so config never hides a gitlink or a path outside the cwd. The CHANGED_PATHS guard (check-repo-guards.js) fails any other git diff --name-only.
//   changedPaths({ root, staged, from, to, side, paths })
//     staged      the index against HEAD (pre-commit, and the pushed range in run-checks.sh --range)
//     from, to    two commits or a range such as "a...b"; from alone compares the working tree with it
//     side        "all" (default, deleted paths too), "present" (paths the new side still has, for a check that
//                 reads them) or "deleted"
//     paths       git pathspecs that limit the list
//     encoding    how names are decoded: "utf8" (default), or "latin1" to keep every byte of a name that is not UTF-8
// isHarness(path): whether a path decides how every check runs (HARNESS), the code that decides how the checks run
// rather than what they judge. A change to any of it makes a targeted run (run-checks.sh --range, a lane pre-push)
// unsafe: the checks that would judge the change are the ones it changes, and the per-check trigger lists cannot name
// every helper (review r6 of hooks-targeted: a broken scripts/build/build-paths.sh passed a lane push). Such a change
// gets every check with --all on the whole tree; a file that changes how one push-range check runs goes on that
// check's runner list instead (scripts/verify/checks.d/README). changed-paths.test.js walks the scripts a check names
// by path (literal, "$(dirname "$0")" and "$root" forms, relative requires) and fails on one outside this list. Inputs
// a check reads by other means (parentodo-ios/.swiftlint.yml, ArchitectureRules, the formal skill folder and its
// fixtures) are covered by that check's own --staged trigger list, not by this one.
// Command line, for shell checks (prints one path per line, or NUL-separated with -z; run from the repo root):
//   node scripts/verify/lib/changed-paths.js --staged [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   node scripts/verify/lib/changed-paths.js --from <rev> [--to <rev>] [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   --harness prints only the paths isHarness() accepts.
//   node scripts/verify/lib/changed-paths.js --check-symlinks   prints a SYMLINK line per refused symlink, exit 1
const { execFileSync } = require("node:child_process");

const HARNESS = [
  { re: /^scripts\/verify\/run-checks\.sh$/, why: "the runner, which picks the mode and the tree of every check" },
  { re: /^scripts\/verify\/lib\/changed-paths\.js$/, why: "this lister and HARNESS, which pick the run of a lane push and the files a --staged check sees" },
  { re: /^scripts\/verify\/lib\/run-check\.sh$/, why: "run_check, which runs every check and reports its result; a change to it changes how every check runs" },
  { re: /^scripts\/verify\/lib\/track-select\.sh$/, why: "the --track selector, which reads every check's declared track and picks the run" },
  { re: /^scripts\/verify\/lib\/tree-bytes\.js$/, why: "the clean-tree check, whose verdict decides whether a check runs and a pass counts" },
  { re: /^scripts\/verify\/check-stamps\.js$/, why: "the pass store, whose hit skips a check" },
  { re: /^scripts\/verify\/checks\.d\/(?:\d\d-[a-z0-9-]+\.sh|README)$/, why: "the checks themselves and their README: a changed check is the one that would judge its own change, so the whole tree runs instead" },
  { re: /^scripts\/verify\/risk-tier\.js$/, why: "the tier tool, which sizes the gate and names the track of a landing" },
  { re: /^scripts\/verify\/merge-gate\.js$/, why: "the gate judge, which decides what a landing needs" },
  { re: /^scripts\/verify\/diff-risk\.js$/, why: "the design, full and calendar rows and their order" },
  { re: /^scripts\/verify\/gate-runner\.js$/, why: "the row runner and the gate record" },
  { re: /^scripts\/verify\/run-merge-gate\.sh$/, why: "the gate entry point" },
  { re: /^scripts\/verify\/land-ff\.sh$/, why: "the fast-forward landing check" },
  { re: /^scripts\/verify\/lib\/gate-stamp\.js$/, why: "the one writer and reader of a gate record" },
  { re: /^scripts\/verify\/two-track-gate\.js$/, why: "the base supervisor that re-runs the base's own tools and pins" },
  { re: /^scripts\/verify\/lib\/impact-manifest\.js$/, why: "the impact manifest builder, which names the rows and checks a gate ran" },
  { re: /^scripts\/verify\/lib\/flaky-quarantine\.js$/, why: "the quarantine reader, which decides which script tests run" },
  { re: /^scripts\/verify\/flaky-quarantine\.txt$/, why: "the quarantine registry, whose entries skip a script test" },
  { re: /^scripts\/verify\/preflight\/quarantine-tests\.sh$/, why: "the script-test runner's quarantine selection, which decides which tests run" },
  { re: /^scripts\/verify\/script-test-deps\.js$/, why: "the script-test selector CLI, which decides which tests a range runs" },
  { re: /^scripts\/verify\/lib\/script-test-deps\.js$/, why: "the script-test selector core, which decides which tests a range runs" },
  { re: /^scripts\/verify\/lib\/run-with-limit\.js$/, why: "the script-test run supervisor, which bounds and ends every traced run" },
  { re: /^scripts\/verify\/script-test-trace\.js$/, why: "the read tracer, which records what every script test reads" },
  { re: /^scripts\/verify\/script-test-deps\.txt$/, why: "the script-test deps listing, whose entries select the tests" },
  { re: /^scripts\/verify\/lib\/select\.(?:js|sh)$/, why: "the staged-selection helper every selecting check loads, which picks the files a --staged run judges" },
  { re: /^scripts\/build\/git-hooks\//, why: "the hooks, which pick the runner mode and the base of a range" },
  { re: /^\.githooks\//, why: "the old hook folder" },
  { re: /^scripts\/(build\/)?install-git-hooks\.sh$/, why: "the installer, which sets the hook folder git runs" },
  { re: /^(scripts\/(.+\/)?)?package(-lock)?\.json$/, why: "the root package files and every one under scripts/, which decide how node loads a script there" },
];
const isHarness = (rel) => HARNESS.some((rule) => rule.re.test(rel));

// symlinkProblems(root): the repo may track symlinks of two shapes only, and every other one is a finding (check 14,
// on --staged and on --all). A link makes a check that reads the folder (10, 11, 46 lint every Sources file) see a
// change that the link's own path never shows, so a targeted --staged run cannot know it (review r7 of
// hooks-targeted). The two shapes need nothing from the lister: no push-range check reads a CLAUDE.md or .claude/skills,
// and a change to AGENTS.md or .agents/skills/<n> is listed under its own path, which is the path those checks watch.
const LINK_SHAPES = [
  { what: "<dir>/CLAUDE.md -> AGENTS.md", ok: (rel, target) => /(^|\/)CLAUDE\.md$/.test(rel) && target === "AGENTS.md" },
  { what: ".claude/skills/<name> -> ../../.agents/skills/<name>", ok: (rel, target) => {
    const m = /^\.claude\/skills\/([^/]+)$/.exec(rel);
    return Boolean(m) && target === `../../.agents/skills/${m[1]}`;
  } },
];

// symlinks(root, rev): every symlink {rel, target} that rev (a commit or a tree) holds, or the index when rev is not
// given, with paths from the top of the repo wherever root is in it. target is the link text as git stores it.
function symlinks(root = process.cwd(), rev) {
  // A replace ref would make every read below show another tree, so the link list would describe a decoy.
  const env = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };
  const top = execFileSync("git", ["rev-parse", "--show-toplevel"], { cwd: root, env, encoding: "utf8" }).trim();
  const git = (args, input) => execFileSync("git", args, { cwd: top, input, env, maxBuffer: 256 * 1024 * 1024 });
  // ls-tree -r: "<mode> blob <sha>\t<path>"; ls-files -s: "<mode> <sha> <stage>\t<path>".
  const entries = git(rev ? ["ls-tree", "-r", "-z", rev] : ["ls-files", "-s", "-z"]).toString("utf8").split("\0");
  const links = entries.filter((e) => e.startsWith("120000 "))
    .map((e) => ({ sha: e.split(/[ \t]/)[rev ? 2 : 1], rel: e.slice(e.indexOf("\t") + 1) }));
  if (!links.length) return [];
  // One "git cat-file --batch" for every link: "<sha> blob <size>\n<target>\n" each, in input order.
  const out = git(["cat-file", "--batch"], links.map((l) => l.sha).join("\n") + "\n");
  let at = 0;
  return links.map(({ rel }) => {
    const header = out.toString("utf8", at, out.indexOf(10, at));
    const size = Number(header.split(" ")[2]);
    const start = out.indexOf(10, at) + 1;
    at = start + size + 1;
    return { rel, target: out.toString("utf8", start, start + size) };
  });
}

function symlinkProblems(root = process.cwd()) {
  const problems = [];
  for (const { rel, target } of symlinks(root)) {
    if (LINK_SHAPES.some((shape) => shape.ok(rel, target))) continue;
    problems.push(`SYMLINK: ${rel} is a symlink to ${target}, and the repo allows only ${LINK_SHAPES.map((s) => s.what).join(" and ")}, because a check that reads the folder sees a change the link's own path never shows, at ${rel}:1. Fix: replace it with the file itself (git rm --cached ${rel}, copy the target there, git add ${rel}), or point the code at the real path.`);
  }
  return problems;
}

const FILTERS = { all: [], present: ["--diff-filter=d"], deleted: ["--diff-filter=D"] };
// Exported by a caller, each of these changes what every pathspec below matches ("*.md" becomes one file name), so
// the list comes back empty and a check skips.
const PATHSPEC_SWITCHES = ["GIT_LITERAL_PATHSPECS", "GIT_GLOB_PATHSPECS", "GIT_NOGLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"];

function changedPaths({ root = process.cwd(), staged = false, from, to, side = "all", paths = [], encoding = "utf8" } = {}) {
  if (!FILTERS[side]) throw new Error(`changedPaths: side is all, present or deleted, not ${side}`);
  if (staged === Boolean(from) || (to && !from)) throw new Error("changedPaths: give staged, or from (and to)");
  // diff.ignoreSubmodules is local config, and "git -c" on a push reaches the hooks: it would hide a changed link.
  // diff.relative from a subfolder and submodule.<name>.ignore would drop paths the same way.
  const args = ["diff", "--name-only", "-z", "--no-renames", "--ignore-submodules=none", "--no-relative", ...FILTERS[side]];
  if (staged) args.push("--cached");
  else args.push(from, ...(to ? [to] : []));
  const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !PATHSPEC_SWITCHES.includes(name)));
  // A replace ref would make this diff show another tree: a lane that changes scripts/ would list nothing and ride the
  // train. Ignore replace refs on every read, the same rule review-receipt.sh and deltaPlan apply.
  env.GIT_NO_REPLACE_OBJECTS = "1";
  const out = execFileSync("git", [...args, "--", ...paths], { cwd: root, env, encoding, maxBuffer: 256 * 1024 * 1024 });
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
    else if (arg === "--check-symlinks") {
      const problems = symlinkProblems();
      for (const p of problems) console.error(p);
      process.exitCode = problems.length ? 1 : 0;
      return;
    }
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

module.exports = { changedPaths, isHarness, HARNESS, symlinks, symlinkProblems };
