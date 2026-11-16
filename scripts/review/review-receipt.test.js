const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "review-receipt.sh");
const checkerPath = path.join(__dirname, "check-review-receipts.sh");
const hooksPath = path.join(__dirname, "..", "build", "git-hooks");

function gitEnv(extra = {}) {
  return {
    ...process.env,
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "Receipt Test",
    GIT_AUTHOR_EMAIL: "receipt@example.test",
    GIT_COMMITTER_NAME: "Receipt Test",
    GIT_COMMITTER_EMAIL: "receipt@example.test",
    ...extra,
  };
}

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", env: gitEnv() });
  assert.equal(result.status, 0, `git ${args.join(" ")} failed: ${result.stderr}`);
  return result.stdout.trim();
}

function run(cwd, args, extraEnv = {}) {
  return spawnSync("bash", [scriptPath, ...args], { cwd, encoding: "utf8", env: gitEnv(extraEnv) });
}

function makeRepo(t) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-review-receipt-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  git(repo, "init", "-q", "-b", "main");
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n"
  );
  commit(repo, "base");
  return repo;
}

let commitCount = 0;
function commit(repo, message) {
  commitCount += 1;
  fs.writeFileSync(path.join(repo, `work-${commitCount}.txt`), `${message}\n`);
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", message);
  return git(repo, "rev-parse", "HEAD");
}

function record(repo, range, verdict = "APPROVE", extra = []) {
  return run(repo, [
    "record",
    "--range", range,
    "--reviewer", "reviewer-1",
    "--verdict", verdict,
    "--report", path.join(repo, "report.md"),
    ...extra,
  ]);
}

function receiptDir(repo) {
  return path.join(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir"), "parentodo-review-receipts");
}

test("verify covers a merge commit through its merged parent", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");

  const merged = run(repo, ["verify", "HEAD"]);
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /covers merged parent/);
});

test("a non-merge commit after the merge still needs its own receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");
  commit(repo, "unreviewed follow-up");

  const result = run(repo, ["verify", "HEAD"]);
  assert.notEqual(result.status, 0);
});

test("a lane merging the base keeps needing its own receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  commit(repo, "lane work");
  assert.equal(record(repo, `${base}..${git(repo, "rev-parse", "HEAD")}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commit(repo, "integration work");
  git(repo, "checkout", "-q", "lane");
  commit(repo, "more lane work");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge dev/build into lane", "dev/build");

  const result = run(repo, ["verify", "HEAD"]);
  assert.notEqual(result.status, 0, "a lane-side merge must not inherit the base receipt");
});

test("verify fails with no receipt", (t) => {
  const repo = makeRepo(t);
  const result = run(repo, ["verify"]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /no receipt for/);
});

test("verify fails when the receipt base is a different line", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "side");
  const sideCommit = commit(repo, "side work");
  git(repo, "checkout", "-q", "main");
  const head = commit(repo, "main work");

  const recorded = record(repo, `${sideCommit}..${head}`);
  assert.notEqual(recorded.status, 0, "record now refuses a base that is not on the head's line");
  assert.match(recorded.stderr, /is not an ancestor of head/);

  const receipts = path.join(repo, ".git", "parentodo-review-receipts");
  fs.mkdirSync(receipts, { recursive: true });
  fs.writeFileSync(path.join(receipts, `${head}.json`), JSON.stringify({
    baseSha: sideCommit,
    headSha: head,
    range: `${sideCommit}..${head}`,
    reviewer: "side-reviewer",
    verdict: "APPROVE",
    reportPath: "/tmp/review.md",
    recordedAt: new Date().toISOString(),
  }));
  const result = run(repo, ["verify", head]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /wrong base for/);
  assert.match(result.stderr, /is not on the reviewed line/);
  assert.notEqual(base, sideCommit);
});

test("verify fails when the receipt range stops before the head", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const reviewed = commit(repo, "reviewed work");
  assert.equal(record(repo, `${base}..${reviewed}`).status, 0);
  const later = commit(repo, "unreviewed work");

  const result = run(repo, ["verify", later]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /range does not cover/);
});

test("verify fails on a REQUEST_CHANGES receipt", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);

  const result = run(repo, ["verify"]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /verdict is REQUEST_CHANGES/);
});

test("verify passes on an APPROVE receipt that covers the head", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`).status, 0);

  const result = run(repo, ["verify"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /APPROVE receipt/);
});

