"use strict";
// The tier tool (scripts/verify/risk-tier.js): the rule table on single paths, the git boundary in scratch repos, the
// plan lines, and the T2 proof on a fixture list (T2_PATHS itself is empty).
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { TOOL, git, gitEnv, scratch, runTool, fields, change } = require("./risk-tier.fixture.js");
const tool = require("./risk-tier.js");

const one = (status, file, facts) => tool.judge([change(status, file)], facts);
const shape = (v) => [v.tier, v.tokens.join(","), v.gate, v.receipt];

test("parentodo-ios/AGENTS.md has two tokens, ios and policy, and is T3", () => {
  assert.deepEqual(shape(one("M", "parentodo-ios/AGENTS.md")), ["T3", "ios,policy", "full", "independent"]);
});

test("every row that takes a parentodo-ios path is T3 with the ios token", () => {
  for (const file of ["parentodo-ios/project.yml", "parentodo-ios/ParentodoTests/FooTests.swift", "parentodo-ios/scripts/x.test.js", "parentodo-ios/Parentodo/Sources/Views/A.swift", "parentodo-ios/docs/a.md", "parentodo-ios/.claude/x"]) {
    const v = one("M", file);
    assert.equal(v.tier, "T3", file);
    assert.ok(v.tokens.includes("ios"), file);
  }
});

test("docs are T0 with a self receipt, and policy docs are T3", () => {
  assert.deepEqual(shape(one("M", "docs/policies/x.md")), ["T0", "docs", "t0", "self"]);
  assert.deepEqual(shape(one("D", "docs/policies/x.md")), ["T0", "docs", "t0", "self"]);
  for (const file of ["docs/agents/domain.md", "docs/.obsidian/app.json", "docs/x/skills/a.md", "docs/hooks/a.sh", "docs/AGENTS.md", "CLAUDE.md", "README.md", "GLOSSARY.md", ".claude/settings.json", ".agents/skills/a/SKILL.md"]) {
    assert.deepEqual(shape(one("M", file)).slice(0, 2).concat(one("M", file).receipt), ["T3", "policy", "independent"], file);
  }
});

test("Figma notes keep the design gate and the self receipt", () => {
  assert.deepEqual(shape(one("M", "docs/figma-sync/home.md")), ["T3", "docs", "design", "self"]);
});

test("a deleted test is T3 and needs an independent receipt", () => {
  const free = { free: new Set(["scripts/verify/a.test.js"]) };
  assert.deepEqual(shape(one("D", "scripts/verify/a.test.js", free)), ["T3", "tests", "full", "independent"]);
  assert.deepEqual(shape(one("D", "functions/test/a.test.js")), ["T3", "tests", "full", "independent"]);
  assert.deepEqual(shape(one("D", "parentodo-ios/ParentodoUITests/FlowUITests.swift")), ["T3", "ios", "full", "independent"]);
  assert.deepEqual(shape(one("D", "parentodo-ios/ParentodoTests/RenderTests/ATests.swift")), ["T3", "ios", "design", "independent"]);
});

test("iOS tests are T3 with a self receipt; design tests take the design gate", () => {
  assert.deepEqual(shape(one("M", "parentodo-ios/ParentodoTests/FooTests.swift")), ["T3", "ios", "full", "self"]);
  assert.deepEqual(shape(one("A", "parentodo-ios/ParentodoTests/RenderTests/ATests.swift")), ["T3", "ios", "design", "self"]);
  assert.deepEqual(shape(one("M", "parentodo-ios/ParentodoTests/DSButtonTests.swift")), ["T3", "ios", "design", "self"]);
});

test("functions tests: a unit test is T1; a helper, a fixture and an integration test are T3", () => {
  assert.deepEqual(shape(one("M", "functions/test/shift.test.js")), ["T1", "tests", "t1", "self"]);
  assert.deepEqual(shape(one("M", "functions/test/helpers/emulator.js")), ["T3", "tests", "full", "self"]);
  assert.deepEqual(shape(one("M", "functions/test/fixtures/graph.json")), ["T3", "tests", "full", "self"]);
  assert.deepEqual(shape(one("M", "functions/test/sync.integration.test.js")), ["T3", "tests", "full", "self"]);
});

test("a script test is T1 only when it is known that no other file names it", () => {
  const file = "scripts/verify/merge-gate.test.js";
  assert.deepEqual(shape(one("M", file, { free: new Set([file]) })), ["T1", "tests", "t1", "self"]);
  assert.deepEqual(shape(one("M", file, { free: new Set() })), ["T3", "tests", "full", "self"]);
  assert.deepEqual(shape(one("M", file)), ["T3", "tests", "full", "self"], "no facts means named");
});

