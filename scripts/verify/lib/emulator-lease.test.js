// The emulator lease is a flock on fd 196, but firebase-tools starts its emulators from node, and node children do not
// inherit that fd. An emulator that outlives its killed firebase keeps the ports with no flock held, so a lease is
// granted only when the flock is free and none of the ports the caller names is listening.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync, execFileSync } = require("node:child_process");
const net = require("node:net");
const { sealedEnv } = require("../../build/lib/test-env");

const LIB = path.join(__dirname, "emulator-lease.sh");
const ALARM = ["-e", "alarm 600; exec @ARGV"];

// Spawns a detached listener the way firebase-tools spawns a Java emulator, prints "listener <pid> <port>" and exits.
const SPAWNER = `const { spawn } = require("node:child_process");
const code = 'const fs = require("fs"); const s = require("net").createServer().listen(0, "127.0.0.1", () => process.stdout.write(String(s.address().port))); setInterval(() => { if (!fs.existsSync(process.argv[1])) process.exit(0); }, 1000);';
const child = spawn(process.execPath, ["-e", code, process.argv[2]], { detached: true, stdio: ["ignore", "pipe", "ignore"] });
child.stdout.once("data", (d) => { process.stdout.write("listener " + child.pid + " " + String(d).trim() + "\\n"); process.exit(0); });
`;

function sandbox(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "emulator-lease-lib-"));
  fs.writeFileSync(path.join(root, "spawner.js"), SPAWNER);
  const env = sealedEnv({ LEASE_LIB: LIB, LEASE_ROOT: root, PARENTODO_EMULATOR_LEASE_DIR: root, PARENTODO_EMULATOR_LEASE_POLL_SECONDS: "1" });
  const pids = [];
  const groups = [];
  t.after(() => {
    for (const pid of groups) try { process.kill(-pid, "SIGKILL"); } catch {}
    for (const pid of pids) try { process.kill(pid, "SIGKILL"); } catch {}
    fs.rmSync(root, { recursive: true, force: true });
  });
  const lease = (script, extra = {}) =>
    spawnSync("perl", [...ALARM, "bash", "-c", '. "$LEASE_LIB"; ' + script], { env: { ...env, ...extra }, encoding: "utf8" });
  // A shell that takes the lease on offset 7, runs script, prints "held" and keeps fd 196 open until it is killed.
  function holder(script) {
    const child = spawn("perl", [...ALARM, "bash", "-c", '. "$LEASE_LIB"; emulator_lease_try 7 holder || exit 9; ' + script + "; echo held; exec sleep 600"], { env, detached: true, stdio: ["ignore", "pipe", "pipe"] });
    groups.push(child.pid);
    let out = "";
    child.stderr.resume();
    const exited = new Promise((resolve) => child.on("exit", resolve));
    const held = new Promise((resolve, reject) => {
      child.stdout.on("data", (chunk) => {
        out += chunk;
        if (/^held$/m.test(out)) resolve(out);
      });
      child.on("exit", (code) => reject(new Error("the holder exited " + code + " before it held the lease: " + out)));
    });
    return { held, kill: async () => { process.kill(-child.pid, "SIGKILL"); await exited; } };
  }
  return { root, lease, holder, pids };
}

test("a free lease whose port an emulator of a killed run still listens on is refused, and granted once it exits", { timeout: 600000 }, async (t) => {
  const s = sandbox(t);
  const h = s.holder('node "$LEASE_ROOT/spawner.js" "$LEASE_ROOT"');
  const [, pid, port] = (await h.held).match(/^listener (\d+) (\d+)$/m).map(Number);
  s.pids.push(pid);
  await h.kill();

  const free = s.lease("emulator_lease_try 7 probe");
  assert.equal(free.status, 0, "with no ports the lease is the flock alone, which the killed shell gave back: " + free.stderr);

  const tried = s.lease("emulator_lease_try 7 probe " + port);
  assert.equal(tried.status, 1, "emulator_lease_try granted offset 7 while pid " + pid + " listened on its port " + port);

  const taken = s.lease("emulator_lease_take 7 probe " + port, { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" });
  assert.equal(taken.status, 2, "emulator_lease_take granted offset 7 while pid " + pid + " listened on its port " + port + ": " + taken.stderr);
  assert.match(taken.stderr, new RegExp("\\[probe\\] gave up after 2s waiting for the emulator lease .*port " + port + " \\(pid " + pid));

  process.kill(pid, "SIGKILL");
  const after = s.lease("emulator_lease_take 7 probe " + port);
  assert.equal(after.status, 0, "emulator_lease_take did not grant the lease once the listener exited: " + after.stderr);
});

test("with no ports a held flock refuses and a freed one is granted, as before", { timeout: 600000 }, async (t) => {
  const s = sandbox(t);
  const h = s.holder(":");
  await h.held;
  assert.equal(s.lease("emulator_lease_try 7 probe").status, 1, "emulator_lease_try granted a held lease");
  const taken = s.lease("emulator_lease_take 7 probe", { PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" });
  assert.equal(taken.status, 2, taken.stderr);
  assert.match(taken.stderr, /\[probe\] gave up after 2s waiting for the emulator lease .*parentodo-emu-offset-7\.lock: another run on this Mac still uses port offset 7 \(pid \d+ \(holder, /);
  await h.kill();
  assert.equal(s.lease("emulator_lease_try 7 probe").status, 0, "the lease stayed held after its holder was killed");
});

test("with no lsof on PATH the port check fails closed: a listened port refuses the lease", { timeout: 600000 }, async (t) => {
  const s = sandbox(t);
  const bin = path.join(s.root, "bin-no-lsof");
  fs.mkdirSync(bin);
  for (const name of ["bash", "perl", "sed", "ps", "cat"]) {
    fs.symlinkSync(execFileSync("/bin/bash", ["-c", 'command -v "$1"', "-", name], { encoding: "utf8" }).trim(), path.join(bin, name));
  }
  fs.symlinkSync(process.execPath, path.join(bin, "node"));
  const server = net.createServer().listen(0, "127.0.0.1");
  await new Promise((resolve) => server.once("listening", resolve));
  t.after(() => server.close());
  const port = server.address().port;
  const noLsof = { PATH: bin };
  assert.notEqual(s.lease("command -v lsof", noLsof).status, 0, "the sandbox PATH still finds lsof");

  const tried = s.lease("emulator_lease_try 7 probe " + port, noLsof);
  assert.equal(tried.status, 1, "emulator_lease_try granted offset 7 with no lsof to check its listened port " + port);

  const taken = s.lease("emulator_lease_take 7 probe " + port, { ...noLsof, PARENTODO_EMULATOR_LEASE_WAIT_SECONDS: "2" });
  assert.equal(taken.status, 2, taken.stderr);
  assert.match(taken.stderr, /\[probe\] cannot take the emulator lease .*parentodo-emu-offset-7\.lock: lsof is not on PATH/);
  assert.doesNotMatch(taken.stderr, /gave up after/, "take waited out its budget instead of refusing at once");

  assert.equal(s.lease("emulator_lease_try 7 probe", noLsof).status, 0, "with no ports to check the flock alone decides");
});
