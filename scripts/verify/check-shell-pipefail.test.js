const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const fs = require("node:fs");
const os = require("node:os");
const { violation, firstPipeLine, message, earlyExits, earlyExitMessage, EARLY_EXIT_PENDING } = require("./check-shell-pipefail.js");
const LINT = path.join(__dirname, "check-shell-pipefail.js");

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

test("the parser reads quoting, so text that only names a pipe or a reader is not one", () => {
  assert.deepEqual(earlyExits('#!/bin/bash\necho "a | grep -q b"\n'), []);
  assert.deepEqual(earlyExits("#!/bin/bash\n# ps ax | grep -q x\nls -l | grep x >/dev/null && [ \"$n\" -eq 1 ]\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\ngrep -Eq '^(a|b)' <<<\"$x\"\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\ncmd | sed 's/q/x/; /quit/d' >/dev/null\n"), []);
});

test("the premise holds for awk exit and nextfile, sed $((n))q and grep long-option prefixes, and not for tail", () => {
  const status = (pipeline) => spawnSync("bash", ["-c", "set -o pipefail; n=1; " + pipeline + " >/dev/null; echo $?"], { encoding: "utf8" }).stdout.trim();
  for (const pipeline of ["yes | awk '{exit}'", "yes | awk '/y/{nextfile}'", 'yes | sed "$((n))q"', "yes | grep --q y", "yes | grep --ma=1 y", "yes | grep -m$n y"]) {
    assert.equal(status(pipeline), "141", pipeline);
  }
  assert.equal(status("seq 1 3000000 | tail -n 1"), "0", "tail reads to the end of its input");
});

// Review round 3 of fix/gate-running-helper: each passed the e8723da4 rule and exits 141 under pipefail.
const R3_BYPASSES = {
  "while ps ax | awk '/run-merge-gate/{f=1;exit} END{exit !f}'; do sleep 120; done": "awk exit",
  "if ps ax | awk 'NR==1{print;exit}' >/dev/null; then :; fi": "awk exit",
  "if ps ax | awk '/x/{f=1; nextfile} END{exit !f}'; then :; fi": "awk exit",
  "if ps ax | awk '/y/{print; nextfile}' >/dev/null; then :; fi": "awk exit",
  "main_repo=$(git worktree list --porcelain | awk '/^worktree /{print $2; exit}')": "awk exit",
  'if git log | sed "$((n))q" >/dev/null; then :; fi': "sed with an expansion",
  "while ps ax | grep --q run-merge-gate; do sleep 1; done": "grep",
  "while ps ax | grep --qui run-merge-gate; do sleep 1; done": "grep",
  "while ps ax | grep --s run-merge-gate; do sleep 1; done": "grep",
  "if ps ax | grep --ma=1 x >/dev/null; then :; fi": "grep",
  "if ps ax | grep --max=1 x >/dev/null; then :; fi": "grep",
  "if ps ax | grep --files-with x; then :; fi": "grep",
  "if ps ax | grep -m$n x >/dev/null; then :; fi": "grep with an expansion",
  "if ps ax | grep -m${n} x >/dev/null; then :; fi": "grep with an expansion",
  "if ps ax | grep -qe^x; then :; fi": "grep",
  "if ps ax | ggrep -q x; then :; fi": "grep",
  "if git log | ghead -1 >/dev/null; then :; fi": "head",
  "if git log | gsed 1q >/dev/null; then :; fi": "sed q",
  "if ps ax | gawk '/x/{exit}'; then :; fi": "awk exit",
  "if ps ax | mawk '/x/{exit}'; then :; fi": "awk exit",
  "if ps ax | nawk '/x/{exit}'; then :; fi": "awk exit",
};

test("every bypass of review round 3 is refused", () => {
  for (const [line, reader] of Object.entries(R3_BYPASSES)) {
    assert.deepEqual(earlyExits(`#!/bin/bash\nset -euo pipefail\n${line}\n`), [{ line: 3, reader }], line);
  }
});

