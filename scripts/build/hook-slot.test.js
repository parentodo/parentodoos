// scripts/build/hook-slot.sh run --class long|short -- <command...>: a lane's heavy job in a check slot of the machine.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");

const TOOL = path.join(__dirname, "hook-slot.sh");

function pool(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-slot-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const log = path.join(dir, "timing.log");
  const env = { ...process.env, PARENTODO_HOOK_SLOTS_LONG: "1", PARENTODO_HOOK_SLOTS_SHORT: "1", PARENTODO_HOOK_SLOT_DIR: path.join(dir, "slots"), PARENTODO_HOOK_TIMING_LOG: log };
  delete env.PARENTODO_HOOK_SLOT_HELD;
  const rows = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8").trimEnd().split("\n").map((line) => line.split("\t")) : []);
  return { dir, env, rows };
}

test("run passes stdin, the output and the exit code of the command through, and logs a slot:<class> timing line", (t) => {
  const { env, rows } = pool(t);
  const ok = spawnSync("bash", [TOOL, "run", "--class", "short", "--", "bash", "-c", 'read -r line; echo "got $line held=$PARENTODO_HOOK_SLOT_HELD"; exit 7'], { encoding: "utf8", env, input: "from stdin\n" });
  assert.equal(ok.status, 7, ok.stderr);
  assert.equal(ok.stdout, "got from stdin held=short\n");
  assert.equal(ok.stderr, "");
  assert.equal(spawnSync("bash", [TOOL, "run", "--class", "long", "--", "true"], { encoding: "utf8", env }).status, 0);
  assert.deepEqual(rows().map((row) => [row[1], row[2], row[3], row[4], row[6], row[7]]), [["slot:short", "-", "bash", "0", "0", "7"], ["slot:long", "-", "true", "0", "0", "0"]]);
  for (const row of rows()) {
    assert.match(row[0], /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
    assert.match(row[5], /^\d+\.\d\d$/);
  }
});

test("run waits while the slots of its class are busy, names the holder, and a run of the other class does not wait", async (t) => {
  const { dir, env, rows } = pool(t);
  const release = path.join(dir, "release");
  const started = path.join(dir, "started");
  const first = spawn("bash", [TOOL, "run", "--class", "long", "--", "bash", "-c", 'touch "$1"; until [ -e "$2" ]; do sleep 0.1; done', "hold", started, release], { env, cwd: dir, stdio: "ignore", detached: true });
  t.after(() => { try { process.kill(-first.pid, "SIGKILL"); } catch {} });
  const firstEnded = new Promise((resolve) => first.on("close", resolve));
  const began = await new Promise((resolve) => {
    const watcher = fs.watch(dir, () => fs.existsSync(started) && resolve(true));
    t.after(() => watcher.close());
    first.on("close", () => resolve(fs.existsSync(started)));
    if (fs.existsSync(started)) resolve(true);
  });
  assert.equal(began, true, "the first run ended before its command started");
  const short = spawnSync("bash", [TOOL, "run", "--class", "short", "--", "echo", "short ran"], { encoding: "utf8", env });
  assert.equal(short.stdout + short.stderr, "short ran\n");

  const second = spawn("bash", [TOOL, "run", "--class", "long", "--", "echo", "second ran"], { env, cwd: dir, stdio: ["ignore", "pipe", "pipe"] });
  t.after(() => second.kill("SIGKILL"));
  const seen = { out: "", err: "" };
  second.stdout.on("data", (chunk) => { seen.out += chunk; });
  const line = await new Promise((resolve) => {
    second.stderr.on("data", (chunk) => { seen.err += chunk; if (seen.err.includes("\n")) resolve(seen.err.split("\n")[0]); });
    second.on("close", () => resolve(null));
  });
  assert.match(line, new RegExp("^hook-slot: waiting for a long check slot \\(1 of 1 busy\\): slot 0 held by \\d+ " + dir + " bash since \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d$"));
  assert.equal(seen.out, "", "the second long run started while the first held the only long slot");
  fs.writeFileSync(release, "");
  assert.equal(await firstEnded, 0);
  assert.equal(await new Promise((resolve) => second.on("close", resolve)), 0);
  assert.equal(seen.out, "second ran\n");
  assert.deepEqual(rows().map((row) => row[1]), ["slot:short", "slot:long", "slot:long"]);
  assert.equal(rows()[1][6], "0");
});

test("run refuses another class, a missing command and another form with the usage", (t) => {
  const { env, rows } = pool(t);
  for (const args of [["run", "--class", "medium", "--", "true"], ["run", "--class", "long", "--"], ["run", "--class", "long", "true"], ["hold", "--class", "long", "--", "true"], []]) {
    const result = spawnSync("bash", [TOOL, ...args], { encoding: "utf8", env });
    assert.equal(result.status, 2, args.join(" "));
    assert.match(result.stderr, /usage: scripts\/build\/hook-slot\.sh run --class long\|short -- <command\.\.\.>/);
  }
  assert.deepEqual(rows(), []);
});