test("record refuses a report file that does not exist", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const result = run(repo, [
    "record",
    "--range", `${base}..${head}`,
    "--reviewer", "reviewer-1",
    "--verdict", "APPROVE",
    "--report", path.join(repo, "missing.md"),
  ]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /report path does not exist/);
  assert.equal(fs.existsSync(receiptDir(repo)), false);
});

test("record refuses a head that is not the worktree HEAD unless allowed", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  commit(repo, "later work");

  const refused = record(repo, `${base}..${head}`);
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /is not this worktree's HEAD/);

  const allowed = record(repo, `${base}..${head}`, "APPROVE", ["--allow-non-head"]);
  assert.equal(allowed.status, 0, allowed.stderr);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), `${head}.json`)), true);
});

test("check-review-receipts.sh enforces the same rule for CI", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");

  const before = spawnSync("bash", [checkerPath, `${base}..${head}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.notEqual(before.status, 0);
  assert.match(before.stderr, /no receipt for/);

  assert.equal(record(repo, `${base}..${head}`).status, 0);
  const after = spawnSync("bash", [checkerPath, `${base}..${head}`], { cwd: repo, encoding: "utf8", env: gitEnv() });
  assert.equal(after.status, 0, after.stderr);
});

test("the pre-merge-commit hook blocks a merge until a receipt exists", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "feature");
  const featureHead = commit(repo, "feature work");
  git(repo, "checkout", "-q", "main");

  const blocked = spawnSync("git", ["merge", "--no-ff", "-m", "merge feature", "feature"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.notEqual(blocked.status, 0);
  assert.match(`${blocked.stdout}${blocked.stderr}`, /no receipt for/);
  spawnSync("git", ["merge", "--abort"], { cwd: repo, encoding: "utf8", env: gitEnv() });

  assert.equal(record(repo, `${base}..${featureHead}`, "APPROVE", ["--allow-non-head"]).status, 0);
  const merged = spawnSync("git", ["merge", "--no-ff", "-m", "merge feature", "feature"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.equal(merged.status, 0, merged.stderr);
});

test("the pre-merge-commit hook refuses a review report that does not say APPROVE", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "vague");
  const head = commit(repo, "vague work");
  git(repo, "checkout", "-q", "main");
  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--allow-non-head"]).status, 0);
  fs.writeFileSync(
    path.join(repo, "report.md"),
    "# review\n\nI looked at the diff.\n\nIt seems fine to me.\n\nNo blockers noticed.\n"
  );
  const merged = spawnSync("git", ["merge", "--no-ff", "-m", "merge vague", "vague"], {
    cwd: repo, encoding: "utf8", env: gitEnv(),
  });
  assert.notEqual(merged.status, 0, "a receipt whose report never says APPROVE must not merge");
  assert.match(`${merged.stdout}${merged.stderr}`, /no approval line/);
});

test("install-git-hooks.sh sets a relative hooksPath and is idempotent", (t) => {
  const repo = makeRepo(t);
  const scripts = path.join(repo, "scripts", "build");
  fs.mkdirSync(path.join(scripts, "git-hooks"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "..", "build", "install-git-hooks.sh"), path.join(scripts, "install-git-hooks.sh"));
  fs.copyFileSync(path.join(__dirname, "..", "build", "git-hooks", "pre-merge-commit"), path.join(scripts, "git-hooks", "pre-merge-commit"));
  const install = path.join(scripts, "install-git-hooks.sh");
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };

  for (let pass = 0; pass < 2; pass += 1) {
    const result = spawnSync("sh", [install], { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
  }
  assert.equal(git(repo, "config", "core.hooksPath"), "scripts/build/git-hooks");
  assert.equal(fs.statSync(path.join(repo, "scripts", "build", "git-hooks", "pre-merge-commit")).mode & 0o111, 0o111);
});

test("record refuses an evidence file that does not exist", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");

  const result = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", path.join(repo, "missing-lane.md")]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /evidence path does not exist/);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt may be written for missing lane evidence");
});

test("verify-report passes when the lane report has DONE-VERIFIED and 'Test run with 12 tests'", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const laneReport = path.join(repo, "lane.md");
  fs.writeFileSync(
    laneReport,
    "# lane\n\n## DONE-VERIFIED\n\n✔ Test run with 12 tests in 3 suites passed after 0.400 seconds.\n"
  );

  const recorded = record(repo, `${base}..${head}`, "APPROVE", ["--evidence", laneReport]);
  assert.equal(recorded.status, 0, recorded.stderr);
  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  assert.equal(receipt.laneReportPath, laneReport);

  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /lane report/);
  assert.match(result.stdout, /Test run with 12 tests/);
});

test("verify-report fails when the lane report only claims 'Executed 0 tests'", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  const laneReport = path.join(repo, "lane.md");
  fs.writeFileSync(laneReport, "# lane\n\n## DONE-VERIFIED\n\n✔ Executed 0 tests in 0.100 seconds.\n");

  assert.equal(record(repo, `${base}..${head}`, "APPROVE", ["--evidence", laneReport]).status, 0);

  const result = run(repo, ["verify-report", head]);
  assert.notEqual(result.status, 0, "a zero-test lane report must not pass");
  assert.match(result.stderr, /N>0/);
});

test("verify-report warns but passes for a legacy receipt with no laneReportPath", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commit(repo, "work");
  assert.equal(record(repo, `${base}..${head}`).status, 0);

  const receipt = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  assert.equal(Object.hasOwn(receipt, "laneReportPath"), false);

  const result = run(repo, ["verify-report", head]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /warning: .* no laneReportPath/);
  assert.match(result.stdout, /review report/);
});

// --- self receipts: docs-only and test-only landings may merge on the lane's own review ---

function commitFiles(repo, message, files) {
  for (const [file, content] of Object.entries(files)) {
    const target = path.join(repo, file);
    if (content === null) {
      fs.rmSync(target, { force: true });
      continue;
    }
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, content);
  }
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", message);
  return git(repo, "rev-parse", "HEAD");
}

function scenario(t, setup, change) {
  const repo = makeRepo(t);
  if (setup) commitFiles(repo, "setup", setup);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "change", change);
  return { repo, base, head };
}

const recordSelf = (repo, range, extra = []) => record(repo, range, "APPROVE", ["--self", ...extra]);

function forgeSelf(repo, base, head, verdict = "APPROVE") {
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.self.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "lane-1", kind: "self",
    verdict, reportPath: path.join(repo, "report.md"), recordedAt: new Date().toISOString(),
  }));
}

const swiftTests = (...names) =>
  ["import Testing", "struct SomeTests {", ...names.flatMap((n) => [`    @Test("${n}")`, `    func ${n}() {`, "    }"]), "}", ""].join("\n");
const jsTests = (...titles) => `${titles.map((title) => `test("${title}", () => {});`).join("\n")}\n`;

function assertSelfAccepted({ repo, base, head }) {
  const recorded = recordSelf(repo, `${base}..${head}`);
  assert.equal(recorded.status, 0, recorded.stderr);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.equal(verified.status, 0, verified.stderr);
  const reported = run(repo, ["verify-report", head]);
  assert.equal(reported.status, 0, reported.stderr);
}

function assertSelfRefused({ repo, base, head }, offender) {
  const recorded = recordSelf(repo, `${base}..${head}`);
  assert.notEqual(recorded.status, 0, "record --self must refuse an ineligible range");
  assert.match(recorded.stderr, /independent receipt is required/);
  if (offender) assert.ok(recorded.stderr.includes(offender), `${offender} missing from: ${recorded.stderr}`);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt file may be written");

  forgeSelf(repo, base, head);
  const verified = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(verified.status, 0, "verify must refuse a forged self receipt");
  assert.match(verified.stderr, /independent receipt is required/);
  const reported = run(repo, ["verify-report", head]);
  assert.notEqual(reported.status, 0, "verify-report must refuse a forged self receipt");
}

const A_SWIFT = "parentodo-ios/ParentodoTests/ATests.swift";

test("self receipt: docs-only change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/x.md": "# x\n" }));
});

test("self receipt: a sync-docs edit of an existing docs file is accepted", (t) => {
  assertSelfAccepted(scenario(t, { "docs/guide.md": "old\n" }, { "docs/guide.md": "new\n" }));
});

test("self receipt: docs policy and newsletter files are accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/policies/x.md": "# x\n", "docs/newsletter/x.md": "# y\n" }));
});

test("self receipt: a Korean-named docs file is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "docs/뉴스레터/2026-11-15 경쟁사 리포트.md": "내용\n" }));
});

test("self receipt: adding a Swift test is accepted", (t) => {
  assertSelfAccepted(scenario(t, { [A_SWIFT]: swiftTests("alpha") }, { [A_SWIFT]: swiftTests("alpha", "beta") }));
});

test("self receipt: a UI test change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "parentodo-ios/ParentodoUITests/FlowUITests.swift": swiftTests("flow") }));
});

test("self receipt: a script test that only adds a title is accepted", (t) => {
  assertSelfAccepted(scenario(t, { "scripts/foo.test.js": jsTests("one") }, { "scripts/foo.test.js": jsTests("one", "two") }));
});

test("self receipt: a functions test change is accepted", (t) => {
  assertSelfAccepted(scenario(t, null, { "functions/test/a.test.js": jsTests("a") }));
});

test("self receipt: moving a test between files keeps its name and is accepted", (t) => {
  assertSelfAccepted(scenario(
    t,
    { "scripts/a.test.js": jsTests("one", "two") },
    { "scripts/a.test.js": jsTests("one"), "scripts/b.test.js": jsTests("two") },
  ));
});

test("self receipt refused: docs mixed with code", (t) => {
  assertSelfRefused(
    scenario(t, null, { "docs/x.md": "# x\n", "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" }),
    "parentodo-ios/Parentodo/Sources/Foo.swift",
  );
});

test("self receipt refused: code only", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" }), "Sources/Foo.swift");
});

test("self receipt refused: a script that is not a test", (t) => {
  assertSelfRefused(scenario(t, null, { "scripts/foo.sh": "echo hi\n" }), "scripts/foo.sh");
});

test("self receipt refused: a removed Swift test", (t) => {
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha", "beta") }, { [A_SWIFT]: swiftTests("alpha") }), "beta");
});

test("self receipt refused: a renamed Swift test", (t) => {
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha") }, { [A_SWIFT]: swiftTests("alphaRenamed") }), "alpha");
});

test("self receipt refused: a removed JS test title", (t) => {
  assertSelfRefused(
    scenario(t, { "scripts/foo.test.js": jsTests("one", "two") }, { "scripts/foo.test.js": jsTests("one") }),
    "two",
  );
});

test("self receipt refused: a JS test turned into test.skip", (t) => {
  assertSelfRefused(
    scenario(t, { "scripts/foo.test.js": jsTests("one", "two") }, { "scripts/foo.test.js": 'test("one", () => {});\ntest.skip("two", () => {});\n' }),
    "two",
  );
});

test("self receipt refused: a Swift test switched off with .disabled", (t) => {
  const disabled = swiftTests("alpha", "beta").replace('@Test("beta")', '@Test("beta", .disabled("later"))');
  assertSelfRefused(scenario(t, { [A_SWIFT]: swiftTests("alpha", "beta") }, { [A_SWIFT]: disabled }), "beta");
});

test("self receipt refused: a deleted test file", (t) => {
  assertSelfRefused(scenario(t, { "functions/test/a.test.js": jsTests("a") }, { "functions/test/a.test.js": null }), "a");
});

test("self receipt refused: a .md inside the app bundle sources", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-ios/Parentodo/Sources/NOTES.md": "n\n" }), "Sources/NOTES.md");
});

test("self receipt refused: runtime skill content under Skills.skillsbundle", (t) => {
  const file = "parentodo-ios/Parentodo/Resources/Skills.skillsbundle/guide/SKILL.md";
  assertSelfRefused(scenario(t, null, { [file]: "# skill\n" }), file);
});

test("self receipt refused: a .md served from parentodo-web/public", (t) => {
  assertSelfRefused(scenario(t, null, { "parentodo-web/public/terms.md": "t\n" }), "parentodo-web/public/terms.md");
});

test("self receipt refused: moving Sources/Foo.swift to docs/Foo.md deletes a code path", (t) => {
  assertSelfRefused(
    scenario(t, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" },
      { "parentodo-ios/Parentodo/Sources/Foo.swift": null, "docs/Foo.md": "struct Foo {}\n" }),
    "parentodo-ios/Parentodo/Sources/Foo.swift",
  );
});

for (const file of [
  "functions/README.md",
  "README.md",
  "GLOSSARY.md",
  ".agents/skills/x/SKILL.md",
  ".claude/settings.json",
  "AGENTS.md",
  "CLAUDE.md",
  "scripts/AGENTS.md",
  "parentodo-ios/ParentodoTests/AGENTS.md",
  "docs/AGENTS.md",
  "docs/sub/CLAUDE.md",
  "docs/agents/issue-tracker.md",
  "docs/.obsidian/app.json",
  "docs/skills/x.md",
  "docs/a/hooks/x.md",
]) {
  test(`self receipt refused: ${file} is policy or configuration, not a doc`, (t) => {
    assertSelfRefused(scenario(t, null, { [file]: "x\n" }), file);
  });
}

test("self receipt refused: a gitlink under docs", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "update-index", "--add", "--cacheinfo", `160000,${base},docs/sub`);
  git(repo, "commit", "-q", "-m", "gitlink");
  assertSelfRefused({ repo, base, head: git(repo, "rev-parse", "HEAD") }, "docs/sub");
});

test("self receipt refused: an empty diff", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "commit", "-q", "--allow-empty", "-m", "empty");
  assertSelfRefused({ repo, base, head: git(repo, "rev-parse", "HEAD") });
});

test("self receipt with a base older than --base judges the landing range, not the receipt range", (t) => {
  const repo = makeRepo(t);
  const receiptBase = git(repo, "rev-parse", "HEAD");
  const code = commitFiles(repo, "code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  const docs = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  forgeSelf(repo, receiptBase, docs);

  const landing = run(repo, ["verify", "--base", code, docs]);
  assert.equal(landing.status, 0, "code already on the target line; only the docs commit lands");
  const whole = run(repo, ["verify", docs]);
  assert.notEqual(whole.status, 0, "without --base the receipt's own range includes the code commit");
});

test("an independent receipt is not overwritten by record --self and keeps its kind", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  assert.equal(record(repo, `${base}..${head}`).status, 0);
  assert.equal(recordSelf(repo, `${base}..${head}`).status, 0);
  const independent = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.json`), "utf8"));
  const self = JSON.parse(fs.readFileSync(path.join(receiptDir(repo), `${head}.self.json`), "utf8"));
  assert.equal(independent.kind, "independent");
  assert.equal(self.kind, "self");
});

