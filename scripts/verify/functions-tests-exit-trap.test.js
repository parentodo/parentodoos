// 50-functions-tests.sh under macOS /bin/bash 3.2, in a copy of the scripts it runs, with a stub npm in place of npm ci.
// Taking the install turn replaced the check's completion trap, so a set -u death after the install exited 0 and left
// the run's temp folder behind (#189). The check's own trap now ends the turn, so its exits keep their status.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("../build/lib/test-env");

const ROOT = path.resolve(__dirname, "../..");
const CHECK = "scripts/verify/checks.d/50-functions-tests.sh";
const COPIED = [CHECK, "scripts/verify/lib/select.sh", "scripts/verify/lib/select.js", "scripts/verify/lib/changed-paths.js",
  "scripts/build/lib/functions-deps.sh", "scripts/build/lib/proc-start.sh", "scripts/build/build-paths.sh"];
const RELEASE = 'functions_install_turn_end "$cache.lock"\n';
const INSTALL = `#!/bin/bash
mkdir -p node_modules/firebase-admin
echo '{}' > node_modules/firebase-admin/package.json
echo '{"packages":{}}' > node_modules/.package-lock.json
`;
const FAIL = "#!/bin/bash\necho 'npm ERR! network' >&2\nexit 1\n";

// A git repo with the check's scripts committed and the functions package staged. edit changes the copied check.
function fixture(t, { npm = INSTALL, edit = (text) => text, stage = true } = {}) {
  const box = fs.mkdtempSync(path.join(os.tmpdir(), "functions-install-trap-"));
  t.after(() => fs.rmSync(box, { recursive: true, force: true }));
  const repo = path.join(box, "repo");
  for (const file of COPIED) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(ROOT, file), path.join(repo, file));
  }
  const check = path.join(repo, CHECK);
  fs.writeFileSync(check, edit(fs.readFileSync(check, "utf8")));
  fs.mkdirSync(path.join(repo, "functions"));
  fs.writeFileSync(path.join(repo, "functions", "package.json"), '{"name":"functions"}\n');
  fs.writeFileSync(path.join(repo, "functions", "package-lock.json"), '{"lockfileVersion":3,"packages":{}}\n');
  const bin = path.join(box, "bin");
  const tmp = path.join(box, "tmp");
  const volume = path.join(box, "volume");
  for (const dir of [bin, tmp, volume]) fs.mkdirSync(dir);
  fs.writeFileSync(path.join(bin, "npm"), npm, { mode: 0o755 });
  const git = (...args) => assert.equal(spawnSync("git", ["-c", "user.name=t", "-c", "user.email=t@t", ...args], { cwd: repo }).status, 0, args.join(" "));
  git("init", "-q");
  git("add", "scripts");
  git("commit", "-qm", "base");
  if (stage) git("add", "functions");
  const run = spawnSync("/bin/bash", [check, "--staged"], { cwd: repo, encoding: "utf8",
    env: sealedEnv({ PATH: `${bin}:${process.env.PATH}`, TMPDIR: tmp, PARENTODO_CHECK_ROOT: repo, PARENTODO_BUILD_VOLUME_ROOT: volume }) });
  const caches = path.join(volume, "DerivedData", "functions-node-modules");
  const left = fs.existsSync(caches) ? fs.readdirSync(caches) : [];
  return { run, tmp, caches, installed: left.filter((name) => /^[0-9a-f]{16}$/.test(name)), left };
}

test("a --staged run that dies of set -u after installing the functions dependencies fails and removes its temp folder", { timeout: 600000 }, (t) => {
  const { run, tmp, caches, installed, left } = fixture(t, { edit: (text) => {
    assert.ok(text.includes(RELEASE), "the check no longer ends the install turn with: " + RELEASE);
    return text.replace(RELEASE, RELEASE + ': "$PARENTODO_NEVER_SET"\n');
  } });
  assert.match(run.stderr, /PARENTODO_NEVER_SET: unbound variable/, "the run did not die on the unbound variable: " + run.stderr);
  assert.equal(installed.length, 1, "the run did not install the dependencies: " + run.stderr);
  assert.ok(fs.existsSync(path.join(caches, installed[0], "node_modules", "firebase-admin", "package.json")), "the stub npm did not run: " + run.stderr);
  assert.equal(run.status, 1, run.stderr);
  assert.deepEqual(fs.readdirSync(tmp), [], "the run left its temp folder");
  assert.deepEqual(left, installed, "the run left its install lock");
});

test("a --staged run whose install fails exits 1 and releases the install lock", { timeout: 600000 }, (t) => {
  const { run, tmp, left } = fixture(t, { npm: FAIL });
  assert.match(run.stderr, /FUNCTIONS:NODE_MODULES_MISSING: npm ci could not install/, run.stderr);
  assert.equal(run.status, 1, run.stderr);
  assert.deepEqual(fs.readdirSync(tmp), [], "the run left its temp folder");
  assert.deepEqual(left, [], "the run left its install lock or a broken install");
});

test("a --staged run with nothing staged ends 0 without a test or an install", { timeout: 600000 }, (t) => {
  const { run, tmp, left } = fixture(t, { stage: false });
  assert.equal(run.status, 0, run.stderr);
  assert.deepEqual(fs.readdirSync(tmp), [], "the run left a temp file");
  assert.deepEqual(left, [], "the run installed with nothing staged");
});