// A pipeline that goes on across a blank line, a comment, a group, an open quote or a here-document body is one unit.
const LAYOUTS = [
  ["while ps ax |\n\n  grep -q run-merge-gate; do sleep 120; done", 4, "grep"],
  ["while ps ax |\n  # filter\n  grep -q run-merge-gate; do sleep 120; done", 4, "grep"],
  ["while ps ax | # list\n  grep -q run-merge-gate; do sleep 120; done", 3, "grep"],
  ["if ps ax | {\n  grep -q run-merge-gate\n}; then :; fi", 3, "grep"],
  ["if ps ax | (\n  grep -q run-merge-gate\n); then :; fi", 3, "grep"],
  ["if ps ax |\n{\n  grep -q x\n}; then :; fi", 4, "grep"],
  ["if ps ax | while read -r l; do\n  echo \"$l\"\ndone | head -1 >/dev/null; then :; fi", 4, "head"],
  ["if ps ax | awk '\n  /x/ { exit }\n'; then :; fi", 2, "awk exit"],
  ["if ps ax | grep -e 'a\nb' -q; then :; fi", 2, "grep"],
  ["if cat <<EOF |\nbody\nEOF\ngrep -q x; then :; fi", 5, "grep"],
];

test("a pipeline is one unit across blank and comment lines, groups, open quotes and here-document bodies", () => {
  for (const [code, line, reader] of LAYOUTS) {
    assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [{ line, reader }], code);
  }
});

test("a here-document body and a group that closes on its line are not part of the next pipeline", () => {
  assert.deepEqual(earlyExits("#!/bin/bash\ncat <<'EOF'\nps ax | grep -q x\nEOF\necho done\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\nps ax | { cat; }\ngrep -q x file\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\necho \"wait for it\" | cat\ngrep -q x file\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\nseq 1 9 | tail -n 1\ncmd | awk '{ n++ } END { print n + 0 }'\n"), []);
});

