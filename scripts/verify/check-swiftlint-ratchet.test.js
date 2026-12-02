const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const r = require("./check-swiftlint-ratchet");

const REPO_ROOT = path.resolve(__dirname, "../..");
const CONFIG = path.join(REPO_ROOT, "parentodo-ios/.swiftlint.yml");
const RATCHET = path.join(__dirname, "swiftlint-ratchet.json");
const yml = fs.readFileSync(CONFIG, "utf8");
const rules = r.parseCustomRules(yml);

// The line fd09c196 added to Views/Auth/LoginSheet.swift:97, a raw font in a View.
const RAW_FONT_LINE = "            .font(.system(size: providerLabelSize, weight: .medium))";

function sources(files) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "ratchet-src-")));
  for (const [rel, body] of Object.entries(files)) {
    const file = path.join(root, rel);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, body);
  }
  return root;
}

const viewWith = (lines) =>
  "import SwiftUI\n\nstruct Fixture: View {\n    let providerLabelSize: CGFloat = 17\n    var body: some View {\n        Text(\"a\")\n" +
  lines.join("\n") + "\n    }\n}\n";

function ratchetFor(files) {
  const ratchet = { rules: { view_raw_font: files } };
  const yml2 = r.rewriteConfig(yml, { rules: { ...JSON.parse(fs.readFileSync(RATCHET, "utf8")).rules, view_raw_font: files } });
  return { ratchet, rules: r.parseCustomRules(yml2) };
}

test("today's tree matches swiftlint-ratchet.json", () => {
  const run = spawnSync(process.execPath, [path.join(__dirname, "check-swiftlint-ratchet.js"), "--all"], { encoding: "utf8" });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /no drift/);
});

test("fd09c196: a second raw font in a recorded file fails as growth", () => {
  const dir = sources({ "Views/Auth/LoginSheet.swift": viewWith([RAW_FONT_LINE, RAW_FONT_LINE]) });
  const { ratchet, rules: rr } = ratchetFor({ "Views/Auth/LoginSheet.swift": { count: 1, reason: "provider label" } });
  const counts = r.lintCounts(rr, ["view_raw_font"], dir);
  const { problems } = r.compare(ratchet, counts, rr);
  assert.ok(problems.some((p) => /view_raw_font grew in Views\/Auth\/LoginSheet\.swift from 1 to 2 at parentodo-ios\/Parentodo\/Sources\/Views\/Auth\/LoginSheet\.swift:\d+, parentodo-ios\/.*Fix: Text\(\.\.\.\)\.dsText/.test(p)), problems.join("\n"));
  const { refused } = r.update(ratchet, counts);
  assert.equal(refused.length, 1, "--update never raises a count");
});

test("fd09c196: the same raw font in a file with no entry fails as a new site", () => {
  const dir = sources({ "Views/Fixture/New.swift": viewWith([RAW_FONT_LINE]) });
  const { ratchet, rules: rr } = ratchetFor({ "Views/Auth/LoginSheet.swift": { count: 1, reason: "provider label" } });
  const { problems } = r.compare(ratchet, r.lintCounts(rr, ["view_raw_font"], dir), rr);
  assert.ok(problems.some((p) => /has a new site at parentodo-ios\/Parentodo\/Sources\/Views\/Fixture\/New\.swift:\d+\. Fix: .*Do not add the file/.test(p)), problems.join("\n"));
});

test("a fixed site fails until the count is lowered, and --update lowers it", () => {
  const dir = sources({ "Views/Auth/LoginSheet.swift": viewWith([RAW_FONT_LINE]) });
  const { ratchet, rules: rr } = ratchetFor({ "Views/Auth/LoginSheet.swift": { count: 2, reason: "provider label" } });
  const counts = r.lintCounts(rr, ["view_raw_font"], dir);
  const { problems } = r.compare(ratchet, counts, rr);
  assert.ok(problems.some((p) => /has 1 sites in Views\/Auth\/LoginSheet\.swift but .* says 2\. Fix: run .*--update/.test(p)), problems.join("\n"));
  const { next, refused } = r.update(ratchet, counts);
  assert.deepEqual(refused, []);
  assert.equal(next.rules.view_raw_font["Views/Auth/LoginSheet.swift"].count, 1);
});

