const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const fs = require("node:fs");
const os = require("node:os");
const { violation, firstPipeLine, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING } = require("./check-shell-pipefail.js");

// scripts/build/git-hooks/pre-commit as 56169d03 added it: an executable /bin/sh hook that pipes into grep with no
// pipefail. The audit's own events (W1-12, "TEST SUCCEEDED, Executed 0 tests") were the same shape typed in sessions.
const HOOK_56169D03 = `#!/bin/sh
set -eu

[ "$(git symbolic-ref --quiet --short HEAD || true)" = "dev/build" ] || exit 0

staged="$(git diff --cached --name-only)"
[ -n "$staged" ] || exit 0

code="$(printf '%s\\n' "$staged" | grep -v '^docs/' || true)"
[ -n "$code" ] || exit 0
exit 1
`;

test("the 56169d03 pre-commit hook is refused, with the line of its pipe and the fix", () => {
  const found = violation(HOOK_56169D03);
  assert.deepEqual(found, { line: 9 });
  const text = message("scripts/build/git-hooks/pre-commit", found.line);
  assert.match(text, /^SHELL-PIPEFAIL: .* at scripts\/build\/git-hooks\/pre-commit:9\. Fix: add the line "set -euo pipefail"/);
});

test("the same script passes once it sets pipefail", () => {
  assert.equal(violation(HOOK_56169D03.replace("set -eu\n", "set -eu\nset -o pipefail\n")), null);
  assert.equal(violation(HOOK_56169D03.replace("set -eu\n", "set -euo pipefail\n")), null);
});

test("a gate that hides a failing test run behind tail is refused", () => {
  assert.deepEqual(violation("#!/bin/bash\nset -eu\nxcodebuild test 2>&1 | tail -5\n"), { line: 3 });
  assert.deepEqual(violation('#!/usr/bin/env bash\nout="$(xcodebuild test | tee log.txt | grep Executed)"\n'), { line: 2 });
});

test("text that only looks like a pipe is not one", () => {
  const quiet = [
    "#!/bin/bash",
    "# a | b in a comment",
    "echo 'a | b' \"c | d\"",
    "a || b",
    'case "$x" in',
    "  APPROVE|REQUEST_CHANGES) ;;",
    '  ""|-h|--help) usage ;;',
    "esac",
    "cat <<EOF",
    "x | y",
    "EOF",
    "awk '",
    "  /a|b/ { print }",
    "' file",
  ].join("\n");
  assert.equal(firstPipeLine(quiet), 0);
  assert.equal(violation(quiet), null);
});

// Review should-fix 1b (hooks 1156a385, still open at 3edb26cb): the start was matched after quotes were blanked, so
// cat <<'EOF' opened no here-document and a "|" in its body was refused.
test("a here-document with a quoted, dashed or escaped delimiter hides its body, and code after it is still read", () => {
  for (const start of ["cat <<'EOF'", 'cat <<"EOF"', "cat <<-EOF", "cat <<\\EOF", "cat <<-'EOF'", "x=$(cat <<'EOF'"]) {
    const script = ["#!/bin/bash", start, "| a | b |", "EOF", start.startsWith("x=") ? ")" : "true"].join("\n");
    assert.equal(violation(script), null, start);
    assert.deepEqual(violation(`${script}\nfind . | sort\n`), { line: 6 }, start);
  }
  assert.deepEqual(violation("#!/bin/bash\ncat <<'EOF' | tee out.txt\nbody\nEOF\n"), { line: 2 });
});

test("a here-document start inside quotes, a comment or a here-string opens nothing", () => {
  assert.deepEqual(violation('#!/bin/bash\necho "<<EOF"\nls | wc -l\n'), { line: 3 });
  assert.deepEqual(violation("#!/bin/bash\necho '<<EOF'\nls | wc -l\n"), { line: 3 });
  assert.deepEqual(violation("#!/bin/bash\n# cat <<EOF\nls | wc -l\n"), { line: 3 });
  assert.deepEqual(violation("#!/bin/bash\nread -r a <<<EOF\nls | wc -l\n"), { line: 3 });
  assert.deepEqual(violation("#!/bin/bash\necho $((1<<2))\nls | wc -l\n"), { line: 3 });
});

test("a file that is not a shell script is left alone", () => {
  assert.equal(violation("#!/usr/bin/env python3\nprint(1 | 2)\n"), null);
  assert.equal(violation("#!/usr/bin/env node\nconst a = 1 | 2;\n"), null);
});

