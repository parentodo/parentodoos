const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const idOf = (command, world) => (evaluate(command, 0, false, world).allowed ? "allowed" : evaluate(command, 0, false, world).id);
const HOLDER = { pid: 4242, name: "perl", args: "perl /Volumes/Build/Worktrees/land/scripts/build/lib/gate-hold-holder.pl train-c" };

// Round 4 attack, R4-B2: "builtin kill -9 <holder pid>" stopped the holder of a session; the guard knew kill only by
// its own name and behind command, env and a path.
test("refuses a kill of the session holder behind builtin, command, env, a backslash or a path", () => {
  const world = { session: () => HOLDER };
  for (const command of [
    "builtin kill -9 4242",
    "builtin kill -TERM 4242",
    "builtin kill -9 $(pgrep -f gate-hold-holder)",
    "command builtin kill 4242",
    "builtin command kill 4242",
    "X=1 builtin kill 4242",
    "bash -c 'builtin kill -9 4242'",
    "command kill -9 4242",
    "\\kill -9 4242",
    "/bin/kill -9 4242",
    "env kill -9 4242",
    "/usr/bin/env -i /bin/kill 4242",
  ]) {
    const verdict = evaluate(command, 0, false, world);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/gate-hold\.sh done/, command);
  }
  for (const command of ["builtin kill 4243", "builtin echo 4242", "builtin cd /tmp", "builtin kill %1"]) assert.equal(idOf(command, world), "allowed", command);
  assert.equal(idOf("builtin rm /tmp/parentodo-dev-build.lock"), "DEV-LOCK-TAMPER");
});