test("the escape counts only as a trailing comment on the reader's own line, outside quotes", () => {
  assert.deepEqual(earlyExits('#!/bin/bash\nwhile ps ax | grep -q "run-merge-gate # early-exit-ok: x"; do sleep 1; done\n'), [{ line: 2, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nps ax |  # early-exit-ok: a reason\n  grep -q x\n"), [{ line: 3, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nps ax | grep -q x | cat  # early-exit-ok: a reason\n"), [{ line: 2, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\ngit grep -l x | grep -v y |  # early-exit-ok: grep -l reads files\n  grep -q z\n"), [{ line: 3, reader: "grep" }]);
  assert.deepEqual(earlyExits("#!/bin/bash\nif ps ax | grep -q x; then  # early-exit-ok: it's a reason\n  :\nfi\n"), []);
  assert.deepEqual(earlyExits("#!/bin/bash\nps ax |\n  grep -q x  # early-exit-ok: a reason\n"), []);
});

// Review round 4 of fix/gate-running-helper: each passed the 8ecca87d text rule and exits 141 under pipefail. The
// first five are the layouts the lead named; the rest are the review's other forms.
const R4_BYPASSES = [
  ["if git log | sed 's/a/b/' | sed 1q >/dev/null; then :; fi", 2, "sed q"],
  ["sed -i '' s/x/y/ f && git log | sed 1q >/dev/null", 2, "sed q"],
  ["if git log | sed 1q>/dev/null; then :; fi", 2, "sed q"],
  ["git log | sed 1q&& echo y", 2, "sed q"],
  ["x=`git log | sed 1q`", 2, "sed q"],
  ["if git log | sed 1q|cat >/dev/null; then :; fi", 2, "sed q"],
  ["if ps ax |&\n  grep -q x; then :; fi", 3, "grep"],
  ["git grep -l x | grep -v y |  # early-exit-ok: grep -l reads files\n  grep -q z", 3, "grep"],
  ["if ps ax | grep $(\n  echo pat\n) -q; then :; fi", 2, "grep"],
  ["(( mask = 1 << bit ))\nwhile ps ax | grep -q run-merge-gate; do sleep 1; done", 3, "grep"],
  ["x=$(( 1 << n ))\nwhile ps ax | grep -q run-merge-gate; do sleep 1; done", 3, "grep"],
  ["cat <<END-USAGE\nhi\nEND-USAGE\nwhile ps ax | grep -q run-merge-gate; do sleep 1; done", 5, "grep"],
  ["if ps ax | zgrep -q x; then :; fi", 2, "grep"],
  ["if ps ax | zegrep -q x; then :; fi", 2, "grep"],
  ["if ps ax | gegrep -q x; then :; fi", 2, "grep"],
  ["if ps ax | gfgrep -q x; then :; fi", 2, "grep"],
  ["a | ( cat ) && ps ax | {\n  grep -q x\n}", 3, "grep"],
  ["ps ax | { printf '%s\\n' \"}\"\n  grep -q x; }", 3, "grep"],
  ["if ps ax | gr''ep -q x; then :; fi", 2, "grep"],
  ["if ps ax | grep \\-q x; then :; fi", 2, "grep"],
];

test("every bypass of review round 4 is refused", () => {
  for (const [code, line, reader] of R4_BYPASSES) {
    assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [{ line, reader }], code);
  }
});

test("a reader with an expansion where an option or a program could be is refused; as an option value or after -- it is not", () => {
  const refused = [
    ['if ps ax | grep "$pat"; then :; fi', "grep with an expansion"],
    ["if ps ax | grep $flags x; then :; fi", "grep with an expansion"],
    ['if ps ax | xargs -0 grep -q x; then :; fi', "grep"],
    ['if ps ax | sed -e "$script" >/dev/null; then :; fi', "sed with an expansion"],
    ['if ps ax | sed "s/$a/b/" >/dev/null; then :; fi', "sed with an expansion"],
    ["if ps ax | sed -f prog.sed >/dev/null; then :; fi", "sed q"],
    ['if ps ax | awk "$prog"; then :; fi', "awk with an expansion"],
    ["if ps ax | awk -f prog.awk; then :; fi", "awk exit"],
    ['if ps ax | awk -v a="$x" \'$1 == a\'; then :; fi', "awk with an expansion"],
    ['ps ax | sed -n -e \'1,3p\' -- "$file"', "sed with an expansion"],
  ];
  for (const [code, reader] of refused) assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [{ line: 2, reader }], code);
  const read = [
    'ps ax | grep -e "$pat" >/dev/null',
    'ps ax | grep -v -e "^$ " -- "$file" >/dev/null',
    "ps ax | a=\"$x\" awk 'BEGIN { a = ENVIRON[\"a\"] } $1 == a { n++ } END { print n + 0 }'",
    "ps ax | sed -n -e '1,3p'",
    "ps ax | grep -c x | tail -n 1",
  ];
  for (const code of read) assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [], code);
});

test("a file the parser cannot read is refused with the parser's error", () => {
  const [hit] = earlyExits("#!/bin/bash\nif true; then\n  echo (\nfi\n");
  assert.equal(hit.reader, "unparsable");
  assert.ok(hit.line >= 2 && hit.error.length > 0, JSON.stringify(hit));
  assert.match(earlyExitMessage("scripts/x.sh", hit.line, hit.reader, hit.error), /^SHELL-EARLY-EXIT: the shell parser cannot read this file \(.+\), .* at scripts\/x\.sh:\d+\. Fix: /);
});

test("a .sh file whose #! line names another interpreter is not read as shell", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shell-early-exit-python-"));
  const run = (args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });
  run(["init", "-q"]);
  fs.writeFileSync(path.join(root, "tool.sh"), "#!/usr/bin/env python3\nx = f(1) if a else 2\n", { mode: 0o755 });
  run(["add", "tool.sh"]);
  const r = spawnSync("node", [LINT, "--all"], { cwd: root, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: root } });
  fs.rmSync(root, { recursive: true, force: true });
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

