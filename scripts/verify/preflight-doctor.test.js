const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const sourcePath = path.join(__dirname, "preflight-doctor.sh");
const checksPath = path.join(__dirname, "preflight", "checks.sh");
const runtimeCheckerPath = path.join(__dirname, "check-functions-runtime.js");
const source = fs.readFileSync(sourcePath, "utf8");
const checks = fs.existsSync(checksPath) ? fs.readFileSync(checksPath, "utf8") : "";
const fullSource = `${source}\n${checks}`;

function writeExecutable(filePath, contents) {
  fs.writeFileSync(filePath, contents, { mode: 0o755 });
}

function makeFixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-preflight-"));
  const mainRepo = path.join(root, "parentodoos");
  const worktreeName = `worktree-${process.pid}-${Date.now()}-${Math.random().toString(16).slice(2)}`;
  const worktree = path.join(root, worktreeName);
  const iosDir = path.join(worktree, "parentodo-ios");
  const scriptsDir = path.join(worktree, "scripts");
  const buildDir = path.join(scriptsDir, "build");
  const verifyDir = path.join(scriptsDir, "verify");
  const binDir = path.join(root, "bin");
  fs.mkdirSync(path.join(mainRepo, ".git"), { recursive: true });
  fs.mkdirSync(path.join(iosDir, "Parentodo", "Resources"), { recursive: true });
  fs.mkdirSync(buildDir, { recursive: true });
  fs.mkdirSync(verifyDir, { recursive: true });
  fs.mkdirSync(binDir, { recursive: true });
  fs.copyFileSync(sourcePath, path.join(verifyDir, "preflight-doctor.sh"));
  fs.copyFileSync(path.join(__dirname, "..", "build", "build-paths.sh"), path.join(buildDir, "build-paths.sh"));
  // checks-scripts.sh sources the shared skip-when-unchanged digest helper.
  fs.mkdirSync(path.join(buildDir, "lib"), { recursive: true });
  fs.copyFileSync(
    path.join(__dirname, "..", "build", "lib", "input-digest.sh"),
    path.join(buildDir, "lib", "input-digest.sh"),
  );
  fs.mkdirSync(path.join(root, "build-volume"), { recursive: true });
  if (fs.existsSync(checksPath)) {
    const preflightDir = path.dirname(checksPath);
    fs.mkdirSync(path.join(verifyDir, "preflight"), { recursive: true });
    // Copy every domain file, so a new checks-*.sh split does not silently
    // leave the fixture without a function the doctor sources.
    for (const file of fs.readdirSync(preflightDir)) {
      fs.copyFileSync(path.join(preflightDir, file), path.join(verifyDir, "preflight", file));
    }
  }
  fs.writeFileSync(path.join(iosDir, "GoogleService-Info-dev.plist"), "source\n");
  fs.writeFileSync(path.join(iosDir, "Parentodo", "Resources", "GoogleService-Info.plist"), "generated\n");
  fs.writeFileSync(
    path.join(iosDir, "project.yml"),
    [
      "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym",
      "schemes:",
      "  Parentodo:",
      "    test:",
      "      targets:",
      "        - ParentodoTests",
      "  ParentodoUITests:",
      "    test:",
      "      targets:",
      "        - ParentodoUITests",
      "      environmentVariables:",
      '        PARENTODO_EMULATOR_PORT_OFFSET: "$(PARENTODO_EMULATOR_PORT_OFFSET)"',
      "",
    ].join("\n"),
  );

  writeExecutable(
    path.join(binDir, "git"),
    `#!/bin/bash
case "\${1:-}" in
  rev-parse)
    case "\${2:-}" in
      --show-toplevel) printf '%s\\n' "$PREFLIGHT_TEST_TOPLEVEL" ;;
      --git-common-dir) printf '%s\\n' "$PREFLIGHT_TEST_COMMON_DIR" ;;
      --abbrev-ref) printf '%s\\n' dev/build ;;
    esac
    ;;
  worktree) printf '%s\\n' "$PREFLIGHT_TEST_TOPLEVEL" ;;
  status) exit 0 ;;
esac
`,
  );
  writeExecutable(
    path.join(binDir, "firebase"),
    "#!/bin/bash\nif [ \"${1:-}\" = use ]; then printf '%s\\n' 'parentodo-4e4c6 (current)'; fi\n",
  );
  writeExecutable(path.join(verifyDir, "check-split-equivalence.js"), "process.exit(0)\n");
  writeExecutable(path.join(verifyDir, "check-schemes.js"), "process.exit(0)\n");
  writeExecutable(path.join(verifyDir, "check-script-references.js"), "process.exit(0)\n");
  writeExecutable(path.join(buildDir, "install-git-hooks.sh"), "exit 0\n");
  fs.mkdirSync(path.join(buildDir, "git-hooks"), { recursive: true });
  writeExecutable(path.join(buildDir, "git-hooks", "pre-merge-commit"), "exit 0\n");
  if (fs.existsSync(runtimeCheckerPath)) {
    fs.copyFileSync(runtimeCheckerPath, path.join(verifyDir, "check-functions-runtime.js"));
  }
  writeExecutable(
    path.join(binDir, "pgrep"),
    "#!/bin/bash\nif [ \"${1:-}\" = -fl ] && [ \"${2:-}\" = xcodebuild ]; then printf '%s\\n' '999 xcodebuild'; exit 0; fi\nexit 1\n",
  );
  writeExecutable(path.join(binDir, "du"), `#!/bin/bash\necho du >> "${path.join(root, "du-calls")}"\nprintf '%s\\n' '0'\n`);
  writeExecutable(
    path.join(binDir, "df"),
    "#!/bin/bash\nprintf '%s\\n' 'Filesystem 1024-blocks Used Available Capacity Mounted on'\nprintf '/dev/fake 999999999 1 %s 1%% /\\n' \"${FAKE_DF_AVAILABLE_KB:-104857600}\"\n",
  );
  writeExecutable(path.join(binDir, "ps"), "#!/bin/bash\nexit 0\n");

  const isolatedPath = path.join(root, "build-volume", "DerivedData", `wt-${worktreeName}`);
  t.after(() => {
    fs.rmSync(root, { recursive: true, force: true });
    fs.rmSync(isolatedPath, { recursive: true, force: true });
  });

  return {
    root,
    worktree,
    binDir,
    scriptPath: path.join(verifyDir, "preflight-doctor.sh"),
    isolatedPath,
  };
}