test("an entry with no reason fails", () => {
  const { ratchet, rules: rr } = ratchetFor({ "Views/Auth/LoginSheet.swift": { count: 1, reason: " " } });
  const counts = { view_raw_font: { "Views/Auth/LoginSheet.swift": { count: 1, lines: [9] } } };
  const { problems } = r.compare(ratchet, counts, rr);
  assert.ok(problems.some((p) => /has no reason for Views\/Auth\/LoginSheet\.swift/.test(p)), problems.join("\n"));
});

test("an excluded list edited by hand, without the JSON, fails", () => {
  const ratchet = JSON.parse(fs.readFileSync(RATCHET, "utf8"));
  const extra = yml.replace(r.EXCLUDED_MARKER + "\n    excluded:\n", r.EXCLUDED_MARKER + "\n    excluded:\n      - \".*/Parentodo/Sources/Views/Main/HomeView\\\\.swift$\"\n");
  assert.notEqual(extra, yml);
  const rr = r.parseCustomRules(extra);
  const counts = r.lintCounts(rr, Object.keys(ratchet.rules));
  const { problems } = r.compare(ratchet, counts, rr);
  assert.ok(problems.some((p) => /excluded list of \w+ in parentodo-ios\/\.swiftlint\.yml does not match/.test(p)), problems.join("\n"));
});

// A lane push calls the check with --staged over the pushed range, so a change to the checker itself has to run it.
test("--staged runs for a Swift source, the config, the ratchet file and the checker, and for nothing else", () => {
  for (const file of ["parentodo-ios/Parentodo/Sources/Any/New.swift", "parentodo-ios/.swiftlint.yml", "scripts/verify/swiftlint-ratchet.json", "scripts/verify/check-swiftlint-ratchet.js"]) {
    assert.ok(r.relevant(["docs/a.md", file]), file);
  }
  assert.ok(!r.relevant(["docs/a.md", "parentodo-ios/ParentodoTests/A.swift", "scripts/verify/run-checks.sh"]));
});

// Review r5 of hooks-targeted: a lane push runs this check with --staged over the pushed range. "git mv" of a ratcheted
// file out of Sources listed only the new path, so --staged passed a tree that --all fails.
test("--staged judges a staged rename out of Sources the same way --all does", (t) => {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "ratchet-mv-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const listed = [...new Set(Object.values(JSON.parse(fs.readFileSync(RATCHET, "utf8")).rules).flatMap((files) => Object.keys(files)))];
  const lib = fs.readdirSync(path.join(__dirname, "lib")).map((name) => "scripts/verify/lib/" + name);
  for (const rel of ["scripts/verify/check-swiftlint-ratchet.js", "scripts/verify/swiftlint-ratchet.json", "parentodo-ios/.swiftlint.yml", ...lib, ...listed.map((f) => "parentodo-ios/Parentodo/Sources/" + f)]) {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.copyFileSync(path.join(REPO_ROOT, rel), path.join(repo, rel));
  }
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" };
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: repo, env }).status, 0, args.join(" "));
  const check = (mode) => spawnSync(process.execPath, [path.join(repo, "scripts/verify/check-swiftlint-ratchet.js"), mode], { cwd: repo, encoding: "utf8", env });
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  const base = check("--all");
  assert.equal(base.status, 0, base.stdout + base.stderr);
  fs.mkdirSync(path.join(repo, "parentodo-ios/Moved"));
  git("mv", "parentodo-ios/Parentodo/Sources/" + listed[0], "parentodo-ios/Moved/" + path.basename(listed[0]));
  const all = check("--all");
  const staged = check("--staged");
  assert.equal(all.status, 1, all.stdout + all.stderr);
  assert.equal(staged.status, all.status, "--staged passed a rename that --all fails: " + staged.stdout + staged.stderr);
  assert.ok((staged.stdout + staged.stderr).includes(listed[0]), staged.stdout + staged.stderr);
});

test("rewriting the config from today's JSON changes nothing", () => {
  const ratchet = JSON.parse(fs.readFileSync(RATCHET, "utf8"));
  assert.equal(r.rewriteConfig(yml, ratchet), yml);
});

test("every ratchet rule exists in .swiftlint.yml and blocks at error", () => {
  const ratchet = JSON.parse(fs.readFileSync(RATCHET, "utf8"));
  for (const id of Object.keys(ratchet.rules)) {
    assert.ok(rules.has(id), id);
    assert.equal(rules.get(id).severity, "error", id);
  }
});
