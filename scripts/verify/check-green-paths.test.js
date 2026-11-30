const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const CHECKER = path.join(__dirname, "check-green-paths.js");
const FIXTURES = path.join(__dirname, "fixtures", "green-paths");
const COUNTS = "scripts/verify/green-ok-counts.json";
const D = "scripts/verify/checks.d/";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_CHECK_SKIP_DIR", "PARENTODO_CHECK_NAME"]) delete env[name];

const fixture = (name) => fs.readFileSync(path.join(FIXTURES, name), "utf8");
const counts = (rules) => JSON.stringify({ rules }, null, 2) + "\n";
const QUIET = "#!/bin/bash\ntrue\n";
const QUIET_CHECK = "#!/bin/bash\nset -euo pipefail\nnode judge.js\n";
const OUTSIDE = { "scripts/verify/run-checks.sh": QUIET, "scripts/verify/run-merge-gate.sh": QUIET, "scripts/build/local-build.sh": QUIET, "scripts/verify/lib/select.sh": "true\n", "scripts/verify/lib/run-check.sh": "true\n", "scripts/verify/preflight/script-test-files.sh": "true\n", "scripts/verify/check-doc-source-paths.sh": "true\n" };

function tree(t, files) {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-green-paths-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout;
  };
  const put = (more) => {
    for (const [file, content] of Object.entries(more)) {
      fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
      fs.writeFileSync(path.join(repo, file), content);
    }
  };
  git("init", "-q", "-b", "lane");
  put({ ...OUTSIDE, ...files });
  git("add", "-A");
  const run = (mode = "--all") => {
    const result = spawnSync(process.execPath, [CHECKER, mode], { cwd: repo, encoding: "utf8", env: { ...env, PARENTODO_CHECK_ROOT: repo } });
    return { status: result.status, out: result.stdout + result.stderr };
  };
  return { repo, git, put, run, commit: () => git("commit", "-q", "-m", "base") };
}

const escape = (text) => text.replace(/[.*+?^$()|[\]{}\\]/g, "\\$&");
const finding = (id, phrase, at) => new RegExp("^" + id + ": .*" + escape(phrase) + ".* at " + escape(at) + "\\. Fix: \\S", "m");
const lines = (out, id) => out.split("\n").filter((line) => line.startsWith(id + ": "));

test("GREEN-PATH: the exit 0 of 80-commit-subject.sh at 99c7fa85 ends the check before its last statement", (t) => {
  const { run } = tree(t, { [D + "80-commit-subject.sh"]: fixture("80-commit-subject-99c7fa85.sh.fixture") });
  const result = run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("GREEN-PATH", '"exit 0" ends the check before its last statement', D + "80-commit-subject.sh:10"));
  assert.match(result.out, /select_staged <ID> -- <pathspec>.*# green-ok: <why>.*green-ok-counts\.json/);
  assert.equal(lines(result.out, "GREEN-PATH").length, 1, result.out);
});

test("GREEN-PATH: an exit under a staged listing cannot be silenced (12 and 10 at 99c7fa85)", (t) => {
  const twelve = fixture("12-project-yml-99c7fa85.sh.fixture");
  const staged = finding("GREEN-PATH", '"exit 0" under a staged listing', D + "12-project-yml.sh:10");
  const plain = tree(t, { [D + "12-project-yml.sh"]: twelve }).run();
  assert.equal(plain.status, 1, plain.out);
  assert.match(plain.out, staged);
  assert.match(plain.out, /no "# green-ok" marker silences that, at .*12-project-yml\.sh:10\. Fix: call select_staged/);

  const marked = twelve.replace("&& exit 0 ;;\n", "&& exit 0 ;;  # green-ok: nothing staged\n");
  assert.notEqual(marked, twelve);
  const silenced = tree(t, { [D + "12-project-yml.sh"]: marked, [COUNTS]: counts({ "GREEN-PATH": { [D + "12-project-yml.sh"]: { count: 1 } } }) }).run();
  assert.equal(silenced.status, 1, silenced.out);
  assert.match(silenced.out, staged);
  assert.doesNotMatch(silenced.out, /silences nothing/, "the marker on a staged exit is one finding, not also an orphan");

  const ten = tree(t, { [D + "10-swiftlint.sh"]: fixture("10-swiftlint-99c7fa85.sh.fixture") }).run();
  assert.match(ten.out, finding("GREEN-PATH", '"exit 0" under a staged listing', D + "10-swiftlint.sh:21"));
  assert.match(ten.out, finding("GREEN-PATH", "ends the check before its last statement", D + "10-swiftlint.sh:33"));
  assert.match(ten.out, finding("GREEN-PATH", "ends the check before its last statement", D + "10-swiftlint.sh:35"));
});