function runPreflight(fixture, handoffPath, extraEnv = {}) {
  return spawnSync("bash", [fixture.scriptPath, "--quiet"], {
    cwd: fixture.worktree,
    encoding: "utf8",
    env: {
      ...process.env,
      SSL_CERT_FILE: "",
      CURL_CA_BUNDLE: "",
      PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
      PARENTODO_BUILD_VOLUME_ROOT: path.join(fixture.root, "build-volume"),
      PREFLIGHT_TEST_TOPLEVEL: fixture.worktree,
      PREFLIGHT_TEST_COMMON_DIR: path.join(fixture.root, "parentodoos", ".git"),
      PREFLIGHT_DD_HANDOFF_PATH: handoffPath,
      PREFLIGHT_JSON_PATH: path.join(fixture.root, "preflight.json"),
      PREFLIGHT_EMULATOR_LOCK_DIR: path.join(fixture.root, "emulator.lock"),
      PREFLIGHT_EMULATOR_OWNER_FILE: path.join(fixture.root, "emulator.owner"),
      ...extraEnv,
    },
  });
}

function readPayload(fixture) {
  return JSON.parse(fs.readFileSync(path.join(fixture.root, "preflight.json"), "utf8"));
}

function writeFunctionsFixture(fixture, pkg, firebase, { installed = true } = {}) {
  fs.mkdirSync(path.join(fixture.worktree, "functions"), { recursive: true });
  if (installed) fs.mkdirSync(path.join(fixture.worktree, "functions", "node_modules"), { recursive: true });
  fs.writeFileSync(path.join(fixture.worktree, "functions", "package.json"), JSON.stringify(pkg));
  fs.writeFileSync(path.join(fixture.worktree, "firebase.json"), JSON.stringify(firebase));
}

