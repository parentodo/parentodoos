// Shared by the preflight-doctor tests: a fake worktree with stub tools, and helpers that run the doctor in it.
"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawnSync } = require("node:child_process");

const sourcePath = path.join(__dirname, "preflight-doctor.sh");
const checksPath = path.join(__dirname, "preflight", "checks.sh");
const runtimeCheckerPath = path.join(__dirname, "check-functions-runtime.js");
// The build/lib and verify/lib files the fixture carries. fixture-copy-lists.test.js walks the `source` lines of the
// preflight scripts, so a sourced lib must be listed here.
const PREFLIGHT_BUILD_LIBS = ["input-digest.sh", "functions-deps.sh", "unit-timeout.sh", "proc-start.sh"];
const PREFLIGHT_VERIFY_LIBS = ["flaky-quarantine.js", "harness-suite.sh"];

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
  // checks-scripts.sh sources the shared skip-when-unchanged digest helper and the CPU architecture helper.
  fs.mkdirSync(path.join(buildDir, "lib"), { recursive: true });
  for (const lib of PREFLIGHT_BUILD_LIBS) {
    fs.copyFileSync(path.join(__dirname, "..", "build", "lib", lib), path.join(buildDir, "lib", lib));
  }
  // check_script_tests reads the flaky quarantine through this module; the fixture carries it like the real tree.
  fs.mkdirSync(path.join(verifyDir, "lib"), { recursive: true });
  for (const lib of PREFLIGHT_VERIFY_LIBS) {
    fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(verifyDir, "lib", lib));
  }
  fs.mkdirSync(path.join(root, "build-volume"), { recursive: true });
  if (fs.existsSync(checksPath)) {
    const preflightDir = path.dirname(checksPath);
    fs.mkdirSync(path.join(verifyDir, "preflight"), { recursive: true });
    // Copy every domain file, so a new checks-*.sh split does not silently
    // leave the fixture without a function the doctor sources. Not their tests: the doctor's script-test check
    // would run them in this worktree (they passed only while NODE_TEST_CONTEXT leaked in and skipped them).
    for (const file of fs.readdirSync(preflightDir).filter((name) => !name.endsWith(".test.js"))) {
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
  writeExecutable(path.join(verifyDir, "privacy-code-scan.js"), "process.exit(0)\n");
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
    env: sealedEnv({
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
    }),
  });
}

function readPayload(fixture) {
  return JSON.parse(fs.readFileSync(path.join(fixture.root, "preflight.json"), "utf8"));
}

function writeFunctionsFixture(fixture, pkg, firebase, { installed = true } = {}) {
  fs.mkdirSync(path.join(fixture.worktree, "functions"), { recursive: true });
  if (installed) writeInstalledFunctionsDeps(path.join(fixture.worktree, "functions", "node_modules"));
  fs.writeFileSync(path.join(fixture.worktree, "functions", "package.json"), JSON.stringify(pkg));
  fs.writeFileSync(path.join(fixture.worktree, "firebase.json"), JSON.stringify(firebase));
}

// What functions_deps_installed (scripts/build/lib/functions-deps.sh) accepts as an installed node_modules.
function writeInstalledFunctionsDeps(nodeModules) {
  fs.mkdirSync(path.join(nodeModules, "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(nodeModules, "firebase-admin", "package.json"), '{ "name": "firebase-admin" }\n');
  fs.writeFileSync(path.join(nodeModules, ".package-lock.json"), '{ "lockfileVersion": 3 }\n');
}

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
  return spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, ...extraEnv }) });
}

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

module.exports = {
  writeExecutable, makeFixture, runPreflight, readPayload, writeFunctionsFixture, writeInstalledFunctionsDeps, checksPath, checksScriptsPath,
  runScriptTests, writeFile, gitRepo, PREFLIGHT_BUILD_LIBS, PREFLIGHT_VERIFY_LIBS,
};