test("SWALLOWED-RESULT: the grep || true of 12-project-yml.sh:16 at 99c7fa85, where a read error passed as no match", (t) => {
  const { run } = tree(t, { [D + "12-project-yml.sh"]: fixture("12-project-yml-99c7fa85.sh.fixture") });
  const result = run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| true" throws away the exit of grep', D + "12-project-yml.sh:16"));
  assert.match(result.out, /SWALLOWED-RESULT: .*12-project-yml\.sh:16\. Fix: keep the status \(out="\$\(cmd\)" \|\| rc=\$\?\)/);
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["16", "34", "59"]);
});

test("SWALLOWED-RESULT reads script-test-files.sh, the list of script tests the gate and the red-fixture proof share", (t) => {
  const { run } = tree(t, { "scripts/verify/preflight/script-test-files.sh": 'script_test_files() {\n  listing="$(find "$1" -name x)" || true\n  printf "%s\\n" "$listing"\n}\n' });
  const result = run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| true" throws away the exit of find', "scripts/verify/preflight/script-test-files.sh:2"));
});

test("SWALLOWED-RESULT reads check-doc-source-paths.sh, the scan check 13 runs", (t) => {
  const file = "scripts/verify/check-doc-source-paths.sh";
  const result = tree(t, { [file]: "set -euo pipefail\nwhile IFS= read -r doc; do echo \"$doc\"; done < <(git ls-files '*.md')\n" }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"< <(git ...)" feeds a loop or a command from a process substitution', file + ":2"));
});

test("SWALLOWED-RESULT is read from the right of ||: exit 0, return 0 and an assignment that keeps no failure", (t) => {
  const tokens = tree(t, { [D + "41-tokens.sh"]: fixture("41-tokens-99c7fa85.sh.fixture") }).run();
  assert.equal(tokens.status, 1, tokens.out);
  assert.match(tokens.out, finding("SWALLOWED-RESULT", '"|| exit 0" after grep on a staged listing', D + "41-tokens.sh:15"));
  assert.match(tokens.out, finding("SWALLOWED-RESULT", '"|| true" throws away the exit of node', D + "41-tokens.sh:22"));
  assert.doesNotMatch(tokens.out, /^GREEN-PATH: /m, "the || exit 0 is one finding, and exit $rc is the last statement");

  const runner = "#!/bin/bash\nset -euo pipefail\nlookup() {\n  out=\"$(node stamps.js lookup)\" || return 0\n}\nanswer=\"$(node select.js)\" || answer=\"\"\nlookup\n";
  const outside = tree(t, { "scripts/verify/run-checks.sh": runner }).run();
  assert.equal(outside.status, 1, outside.out);
  assert.match(outside.out, finding("SWALLOWED-RESULT", '"|| return 0" throws away the exit of node', "scripts/verify/run-checks.sh:4"));
  assert.match(outside.out, finding("SWALLOWED-RESULT", '"|| answer=" throws away the exit of node', "scripts/verify/run-checks.sh:6"));
});

test("what keeps a result, prints, cleans up or tests passes; so does a last-statement exit and a failing exit", (t) => {
  const check = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    'case "${1:-}" in --staged|--all) ;; *) echo usage >&2; exit 2 ;; esac',
    'note="building once"',
    "{ printf '%s\\n' \"$note\" >&3; } 2>/dev/null || printf '%s\\n' \"$note\" >&2",
    '[ -z "$(git status --porcelain 2>/dev/null || echo dirty)" ] && echo clean',
    "status=0",
    'out="$(node check.js)" || status=$?',
    "rc=0",
    "node other.js || rc=1",
    'touch "$cache" 2>/dev/null || true',
    'rm -rf "$stage" || true',
    '[ -n "$out" ] || [ "$rc" -eq 0 ] || true',
    "node third.js || exit",
    "node fourth.js || exit 1",
    'if [ "$status" -ne 0 ]; then printf \'%s\\n\' "$out"; exit 1; fi',
    'exit "$rc"',
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-fine.sh"]: check }).run();
  assert.equal(result.status, 0, result.out);
  assert.equal(result.out, "");
});

test("an exit whose status the lint cannot read, and a bare exit, are flagged before the last statement", (t) => {
  const check = '#!/usr/bin/env bash\nset -euo pipefail\nstatus=0\nnode a.js || status=$?\n[ "$status" -eq 0 ] && exit\nif [ -n "${SKIP:-}" ]; then exit "$status"; fi\nnode b.js\n';
  const result = tree(t, { [D + "40-odd.sh"]: check }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("GREEN-PATH", 'a bare "exit" ends the check', D + "40-odd.sh:5"));
  assert.match(result.out, finding("GREEN-PATH", '"exit $" ends the check', D + "40-odd.sh:6"));
});

const MODES = '#!/usr/bin/env bash\nset -euo pipefail\ncase "${1:-}" in\n  --staged|--all) exit 0 ;;  # green-ok: reads only a commit message\n  *) echo usage >&2; exit 2 ;;\nesac\nnode judge.js "$2"\n';

test("the ratchet: a marker passes only with its count, and a count only with its marker", (t) => {
  const file = D + "80-modes.sh";
  const both = tree(t, { [file]: MODES, [COUNTS]: counts({ "GREEN-PATH": { [file]: { count: 1 } } }) }).run();
  assert.equal(both.status, 0, both.out);

  const noRaise = tree(t, { [file]: MODES }).run();
  assert.equal(noRaise.status, 1, noRaise.out);
  assert.match(noRaise.out, finding("GREEN-PATH", file + ' has 1 "# green-ok" on a GREEN-PATH hit and ' + COUNTS + " says 0", COUNTS + ":1"));
  assert.match(noRaise.out, /Fix: set the count to 1 in the same commit as the marker/);
  assert.doesNotMatch(noRaise.out, /ends the check before/, "the marker silenced the exit; only the count is wrong");

  const noMarker = tree(t, { [file]: MODES.replace(/  # green-ok: .*/, "").replace("exit 0", "exit 3"), [COUNTS]: counts({ "GREEN-PATH": { [file]: { count: 1 } } }) }).run();
  assert.equal(noMarker.status, 1, noMarker.out);
  assert.match(noMarker.out, finding("GREEN-PATH", file + ' has 0 "# green-ok" on a GREEN-PATH hit and ' + COUNTS + " says 1", COUNTS + ":4"));
  assert.match(noMarker.out, /Fix: delete that entry/);

  const tooHigh = tree(t, { [file]: MODES, [COUNTS]: counts({ "GREEN-PATH": { [file]: { count: 2 } } }) }).run();
  assert.match(tooHigh.out, finding("GREEN-PATH", "has 1 \"# green-ok\" on a GREEN-PATH hit and " + COUNTS + " says 2", COUNTS + ":4"));
  assert.match(tooHigh.out, /Fix: lower the count to 1/);

  const wrongRule = tree(t, { [file]: MODES, [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 1 } } }) }).run();
  assert.match(wrongRule.out, finding("GREEN-PATH", "says 0", COUNTS + ":1"));
  assert.match(wrongRule.out, finding("SWALLOWED-RESULT", "has 0 \"# green-ok\" on a SWALLOWED-RESULT hit and " + COUNTS + " says 1", COUNTS + ":4"));
});

test("a marker that silences nothing is a finding: an orphan, no reason, and one marker for two hits", (t) => {
  const file = D + "40-marks.sh";
  const orphan = tree(t, { [file]: "#!/usr/bin/env bash\nset -euo pipefail\necho hi  # green-ok: nothing on this line needs it\nnode judge.js\n" }).run();
  assert.equal(orphan.status, 1, orphan.out);
  assert.match(orphan.out, finding("GREEN-PATH", 'the "# green-ok" comment silences nothing', file + ":3"));

  const outside = tree(t, { "scripts/verify/run-merge-gate.sh": "#!/bin/bash\n# green-ok: a comment line of its own\ntrue\n" }).run();
  assert.match(outside.out, finding("SWALLOWED-RESULT", 'the "# green-ok" comment silences nothing', "scripts/verify/run-merge-gate.sh:2"));

  const noReason = tree(t, { [file]: '#!/usr/bin/env bash\nset -euo pipefail\n[ -n "${1:-}" ] || exit 0  # green-ok:\nnode judge.js\n' }).run();
  assert.match(noReason.out, finding("GREEN-PATH", 'the "# green-ok" comment gives no reason', file + ":3"));
  assert.match(noReason.out, finding("GREEN-PATH", '"exit 0" ends the check before its last statement', file + ":3"));

  const two = tree(t, { [file]: "#!/usr/bin/env bash\nset -euo pipefail\nnode a.js || true; node b.js || true  # green-ok: b only warms a cache\nnode judge.js\n", [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 1 } } }) }).run();
  assert.equal(two.status, 1, two.out);
  assert.deepEqual(lines(two.out, "SWALLOWED-RESULT").length, 1, two.out);
  assert.match(two.out, finding("SWALLOWED-RESULT", '"|| true" throws away the exit of node', file + ":3"));
});