test("an independent REQUEST_CHANGES beats a self APPROVE for a code change", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);
  forgeSelf(repo, base, head);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(result.status, 0);
});

test("an independent REQUEST_CHANGES also blocks a self APPROVE for a docs-only change", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  assert.equal(record(repo, `${base}..${head}`, "REQUEST_CHANGES").status, 0);
  assert.equal(recordSelf(repo, `${base}..${head}`).status, 0);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.notEqual(result.status, 0, "a lane may not self-approve past a reviewer's rejection");
  assert.match(result.stderr, /verdict is REQUEST_CHANGES/);
});

test("an independent APPROVE covers a code change even when a bogus self receipt sits beside it", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  forgeSelf(repo, base, head);
  assert.equal(record(repo, `${base}..${head}`).status, 0);
  const result = run(repo, ["verify", "--base", base, head]);
  assert.equal(result.status, 0, result.stderr);
});

test("a legacy receipt with no kind field verifies as independent", (t) => {
  const { repo, base, head } = scenario(t, null, { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  fs.mkdirSync(receiptDir(repo), { recursive: true });
  fs.writeFileSync(path.join(receiptDir(repo), `${head}.json`), JSON.stringify({
    baseSha: base, headSha: head, range: `${base}..${head}`, reviewer: "old", verdict: "APPROVE",
    reportPath: path.join(repo, "report.md"), recordedAt: new Date().toISOString(),
  }));
  assert.equal(run(repo, ["verify", "--base", base, head]).status, 0);
  assert.equal(run(repo, ["verify-report", head]).status, 0);
});

test("a self receipt merged into a docs-only parent covers the merge commit", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");
  const merged = run(repo, ["verify", "HEAD"]);
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /covers merged parent/);
});

