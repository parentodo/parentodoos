const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const lib = path.join(__dirname, "harness-suite.sh");
const inputDigest = path.join(__dirname, "..", "..", "build", "lib", "input-digest.sh");
const gitEnv = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_")));

function repo(t, prefix) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), prefix)));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const init = spawnSync("git", ["init", "-q"], { cwd: root, encoding: "utf8", env: gitEnv });
  assert.equal(init.status, 0, init.stderr);
  return root;
}

function git(root, ...args) {
  const result = spawnSync("git", args, { cwd: root, encoding: "utf8", env: gitEnv });
  assert.equal(result.status, 0, args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

// Runs a snippet with the lib and the shared digest helper sourced, REPO naming the fixture.
function run(root, snippet) {
  return spawnSync("bash", ["-c", [
    "set -euo pipefail",
    `source "${inputDigest}"`,
    `source "${lib}"`,
    snippet,
  ].join("\n")], { encoding: "utf8", env: { ...gitEnv, REPO: root } });
}

function commitAll(root, message) {
  git(root, "add", "-A");
  git(root, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", message);
}

test("the closure record matches its own base, test list and digest only", (t) => {
  const root = repo(t, "parentodo-closure-");
  const written = run(root, 'harness_suite_closure_write "$REPO" base1 base_tree1 head_tree1 tests1 digest1 3');
  assert.equal(written.status, 0, written.stderr);
  const record = fs.readFileSync(path.join(root, ".git", "parentodo-script-tests.closure"), "utf8");
  assert.match(record, /^base=base1$/m);
  assert.match(record, /^base_tree=base_tree1$/m);
  assert.match(record, /^head_tree=head_tree1$/m);
  assert.match(record, /^count=3$/m);

  for (const [base, tests, digest, expected] of [
    ["base1", "tests1", "digest1", "match"],
    ["base2", "tests1", "digest1", "miss"],
    ["base1", "tests2", "digest1", "miss"],
    ["base1", "tests1", "digest2", "miss"],
  ]) {
    const checked = run(root, `if harness_suite_closure_matches "$REPO" '${base}' '${tests}' '${digest}'; then echo match; else echo miss; fi`);
    assert.equal(checked.status, 0, checked.stderr);
    assert.equal(checked.stdout.trim(), expected, `${base} ${tests} ${digest}`);
  }

  fs.rmSync(path.join(root, ".git", "parentodo-script-tests.closure"));
  const missing = run(root, 'if harness_suite_closure_matches "$REPO" base1 tests1 digest1; then echo match; else echo miss; fi');
  assert.equal(missing.status, 0, missing.stderr);
  assert.equal(missing.stdout.trim(), "miss", "a missing record must not match");
});

test("the landing base is the merge base with dev/build, and HEAD when the checkout has none", (t) => {
  const withBase = repo(t, "parentodo-closure-base-");
  fs.writeFileSync(path.join(withBase, "a"), "a\n");
  commitAll(withBase, "base");
  const base = git(withBase, "rev-parse", "HEAD");
  git(withBase, "checkout", "-qb", "lane");
  fs.writeFileSync(path.join(withBase, "b"), "b\n");
  commitAll(withBase, "lane");
  git(withBase, "branch", "dev/build", base);

  const found = run(withBase, 'harness_suite_landing_base "$REPO"');
  assert.equal(found.status, 0, found.stderr);
  assert.equal(found.stdout.trim(), base);

  const without = repo(t, "parentodo-closure-head-");
  fs.writeFileSync(path.join(without, "a"), "a\n");
  commitAll(without, "only");
  const head = git(without, "rev-parse", "HEAD");
  const fallback = run(without, 'harness_suite_landing_base "$REPO"');
  assert.equal(fallback.status, 0, fallback.stderr);
  assert.equal(fallback.stdout.trim(), head);

  const empty = repo(t, "parentodo-closure-empty-");
  const none = run(empty, 'harness_suite_landing_base "$REPO"');
  assert.equal(none.status, 0, none.stderr);
  assert.equal(none.stdout.trim(), "", "a checkout with no commit has no landing base");
});

test("the test list digest changes with the list and with a test's content", (t) => {
  const root = repo(t, "parentodo-closure-tests-");
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "a.test.js"), "// one\n");
  const digestOf = (lines) => {
    const result = run(root, `printf '%s\\n' ${lines} | harness_suite_tests_digest "$REPO"`);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout.trim(), /^[0-9a-f]{40}$/);
    return result.stdout.trim();
  };
  const one = digestOf("scripts/a.test.js");
  fs.writeFileSync(path.join(root, "scripts", "a.test.js"), "// two\n");
  assert.notEqual(digestOf("scripts/a.test.js"), one, "a test's content did not change the list digest");
  fs.writeFileSync(path.join(root, "scripts", "b.test.js"), "// b\n");
  assert.notEqual(digestOf("scripts/a.test.js scripts/b.test.js"), one, "a new test did not change the list digest");
  const missing = run(root, "printf '%s\\n' scripts/nope.test.js | harness_suite_tests_digest \"$REPO\"");
  assert.notEqual(missing.status, 0, "a missing test must fail the digest");
});