test("a count file that cannot be trusted fails: a key listed twice, an unknown rule, a count of 0", (t) => {
  const file = D + "80-modes.sh";
  const twice = '{\n  "rules": {\n    "GREEN-PATH": {\n      "' + file + '": { "count": 1 },\n      "' + file + '": { "count": 2 }\n    }\n  }\n}\n';
  assert.match(tree(t, { [file]: MODES, [COUNTS]: twice }).run().out, finding("GREEN-PATH", 'lists "' + file + '" twice', COUNTS + ":5"));
  assert.match(tree(t, { [file]: MODES, [COUNTS]: counts({ "GREEN-PATHS": { [file]: { count: 1 } } }) }).run().out, finding("GREEN-PATH", 'names the rule "GREEN-PATHS"', COUNTS + ":3"));
  assert.match(tree(t, { [file]: MODES, [COUNTS]: counts({ "GREEN-PATH": { [file]: { count: 0 } } }) }).run().out, finding("GREEN-PATH", "a count that is not a whole number of 1 or more", COUNTS + ":4"));
  assert.match(tree(t, { [file]: MODES, [COUNTS]: "{ rules" }).run().out, finding("GREEN-PATH", "is not JSON", COUNTS + ":1"));
});

test("a file the parser cannot read, and a scope path that matches no file, are findings", (t) => {
  const broken = tree(t, { [D + "40-broken.sh"]: "#!/usr/bin/env bash\nif then\n" }).run();
  assert.equal(broken.status, 1, broken.out);
  assert.match(broken.out, finding("GREEN-PATH", "the shell parser cannot read this file", D + "40-broken.sh:2"));

  const gone = tree(t, { [D + "40-gone.sh"]: '#!/usr/bin/env bash\nset -euo pipefail\n[ -n "$1" ] || exit 0\nnode judge.js\n' });
  fs.rmSync(path.join(gone.repo, D + "40-gone.sh"));
  const unread = gone.run("--all");
  assert.equal(unread.status, 1, unread.out);
  assert.match(unread.out, finding("GREEN-PATH", "could not be read", D + "40-gone.sh:1"));

  const moved = tree(t, { [D + "40-fine.sh"]: "#!/usr/bin/env bash\nset -euo pipefail\nnode judge.js\n" });
  moved.git("rm", "-q", "--cached", "scripts/build/local-build.sh");
  const all = moved.run("--all");
  assert.equal(all.status, 1, all.out);
  assert.match(all.out, finding("SWALLOWED-RESULT", "the pathspec scripts/build/local-build.sh matches no tracked file", "scripts/verify/check-green-paths.js:1"));
});

