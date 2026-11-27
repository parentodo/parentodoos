// The attack receipt on every path that accepts or refuses a landing: pre-merge-commit, pre-commit during a merge,
// post-merge after a fast-forward, pre-push, the range check and verify-report as preflight calls it, judged by the
// tier and the floor of the tool the landing cannot change. Which receipt covers a landing and the proof on those paths
// are in review-receipt-attack-cover.test.js; recording, the proof and import in review-receipt-attack.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const fx = require("./review-receipt.fixture.js");
const { git, sh, run, commitFiles, receiptDir, checkRange, outputOf, gitEnv, attackRepo, runTool, recordAttack, forgeAttack, stampGate, mergeThroughHook, hooksPath, attackerOf, AUTHOR, REVIEWER } = fx;

const refused = (result, pattern) => {
  assert.notEqual(result.status, 0, "must be refused: " + outputOf(result));
  assert.match(outputOf(result), pattern);
};
const accepted = (result, pattern = /./) => {
  assert.equal(result.status, 0, outputOf(result));
  assert.match(outputOf(result), pattern);
};
const TIERS = { "server/": "T3", "*": "T1" };

// A lane with one commit off dev/build in an attackRepo, and dev/build checked out again, ready to take the lane.
// record: true records the attack receipt as an author does; false leaves the store empty for a test that forges one.
function lane(t, { files = { "docs/a.md": "a\n" }, tiers = TIERS, record = true, setup = null } = {}) {
  const { repo, base } = attackRepo(t, tiers, { setup });
  const head = commitFiles(repo, "lane work", files);
  if (record) accepted(recordAttack(repo, base + ".." + head));
  git(repo, "checkout", "-q", "dev/build");
  return { repo, base, head, file: path.join(receiptDir(repo), head + ".attack") };
}
const armed = (repo) => git(repo, "config", "core.hooksPath", hooksPath);

test("a T1 lane lands on its attack receipt through the merge hook, and the range check agrees", (t) => {
  const { repo, base, head } = lane(t);
  const merged = mergeThroughHook(repo, "lane");
  accepted(merged, new RegExp("APPROVE receipt " + base + " covers " + head + "\\.\\." + head + " \\(receipt " + head + "\\.attack; landing T1 docs by the tool at " + base.slice(0, 12) + "\\)"));
  assert.match(outputOf(merged), new RegExp("attack review of " + attackerOf(head) + " covers " + head + " \\(closing message, proof [0-9a-f]{12}\\)"));
  accepted(checkRange(repo, base + "..HEAD"), /all 1 landings/);
  accepted(run(repo, ["verify-report", git(repo, "rev-parse", "HEAD")]), /attack review of/);
});

test("an attack receipt on a T3 landing is refused by the merge hook, by a commit that ends the merge, and by the range check", (t) => {
  const { repo, base, head } = lane(t, { files: { "server/a.js": "a\n" }, record: false });
  forgeAttack(repo, base, head);
  stampGate(repo, "lane");
  const hook = mergeThroughHook(repo, "lane");
  refused(hook, new RegExp("ATTACK-TIER: " + base + "\\.\\.[0-9a-f]{40} is T3 \\(server: "));
  assert.equal(git(repo, "rev-parse", "HEAD"), base, "the merge must not be made");
  sh(repo, "merge", "--abort");
  assert.equal(sh(repo, "merge", "--no-ff", "--no-commit", "lane").status, 0);
  refused(sh(repo, "commit", "-m", "merge lane"), /ATTACK-TIER/);
  assert.equal(git(repo, "rev-parse", "HEAD"), base);
  accepted(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  refused(checkRange(repo, base + "..HEAD"), /ATTACK-TIER: .* is T3 /);
  refused(run(repo, ["verify-report", git(repo, "rev-parse", "HEAD")]), /ATTACK-TIER/);
});

test("an attack receipt on a T3 landing is refused after a fast-forward (post-merge) and at push", (t) => {
  const { repo, base, head } = lane(t, { files: { "server/a.js": "a\n" }, record: false });
  forgeAttack(repo, base, head);
  armed(repo);
  const forwarded = sh(repo, "merge", "--ff-only", "lane");
  assert.match(outputOf(forwarded), /ATTACK-TIER: .* is T3 [\s\S]*LANDING-RECEIPT/);
  const remote = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-attack-remote-"));
  t.after(() => fs.rmSync(remote, { recursive: true, force: true }));
  git(remote, "init", "-q", "--bare");
  git(repo, "push", "-q", "--no-verify", remote, base + ":refs/heads/dev/build");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "fetch", "-q", "origin");
  refused(sh(repo, "push", "origin", "dev/build"), /ATTACK-TIER[\s\S]*PUSH-RECEIPT/);
});

