const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify } = require("./diff-risk");
const { checkStaged, checkPush, ACCEPTS, recordStamp, gatePassed } = require("./merge-gate");
const { headTree, changedForGate } = require("./gate-runner");
const tool = require("./risk-tier");
const gateStamp = require("./lib/gate-stamp");
const { git, here, GATE, stamp, repoWithLane, put } = require("./lib/merge-gate-harness");

// The gate keeps its own ACCEPTS table so land-ff and raiseForDocs need no copy of the tier tool. Pin it to the tool's
// COVERS so the two cannot drift: an edit to one alone must go red here.
// t2 was a kind no path could reach; while #202 deletes it from both tables, one may still hold it.
test("the gate's ACCEPTS table matches risk-tier.js COVERS for every kind", () => {
  const noT2 = (kinds) => kinds.filter((kind) => kind !== "t2");
  assert.deepEqual(noT2(Object.keys(ACCEPTS).filter((kind) => kind !== "harness")).sort(), noT2(Object.keys(tool.COVERS)).sort());
  for (const kind of noT2(Object.keys(tool.COVERS))) assert.deepEqual(noT2(ACCEPTS[kind]), noT2(tool.accepts(kind)), kind);
  assert.deepEqual(ACCEPTS.harness, ["harness"]);
});

// Admission: how a path's tier follows the symlinks that reach it (diff-risk.js), and what counts as a gate stamp
// (lib/gate-stamp.js, an annotated tag the gate recorded for that exact ref). The range logic stays in merge-gate.test.js.
// Review r2 of 09ace64d: Sources/Views/Z.swift -> docs/research/z.md makes z.md app source, so an edit of z.md needs
// the gate of the link's path. Without the links, the same edit is docs.
const VIEWS_LINK = { rel: "parentodo-ios/Parentodo/Sources/Views/Z.swift", target: "../../../../docs/research/z.md" };

test("a file a symlink points at gets the tier of the link's path, through chains and linked folders", () => {
  assert.equal(classify(["docs/research/z.md"]).tier, "docs");
  assert.equal(classify(["docs/research/z.md"], [VIEWS_LINK]).tier, "design");
  const chain = classify(["docs/research/z.md"], [VIEWS_LINK, { rel: "parentodo-ios/Parentodo/Sources/Store/A.swift", target: "../Views/Z.swift" }]);
  assert.equal(chain.tier, "full");
  assert.deepEqual(chain.reasons, ["docs/research/z.md: logic, server, rules, scripts or configuration (read as parentodo-ios/Parentodo/Sources/Store/A.swift through a symlink)"]);
  assert.equal(classify(["docs/shared/B.swift"], [{ rel: "parentodo-ios/Parentodo/Sources/Shared", target: "../../../docs/shared" }]).tier, "full");
  assert.equal(classify(["docs/plans/x.md"], [VIEWS_LINK, { rel: "CLAUDE.md", target: "AGENTS.md" }]).tier, "docs");
});

// Pre-review attack 3 on 09787d63: link text that the OS resolves to the changed file but that is spelled otherwise,
// loops, and an absolute target.
const UIT = "parentodo-ios/ParentodoUITests";
test("a symlink's target is resolved as the OS does: a trailing slash, .. after a linked folder, a link on the way", () => {
  assert.equal(classify(["docs/uit/X.swift"], [{ rel: UIT, target: "../docs/uit/" }]).tier, "full");
  const hop = [{ rel: "docs/hop", target: "a/b" }, { rel: UIT, target: "../docs/hop/../real" }];
  assert.equal(classify(["docs/a/real/X.swift"], hop).tier, "full", "docs/hop/.. is docs/a");
  assert.equal(classify(["docs/real/X.swift"], hop).tier, "docs");
  assert.equal(classify(["docs/ui/X.swift"], [{ rel: "docs/L", target: "." }, { rel: UIT, target: "../docs/L/L/ui" }]).tier, "full");
  assert.equal(classify(["docs/x.md"], [{ rel: "Z.swift", target: "/docs/x.md" }]).tier, "docs", "an absolute target is no repo path");
  const nested = [{ rel: "docs/pub/Shared", target: "../shared" }, { rel: UIT, target: "../docs/pub" }];
  assert.equal(classify(["docs/shared/x.swift"], nested).tier, "full", "UITests/Shared/x.swift is docs/pub/Shared/x.swift, which is docs/shared/x.swift");
});