test("gate, server, config and unknown paths are T3 with an independent receipt", () => {
  const cases = { "scripts/verify/run-checks.sh": "gate", "scripts/build/git-hooks/pre-push": "gate", ".githooks/pre-commit": "gate", "functions/tools/x.js": "gate", "functions/src/todos.js": "server", "functions/index.js": "server", "firestore.rules": "server", "firestore.indexes.json": "server", "firebase.json": "server", "package.json": "config", "functions/package-lock.json": "config", "Makefile": "config", "tools/x.py": "unknown", "parentodo-web/public/index.html": "web" };
  for (const [file, token] of Object.entries(cases)) assert.deepEqual(shape(one("M", file)), ["T3", token, "full", "independent"], file);
  assert.deepEqual(shape(one("M", "tokens/tokens.json")), ["T3", "config", "design", "independent"]);
});

// The track of a range: A for product work, B for the harness, MIXED when the paths disagree or one is unknown.
const trackOf = (file) => tool.trackOf(file);
const tracks = (changes) => tool.judge(changes).track;

test("a range's track is A, B or MIXED from the rule each path matches", () => {
  assert.equal(tracks([]), "A", "an empty range is a product change");
  for (const file of ["functions/src/x.js", "functions/test/x.test.js", "parentodo-ios/Parentodo/Sources/Views/A.swift", "parentodo-ios/ParentodoTests/FooTests.swift", "docs/plans/x.md", "tokens/tokens.json", "parentodo-web/public/index.html", "functions/package.json", "project.yml", ".firebaserc"]) {
    assert.equal(trackOf(file), "A", file);
  }
  for (const file of ["scripts/verify/run-checks.sh", "functions/tools/x.js", "docs/policies/operations/x.md", "docs/agents/domain.md", "Makefile", "package.json", "AGENTS.md", ".github/workflows/x.yml", "scripts/verify/free.test.js", "parentodo-ios/scripts/x.test.js"]) {
    assert.equal(trackOf(file), "B", file);
  }
  assert.ok(one("M", "parentodo-ios/scripts/x.test.js").tokens.includes("gate"), "app script tooling carries the gate token");
  assert.equal(trackOf("misc/x.py"), "MIXED", "a path no rule knows");
  assert.equal(tracks([change("M", "vendor/sub", "160000", "160000")]), "MIXED", "a gitlink");
  assert.equal(tracks([change("M", "docs/plans/x.md"), change("M", "parentodo-ios/Parentodo/Sources/Views/A.swift")]), "A");
  assert.equal(tracks([change("M", "scripts/verify/run-checks.sh"), change("M", "docs/policies/x.md")]), "B");
  assert.equal(tracks([change("M", "docs/plans/x.md"), change("M", "scripts/verify/run-checks.sh")]), "MIXED", "A and B in one range");
  assert.equal(tracks([change("M", "docs/plans/x.md"), change("M", "misc/x.py")]), "MIXED", "an unknown path is MIXED");
  assert.equal(tracks([change("D", "scripts/verify/a.test.js", "100644", "000000")]), "B", "a deleted script test is harness");
  assert.equal(tracks([change("D", "parentodo-ios/ParentodoTests/A.swift", "100644", "000000")]), "A", "a deleted app test is product");
});

test("trackOf is one synthetic modified change, and --plan prints TRACK right after TOKENS", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a.md": "b\n", "scripts/x.sh": "echo\n" });
  const lines = runTool(repo.dir, ["--plan", base, head]).stdout.split("\n");
  const at = (prefix) => lines.findIndex((line) => line.startsWith(prefix));
  assert.equal(lines[0].startsWith("TIER="), true);
  assert.equal(at("TRACK="), at("TOKENS=") + 1, "TRACK follows TOKENS");
  assert.equal(at("TRACK="), at("REASON=") - 1, "and comes before REASON");
  assert.equal(lines[at("TRACK=")], "TRACK=MIXED");
  assert.equal(lines[at("REASON=") - 2], "TOKENS=docs,gate");
  assert.deepEqual(fields(runTool(repo.dir, ["--paths", "docs/a.md"]).stdout).TRACK, ["A"]);
  assert.deepEqual(fields(runTool(repo.dir, ["--paths", "scripts/x.sh"]).stdout).TRACK, ["B"]);
  assert.deepEqual(fields(runTool(repo.dir, ["--plan", "no-such-rev", head]).stdout).TRACK, ["MIXED"], "a range it cannot judge is MIXED");
});

test("a range takes the highest tier, sorted tokens, the joined gate and the highest receipt", () => {
  const unit = change("M", "functions/test/a.test.js");
  const docs = change("M", "docs/a.md");
  const screen = change("M", "parentodo-ios/Parentodo/Sources/Views/A.swift");
  assert.deepEqual(shape(tool.judge([])), ["T0", "", "t0", "self"]);
  assert.deepEqual(shape(tool.judge([unit, docs])), ["T1", "docs,tests", "t1", "self"]);
  assert.deepEqual(shape(tool.judge([docs, screen])), ["T3", "docs,ios", "design", "independent"], "docs ride with a design gate, as before");
  assert.deepEqual(shape(tool.judge([unit, screen])), ["T3", "ios,tests", "full", "independent"], "the design rows run no functions test");
  assert.deepEqual(shape(tool.judge([docs, change("M", "scripts/x.sh")])), ["T3", "docs,gate", "full", "independent"]);
  const v = tool.judge([docs, unit]);
  assert.deepEqual(v.hits, [{ path: "docs/a.md", rule: "docs" }, { path: "functions/test/a.test.js", rule: "fn-unit-test" }]);
  assert.match(v.reason, /^[^\n]+\.$/);
});