test("preflight doctor uses a process-unique handoff and never restores the legacy shared handoff", () => {
  assert.match(fullSource, /PREFLIGHT_DD_HANDOFF_PATH="\/tmp\/parentodo-preflight-dd-path\.\$\$"/);
  assert.match(fullSource, /PREFLIGHT_DD_HANDOFF_EXTERNAL=true/);
  assert.match(fullSource, /write_preflight_dd_handoff/);
  assert.match(fullSource, /printf '%s\\n' "\$derived_data_path" > "\$PREFLIGHT_DD_HANDOFF_PATH"/);
  assert.match(fullSource, /PREFLIGHT_DD_HANDOFF_OWNED=true/);
  assert.match(fullSource, /rm -f "\$PREFLIGHT_DD_HANDOFF_PATH"/);
  assert.doesNotMatch(fullSource, /echo "\$isolated" > \/tmp\/parentodo-preflight-dd-path(?:\s|$)/);
});

function ddUsage(t, availableKb) {
  const fixture = makeFixture(t);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });
  runPreflight(fixture, handoff, { FAKE_DF_AVAILABLE_KB: String(availableKb) });
  const check = readPayload(fixture).checks.find((entry) => entry.id === "dd_usage");
  return { check, duCalled: fs.existsSync(path.join(fixture.root, "du-calls")) };
}

test("dd_usage warns when the DerivedData volume has 10 GB or less free, without walking it with du", (t) => {
  const low = ddUsage(t, 9 * 1024 * 1024);
  assert.equal(low.check.passed, false, JSON.stringify(low.check));
  assert.equal(low.check.severity, "warn");
  assert.match(low.check.message, /9G free/);
  assert.match(low.check.remediation, /manual/);
  assert.equal(low.duCalled, false, "dd_usage still walks DerivedData with du");

  const roomy = ddUsage(t, 50 * 1024 * 1024);
  assert.equal(roomy.check.passed, true, JSON.stringify(roomy.check));
  assert.match(roomy.check.message, /50G free/);
  assert.equal(roomy.duCalled, false, "dd_usage still walks DerivedData with du");
});
test("preflight doctor writes only its supplied current-invocation handoff", (t) => {
  const fixture = makeFixture(t);
  const currentHandoff = path.join(fixture.root, "current-handoff");
  const foreignHandoff = path.join(fixture.root, "foreign-handoff");
  fs.writeFileSync(currentHandoff, "\n", { mode: 0o600 });
  fs.writeFileSync(foreignHandoff, "foreign\n", { mode: 0o600 });

  const result = runPreflight(fixture, currentHandoff);
  // A checks-*.sh the fixture forgot is a sourced function that never runs, and
  // the auto-fix it owns silently disappears from the handoff contract below.
  assert.doesNotMatch(result.stderr, /command not found|preflight\/checks-[a-z]+\.sh: No such file/);
  assert.equal(result.status, 1, result.stderr);
  assert.equal(fs.readFileSync(currentHandoff, "utf8"), `${fixture.isolatedPath}\n`);
  assert.equal(fs.readFileSync(foreignHandoff, "utf8"), "foreign\n");
  assert.equal(JSON.parse(fs.readFileSync(path.join(fixture.root, "preflight.json"), "utf8")).status, "fix_applied");
});

test("preflight doctor refuses a symlinked handoff instead of overwriting it", (t) => {
  const fixture = makeFixture(t);
  const target = path.join(fixture.root, "handoff-target");
  const handoff = path.join(fixture.root, "handoff-link");
  fs.writeFileSync(target, "foreign\n", { mode: 0o600 });
  fs.symlinkSync(target, handoff);

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stderr);
  assert.equal(fs.readFileSync(target, "utf8"), "foreign\n");
});

test("preflight doctor warns when two live builds share one DerivedData path", (t) => {
  const fixture = makeFixture(t);
  writeExecutable(
    path.join(fixture.binDir, "ps"),
    "#!/bin/bash\nfor arg in \"$@\"; do\n  if [ \"$arg\" = \"command=\" ]; then\n    printf '%s\\n' '111 xcodebuild build -derivedDataPath /tmp/wt-shared' '222 xcodebuild build -derivedDataPath /tmp/wt-shared'\n    exit 0\n  fi\ndone\nexit 0\n",
  );

  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });
  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 0, result.stderr);
  const payload = JSON.parse(fs.readFileSync(path.join(fixture.root, "preflight.json"), "utf8"));
  assert.equal(payload.status, "warn");
  assert.ok(
    payload.warnings.some((warning) => warning.includes("shared build.db: /tmp/wt-shared")),
    JSON.stringify(payload.warnings),
  );
});

