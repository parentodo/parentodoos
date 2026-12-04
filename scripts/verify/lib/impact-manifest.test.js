"use strict";
// The impact target manifest: the exact rows, checks.d ids and selected functions tests a landing range can affect.
// Canonical JSON only, so the same base and head give byte-identical output and the same sha256.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const impact = require("./impact-manifest");
const { GATES } = require("../diff-risk.js");

const IDS = [
  "10-swiftlint", "11-architecture", "12-project-yml", "13-doc-source-paths", "14-doc-line-cites", "14-symlinks", "15-ios-source-scans",
  "20-shell-pipefail", "21-modularity", "23-green-paths", "30-verify-arch-parity", "31-arch-ratchet-raise", "32-arch-baseline-sites",
  "40-formal-sync", "41-tokens", "42-glossary", "43-formal-model", "45-project-config", "46-swiftlint-ratchet", "50-functions-tests",
  "51-functions-static", "52-require-exports", "55-repo-guards", "60-test-no-skip", "61-test-hygiene", "62-pinned-test-values",
  "63-test-renames", "64-tight-bounds", "65-lock-hermetic", "65-red-fixtures", "70-skill-references", "71-skill-links", "72-claude-settings",
  "73-raw-xcodebuild", "74-merge-gate", "75-simulator-guard", "76-gate-no-skip", "80-commit-subject",
];

function root(t, extra = {}) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "impact-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const id of IDS) {
    fs.mkdirSync(path.join(dir, "scripts/verify/checks.d"), { recursive: true });
    fs.writeFileSync(path.join(dir, "scripts/verify/checks.d", id + ".sh"), "");
  }
  for (const [rel, body] of Object.entries(extra)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), body);
  }
  return dir;
}

const plan = (dir, rows, extra = {}) => impact.build({ root: dir, base: "a".repeat(40), head: "b".repeat(40), tree: "c".repeat(40), tier: "T3", gate: "full", track: "B", rows, changed: [], ...extra });

