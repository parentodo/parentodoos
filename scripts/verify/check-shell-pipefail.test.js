const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { violation, firstPipeLine, message } = require("./check-shell-pipefail.js");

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

test("today's tree passes --all", () => {
  const result = spawnSync("node", [path.join(__dirname, "check-shell-pipefail.js"), "--all"], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});