test("preflight doctor refuses a TLS CA override that points at a missing bundle", (t) => {
  const fixture = makeFixture(t);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const missing = path.join(fixture.root, "missing-ca.pem");
  const result = runPreflight(fixture, handoff, { SSL_CERT_FILE: missing });
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /SSL_CERT_FILE points at a missing or empty bundle/);
  const check = readPayload(fixture).checks.find((entry) => entry.id === "tls_trust");
  assert.equal(check.passed, false);
});

test("preflight doctor refuses a CA bundle that holds no certificate", (t) => {
  const fixture = makeFixture(t);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const emptyPem = path.join(fixture.root, "not-a-bundle.pem");
  fs.writeFileSync(emptyPem, "not a certificate\n");
  const result = runPreflight(fixture, handoff, { CURL_CA_BUNDLE: emptyPem });
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /CURL_CA_BUNDLE does not contain a PEM certificate bundle/);
});

test("preflight doctor passes the deployed node 22 functions runtime", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.notEqual(result.status, 2, result.stderr);
  const payload = readPayload(fixture);
  assert.deepEqual(payload.refusals, []);
  const check = payload.checks.find((entry) => entry.id === "functions_runtime");
  assert.equal(check.passed, true);
});

test("preflight doctor refuses a functions package with no node_modules and names the fix", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "22" } }, { functions: { runtime: "nodejs22" } }, { installed: false });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /functions\/node_modules missing\. Run: cd functions && npm ci/);
  const payload = readPayload(fixture);
  assert.ok(payload.refusals.some((entry) => entry.includes("functions/node_modules missing")));
});

test("preflight doctor refuses a Swift file that is not in the generated Xcode project", (t) => {
  const fixture = makeFixture(t);
  const ios = path.join(fixture.worktree, "parentodo-ios");
  fs.mkdirSync(path.join(ios, "Parentodo.xcodeproj"), { recursive: true });
  fs.mkdirSync(path.join(ios, "Parentodo", "Sources"), { recursive: true });
  fs.writeFileSync(path.join(ios, "Parentodo.xcodeproj", "project.pbxproj"), "/* Known.swift */\n");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Known.swift"), "");
  fs.writeFileSync(path.join(ios, "Parentodo", "Sources", "Lost.swift"), "");
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /Lost\.swift is not in the generated Xcode project\. Run: cd parentodo-ios && xcodegen generate/);
});

test("preflight doctor refuses stale generated tokens without rewriting them", (t) => {
  const source = fs.readFileSync(checksPath, "utf8");
  assert.doesNotMatch(source, /node scripts\/tools\/generate-tokens\.js >\/dev\/null/, "preflight must not regenerate tokens silently");
  assert.match(source, /record tokens_fresh refuse false false "generated tokens stale"/);
});

test("preflight doctor refuses a functions runtime the deploy does not run", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { engines: { node: "18" } }, { functions: { source: "functions" } });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /engines\.node=18 is not a runtime this repo deploys on/);
  const payload = readPayload(fixture);
  assert.equal(payload.status, "refused");
  assert.ok(payload.refusals.some((entry) => entry.includes("functions runtime not deployable")));
});

test("preflight doctor warns, not refuses, when functions declares no engines.node", (t) => {
  const fixture = makeFixture(t);
  writeFunctionsFixture(fixture, { name: "parentodo-functions" }, { functions: { source: "functions" } });
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 0, result.stderr);
  const payload = readPayload(fixture);
  assert.equal(payload.status, "warn");
  assert.ok(payload.warnings.some((entry) => entry.includes("no engines.node")));
});