// 2026-11-25: a lane waited for the M4 merge gate with this loop under pipefail and pushed beside a running gate.
const GATE_WAIT_20261125 = `#!/bin/bash
set -euo pipefail
while ps ax | grep -q run-merge-gate; do sleep 120; done
git push origin HEAD
`;

test("the premise: under pipefail a producer piped into grep -q reads false although the text is there", () => {
  const r = spawnSync("bash", ["-c", "set -o pipefail; yes | grep -q y; echo $?"], { encoding: "utf8" });
  assert.equal(r.stdout.trim(), "141");
});

test("the gate wait of 2026-11-25 is refused, with its line and a fix that names gate-running.sh", () => {
  assert.deepEqual(earlyExits(GATE_WAIT_20261125), [{ line: 3, reader: "grep" }]);
  assert.match(earlyExitMessage("scripts/x.sh", 3, "grep"), /^SHELL-EARLY-EXIT: "\| grep" .* at scripts\/x\.sh:3\. Fix: .*scripts\/build\/gate-running\.sh; .*# early-exit-ok: <reason>"\.$/);
});

test("the premise holds for head, sed q and awk exit too: each reads false under pipefail", () => {
  for (const reader of ["head -1", "sed 1q", "awk '{ print; exit }'"]) {
    const r = spawnSync("bash", ["-c", `set -o pipefail; yes | ${reader} >/dev/null; echo $?`], { encoding: "utf8" });
    assert.equal(r.stdout.trim(), "141", reader);
  }
});

// Review rounds 1 and 2 of fix/gate-running-helper: each line passed a shell-syntax rule and exits 141 (or takes the
// else branch) under pipefail. The token rule refuses each one, at the line of its reader.
const BYPASSES = {
  "if ps ax | LC_ALL=C grep -q x; then :; fi": "grep",
  "if ps ax | command grep -q x; then :; fi": "grep",
  "if ps ax | /usr/bin/grep -q x; then :; fi": "grep",
  "if ps ax | env grep -q x; then :; fi": "grep",
  "while ps ax | grep -e run-merge-gate -q; do sleep 1; done": "grep",
  "while ps ax | grep -f pats -q; do sleep 1; done": "grep",
  "if ps ax | grep -A 2 -q x; then :; fi": "grep",
  "if ps ax | grep x -q; then :; fi": "grep",
  "if ps ax | grep -l x; then :; fi": "grep",
  "if ps ax | grep -L x; then :; fi": "grep",
  "if ps ax | grep --files-with-matches x; then :; fi": "grep",
  "if ps ax | rg -l x; then :; fi": "grep",
  'while ps ax | grep -e "run-merge-gate" -q; do sleep 1; done': "grep",
  "while ps ax | grep -e 'run-merge-gate' -q; do sleep 1; done": "grep",
  'while ps ax | grep -f "$pats" -q; do sleep 1; done': "grep",
  'if ps ax | grep -A"$n" -q x; then :; fi': "grep",
  "while ps ax | grep --color -q x; do sleep 1; done": "grep",
  "while ps ax | grep $(whoami) -q; do sleep 1; done": "grep",
  'while ps ax | grep "$(whoami)" -q; do sleep 1; done': "grep",
  "while ps ax | \\grep -q x; do sleep 1; done": "grep",
  "if ps ax | nice grep -q x; then :; fi": "grep",
  "if ps ax | timeout 5 grep -q x; then :; fi": "grep",
  "if ps ax | sudo grep -q x; then :; fi": "grep",
  "if ps ax | grep -Eq x; then :; fi": "grep",
  "if ps ax | grep -qE x; then :; fi": "grep",
  "if ps ax | grep -m1 x; then :; fi": "grep",
  "if ps ax | grep --max-count=1 x; then :; fi": "grep",
  "if ps ax | grep --quiet x; then :; fi": "grep",
  "if ps ax | grep --silent x; then :; fi": "grep",
  "if git log | LC_ALL=C head -1 >/dev/null; then :; fi": "head",
  "if git log | command head -1 >/dev/null; then :; fi": "head",
  "if git log | /usr/bin/head -1 >/dev/null; then :; fi": "head",
  "if git log | \\head -1 >/dev/null; then :; fi": "head",
  'if out="$(git log | head -1)"; then :; fi': "head",
  "if out=$(git log | head -1); then :; fi": "head",
  "f() { git log | head -1; }; if f; then :; fi": "head",
  "{ git log | head -1; } >/dev/null && echo y": "head",
  "if ( git log | head -1 ); then :; fi": "head",
  "if git log | sed 1q >/dev/null; then :; fi": "sed q",
  "if git log | sed '/x/q' >/dev/null; then :; fi": "sed q",
  "if git log | sed -n '1{p;q}' >/dev/null; then :; fi": "sed q",
  "if ps ax | awk '/x/ { print; exit }' >/dev/null; then :; fi": "awk exit",
};

test("every bypass of review rounds 1 and 2, and each reader the token rule names, is refused", () => {
  for (const [line, reader] of Object.entries(BYPASSES)) {
    assert.deepEqual(earlyExits(`#!/bin/bash\nset -euo pipefail\n${line}\n`), [{ line: 3, reader }], line);
  }
});

test("a reader on a continued line is refused at the reader's line", () => {
  assert.deepEqual(earlyExits("#!/bin/bash\nif ps ax |\n  grep -q x; then :; fi\n"), [{ line: 3, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nif git log \\\n  | head -1 >/dev/null; then :; fi\n"), [{ line: 3, reader: "head" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nif git log &&\n  git log | head -1; then :; fi\n"), [{ line: 3, reader: "head" }]);
});

test("a reader that reads everything, a line with no pipe, and an or-branch pass", () => {
  const quiet = [
    "#!/bin/bash",
    "set -euo pipefail",
    'out="$(ps ax)"; grep -q x <<<"$out"',
    '[ -n "$(ps ax | grep x)" ]',
    "until scripts/build/gate-running.sh >/dev/null; [ $? -eq 1 ]; do sleep 120; done",
    'grep -q x "$log" || grep -q y "$log"',
    "cmd | grep -c x",
    "cmd | grep -E x >/dev/null",
    "cmd | sed -n 1p",
    "cmd | sed -n '1,5p'",
    "cmd | sed 's/q/x/'",
    "cmd | awk 'NR == 1'",
    "cmd | awk '{ print $1 }'",
    "git rev-parse HEAD | cut -c1-8",
    'head="$(git rev-parse HEAD)"',
  ].join("\n");
  assert.deepEqual(earlyExits(quiet), []);
});

test("the escape comment lets one line through only with a reason", () => {
  assert.deepEqual(earlyExits("#!/bin/bash\ncmd | head -1  # early-exit-ok: set -e makes a 141 loud here\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\ncmd | head -1  # early-exit-ok:\n"), [{ line: 2, reader: "head" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\ncmd | head -1  # early exit ok\n"), [{ line: 2, reader: "head" }]);
});

test("quoting is ignored, so a false positive is refused and gets rewritten", () => {
  assert.deepEqual(earlyExits('#!/bin/bash\necho "a | grep -q b"\n'), [{ line: 2, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nls -l | grep x >/dev/null\n"), [{ line: 2, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\ngrep -Eq '^(a|b)' <<<\"$x\"\n"), [{ line: 2, reader: "grep" }]);
});

test("each file on the pending list has exactly its listed hits, so the count shrinks when the owner fixes one", () => {
  for (const [file, count] of EARLY_EXIT_PENDING) {
    const source = fs.readFileSync(path.join(__dirname, "..", "..", file), "utf8");
    assert.equal(earlyExits(source).length, count, `${file}: set its EARLY_EXIT_PENDING count to the hits it has now, or remove it at 0`);
  }
});

test("a new hit in a file on the pending list fails --all", () => {
  const [file, count] = [...EARLY_EXIT_PENDING][0];
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "early-exit-pending-"));
  spawnSync("git", ["init", "-q"], { cwd: root });
  const target = path.join(root, file);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  const hits = Array.from({ length: count + 1 }, () => "if ps ax | grep -q x; then :; fi").join("\n");
  fs.writeFileSync(target, `#!/bin/bash\nset -euo pipefail\n${hits}\n`, { mode: 0o755 });
  spawnSync("git", ["add", "."], { cwd: root });
  const result = spawnSync("node", [path.join(__dirname, "check-shell-pipefail.js"), "--all"], { cwd: root, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: root } });
  fs.rmSync(root, { recursive: true, force: true });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, new RegExp(`SHELL-EARLY-EXIT: .* at ${file.replace(/[.]/g, "\\.")}:3\\.`));
});

test("today's tree passes --all", () => {
  const result = spawnSync("node", [path.join(__dirname, "check-shell-pipefail.js"), "--all"], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});
