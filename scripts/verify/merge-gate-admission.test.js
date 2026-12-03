const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify } = require("./diff-risk");
const { checkStaged, checkPush, ACCEPTS } = require("./merge-gate");
const tool = require("./risk-tier");
const gateStamp = require("./lib/gate-stamp");
const { git, here, GATE, stamp, repoWithLane } = require("./lib/merge-gate-harness");

// The gate keeps its own ACCEPTS table so land-ff and raiseForDocs need no copy of the tier tool. Pin it to the tool's
// COVERS so the two cannot drift: an edit to one alone must go red here.
test("the gate's ACCEPTS table matches risk-tier.js COVERS for every kind", () => {
  assert.deepEqual(Object.keys(ACCEPTS).filter((kind) => kind !== "harness").sort(), Object.keys(tool.COVERS).sort());
  for (const kind of Object.keys(tool.COVERS)) assert.deepEqual(ACCEPTS[kind], tool.accepts(kind), kind);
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
