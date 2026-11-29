// The check slots (scripts/build/lib/hook-slots.sh): two classes, long and short, each with its own slots.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const LIB = path.join(__dirname, "hook-slots.sh");
// Takes a slot of class $1 as "who" ($2), says so, then holds it until the file $RELEASE exists.
const HOLDER = 'set -euo pipefail; source "$LIB"; hook_slot_take "$1" "$2"; echo "took after $HOOK_SLOT_WAITED seconds"; until [ -e "$RELEASE" ]; do sleep 0.1; done';

function pool(t, long, short = 1) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-slots-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const env = { ...process.env, LIB, PARENTODO_HOOK_SLOTS_LONG: String(long), PARENTODO_HOOK_SLOTS_SHORT: String(short), PARENTODO_HOOK_SLOT_DIR: path.join(dir, "slots") };
  // A shell that takes a slot as who. took: resolves once it holds one; waiting: resolves with its first "waiting" line.
  const holder = (who, kind = "long") => {
    const release = path.join(dir, "release-" + who.replace(/\W/g, "-"));
    const child = spawn("bash", ["-c", HOLDER, "holder", kind, who], { env: { ...env, RELEASE: release }, stdio: ["ignore", "pipe", "pipe"] });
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
    const waiting = until(child.stderr, "err", /^pre-push: waiting for a (long|short) check slot/);
    const ended = new Promise((resolve) => child.on("close", (code) => resolve(code)));
    return { child, took, waiting, ended, seen, release: () => fs.writeFileSync(release, "") };
  };
  return { dir, env, holder };
}

test("long slots are PARENTODO_HOOK_SLOTS_LONG or an eighth of the logical cpus, short ones PARENTODO_HOOK_SLOTS_SHORT or a quarter, each at least one", () => {
  const count = (kind, value) => spawnSync("bash", ["-c", 'source "$LIB"; hook_slot_count "$1"', "count", kind], { encoding: "utf8", env: { ...process.env, LIB, PARENTODO_HOOK_SLOTS_LONG: value, PARENTODO_HOOK_SLOTS_SHORT: value } });
  for (const [kind, share] of [["long", 8], ["short", 4]]) {
    assert.equal(count(kind, "3").stdout.trim(), "3");
    const byCpus = String(Math.max(1, Math.floor(os.cpus().length / share)));
    for (const value of ["", "0", "many"]) assert.equal(count(kind, value).stdout.trim(), byCpus, kind + " " + JSON.stringify(value));
  }
  const other = count("medium", "3");
  assert.equal(other.status, 2);
  assert.match(other.stderr, /HOOK-SLOT: 'medium' is not a slot class.* Fix: /);
});

test("a busy long slot does not block a short run, and a second long run waits and names the holder", async (t) => {
  const { holder } = pool(t, 1, 1);
  const long = holder("/wt/one refs/heads/dev/build", "long");
  assert.equal(await long.took, "took after 0 seconds");
  const short = holder("/wt/two refs/heads/a", "short");
  assert.equal(await short.took, "took after 0 seconds");
  assert.equal(short.seen.err, "");
  const second = holder("/wt/three refs/heads/main", "long");
  assert.match(await second.waiting, new RegExp("^pre-push: waiting for a long check slot \\(1 of 1 busy\\): slot 0 held by " + long.child.pid + " /wt/one refs/heads/dev/build since "));
  const third = holder("/wt/four refs/heads/b", "short");
  assert.match(await third.waiting, new RegExp("^pre-push: waiting for a short check slot \\(1 of 1 busy\\): slot 0 held by " + short.child.pid + " /wt/two refs/heads/a since "));
  for (const one of [long, short]) one.release();
  await second.took;
  await third.took;
  for (const one of [second, third]) one.release();
  assert.deepEqual([await long.ended, await short.ended, await second.ended, await third.ended], [0, 0, 0, 0]);
});

test("a shell gives its slot back with hook_slot_release and can take one of the other class", (t) => {
  const { env } = pool(t, 1, 1);
  const script = 'set -euo pipefail; source "$LIB"; hook_slot_take long "/wt/one a"; hook_slot_release; hook_slot_take short "/wt/one b"; hook_slot_release; hook_slot_take long "/wt/one c"; echo "done $HOOK_SLOT_WAITED"';
  const result = spawnSync("bash", ["-c", script], { encoding: "utf8", env });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout + result.stderr, "done 0\n");
});

// hook-slot.sh run holds a slot for its command, and a push inside that command must not wait for a second one.
test("a shell whose parent holds a slot (PARENTODO_HOOK_SLOT_HELD) takes none and does not wait", async (t) => {
  const { env, holder } = pool(t, 1, 1);
  const long = holder("/wt/one refs/heads/dev/build", "long");
  await long.took;
  const inside = spawnSync("bash", ["-c", 'source "$LIB"; hook_slot_take long "/wt/one inner"; echo "waited $HOOK_SLOT_WAITED"'], { encoding: "utf8", env: { ...env, PARENTODO_HOOK_SLOT_HELD: "long" } });
  assert.equal(inside.stdout + inside.stderr, "waited 0\n");
  long.release();
  assert.equal(await long.ended, 0);
});

test("with one slot a second shell waits, names the holder once, and takes the slot when the first ends", async (t) => {
  const { holder } = pool(t, 1);
  const first = holder("/wt/one refs/heads/a");
  assert.equal(await first.took, "took after 0 seconds");
  const second = holder("/wt/two refs/heads/b");
  const line = await second.waiting;
  assert.match(line, new RegExp("^pre-push: waiting for a long check slot \\(1 of 1 busy\\): slot 0 held by " + first.child.pid + " /wt/one refs/heads/a since \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d$"));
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
  const result = spawnSync("/bin/bash", ["-c", 'source "$LIB"; hook_slot_take long "/wt/one refs/heads/a"; echo "waited $HOOK_SLOT_WAITED"'], { encoding: "utf8", env: { ...env, PATH: path.join(dir, "no-tools") } });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "waited 0\n");
  assert.equal(result.stderr, "pre-push: neither lockf nor flock is installed, so this run takes no check slot.\n");
});