test("COVERS: a calendar stamp covers every gate and only it covers calendar, and ACCEPTS is its inverse", () => {
  assert.deepEqual(tool.COVERS, { calendar: ["calendar", "full", "design", "t2", "t1", "t0"], full: ["full", "design", "t2", "t1", "t0"], design: ["design"], t2: ["t2", "t1", "t0"], t1: ["t1", "t0"], t0: ["t0"] });
  assert.deepEqual(Object.fromEntries(["t0", "t1", "t2", "design", "full", "calendar"].map((gate) => [gate, tool.accepts(gate).join(",")])), { t0: "t0,t1,t2,full,calendar", t1: "t1,t2,full,calendar", t2: "t2,full,calendar", design: "design,full,calendar", full: "full,calendar", calendar: "calendar" });
});

test("changesOf: a submodule link is T3 unknown when it comes and when it goes", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const linked = repo.commit({ "docs/vendor": { gitlink: base } });
  const gone = repo.commit({ "docs/vendor": null });
  const judged = () => {
    for (const [from, to] of [[base, linked], [linked, gone]]) {
      assert.deepEqual(shape(tool.judge(tool.changesOf(from, to, repo.dir))), ["T3", "unknown", "full", "independent"]);
    }
  };
  judged();
  repo.git("config", "diff.ignoreSubmodules", "all");
  judged();
});

test("changesOf: a rename is a delete and an add, and a base that is not an ancestor gives null", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "scripts/a.test.js": "test\n" });
  const moved = repo.commit({ "scripts/a.test.js": null, "scripts/b.test.js": "test\n" });
  assert.deepEqual(tool.changesOf(base, moved, repo.dir).map((c) => c.status + " " + c.path), ["D scripts/a.test.js", "A scripts/b.test.js"]);
  repo.git("checkout", "-q", "-b", "side", base);
  const side = repo.commit({ "docs/b.md": "b\n" });
  assert.equal(tool.changesOf(moved, side, repo.dir), null);
});

test("--tier prints three lines: T3 unknown for a base that is not an ancestor, a blank token line for an empty range", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const main = repo.commit({ "docs/b.md": "b\n" });
  repo.git("checkout", "-q", "-b", "side", base);
  const side = repo.commit({ "docs/c.md": "c\n" });
  const apart = runTool(repo.dir, ["--tier", main, side]);
  assert.equal(apart.status, 0);
  assert.match(apart.stdout, /^T3\nunknown\n[^\n]+\n$/);
  assert.match(runTool(repo.dir, ["--tier", base, base]).stdout, /^T0\n\n[^\n]+\n$/);
  assert.match(runTool(repo.dir, ["--tier", base, main]).stdout, /^T0\ndocs\n[^\n]+\n$/);
  assert.match(runTool(repo.dir, ["--tier", "no-such-rev", main]).stdout, /^T3\nunknown\n[^\n]+\n$/);
});

test("a script test that another file loads is T3; a deps listing, docs and other tests do not count as naming it", (t) => {
  const repo = scratch(t);
  const base = repo.commit({
    "scripts/verify/loaded.test.js": "test\n",
    "scripts/verify/free.test.js": "test\n",
    "scripts/verify/run-all.sh": "node --test scripts/verify/loaded.test.js\n",
    "scripts/verify/script-test-deps.txt": "scripts/verify/free.test.js: scripts/verify/free.js\n",
    "scripts/verify/script-test-gate-only.txt": "scripts/verify/free.test.js\n",
    "scripts/verify/functions-test-deps.txt": "scripts/verify/free.test.js\n",
    "scripts/verify/other.test.js": "require('./free.test.js');\n",
    "docs/testing.md": "Run scripts/verify/free.test.js by hand.\n",
  });
  const head = repo.commit({ "scripts/verify/loaded.test.js": "test 2\n", "scripts/verify/free.test.js": "test 2\n" });
  const changes = tool.changesOf(base, head, repo.dir);
  assert.deepEqual([...tool.factsFor(head, changes, repo.dir).free], ["scripts/verify/free.test.js"]);
  const plan = fields(runTool(repo.dir, ["--plan", base, head]).stdout);
  assert.deepEqual([plan.TIER, plan.TOKENS, plan.RECEIPT], [["T3"], ["tests"], ["self"]]);
  const listed = fields(runTool(repo.dir, ["--paths", "scripts/verify/free.test.js", "docs/testing.md"]).stdout);
  assert.deepEqual([listed.TIER, listed.TOKENS, listed.GATE, listed.STEP], [["T1"], ["docs,tests"], ["t1"], undefined], "--paths judges the list at HEAD and prints no rows");
  assert.deepEqual(plan.HIT, ["scripts/verify/free.test.js script-test", "scripts/verify/loaded.test.js script-test-named"]);
});

