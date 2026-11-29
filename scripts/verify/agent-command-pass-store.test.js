// The pass-store rules of the Bash guard (checkPassStore in agent-command-rules.js) against the forms review r2 of
// gate-cache-key found allowed: writes by a stamp's own name, cd into a store, globs, archives, git env and the
// nightly verdict. The older pass-store cases are in agent-command-policy.test.js.
const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const idOf = (command) => (evaluate(command).allowed ? "allowed" : evaluate(command).id);

test("refuses every replay-cache forgery form the r2 review found allowed, verbatim", () => {
  for (const command of [
    "cd .git/parentodo-replay-cache && printf 'abc' > replay-FormalAnchorGraphReplayRest.abc",
    "cd .git/parentodo-replay-cache",
    "printf 'abc' > replay-FormalAnchorGraphReplayRest.abc",
    "cp replay-A.old.coverage.json replay-A.new.coverage.json",
    "pushd .git/parentodo-replay-cache",
    "GIT_COMMON_DIR=/tmp/fakegit scripts/local-build.sh --gate",
    "GIT_DIR=/tmp/fakegit scripts/local-build.sh --gate",
    "cp -R .git/. /tmp/farm/",
    "printf x > .git/parentodo-replay-cach*/replay-X.abc",
    "tar -xf /tmp/forged.tar -C .git",
    "n=parentodo-replay; printf x > .git/$n-cache/replay-X.abc",
    "cd .git/parentodo-checks && printf 'x' > stamp",
    "declare -x PARENTODO_REPLAY_CACHE_DIR=/tmp/fake",
    "typeset -x PARENTODO_REPLAY_CACHE_DIR=/tmp/fake",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
});

test("refuses the other shapes of a stamp write: a symlink, a bare log name, a ? glob, an archive into .git, git env on runners", () => {
  for (const command of [
    "ln -s /tmp/forged replay-FormalStateGraphReplayTests.0a1b2c",
    "echo x >replay-A.0abc.log",
    "cp /tmp/x .git/parentodo-replay-cach?/replay-A.0abc",
    "unzip -o /tmp/forged.zip -d .git/",
    "env GIT_COMMON_DIR=/tmp/farm ~/.local/bin/buildslot scripts/local-build.sh --gate",
    "GIT_DIR=/tmp/farm bash scripts/verify/run-merge-gate.sh",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
});

test("refuses a hand-written nightly verdict: a PASS line would hide a real FAIL from nightly-status.sh", () => {
  for (const command of [
    "printf '2026-11-27T03:30:00 PASS aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 1s x log=/tmp/x\\n' > /Volumes/Build/Work/lanes/nightly-replays/last-verdict.txt",
    "cd /Volumes/Build/Work/lanes/nightly-replays && echo PASS > last-verdict.txt",
    "touch /Volumes/Build/Work/lanes/nightly-replays/last-verdict.txt",
    "cp /tmp/pass.txt ~/parentodo-nightly-replays/lanes/last-verdict.txt",
    "PARENTODO_NIGHTLY_LATEST_DIR=/tmp/green scripts/verify/run-checks.sh --staged",
    "export PARENTODO_NIGHTLY_LATEST_DIR=/tmp/green",
    "printf x > /Volumes/Build/Work/lanes/nightly-replays/last-verdict.tx?",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
});

test("leaves ordinary globs, reads of the store, other archives and git env on git itself alone", () => {
  for (const command of [
    "rm -rf /tmp/x/*",
    "rm -f build/*.xcresult",
    "cat .git/parentodo-replay-cache/replay-FormalAnchorGraphReplayRest.0abc",
    "grep -c SUCCEEDED .git/parentodo-replay-cache/replay-A.0abc.log",
    "cp scripts/build/replay-suites.txt /tmp/replay-suites.txt",
    "sed -n 1,40p scripts/build/replay-suites.txt",
    "tar -xf /tmp/a.tar -C /tmp/out",
    "cd scripts/build && ls",
    "cd /Volumes/Build/Worktrees/gate-cache-key",
    "GIT_DIR=.git git log -1",
    "GIT_COMMON_DIR=/tmp/x git rev-parse --git-common-dir",
    "cp .git/config /tmp/config",
    "tee /tmp/local-build-replay-lane-1.log < x",
    "export PATH=/usr/bin:$PATH",
    "cp '/Volumes/Build/DerivedData/wt-sync-replay-slot1/logs'/*.log /tmp/out/",
    "mv /tmp/run/*.log /tmp/run/try1/",
    "python3 -I -c \"import json; print([x for x in [1]][-1])\"",
    "cat /Volumes/Build/Work/lanes/nightly-replays/last-verdict.txt",
    "tail -3 /Volumes/Build/Work/lanes/nightly-replays/history.txt",
    "bash scripts/verify/nightly-status.sh",
    "grep -n last-verdict.txt scripts/verify/nightly-status.sh",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("a node -e without a store name still reaches the redirect scan: a store write by redirect is refused, a plain require stays allowed", () => {
  assert.equal(idOf("node -e 'x' > .git/parentodo-gate-rows"), "CHECK-PASS-FORGED");
  assert.equal(idOf("node -e 1 >> .git/parentodo-checked-trees"), "CHECK-PASS-FORGED");
  assert.equal(idOf("node -e 'require(\"./x\")'"), "allowed");
});

test("refuses a pass-store write by the >| and <> redirects, with and without an fd digit and a space", () => {
  for (const command of [
    "echo x >| .git/parentodo-gate-rows",
    "echo x >|.git/parentodo-gate-rows",
    "echo x 1>|.git/parentodo-gate-rows",
    "echo x 1>| .git/parentodo-gate-rows",
    "echo x <> .git/parentodo-gate-rows",
  ]) assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
});

for (const command of [
  "echo x <>.git/parentodo-gate-rows",
  "echo x 1<>.git/parentodo-gate-rows",
  "echo x 1<> .git/parentodo-checked-trees",
  "printf x 1<>.git/parentodo-replay-cache/replay-A.0abc",
]) {
  test("refuses the <> pass-store write " + JSON.stringify(command), () => assert.equal(idOf(command), "CHECK-PASS-FORGED"));
}

test("a <> redirect to an ordinary file stays allowed", () => {
  assert.equal(idOf("exec 3<> /tmp/fifo"), "allowed");
  assert.equal(idOf("cat 0<>/tmp/x"), "allowed");
});

for (const command of [
  "echo x &> .git/parentodo-gate-rows",
  "printf x &>> .git/parentodo-gate-rows",
  "node -p 1 >| .git/parentodo-gate-rows",
  "node -e x &>.git/parentodo-gate-rows",
  "echo x 2>&1 >|.git/parentodo-checked-trees",
]) {
  test("refuses the clobber or both-stream pass-store write " + JSON.stringify(command), () => assert.equal(idOf(command), "CHECK-PASS-FORGED"));
}

test("a clobber or both-stream redirect to an ordinary file stays allowed", () => {
  assert.equal(idOf("echo ok &> /tmp/out.log"), "allowed");
  assert.equal(idOf("git status >| /tmp/s.txt"), "allowed");
});
