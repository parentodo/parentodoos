// 50-functions-tests.sh --staged under macOS /bin/bash 3.2, on a tree whose functions dependencies are not installed
// yet: the run takes the install turn, installs (a stub npm here), and then dies of set -u. Taking the turn replaced
// the check's completion trap, so that death exited 0 and left the run's temp folder behind (#189).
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
const NPM = `#!/bin/bash
mkdir -p node_modules/firebase-admin
echo '{}' > node_modules/firebase-admin/package.json
echo '{"packages":{}}' > node_modules/.package-lock.json
`;

test("a --staged run that dies of set -u after installing the functions dependencies fails and removes its temp folder", { timeout: 600000 }, (t) => {
  const box = fs.mkdtempSync(path.join(os.tmpdir(), "functions-install-trap-"));
  t.after(() => fs.rmSync(box, { recursive: true, force: true }));
  const repo = path.join(box, "repo");
  for (const file of COPIED) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(ROOT, file), path.join(repo, file));
  }
  const check = path.join(repo, CHECK);
  const text = fs.readFileSync(check, "utf8");
  assert.ok(text.includes(RELEASE), "the check no longer ends the install turn with: " + RELEASE);
  fs.writeFileSync(check, text.replace(RELEASE, RELEASE + ': "$PARENTODO_NEVER_SET"\n'));
  fs.mkdirSync(path.join(repo, "functions"));
  fs.writeFileSync(path.join(repo, "functions", "package.json"), '{"name":"functions"}\n');
  fs.writeFileSync(path.join(repo, "functions", "package-lock.json"), '{"lockfileVersion":3,"packages":{}}\n');
  const bin = path.join(box, "bin");
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, "npm"), NPM, { mode: 0o755 });
  const tmp = path.join(box, "tmp");
  const volume = path.join(box, "volume");
  fs.mkdirSync(tmp);
  fs.mkdirSync(volume);
  const git = (...args) => assert.equal(spawnSync("git", ["-c", "user.name=t", "-c", "user.email=t@t", ...args], { cwd: repo }).status, 0, args.join(" "));
  git("init", "-q");
  git("add", "scripts");
  git("commit", "-qm", "base");
  git("add", "functions");

  const run = spawnSync("/bin/bash", [check, "--staged"], { cwd: repo, encoding: "utf8",
    env: sealedEnv({ PATH: `${bin}:${process.env.PATH}`, TMPDIR: tmp, PARENTODO_CHECK_ROOT: repo, PARENTODO_BUILD_VOLUME_ROOT: volume }) });

  assert.match(run.stderr, /PARENTODO_NEVER_SET: unbound variable/, "the run did not die on the unbound variable: " + run.stderr);
  const caches = path.join(volume, "DerivedData", "functions-node-modules");
  const installed = fs.readdirSync(caches).filter((name) => /^[0-9a-f]{16}$/.test(name));
  assert.equal(installed.length, 1, "the run did not install the dependencies: " + run.stderr);
  assert.ok(fs.existsSync(path.join(caches, installed[0], "node_modules", "firebase-admin", "package.json")), "the stub npm did not run: " + run.stderr);
  assert.equal(run.status, 1, run.stderr);
  assert.deepEqual(fs.readdirSync(tmp), [], "the run left its temp folder");
  assert.deepEqual(fs.readdirSync(caches), installed, "the run left its install lock");
});