function writeIndexFixture(fixture, declared, liveNames) {
  fs.writeFileSync(
    path.join(fixture.worktree, "firebase.json"),
    JSON.stringify({ firestore: [{ database: "parentodo-dev" }, { database: "parentodo-prod" }] }),
  );
  fs.writeFileSync(
    path.join(fixture.worktree, "firestore.indexes.json"),
    JSON.stringify({ indexes: Array.from({ length: declared }, () => ({ collectionGroup: "todos" })) }),
  );
  const body = liveNames
    .map((name) => `if printf '%s' "$*" | grep -q -- "--database ${name}"; then for i in $(seq 1 ${declared}); do echo "idx$i"; done; exit 0; fi`)
    .join("\n");
  writeExecutable(
    path.join(fixture.binDir, "gcloud"),
    `#!/bin/bash\n${body}\nexit 0\n`,
  );
}

test("preflight doctor passes firestore index parity when every database holds the declared indexes", (t) => {
  const fixture = makeFixture(t);
  writeIndexFixture(fixture, 3, ["parentodo-dev", "parentodo-prod"]);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.notEqual(result.status, 2, result.stderr);
  const check = readPayload(fixture).checks.find((entry) => entry.id === "firestore_index_parity");
  assert.equal(check.passed, true, JSON.stringify(check));
});

test("preflight doctor warns when a named database is missing the declared indexes", (t) => {
  const fixture = makeFixture(t);
  writeIndexFixture(fixture, 3, ["parentodo-dev"]);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });

  const result = runPreflight(fixture, handoff);
  assert.equal(result.status, 0, result.stderr);
  const payload = readPayload(fixture);
  const check = payload.checks.find((entry) => entry.id === "firestore_index_parity");
  assert.equal(check.passed, false, JSON.stringify(check));
  assert.ok(
    payload.warnings.some((entry) => entry.includes("index drift: parentodo-prod(0/3)")),
    JSON.stringify(payload.warnings),
  );
});

const checksScriptsPath = path.join(__dirname, "preflight", "checks-scripts.sh");

function runScriptTests(root, extraEnv = {}) {
  const script = [
    "set -euo pipefail",
    "refused=0",
    'info() { echo "info: $*"; }',
    'ok() { echo "ok: $*"; }',
    'warn() { echo "warn: $*"; }',
    'err() { echo "err: $*"; }',
    'record() { echo "record: $*"; case "$2" in refuse) [ "$3" = false ] && refused=1 ;; esac; }',
    `source "${checksScriptsPath}"`,
    "check_script_tests",
    'echo "SURVIVED refused=$refused"',
    '[ "$refused" = 1 ] && exit 2 || exit 0',
  ].join("\n");
  const env = { ...process.env, REPO_TOPLEVEL: root, ...extraEnv };
  // A test-runner child would otherwise make the nested node --test exit without running.
  delete env.NODE_TEST_CONTEXT;
  return spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 30000, env });
}

test("script test timeout kills the runner and its spawned descendants", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-timeout-"));
  fs.mkdirSync(path.join(root, "scripts"));
  const token = `preflight-timeout-${process.pid}-${Date.now()}`;
  const hangPath = path.join(root, "hang.js");
  fs.writeFileSync(
    hangPath,
    [
      'const { spawn } = require("node:child_process");',
      'process.on("SIGTERM", () => {});',
      'process.on("SIGALRM", () => {});',
      `spawn(process.execPath, ["-e", "setTimeout(() => {}, 277000); /*${token}*/"], { stdio: "ignore" });`,
      "setInterval(() => {}, 1000);",
    ].join("\n"),
  );
  const cleanup = () => {
    const ps = spawnSync("ps", ["-eo", "pid=,command="], { encoding: "utf8" });
    for (const line of ps.stdout.split("\n")) {
      if (!line.includes(token) && !line.includes(hangPath)) continue;
      const pid = Number(line.trim().split(/\s+/)[0]);
      try { process.kill(pid, "SIGKILL"); } catch {}
    }
  };
  t.after(() => {
    cleanup();
    fs.rmSync(root, { recursive: true, force: true });
  });

  const started = Date.now();
  const result = spawnSync("bash", ["-c", `set -euo pipefail; source "${checksScriptsPath}"; run_with_timeout 1 node "${hangPath}"`], {
    encoding: "utf8",
    timeout: 20000,
  });
  const elapsed = Date.now() - started;
  assert.equal(result.status, 137, result.stderr);
  assert.ok(elapsed >= 800 && elapsed < 10000, `timeout fired after ${elapsed}ms`);

  const ps = spawnSync("ps", ["-eo", "pid=,command="], { encoding: "utf8" });
  const survivors = ps.stdout
    .split("\n")
    .filter((line) => line.includes(token) || line.includes(hangPath));
  if (survivors.length > 0) cleanup();
  assert.deepEqual(survivors, []);
});