test("link loops end: a few loop links give their own tier, too many paths give the full tier", () => {
  const loops = (n) => Array.from({ length: n }, (_, i) => ({ rel: "docs/L" + i, target: "." }));
  assert.equal(classify(["docs/x.md"], loops(3)).tier, "docs");
  assert.equal(classify(["docs/x.md"], [{ rel: "docs/A", target: "B" }, { rel: "docs/B", target: "A" }, { rel: UIT, target: "../docs/A" }]).tier, "docs");
  const many = classify(["docs/x.md"], loops(12));
  assert.equal(many.tier, "full");
  assert.match(many.reasons[0], /^docs\/x\.md: symlinks show it at more than \d+ paths/);
});

test("diff-risk.js --paths classifies the list alone, also outside a repo", () => {
  const out = spawnSync("node", [here("diff-risk.js"), "--paths", "docs/x.md"], { cwd: os.tmpdir(), encoding: "utf8" });
  assert.equal(out.status, 0, out.stderr);
  assert.match(out.stdout, /^DIFF-RISK tier=docs files=1$/m);
});

test("the merge gate, its plan and diff-risk.js give an edit of a symlink's target the link's tier", () => {
  const repo = repoWithLane(["docs/research/z.md"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") }, { [VIEWS_LINK.rel]: VIEWS_LINK.target });
  const node = (...args) => spawnSync("node", args, { cwd: repo, encoding: "utf8" });
  assert.match(node("scripts/verify/diff-risk.js", "--range", "dev/build..lane").stdout, /^DIFF-RISK tier=design files=1$/m);
  const fromSub = (...args) => spawnSync("node", args, { cwd: path.join(repo, "parentodo-ios"), encoding: "utf8" }).stdout;
  assert.match(fromSub("../scripts/verify/diff-risk.js", "--range", "dev/build..lane"), /^DIFF-RISK tier=design files=1$/m, "run from a subfolder");
  git(repo, "checkout", "-q", "lane");
  assert.match(node("scripts/verify/merge-gate.js", "--plan", "dev/build").stdout, /^GATE=design$/m);
  assert.match(fromSub("../scripts/verify/merge-gate.js", "--plan", "dev/build"), /^GATE=design$/m, "--plan from a subfolder");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T3 and needs the design gate/);
  git(repo, "commit", "-qm", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the design gate/);
  stamp(repo, "design");
  assert.deepEqual(checkPush(repo), []);
});

test("refuses a pushed logic merge with no full gate, and accepts it once the tree is stamped", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation, /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: Server code, rules or indexes changed \(functions\/src\/index\.js\)\. No full gate passed on this exact tree \w+ at functions\/src\/index\.js:1\. Fix: .*run-merge-gate\.sh --base [0-9a-f]{40} /);
  stamp(repo, "design");
  assert.equal(checkPush(repo).length, 1, "a design stamp does not cover a full-tier merge");
  git(repo, "branch", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"));
  assert.equal(checkPush(repo).length, 1, "a branch named like the stamp (refs/heads/refs/gates/...) is not a stamp");
  stamp(repo, "full");
  assert.deepEqual(checkPush(repo), []);
});

test("a branch named like the stamp of the merged tree is not a stamp", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const name = "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}");
  git(repo, "branch", name);
  assert.equal(git(repo, "rev-parse", "--verify", name), git(repo, "rev-parse", "HEAD"), "git no longer resolves the branch by that name, so this proves nothing");
  assert.equal(checkPush(repo).length, 1, "the branch refs/heads/" + name + " passed MERGE-GATE");
});

test("only the tag a merge gate recorded under that name is a stamp", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  const full = "refs/gates/full/" + tree;
  git(repo, "update-ref", full, "HEAD");
  assert.match(checkPush(repo)[0] || "", new RegExp("No full gate passed on this exact tree \\w+ at functions/src/index\\.js:1\\. Fix: .*run-merge-gate\\.sh"));
  git(repo, "update-ref", full, git(repo, "rev-parse", stamp(repo, "design")));
  assert.equal(checkPush(repo).length, 1, "the stamp of a design gate under the full name passed");
  git(repo, "update-ref", "-d", full);
  assert.ok(gateStamp.write(repo, "refs/Gates/full/" + tree));
  assert.equal(checkPush(repo).length, 1, "a stamp written for refs/Gates passed as refs/gates");
  git(repo, "update-ref", "-d", "refs/Gates/full/" + tree);
  stamp(repo, "full");
  assert.deepEqual(checkPush(repo), []);
  assert.equal(git(repo, "rev-parse", full + "^{commit}"), git(repo, "rev-parse", "HEAD"), "the stamp does not lead to the gated commit");
  // The short stamps name the base too (refs/gates/<t0|t1|t2>/<tree>/<base>): the same tag under another base is no stamp.
  const [base, otherBase] = [git(repo, "rev-parse", "HEAD^1"), git(repo, "rev-parse", "HEAD^2")];
  const short = "refs/gates/t0/" + tree + "/" + base;
  const tag = gateStamp.write(repo, short);
  assert.equal(gateStamp.state(repo, short), "stamp");
  git(repo, "update-ref", "refs/gates/t0/" + tree + "/" + otherBase, tag);
  assert.equal(gateStamp.state(repo, "refs/gates/t0/" + tree + "/" + otherBase), "foreign");
  assert.equal(gateStamp.state(repo, "refs/gates/t1/" + tree + "/" + base), "none");
});