test("a lane recorded at T1 is refused when the landing takes its copy of a T3 file that dev/build changed", (t) => {
  const { repo, base, head } = lane(t, { setup: { "server/a.js": "old\n" } });
  commitFiles(repo, "dev/build fixes the server", { "server/a.js": "fixed\n" });
  const tip = git(repo, "rev-parse", "HEAD");
  assert.equal(sh(repo, "merge", "--no-ff", "--no-commit", "lane").status, 0);
  git(repo, "checkout", "lane", "--", "server/a.js");
  armed(repo);
  stampGate(repo, "lane");
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "write-tree"), "HEAD");
  refused(sh(repo, "commit", "-m", "merge lane"), new RegExp("ATTACK-TIER: " + tip + "\\.\\.[0-9a-f]{40} is T3 .*receipt " + head + "\\.attack was recorded on " + base + "\\.\\." + head, "s"));
  accepted(sh(repo, "commit", "--no-verify", "-m", "merge lane"));
  refused(checkRange(repo, tip + "..HEAD"), /ATTACK-TIER|adds content of its own|may not add content/);
});

test("with the answer of the tier stub every attack receipt is refused, at record and at every landing check", (t) => {
  const { repo, base, head } = lane(t, { tiers: { raw: "T3\\nunknown\\nreview tier tool not installed\\n" }, record: false });
  const stub = /ATTACK-TIER: .*T3 .*review tier tool not installed/;
  git(repo, "checkout", "-q", "lane");
  refused(recordAttack(repo, base + ".." + head), stub);
  forgeAttack(repo, base, head);
  git(repo, "checkout", "-q", "dev/build");
  refused(mergeThroughHook(repo, "lane"), stub);
  sh(repo, "merge", "--abort");
  accepted(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge lane", "lane"));
  refused(checkRange(repo, base + "..HEAD"), stub);
  refused(run(repo, ["verify-report", git(repo, "rev-parse", "HEAD")]), stub);
});

test("a lane that relaxes the judge in its own range cannot land on an attack receipt, whichever copy runs the hook", (t) => {
  const { repo, base } = attackRepo(t, TIERS);
  const relaxed = fs.readFileSync(path.join(repo, "scripts/review/lib/self-eligible.sh"), "utf8").replace("scripts/review/*|", "");
  const head = commitFiles(repo, "relax", { "scripts/review/lib/self-eligible.sh": relaxed, "scripts/review/lib/risk-tier.sh": fx.fakeTier({ "*": "T0" }), "server/a.js": "a\n" });
  refused(recordAttack(repo, base + ".." + head), /ATTACK-FLOOR: .*scripts\/review\/lib\/risk-tier\.sh/);
  forgeAttack(repo, base, head);
  git(repo, "checkout", "-q", "dev/build");
  stampGate(repo, "lane");
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane");
  refused(merged, /ATTACK-FLOOR: .*scripts\/review\/lib\/risk-tier\.sh/);
  sh(repo, "merge", "--abort");
  accepted(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge lane", "lane"));
  refused(runToolCheck(repo, base + "..HEAD"), /ATTACK-FLOOR: .*risk-tier\.sh.*judged by the tool at/s);
});
// The range check of the repo's own copy, which after the merge above is the relaxed one.
const runToolCheck = (repo, range) => spawnSync("bash", [path.join(repo, "scripts/review/check-review-receipts.sh"), range], { cwd: repo, encoding: "utf8", env: gitEnv() });

test("a working copy of lib/risk-tier.sh that prints T0 does not lower the tier: record and every acceptance path ask the tool at the base", (t) => {
  const { repo, base } = attackRepo(t, TIERS);
  const head = commitFiles(repo, "server change", { "server/a.js": "a\n" });
  const wrapper = path.join(repo, "scripts/review/lib/risk-tier.sh");
  const lowered = fx.fakeTier({ "*": "T0" });
  fs.writeFileSync(wrapper, lowered);
  accepted(runTool(repo, ["admit-attack", base, head]), /^T0\n/);
  const t3 = new RegExp("ATTACK-TIER: " + base + "\\.\\.[0-9a-f]{40} is T3 ");
  // record refuses a copy of the tool that is not dev/build's before it asks for a tier; the base judge says T3.
  refused(recordAttack(repo, base + ".." + head), /TOOL-STALE: .*is not local dev\/build's scripts\/review/);
  refused(runTool(repo, ["admit-attack"]), t3);
  forgeAttack(repo, base, head);
  git(repo, "checkout", "-q", "dev/build");
  stampGate(repo, "lane");
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  refused(sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane"), t3);
  sh(repo, "merge", "--abort");
  assert.match(outputOf(sh(repo, "merge", "--ff-only", "lane")), /ATTACK-TIER: .* is T3 [\s\S]*LANDING-RECEIPT/);
  refused(runToolCheck(repo, base + "..HEAD"), t3);
  const remote = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-attack-remote-"));
  t.after(() => fs.rmSync(remote, { recursive: true, force: true }));
  git(remote, "init", "-q", "--bare");
  git(repo, "push", "-q", "--no-verify", remote, base + ":refs/heads/dev/build");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "fetch", "-q", "origin");
  refused(sh(repo, "push", "origin", "dev/build"), /ATTACK-TIER[\s\S]*PUSH-RECEIPT/);
  assert.equal(fs.readFileSync(wrapper, "utf8"), lowered, "every check ran with the lowered working copy in place");
});

test("a landing whose first parent holds a tool from before the attack judge refuses an attack receipt", (t) => {
  const { repo, base } = attackRepo(t, null, { tool: fx.oldTool(t, "087012464adbcefb7c9bed156a2c6103e5f87152") });
  const head = commitFiles(repo, "lane work", { "docs/a.md": "a\n" });
  forgeAttack(repo, base, head, { attack: { prompt: run(repo, ["prereview-brief", "--head", head]).stdout } });
  git(repo, "checkout", "-q", "dev/build");
  refused(mergeThroughHook(repo, "lane"), /ATTACK-JUDGE: the tool at [0-9a-f]{12} cannot judge/);
  sh(repo, "merge", "--abort");
  const oldCopy = sh(repo, "-c", "core.hooksPath=scripts/build/git-hooks", "merge", "--no-ff", "-m", "merge lane", "lane");
  refused(oldCopy, /no receipt for/);
});

test("a fast-forward of small commits is judged on the whole range of the receipt", (t) => {
  const { repo, base } = attackRepo(t, { "*": "T1", maxFiles: 2 });
  commitFiles(repo, "one", { "tools/a.sh": "a\n" });
  commitFiles(repo, "two", { "tools/b.sh": "b\n" });
  const head = commitFiles(repo, "three", { "tools/c.sh": "c\n" });
  refused(recordAttack(repo, base + ".." + head), /ATTACK-TIER/);
  forgeAttack(repo, base, head);
  git(repo, "checkout", "-q", "dev/build");
  armed(repo);
  assert.match(outputOf(sh(repo, "merge", "--ff-only", "lane")), /ATTACK-TIER[\s\S]*LANDING-RECEIPT/);
  refused(checkRange(repo, base + "..HEAD"), new RegExp("ATTACK-TIER: " + base + "\\.\\." + head + " is T3"));
});

test("a tier tool that got stricter on dev/build refuses the landing, and an independent APPROVE at the lane head repairs it", (t) => {
  const { repo, base, head } = lane(t, { files: { "tools/a.sh": "a\n" } });
  const tip = commitFiles(repo, "stricter tier tool", { "scripts/review/lib/risk-tier.sh": fx.fakeTier({ "tools/": "T3", "*": "T1" }) });
  stampGate(repo, "lane");
  refused(mergeThroughHook(repo, "lane"), new RegExp("ATTACK-TIER: " + tip + "\\.\\.[0-9a-f]{40} is T3 "));
  sh(repo, "merge", "--abort");
  accepted(sh(repo, "merge", "--no-verify", "--no-ff", "-m", "merge lane", "lane"));
  refused(checkRange(repo, tip + "..HEAD"), /ATTACK-TIER/);
  fx.stampReport(repo, head);
  accepted(runTool(repo, ["record", "--allow-non-head", "--range", base + ".." + head, "--reviewer", REVIEWER, "--author", AUTHOR, "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--evidence", fx.laneReport(repo, head)]));
  accepted(checkRange(repo, tip + "..HEAD"), /all 1 landings/);
});