test("--staged skips with a record when nothing in its scope is staged, and reads the whole scope from the index when something is", (t) => {
  const file = D + "80-modes.sh";
  const repo = tree(t, { [file]: MODES.replace(/  # green-ok: .*/, ""), "docs/a.md": "a\n" });
  repo.commit();
  repo.put({ "docs/a.md": "b\n" });
  repo.git("add", "-A");
  const skipped = repo.run("--staged");
  assert.equal(skipped.status, 0, skipped.out);
  assert.match(skipped.out, /^skipped: GREEN-PATH: nothing staged under /m);

  repo.put({ [COUNTS]: counts({}) });
  repo.git("add", "-A");
  const counted = repo.run("--staged");
  assert.equal(counted.status, 1, counted.out);
  assert.match(counted.out, finding("GREEN-PATH", '"exit 0" ends the check before its last statement', file + ":4"));

  repo.put({ [file]: "#!/usr/bin/env bash\nset -euo pipefail\nnode judge.js\n" });
  assert.equal(repo.run("--staged").status, 1);
  repo.git("add", "-A");
  const fixed = repo.run("--staged");
  assert.equal(fixed.status, 0, fixed.out);
});

test("SWALLOWED-RESULT: a print after || keeps no result; only the descriptor-3 idiom and a print inside a command substitution pass", (t) => {
  const check = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    'node check.js || echo "check failed" >&2',
    "node other.js || printf 'warning: %s\\n' other",
    "{ printf '%s\\n' note >&3; } 2>/dev/null || printf '%s\\n' note >&2",
    'state="$(git status --porcelain 2>/dev/null || echo dirty)"',
    'echo "$state"',
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-prints.sh"]: check }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| echo ..." throws away the exit of node', D + "40-prints.sh:3"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| printf ..." throws away the exit of node', D + "40-prints.sh:4"));
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["3", "4"]);
});

