"use strict";
// scripts/review/lib/risk-tier.sh: risk_tier and risk_plan judge a range with the BASE commit's copy of the tier tool,
// always exit 0, and answer T3 unknown whenever they cannot judge.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { TOOL, LIB, gitEnv, scratch, toolFiles, runTool, runLib, fields } = require("../verify/risk-tier.fixture.js");

const LIB_DIR = path.dirname(LIB);
const UNKNOWN = /^T3\nunknown\n[^\n]+\n$/;

test("a lane that edits the tier tool to call scripts T0 is still judged T3 by the base copy", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "scripts/build/push.sh": "echo push\n" });
  const source = fs.readFileSync(TOOL, "utf8");
  const lowered = source.replace(/row\("gate",([^\n]*)"T3", "gate", "full", "independent"/, 'row("gate",$1"T0", "docs", "t0", "self"');
  assert.notEqual(lowered, source, "the gate row was found and lowered");
  const lane = repo.commit({ "scripts/verify/risk-tier.js": lowered, "scripts/build/push.sh": "echo more\n" });

  const own = fields(runTool(repo.dir, ["--plan", base, lane], repo.dir + "/scripts/verify/risk-tier.js").stdout);
  assert.deepEqual([own.TIER, own.GATE, own.RECEIPT], [["T0"], ["t0"], ["self"]], "the lane's own copy would let it through");

  const plan = runLib(repo.dir, "risk_plan", [base, lane]);
  assert.equal(plan.status, 0, plan.stderr);
  const got = fields(plan.stdout);
  assert.deepEqual([got.TIER, got.TOKENS, got.GATE, got.ACCEPTS, got.RECEIPT], [["T3"], ["gate"], ["full"], ["full,calendar"], ["independent"]]);
  assert.match(runLib(repo.dir, "risk_tier", [base, lane]).stdout, /^T3\ngate\n[^\n]+\n$/);
});

test("a base with no tier tool gives T3 unknown", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const head = repo.commit({ ...toolFiles(), "docs/a.md": "b\n" });
  const tier = runLib(repo.dir, "risk_tier", [base, head]);
  assert.equal(tier.status, 0, tier.stderr);
  assert.match(tier.stdout, UNKNOWN);
  assert.match(tier.stdout, /no tier tool/);
  const plan = fields(runLib(repo.dir, "risk_plan", [base, head]).stdout);
  assert.deepEqual([plan.TIER, plan.TOKENS, plan.GATE, plan.ACCEPTS, plan.RECEIPT], [["T3"], ["unknown"], ["full"], ["full"], ["independent"]]);
});

test("risk_tier prints exactly three lines for docs, tests, an empty range and a base that is not an ancestor", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "docs/a.md": "a\n", "functions/test/a.test.js": "test\n" });
  const docs = repo.commit({ "docs/a.md": "b\n" });
  const tests = repo.commit({ "functions/test/a.test.js": "test 2\n" });
  repo.git("checkout", "-q", "-b", "side", base);
  const side = repo.commit({ "docs/c.md": "c\n" });
  assert.match(runLib(repo.dir, "risk_tier", [base, docs]).stdout, /^T0\ndocs\n[^\n]+\n$/);
  assert.match(runLib(repo.dir, "risk_tier", [base, tests]).stdout, /^T1\ndocs,tests\n[^\n]+\n$/);
  assert.match(runLib(repo.dir, "risk_tier", [docs, tests]).stdout, /^T1\ntests\n[^\n]+\n$/);
  assert.match(runLib(repo.dir, "risk_tier", [base, base]).stdout, /^T0\n\n[^\n]+\n$/);
  const apart = runLib(repo.dir, "risk_tier", [tests, side]);
  assert.equal(apart.status, 0);
  assert.match(apart.stdout, UNKNOWN);
});

