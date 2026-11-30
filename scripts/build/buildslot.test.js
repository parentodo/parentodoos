// buildslot.sh on a made-up repository whose build-slot.sh is a stub that records its environment and arguments and
// refuses the first STUB_REFUSALS calls with build-slot's real slot-full message.
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("./lib/test-env");

const wrapperPath = path.join(__dirname, "buildslot.sh");

// The refusal build-slot.sh run --no-wait prints when every build slot is leased. Read from the real script, so a
// change of its wording that the wrapper no longer recognises fails here.
const SLOT_FULL = (() => {
  const source = fs.readFileSync(path.join(__dirname, "build-slot.sh"), "utf8");
  const m = source.match(/echo "(build-slot: [^"]*\$max[^"]*)" >&2; exit 2/);
  assert.ok(m, "build-slot.sh has a slot-full refusal naming $max");
  return m[1];
})();

const STUB = [
  "#!/bin/bash",
  "# build-slot.sh stub. The wrapper passes --no-wait only when this file names it.",
  'printf "%s|%s\\n" "${PARENTODO_BUILD_SLOTS-unset}" "$*" >> "$STUB_LOG"',
  'if [ "$(wc -l < "$STUB_LOG")" -le "${STUB_REFUSALS:-0}" ]; then',
  '  max=2; who="slot 1 pid 101, slot 2 pid 102"',
  '  echo "' + SLOT_FULL + '" >&2; exit 2',
  "fi",
  'while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done; shift',
  'exec "$@"',
  "",
].join("\n");

// A newly written executable costs the imac a first-run check of up to 4 s; each body is written once per user and
// linked, as in build-slot.test.js.
function linkBody(dest, body) {
  const dir = path.join(os.tmpdir(), `parentodo-test-exec-bodies-${process.getuid()}`);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const file = path.join(dir, crypto.createHash("sha256").update(body).digest("hex"));
  let same = false;
  try { same = fs.readFileSync(file, "utf8") === body && (fs.statSync(file).mode & 0o777) === 0o755; } catch {}
  if (!same) {
    const part = `${file}.${process.pid}.part`;
    fs.writeFileSync(part, body, { mode: 0o755 });
    fs.chmodSync(part, 0o755);
    fs.renameSync(part, file);
  }
  fs.rmSync(dest, { force: true });
  fs.symlinkSync(file, dest);
}

function makeFixture(t, simulators) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-buildslot-test-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  execFileSync("git", ["init", "-q", repo], { stdio: "ignore", env: gitFreeEnv(sealedEnv()) });
  linkBody(path.join(repo, "scripts", "build", "build-slot.sh"), STUB);
  const home = path.join(root, "home");
  fs.mkdirSync(path.join(home, ".config"), { recursive: true });
  const udids = Array.from({ length: simulators }, (_, i) => `0000000${i}-0000-0000-0000-000000000000`);
  fs.writeFileSync(path.join(home, ".config", "buildslot-sims"), `# test simulators\n${udids.join("\n")}\n`);
  const bin = path.join(root, "bin");
  fs.mkdirSync(bin);
  linkBody(path.join(bin, "simpool"), '#!/bin/bash\nexec "$@"\n');
  return { root, repo, home, bin, stubLog: path.join(root, "stub.log"), ranLog: path.join(root, "ran.log") };
}

function gitFreeEnv(env) {
  for (const name of Object.keys(env)) if (name.startsWith("GIT_")) delete env[name];
  return env;
}

// The command buildslot runs: it says it started, counts its run, and exits CMD_RC.
const COMMAND = ["bash", "-c", 'echo started; echo ran >> "$RAN_LOG"; exit "${CMD_RC:-0}"'];

function runWrapper(fixture, args, extra = {}) {
  const env = gitFreeEnv(sealedEnv());
  delete env.PARENTODO_BUILD_SLOTS;
  delete env.PARENTODO_SIMULATOR_ID;
  Object.assign(env, { HOME: fixture.home, STUB_LOG: fixture.stubLog, RAN_LOG: fixture.ranLog,
    BUILDSLOT_RETRY_SECONDS: "1", ...extra });
  return spawnSync("/bin/bash", [wrapperPath, ...args], { cwd: fixture.repo, env, encoding: "utf8", timeout: 600_000 });
}