test("SWALLOWED-RESULT: a status saved after || and never read afterwards is a swallowed result", (t) => {
  const unread = "#!/usr/bin/env bash\nset -euo pipefail\nstatus=0\nnode check.js || status=$?\nnode other.js || rc=1\nexit 0\n";
  const result = tree(t, { [D + "40-unread.sh"]: unread }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| status=..." saves the exit of node in status, and nothing reads status after it', D + "40-unread.sh:4"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| rc=..." saves the exit of node in rc, and nothing reads rc after it', D + "40-unread.sh:5"));
  assert.match(result.out, /40-unread\.sh:4\. Fix: fail on the saved status \(if \[ "\$status" -ne 0 \]/);

  const read = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    "a=0; b=0; c=0; d=0",
    "node one.js || a=$?",
    "node two.js || b=$?",
    "for f in x y; do",
    '  [ "$c" -eq 0 ] || break',
    '  node "$f" || c=1',
    "done",
    "judge() { node four.js || d=$?; }",
    "judge",
    "if (( b != 0 )); then echo two >&2; fi",
    'exit "$((a + d))"',
    "",
  ].join("\n");
  const kept = tree(t, { [D + "40-read.sh"]: read }).run();
  assert.equal(kept.status, 0, kept.out);
});

test("SWALLOWED-RESULT: set +e is a finding unless a marker with its count silences it", (t) => {
  const file = D + "40-errexit.sh";
  const off = "#!/usr/bin/env bash\nset -euo pipefail\nset +e\nnode check.js\nset +o errexit\nset +eu\nset +x\nset +o pipefail\nexit 0\n";
  const result = tree(t, { [file]: off }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"set +e" lets every command after it fail without stopping the script', file + ":3"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"set +o errexit" lets every command', file + ":5"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"set +eu" lets every command', file + ":6"));
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["3", "5", "6"]);

  const weak = "#!/usr/bin/env bash\nset -euo pipefail\nset +e  # green-ok: the loop below collects every status itself\nnode check.js\nrc=$?\nexit \"$rc\"\n";
  const refused = tree(t, { [file]: weak, [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 1 } } }) }).run();
  assert.equal(refused.status, 1, refused.out);
  assert.match(refused.out, finding("SWALLOWED-RESULT", 'its "# green-ok" reason does not say that the marker silences every later line', file + ":3"));
  assert.doesNotMatch(refused.out, /silences nothing/, "the weak marker is one finding, not also an orphan");

  const marked = weak.replace("the loop below collects every status itself", "every later line runs past a failure, and the rc line below reads the one status that is a result");
  assert.notEqual(marked, weak);
  const silenced = tree(t, { [file]: marked, [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 1 } } }) }).run();
  assert.equal(silenced.status, 0, silenced.out);
  const noCount = tree(t, { [file]: marked }).run();
  assert.equal(noCount.status, 1, noCount.out);
  assert.match(noCount.out, finding("SWALLOWED-RESULT", file + ' has 1 "# green-ok" on a SWALLOWED-RESULT hit and ' + COUNTS + " says 0", COUNTS + ":1"));
});

test("SWALLOWED-RESULT: a status saved inside a pipeline, a subshell or a command substitution is lost when that part ends", (t) => {
  const lost = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    "rc=0",
    'git ls-files | while IFS= read -r f; do node "$f" || rc=1; done',
    "( node a.js || rc=1 )",
    'out="$(node b.js || rc=$?; echo done)"',
    'echo "$out"',
    'exit "$rc"',
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-lost.sh"]: lost }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| rc=..." saves the exit of node in rc inside a pipeline', D + "40-lost.sh:4"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| rc=..." saves the exit of node in rc inside a subshell', D + "40-lost.sh:5"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| rc=..." saves the exit of node in rc inside a command substitution', D + "40-lost.sh:6"));
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["4", "5", "6"]);

  const kept = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    "rc=0",
    'git ls-files > "$list" || exit 1',
    'while IFS= read -r f; do node "$f" || rc=1; done < "$list"',
    'while IFS= read -r f; do node "$f" || rc=1; done <<<"$(git ls-files)"',
    '( st=0; node a.js || st=1; [ "$st" -eq 0 ] ) || rc=1',
    'exit "$rc"',
    "",
  ].join("\n");
  const fine = tree(t, { [D + "40-kept.sh"]: kept }).run();
  assert.equal(fine.status, 0, fine.out);
});

