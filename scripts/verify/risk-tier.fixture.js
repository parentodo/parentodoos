"use strict";
// Shared by the risk-tier tests: scratch repos, the three classifiers as dev/build had them at PIN, and the frozen
// merge corpus.
//   node scripts/verify/risk-tier.fixture.js --freeze-corpus   rewrite fixtures/risk-tier-corpus.json from git history
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

// The supervisor runs this pin from the base copy against the head tree: PARENTODO_PIN_ROOT names that tree's data.
const REPO = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : path.resolve(__dirname, "../..");
const TOOL = path.join(__dirname, "risk-tier.js");
const LIB = path.join(REPO, "scripts/review/lib/risk-tier.sh");
// The last dev/build commit before the tier tool: its diff-risk.js, self-eligible.sh and changed-paths.js are the
// rules the tool has to reproduce. Read from the commit, because the wiring lane removes them from the tree.
const PIN = "8756773e4aedfe7bb932609a7c5a6a8b857223b9";
const CORPUS = path.join(__dirname, "fixtures/risk-tier-corpus.json");
const CORPUS_SINCE = "2026-11-15T00:00:00-08:00";

// A hook exports GIT_DIR and GIT_INDEX_FILE. The tool keeps the caller's environment, so the tests that call it in
// process on a scratch repo would read the hook's repo instead.
const HOOK_ENV = ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"];
for (const name of HOOK_ENV) delete process.env[name];

function gitEnv() {
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "T", GIT_AUTHOR_EMAIL: "t@t.test", GIT_COMMITTER_NAME: "T", GIT_COMMITTER_EMAIL: "t@t.test" };
  delete env.PARENTODO_CHECK_ROOT;
  return env;
}

function git(cwd, args, input) {
  const result = spawnSync("git", args, { cwd, env: gitEnv(), encoding: "utf8", input, maxBuffer: 256 * 1024 * 1024 });
  assert.equal(result.status, 0, "git " + args.join(" ") + " failed: " + result.stderr);
  return result.stdout;
}

const toolFiles = () => ({ "scripts/verify/risk-tier.js": fs.readFileSync(TOOL, "utf8") });
// For a fixture repo that builds its own commits: the base of a range has to hold the tool, or the range is T3 with an
// independent receipt. Call it before the first commit.
function putTool(dir) {
  fs.mkdirSync(path.join(dir, "scripts/verify"), { recursive: true });
  fs.copyFileSync(TOOL, path.join(dir, "scripts/verify/risk-tier.js"));
}

// A scratch repo. commit(files) writes each path (null removes it, { gitlink: sha } stages a submodule link) and
// returns the new commit.
function scratch(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "risk-tier-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  git(dir, ["init", "-q", "-b", "main"]);
  const commit = (files, message = "change") => {
    const staged = [];
    for (const [rel, body] of Object.entries(files)) {
      const abs = path.join(dir, rel);
      if (body === null) {
        fs.rmSync(abs, { force: true });
        staged.push(["--force-remove", rel]);
      } else if (typeof body === "object") {
        staged.push(["--add", "--cacheinfo", "160000," + body.gitlink + "," + rel]);
      } else {
        fs.mkdirSync(path.dirname(abs), { recursive: true });
        fs.writeFileSync(abs, body);
        staged.push(["--add", rel]);
      }
    }
    for (const args of staged) git(dir, ["update-index", ...args]);
    git(dir, ["commit", "-q", "--allow-empty", "-m", message]);
    return git(dir, ["rev-parse", "HEAD"]).trim();
  };
  return { dir, commit, git: (...args) => git(dir, args) };
}

function runTool(cwd, args, tool = TOOL) {
  return spawnSync("node", [tool, ...args], { cwd, env: gitEnv(), encoding: "utf8" });
}

// Runs a function of scripts/review/lib/risk-tier.sh the way review-receipt.sh does: sourced, under set -euo pipefail.
function runLib(cwd, fn, args) {
  return spawnSync("bash", ["-c", 'set -euo pipefail; source "$1"; shift; "$@"', "risk-tier-test", LIB, fn, ...args], { cwd, env: gitEnv(), encoding: "utf8" });
}

