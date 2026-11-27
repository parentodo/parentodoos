"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");

const REPO = path.resolve(__dirname, "../..");
const TOKEN_DIR = "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens";
const FILES = [
  "tokens/tokens.json",
  `${TOKEN_DIR}/DSColor.swift`,
  `${TOKEN_DIR}/DSFont.swift`,
  `${TOKEN_DIR}/DSDimension.swift`,
  "scripts/tools/generate-tokens.js",
  "scripts/tools/check-token-contrast.js",
  "scripts/tools/token-contrast-pairs.json",
  "scripts/tools/token-contrast-baseline.json",
  "scripts/verify/checks.d/41-tokens.sh",
  "scripts/verify/lib/changed-paths.js",
  "scripts/verify/lib/select.js",
  "scripts/verify/lib/select.sh",
];
const g = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8" });

function repoWithTokens(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "tokens-hook-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  g(root, "init", "-q");
  g(root, "config", "user.email", "t@example.com");
  g(root, "config", "user.name", "t");
  for (const f of FILES) {
    fs.mkdirSync(path.dirname(path.join(root, f)), { recursive: true });
    fs.copyFileSync(path.join(REPO, f), path.join(root, f));
  }
  g(root, "add", "-A");
  g(root, "commit", "-qm", "base");
  return root;
}

const hook = (root, mode) => spawnSync("bash", [path.join(root, "scripts/verify/checks.d/41-tokens.sh"), mode], { cwd: root, encoding: "utf8" });

test("staged: tokens.json staged while the generated files are not fails and names the fix", (t) => {
  const root = repoWithTokens(t);
  const file = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(file, "utf8"));
  tokens.font[0].size += 1;
  fs.writeFileSync(file, JSON.stringify(tokens, null, 2) + "\n");
  g(root, "add", "tokens/tokens.json");
  const r = hook(root, "--staged");
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, new RegExp(`^TOKENS: ${TOKEN_DIR}/DSFont\\.swift does not match tokens/tokens\\.json.* at ${TOKEN_DIR}/DSFont\\.swift:1\\. Fix: .*[Cc]hange tokens/tokens\\.json, then run: node scripts/tools/generate-tokens\\.js`, "m"));
  assert.doesNotMatch(r.stderr, /^error: \[TOKENS\]/m);
});

test("staged: a working-tree regeneration that is not staged does not hide the stale index", (t) => {
  const root = repoWithTokens(t);
  const file = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(file, "utf8"));
  tokens.font[0].size += 1;
  fs.writeFileSync(file, JSON.stringify(tokens, null, 2) + "\n");
  g(root, "add", "tokens/tokens.json");
  spawnSync(process.execPath, [path.join(root, "scripts/tools/generate-tokens.js")], { cwd: root });
  assert.equal(hook(root, "--all").status, 0, "the working tree is fresh");
  assert.equal(hook(root, "--staged").status, 1, "the index is not");
  g(root, "add", "-A");
  assert.equal(hook(root, "--staged").status, 0, "staging the regenerated files fixes it");
});

// Review misc-r2 should-fix 2: "git diff | tr | grep -q" under pipefail. grep -q stops at the first match, tr dies of
// SIGPIPE, and the check read that as "no token file staged" and passed a stale token commit with enough other files.
test("staged: a stale token commit with thousands of other staged files is still refused", (t) => {
  const root = repoWithTokens(t);
  const file = path.join(root, "tokens/tokens.json");
  const tokens = JSON.parse(fs.readFileSync(file, "utf8"));
  tokens.font[0].size += 1;
  fs.writeFileSync(file, JSON.stringify(tokens, null, 2) + "\n");
  g(root, "add", "tokens/tokens.json");
  const blob = execFileSync("git", ["hash-object", "-w", "--stdin"], { cwd: root, input: "x\n", encoding: "utf8" }).trim();
  const many = Array.from({ length: 6000 }, (_, i) => `100644 ${blob}\tzz/${"padding-".repeat(8)}${i}.txt\n`).join("");
  execFileSync("git", ["update-index", "--index-info"], { cwd: root, input: many });
  const r = hook(root, "--staged");
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, /^TOKENS: .*DSFont\.swift does not match tokens\/tokens\.json/m);
});

test("staged: a tokens.json the generator cannot read fails with the generator's own words", (t) => {
  const root = repoWithTokens(t);
  fs.writeFileSync(path.join(root, "tokens/tokens.json"), "{\n");
  g(root, "add", "tokens/tokens.json");
  const r = hook(root, "--staged");
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stderr, /SyntaxError/);
  // The crash is a finding of this check, in the folder's contract form: before, the stack trace was all it printed.
  assert.match(r.stderr, /^TOKENS: the generator stopped before it compared the token files \(SyntaxError: .*\) at tokens\/tokens\.json:1\. Fix: \S/m);
});

// Second attack (2026-11-27): only a line that began "<Name>Error: " was taken for the crash, so any other crash got
// the reason "it printed no error line". The generator here is a stub: the wrapper's contract line is what is judged.
function crash(t, generator) {
  const root = repoWithTokens(t);
  fs.writeFileSync(path.join(root, "scripts/tools/generate-tokens.js"), generator);
  g(root, "add", "scripts/tools/generate-tokens.js");
  const r = hook(root, "--staged");
  assert.equal(r.status, 1, r.stdout + r.stderr);
  return r.stderr;
}
const stopped = (why) => new RegExp("^TOKENS: the generator stopped before it compared the token files \\(" + why + "\\) at tokens/tokens\\.json:1\\. Fix: \\S", "m");

test("staged: a generator crash is named by its own error line, whatever the error is called", (t) => {
  const coded = crash(t, 'require("node:fs").readFileSync(undefined);\n');
  assert.match(coded, stopped('TypeError \\[ERR_INVALID_ARG_TYPE\\]: The "path" argument must be .*'));
  assert.doesNotMatch(coded, /it printed no error line|must be valid JSON/);

  const named = crash(t, 'class TokensProblem extends Error {}\nTokensProblem.prototype.name = "TokensProblem";\nthrow new TokensProblem("no palette");\n');
  assert.match(named, stopped("TokensProblem: no palette"));
});

test("staged: a generator that stops with no stack trace is named by its exit status", (t) => {
  assert.match(crash(t, "process.exit(7);\n"), stopped("exit 7, and it printed nothing"));
  assert.match(crash(t, 'console.error("palette missing");\nprocess.exit(9);\n'), stopped("exit 9 with no stack trace; its last line: palette missing"));
});

test("staged: an unrelated commit is not checked", (t) => {
  const root = repoWithTokens(t);
  fs.writeFileSync(path.join(root, "README.md"), "x\n");
  g(root, "add", "README.md");
  assert.equal(hook(root, "--staged").status, 0);
});
