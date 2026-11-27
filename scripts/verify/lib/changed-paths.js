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
// check with --all on the whole tree. scripts/tools is the exception: it holds operator tools (migrations, generators,
// validators) that the checks do not run, so only the tools files a check, a hook or a check helper names are harness;
// any other tools change gets the range run (the imac pre-push of feat/guide-unsubscribe-script, 343a161a, ran every
// functions test for 36+ minutes for one tools file). changed-paths.test.js walks the scripts the checks, the runner,
// the hooks and the agent settings name by path (literal, "$(dirname "$0")", "$SCRIPT_DIR" and "$root" forms, relative
// requires) and fails on one outside this list or on a named path that is no file. It also fails on a scripts/tools
// file outside this list that is written as "scripts/tools/<name>" or "../tools/<name>" in a walked file or in any
// tracked script under scripts, .agents/skills, .claude/hooks or functions/tools. It does not read a cd and then a
// relative name, a path built from segments (path.join), a tools subfolder named whole, or a name followed directly by
// a shell character; these are follow-up issue #117. Inputs a check reads by
// other means (parentodo-ios/.swiftlint.yml, ArchitectureRules, the formal skill folder and its fixtures) are covered by
// that check's own --staged trigger list, not by this one.
// Command line, for shell checks (prints one path per line, or NUL-separated with -z; run from the repo root):
//   node scripts/verify/lib/changed-paths.js --staged [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   node scripts/verify/lib/changed-paths.js --from <rev> [--to <rev>] [--present|--deleted] [--harness] [-z] [-- <pathspec>...]
//   --harness prints only the paths isHarness() accepts.
//   node scripts/verify/lib/changed-paths.js --check-symlinks   prints a SYMLINK line per refused symlink, exit 1
const { execFileSync } = require("node:child_process");

const HARNESS = [
  { re: /^scripts\/(?!tools\/)(?!.*\.test\.js$)/, why: "scripts, the hooks, the checks and every helper they load, except the script tests and scripts/tools" },
  { re: /^scripts\/tools\/(generate-tokens\.js|check-token-contrast\.js|token-contrast-(pairs|baseline)\.json|validate-siri-artifact\.js)$/,
    why: "the tools that check 41 and scripts/build/local-build.sh run, and the data they read" },
  { re: /^\.githooks\//, why: "the old hook folder" },
  { re: /^(scripts\/(.+\/)?)?package(-lock)?\.json$/, why: "the root package files and every one under scripts/, which decide how node loads a script there" },
  { re: /^\.claude\/settings[^/]*\.json$/, why: "the agent settings, whose hooks run the same commands" },
  { re: /^functions\/tools\//, why: "the functions tooling that checks 50, 51 and 52 run" },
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

function symlinkProblems(root = process.cwd()) {
  const git = (args, input) => execFileSync("git", args, { cwd: root, input, maxBuffer: 256 * 1024 * 1024 });
  const links = git(["ls-files", "-s", "-z"]).toString("utf8").split("\0").filter((e) => e.startsWith("120000 "))
    .map((e) => ({ sha: e.split(" ")[1], rel: e.slice(e.indexOf("\t") + 1) }));
  if (!links.length) return [];
  // One "git cat-file --batch" for every link: "<sha> blob <size>\n<target>\n" each, in input order.
  const out = git(["cat-file", "--batch"], links.map((l) => l.sha).join("\n") + "\n");
  let at = 0;
  const problems = [];
  for (const { rel } of links) {
    const header = out.toString("utf8", at, out.indexOf(10, at));
    const size = Number(header.split(" ")[2]);
    const start = out.indexOf(10, at) + 1;
    const target = out.toString("utf8", start, start + size);
    at = start + size + 1;
    if (LINK_SHAPES.some((shape) => shape.ok(rel, target))) continue;
    problems.push(`SYMLINK: ${rel} is a symlink to ${target}, and the repo allows only ${LINK_SHAPES.map((s) => s.what).join(" and ")}, because a check that reads the folder sees a change the link's own path never shows, at ${rel}:1. Fix: replace it with the file itself (git rm --cached ${rel}, copy the target there, git add ${rel}), or point the code at the real path.`);
  }
  return problems;
}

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

module.exports = { changedPaths, isHarness, HARNESS, symlinkProblems };
