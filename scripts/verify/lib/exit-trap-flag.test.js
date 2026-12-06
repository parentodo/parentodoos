const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { exitTrapHits, exitTrapMessage } = require("./exit-trap-flag");
const { EXIT_TRAP_PENDING } = require("../check-shell-pipefail");

// The shape every flagged script had (#139): set -e, a cleanup EXIT trap that ends in a command that succeeds.
const BARE = `#!/bin/bash
set -euo pipefail
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo "\${1:-$undefined_name}"
`;
// The fix the scripts use now.
const FLAGGED = `#!/bin/bash
set -euo pipefail
work="$(mktemp -d)"
completed=false; trap 'exit_status=$?; rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT
echo "\${1:-$undefined_name}"
[ "\${1:-}" != fail ] || exit 3
completed=true
`;

function runBash(t, source, ...args) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "exit-trap-flag-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.writeFileSync(path.join(dir, "s.sh"), source);
  return spawnSync("/bin/bash", [path.join(dir, "s.sh"), ...args], { encoding: "utf8" });
}

test("under /bin/bash a set -u death fails the flagged script, and its pass and its own failure keep their status", (t) => {
  const major = Number(spawnSync("/bin/bash", ["-c", "echo ${BASH_VERSINFO[0]}"], { encoding: "utf8" }).stdout.trim());
  if (major === 3) assert.equal(runBash(t, BARE).status, 0, "bash 3.2 turns the death of the bare shape into exit 0 (#139)");
  const died = runBash(t, FLAGGED);
  assert.equal(died.status, 1, died.stderr);
  assert.match(died.stderr, /undefined_name: unbound variable/);
  assert.equal(runBash(t, FLAGGED, "ok").status, 0);
  assert.equal(runBash(t, FLAGGED, "fail").status, 3);
});

test("a set -e script with an EXIT trap that reads no completion flag is refused at the trap's line", () => {
  assert.deepEqual(exitTrapHits(BARE).map((hit) => hit.line), [4]);
  assert.deepEqual(exitTrapHits(FLAGGED), []);
  for (const [name, source] of [
    ["set -o errexit", BARE.replace("set -euo pipefail", "set -o errexit")],
    ["set -e alone", BARE.replace("set -euo pipefail", "set -e")],
    ["a -e on the #! line", BARE.replace("#!/bin/bash\nset -euo pipefail", "#!/bin/bash -e\n:")],
    ["trap ... 0", BARE.replace("' EXIT", "' 0")],
    ["trap ... SIGEXIT among others", BARE.replace("' EXIT", "' INT SIGEXIT")],
    ["trap -- ... EXIT", BARE.replace("trap '", "trap -- '")],
    ["a trap in a function", BARE.replace(/trap .*\n/, (line) => "f() {\n  " + line + "}\nf\n")],
  ]) assert.equal(exitTrapHits(source).length, 1, name);
});

test("the flag may be read in a function the trap calls, and that function must read $? too", () => {
  const viaFunction = `#!/bin/bash
set -euo pipefail
DONE=false
finish() { local s=$?; [ "$s" -ne 0 ] || [ "$DONE" = true ] || s=1; cleanup; exit "$s"; }
cleanup() { rm -f x; }
trap finish EXIT
DONE=true
`;
  assert.deepEqual(exitTrapHits(viaFunction), []);
  const nested = viaFunction.replace("trap finish EXIT", "outer() { finish; }\ntrap outer EXIT");
  assert.deepEqual(exitTrapHits(nested), [], "a function the trap's function calls counts");
  // build-slot.sh before #139: its handler read UI_RUN, which the script sets to true, but never the status.
  const noStatus = viaFunction.replace("local s=$?;", "local s=0;");
  assert.deepEqual(exitTrapHits(noStatus).map((hit) => hit.why), ["neither its action nor a function it calls reads $?"]);
  const noTrue = viaFunction.replace("DONE=true\n", "");
  assert.deepEqual(exitTrapHits(noTrue).map((hit) => hit.why), ["neither its action nor a function it calls reads a variable this file sets to true"]);
});

test("an action with an expansion is refused, since the lint cannot read it", () => {
  const hits = exitTrapHits(BARE.replace(`trap 'rm -rf "$work"' EXIT`, `trap "rm -rf $work" EXIT`));
  assert.deepEqual(hits.map((hit) => hit.why), ["its action holds an expansion, so the lint cannot read it"]);
});

test("no errexit, a reset, another signal and a trap inside $( ) pass", () => {
  assert.deepEqual(exitTrapHits(BARE.replace("set -euo pipefail", "set -uo pipefail")), []);
  assert.deepEqual(exitTrapHits(BARE.replace(/trap .*\n/, "trap - EXIT\ntrap '' EXIT\ntrap 'rm -rf \"$work\"' INT\n")), []);
  // bash 3.2 runs a $( ) without errexit, so a set -u death there exits 1 (scripts/build/build-slot.sh, the lease).
  assert.deepEqual(exitTrapHits('#!/bin/bash\nset -euo pipefail\nlease="$(trap cleanup EXIT; acquire)" || exit $?\n'), []);
});

test("the escape needs a reason and sits after the trap on its line", () => {
  assert.deepEqual(exitTrapHits(BARE.replace("' EXIT\n", "' EXIT  # exit-trap-ok: the handler lives in a sourced file\n")), []);
  assert.equal(exitTrapHits(BARE.replace("' EXIT\n", "' EXIT  # exit-trap-ok:\n")).length, 1, "no reason");
  assert.equal(exitTrapHits(BARE.replace(/trap .*\n/, (line) => "# exit-trap-ok: above the trap\n" + line)).length, 1, "on the line above");
});

test("the message names the rule, the place and the fix", () => {
  const text = exitTrapMessage("scripts/x.sh", 4, "neither its action nor a function it calls reads $?");
  assert.match(text, /^SHELL-EXIT-TRAP: .*\(neither its action nor a function it calls reads \$\?\).*#139.* at scripts\/x\.sh:4\. Fix: .*LOCAL_BUILD_DONE.*# exit-trap-ok: <reason>/);
});

test("each file on the SHELL-EXIT-TRAP pending list has exactly its listed hits, so the count shrinks when the owner fixes one", () => {
  for (const [file, count] of EXIT_TRAP_PENDING) {
    const source = fs.readFileSync(path.join(__dirname, "..", "..", "..", file), "utf8");
    assert.equal(exitTrapHits(source).length, count, `${file}: set its EXIT_TRAP_PENDING count to the hits it has now, or remove it at 0`);
  }
});

test("a new SHELL-EXIT-TRAP hit fails check-shell-pipefail.js --all, and a flagged script passes it", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "exit-trap-lint-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  fs.writeFileSync(path.join(root, "scripts", "bare.sh"), BARE, { mode: 0o755 });
  fs.writeFileSync(path.join(root, "scripts", "flagged.sh"), FLAGGED, { mode: 0o755 });
  spawnSync("git", ["add", "."], { cwd: root });
  const result = spawnSync("node", [path.join(__dirname, "..", "check-shell-pipefail.js"), "--all"], { cwd: root, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: root } });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /SHELL-EXIT-TRAP: .* at scripts\/bare\.sh:4\./);
  assert.doesNotMatch(result.stdout, /flagged\.sh/);
});
