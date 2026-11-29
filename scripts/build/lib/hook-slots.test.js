// The check slots of pre-push (scripts/build/lib/hook-slots.sh): at most PARENTODO_HOOK_SLOTS shells hold one at a time.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const LIB = path.join(__dirname, "hook-slots.sh");
// Takes a slot as "who", says so, then holds it until the file $RELEASE exists.
const HOLDER = 'set -euo pipefail; source "$LIB"; hook_slot_take "$1"; echo "took after $HOOK_SLOT_WAITED seconds"; until [ -e "$RELEASE" ]; do sleep 0.1; done';

function pool(t, slots) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-slots-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, LIB, PARENTODO_HOOK_SLOTS: String(slots), PARENTODO_HOOK_SLOT_DIR: path.join(dir, "slots") };
  // A shell that takes a slot as who. took: resolves once it holds one; waiting: resolves with its first "waiting" line.
  const holder = (who) => {
    const release = path.join(dir, "release-" + who.replace(/\W/g, "-"));
    const child = spawn("bash", ["-c", HOLDER, "holder", who], { env: { ...env, RELEASE: release }, stdio: ["ignore", "pipe", "pipe"] });
    t.after(() => child.kill("SIGKILL"));
    const seen = { out: "", err: "" };
    const until = (stream, key, pattern) => new Promise((resolve) => {
      stream.on("data", (chunk) => {
        seen[key] += chunk;
        const line = seen[key].split("\n").find((one) => pattern.test(one));
        if (line) resolve(line);
      });
      child.on("close", () => resolve(null));
    });
    const took = until(child.stdout, "out", /^took after \d+ seconds$/);
    const waiting = until(child.stderr, "err", /^pre-push: waiting for a check slot/);
    const ended = new Promise((resolve) => child.on("close", (code) => resolve(code)));
    return { child, took, waiting, ended, seen, release: () => fs.writeFileSync(release, "") };
  };
  return { dir, env, holder };
}

test("the number of slots is PARENTODO_HOOK_SLOTS, or a quarter of the logical cpus and at least one", () => {
  const count = (value) => spawnSync("bash", ["-c", 'source "$LIB"; hook_slot_count'], { encoding: "utf8", env: { ...process.env, LIB, PARENTODO_HOOK_SLOTS: value } }).stdout.trim();
  assert.equal(count("3"), "3");
  const byCpus = String(Math.max(1, Math.floor(os.cpus().length / 4)));
  for (const value of ["", "0", "many"]) assert.equal(count(value), byCpus, JSON.stringify(value));
});

test("with one slot a second shell waits, names the holder once, and takes the slot when the first ends", async (t) => {
  const { holder } = pool(t, 1);
  const first = holder("/wt/one refs/heads/a");
  assert.equal(await first.took, "took after 0 seconds");
  const second = holder("/wt/two refs/heads/b");
  const line = await second.waiting;
  assert.match(line, new RegExp("^pre-push: waiting for a check slot \\(1 of 1 busy\\): slot 0 held by " + first.child.pid + " /wt/one refs/heads/a since \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d$"));
  assert.equal(second.seen.out, "", "the second shell took a slot while the first held the only one");
  first.release();
  assert.equal(await first.ended, 0);
  assert.match(await second.took, /^took after \d+ seconds$/);
  second.release();
  assert.equal(await second.ended, 0);
  assert.equal(second.seen.err.split("\n").filter((one) => one.startsWith("pre-push: waiting")).length, 1);
});

test("with two slots two shells hold one each, and a third names both holders", async (t) => {
  const { holder } = pool(t, 2);
  const first = holder("/wt/one refs/heads/a");
  await first.took;
  const second = holder("/wt/two refs/heads/b");
  assert.equal(await second.took, "took after 0 seconds");
  assert.equal(second.seen.err, "");
  const third = holder("/wt/three refs/heads/c");
  const line = await third.waiting;
  assert.match(line, /\(2 of 2 busy\): slot 0 held by \d+ \/wt\/one refs\/heads\/a since [^;]+; slot 1 held by \d+ \/wt\/two refs\/heads\/b since /);
  for (const one of [first, second]) one.release();
  assert.match(await third.took, /^took after \d+ seconds$/);
  third.release();
  assert.deepEqual([await first.ended, await second.ended, await third.ended], [0, 0, 0]);
});

// The slot is a kernel lock on an open file, so no cleanup has to run for it to come free.
test("a holder that is killed frees its slot", async (t) => {
  const { holder } = pool(t, 1);
  const first = holder("/wt/one refs/heads/a");
  await first.took;
  first.child.kill("SIGKILL");
  await first.ended;
  const second = holder("/wt/two refs/heads/b");
  assert.equal(await second.took, "took after 0 seconds");
  assert.equal(second.seen.err, "");
  second.release();
  assert.equal(await second.ended, 0);
});

test("a machine with neither lockf nor flock takes no slot and says so in one line", (t) => {
  const { dir, env } = pool(t, 1);
  const result = spawnSync("/bin/bash", ["-c", 'source "$LIB"; hook_slot_take "/wt/one refs/heads/a"; echo "waited $HOOK_SLOT_WAITED"'], { encoding: "utf8", env: { ...env, PATH: path.join(dir, "no-tools") } });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "waited 0\n");
  assert.equal(result.stderr, "pre-push: neither lockf nor flock is installed, so this push runs its checks without a check slot.\n");
});