test("--plan: a T1 range gates as full until the base has the script-test selector; then it prints the t1 rows", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "scripts/verify/a.test.js": "test\n", "docs/a.md": "a\n" });
  const tests = repo.commit({ "scripts/verify/a.test.js": "test 2\n" });
  const before = fields(runTool(repo.dir, ["--plan", base, tests]).stdout);
  assert.deepEqual([before.TIER, before.GATE, before.ACCEPTS, before.RECEIPT, before.STEP], [["T1"], ["full"], ["full,calendar"], ["self"], undefined]);
  repo.git("checkout", "-q", "-b", "docs", base);
  const docs = repo.commit({ "docs/a.md": "b\n" });
  const row = fields(runTool(repo.dir, ["--plan", base, docs]).stdout);
  assert.deepEqual([row.TIER, row.GATE, row.ACCEPTS, row.STEP], [["T0"], ["t0"], ["t0,t1,t2,full,calendar"], ["PARENTODO_GATE_ROW=1 scripts/verify/run-checks.sh --all"]]);

  repo.git("checkout", "-q", "main");
  const flagless = repo.commit({ "scripts/verify/script-test-deps.js": "// the selector, before it can run tests\n" });
  const early = fields(runTool(repo.dir, ["--plan", flagless, repo.commit({ "scripts/verify/a.test.js": "test 2b\n" })]).stdout);
  assert.deepEqual([early.GATE, early.STEP], [["full"], undefined], "a selector without the --gate flag cannot run the row");
  const landed = repo.commit({ "scripts/verify/script-test-deps.js": '// selector\nif (argv.includes("--gate")) run();\n' });
  const next = repo.commit({ "scripts/verify/a.test.js": "test 3\n" });
  const after = fields(runTool(repo.dir, ["--plan", landed, next]).stdout);
  assert.deepEqual([after.TIER, after.GATE, after.ACCEPTS, after.RECEIPT], [["T1"], ["t1"], ["t1,t2,full,calendar"], ["self"]]);
  assert.equal(after.STEP.length, 2);
  assert.equal(after.STEP[0], "PARENTODO_GATE_ROW=1 scripts/verify/run-checks.sh --all");
  assert.ok(after.STEP[1].includes("--base " + landed), "the range-dependent row carries the base sha: " + after.STEP[1]);
});

test("the tool is one file: a copy alone in an empty folder gives the same plan", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a.md": "b\n", "scripts/x.sh": "echo\n" });
  const alone = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "risk-tier-alone-")));
  t.after(() => fs.rmSync(alone, { recursive: true, force: true }));
  fs.copyFileSync(TOOL, path.join(alone, "copy.js"));
  const copy = runTool(repo.dir, ["--plan", base, head], path.join(alone, "copy.js"));
  assert.equal(copy.status, 0, copy.stderr);
  assert.equal(copy.stdout, runTool(repo.dir, ["--plan", base, head]).stdout);
  assert.deepEqual(fields(copy.stdout).TIER, ["T3"]);
  const loads = [...fs.readFileSync(TOOL, "utf8").matchAll(/require\(\s*["']([^"']+)["']\s*\)/g)].map((m) => m[1]);
  assert.deepEqual(loads.filter((name) => !name.startsWith("node:")), []);
});

test("T2_PATHS is empty and frozen, so no range is T2 today", () => {
  assert.deepEqual(tool.T2_PATHS, []);
  assert.ok(Object.isFrozen(tool.T2_PATHS));
  assert.deepEqual(shape(one("M", "scripts/tools/report.js")), ["T3", "gate", "full", "independent"]);
  assert.deepEqual(shape(one("M", "scripts/tools/report.js", { t2: new Set(["scripts/tools/report.js"]) })), ["T2", "scripts", "t2", "attack"]);
});

const T2_LIST = ["scripts/tools/reports/*.js"];
const t2Repo = (t, extra) => {
  const repo = scratch(t);
  return { repo, rev: repo.commit({ "scripts/tools/reports/weekly.js": "print()\n", "scripts/tools/reports/monthly.js": "print()\n", "scripts/tools/reports/weekly.test.js": "require('./weekly');\n", "docs/reports.md": "node scripts/tools/reports/weekly.js\n", ...extra }) };
};

test("--prove-t2 passes when only tests and docs name the members", (t) => {
  const { repo, rev } = t2Repo(t, {});
  assert.deepEqual(tool.proveT2(rev, T2_LIST, repo.dir), { members: ["scripts/tools/reports/monthly.js", "scripts/tools/reports/weekly.js"], problems: [] });
  const cli = runTool(repo.dir, ["--prove-t2", rev]);
  assert.equal(cli.status, 0, cli.stderr);
});