test("a row reaches the exact checks the gate runs for it", (t) => {
  const dir = root(t);
  const all = [...IDS].sort();
  assert.deepEqual(impact.rowChecks(["scripts/verify/verify-arch.sh"], dir), ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans"]);
  assert.deepEqual(impact.rowChecks(["scripts/verify/run-checks.sh --all"], dir), all);
  assert.deepEqual(impact.rowChecks(["scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,50-functions-tests"], dir), all.filter((id) => id !== "10-swiftlint" && id !== "50-functions-tests"));
  assert.deepEqual(impact.rowChecks(["scripts/verify/run-checks.sh --all --only 12-project-yml,74-merge-gate"], dir), ["12-project-yml", "74-merge-gate"]);
  assert.deepEqual(impact.rowChecks(["scripts/verify/run-checks.sh --all --only 12-project-yml,99-nothing"], dir), ["12-project-yml"], "an --only id the tree lacks reaches nothing");
  assert.deepEqual(impact.rowChecks(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit"], dir), ["50-functions-tests"]);
  assert.deepEqual(impact.rowChecks(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit"], dir), []);
  for (const row of ["node scripts/tools/generate-tokens.js --check", "scripts/verify/check-ds-catalog.sh", "node scripts/verify/check-localization-tables.js"]) {
    assert.deepEqual(impact.rowChecks([row], dir), ["41-tokens"], row);
  }
  assert.deepEqual(impact.rowChecks([], dir), []);
});

test("the canonical bytes have the fixed key order, sorted lists and no timestamp or absolute path", (t) => {
  const dir = root(t);
  const first = plan(dir, ["scripts/verify/run-checks.sh --all", "scripts/verify/verify-arch.sh"]);
  const second = plan(dir, ["scripts/verify/run-checks.sh --all", "scripts/verify/verify-arch.sh"]);
  assert.equal(first.canonical, second.canonical);
  assert.equal(first.sha, second.sha);
  assert.deepEqual(Object.keys(first.manifest), ["version", "base", "head", "tree", "tier", "gate", "track", "rows", "checks", "functionsTests", "pins", "quarantine"]);
  assert.deepEqual(first.manifest.rows, ["scripts/verify/run-checks.sh --all", "scripts/verify/verify-arch.sh"]);
  assert.deepEqual(first.manifest.checks, [...first.manifest.checks].sort());
  assert.doesNotMatch(first.canonical, /tmp|private|20\d\d-\d\d-\d\dT/);
  assert.match(first.sha, /^[0-9a-f]{64}$/);

  const unsorted = plan(dir, [], { checks: ["74-merge-gate", "10-swiftlint"] });
  assert.deepEqual(unsorted.manifest.checks, ["10-swiftlint", "74-merge-gate"]);
  assert.match(unsorted.canonical, /"checks":\["10-swiftlint","74-merge-gate"\]/);
});

test("the functions tests are selected only when the plan reaches check 50", (t) => {
  const seen = path.join(os.tmpdir(), "impact-seen-" + process.pid + ".txt");
  t.after(() => fs.rmSync(seen, { force: true }));
  const stub = 'const fs = require("node:fs");\nconst paths = fs.readFileSync(0, "utf8").split("\\0").filter(Boolean);\nfs.writeFileSync(process.env.IMPACT_SEEN, paths.join("|"));\nconsole.log("some\\nfunctions/test/b.test.js\\nfunctions/test/a.test.js");\n';
  const dir = root(t, { "scripts/verify/functions-test-deps.js": stub });
  const saved = process.env.IMPACT_SEEN;
  process.env.IMPACT_SEEN = seen;
  t.after(() => { if (saved === undefined) delete process.env.IMPACT_SEEN; else process.env.IMPACT_SEEN = saved; });

  const functions = plan(dir, ["scripts/verify/run-checks.sh --all"], { changed: ["functions/src/x.js"] });
  assert.deepEqual(functions.manifest.functionsTests, ["functions/test/a.test.js", "functions/test/b.test.js"]);
  assert.equal(fs.readFileSync(seen, "utf8"), "functions/src/x.js");
  fs.rmSync(seen, { force: true });
  const views = plan(dir, ["scripts/verify/verify-arch.sh"], { changed: ["parentodo-ios/Parentodo/Sources/Views/A.swift"] });
  assert.deepEqual(views.manifest.functionsTests, []);
  assert.equal(fs.existsSync(seen), false, "the selector ran for a plan that does not reach check 50");
});

test("the manifest lists every registry entry, owner and expiry, and does not depend on the date", (t) => {
  const registry = "scripts/a.test.js\thuman:x\t2099-12-31\treason\nscripts/b.test.js\tagent:claude:abcdef123456\t2000-01-01\told\n";
  const dir = root(t, { "scripts/a.test.js": "// test\n", "scripts/b.test.js": "// test\n", "scripts/verify/flaky-quarantine.txt": registry });
  const saved = process.env.PARENTODO_QUARANTINE_TODAY;
  t.after(() => { if (saved === undefined) delete process.env.PARENTODO_QUARANTINE_TODAY; else process.env.PARENTODO_QUARANTINE_TODAY = saved; });
  process.env.PARENTODO_QUARANTINE_TODAY = "2026-12-05";
  const before = plan(dir, ["scripts/verify/verify-arch.sh"]);
  process.env.PARENTODO_QUARANTINE_TODAY = "2100-01-01";
  const after = plan(dir, ["scripts/verify/verify-arch.sh"]);
  assert.deepEqual(before.manifest.quarantine, [["scripts/a.test.js", "human:x", "2099-12-31"], ["scripts/b.test.js", "agent:claude:abcdef123456", "2000-01-01"]]);
  assert.equal(before.canonical, after.canonical, "the manifest changed with the clock");
});

test("the full gate reaches every check in the tree, and design and calendar reach their rows", (t) => {
  const dir = root(t);
  const all = [...IDS].sort();
  assert.deepEqual(impact.rowChecks(GATES.full, dir), all);
  assert.deepEqual(impact.rowChecks(GATES.design, dir), all);
  assert.deepEqual(impact.rowChecks(GATES.calendar, dir), all);
  for (const tier of ["full", "design", "calendar"]) assert.ok(impact.rowChecks(GATES[tier], dir).includes("41-tokens"), tier + " lacks the design token row");
});

test("a selector that runs and fails fails the build closed", (t) => {
  const dir = root(t, { "scripts/verify/functions-test-deps.js": "process.exit(3);\n" });
  assert.throws(() => plan(dir, ["scripts/verify/run-checks.sh --all"], { changed: ["functions/src/x.js"] }), /functions-test-deps\.js --select failed/);
});

test("the manifest file mirrors the stamp ref and its bytes are the canonical JSON", (t) => {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "impact-repo-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: dir, encoding: "utf8" }).status, 0, args.join(" "));
  git("init", "-q");
  fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
  git("add", "a.txt");
  git("commit", "-q", "-m", "base");
  const tree = "d".repeat(40);
  const base = "e".repeat(40);
  assert.match(impact.manifestPath(dir, "harness", tree, base), /parentodo-gate-manifests\/harness\/d{40}\/e{40}\.json$/);
  assert.match(impact.manifestPath(dir, "full", tree, base), /parentodo-gate-manifests\/full\/d{40}\.json$/);
  const built = plan(dir, ["scripts/verify/verify-arch.sh"]);
  const written = impact.write(dir, "harness", tree, base, built.manifest);
  assert.equal(written.sha, built.sha);
  assert.equal(fs.readFileSync(written.path, "utf8"), built.canonical);
  assert.equal(fs.existsSync(written.path + ".tmp." + process.pid), false);
});