test("any failure is T3 unknown with exit 0: a bad revision, no arguments, a base tool that throws or prints another tier", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a.md": "b\n" });
  const broken = repo.commit({ "scripts/verify/risk-tier.js": "throw new Error('boom');\n" });
  const lying = repo.commit({ "scripts/verify/risk-tier.js": "console.log('TIER=T9\\nTOKENS=docs\\nREASON=x');\n" });
  const quiet = repo.commit({ "scripts/verify/risk-tier.js": "" });
  const after = repo.commit({ "docs/a.md": "c\n" });
  for (const args of [["no-such-rev", head], [base, "no-such-rev"], [], [base], ["--upload-pack=x", head], [broken, after], [lying, after], [quiet, after]]) {
    for (const fn of ["risk_tier", "risk_plan"]) {
      const result = runLib(repo.dir, fn, args);
      assert.equal(result.status, 0, fn + " " + args.join(" ") + ": " + result.stderr);
      const tier = fn === "risk_tier" ? result.stdout : runLib(repo.dir, "risk_tier", args).stdout;
      assert.match(tier, UNKNOWN, fn + " " + args.join(" "));
      if (fn === "risk_plan") assert.deepEqual(fields(result.stdout).GATE, ["full"]);
    }
  }
});

test("sourcing keeps the caller's EXIT trap and leaves no temp folder behind", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a.md": "b\n" });
  const tmp = fs.mkdtempSync(repo.dir + "/tmp-");
  const script = 'set -euo pipefail; trap "echo caller-trap" EXIT; source "$1"; risk_tier "$2" "$3" >/dev/null; risk_plan "$2" "$3" >/dev/null; echo done';
  const result = spawnSync("bash", ["-c", script, "caller", LIB, base, head], { cwd: repo.dir, env: { ...gitEnv(), TMPDIR: tmp }, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "done\ncaller-trap\n");
  assert.deepEqual(fs.readdirSync(tmp), []);
});

test("run as a program it prints the same plan and tier", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a.md": "b\n" });
  const program = (...args) => spawnSync("bash", [LIB, ...args], { cwd: repo.dir, env: gitEnv(), encoding: "utf8" });
  assert.equal(program("plan", base, head).stdout, runLib(repo.dir, "risk_plan", [base, head]).stdout);
  assert.equal(program("tier", base, head).stdout, "T0\ndocs\n" + fields(program("plan", base, head).stdout).REASON[0] + "\n");
  assert.equal(program("bogus").status, 2);
});

// Sources self-eligible.sh from libDir the way review-receipt.sh does and calls one of its functions.
function ask(cwd, libDir, ...call) {
  return spawnSync("bash", ["-c", 'set -euo pipefail; SPLIT_CHECK=/nonexistent; source "$1/self-eligible.sh"; shift; "$@" || { printf "%s\n" "$SELF_REASON"; exit 1; }', "floor-test", libDir, ...call], { cwd, env: gitEnv(), encoding: "utf8" });
}

test("a base from before the tier tool gives no self receipt: no other copy of the tool judges for it", (t) => {
  const repo = scratch(t);
  const old = repo.commit({ "docs/a.md": "a\n" });
  const docs = repo.commit({ "docs/a.md": "b\n" });
  assert.deepEqual(fields(runLib(repo.dir, "risk_plan", [old, docs]).stdout).TOKENS, ["unknown"]);
  const refused = ask(repo.dir, LIB_DIR, "self_eligible", old, docs);
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stdout, /^independent receipt is required: \w+\.\.\w+ cannot be judged, because its base holds no tier tool that gives a verdict \(scripts\/verify\/risk-tier\.js\)/);
  assert.equal(ask(repo.dir, LIB_DIR, "receipt_floor", old, docs).stdout, "independent\n");
  const prog = spawnSync("bash", [LIB, "landing-plan", old, docs], { cwd: repo.dir, env: gitEnv(), encoding: "utf8" });
  assert.equal(prog.status, 2, "the mode that fell back to the checker's own tool is gone");
});