test("a merge gate row trusts no stamp: gate-stamp.js reads a recorded one as none, and write() still records", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  const ref = stamp(repo, "full");
  const tag = git(repo, "rev-parse", ref);
  const check = (env) => spawnSync("node", [here("lib", "gate-stamp.js"), "check", ref, tag], { cwd: repo, env: { ...process.env, ...env }, encoding: "utf8" }).status;
  assert.equal(check({}), 0, "the recorded stamp is no stamp outside the gate");
  assert.equal(check({ MERGE_GATE: "true" }), 1, "a merge gate row counted a stamp");
  assert.equal(check({ MERGE_GATE: "false" }), 0);
});

test("under MERGE_GATE=true a stamped merge is refused, and the refusal names no stamp as foreign", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  stamp(repo, "full");
  assert.deepEqual(checkPush(repo), []);
  process.env.MERGE_GATE = "true";
  t.after(() => delete process.env.MERGE_GATE);
  const [violation] = checkPush(repo);
  assert.match(violation || "", /No full gate passed on this exact tree \w+ at functions\/src\/index\.js:1\. Fix: /, "a merge gate row trusted the stamp");
});

test("a design-only merge needs only the design gate", () => {
  const repo = repoWithLane(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  assert.match(checkPush(repo)[0], /is T3 and needs the design gate: Screen, design system, strings or asset files changed \(.*BottomSheet\.swift\)\. No design or full gate passed/);
  stamp(repo, "design");
  assert.deepEqual(checkPush(repo), []);
});

// A replace ref is local state an agent can create. Every read that decides a landing's tree, ancestry or gate runs
// without it, so none of them can turn a real landing into another one.
function plainRepo(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "admission-replace-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
  const gitIn = (...args) => {
    const out = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(out.status, 0, args.join(" ") + ": " + out.stderr);
    return out.stdout;
  };
  gitIn("init", "-q", "-b", "main");
  fs.mkdirSync(path.join(dir, "sub"));
  fs.writeFileSync(path.join(dir, "sub", "a.txt"), "a\n");
  gitIn("add", "-A");
  gitIn("commit", "-q", "-m", "a");
  return { dir, env, git: gitIn };
}

test("headTree ignores a replace ref of HEAD", (t) => {
  const { dir, env, git: run } = plainRepo(t);
  const real = run("rev-parse", "HEAD^{tree}").trim();
  fs.writeFileSync(path.join(dir, "sub", "b.txt"), "b\n");
  run("add", "sub/b.txt");
  run("commit", "-q", "-m", "decoy");
  const decoy = run("rev-parse", "HEAD").trim();
  const decoyTree = run("rev-parse", "HEAD^{tree}").trim();
  run("reset", "-q", "--hard", "HEAD^");
  run("replace", "-f", "HEAD", decoy);
  assert.equal(run("rev-parse", "HEAD^{tree}").trim(), decoyTree, "the replace ref must steer a plain read here");
  assert.equal(headTree(dir, env).tree, real, "a replace ref swapped the tree the gate stamps");
});

test("the gate's changed-path read ignores a replace ref on the range's base", (t) => {
  const { dir, git: run } = plainRepo(t);
  const base = run("rev-parse", "HEAD").trim();
  fs.writeFileSync(path.join(dir, "sub", "b.txt"), "b\n");
  run("add", "sub/b.txt");
  run("commit", "-q", "-m", "b");
  const head = run("rev-parse", "HEAD").trim();
  assert.deepEqual(changedForGate(dir, base, head), ["sub/b.txt"]);
  run("checkout", "-q", "--orphan", "decoy");
  run("rm", "-qrf", ".");
  fs.mkdirSync(path.join(dir, "sub"), { recursive: true });
  fs.writeFileSync(path.join(dir, "sub", "c.txt"), "c\n");
  run("add", "sub/c.txt");
  run("commit", "-q", "-m", "decoy");
  const decoy = run("rev-parse", "HEAD").trim();
  run("checkout", "-q", "main");
  run("replace", "-f", base, decoy);
  const steered = spawnSync("git", ["diff", "--name-only", base, head], { cwd: dir, encoding: "utf8" }).stdout.split("\n").filter(Boolean).sort();
  assert.ok(steered.includes("sub/c.txt"), "the replace ref must steer a plain diff here: " + steered.join(","));
  assert.deepEqual(changedForGate(dir, base, head), ["sub/b.txt"], "a replace ref changed the gate's changed-path read");
});

test("a replace ref does not change the tree a gate record stamps", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  const realTree = git(repo, "rev-parse", "HEAD^{tree}");
  git(repo, "checkout", "-q", "-b", "decoy", "dev/build");
  put(repo, "functions/src/decoy.js", "decoy\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "decoy");
  const decoy = git(repo, "rev-parse", "HEAD");
  const decoyTree = git(repo, "rev-parse", "HEAD^{tree}");
  assert.notEqual(decoyTree, realTree, "the decoy must have a different tree");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "replace", "-f", "HEAD", decoy);
  assert.equal(git(repo, "rev-parse", "HEAD^{tree}"), decoyTree, "the replace ref must steer a plain git read here");
  assert.equal(recordStamp(repo, "full", git(repo, "rev-parse", "HEAD")), "refs/gates/full/" + realTree, "a replace ref moved the stamped tree");
});