test("a self receipt over a code lane does not cover its merge commit", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  forgeSelf(repo, base, laneHead);
  git(repo, "checkout", "-q", "main");
  git(repo, "merge", "-q", "--no-ff", "-m", "merge lane", "lane");
  assert.notEqual(run(repo, ["verify", "HEAD"]).status, 0);
});

test("record --self refuses without a report like any record", (t) => {
  const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
  const result = run(repo, ["record", "--self", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "nope.md")]);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /report path does not exist/);
});

function mergeThroughHook(repo, branch) {
  git(repo, "config", "core.hooksPath", hooksPath);
  return spawnSync("git", ["merge", "--no-ff", "-m", `merge ${branch}`, branch], { cwd: repo, encoding: "utf8", env: gitEnv() });
}

function botScenario(t, botFiles) {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "origin-dev");
  const bot = commitFiles(repo, "bot: weekly report", botFiles);
  git(repo, "checkout", "-q", "main");
  commit(repo, "local work");
  return { repo, base, bot };
}

test("hook: a newsletter-only bot commit merges with a self receipt over the bot range", (t) => {
  const { repo, base, bot } = botScenario(t, { "docs/newsletter/2026-11-15 경쟁사.md": "# 리포트\n" });
  assert.equal(recordSelf(repo, `${base}..${bot}`, ["--allow-non-head"]).status, 0);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.equal(merged.status, 0, `${merged.stdout}${merged.stderr}`);
});