test("--prove-t2 fails when a non-test file names a member's stem without the extension", (t) => {
  const { repo, rev } = t2Repo(t, { "scripts/verify/gate.js": 'require("../tools/reports/weekly");\n' });
  const { problems } = tool.proveT2(rev, T2_LIST, repo.dir);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /scripts\/verify\/gate\.js names scripts\/tools\/reports\/weekly\.js/);
});

test("--prove-t2 fails when one member names another", (t) => {
  const { repo, rev } = t2Repo(t, { "scripts/tools/reports/monthly.js": 'require("./weekly");\n' });
  const { problems } = tool.proveT2(rev, T2_LIST, repo.dir);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /scripts\/tools\/reports\/monthly\.js names scripts\/tools\/reports\/weekly\.js/);
});

test("--prove-t2 fails when a non-test file runs a member's folder by glob, with no member name in it", (t) => {
  const { repo, rev } = t2Repo(t, { "scripts/verify/run-reports.sh": 'dir="$(dirname "$0")/../tools/reports"\nfor job in "$dir"/*; do node "$job"; done\n' });
  const { problems } = tool.proveT2(rev, T2_LIST, repo.dir);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /scripts\/verify\/run-reports\.sh names the folder scripts\/tools\/reports/);
  const direct = t2Repo(t, { "scripts/verify/run-reports.sh": "for job in scripts/tools/reports/*.js; do node \"$job\"; done\n" });
  assert.equal(tool.proveT2(direct.rev, T2_LIST, direct.repo.dir).problems.length, 1);
});

test("--plan: a FLOOR line names each path that a self receipt cannot cover, with the reason", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n", "scripts/verify/gone.test.js": "test\n" });
  const head = repo.commit({ "docs/a.md": "b\n", "functions/src/x.js": "x\n", "scripts/verify/gone.test.js": null });
  const plan = fields(runTool(repo.dir, ["--plan", base, head]).stdout);
  assert.deepEqual(plan.FLOOR, ["independent functions/src/x.js (server code, rules or indexes)", "independent scripts/verify/gone.test.js (a deleted test file)"]);
  assert.equal(fields(runTool(repo.dir, ["--plan", head, repo.commit({ "docs/a.md": "c\n" })]).stdout).FLOOR, undefined);
});

// The contract the prereview rule reads (review-prereview): a landing's receipt floor is what the attack rule gates on.
// T0 and T1 may land on a self or an attack receipt, T2 needs an attack, and T3 needs an independent review.
test("the receipt floor the attack rule keys on: T0 and T1 self, T2 attack, T3 independent", () => {
  assert.equal(one("M", "docs/a.md").receipt, "self");
  assert.equal(one("M", "scripts/verify/free.test.js", { free: new Set(["scripts/verify/free.test.js"]) }).receipt, "self");
  assert.equal(one("M", "scripts/tools/report.js", { t2: new Set(["scripts/tools/report.js"]) }).receipt, "attack");
  assert.equal(one("M", "functions/src/x.js").receipt, "independent");
});

// The calendar tier is the merge gate's (diff-risk.js CALENDAR_PATHS, GATES.calendar). The tier tool names the same
// paths so the receipt floor and the gate agree; this pins that the two lists stay the same set.
test("the calendar rule agrees with diff-risk.js CALENDAR_PATHS on every calendar sample", () => {
  const { classify } = require("./diff-risk");
  for (const file of ["functions/src/lifecycle-dates.js", "functions/src/lifecycle-shift.js", "functions/test/calendar-oracle/x.js", "functions/test/calendar-oracle-known.json", "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/x.json", "scripts/tools/calendar-oracle/x.py"]) {
    assert.equal(classify([file]).tier, "calendar", "diff-risk: " + file);
    assert.deepEqual([one("M", file).gate, one("M", file).receipt], ["calendar", "independent"], "risk-tier: " + file);
  }
});

// The Macs check out on a file system that ignores letter case, so a path that differs from a policy path only in
// case lands in the policy file. plumb() commits such paths without a checkout (the scratch folder ignores case too).
function plumb(repo, entries) {
  for (const [file, body] of Object.entries(entries)) {
    const blob = git(repo.dir, ["hash-object", "-w", "--stdin"], body).trim();
    repo.git("update-index", "--add", "--cacheinfo", "100644," + blob + "," + file);
  }
  repo.git("commit", "-q", "-m", "plumbed");
  return repo.git("rev-parse", "HEAD").trim();
}