// Review round 1 of silent-green-guards: 99-z-procsubst.sh printed "judged 0 files" after git failed and ended green,
// and the Fix of a lost status told the author to write that form.
test('SWALLOWED-RESULT: "< <(cmd)" gives the script no exit of cmd, and no Fix recommends it', (t) => {
  const file = D + "99-z-procsubst.sh";
  const loop = "while IFS= read -r -d '' f; do n=$((n+1)); done < <(git -C /nonexistent ls-files -z)";
  const check = (...body) => ["#!/usr/bin/env bash", "set -euo pipefail", "n=0", ...body, 'echo "judged $n files"', ""].join("\n");
  const result = tree(t, { [file]: check(loop, "for i in 1 2; do read -r f; done < <(node list.js)", "read -r first < <(node list.js)") }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"< <(git ...)" feeds a loop or a command from a process substitution', file + ":4"));
  assert.match(result.out, /no exit of git there .* at \S+:4\. Fix: write the list to a file and stop when that fails \(cmd > "\$f" \|\| exit 1\), then read the file \(done < "\$f"\) right after that write, because \/bin\/bash 3\.2 goes on when a loop cannot open its file/);
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["4", "5", "6"]);

  const fine = tree(t, { [file]: check("while read -r f; do n=$((n+1)); done < <(printf '%s\\n' a b)", 'git ls-files -z > "$list" || exit 1', "while IFS= read -r -d '' f; do n=$((n+1)); done < \"$list\"") }).run();
  assert.equal(fine.status, 0, fine.out);

  const marked = check(loop + "  # green-ok: an empty list is the answer when git cannot list");
  assert.equal(tree(t, { [file]: marked, [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 1 } } }) }).run().status, 0);
  assert.match(tree(t, { [file]: marked }).run().out, finding("SWALLOWED-RESULT", file + ' has 1 "# green-ok" on a SWALLOWED-RESULT hit and ' + COUNTS + " says 0", COUNTS + ":1"));

  const lost = tree(t, { [D + "40-lost.sh"]: '#!/usr/bin/env bash\nset -euo pipefail\nrc=0\ngit ls-files | while IFS= read -r f; do node "$f" || rc=1; done\nexit "$rc"\n' }).run();
  assert.match(lost.out, /inside a pipeline.* Fix: .*cmd > "\$f" \|\| exit 1, then feed the loop with done < "\$f" right after that write/);
  assert.doesNotMatch(lost.out, /<\(/);
});

test('SWALLOWED-RESULT: "! cmd" as a statement of its own never stops the script', (t) => {
  const check = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    "! node check.js",
    "if ! node a.js; then echo bad; exit 1; fi",
    "! node b.js || exit 1",
    "while ! node c.js; do break; done",
    "! [ -f missing.txt ]",
    "judge() {",
    "  ! node d.js",
    "}",
    "judge",
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-bang.sh"]: check }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"! node ..." is a statement of its own', D + "40-bang.sh:3"));
  assert.match(result.out, /40-bang\.sh:3\. Fix: say what a failure means \(if ! cmd; then/);
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["3", "9"]);
});

test("SWALLOWED-RESULT: a check that does not start with set -e is a finding; the scripts outside checks.d are not held to it", (t) => {
  const file = D + "40-loose.sh";
  const starting = (first) => "#!/usr/bin/env bash\n" + first + "node judge.js\n";
  for (const first of ["", "set -uo pipefail\n", "node warm.js\nset -euo pipefail\n", "prepare() { set -e; }\nprepare\n"]) {
    const result = tree(t, { [file]: starting(first) }).run();
    assert.equal(result.status, 1, JSON.stringify(first) + result.out);
    assert.match(result.out, finding("SWALLOWED-RESULT", 'the check does not start with "set -e"', file + ":2"));
    assert.equal(lines(result.out, "SWALLOWED-RESULT").length, 1, result.out);
  }
  for (const first of ["set -e\n", "set -euo pipefail\n", "set -o errexit\n", "set -eu -o pipefail\n", "set -u -e\n"]) {
    const result = tree(t, { [file]: starting(first) }).run();
    assert.equal(result.status, 0, JSON.stringify(first) + result.out);
  }
});

test("SWALLOWED-RESULT: a number printed after || inside a command substitution turns an error into a count", (t) => {
  const check = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    'n="$(grep -c pat file.txt || echo 0)"',
    "m=\"$(git ls-files | wc -l || printf '%s\\n' 0)\"",
    'state="$(git status --porcelain 2>/dev/null || echo dirty)"',
    'if [ "$n" -gt 0 ] || [ "$m" -gt 0 ]; then echo "$state"; exit 1; fi',
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-count.sh"]: check }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| echo 0" turns a failure of grep into the number 0', D + "40-count.sh:3"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| printf 0" turns a failure of git into the number 0', D + "40-count.sh:4"));
  assert.deepEqual(lines(result.out, "SWALLOWED-RESULT").map((line) => line.match(/\.sh:(\d+)\. Fix/)[1]), ["3", "4"]);
});

test("a marker with its count silences a lost status, a bare ! and a printed count, and never an exit that SELECT_SCOPE guards", (t) => {
  const file = D + "40-marked.sh";
  const marked = [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    "( node a.js || rc=1 )  # green-ok: a.js only warms a cache",
    "! node b.js  # green-ok: b.js only prints a hint",
    'n="$(grep -c pat file.txt || echo 0)"  # green-ok: a missing file has no match',
    'echo "$n"',
    "",
  ].join("\n");
  const silenced = tree(t, { [file]: marked, [COUNTS]: counts({ "SWALLOWED-RESULT": { [file]: { count: 3 } } }) }).run();
  assert.equal(silenced.status, 0, silenced.out);
  const noCount = tree(t, { [file]: marked }).run();
  assert.match(noCount.out, finding("SWALLOWED-RESULT", file + ' has 3 "# green-ok" on a SWALLOWED-RESULT hit and ' + COUNTS + " says 0", COUNTS + ":1"));

  const scoped = '#!/usr/bin/env bash\nset -euo pipefail\nsource scripts/verify/lib/select.sh\nselect_staged DEMO\n[ "$SELECT_SCOPE" = all ] || exit 0  # green-ok: only an own path needs the whole tree\nnode judge.js\n';
  const guarded = tree(t, { [file]: scoped, [COUNTS]: counts({ "GREEN-PATH": { [file]: { count: 1 } } }) }).run();
  assert.equal(guarded.status, 1, guarded.out);
  assert.match(guarded.out, finding("GREEN-PATH", '"exit 0" under a staged listing', file + ":5"));
});