test("script tests refuse a real checkout with zero files but skip the declared fixture", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-no-tests-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts"));

  const real = runScriptTests(root);
  assert.equal(real.status, 2, real.stderr);
  assert.match(real.stdout, /record: script_tests refuse false false script test discovery found 0 files manual/);

  const fixture = runScriptTests(root, { PREFLIGHT_TEST_TOPLEVEL: root });
  assert.equal(fixture.status, 0, fixture.stderr);
  assert.match(fixture.stdout, /skipped: fixture has no test files/);
  assert.match(fixture.stdout, /SURVIVED refused=0/);
});

test("script tests refuse under set -e and name the failing file", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-failing-test-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts", "build"), { recursive: true });
  fs.writeFileSync(
    path.join(root, "scripts", "build", "local-build.test.js"),
    'const test = require("node:test"); const assert = require("node:assert"); test("fails", () => assert.equal(1, 2));\n',
  );

  const result = runScriptTests(root);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stdout, /SURVIVED refused=1/);
  assert.match(
    result.stdout,
    /record: script_tests refuse false false script tests failed: scripts\/build\/local-build.test.js manual/,
  );
});

function writeFile(root, relativePath, contents) {
  fs.mkdirSync(path.dirname(path.join(root, relativePath)), { recursive: true });
  fs.writeFileSync(path.join(root, relativePath), contents);
}

function gitRepo(t, prefix) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), prefix)));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  return root;
}

test("script tests run their files concurrently", (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-parallel-tests-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  // Each file waits for the other's marker, so a serial runner times both out.
  for (const [self, other] of [["a", "b"], ["b", "a"]]) {
    writeFile(
      root,
      `scripts/${self}.test.js`,
      [
        'const test = require("node:test");',
        'const fs = require("node:fs");',
        'const path = require("node:path");',
        `test("meets its peer", async () => {`,
        `  fs.writeFileSync(path.join(__dirname, "${self}.started"), "");`,
        "  const deadline = Date.now() + 10000;",
        `  while (!fs.existsSync(path.join(__dirname, "${other}.started"))) {`,
        '    if (Date.now() > deadline) throw new Error("peer never started");',
        "    await new Promise((resolve) => setTimeout(resolve, 50));",
        "  }",
        "});",
        "",
      ].join("\n"),
    );
  }

  const result = runScriptTests(root);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /record: script_tests warn true false 2 script test files pass none/);
});