test("hook: a newsletter-only bot commit with no receipt is refused", (t) => {
  const { repo } = botScenario(t, { "docs/newsletter/2026-11-15.md": "# r\n" });
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /no receipt for/);
});

test("hook: a bot commit stacked on an unreviewed code commit is refused despite a self receipt over the whole range", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "origin-dev");
  commitFiles(repo, "unreviewed code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  const bot = commitFiles(repo, "bot: weekly report", { "docs/newsletter/2026-11-15.md": "# r\n" });
  git(repo, "checkout", "-q", "main");
  commit(repo, "local work");
  forgeSelf(repo, base, bot);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /independent receipt is required/);
});

test("hook: a self receipt cannot merge a code lane", (t) => {
  const { repo, base, bot } = botScenario(t, { "scripts/foo.sh": "echo hi\n" });
  forgeSelf(repo, base, bot);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /independent receipt is required/);
});

// --- a merge in progress is gated by plain `git commit` as well as by `git merge` ---

function sh(repo, ...args) {
  return spawnSync("git", args, { cwd: repo, encoding: "utf8", env: gitEnv() });
}

test("hook: a refused code merge cannot be finished with a plain git commit", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  git(repo, "checkout", "-q", "-b", "lane");
  commitFiles(repo, "code", { "functions/src/a.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "main");
  commit(repo, "main work");

  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane");
  assert.notEqual(merged.status, 0);
  const committed = sh(repo, "commit", "--no-edit");
  assert.notEqual(committed.status, 0, "plain git commit must not conclude a merge that has no receipt");
  assert.match(`${committed.stdout}${committed.stderr}`, /no receipt for/);
  assert.equal(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge still in progress");
});

test("hook: a receipted merge with a conflict can be concluded with git commit", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "shared.txt": "line\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane edit", { "shared.txt": "line from lane\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main edit", { "shared.txt": "line from main\n" });
  git(repo, "config", "core.hooksPath", hooksPath);

  assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane").status, 0, "conflict");
  fs.writeFileSync(path.join(repo, "shared.txt"), "line from main\nline from lane\n");
  git(repo, "add", "shared.txt");
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, `${committed.stdout}${committed.stderr}`);
  assert.notEqual(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge concluded");
});

// --- a merge on the integration line may not add content of its own ---

const checkRange = (repo, range) => spawnSync("bash", [checkerPath, range], { cwd: repo, encoding: "utf8", env: gitEnv() });
const outputOf = (result) => `${result.stdout}${result.stderr}`;

function integrationRepo(t, integration) {
  const repo = makeRepo(t);
  if (integration !== "main") git(repo, "checkout", "-q", "-b", integration);
  return repo;
}

for (const integration of ["main", "dev/build"]) {
  for (const kind of ["self", "independent"]) {
    test(`hook: code added inside a merge of a ${kind}-receipted lane is refused on ${integration}`, (t) => {
      const repo = integrationRepo(t, integration);
      const base = git(repo, "rev-parse", "HEAD");
      git(repo, "checkout", "-q", "-b", "lane");
      const laneHead = commitFiles(repo, "lane", { "docs/x.md": "# x\n" });
      assert.equal((kind === "self" ? recordSelf : record)(repo, `${base}..${laneHead}`).status, 0);
      git(repo, "checkout", "-q", integration);
      commit(repo, "integration work");
      const before = git(repo, "rev-parse", "HEAD");
      git(repo, "config", "core.hooksPath", hooksPath);

      assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
      fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
      fs.writeFileSync(path.join(repo, "functions/src/a.js"), "module.exports = 1;\n");
      git(repo, "add", "-A");
      const committed = sh(repo, "commit", "-m", "merge lane");
      assert.notEqual(committed.status, 0, "pre-commit must refuse code the merge itself adds");
      assert.match(outputOf(committed), /functions\/src\/a\.js/);
      assert.match(outputOf(committed), /resolve the conflict on the lane/);

      assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge lane").status, 0);
      const checked = checkRange(repo, `${before}..HEAD`);
      assert.notEqual(checked.status, 0, "CI check must refuse the same merge");
      assert.match(outputOf(checked), /functions\/src\/a\.js/);
    });
  }

  function conflictingLanes(t) {
    const repo = integrationRepo(t, integration);
    commitFiles(repo, "shared", { "shared.txt": "line\n" });
    const base = git(repo, "rev-parse", "HEAD");
    for (const name of ["A", "B"]) {
      git(repo, "checkout", "-q", "-b", `lane-${name}`, base);
      const head = commitFiles(repo, `lane ${name}`, { "shared.txt": `line ${name}\n` });
      assert.equal(record(repo, `${base}..${head}`).status, 0);
    }
    git(repo, "checkout", "-q", integration);
    git(repo, "config", "core.hooksPath", hooksPath);
    const mergedA = sh(repo, "merge", "--no-ff", "-m", "merge A", "lane-A");
    assert.equal(mergedA.status, 0, outputOf(mergedA));
    const before = git(repo, "rev-parse", "HEAD");
    assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge B", "lane-B").status, 0, "conflict");
    return { repo, before };
  }

  test(`hook: a conflict resolved by keeping lines from both receipted lanes passes on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line A\nline B\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.equal(committed.status, 0, outputOf(committed));
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.equal(checked.status, 0, outputOf(checked));
  });

  test(`hook: a conflict resolved with new text is refused on ${integration}`, (t) => {
    const { repo, before } = conflictingLanes(t);
    fs.writeFileSync(path.join(repo, "shared.txt"), "line AB, rewritten\n");
    git(repo, "add", "shared.txt");
    const committed = sh(repo, "commit", "--no-edit");
    assert.notEqual(committed.status, 0);
    assert.match(outputOf(committed), /shared\.txt/);
    assert.equal(sh(repo, "commit", "--no-verify", "--no-edit").status, 0);
    const checked = checkRange(repo, `${before}..HEAD`);
    assert.notEqual(checked.status, 0);
    assert.match(outputOf(checked), /shared\.txt/);
  });
}

test("hook: a lane merging dev/build into itself may resolve a conflict with its own text", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "shared.txt": "line\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "branch", "dev/build");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane edit", { "shared.txt": "line from lane\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const integHead = commitFiles(repo, "integration edit", { "shared.txt": "line from integration\n" });
  assert.equal(record(repo, `${base}..${integHead}`).status, 0);
  git(repo, "config", "core.hooksPath", hooksPath);
  git(repo, "checkout", "-q", "lane");

  assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge dev/build", "dev/build").status, 0, "conflict");
  fs.writeFileSync(path.join(repo, "shared.txt"), "line, resolved on the lane\n");
  git(repo, "add", "shared.txt");
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, outputOf(committed));
});

test("hook: a self receipt based above a code commit is refused with the base failure, not an unrelated receipt's", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "other");
  const otherHead = commitFiles(repo, "other lane", { "docs/other.md": "# o\n" });
  assert.equal(record(repo, `${base}..${otherHead}`).status, 0);
  git(repo, "checkout", "-q", "-b", "lane", base);
  const code = commitFiles(repo, "code", { "functions/src/a.js": "module.exports = 1;\n" });
  const docs = commitFiles(repo, "docs", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${code}..${docs}`).status, 0);
  git(repo, "checkout", "-q", "main");

  const merged = mergeThroughHook(repo, "lane");
  assert.notEqual(merged.status, 0);
  assert.match(outputOf(merged), /wrong base for/);
  assert.doesNotMatch(outputOf(merged), /does not cover/);
});