test("a lowered copy of lib/risk-tier.sh beside self-eligible.sh does not lower the receipt floor", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "scripts/build/push.sh": "echo push\n" });
  const lane = repo.commit({ "scripts/build/push.sh": "echo more\n" });
  const lib = fs.mkdtempSync(path.join(os.tmpdir(), "lowered-lib-"));
  t.after(() => fs.rmSync(lib, { recursive: true, force: true }));
  fs.copyFileSync(path.join(LIB_DIR, "self-eligible.sh"), path.join(lib, "self-eligible.sh"));
  const self = "printf 'TIER=T0\\nTOKENS=docs\\nREASON=Only docs changed.\\nGATE=t0\\nACCEPTS=t0\\nRECEIPT=self\\n'";
  fs.writeFileSync(path.join(lib, "risk-tier.sh"), ["risk_plan() { " + self + "; }", "landing_plan() { risk_plan; }", "risk_tier() { printf 'T0\\ndocs\\nx\\n'; }", ""].join("\n"));
  const refused = ask(repo.dir, lib, "self_eligible", base, lane);
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stdout, /scripts\/build\/push\.sh \(gate, hook, check or tool code\)/);
  assert.equal(ask(repo.dir, lib, "receipt_floor", base, lane).stdout, "independent\n");
});

// The receipt rule (lib/self-eligible.sh) has no path list of its own: the base's tool says what a self receipt covers.
test("self_eligible and receipt_floor take the receipt floor from the base copy of the tier tool", (t) => {
  const repo = scratch(t);
  const source = fs.readFileSync(TOOL, "utf8");
  const strict = source.replace('row("docs", /^docs\\//, "T0", "docs", "t0", "self"', 'row("docs", /^docs\\//, "T0", "docs", "t0", "independent"');
  assert.notEqual(strict, source, "the docs row was found and raised");
  const base = repo.commit({ "scripts/verify/risk-tier.js": strict, "docs/a.md": "a\n" });
  const lane = repo.commit({ "scripts/verify/risk-tier.js": source, "docs/a.md": "b\n" });
  const docs = repo.commit({ "docs/a.md": "c\n" });
  const refused = ask(repo.dir, LIB_DIR, "self_eligible", base, lane);
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stdout, /^independent receipt is required: \w+\.\.\w+ changes files that are not docs or tests:\n  docs\/a\.md \(docs\)\n  scripts\/verify\/risk-tier\.js \(gate, hook, check or tool code\)$/m);
  assert.equal(ask(repo.dir, LIB_DIR, "receipt_floor", base, lane).stdout, "independent\n");
  assert.equal(ask(repo.dir, LIB_DIR, "self_eligible", lane, docs).status, 0, "the next base holds the usual rules");
  assert.equal(ask(repo.dir, LIB_DIR, "receipt_floor", lane, docs).stdout, "self\n");
  const empty = ask(repo.dir, LIB_DIR, "self_eligible", docs, docs);
  assert.match(empty.stdout, /changes no files, so there is nothing a self receipt can cover/);
});

test("a replace ref on the base copy of the tool does not change the verdict", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ ...toolFiles(), "scripts/build/push.sh": "echo push\n" });
  const lane = repo.commit({ "scripts/build/push.sh": "echo more\n" });
  const real = repo.git("rev-parse", base + ":scripts/verify/risk-tier.js").trim();
  const fake = spawnSync("git", ["hash-object", "-w", "--stdin"], { cwd: repo.dir, env: gitEnv(), encoding: "utf8", input: "console.log('TIER=T0\\nTOKENS=docs\\nREASON=x\\nGATE=t0\\nACCEPTS=t0\\nRECEIPT=self');\n" }).stdout.trim();
  repo.git("replace", "-f", real, fake);
  assert.deepEqual(fields(runLib(repo.dir, "risk_plan", [base, lane]).stdout).TIER, ["T3"]);
  assert.equal(ask(repo.dir, LIB_DIR, "receipt_floor", base, lane).stdout, "independent\n");
});