// Review round 5 of fix/gate-running-helper: each passed the 11236b84 rule. sed and awk are no longer modelled: every word
// after them is read (lead call 2026-11-25).
const R5_BYPASSES = [
  ["if ps ax | sed -l 1q >/dev/null; then :; fi", "sed q"],
  ["if ps ax | sed -l1q >/dev/null; then :; fi", "sed q"],
  ["tail -f log | mawk -W interactive '/ready/{print; exit}'", "awk exit"],
  ["if ps ax | gawk -i inplace '/x/{exit}'; then :; fi", "awk exit"],
  ["if ps ax | gawk -l ordchr '/x/{exit}'; then :; fi", "awk exit"],
  ["if ps ax | gawk --source='/x/{exit}'; then :; fi", "awk exit"],
  ["if ps ax | gawk -E prog.awk; then :; fi", "awk exit"],
  ["if git log | Head -1 >/dev/null; then :; fi", "head"],
  ["if ps ax | caffeinate grep -q x; then :; fi", "grep"],
  ["if ps ax | gtimeout 5 grep -q x; then :; fi", "grep"],
  ["if ps ax | env -S 'grep -q' x; then :; fi", "grep"],
  ["if ps ax | sed -n '$q' >/dev/null; then :; fi", "sed q"],
  ["if ps ax | sed -n '/x/q5' >/dev/null; then :; fi", "sed q"],
];

test("every bypass of review round 5 is refused", () => {
  for (const [code, reader] of R5_BYPASSES) {
    assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [{ line: 2, reader }], code);
  }
});

// A sandbox repo with one tracked file, checked by --all.
function lintOne(name, content, mode, env = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shell-early-exit-file-"));
  const run = (args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });
  run(["init", "-q"]);
  fs.mkdirSync(path.dirname(path.join(root, name)), { recursive: true });
  fs.writeFileSync(path.join(root, name), content, { mode });
  run(["add", name]);
  const r = spawnSync("node", [LINT, "--all"], { cwd: root, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: root, ...env } });
  fs.rmSync(root, { recursive: true, force: true });
  return r;
}

test("every file bash can run or source is read: odd #! lines, no #! line, .zsh, a BOM", () => {
  const wait = "while ps ax | grep -q run-merge-gate; do sleep 1; done\n";
  const files = [
    ["wait-env-s", "#!/usr/bin/env -S bash -euo pipefail\n" + wait, 0o755],
    ["wait-no-shebang", wait, 0o755],
    ["wait-dash", "#!/bin/dash\n" + wait, 0o755],
    ["wait-ksh", "#!/bin/ksh\n" + wait, 0o755],
    ["lib/wait.zsh", wait, 0o644],
    ["wait-bom", "﻿#!/bin/bash\n" + wait, 0o755],
    ["lib/false.sh", "#!/bin/false\n" + wait, 0o644],
    ["tools/runner", "#!/usr/local/bin/bash\n" + wait, 0o644],
  ];
  for (const [name, content, mode] of files) {
    const r = lintOne(name, content, mode);
    assert.equal(r.status, 1, name + ": " + r.stdout + r.stderr);
    assert.match(r.stdout, /SHELL-EARLY-EXIT: "\| grep"/, name);
  }
  for (const [name, first] of [["tool.py", "#!/usr/bin/env python3"], ["tool", "#!/usr/bin/env node"], ["tool.rb", "#!/usr/bin/ruby"]]) {
    assert.equal(lintOne(name, first + "\nx = f(1) if a else 2\n", 0o755).status, 0, name);
  }
});

test("the parser is loaded only when every file it loads has the sha256 of shell-parser/manifest.sha256", () => {
  const volume = fs.mkdtempSync(path.join(os.tmpdir(), "shell-early-exit-volume-"));
  const env = { PARENTODO_BUILD_VOLUME_ROOT: volume };
  const clean = "#!/bin/bash\nset -euo pipefail\nps ax | grep x >/dev/null\n";
  try {
    const first = lintOne("ok.sh", clean, 0o755, env);
    assert.equal(first.status, 0, "a fresh install loads: " + first.stdout + first.stderr);
    const [install] = fs.readdirSync(path.join(volume, "DerivedData", "shell-parser-node-modules"));
    const index = path.join(volume, "DerivedData", "shell-parser-node-modules", install, "node_modules", "sh-syntax", "lib", "sync", "index.cjs");
    fs.writeFileSync(index, "exports.parse = () => ({ type: 'File', stmts: [] });\nexports.LangVariant = {};\nexports.BinCmdOperator = {};\n");
    const swapped = lintOne("ok.sh", clean, 0o755, env);
    assert.equal(swapped.status, 1, "a replaced index.cjs is loaded");
    assert.match(swapped.stderr + swapped.stdout, /SHELL-EARLY-EXIT:PARSER_UNTRUSTED: lib\/sync\/index\.cjs .* Fix: re-run npm ci for the shell parser/);
    fs.rmSync(path.join(path.dirname(index), "..", "..", "main.wasm"));
    assert.match(lintOne("ok.sh", clean, 0o755, env).stderr, /PARSER_UNTRUSTED: lib\/sync\/index\.cjs, main\.wasm /);
  } finally {
    fs.rmSync(volume, { recursive: true, force: true });
  }
});