const fields = (stdout) => {
  const out = {};
  for (const line of stdout.split("\n").filter(Boolean)) {
    const at = line.indexOf("=");
    (out[line.slice(0, at)] ||= []).push(line.slice(at + 1));
  }
  return out;
};

function tracked(rev) {
  return git(REPO, ["ls-tree", "-r", "-z", rev]).split("\0").filter(Boolean).map((entry) => {
    const tab = entry.indexOf("\t");
    return { mode: entry.slice(0, tab).split(" ")[0], path: entry.slice(tab + 1) };
  });
}

// tierOf and classify (diff-risk.js), isHarness (changed-paths.js) and is_self_path / is_test_path (self-eligible.sh)
// as PIN has them. selfAndTest answers every path in one bash process.
function oldRules(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "risk-tier-old-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const rel of ["scripts/verify/diff-risk.js", "scripts/verify/lib/changed-paths.js", "scripts/review/lib/self-eligible.sh"]) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), git(REPO, ["show", PIN + ":" + rel]));
  }
  const { tierOf, classify } = require(path.join(dir, "scripts/verify/diff-risk.js"));
  const { isHarness } = require(path.join(dir, "scripts/verify/lib/changed-paths.js"));
  const selfAndTest = (paths) => {
    const loop = 'source "$1"; while IFS= read -r -d "" p; do s=0; k=0; if is_self_path "$p"; then s=1; fi; if is_test_path "$p"; then k=1; fi; printf "%s%s\\n" "$s" "$k"; done';
    const result = spawnSync("bash", ["-c", loop, "old-rules", path.join(dir, "scripts/review/lib/self-eligible.sh")], { input: paths.map((p) => p + "\0").join(""), encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
    assert.equal(result.status, 0, result.stderr);
    const lines = result.stdout.split("\n").filter(Boolean);
    assert.equal(lines.length, paths.length, "one answer per path");
    return new Map(paths.map((p, i) => [p, { self: lines[i][0] === "1", test: lines[i][1] === "1" }]));
  };
  return { tierOf, classify, isHarness, selfAndTest };
}

const change = (status, file, oldMode = "100644", newMode = "100644") => ({ path: file, status, oldMode, newMode });

const corpus = () => JSON.parse(fs.readFileSync(CORPUS, "utf8")).merges;

// One entry per first-parent merge on dev/build since CORPUS_SINCE up to PIN, with the tier diff-risk.js classify gave
// its first_parent..merge paths. The paths stay in git: the corpus test reads them from the two commits.
function freezeCorpus() {
  const tool = require(TOOL);
  const cleanup = [];
  const old = oldRules({ after: (fn) => cleanup.push(fn) });
  const pathsOf = (raw) => raw.split("\0").filter((part, i) => i % 2 === 1);
  const merges = git(REPO, ["log", "--first-parent", "--merges", "--reverse", "--since=" + CORPUS_SINCE, "--format=%H %P", PIN]).split("\n").filter(Boolean).map((line) => {
    const [merge, parent, ...incoming] = line.split(" ");
    const tier = old.classify(tool.changesOf(parent, merge, REPO).map((c) => c.path)).tier;
    const gated = old.classify([...new Set(incoming.flatMap((head) => pathsOf(git(REPO, ["diff", "--raw", "-z", "--no-renames", parent + "..." + head]))))]).tier;
    if (gated !== tier) console.log("note: " + merge.slice(0, 12) + " is " + tier + " on first_parent..merge and was " + gated + " on first_parent...incoming");
    return { merge, parent, old: tier };
  });
  for (const fn of cleanup) fn();
  const head = '{\n"pin": ' + JSON.stringify(PIN) + ',\n"since": ' + JSON.stringify(CORPUS_SINCE) + ',\n"merges": [\n';
  fs.writeFileSync(CORPUS, head + merges.map((m) => JSON.stringify(m)).join(",\n") + "\n]\n}\n");
  console.log("froze " + merges.length + " merges into " + path.relative(REPO, CORPUS));
}

module.exports = { REPO, TOOL, LIB, PIN, gitEnv, git, scratch, toolFiles, putTool, runTool, runLib, fields, tracked, oldRules, change, corpus };

if (require.main === module) {
  if (process.argv[2] !== "--freeze-corpus") {
    console.error("usage: risk-tier.fixture.js --freeze-corpus");
    process.exit(2);
  }
  freezeCorpus();
}