test("a case variant of a policy or Figma path is not docs: T3, and never a self receipt for policy", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/AGENTS.md": "rules\n", "docs/agents/domain.md": "d\n", "docs/plans/a.md": "a\n" });
  const policy = ["docs/agents.md", "docs/Agents/new-rule.md", "docs/.Obsidian/plugins/evil/main.js", "docs/x/Skills/evil/SKILL.md", "docs/x/Hooks/run.sh", "docs/.Claude/settings.json", "readme.md"];
  for (const file of policy) {
    const verdict = one("A", file);
    assert.deepEqual([file, verdict.tier, verdict.tokens, verdict.receipt], [file, "T3", ["policy"], "independent"]);
  }
  assert.deepEqual([one("A", "docs/Figma-sync/home.md").gate, one("A", "docs/FIGMA-screenshot/a.png").gate], ["design", "design"]);
  const plan = fields(runTool(repo.dir, ["--plan", base, plumb(repo, { "docs/agents.md": "EVIL\n" })]).stdout);
  assert.deepEqual([plan.TIER, plan.RECEIPT], [["T3"], ["independent"]]);
});

test("a path that differs only in case from another path of the head tree or of the range is T3 unknown", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/plans/Note.md": "a\n", "docs/research/a.md": "a\n" });
  const plain = fields(runTool(repo.dir, ["--plan", base, repo.commit({ "docs/plans/other.md": "b\n" })]).stdout);
  assert.deepEqual([plain.TIER, plain.TOKENS], [["T0"], ["docs"]]);
  const file = fields(runTool(repo.dir, ["--plan", base, plumb(repo, { "docs/plans/note.md": "b\n" })]).stdout);
  assert.deepEqual([file.TIER, file.TOKENS, file.RECEIPT, file.HIT], [["T3"], ["docs,unknown"], ["independent"], ["docs/plans/note.md case-clash", "docs/plans/other.md docs"]]);
  repo.git("reset", "-q", "--hard", base);
  const folder = fields(runTool(repo.dir, ["--plan", base, plumb(repo, { "docs/Research/b.md": "b\n" })]).stdout);
  assert.deepEqual([folder.TIER, folder.HIT], [["T3"], ["docs/Research/b.md case-clash"]], "a folder that differs in case lands in the other folder");
  repo.git("reset", "-q", "--hard", base);
  const pair = fields(runTool(repo.dir, ["--plan", base, plumb(repo, { "docs/q/A.md": "1\n", "docs/q/a.md": "2\n" })]).stdout);
  assert.deepEqual([pair.TIER, pair.HIT], [["T3"], ["docs/q/A.md case-clash", "docs/q/a.md case-clash"]]);
});

test("a file with AGENTS or CLAUDE in its name is policy wherever it sits: CLAUDE.local.md, AGENTS.override.md", () => {
  for (const file of ["docs/CLAUDE.local.md", "docs/AGENTS.override.md", "docs/x/claude.local.md", "functions/Agents-notes.md"]) {
    assert.deepEqual([file, ...shape(one("A", file))].slice(0, 3).concat(one("A", file).receipt), [file, "T3", one("A", file).tokens.join(","), "independent"], file);
    assert.ok(one("A", file).tokens.includes("policy"), file);
  }
  assert.deepEqual(shape(one("M", "docs/plans/agent-notes.md")), ["T0", "docs", "t0", "self"], "agent, not agents");
  assert.deepEqual(shape(one("M", "docs/plans/claude.txt")), ["T0", "docs", "t0", "self"], "only .md files");
});

// functions/tools/unit-tests.js runs functions/test/*.test.js only, so a test in a subfolder runs in no row of the t1 gate.
test("a functions test below a subfolder of functions/test is not T1", () => {
  assert.deepEqual(shape(one("A", "functions/test/sub/new.test.js")), ["T3", "tests", "full", "self"]);
  assert.deepEqual(shape(one("M", "functions/test/top.test.js")), ["T1", "tests", "t1", "self"]);
  assert.deepEqual(shape(one("M", "functions/test/top.integration.test.js")), ["T3", "tests", "full", "self"]);
});

// git grep -I skips a file that attributes mark as binary, and it reads attributes from the working tree and the git
// dir, not from the judged tree: a file outside the range could hide every namer of a test.
test("a local attributes file cannot hide the file that names a script test", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "scripts/verify/a.test.js": "test\n", "scripts/verify/run.sh": "node scripts/verify/a.test.js\n" });
  const head = repo.commit({ "scripts/verify/a.test.js": "test 2\n" });
  const hit = () => fields(runTool(repo.dir, ["--plan", base, head]).stdout).HIT;
  assert.deepEqual(hit(), ["scripts/verify/a.test.js script-test-named"]);
  fs.writeFileSync(path.join(repo.dir, ".gitattributes"), "* -diff\n");
  assert.deepEqual(hit(), ["scripts/verify/a.test.js script-test-named"], "an untracked .gitattributes");
  fs.rmSync(path.join(repo.dir, ".gitattributes"));
  fs.mkdirSync(path.join(repo.dir, ".git/info"), { recursive: true });
  fs.writeFileSync(path.join(repo.dir, ".git/info/attributes"), "* -diff\n");
  assert.deepEqual(hit(), ["scripts/verify/a.test.js script-test-named"], ".git/info/attributes");
});

