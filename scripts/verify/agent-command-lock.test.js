const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const idOf = (command) => (evaluate(command).allowed ? "allowed" : evaluate(command).id);
const TREE = "f56e2fce5fa20000000000000000000000000000";

// Pre-review attack of fix/fast-path-lock, B1: push-std.sh is the sanctioned push, and it sent a hand-made stamp to origin.
test("refuses a merge-gate stamp pushed through push-std.sh", () => {
  for (const command of [
    "scripts/build/push-std.sh origin HEAD:refs/gates/full/" + TREE,
    "bash scripts/build/push-std.sh origin HEAD:refs/gates/design/" + TREE,
    "scripts/build/Push-Std.sh origin HEAD:refs/gates/full/" + TREE,
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
  assert.equal(idOf("scripts/build/push-std.sh -u origin fix/fast-path-lock"), "allowed");
});

// B2: a branch named refs/gates/... resolved as a stamp, and the volumes here do not tell refs/Gates from refs/gates.
test("refuses a branch named like a stamp and a stamp written under another letter case", () => {
  for (const command of [
    "git checkout -b refs/gates/full/" + TREE,
    "git switch -c refs/gates/full/" + TREE,
    "git worktree add -b refs/gates/full/" + TREE + " /tmp/x",
    "git branch refs/gates/full/" + TREE,
    "git update-ref refs/Gates/full/" + TREE + " HEAD",
    "git update-ref REFS/GATES/full/" + TREE + " HEAD",
    "git update-ref refs/Parentodo-Checks/x HEAD",
    "node scripts/verify/Merge-Gate.js --record full",
    "node scripts/verify/Check-Stamps.js record --tree x",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
  for (const command of ["git checkout -b fix/gates-doc", "git switch dev/build", "git worktree add /tmp/x -b fix/lock"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// B3: after an unlink the holder keeps a lock on a file no path names, and the next taker gets a new file at once.
// The file text is the holder record pre-push reads the kind from, so a write to it is refused too.
test("refuses a command that removes, moves or rewrites the dev/build lock file", () => {
  for (const command of [
    "rm /tmp/parentodo-dev-build.lock",
    "rm -f /private/tmp/parentodo-dev-build.lock",
    "unlink /tmp/parentodo-dev-build.lock",
    "mv /tmp/parentodo-dev-build.lock /tmp/old.lock",
    "sudo rm -f /tmp/parentodo-dev-build.lock",
    "bash -c 'rm -f /tmp/parentodo-dev-build.lock'",
    ": > /tmp/parentodo-dev-build.lock",
    "printf 'kind=gate\\n' >> /tmp/parentodo-dev-build.lock",
    "cp /tmp/record /tmp/parentodo-dev-build.lock",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/gate-running\.sh/, command);
  }
  for (const command of ["cat /tmp/parentodo-dev-build.lock", "ls -l /tmp/parentodo-dev-build.lock", "lsof /tmp/parentodo-dev-build.lock", "rm /tmp/other.lock"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// A command that moves the lock gets a lock of its own, so its push runs beside a gate. Tests set the path inside node.
test("refuses a command that sets PARENTODO_DEV_LOCK_*", () => {
  for (const command of [
    "PARENTODO_DEV_LOCK_PATH=/tmp/mine scripts/build/push-std.sh origin HEAD",
    "export PARENTODO_DEV_LOCK_PATH=/tmp/mine",
    "export FOO=1 PARENTODO_DEV_LOCK_PATH=/tmp/mine",
    "declare -x PARENTODO_DEV_LOCK_PATH=/tmp/mine",
    "env PARENTODO_DEV_LOCK_PATH=/dev/null scripts/build/push-std.sh origin HEAD",
    "PARENTODO_DEV_LOCK_PATH=/tmp/mine",
    "cd wt && PARENTODO_DEV_LOCK_WAIT_SECONDS=1 scripts/build/push-std.sh origin HEAD",
    "bash -c 'PARENTODO_DEV_LOCK_PATH=/tmp/mine git push origin HEAD'",
    "hc exec --on imac /bin/zsh -lc 'PARENTODO_DEV_LOCK_PATH=/tmp/mine scripts/build/push-std.sh origin HEAD'",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/push-std\.sh/, command);
  }
  for (const command of [
    "grep -n PARENTODO_DEV_LOCK_PATH scripts/build/lib/flock-unit.sh",
    "echo \"$PARENTODO_DEV_LOCK_PATH\"",
    "node --test scripts/build/push-std.test.js",
    "git commit -m 'fix(build): refuse PARENTODO_DEV_LOCK_PATH=x in agent commands'",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// N2 of the same attack: these send commits without pre-push, so without the lock, the receipts and the checks.
test("refuses the git commands that push without the pre-push hook", () => {
  for (const command of [
    "git send-pack ../origin.git HEAD:refs/heads/dev/build",
    "git -C wt send-pack https://github.com/parentodo/parentodoos.git HEAD:refs/heads/lane",
    "git-send-pack ../origin.git HEAD:refs/heads/lane",
    "printf 'push refs/heads/a:refs/heads/a\\n\\n' | git remote-https origin https://github.com/parentodo/parentodoos.git",
    "git-remote-https origin https://github.com/parentodo/parentodoos.git",
    "git receive-pack ../origin.git",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "GIT-HOOK-SKIP", command);
    assert.match(verdict.message, /Fix: push with scripts\/build\/push-std\.sh/, command);
  }
  for (const command of ["git remote -v", "git remote show origin", "git log --grep send-pack", "git ls-remote origin"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});