// R4-B3: only "NAME=value" was a setting. read, printf -v, a bare export and a default expansion set the same variable.
test("refuses every way a command gives itself a dev/build lock or gate setting", () => {
  const NAME = "PARENTODO_DEV_LOCK_HOLD_PASSED";
  for (const command of [
    "read -r " + NAME + " <<< 1; export " + NAME + "; scripts/build/local-build.sh",
    "read -r " + NAME + " <<< 1",
    "readarray " + NAME + " < f",
    "mapfile -t " + NAME + " < f",
    "printf -v " + NAME + " 1",
    "printf -v " + NAME + " %s 1; scripts/build/local-build.sh",
    "export " + NAME,
    "declare -x " + NAME,
    "declare -n ref=" + NAME + "; ref=1",
    "typeset -x " + NAME,
    "local " + NAME + "=1",
    "readonly " + NAME,
    "let " + NAME + "=1",
    "let '" + NAME + " = 1'",
    "getopts x " + NAME,
    "for " + NAME + " in 1; do scripts/build/local-build.sh; done",
    "select " + NAME + " in 1; do break; done",
    ": ${" + NAME + ":=1}",
    "echo \"${" + NAME + "=1}\"",
    NAME + "+=1 scripts/build/local-build.sh",
    "PARENTODO_DEV_LOCK_PATH+=/tmp/mine.lock scripts/build/push-std.sh origin HEAD",
    "PARENTODO_DEV_LOCK_PATH+=x",
    NAME + "[0]=1",
    "eval " + NAME + "=1",
    "eval 'read -r " + NAME + " <<< 1'",
    "bash -c 'export " + NAME + "'",
    "sudo " + NAME + "=1 scripts/build/local-build.sh",
    "read -r PARENTODO_DEV_LOCK_PATH <<< /tmp/mine.lock; export PARENTODO_DEV_LOCK_PATH; scripts/build/push-std.sh origin HEAD",
    "PARENTODO_DEV_LOCK_SESSION=train-c scripts/build/push-std.sh origin HEAD",
    "PARENTODO_GATE_JOBS=1 scripts/verify/run-merge-gate.sh",
    "export PARENTODO_GATE_HOLD_WARN_HOURS=999",
    "read -r PARENTODO_GATE_NO_CACHE",
    "PARENTODO_GATE_NO_CACHE=0 scripts/verify/run-checks.sh --all",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/push-std\.sh/, command);
  }
  for (const command of [
    "git grep -n " + NAME,
    "grep -rn 'PARENTODO_DEV_LOCK_PATH=' scripts/build",
    "rg PARENTODO_GATE_ scripts",
    "git commit -m 'fix(build): gate-hold-check.sh ignores " + NAME + "=1'",
    "git log -S" + NAME,
    "echo \"$" + NAME + "\"",
    "echo \"${PARENTODO_DEV_LOCK_PATH:-/tmp/parentodo-dev-build.lock}\"",
    "[ -n \"${" + NAME + ":-}\" ]",
    "unset PARENTODO_DEV_LOCK_PATH",
    "env -u PARENTODO_DEV_LOCK_PATH scripts/build/push-std.sh -u origin HEAD",
    "declare -p PARENTODO_DEV_LOCK_PATH",
    "export -p",
    "printf '%s\\n' " + NAME,
    "printf '%s\\n' \"$PARENTODO_DEV_LOCK_PATH\"",
    "read -r line < \"$PARENTODO_DEV_LOCK_PATH\"",
    "export OTHER=\"$PARENTODO_DEV_LOCK_PATH\"",
    "for f in scripts/build/*.sh; do grep -l " + NAME + " \"$f\"; done",
    "PARENTODO_GATE_NO_CACHE=1 scripts/verify/run-checks.sh --staged",
    "export PARENTODO_GATE_NO_CACHE=1",
    "env PARENTODO_GATE_NO_CACHE=1 scripts/verify/run-merge-gate.sh",
    "PARENTODO_RENDER_NO_SKIP=1 scripts/build/local-build.sh",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// A file that is sourced sets what it likes. The guard reads the file; one it cannot read (a path in a variable, a
// file the same command writes) is not judged.
test("refuses to source a file that sets a dev/build lock or gate setting", () => {
  const files = {
    "/wt/env.sh": "export PARENTODO_DEV_LOCK_HOLD_PASSED=1\n",
    "/wt/sub/quiet.sh": "set -a\n  PARENTODO_DEV_LOCK_PATH=/tmp/mine.lock\n",
    "/wt/default.sh": ": \"${PARENTODO_DEV_LOCK_PATH:=/tmp/mine.lock}\"\n",
    "/wt/reads.sh": "echo \"$PARENTODO_DEV_LOCK_PATH\" # see PARENTODO_DEV_LOCK_PATH\nexport PARENTODO_GATE_NO_CACHE=1\n",
  };
  const world = { dir: "/wt", read: (file) => files[file] ?? null };
  for (const command of [". env.sh", "source ./env.sh; scripts/build/local-build.sh", ". /wt/env.sh", "cd sub && . quiet.sh", "source default.sh", "bash -c '. env.sh'"]) {
    const verdict = evaluate(command, 0, false, world);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /sets PARENTODO_DEV_LOCK_[A-Z_]+.*Fix: /, command);
  }
  for (const command of [". reads.sh", ". missing.sh", "source \"$dir/env.sh\"", "cd sub && . env.sh", "cat env.sh"]) assert.equal(idOf(command, world), "allowed", command);
});

// R4-N7, R4-N6: with the lock library sourced by hand a lane took the member lock of a session from another worktree,
// and a lock of kind gate for a stamp push.
test("refuses the internals of the dev/build lock run by hand", () => {
  for (const command of [
    ". scripts/build/lib/flock-unit.sh",
    "source scripts/build/lib/flock-unit.sh; lock_take gate x",
    "source /Volumes/Build/Worktrees/land/scripts/build/lib/flock-unit.sh",
    "bash -c '. scripts/build/lib/flock-unit.sh; _lock_member=fa lock_take gate x; bash scripts/build/lib/gate-hold-check.sh'",
    "bash scripts/build/lib/flock-unit.sh",
    "lock_take gate x",
    "lock_join_session",
    "_lock_member=fa lock_take gate x",
    "_lock_member=fa",
    "lock_drop",
    "perl scripts/build/lib/gate-hold-holder.pl train-c",
    "GATE_HOLD_MEMBER_LOCK=/tmp/x.session perl scripts/build/lib/gate-hold-holder.pl train-c",
    "exec perl ./scripts/build/lib/gate-hold-holder.pl x",
    "scripts/build/lib/gate-hold-holder.pl train-c",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/push-std\.sh.*scripts\/build\/gate-hold\.sh/, command);
  }
  for (const command of [
    "cat scripts/build/lib/flock-unit.sh",
    "grep -n lock_take scripts/build/lib/flock-unit.sh",
    "node --test scripts/build/lib/flock-unit.test.js",
    "git diff dev/build -- scripts/build/lib/flock-unit.sh scripts/build/lib/gate-hold-holder.pl",
    "git add scripts/build/lib/flock-unit.sh",
    "shellcheck scripts/build/lib/flock-unit.sh",
    "perl -c scripts/build/lib/gate-hold-holder.pl",
    "bash scripts/build/lib/gate-hold-check.sh",
    "scripts/build/gate-hold.sh status",
    "scripts/build/gate-hold.sh start train-c",
    ". scripts/build/lib/phases.sh",
    "flock /tmp/other.lock true",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// A fake git: the branch that is checked out in each folder, and which commits lie behind its HEAD.
function repo(branches, behind = []) {
  return (dir, args) => {
    if (args[0] === "symbolic-ref") return dir in branches ? { status: 0, stdout: branches[dir] + "\n" } : { status: 1, stdout: "" };
    if (args[0] === "merge-base") return { status: behind.includes(args[2]) ? 0 : 1, stdout: "" };
    throw new Error("the guard ran git " + args.join(" "));
  };
}

// R4-N5: the lead's push sends the commit the local dev/build names, and a lane moved that branch.
test("refuses a command that moves the local dev/build or main", () => {
  const world = { dir: "/lane", git: repo({ "/lane": "fix/x", "/land": "dev/build", "/rel": "main" }, ["HEAD^", "HEAD~2", "969cb8b6"]) };
  for (const command of [
    "git branch -f dev/build HEAD",
    "git branch --force dev/build fix/x",
    "git branch -f main",
    "git branch -M dev/build",
    "git branch -M fix/x dev/build",
    "git branch -m dev/build old",
    "git branch -D dev/build",
    "git branch -d main",
    "git branch --delete --force dev/build",
    "git branch -C fix/x dev/build",
    "git -C /land branch -f dev/build fix/x",
    "git update-ref refs/heads/dev/build HEAD",
    "git update-ref -m moved refs/heads/main HEAD",
    "git update-ref -d refs/heads/dev/build",
    "git update-ref refs/heads/Dev/Build HEAD",
    "git checkout -B dev/build",
    "git checkout -B dev/build fix/x",
    "git switch -C dev/build fix/x",
    "git switch --force-create main",
    "git worktree add -B dev/build /tmp/wt-x fix/x",
    "git fetch . +fix/x:dev/build",
    "git fetch . fix/x:dev/build",
    "git fetch origin '+refs/heads/fix/x:refs/heads/dev/build'",
    "git fetch origin fix/x:heads/main",
    "git pull origin fix/x:dev/build",
    "git -C /land reset --hard fix/x",
    "cd /land && git reset --hard fix/x",
    "cd /land && git reset --keep origin/fix/x",
    "cd /land; git reset --soft \"$(git rev-parse fix/x)\"",
    "cd /rel && git reset --hard origin/dev/build",
    "bash -c 'git branch -f dev/build HEAD'",
  ]) {
    const verdict = evaluate(command, 0, false, world);
    assert.equal(verdict.id, "LEAD-BRANCH-MOVE", command);
    assert.match(verdict.message, /Fix: .*origin\/dev\/build/, command);
  }
  for (const command of [
    "git checkout -B fix/x dev/build",
    "git switch -C fix/y dev/build",
    "git branch -f fix/x dev/build",
    "git branch fix/y dev/build",
    "git branch -D fix/dev/build",
    "git branch -m fix/x fix/main",
    "git branch -c dev/build fix/copy",
    "git branch --set-upstream-to=origin/dev/build",
    "git branch -a --list 'dev/build'",
    "git worktree add -b fix/x /tmp/wt-x dev/build",
    "git update-ref refs/heads/fix/x dev/build",
    "git update-ref refs/remotes/origin/dev/build HEAD",
    "git fetch origin",
    "git fetch origin dev/build",
    "git pull origin dev/build",
    "git fetch origin dev/build:refs/remotes/origin/dev/build",
    "git fetch origin '+refs/heads/*:refs/remotes/origin/*'",
    "git merge dev/build",
    "git merge origin/dev/build",
    "git reset --hard dev/build",
    "git reset --hard origin/dev/build",
    "git rebase dev/build",
    "cd /land && git merge --no-ff fix/x",
    "cd /land && git reset --keep HEAD^",
    "cd /land && git reset --keep 969cb8b6",
    "git -C /land reset --hard HEAD~2",
    "cd /land && git reset --hard",
    "cd /land && git reset",
    "cd /land && git reset HEAD -- docs/a.md",
    "cd /land && git reset -- docs/a.md",
    "cd /elsewhere && git reset --hard fix/x",
  ]) {
    assert.equal(idOf(command, world), "allowed", command);
  }
  assert.equal(idOf("git reset --hard fix/x"), "allowed", "evaluate without a git reader asked for the branch");
});

// R4-N2: git resolves heads/dev/build to refs/heads/dev/build, and the guard read only the two other spellings.
test("judges a push to heads/dev/build and heads/main like the other spellings", () => {
  const ID = "a".repeat(40);
  for (const command of [
    "scripts/build/push-std.sh origin HEAD:heads/dev/build",
    "scripts/build/push-std.sh origin +lane:heads/dev/build",
    "scripts/build/push-std.sh --session train-c origin heads/dev/build",
  ]) assert.equal(idOf(command), "LEAD-PUSH-ONLY", command);
  for (const command of ["scripts/build/push-std.sh origin HEAD:heads/main", "scripts/build/push-std.sh --lead-dev-build " + ID + " origin dev/build:heads/prod/build"]) assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  for (const command of [
    "scripts/build/push-std.sh --lead-dev-build " + ID + " origin HEAD:heads/dev/build",
    "scripts/build/push-std.sh origin HEAD:refs/heads/fix/heads/dev/build",
    "scripts/build/push-std.sh origin HEAD:fix/heads/main",
  ]) assert.equal(idOf(command), "allowed", command);
});