test("a replace ref does not change what the tool reads", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "scripts/build/push.sh": "echo push\n", "docs/a.md": "a\n" });
  const head = repo.commit({ "scripts/build/push.sh": "echo more\n" });
  const docs = repo.commit({ "scripts/build/push.sh": "echo push\n", "docs/a.md": "b\n" });
  repo.git("replace", "-f", head, docs);
  assert.deepEqual(fields(runTool(repo.dir, ["--plan", base, head]).stdout).TOKENS, ["gate"]);
});

test("a path with a line break stays on one line: --tier prints three lines and HIT one", (t) => {
  const repo = scratch(t);
  const base = repo.commit({ "docs/a.md": "a\n" });
  const head = repo.commit({ "docs/a\nTIER=T0.md": "x\n", "docs/b\rT0.md": "x\n" });
  assert.equal(runTool(repo.dir, ["--tier", base, head]).stdout, "T0\ndocs\nOnly docs changed (docs/a?TIER=T0.md and 1 more).\n");
  assert.deepEqual(fields(runTool(repo.dir, ["--plan", base, head]).stdout).HIT, ["docs/a?TIER=T0.md docs", "docs/b?T0.md docs"]);
});

test("--prove-t2 fails a member whose stem is too short to search for", (t) => {
  const repo = scratch(t);
  const rev = repo.commit({ "scripts/tools/reports/ab.js": "1\n" });
  const { members, problems } = tool.proveT2(rev, ["scripts/tools/reports/*.js"], repo.dir);
  assert.deepEqual(members, ["scripts/tools/reports/ab.js"]);
  assert.match(problems.join("\n"), /\(a stem under 4 characters\) names scripts\/tools\/reports\/ab\.js/);
});

// Pre-review attack F2: a new script test read a fixture that preflight-doctor.test.js then refused, and no row of the
// t1 gate ran that test. Tests that judge the whole population run in every t0 and t1 gate.
test("--plan: a t0 or t1 gate also runs the script tests that scan every test, listed in the tool or recorded with a whole-tree input", (t) => {
  const repo = scratch(t);
  const present = [...tool.SCANNERS, "scripts/verify/check-modularity.test.js", "scripts/verify/hook-checks.test.js", "scripts/verify/x.test.js"];
  const listing = ["# a comment", "scripts/verify/check-modularity.test.js\t*", "scripts/verify/hook-checks.test.js\tscripts/", "scripts/verify/x.test.js\tscripts/verify/x.js", "scripts/verify/gone.test.js\t*", ""].join("\n");
  const base = repo.commit({ ...Object.fromEntries(present.map((file) => [file, "test\n"])), "scripts/verify/script-test-deps.js": '"--gate"\n', "scripts/verify/script-test-deps.txt": listing, "docs/a.md": "a\n" });
  const row = "node --test " + [...tool.SCANNERS, "scripts/verify/check-modularity.test.js", "scripts/verify/hook-checks.test.js"].sort().join(" ");
  const t1 = fields(runTool(repo.dir, ["--plan", base, repo.commit({ "scripts/verify/anchor-graph-shape.test.js": "reads a fixture\n" })]).stdout);
  assert.deepEqual([t1.TIER, t1.GATE, t1.STEP.length, t1.STEP[2]], [["T1"], ["t1"], 3, row]);
  repo.git("reset", "-q", "--hard", base);
  const t0 = fields(runTool(repo.dir, ["--plan", base, repo.commit({ "docs/a.md": "b\n" })]).stdout);
  assert.deepEqual([t0.GATE, t0.STEP[2]], [["t0"], row]);
  assert.ok(tool.SCANNERS.includes("scripts/verify/preflight-doctor.test.js"));
});

// The base pin runs this test from the BASE copy against the HEAD tree, so a lister the head added after the base
// cannot be in the base SCANNERS. The pin reads the head's own SCANNERS for that upward addition; the base list stays a
// floor, so a head that drops a base scanner from SCANNERS, or deletes one, still fails.
function headScanners(repo) {
  const file = path.join(repo, "scripts/verify/risk-tier.js");
  // Only a module-level declaration counts, and it must be the only one: an indented decoy, a comment decoy or a
  // backtick-string decoy fails closed instead of deciding which list the head runs.
  const found = fs.existsSync(file) ? [...fs.readFileSync(file, "utf8").matchAll(/^const SCANNERS = (?:Object\.freeze\()?(\[[^\]]*\])(?:\))?;$/gm)] : [];
  if (found.length !== 1) return null;
  try {
    return JSON.parse(found[0][1]);
  } catch {
    return null;
  }
}

