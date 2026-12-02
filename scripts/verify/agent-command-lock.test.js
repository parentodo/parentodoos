const assert = require("node:assert/strict");
const os = require("node:os");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const idOf = (command) => (evaluate(command).allowed ? "allowed" : evaluate(command).id);
const TREE = "f56e2fce5fa20000000000000000000000000000";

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

// A branch named refs/gates/... resolved as a stamp, and the volumes here do not tell refs/Gates from refs/gates.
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

// After an unlink the holder keeps a lock on a file no path names, and the next taker gets a new file at once.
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

// A list of removers always lacks one (grm deleted the file of a held lock). The rule lists the
// programs that only read; every other program that names the file is refused.
test("refuses every program that names the dev/build lock file, except the ones that only read it", () => {
  const lock = "/tmp/parentodo-dev-build.lock";
  for (const command of [
    "grm " + lock,
    "trash " + lock,
    "trash -F /private" + lock,
    "srm " + lock,
    "shred -u " + lock,
    "gmv " + lock + " /tmp/old.lock",
    "tar --remove-files -cf /tmp/x.tar " + lock,
    "zip -m /tmp/x.zip " + lock + ".session",
    "node -e \"require('fs').unlinkSync('" + lock + "')\"",
    "python3 -c \"import os; os.remove('" + lock + "')\"",
    "osascript -e 'do shell script \"rm " + lock + "\"'",
    "find /tmp -name parentodo-dev-build.lock -delete",
    "xargs rm " + lock,
    "f=" + lock + "; grm \"$f\"",
    "f=" + lock,
    "cat /tmp/record > " + lock,
    "cat /dev/null >" + lock + ".session",
    "ls -l " + lock + " > " + lock,
    "grm /tmp/parentodo-dev-b*",
    "trash /private/tmp/*.lock",
    "tar --remove-files -cf /tmp/x.tar /tmp/*",
    "sudo grm " + lock,
    "bash -c 'grm " + lock + "'",
    "hc exec --on imac /bin/zsh -lc 'trash " + lock + "'",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*cat, ls, stat, test, \[, head, tail, lsof or fuser.*scripts\/build\/gate-running\.sh/, command);
  }
  for (const command of [
    "cat " + lock,
    "ls -l " + lock + " " + lock + ".session",
    "stat -f %i " + lock,
    "test -e " + lock,
    "[ -s " + lock + " ]",
    "head -3 " + lock,
    "tail -f " + lock,
    "lsof " + lock,
    "fuser " + lock,
    "sudo lsof /private" + lock,
    "if [ -e " + lock + " ]; then cat " + lock + "; fi",
    "bash -c 'cat " + lock + "'",
    "cat " + lock + " > /tmp/record-copy",
    "ls /tmp/*.lock",
    "stat /tmp/parentodo-*",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// R3-N2: the kernel resolves these to the folder of the lock, so the shell expands them to the lock file.
test("refuses a glob that reaches the dev/build lock file through dot parts, doubled slashes or the home folder", () => {
  const up = os.homedir().split("/").filter(Boolean).map(() => "..").join("/");
  for (const command of [
    "rm /tmp/../tmp/*.lock",
    "rm /tmp/./*.lock",
    "rm /tmp/.././tmp/*.lock",
    "rm /var/../tmp/*.lock",
    "rm /private/var/../tmp/parentodo-*",
    "rm /tmp/*/../*.lock",
    "rm //tmp//*.lock",
    "rm ~/" + up + "/tmp/*.lock",
    "rm ~root/../../tmp/*.lock",
    "rm --force=/tmp/*.lock",
    "f=/tmp/*.lock",
  ]) {
    assert.equal(idOf(command), "DEV-LOCK-TAMPER", command);
  }
});

// The rule judges every program, so a word that is no path of the lock folder must not read as a glob of it.
test("allows words with glob characters that cannot be a path of the dev/build lock file", () => {
  for (const command of [
    "grep -E '(a|b)' f",
    "grep -rn 'lock_(take|mine)' scripts/build",
    "awk '/^[a-z]/{print}' f",
    "awk '/(foo|bar)/ {print $1}' f",
    "sed -n '/start/,/end/p' f",
    "git commit -m '(wip) x'",
    "git commit -m 'fix(build): refuse a glob like *.lock'",
    "git log --grep '^fix(build)' -- 'scripts/**/*.sh'",
    "rm ~/Library/Caches/x/*",
    "rm -rf ~/.cache/*.lock",
    "ls '/(tmp|var)/*.lock'",
    "rm -rf /tmp/wt-*",
    "rm /tmp/../var/*.lock",
    "du -sh /Volumes/Build/DerivedData/*",
    "find . -name '*.lock' -newer x",
    "node --test scripts/build/gate-hold.test.js",
    "jq '.[] | select(.a == \"b\")' f.json",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("refuses the other ways to write a merge-gate stamp: packed-refs, fast-import, a tag object, a refspec that covers refs/gates", () => {
  for (const command of [
    "echo 'abc refs/gates/t0/" + TREE + "/" + TREE + "' >> .git/packed-refs",
    "printf x > \"$(git rev-parse --git-common-dir)/packed-refs\"",
    "sed -i '' 's/heads/gates/' .git/packed-refs",
    "tee .git/packed-refs < x",
    "python3 -c \"open('.git/packed-refs','a').write('x')\"",
    "node -e \"require('fs').appendFileSync('.git/packed-refs','x')\"",
    "node -e \"require('./scripts/verify/lib/gate-stamp').write('.', 'r')\"",
    "git fast-import < stream",
    "git -C wt fast-import --force",
    "git mktag < tag.txt",
    "git hash-object -w -t tag tag.txt",
    "git hash-object -ttag -w --stdin",
    "git tag -a v1 -m 'parentodo-gate-record 1'",
    "git config --add remote.origin.fetch 'refs/heads/x:refs/gates/full/" + TREE + "'",
    "git remote add -f x . --mirror=fetch -t refs/gates/full/x",
    "git fetch origin 'refs/*:refs/*'",
    "git fetch . '+refs/heads/x*:refs/g*'",
    "git pull origin 'refs/heads/*:*'",
    "scripts/build/push-std.sh . 'refs/heads/*:refs/*'",
    "git update-ref refs/gates/t0/" + TREE + "/" + TREE + " HEAD",
    "git notes --ref refs/gates/t0/x add -m x HEAD",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
  for (const command of [
    "git fetch origin",
    "git fetch origin '+refs/heads/*:refs/remotes/origin/*'",
    "git fetch origin dev/build:refs/remotes/origin/dev/build",
    "git config --get remote.origin.fetch",
    "git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'",
    "git remote add fork https://example.com/x.git",
    "cat .git/packed-refs",
    "grep gates .git/packed-refs",
    "git pack-refs --all",
    "git gc",
    "git tag -a v1 -m x",
    "git hash-object -w notes.txt",
    "git for-each-ref refs/gates",
    "git show-ref --verify refs/gates/full/" + TREE,
    "git cat-file tag refs/gates/full/" + TREE,
    "node scripts/verify/lib/gate-stamp.js check refs/gates/full/" + TREE + " " + TREE,
    "scripts/verify/run-merge-gate.sh --fetch-stamps",
    "scripts/verify/fetch-gate-stamps.sh",
    "scripts/verify/run-merge-gate.sh --push",
    "scripts/build/push-std.sh origin 'refs/heads/fix/*:refs/heads/fix/*'",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// The holder of a gate session is one perl process, and the guard let "pkill -f" and "kill <pid>" stop it.
test("refuses kill, pkill and killall that can stop the holder of a gate session", () => {
  const holder = { pid: 4242, name: "perl", args: "perl /Volumes/Build/Worktrees/land/scripts/build/lib/gate-hold-holder.pl train-c" };
  const verdict = (command, session = () => holder) => evaluate(command, 0, false, { session });
  for (const command of [
    "kill 4242",
    "kill -9 4242",
    "kill -TERM 4242",
    "kill -s USR1 4242",
    "kill -USR2 4242",
    "kill 1 4242 7",
    "kill -9 -- -4242",
    "sudo kill -9 4242",
    "/bin/kill 4242",
    "pkill perl",
    "pkill -9 perl",
    "pkill -x perl",
    "pkill -i PERL",
    "pkill 'p.rl'",
    "pkill -v node",
    "killall perl",
    "killall -9 perl",
    "killall -m 'per.'",
    "pkill -f gate-hold",
    "pkill -f 'gate-hold-holder\\.pl'",
    "pkill -f train-c",
    "pkill -f scripts/build",
    "pkill -KILL -f land",
    "pkill -f .",
    "pkill -f '['",
    "pkill -u jpark -f gate-hold",
    "kill $(pgrep -f gate-hold)",
    "kill -9 `pgrep perl`",
    "bash -c 'pkill -f gate-hold'",
    "cd wt && pkill -f train-c",
  ]) {
    assert.equal(verdict(command).id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict(command).message, /Fix: .*scripts\/build\/gate-hold\.sh done/, command);
  }
  for (const command of [
    "kill 4243",
    "kill -9 123 456",
    "kill %1",
    "kill -l",
    "kill $(cat /tmp/server.pid)",
    "kill $(pgrep -f 'node --test')",
    "pkill -f 'node --test'",
    "pkill -f row-watcher",
    "pkill -f 'sleep 600'",
    "pkill node",
    "pkill -x per",
    "pkill -f -x gate-hold",
    "killall Simulator",
    "killall -m 'nod.'",
    "pgrep -fl gate-hold",
    "ps -p 4242 -o args=",
  ]) {
    assert.equal(verdict(command).allowed, true, command);
  }
  // No session runs: the patterns that would match a holder are still refused, and a pid is only a number.
  for (const command of ["pkill -f gate-hold-holder", "killall perl", "pkill perl"]) assert.equal(verdict(command, () => null).id, "DEV-LOCK-TAMPER", command);
  assert.equal(verdict("kill 4242", () => null).allowed, true);
  assert.equal(evaluate("kill 4242").allowed, true, "evaluate without a session reader looked for a holder");
});

// These send commits without pre-push, so without the lock, the receipts and the checks.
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

// The main checkout's pre-push on disk is older than the lock, so there a raw push runs beside a gate
// and no hook refuses it. push-std.sh is the one push an agent runs.
test("refuses a raw git push and names push-std.sh", () => {
  for (const command of [
    "git push",
    "git push origin fix/x",
    "git push -u origin HEAD",
    "git push -n origin dev/build",
    "git -C /Users/jpark/parentodoos push origin fix/x:fix/x",
    "git --git-dir=c/.git push origin HEAD:refs/heads/gd1",
    "git --git-dir=c/.git --work-tree=c push origin HEAD",
    "GIT_DIR=c/.git git push origin HEAD:refs/heads/x",
    "/usr/bin/git push origin fix/x",
    "git-push origin fix/x",
    "bash -c 'git push origin fix/x'",
    "cd wt && git push origin fix/x",
    "out=\"$(git push origin fix/x 2>&1)\"",
    "hc exec --on imac /bin/zsh -lc 'cd wt && git push origin fix/x'",
    "git push ../origin.git HEAD:refs/heads/x",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "RAW-GIT-PUSH", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/push-std\.sh/, command);
  }
  for (const command of [
    "git -c alias.p='push --no-verify' p origin HEAD:refs/heads/al1",
    "git -c alias.p=push p origin HEAD",
    "git -c 'alias.p=!git push' p",
    "git config alias.p push",
    "git config --global alias.sp 'send-pack'",
    "git config set alias.p 'push -f'",
  ]) {
    assert.equal(idOf(command), "RAW-GIT-PUSH", command);
  }
  for (const command of [
    "scripts/build/push-std.sh origin fix/x",
    "scripts/build/push-std.sh --session train-c origin HEAD:fix/x",
    "bash scripts/build/push-std.sh -n origin fix/x",
    "cd wt && ./scripts/build/push-std.sh -u origin HEAD",
    "git stash push -m wip",
    "git log --grep push",
    "git commit -m 'docs: git push goes through push-std.sh'",
    "git config push.default simple",
    "git config alias.st status",
    "git -c alias.l='log --oneline' l",
    "git remote set-url --push origin x",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
  assert.equal(idOf("git push origin dev/build:main"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("git push --no-verify origin fix/x"), "GIT-HOOK-SKIP");
  assert.equal(idOf("git push origin HEAD:refs/gates/full/" + TREE), "CHECK-PASS-FORGED");
  assert.equal(idOf("scripts/build/push-std.sh --session train-c origin HEAD:main"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("scripts/build/push-std.sh --session train-c origin HEAD:refs/gates/full/" + TREE), "CHECK-PASS-FORGED");
});

// node resolves merge-gate without its extension, and that run wrote a stamp.
test("refuses the pass writers named without .js", () => {
  for (const command of [
    "node scripts/verify/merge-gate --record full",
    "node ./scripts/verify/merge-gate --record design",
    "./scripts/verify/merge-gate --record full",
    "scripts/verify/merge-gate.js --record full",
    "cd wt && node scripts/verify/Merge-Gate --record full",
    "node scripts/verify/check-stamps record . all " + TREE + " - 20-shell-pipefail",
    "scripts/verify/check-stamps record . all " + TREE + " - 20-shell-pipefail",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
  for (const command of [
    "node scripts/verify/merge-gate --plan dev/build",
    "node --test scripts/verify/merge-gate.test.js",
    "node scripts/verify/check-stamps lookup . all " + TREE + " - 20-shell-pipefail",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// A glob that the shell expands to the lock file removes it like its name does.
test("refuses a file writer whose glob can match the dev/build lock file", () => {
  for (const command of [
    "rm -f /tmp/*.lock",
    "rm /tmp/parentodo-*",
    "rm /tmp/parentodo-dev-b*",
    "rm -f /private/tmp/*.lock",
    "rm -rf /tmp/*",
    "unlink /tmp/parentodo-dev-b?ild.lock",
    "mv /tmp/parentodo-* /tmp/old/",
    "rm /tmp/parentodo-dev-[a-c]uild.lock",
    "rm /tmp/parentodo-dev-b*.session",
    "rm /tmp/{parentodo,other}-dev-build.lock",
    "rm /tmp/**/*.lock",
    "rm /t*/parentodo-dev-b*.lo*",
    "rm /tmp/parentodo-^x*",
    "rm /tmp//*.lock",
    "sudo rm -f /tmp/p*",
    "bash -c 'rm -f /tmp/*.lock'",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*scripts\/build\/gate-running\.sh/, command);
  }
  for (const command of [
    "rm -rf /tmp/wt-*",
    "rm -rf /tmp/*.xcresult",
    "rm -f /private/tmp/claude-501/scratchpad/*.lock",
    "rm /tmp/other-*.lock",
    "rm /tmp/parentodo-dev-[c-z]uild.lock",
    "rm -rf /Volumes/Build/DerivedData/*",
    "ls /tmp/*.lock",
    "cat /tmp/parentodo-*",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// /tmp is a symlink to /private/tmp, so removing or moving either folder empties the path that names the lock file, and
// a root-owned folder is no help: sudo still removes it. A use of /tmp that leaves the folder in place stays allowed.
test("refuses a command that removes or moves the folder that holds the dev/build lock", () => {
  for (const command of [
    "rm -rf /private/tmp",
    "rm -rf /tmp",
    "rm -rf /tmp/",
    "rm -rf //tmp",
    "rm -rf /tmp/.",
    "sudo rm -rf /private/tmp",
    "rmdir /private/tmp",
    "unlink /tmp",
    "trash /private/tmp",
    "grm -rf /private/tmp",
    "shred -u /tmp",
    "mv /private/tmp /tmp-away",
    "mv /tmp /tmp-away",
    "gmv /tmp /tmp-away",
    "mv -t /tmp-away /tmp",
    "rm -rf /private",
    "rm -rf /",
    "rm -rf /t*",
    "rm -rf /private/t*",
    "rm -rf /*",
    "find /private/tmp -maxdepth 1 -delete",
    "find /tmp -delete",
    "find -L /tmp -delete",
    "find -P -L /private/tmp -maxdepth 1 -delete",
    "find /tmp -maxdepth 1 -exec rm {} +",
    "find /Users/jpark -exec rm -rf /private/tmp \\;",
    "find /tmp -exec sh -c 'rm -rf /private/tmp' \\;",
    "find /tmp -name '*.lock' -delete",
    "find /tmp -name 'wt-*' -o -delete",
    "find /tmp -regex '.*lock' -delete",
    "zip -rm /tmp/a.zip /private/tmp",
    "rsync -a --remove-source-files /private/tmp /tmp-away",
    "trash-put /tmp",
    "gio trash /tmp",
    "busybox rm -rf /tmp",
    "bash -c 'rm -rf /private/tmp'",
    "hc exec --on imac /bin/zsh -lc 'mv /tmp /tmp-away'",
    "xargs rm -rf /private/tmp",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "DEV-LOCK-TAMPER", command);
    assert.match(verdict.message, /Fix: .*leave the lock's folder alone.*scripts\/build\/gate-running\.sh/, command);
  }
  for (const command of [
    "ls /tmp",
    "cat /tmp/x",
    "mkdir -p /tmp/x",
    "cd /tmp && pwd",
    "du -sh /tmp",
    "rm -rf /tmp/wt-*",
    "rm -rf /tmp/*.xcresult",
    "rm -f /private/tmp/claude-501/scratchpad/*.lock",
    "rm /tmp/other-*.lock",
    "mv /tmp/x /tmp-away/y",
    "mv /tmp/x /tmp",
    "mv file /tmp",
    "mv -t /tmp file",
    "mv -t /tmp /tmp/wt-x",
    "mv --target-directory=/tmp file",
    "cp -a /tmp/x /tmp-away",
    "find /tmp -name x",
    "find -L /tmp -name x",
    "find /tmp -maxdepth 1 -name 'wt-*' -exec rm -rf {} +",
    "find /tmp -maxdepth 1 -name '*.xcresult' -delete",
    "find /tmp -name '*.tmp' -delete",
    "find /tmp -name '*.lock' -newer x",
    "find / -name x -delete",
    "find . -name '*.lock' -newer x",
    "find /tmp/wt-x -delete",
    "ls /tmp/*.lock",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// Only the lead pushes it, with the id of the commit it gated written out, so the push cannot send another commit than
// the one the lead looked at.
test("refuses a push to dev/build through push-std.sh unless it carries --lead-dev-build and a full commit id", () => {
  const ID = "a".repeat(40);
  for (const command of [
    "scripts/build/push-std.sh origin HEAD:dev/build",
    "scripts/build/push-std.sh --session train-c origin HEAD:dev/build",
    "bash scripts/build/push-std.sh -n origin dev/build",
    "scripts/build/push-std.sh origin +lane:refs/heads/dev/build",
    "scripts/build/push-std.sh --lead-dev-build HEAD origin dev/build",
    "scripts/build/push-std.sh --lead-dev-build \"$(git rev-parse dev/build)\" origin dev/build",
    "scripts/build/push-std.sh --lead-dev-build " + ID.slice(0, 12) + " origin dev/build",
    "scripts/build/push-std.sh --mirror origin",
    "scripts/build/push-std.sh --lead-dev-build " + ID + " --mirror origin",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "LEAD-PUSH-ONLY", command);
    assert.match(verdict.message, /Fix: .*hand the lane to the lead/, command);
  }
  for (const command of [
    "scripts/build/push-std.sh --lead-dev-build " + ID + " origin dev/build",
    "scripts/build/push-std.sh --session train-c --lead-dev-build " + ID + " origin dev/build",
    "cd /Volumes/Build/Worktrees/land && scripts/build/push-std.sh --lead-dev-build " + ID + " --session train-c origin HEAD:refs/heads/dev/build",
    "scripts/build/push-std.sh origin HEAD:refs/heads/fix/dev/build",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
  assert.equal(idOf("scripts/build/push-std.sh --lead-dev-build " + ID + " origin dev/build:main"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("scripts/build/push-std.sh --lead-dev-build " + ID + " origin HEAD:refs/gates/full/" + TREE), "CHECK-PASS-FORGED");
  assert.equal(idOf("scripts/build/push-std.sh --lead-dev-build " + ID + " --no-verify origin dev/build"), "GIT-HOOK-SKIP");
  assert.equal(idOf("PARENTODO_DEV_LOCK_LEAD_PUSH=" + ID + " scripts/build/push-std.sh origin dev/build"), "LEAD-PUSH-ONLY");
});