// Review round 6 of fix/gate-running-helper: each passed the 9baa3d79 rule. Literal words are read without modelling
// option arguments (lead call 2026-11-25).
const R6_BYPASSES = [
  ["if ps ax | grep --context -q run-merge-gate; then :; fi", "grep"],
  ["if ps ax | grep -e -q x; then :; fi", "grep"],
  ["if ps ax | grep --regexp -q x; then :; fi", "grep"],
  ["if ps ax | grep --max-count=1 x >/dev/null; then :; fi", "grep"],
  ["if ps ax | gsed --expression=1q >/dev/null; then :; fi", "sed q"],
  ["if ps ax | sed --expression=1q >/dev/null; then :; fi", "sed q"],
  ["if ps ax | sed -e1q >/dev/null; then :; fi", "sed q"],
  ["first=$(yes | awk 'BEGIN { getline; print }')", "awk exit"],
  ["if ps ax | mawk -W exec stop.awk; then :; fi", "awk exit"],
  ["if ps ax | mawk -Wexec=stop.awk; then :; fi", "awk exit"],
  ["if ps ax | gawk '@include \"stop.awk\"'; then :; fi", "awk exit"],
];

test("every bypass of review round 6 is refused", () => {
  for (const [code, reader] of R6_BYPASSES) {
    assert.deepEqual(earlyExits("#!/bin/bash\n" + code + "\n"), [{ line: 2, reader }], code);
  }
});

test("SHELL-PIPEFAIL reads the files SHELL-EARLY-EXIT reads: an executable with no #! line, a BOM before #!", () => {
  const body = "xcodebuild test | tail -5\n";
  for (const [name, content] of [["bin/run", body], ["bin/run.sh", "﻿#!/bin/bash\n" + body], ["bin/odd", "#!/opt/homebrew/opt/node/../bash\n" + body]]) {
    const r = lintOne(name, content, 0o755);
    assert.equal(r.status, 1, name + ": " + r.stdout + r.stderr);
    assert.match(r.stdout, /SHELL-PIPEFAIL/, name);
  }
  assert.equal(lintOne("tool", "#!/usr/bin/env -S python3 -u\nx = f(1) if a else 2\n", 0o755).status, 0, "env -S python3");
});

// Gate run 2 of fix/gate-running-helper (2026-11-26), .agents/skills/formal-sync-scheduler/lib.sh: the hit on the
// piped awk came from its -v "$name" value, and the message said "awk exit". The exit in the unpiped awk on the next
// line is not part of it.
test("an expansion is named as the cause of a hit, and an unpiped reader on the next line is not bound to it", () => {
  const keepOnly = "#!/bin/bash\n"
    + "kind=\"$(cfg_names \"$cfg\" | awk -v n=\"$name\" '$2 == n { print $1 }')\"\n"
    + "awk '/^(INVARIANTS|PROPERTIES)/ { exit } { print }' \"$cfg\" > \"$out\"\n";
  assert.deepEqual(earlyExits(keepOnly), [{ line: 2, reader: "awk with an expansion" }]);
  assert.deepEqual(earlyExits(keepOnly.replace("awk -v n=\"$name\" '", "n=\"$name\" awk 'BEGIN { n = ENVIRON[\"n\"] } ")), []);
  assert.match(earlyExitMessage("lib.sh", 2, "awk with an expansion"), /holds an expansion.*ENVIRON/);
  assert.deepEqual(earlyExits("#!/bin/bash\nv=\"$(sed -n -E 's/^x (y)/\\1/p' \"$f\" | head -1)\"\n"), [{ line: 2, reader: "head" }]);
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