test("SWALLOWED-RESULT: any command after || throws the failure away, unless it ends the script with a failure or saves the status", (t) => {
  const erasers = [
    ['node a.js > "$log" 2>&1 || cat "$log"', "|| cat ..."],
    ['node a.js || tail -n 5 "$log"', "|| tail ..."],
    ['node a.js || rm -f "$tmp"', "|| rm ..."],
    ["node a.js || mkdir -p out", "|| mkdir ..."],
    ["node a.js || export FAILED=yes", "|| export ..."],
    ["node a.js || [ 1 -eq 1 ]", "|| [ ..."],
    ["node a.js || sleep 0", "|| sleep ..."],
    ["node a.js || wait", "|| wait"],
    ["node a.js || exit +0", "|| exit ..."],
    ["node a.js || (exit 0)", "|| ( ... )"],
    ["node a.js || { echo failed; exit $?; }", "|| { ...; }"],
    ['node a.js || { printf "x\\n"; exit; }', "|| { ...; }"],
    ["node a.js || { echo failed; false; echo more; }", "|| { ...; }"],
    ["node a.js || note failed", "|| note ..."],
    ["for one in a b; do node a.js || continue; done", "|| continue"],
    ["node a.js || node b.js || exit 1", "|| node ..."],
  ];
  const script = ["#!/bin/bash", "set -euo pipefail", 'note() { printf \'%s\\n\' "$1" >&2; }', ...erasers.map(([line]) => line), ""].join("\n");
  const bad = tree(t, { [D + "40-quiet.sh"]: QUIET_CHECK, "scripts/verify/run-checks.sh": script }).run();
  assert.equal(bad.status, 1, bad.out);
  erasers.forEach(([line, what], i) => assert.match(bad.out, finding("SWALLOWED-RESULT", '"' + what + '" throws away the exit of node', "scripts/verify/run-checks.sh:" + (i + 4)), line));
  assert.equal(lines(bad.out, "SWALLOWED-RESULT").length, erasers.length, bad.out);

  const keepers = [
    "#!/bin/bash",
    "set -euo pipefail",
    'refuse() { printf \'%s\\n\' "$1" >&2; exit 1; }',
    "lookup() { node a.js || return 1; node b.js || return; node c.js || return $?; }",
    "node a.js || exit 1",
    "node a.js || exit",
    "node a.js || exit $?",
    "node a.js || false",
    "node a.js || { echo failed >&2; exit 3; }",
    "node a.js || (echo failed >&2; exit 3)",
    "node a.js || { echo failed >&2; false; }",
    'node a.js || { rc=$?; echo "exit $rc" >&2; exit 1; }',
    'node a.js || refuse "a.js failed"',
    "seen=0",
    "node a.js || { seen=1; echo failed >&2; }",
    'if node a.js || node b.js; then echo "one of them passed"; fi',
    "lookup",
    'exit "$seen"',
    "",
  ].join("\n");
  const good = tree(t, { [D + "40-quiet.sh"]: QUIET_CHECK, "scripts/verify/run-checks.sh": keepers }).run();
  assert.equal(good.status, 0, good.out);
  assert.equal(good.out, "");
});

test("SWALLOWED-RESULT: a block or function keeps the failure only when nothing before its failing exit can end it first, and a cleanup is no test", (t) => {
  const script = [
    "#!/bin/bash",
    "set -euo pipefail",
    'note() { [ -z "${QUIET:-}" ] || return 0; echo failed >&2; exit 1; }',
    "node a.js || note",
    'node a.js || { [ -z "${QUIET:-}" ] || exit 0; exit 1; }',
    'node a.js || { if [ -n "${QUIET:-}" ]; then exit 0; fi; exit 1; }',
    'if node a.js || rm -f "$tmp"; then echo passed; fi',
    "",
  ].join("\n");
  const result = tree(t, { [D + "40-quiet.sh"]: QUIET_CHECK, "scripts/verify/run-checks.sh": script }).run();
  assert.equal(result.status, 1, result.out);
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| note" throws away the exit of node', "scripts/verify/run-checks.sh:4"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| { ...; }" throws away the exit of node', "scripts/verify/run-checks.sh:5"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| { ...; }" throws away the exit of node', "scripts/verify/run-checks.sh:6"));
  assert.match(result.out, finding("SWALLOWED-RESULT", '"|| rm ..." throws away the exit of node', "scripts/verify/run-checks.sh:7"));
});

