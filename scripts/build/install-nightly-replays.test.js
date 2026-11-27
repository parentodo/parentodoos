// install-nightly-replays.sh: --dry-run renders the plist and changes nothing; a real install (temp HOME, fake launchctl)
// writes the plist and bootstraps it; --uninstall boots it out and removes it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const INSTALL = path.join(__dirname, "install-nightly-replays.sh");
const REPO = fs.realpathSync(path.join(__dirname, "..", ".."));
const LABEL = "local.parentodo.nightly-replays";

function setup(t) {
  const home = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-install-")));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const calls = path.join(home, "launchctl.calls");
  const fake = path.join(home, "fake-launchctl");
  fs.writeFileSync(fake, '#!/bin/bash\necho "$*" >> "' + calls + '"\n', { mode: 0o755 });
  const volume = path.join(home, "vol");
  fs.mkdirSync(volume);
  const run = (...args) => spawnSync("bash", [INSTALL, ...args], {
    encoding: "utf8",
    env: { PATH: process.env.PATH, HOME: home, PARENTODO_LAUNCHCTL: fake, PARENTODO_BUILD_VOLUME_ROOT: volume },
  });
  const called = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n") : []);
  return { home, volume, run, called, agent: path.join(home, "Library", "LaunchAgents", LABEL + ".plist") };
}

test("--dry-run prints the rendered plist and the commands and changes nothing", (t) => {
  const s = setup(t);
  const before = fs.readdirSync(s.home).sort();
  const r = s.run("--dry-run");
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, new RegExp("<string>" + LABEL + "</string>"));
  assert.match(r.stdout, /<key>Hour<\/key>\s*<integer>3<\/integer>\s*<key>Minute<\/key>\s*<integer>30<\/integer>/);
  assert.ok(r.stdout.includes("<string>" + path.join(REPO, "scripts", "build", "nightly-replays-job.sh") + "</string>"));
  assert.ok(r.stdout.includes("<string>" + s.home + "</string>"));
  assert.ok(r.stdout.includes(path.join(s.volume, "Work", "nightly-replays", "launchd.log")));
  assert.ok(!/@[A-Z_]+@/.test(r.stdout), "no placeholder is left");
  assert.match(r.stdout, /launchctl bootstrap gui\/\d+ /);
  assert.deepEqual(fs.readdirSync(s.home).sort(), before, "nothing was created");
  assert.deepEqual(s.called(), []);
});

test("--dry-run --uninstall prints the commands and changes nothing", (t) => {
  const s = setup(t);
  const r = s.run("--dry-run", "--uninstall");
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /launchctl bootout gui\/\d+\/local\.parentodo\.nightly-replays/);
  assert.deepEqual(s.called(), []);
});

test("install writes the plist into the temp HOME and loads it; uninstall undoes both", (t) => {
  const s = setup(t);
  const r = s.run();
  assert.equal(r.status, 0, r.stderr);
  const plist = fs.readFileSync(s.agent, "utf8");
  assert.ok(plist.includes(s.home));
  const calls = s.called();
  assert.equal(calls.length, 2);
  assert.match(calls[0], /^bootout gui\/\d+\/local\.parentodo\.nightly-replays$/);
  assert.ok(calls[1].startsWith("bootstrap gui/") && calls[1].endsWith(s.agent));
  const u = s.run("--uninstall");
  assert.equal(u.status, 0, u.stderr);
  assert.ok(!fs.existsSync(s.agent));
  assert.match(s.called()[2], /^bootout /);
});

test("an unknown option is refused", (t) => {
  const r = setup(t).run("--bogus");
  assert.equal(r.status, 2);
  assert.match(r.stderr, /usage:/);
});