const lines = (file) => (fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n") : []);
// Each build-slot call as { slots, before }: the PARENTODO_BUILD_SLOTS it saw and its arguments before "--".
const stubCalls = (fixture) => lines(fixture.stubLog).map((line) => {
  const [slots, args] = line.split("|");
  return { slots, before: args.split(" -- ")[0] };
});

test("a full machine makes buildslot retry until a slot frees, then the command runs once", (t) => {
  const fixture = makeFixture(t, 1);
  const r = runWrapper(fixture, COMMAND, { STUB_REFUSALS: "2" });
  assert.equal(r.status, 0, `buildslot exits 0 once a slot frees, not 2 for a full machine:\n${r.stdout}${r.stderr}`);
  assert.equal(lines(fixture.ranLog).length, 1, "the command ran once");
  assert.equal(stubCalls(fixture).length, 3, "build-slot was asked twice while full and once more when a slot freed");
});

test("buildslot does not raise the build slot count to the number of simulators", (t) => {
  const fixture = makeFixture(t, 5);
  const r = runWrapper(fixture, COMMAND);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const [call] = stubCalls(fixture);
  assert.ok(["unset", "2"].includes(call.slots), `build-slot saw PARENTODO_BUILD_SLOTS=${call.slots} with 5 simulators listed`);
});

test("buildslot --slots N passes --slots N to build-slot.sh run, and passes none without it", (t) => {
  const raised = makeFixture(t, 1);
  const r = runWrapper(raised, ["--slots", "3", ...COMMAND]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(stubCalls(raised)[0].before, /(^| )--slots 3( |$)/, "build-slot run got --slots 3 before --");
  assert.equal(lines(raised.ranLog).length, 1, "the command ran once, without --slots in it");

  const plain = makeFixture(t, 1);
  assert.equal(runWrapper(plain, COMMAND).status, 0);
  assert.doesNotMatch(stubCalls(plain)[0].before, /--slots/, "build-slot run got no --slots");
});

test("buildslot --slots N keeps the flag through simpool", (t) => {
  const fixture = makeFixture(t, 1);
  const r = runWrapper(fixture, ["--slots", "3", path.join(fixture.bin, "simpool"), ...COMMAND]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(stubCalls(fixture)[0].before, /(^| )--slots 3( |$)/, "build-slot run got --slots 3 through simpool");
  assert.equal(lines(fixture.ranLog).length, 1, "the command ran once");
});

test("a command that starts and then exits 2 is not run again", (t) => {
  const fixture = makeFixture(t, 2);
  const r = runWrapper(fixture, COMMAND, { CMD_RC: "2" });
  assert.equal(r.status, 2, "the command's exit 2 is buildslot's exit");
  assert.equal(lines(fixture.ranLog).length, 1, "the command ran once");
  assert.equal(stubCalls(fixture).length, 1, "build-slot ran once, on the first simulator only");
});

// Pre-review attack: an exit 2 with no output was read as a full machine, so a command build-slot had started was run
// again. The silent stub refuses once and then runs the command, so a wrapper that retries runs it.
test("an exit 2 from build-slot.sh with no output is buildslot's exit 2, and nothing runs again", (t) => {
  const fixture = makeFixture(t, 1);
  linkBody(path.join(fixture.repo, "scripts", "build", "build-slot.sh"), [
    "#!/bin/bash",
    "# --no-wait",
    'echo call >> "$STUB_LOG"',
    '[ "$(wc -l < "$STUB_LOG")" -gt 1 ] || exit 2',
    'while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done; shift',
    'exec "$@"',
    "",
  ].join("\n"));
  const r = runWrapper(fixture, COMMAND, { BUILDSLOT_RETRY_SECONDS: "0" });
  assert.equal(r.status, 2, `buildslot retried a silent exit 2:\n${r.stdout}${r.stderr}`);
  assert.equal(lines(fixture.stubLog).length, 1, "build-slot.sh ran once");
  assert.equal(lines(fixture.ranLog).length, 0, "the command ran");
});