test("SWALLOWED-RESULT: braces or a subshell in a condition hide no eraser, and a saved status is thrown away by an exit of 0 after it", (t) => {
  const erasers = [
    ['if node a.js || { rm -f "$tmp"; }; then echo ok; fi', "|| { ...; }"],
    ["if node a.js || { echo failed >&2; }; then echo ok; fi", "|| { ...; }"],
    ["if node a.js || { true; }; then echo ok; fi", "|| { ...; }"],
    ["if node a.js || (exit 0); then echo ok; fi", "|| ( ... )"],
    ["if node a.js || { exit 0; }; then echo ok; fi", "|| { ...; }"],
    ["until node a.js || { { :; }; }; do sleep 1; done", "|| { ...; }"],
    ['zero() { local rc=0; node a.js || { rc=$?; return 0; }; return "$rc"; }', "|| { ...; }"],
    ['bare() { local rc=0; node a.js || { rc=$?; return; }; return "$rc"; }', "|| { ...; }"],
    ['nested() { local rc=0; node a.js || { rc=$?; if [ -n "${QUIET:-}" ]; then return 0; fi; }; return "$rc"; }', "|| { ...; }"],
    ["node a.js || { status=$?; exit 0; }", "|| { ...; }"],
    ['node a.js || { status=$?; echo "failed ($status)" >&2; exit $?; }', "|| { ...; }"],
    ["node a.js || { status=$?; exit $?; }", "|| { ...; }"],
    ['node a.js || { status=$?; echo failed >&2; exit "$?"; }', "|| { ...; }"],
    ['after() { local rc=0; node a.js || { rc=$?; echo "failed: $rc" >&2; return $?; }; return "$rc"; }', "|| { ...; }"],
    ['inIf() { local rc=0; node a.js || { rc=$?; if [ -n "${QUIET:-}" ]; then return $?; fi; }; return "$rc"; }', "|| { ...; }"],
  ];
  const tail = ['exit "$status"', ""];
  const script = ["#!/bin/bash", "set -euo pipefail", "status=0", ...erasers.map(([line]) => line), ...tail].join("\n");
  const bad = tree(t, { [D + "40-quiet.sh"]: QUIET_CHECK, "scripts/verify/run-checks.sh": script }).run();
  assert.equal(bad.status, 1, bad.out);
  erasers.forEach(([line, what], i) => assert.match(bad.out, finding("SWALLOWED-RESULT", '"' + what + '" throws away the exit of node', "scripts/verify/run-checks.sh:" + (i + 4)), line));
  assert.equal(lines(bad.out, "SWALLOWED-RESULT").length, erasers.length, bad.out);

  const keepers = [
    "#!/bin/bash",
    "set -euo pipefail",
    "status=0",
    'if node a.js || { node b.js; }; then echo "one of them passed"; fi',
    'if node a.js || (node b.js); then echo "one of them passed"; fi',
    "if node a.js || { echo failed >&2; false; }; then echo passed; fi",
    'kept() { local rc=0; node a.js || { rc=$?; echo failed >&2; }; return "$rc"; }',
    'passed() { local rc; node a.js || { rc=$?; return "$rc"; }; }',
    "node a.js || { status=$?; echo failed >&2; }",
    "node a.js || { exit $?; }",
    'node a.js || { status=$?; echo failed >&2; exit "$status"; }',
    'exit "$status"',
    "",
  ].join("\n");
  const good = tree(t, { [D + "40-quiet.sh"]: QUIET_CHECK, "scripts/verify/run-checks.sh": keepers }).run();
  assert.equal(good.status, 0, good.out);
  assert.equal(good.out, "");
});

test("today's tree passes --all, and its count file lists only files that hold a marker", () => {
  const root = path.join(__dirname, "..", "..");
  const result = spawnSync(process.execPath, [CHECKER, "--all"], { cwd: root, encoding: "utf8", env });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const declared = JSON.parse(fs.readFileSync(path.join(root, COUNTS), "utf8")).rules;
  for (const [rule, files] of Object.entries(declared)) {
    for (const [file, entry] of Object.entries(files)) {
      const markers = fs.readFileSync(path.join(root, file), "utf8").split("# green-ok: ").length - 1;
      assert.ok(markers >= entry.count, rule + " " + file + ": " + markers + " markers for a count of " + entry.count);
    }
  }
});