test("a replace ref cannot turn a staged lane merge into a pull", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  const devbuild = git(repo, "rev-parse", "dev/build");
  const laneHead = git(repo, "rev-parse", "lane");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.equal(checkStaged(repo).length, 1, "the staged merge was not judged");
  git(repo, "replace", "--graft", devbuild, laneHead);
  assert.equal(spawnSync("git", ["merge-base", "--is-ancestor", laneHead, devbuild], { cwd: repo }).status, 0, "the graft must make git see the lane head under dev/build");
  const after = checkStaged(repo);
  assert.equal(after.length, 1, "a replace ref hid the staged merge as a pull");
  assert.match(after[0], /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate/);
});

test("a replace ref of HEAD cannot make the gate skip as another repo", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "checkout", "-q", "-b", "nogate", "dev/build");
  git(repo, "rm", "-q", "scripts/verify/merge-gate.js");
  git(repo, "commit", "-qm", "a tree without the gate");
  const decoy = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  git(repo, "replace", "-f", "HEAD", decoy);
  const violations = checkStaged(repo);
  assert.equal(violations.length, 1, "a replace ref made the gate read another repo and skip");
  assert.match(violations[0], /^MERGE-GATE: /);
});

// A non-delta record names its own base too, so one sized from a commit above the admission base cannot cover a row
// the wider range needs. A legacy record with no base keeps the old kind-only answer.
test("admission refuses a non-delta record whose own base is above the admission base", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "checkout", "-q", "lane");
  const base = git(repo, "rev-parse", "dev/build");
  put(repo, "functions/src/next.js", "next\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "next");
  const narrow = git(repo, "rev-parse", "HEAD");
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  assert.ok(gateStamp.write(repo, "refs/gates/full/" + tree, "HEAD", { base: narrow }), "no record written");
  assert.equal(gatePassed(repo, "full", tree, base), false, "a record gated from above the admission base landed");
  assert.ok(gateStamp.write(repo, "refs/gates/full/" + tree, "HEAD", { base }));
  assert.equal(gatePassed(repo, "full", tree, base), true);
  assert.ok(gateStamp.write(repo, "refs/gates/full/" + tree, "HEAD"));
  assert.equal(gatePassed(repo, "full", tree, base), true, "a legacy record with no base lost its answer");
});

// A grafts file or GIT_GRAFT_FILE rewrites commit parents, which the replace switch does not cover. The staged merge
// and the delta plan refuse instead of trusting their ancestry.
test("a grafts file or GIT_GRAFT_FILE refuses the staged merge", (t) => {
  const repo = repoWithLane(["functions/src/index.js"]);
  const devbuild = git(repo, "rev-parse", "dev/build");
  const laneHead = git(repo, "rev-parse", "lane");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.equal(checkStaged(repo).length, 1, "the staged merge was not judged");
  const grafts = path.join(repo, ".git", "info", "grafts");
  fs.mkdirSync(path.dirname(grafts), { recursive: true });
  fs.writeFileSync(grafts, devbuild + " " + laneHead + "\n");
  assert.match(checkStaged(repo)[0] || "", /rewrites commit parents, so the gate cannot trust ancestry/);
  fs.rmSync(grafts);
  assert.equal(checkStaged(repo).length, 1, "removing the grafts file did not restore the merge gate");
  const alt = path.join(repo, "graft-file");
  fs.writeFileSync(alt, devbuild + " " + laneHead + "\n");
  const saved = process.env.GIT_GRAFT_FILE;
  process.env.GIT_GRAFT_FILE = alt;
  t.after(() => { if (saved === undefined) delete process.env.GIT_GRAFT_FILE; else process.env.GIT_GRAFT_FILE = saved; });
  assert.match(checkStaged(repo)[0] || "", /GIT_GRAFT_FILE is set/);
});
