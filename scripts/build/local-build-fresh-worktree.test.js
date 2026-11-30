const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { execFileSync } = require("node:child_process");
const { makeFixture, runLocalBuild, stubReplaySlot, slotCalls } = require("./local-build.fixture");

// A caller inside a git hook exports GIT_DIR, GIT_INDEX_FILE and the like; the scratch repo's git calls and the
// local-build.sh child must not inherit them.
for (const key of Object.keys(process.env)) if (key.startsWith("GIT_")) delete process.env[key];
process.env.GIT_CONFIG_GLOBAL = "/dev/null";
process.env.GIT_CONFIG_NOSYSTEM = "1";
// Git reads the default ignore and attributes files under XDG_CONFIG_HOME or ~/.config/git, and $(prefix)/etc/gitattributes,
// with no config line naming them, so GIT_CONFIG_GLOBAL and GIT_CONFIG_NOSYSTEM do not reach them.
process.env.GIT_ATTR_NOSYSTEM = "1";
Object.assign(process.env, {
  GIT_CONFIG_COUNT: "2",
  GIT_CONFIG_KEY_0: "core.excludesFile", GIT_CONFIG_VALUE_0: "/dev/null",
  GIT_CONFIG_KEY_1: "core.attributesFile", GIT_CONFIG_VALUE_1: "/dev/null",
});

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
  const gate = (root = worktree) => runLocalBuild({ ...fixture, root, localBuild: path.join(root, "scripts", "build", "local-build.sh") }, {
    args: ["--gate", "--skip-preflight", "--phase", "app"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  return { worktree, parent, gate, slots: () => slotCalls(argvLog), git: (...args) => git(worktree, ...args) };
}

async function assertRefused(lane, message) {
  const result = await lane.gate();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.ok(result.stderr.includes(message), result.stderr);
  assert.deepEqual(lane.slots(), [], "local-build asked build-slot.sh for a slot first");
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

test("local-build.sh --gate provisions the plist when the worktree is reached through a symlinked path", async (t) => {
  const lane = freshWorktree(t);
  const via = path.join(lane.parent, "via");
  fs.symlinkSync(lane.worktree, via);
  const result = await lane.gate(via);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.ok((result.stdout + result.stderr).includes(`Provisioned ${path.join(via, PLIST)}`), "local-build.sh did not run with the symlinked repo path");
  assert.equal(fs.readFileSync(path.join(lane.worktree, PLIST), "utf8"), "tracked dev plist\n");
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

test("local-build.sh --gate keeps a plist that is already in the worktree, even when it differs from the source", async (t) => {
  const lane = freshWorktree(t);
  const plist = path.join(lane.worktree, PLIST);
  fs.writeFileSync(plist, "the lane's own plist\n");
  const result = await lane.gate();
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.readFileSync(plist, "utf8"), "the lane's own plist\n", "provisioning overwrote an existing plist");
});

test("local-build.sh --gate refuses a symlink at the plist path and writes nothing through it", async (t) => {
  const lane = freshWorktree(t);
  const outside = path.join(lane.parent, "outside.plist");
  fs.symlinkSync(outside, path.join(lane.worktree, PLIST));
  await assertRefused(lane, `${path.join(lane.worktree, PLIST)} is a symlink or not a regular file`);
  assert.equal(fs.existsSync(outside), false, "the copy went through the symlink");
});

test("local-build.sh --gate refuses a symlink at the plist path even when it points to a regular file", async (t) => {
  const lane = freshWorktree(t);
  const outside = path.join(lane.parent, "outside.plist");
  fs.writeFileSync(outside, "outside plist\n");
  fs.symlinkSync(outside, path.join(lane.worktree, PLIST));
  await assertRefused(lane, `${path.join(lane.worktree, PLIST)} is a symlink or not a regular file`);
  assert.equal(fs.readFileSync(outside, "utf8"), "outside plist\n", "the link target changed");
});

test("local-build.sh --gate refuses a directory at the plist path", async (t) => {
  const lane = freshWorktree(t);
  fs.mkdirSync(path.join(lane.worktree, PLIST));
  await assertRefused(lane, `${path.join(lane.worktree, PLIST)} is a symlink or not a regular file`);
  assert.deepEqual(fs.readdirSync(path.join(lane.worktree, PLIST)), [], "the copy went into the directory");
});

test("local-build.sh --gate refuses a symlinked source and copies nothing from its target", async (t) => {
  const lane = freshWorktree(t);
  const source = path.join(lane.worktree, SOURCE);
  const outside = path.join(lane.parent, "outside.plist");
  fs.writeFileSync(outside, "outside plist\n");
  fs.rmSync(source);
  fs.symlinkSync(outside, source);
  await assertRefused(lane, `the source ${source} is a symlink`);
  assert.equal(fs.existsSync(path.join(lane.worktree, PLIST)), false);
});

test("the fixture's git calls read no git config, ignore or attributes file from HOME or XDG_CONFIG_HOME", async (t) => {
  const saved = { HOME: process.env.HOME, XDG_CONFIG_HOME: process.env.XDG_CONFIG_HOME };
  t.after(() => {
    for (const [key, value] of Object.entries(saved)) if (value === undefined) delete process.env[key]; else process.env[key] = value;
  });
  const home = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hostile-home-")));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const marker = path.join(home, "hooks-ran");
  fs.mkdirSync(path.join(home, "hooks"));
  for (const hook of ["pre-commit", "post-checkout"]) {
    fs.writeFileSync(path.join(home, "hooks", hook), `#!/bin/sh\necho "$0" >> '${marker}'\n`, { mode: 0o755 });
  }
  fs.writeFileSync(path.join(home, ".gitconfig"), `[core]\n\thooksPath = ${path.join(home, "hooks")}\n`);
  for (const config of [path.join(home, ".config"), path.join(home, "xdg")]) {
    fs.mkdirSync(path.join(config, "git"), { recursive: true });
    fs.writeFileSync(path.join(config, "git", "ignore"), "build/\n*.plist\n");
    fs.writeFileSync(path.join(config, "git", "attributes"), "* text eol=crlf\n");
  }
  process.env.HOME = home;
  process.env.XDG_CONFIG_HOME = path.join(home, "xdg");
  const lane = freshWorktree(t);
  const result = await lane.gate();
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const ran = fs.existsSync(marker) ? fs.readFileSync(marker, "utf8") : "";
  assert.equal(ran, "", "a hook from the global git config ran");
});

for (const linked of ["parentodo-ios/Parentodo/Resources", "parentodo-ios/Parentodo"]) {
  test(`local-build.sh --gate refuses ${linked} as a symlink out of the checkout and writes nothing outside`, async (t) => {
    const lane = freshWorktree(t);
    const outside = path.join(lane.parent, "outside");
    fs.renameSync(path.join(lane.worktree, linked), outside);
    fs.symlinkSync(outside, path.join(lane.worktree, linked));
    const before = fs.readdirSync(outside, { recursive: true }).sort();
    await assertRefused(lane, `${path.join(lane.worktree, "parentodo-ios/Parentodo/Resources")} is missing or resolves outside`);
    assert.deepEqual(fs.readdirSync(outside, { recursive: true }).sort(), before, "the copy went through the symlink");
  });
}

const RESOURCES = "parentodo-ios/Parentodo/Resources";
const SHARED = "parentodo-ios/Shared";
const insideLinks = {
  "a relative link": () => "../Shared",
  "an absolute link written in another letter case": (lane) => path.join(lane.worktree, SHARED).toUpperCase(),
};
for (const [kind, target] of Object.entries(insideLinks)) {
  test(`local-build.sh --gate provisions the plist through ${kind} from Resources to a folder inside the checkout`, async (t) => {
    const lane = freshWorktree(t);
    fs.renameSync(path.join(lane.worktree, RESOURCES), path.join(lane.worktree, SHARED));
    fs.symlinkSync(target(lane), path.join(lane.worktree, RESOURCES));
    if (!fs.existsSync(path.join(lane.worktree, RESOURCES, "Info.plist"))) return t.skip("this disk tells letter case apart");
    const result = await lane.gate();
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.equal(fs.readFileSync(path.join(lane.worktree, SHARED, "GoogleService-Info.plist"), "utf8"), "tracked dev plist\n");
  });
}

test("local-build.sh --gate refuses a missing Resources folder and names it", async (t) => {
  const lane = freshWorktree(t);
  fs.rmSync(path.join(lane.worktree, RESOURCES), { recursive: true });
  await assertRefused(lane, `${path.join(lane.worktree, RESOURCES)} is missing or resolves outside`);
});

test("local-build.sh --gate refuses a Resources link to parentodo-ios itself and writes nothing there", async (t) => {
  const lane = freshWorktree(t);
  fs.rmSync(path.join(lane.worktree, RESOURCES), { recursive: true });
  fs.symlinkSync("..", path.join(lane.worktree, RESOURCES));
  await assertRefused(lane, `${path.join(lane.worktree, RESOURCES)} is missing or resolves outside`);
  assert.equal(fs.existsSync(path.join(lane.worktree, "parentodo-ios", "GoogleService-Info.plist")), false, "the copy landed in parentodo-ios");
});

for (const kind of ["missing", "a symlink out of the checkout"]) {
  test(`local-build.sh --gate refuses a parentodo-ios folder that is ${kind} and writes nothing outside`, async (t) => {
    const lane = freshWorktree(t);
    const ios = path.join(lane.worktree, "parentodo-ios");
    const outside = path.join(lane.parent, "outside");
    if (kind === "missing") fs.rmSync(ios, { recursive: true });
    else {
      fs.renameSync(ios, outside);
      fs.symlinkSync(outside, ios);
    }
    await assertRefused(lane, `ERROR: ${ios} is missing or resolves outside ${lane.worktree}`);
    assert.equal(fs.existsSync(path.join(outside, "Parentodo", "Resources", "GoogleService-Info.plist")), false, "the copy went outside the repo");
  });
}