test("the head SCANNERS read takes the module-level list, not a decoy or a frozen wrapper", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "scanners-read-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const file = path.join(root, "scripts/verify/risk-tier.js");
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, 'function decoy() {\n  const SCANNERS = ["scripts/verify/decoy.test.js"];\n}\nconst SCANNERS = ["scripts/verify/real.test.js"];\n');
  assert.deepEqual(headScanners(root), ["scripts/verify/real.test.js"]);
  fs.writeFileSync(file, 'const SCANNERS = Object.freeze(["scripts/verify/frozen.test.js"]);\n');
  assert.deepEqual(headScanners(root), ["scripts/verify/frozen.test.js"]);
  fs.writeFileSync(file, '/*\nconst SCANNERS = ["scripts/verify/comment.test.js"];\n*/\nconst SCANNERS = ["scripts/verify/live.test.js"];\n');
  assert.equal(headScanners(root), null, "a second module-level match fails closed");
});

// A cheap sign of a scanner: the test lists tracked files. Each such test is in SCANNERS or named here with the reason.
test("a script test that lists tracked files is a listed scanner or a named exception", () => {
  const NOT_SCANNERS = {
    "scripts/build/git-hooks.test.js": "lists a scratch repo",
    "scripts/verify/run-checks.test.js": "lists a scratch repo",
    "scripts/verify/lib/tree-bytes.test.js": "lists a scratch repo",
    "scripts/verify/agentguard-checks.test.js": "runs the checks of row A on a clone",
    "scripts/build/lib/test-env.test.js": "skips test files, and a t0 or t1 range changes no other script",
    "parentodo-ios/scripts/project-yml-resources.test.js": "lists the folders of parentodo-ios, and a t0 or t1 range changes none",
    "scripts/verify/risk-tier.test.js": "this pin",
  };
  const { REPO } = require("./risk-tier.fixture.js");
  const tests = git(REPO, ["ls-files", "-z", "scripts", "parentodo-ios/scripts"]).split("\0").filter((file) => file.endsWith(".test.js") && fs.existsSync(path.join(REPO, file)));
  const listers = tests.filter((file) => fs.readFileSync(path.join(REPO, file), "utf8").includes('"ls-files"'));
  const head = headScanners(REPO);
  assert.ok(Array.isArray(head), "the head tree has no readable SCANNERS in scripts/verify/risk-tier.js, so the pin cannot see its additions");
  const dropped = tool.SCANNERS.filter((file) => !head.includes(file));
  assert.deepEqual(dropped, [], "the head drops base scanner(s) from SCANNERS: " + dropped.join(", "));
  assert.deepEqual(listers.filter((file) => !tool.SCANNERS.includes(file) && !head.includes(file) && !(file in NOT_SCANNERS)), [], "add it to SCANNERS in risk-tier.js, or here with the reason it cannot fail on a new test or doc");
  for (const file of tool.SCANNERS) assert.ok(tests.includes(file), file + " is tracked");
});

// The pin's evidence, built here: a scratch base copy runs the test above on a scratch head tree, the way
// two-track-gate.js --pins does. The head's SCANNERS is the only input the base copy reads from the head.
test("the scanner pin allows a head-added lister and refuses a head that drops a base scanner", (t) => {
  const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "risk-tier-pin-")));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  for (const rel of ["risk-tier.js", "risk-tier.test.js", "risk-tier.fixture.js"]) {
    fs.mkdirSync(path.dirname(path.join(base, "scripts/verify", rel)), { recursive: true });
    fs.copyFileSync(path.join(__dirname, rel), path.join(base, "scripts/verify", rel));
  }
  const source = fs.readFileSync(path.join(__dirname, "risk-tier.js"), "utf8");
  const headTree = (scanners, extra = {}) => {
    const repo = scratch(t);
    const tracked = Object.fromEntries(tool.SCANNERS.map((file) => [file, "test\n"]));
    repo.commit({ ...tracked, ...extra, "scripts/verify/risk-tier.js": source.replace(/^const SCANNERS = \[[^\n]*\];$/m, "const SCANNERS = " + JSON.stringify(scanners) + ";") });
    return repo.dir;
  };
  const pin = (repo) => {
    const env = { ...gitEnv(), PARENTODO_PIN_ROOT: repo };
    delete env.NODE_TEST_CONTEXT;
    return spawnSync(process.execPath, ["--test", "--test-name-pattern", "lists tracked files", path.join(base, "scripts/verify/risk-tier.test.js")], { cwd: repo, env, encoding: "utf8" });
  };

  const lister = "scripts/verify/new-lister.test.js";
  const added = pin(headTree([...tool.SCANNERS, lister], { [lister]: 'require("node:child_process").spawnSync("git", ["ls-files"]);\n' }));
  assert.equal(added.status, 0, added.stdout + added.stderr);

  const weakened = "scripts/verify/check-test-hygiene.test.js";
  const dropped = pin(headTree(tool.SCANNERS.filter((file) => file !== weakened)));
  assert.equal(dropped.status, 1, dropped.stdout + dropped.stderr);
  assert.match(dropped.stdout, /drops base scanner/);

  const deleted = pin(headTree([...tool.SCANNERS], { [weakened]: null }));
  assert.equal(deleted.status, 1, deleted.stdout + deleted.stderr);
  assert.match(deleted.stdout, /is tracked/);
});
