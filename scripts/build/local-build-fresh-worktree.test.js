// local-build.sh --gate in a fresh git worktree, where the gitignored Firebase plist does not exist yet. Train F r1
// failed in 4 s on it (2026-11-27): the check that runs before the slot wait refused the plist, and nothing in the
// gate put it there.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { execFileSync } = require("node:child_process");
const { makeFixture, runLocalBuild, stubReplaySlot, slotCalls } = require("./local-build.fixture");

const PLIST = "parentodo-ios/Parentodo/Resources/GoogleService-Info.plist";
const SOURCE = "parentodo-ios/GoogleService-Info-dev.plist";

function freshWorktree(t) {
  const fixture = makeFixture(t, { withPlist: false });
  const argvLog = stubReplaySlot(fixture);
  fs.writeFileSync(path.join(fixture.root, SOURCE), "tracked dev plist\n");
  fs.writeFileSync(path.join(fixture.iosDir, "Parentodo", "Resources", "Info.plist"), "tracked Info.plist\n");
  fs.writeFileSync(path.join(fixture.root, ".gitignore"), PLIST + "\n");
  const git = (cwd, ...args) => execFileSync("git", ["-C", cwd, ...args], { encoding: "utf8" });
  git(fixture.root, "init", "-q", "-b", "dev/build");
  git(fixture.root, "add", "-A");
  git(fixture.root, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "--no-gpg-sign", "-m", "first");
  const parent = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fresh-worktree-")));
  t.after(() => fs.rmSync(parent, { recursive: true, force: true }));
  const worktree = path.join(parent, "lane");
  git(fixture.root, "worktree", "add", "-q", worktree);
  assert.equal(fs.existsSync(path.join(worktree, PLIST)), false, "a fresh worktree already has the plist");
  const gate = () => runLocalBuild({ ...fixture, root: worktree, localBuild: path.join(worktree, "scripts", "build", "local-build.sh") }, {
    args: ["--gate", "--skip-preflight", "--phase", "app"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  return { worktree, gate, slots: () => slotCalls(argvLog), git: (...args) => git(worktree, ...args) };
}

test("local-build.sh --gate provisions the Firebase plist in a fresh worktree from the tracked dev plist", async (t) => {
  const lane = freshWorktree(t);
  const result = await lane.gate();
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.readFileSync(path.join(lane.worktree, PLIST), "utf8"), "tracked dev plist\n");
  assert.equal(lane.slots().length, 1, "the gate did not go on to the build slot");
  assert.equal(lane.git("status", "--porcelain", "--ignored", "--", PLIST).trim(), "!! " + PLIST, "the provisioned plist is not gitignored");
  assert.equal(lane.git("status", "--porcelain").trim(), "", "provisioning left the worktree dirty");
});

test("local-build.sh --gate names the source path and waits for no slot when the tracked dev plist is missing", async (t) => {
  const lane = freshWorktree(t);
  const source = path.join(lane.worktree, SOURCE);
  fs.rmSync(source);
  const result = await lane.gate();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.ok(result.stderr.includes(`its source ${source} is missing`), result.stderr);
  assert.equal(fs.existsSync(path.join(lane.worktree, PLIST)), false);
  assert.deepEqual(lane.slots(), [], "local-build asked build-slot.sh for a slot first");
});