test("hook: merge-own content is judged correctly when a diff carries bytes that are not UTF-8", (t) => {
  const utf8 = { LANG: "en_US.UTF-8", LC_ALL: "en_US.UTF-8" };
  const shUtf8 = (repo, ...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env: gitEnv(utf8) });
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "data.bin.txt": "a\n", "z.txt": "x\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane", { "data.bin.txt": Buffer.from([0x61, 0x0a, 0xff, 0xfe, 0x20, 0x62, 0x0a]) });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main", { "m.txt": "y\n" });
  const before = git(repo, "rev-parse", "HEAD");
  git(repo, "config", "core.hooksPath", hooksPath);

  const clean = shUtf8(repo, "merge", "--no-ff", "-m", "merge lane", "lane");
  assert.equal(clean.status, 0, outputOf(clean));
  assert.equal(checkRange(repo, `${before}..HEAD`).status, 0);

  git(repo, "reset", "-q", "--hard", before);
  assert.equal(shUtf8(repo, "merge", "--no-commit", "--no-ff", "lane").status, 0);
  fs.writeFileSync(path.join(repo, "data.bin.txt"), Buffer.from([0x61, 0x0a, 0xff, 0xfe, 0x20, 0x62, 0x0a, 0x63, 0x0a]));
  fs.writeFileSync(path.join(repo, "z.txt"), "EVIL\n");
  git(repo, "add", "-A");
  const evil = shUtf8(repo, "commit", "-m", "merge lane");
  assert.notEqual(evil.status, 0);
  assert.match(outputOf(evil), /z\.txt/);
  assert.match(outputOf(evil), /data\.bin\.txt/);
});
