const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const fs = require("node:fs");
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
  assert.deepEqual(earlyExits(GATE_WAIT_20261125), [{ line: 3, reader: "grep -q" }]);
  assert.match(earlyExitMessage("scripts/x.sh", 3, "grep -q"), /^SHELL-EARLY-EXIT: "\| grep -q" .* at scripts\/x\.sh:3\. Fix: .*scripts\/build\/gate-running\.sh\.$/);
});

test("every grep or rg that stops early after a pipe is refused, a continued line too", () => {
  for (const reader of ["grep -qxF p", "grep -Eq p", "egrep -q p", "grep -m1 p", "grep -m 1 p", "grep --quiet p", "grep --max-count=1 p", "rg -q p", "rg --quiet p"]) {
    assert.equal(earlyExits(`#!/bin/bash\nif ! cmd | ${reader}; then exit 1; fi\n`).length, 1, reader);
  }
  assert.deepEqual(earlyExits("#!/bin/bash\nif ps ax |\n  grep -q x; then :; fi\n"), [{ line: 3, reader: "grep -q" }]);
});

test("a reader that reads everything, a file operand, an or-branch and the fixed forms pass", () => {
  const quiet = [
    "#!/bin/bash",
    "set -euo pipefail",
    'out="$(ps ax)"; grep -q x <<<"$out"',
    '[ -n "$(ps ax | grep x)" ]',
    "while scripts/build/gate-running.sh >/dev/null; do sleep 120; done",
    'grep -q x "$log" || grep -q y "$log"',
    "cmd | grep -c x",
    "cmd | grep -E x | wc -l",
    'echo "a | grep -q b"',
    'first="$(git log | head -1)"',
    "cmd | head -20 >&2 || true",
    "if ready; then cmd | head -3; fi",
  ].join("\n");
  assert.deepEqual(earlyExits(quiet), []);
});

test("a head whose pipeline status is read is refused", () => {
  assert.deepEqual(earlyExits("#!/bin/bash\nif git log | head -1 >/dev/null; then :; fi\n"), [{ line: 2, reader: "head" }]);
  assert.deepEqual(earlyExits('#!/bin/bash\ngrep -E x "$log" | head -20 >&2 || tail -20 "$log"\n'), [{ line: 2, reader: "head" }]);
});

test("each file on the pending list still has a hit, so the list shrinks when the owner fixes one", () => {
  for (const file of EARLY_EXIT_PENDING) {
    const source = fs.readFileSync(path.join(__dirname, "..", "..", file), "utf8");
    assert.notDeepEqual(earlyExits(source), [], `${file} has no SHELL-EARLY-EXIT hit now: remove it from EARLY_EXIT_PENDING`);
  }
});

test("today's tree passes --all", () => {
  const result = spawnSync("node", [path.join(__dirname, "check-shell-pipefail.js"), "--all"], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});