test("script tests skip a run whose inputs match the last pass, and rerun when an input changes", (t) => {
  const root = gitRepo(t, "parentodo-digest-");
  const runs = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-runs-")), "runs");
  t.after(() => fs.rmSync(path.dirname(runs), { recursive: true, force: true }));
  writeFile(
    root,
    "scripts/counted.test.js",
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  writeFile(root, "scripts/tool.sh", "echo one\n");
  writeFile(root, "parentodo-ios/Parentodo/Sources/Feature.swift", "struct Feature {}\n");
  writeFile(root, "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSColor.swift", "enum DSColor {}\n");
  const env = { RUNS_FILE: runs };
  const runCount = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  const first = runScriptTests(root, env);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.equal(runCount(), 1);

  const second = runScriptTests(root, env);
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.match(second.stdout, /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  assert.equal(runCount(), 1, "an unchanged tree reran the script tests");

  writeFile(root, "parentodo-ios/Parentodo/Sources/Feature.swift", "struct Feature { let x = 1 }\n");
  runScriptTests(root, env);
  assert.equal(runCount(), 1, "an app source edit no script test reads reran the script tests");

  writeFile(root, "scripts/tool.sh", "echo two\n");
  runScriptTests(root, env);
  assert.equal(runCount(), 2, "a script edit did not rerun the script tests");

  writeFile(root, "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSColor.swift", "enum DSColor { case a }\n");
  runScriptTests(root, env);
  assert.equal(runCount(), 3, "a token source a script test reads did not rerun the script tests");

  fs.renameSync(path.join(root, "scripts/tool.sh"), path.join(root, "scripts/renamed.sh"));
  runScriptTests(root, env);
  assert.equal(runCount(), 4, "a rename did not rerun the script tests");
});

test("an unreadable input runs the script tests instead of aborting preflight", (t) => {
  const root = gitRepo(t, "parentodo-digest-unreadable-");
  writeFile(root, "scripts/ok.test.js", 'require("node:test")("ok", () => {});\n');
  writeFile(root, "scripts/secret.txt", "x\n");
  fs.chmodSync(path.join(root, "scripts/secret.txt"), 0o000);

  for (let run = 0; run < 2; run += 1) {
    const result = runScriptTests(root);
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, /record: script_tests warn true false 1 script test files pass none/);
  }
});

test("dropping a script's executable bit reruns the script tests", (t) => {
  const root = gitRepo(t, "parentodo-digest-mode-");
  const runs = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-runs-")), "runs");
  t.after(() => fs.rmSync(path.dirname(runs), { recursive: true, force: true }));
  writeFile(
    root,
    "scripts/counted.test.js",
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  writeFile(root, "scripts/hook.sh", "#!/bin/sh\nexit 0\n");
  fs.chmodSync(path.join(root, "scripts/hook.sh"), 0o755);
  const env = { RUNS_FILE: runs };
  const runCount = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  runScriptTests(root, env);
  runScriptTests(root, env);
  assert.equal(runCount(), 1, "an unchanged tree reran the script tests");

  fs.chmodSync(path.join(root, "scripts/hook.sh"), 0o644);
  runScriptTests(root, env);
  assert.equal(runCount(), 2, "chmod -x on a script did not rerun the script tests");
});

test("an edit to a file with a non-ASCII name reruns the script tests", (t) => {
  const root = gitRepo(t, "parentodo-digest-unicode-");
  const runs = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-runs-")), "runs");
  t.after(() => fs.rmSync(path.dirname(runs), { recursive: true, force: true }));
  writeFile(
    root,
    "scripts/counted.test.js",
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  writeFile(root, "scripts/가이드.json", "{}\n");
  const env = { RUNS_FILE: runs };
  runScriptTests(root, env);
  writeFile(root, "scripts/가이드.json", '{"a":1}\n');
  runScriptTests(root, env);
  assert.equal(fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length, 2);
});

test("a failing run leaves no pass stamp, so the next run tests again", (t) => {
  const root = gitRepo(t, "parentodo-digest-red-");
  const runs = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-digest-runs-")), "runs");
  t.after(() => fs.rmSync(path.dirname(runs), { recursive: true, force: true }));
  writeFile(
    root,
    "scripts/red.test.js",
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("red", () => { throw new Error("red"); });\n',
  );

  const first = runScriptTests(root, { RUNS_FILE: runs });
  assert.equal(first.status, 2, first.stdout + first.stderr);
  assert.match(first.stdout, /script tests failed: scripts\/red.test.js/);
  const second = runScriptTests(root, { RUNS_FILE: runs });
  assert.equal(second.status, 2, second.stdout + second.stderr);
  assert.doesNotMatch(second.stdout, /skipped/);
});

test("every app or test source a script test names is a digest input", () => {
  const repo = path.join(__dirname, "..", "..");
  const listed = spawnSync(
    "bash",
    ["-c", `set -euo pipefail; source "${checksScriptsPath}"; script_tests_digest_inputs "$1"`, "_", repo],
    { encoding: "utf8" },
  );
  assert.equal(listed.status, 0, listed.stderr);
  const inputs = new Set(listed.stdout.split("\n").filter(Boolean));
  assert.ok(inputs.has("scripts/verify/preflight/checks-scripts.sh"), "the digest misses the scripts tree");

  const testFiles = spawnSync("git", ["ls-files", "*.test.js"], { cwd: repo, encoding: "utf8" })
    .stdout.split("\n")
    .filter((file) => /^(scripts|parentodo-ios\/scripts)\//.test(file));
  assert.ok(testFiles.length > 0);
  const named = new Set();
  for (const file of testFiles) {
    const source = fs.readFileSync(path.join(repo, file), "utf8");
    // Only a test that resolves the real checkout from __dirname can read it; the rest name fixture paths.
    if (!/__dirname,\s*(['"`])\.\.\/\.\.|__dirname,\s*(['"`])\.\.\2,\s*\2\.\.\2/.test(source)) continue;
    for (const [, literal] of source.matchAll(/["'`](parentodo-ios\/(?:Parentodo\/Sources|ParentodoTests|ParentodoUITests)\/[^"'`$]+)["'`]/g)) {
      named.add(literal.replace(/\/$/, ""));
    }
  }
  const missing = [];
  for (const literal of named) {
    const absolute = path.join(repo, literal);
    if (!fs.existsSync(absolute)) continue;
    const files = fs.statSync(absolute).isDirectory()
      ? fs.readdirSync(absolute, { recursive: true })
          .map((entry) => path.join(literal, entry))
          .filter((entry) => fs.statSync(path.join(repo, entry)).isFile())
      : [literal];
    for (const entry of files) if (!inputs.has(entry)) missing.push(entry);
  }
  assert.deepEqual(missing, [], "add these to SCRIPT_TESTS_DIGEST_REINCLUDE in checks-scripts.sh");
});

function writeSimGuardStub(fixture, output) {
  writeExecutable(
    path.join(fixture.worktree, "scripts", "build", "sim-guard.sh"),
    `#!/bin/bash
cat <<'SIM_GUARD_STATUS'
${output}
SIM_GUARD_STATUS
`,
  );
}

function runGuardPreflight(t, output) {
  const fixture = makeFixture(t);
  writeSimGuardStub(fixture, output);
  const handoff = path.join(fixture.root, "handoff");
  fs.writeFileSync(handoff, "\n", { mode: 0o600 });
  const result = runPreflight(fixture, handoff);
  const payload = readPayload(fixture);
  const check = payload.checks.find((entry) => entry.id === "simulator_guard");
  return { result, check, payload };
}

test("preflight doctor refuses more than two booted simulators and names the guard", (t) => {
  const { result, check } = runGuardPreflight(t, "booted=3");
  assert.match(source, /check_simulator_guard/);
  assert.equal(check.passed, false, result.stderr);
  assert.match(check.message, /3 simulators booted/);
  assert.equal(check.remediation, "scripts/build/sim-guard.sh shutdown --stale");
});

test("preflight doctor refuses a simulator booted over 10 minutes with no boot stamp", (t) => {
  const { result, check } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=700 stamp=no held=-",
  );
  assert.equal(check.passed, false, result.stderr);
  assert.match(check.message, /unstamped simulator over 10 minutes/);
});

test("preflight doctor passes a stamped simulator booted over 10 minutes", (t) => {
  const { result, check } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=700 stamp=yes held=-",
  );
  assert.equal(check.passed, true, result.stderr);
  assert.equal(check.message, "1 booted");
});

test("preflight doctor passes a booted simulator a live build slot holds", (t) => {
  const { result, check } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=unknown stamp=no held=slot-1",
  );
  assert.equal(check.passed, true, result.stderr);
  assert.deepEqual(result.stdout.match(/unstamped simulator over 10 minutes/g), null);
});

test("preflight doctor passes a simulator stamped 30 seconds ago", (t) => {
  const { result, check } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=30 stamp=yes held=-",
  );
  assert.equal(check.passed, true, result.stderr);
});

test("preflight doctor warns, not refuses, a booted simulator with no stamp and no readable age", (t) => {
  const { result, check, payload } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=unknown stamp=no held=-",
  );
  assert.equal(result.status, 0, result.stderr);
  assert.equal(check.severity, "warn");
  assert.ok(
    payload.warnings.some((entry) => entry.includes("no readable boot age")),
    JSON.stringify(payload.warnings),
  );
  assert.deepEqual(payload.refusals, []);
});

test("preflight doctor passes a simulator stamped and booted 15 minutes", (t) => {
  const { result, check } = runGuardPreflight(
    t,
    "booted=1\ndevice=AAAAAAAA-1111-2222-3333-444444444444 age=900 stamp=yes held=-",
  );
  assert.equal(check.passed, true, result.stderr);
});
