const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "tf-deploy.sh");
const checkpointPath = path.join(__dirname, "../..", "parentodo-ios", "fastlane", "family_create_release_checkpoint.rb");
const cleanupPath = path.join(__dirname, "..", "build", "clean-derived-data.sh");
const source = fs.readFileSync(scriptPath, "utf8");
const localBuildPath = path.join(__dirname, "..", "build", "local-build.sh");
const localBuildSource = fs.readFileSync(localBuildPath, "utf8");
const rulesTestConfigPath = path.join(__dirname, "../..", "firebase.rules-test.json");
const rulesTestConfig = JSON.parse(fs.readFileSync(rulesTestConfigPath, "utf8"));
const gates = ["strict_lint", "architecture", "local_build", "app_build"];

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: "utf8", ...options });
  assert.equal(result.status, 0, `${command} ${args.join(" ")}\n${result.stderr}`);
  return result.stdout;
}

function sha256(file) {
  return crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
}

function writeMode(file, content, mode = 0o600) {
  fs.writeFileSync(file, content, { mode });
  fs.chmodSync(file, mode);
}

function writeJson(file, value, mode = 0o600) {
  writeMode(file, `${JSON.stringify(value)}\n`, mode);
}

function createFixture() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "tf-deploy-release-gate-"));
  const repo = path.join(tmp, "repo");
  const evidencePath = path.join(tmp, "evidence");
  const scripts = path.join(repo, "scripts");
  const buildDir = path.join(scripts, "build");
  const releaseDir = path.join(scripts, "release");
  const fastlane = path.join(repo, "parentodo-ios", "fastlane");
  const projectYml = path.join(repo, "parentodo-ios", "project.yml");
  const bin = path.join(tmp, "bin");
  const cleanupGlobal = path.join(tmp, "cleanup-global");
  const cleanupArchives = path.join(tmp, "cleanup-archives");
  const cleanupWorktrees = path.join(tmp, "cleanup-worktrees");

  fs.mkdirSync(buildDir, { recursive: true });
  fs.mkdirSync(releaseDir, { recursive: true });
  fs.mkdirSync(fastlane, { recursive: true });
  fs.mkdirSync(bin, { recursive: true });
  fs.mkdirSync(evidencePath, { mode: 0o700 });
  fs.mkdirSync(cleanupGlobal);
  fs.mkdirSync(cleanupArchives);
  fs.mkdirSync(cleanupWorktrees);
  fs.chmodSync(evidencePath, 0o700);
  const evidence = fs.realpathSync(evidencePath);
  fs.copyFileSync(scriptPath, path.join(releaseDir, "tf-deploy.sh"));
  fs.copyFileSync(checkpointPath, path.join(fastlane, "family_create_release_checkpoint.rb"));
  fs.copyFileSync(cleanupPath, path.join(buildDir, "clean-derived-data.sh"));
  fs.copyFileSync(path.join(__dirname, "..", "build", "build-paths.sh"), path.join(buildDir, "build-paths.sh"));
  fs.chmodSync(path.join(buildDir, "build-paths.sh"), 0o755);
  fs.chmodSync(path.join(releaseDir, "tf-deploy.sh"), 0o755);
  fs.chmodSync(path.join(buildDir, "clean-derived-data.sh"), 0o755);
  writeMode(projectYml, "name: Parentodo\n", 0o644);
  writeMode(path.join(repo, "parentodo-ios", "Gemfile"), "gem \"fastlane\"\n", 0o644);
  writeMode(path.join(repo, "parentodo-ios", "Gemfile.lock"), "PLATFORMS\n  arm64-darwin-24\n", 0o644);
  writeMode(
    path.join(releaseDir, "release-verify.sh"),
    "#!/bin/sh\nprintf 'release-verify\\n' >> \"$CALL_LOG.verifier\"\nexit 1\n",
    0o755,
  );
  writeMode(path.join(repo, ".gitignore"), "parentodo-ios/build/\n", 0o644);

  run("git", ["init", "-q"], { cwd: repo });
  run("git", ["config", "user.email", "test@example.com"], { cwd: repo });
  run("git", ["config", "user.name", "Test"], { cwd: repo });
  run("git", ["checkout", "-qb", "dev/build"], { cwd: repo });
  run("git", ["add", "."], { cwd: repo });
  run("git", ["commit", "-qm", "initial"], { cwd: repo });
  const sha = run("git", ["rev-parse", "HEAD"], { cwd: repo }).trim();

  for (const gate of gates) {
    const log = path.join(evidence, `${gate}.log`);
    writeMode(log, `${gate} verification output\n`);
    const receipt = {
      schema_version: 1,
      gate,
      status: "passed",
      expected_release_sha: sha,
      started_at_sha: sha,
      completed_at_sha: sha,
      command: ["/bin/true"],
      artifact_path: log,
      artifact_sha256: sha256(log),
      started_at_utc: "2026-07-13T12:00:00.000000Z",
      completed_at_utc: "2026-07-13T12:00:01.000000Z",
    };
    if (gate === "local_build") receipt.coverage_percent = 85;
    writeJson(path.join(evidence, `${gate}.receipt.json`), receipt);
  }

  run(
    "/usr/bin/ruby",
    [
      "-I",
      fastlane,
      "-r",
      "family_create_release_checkpoint",
      "-e",
      "FamilyCreateReleaseCheckpoint.prepare_gate!(repo_root: Dir.pwd, env: ENV)",
    ],
    {
      cwd: repo,
      env: {
        ...process.env,
        EXPECTED_RELEASE_SHA: sha,
        RELEASE_EVIDENCE_DIR: evidence,
      },
    },
  );

  writeMode(
    path.join(bin, "firebase"),
    `#!/bin/sh
printf 'firebase %s\\n' "$*" >> "$CALL_LOG"
if [ "\${MUTATE_AFTER_FUNCTIONS:-}" = "1" ] && [ "$*" = "deploy --only functions --project parentodo-4e4c6 --non-interactive" ]; then
  git commit --allow-empty -qm after-functions
fi
if [ "\${MUTATE_AFTER_RULES:-}" = "1" ] && [ "$*" = "deploy --only firestore:parentodo-dev --project parentodo-4e4c6 --non-interactive" ]; then
  git commit --allow-empty -qm after-rules
fi
`,
    0o755,
  );
  writeMode(
    path.join(bin, "bundle"),
    `#!/bin/sh
printf 'bundle %s\\n' "$*" >> "$CALL_LOG"
if [ -n "\${FASTLANE_LANE_STUB:-}" ]; then
  /usr/bin/ruby "$FASTLANE_LANE_STUB" "$FASTFILE" dev >> "$CALL_LOG" || exit $?
fi
if [ "\${BUNDLE_REWRITES_LOCK:-}" = "1" ]; then
  printf '  x86_64-darwin-25\\n' >> "\${BUNDLE_GEMFILE:-$PWD/Gemfile}.lock"
  git status --porcelain >> "$CALL_LOG.status-during-bundle"
fi
exit "\${BUNDLE_EXIT:-0}"
`,
    0o755,
  );

  return {
    tmp,
    repo,
    evidence,
    bin,
    sha,
    projectYml,
    cleanupGlobal,
    cleanupArchives,
    cleanupWorktrees,
  };
}

function disposeFixture(fixture) {
  fs.rmSync(fixture.tmp, { recursive: true, force: true });
}

function runDeploy(fixture, extraEnv = {}) {
  const callLog = path.join(fixture.tmp, "calls.log");
  fs.writeFileSync(callLog, "");
  const verifierLog = `${callLog}.verifier`;
  fs.writeFileSync(verifierLog, "");
  const result = spawnSync("bash", [path.join(fixture.repo, "scripts", "release", "tf-deploy.sh")], {
    cwd: fixture.repo,
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: `${fixture.bin}:${process.env.PATH}`,
      CALL_LOG: callLog,
      EXPECTED_RELEASE_SHA: fixture.sha,
      RELEASE_EVIDENCE_DIR: fixture.evidence,
      CLEAN_DERIVED_DATA_DIR: fixture.cleanupGlobal,
      CLEAN_ARCHIVES_DIR: fixture.cleanupArchives,
      CLEAN_WORKTREE_DERIVED_DATA_ROOT: fixture.cleanupWorktrees,
      ...extraEnv,
    },
  });
  return {
    result,
    calls: fs.readFileSync(callLog, "utf8").trim().split("\n").filter(Boolean),
    verifierCalls: fs.readFileSync(verifierLog, "utf8"),
  };
}

function runDeployArgs(fixture, args, extraEnv = {}) {
  const callLog = path.join(fixture.tmp, "calls.log");
  fs.writeFileSync(callLog, "");
  fs.writeFileSync(callLog + ".verifier", "");
  const result = spawnSync("bash", [path.join(fixture.repo, "scripts", "release", "tf-deploy.sh"), ...args], {
    cwd: fixture.repo,
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: fixture.bin + ":" + process.env.PATH,
      CALL_LOG: callLog,
      EXPECTED_RELEASE_SHA: fixture.sha,
      RELEASE_EVIDENCE_DIR: fixture.evidence,
      CLEAN_DERIVED_DATA_DIR: fixture.cleanupGlobal,
      CLEAN_ARCHIVES_DIR: fixture.cleanupArchives,
      CLEAN_WORKTREE_DERIVED_DATA_ROOT: fixture.cleanupWorktrees,
      ...extraEnv,
    },
  });
  return {
    result,
    calls: fs.readFileSync(callLog, "utf8").trim().split("\n").filter(Boolean),
    verifierCalls: fs.readFileSync(callLog + ".verifier", "utf8"),
  };
}

// The real Fastfile runs under fastlane-lane-stub.rb, with every fastlane action stubbed and the real privacy check.
// executable: the fixture the archived Parentodo.app runs, "no-app" for an archive with no app, or null for no archive.
const fastfilePath = path.join(__dirname, "../..", "parentodo-ios", "fastlane", "Fastfile");
const laneStub = path.join(__dirname, "fastlane-lane-stub.rb");
const privacyBinaries = path.join(__dirname, "..", "verify", "fixtures", "privacy-binaries");
const UPLOAD = /upload-symbols|upload_to_testflight/;

function laneEnv(tmp, executable) {
  const home = path.join(tmp, "home");
  const uploader = path.join(home, "Library/Developer/Xcode/DerivedData/Parentodo-stub/SourcePackages/checkouts/firebase-ios-sdk/Crashlytics/upload-symbols");
  fs.mkdirSync(path.dirname(uploader), { recursive: true });
  fs.writeFileSync(uploader, "");
  const archive = executable === null ? "" : path.join(tmp, "Parentodo.xcarchive");
  if (archive) fs.mkdirSync(path.join(archive, "Products", "Applications"), { recursive: true });
  if (archive && executable !== "no-app") {
    const app = path.join(archive, "Products", "Applications", "Parentodo.app");
    fs.mkdirSync(app);
    fs.writeFileSync(path.join(app, "Info.plist"), '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict/></plist>\n');
    fs.copyFileSync(path.join(privacyBinaries, executable), path.join(app, "Parentodo"));
  }
  return { HOME: home, FASTLANE_LANE_STUB: laneStub, FASTFILE: fastfilePath, STUB_ARCHIVE: archive };
}

function runLane(lane, executable) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "fastlane-lane-"));
  try {
    const result = spawnSync("/usr/bin/ruby", [laneStub, fastfilePath, lane], { cwd: tmp, encoding: "utf8", env: { ...process.env, ...laneEnv(tmp, executable) } });
    return { result, calls: result.stdout.trim().split("\n") };
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

function assertCheckedBeforeUpload(calls, configuration) {
  const order = [
    calls.indexOf("fastlane build_ios_app " + configuration),
    calls.findIndex((c) => /^privacy-code-scan: \d+ Mach-O files? in the built app link and load no CoreLocation/.test(c)),
    calls.findIndex((c) => /^sh '\S+upload-symbols' /.test(c)),
    calls.indexOf("fastlane upload_to_testflight"),
  ];
  assert.ok(order.every((at, i) => at >= 0 && (i === 0 || at > order[i - 1])), "archive, privacy check, dSYM upload, TestFlight upload in order:\n" + calls.join("\n"));
}

function mutateJson(file, mutate) {
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  mutate(value);
  writeJson(file, value);
}

test("tf-deploy is manual and does not poll or mutate branches", () => {
  assert.doesNotMatch(source, /launchctl|git fetch|git pull|git reset|LAST_SUCCESS|poll/i);
  assert.match(source, /EXPECTED_BRANCH="dev\/build"/);
  assert.match(source, /git status --porcelain/);
  assert.match(source, /\/usr\/bin\/ruby -I "\$IOS_DIR\/fastlane"/);
});

test("tf-deploy validates before every remote phase without repeating local verification", () => {
  assert.doesNotMatch(source, /local-build\.sh|npm test|test:emulator|emulators:exec/);
  assert.equal((source.match(/validate_release_gate/g) ?? []).length, 5);
  const firstValidation = source.indexOf("validate_release_gate\nlog \"Using");
  const functionDeploy = source.indexOf("firebase deploy --only functions");
  const rulesDeploy = source.indexOf("firebase deploy --only firestore:parentodo-dev");
  const appDeploy = source.indexOf("bundle exec fastlane dev skip_tests:true");
  assert.ok(firstValidation >= 0);
  assert.ok(functionDeploy > firstValidation);
  assert.ok(rulesDeploy > functionDeploy);
  assert.ok(appDeploy > rulesDeploy);
});

test("tf-deploy prunes inactive worktree caches only after a successful upload", () => {
  const cleanup = source.indexOf('clean-derived-data.sh" --worktrees');
  const appDeploy = source.indexOf("bundle exec fastlane dev skip_tests:true");
  const completed = source.indexOf("Dev backend and app deployment completed");

  assert.ok(cleanup > appDeploy);
  assert.ok(completed > cleanup);
});

test("tf-deploy deploys only the dev Firebase and app targets", () => {
  assert.equal(rulesTestConfig.firestore.rules, "parentodo-ios/firestore.rules");
  assert.equal(rulesTestConfig.functions.source, "functions");
  assert.match(source, /PROJECT_ID="parentodo-4e4c6"/);
  assert.match(source, /firebase deploy --only functions --project "\$PROJECT_ID" --non-interactive/);
  assert.deepEqual(
    source.match(/^firebase deploy[^\n]*$/gm)?.filter((command) => command.includes("firestore")),
    ['firebase deploy --only firestore:parentodo-dev --project "$PROJECT_ID" --non-interactive'],
  );
  assert.match(source, /bundle exec fastlane dev skip_tests:true/);
  assert.doesNotMatch(source, /fastlane release/);
});

test("entry packet failures make zero remote calls", () => {
  const cases = {
    "detached HEAD": (fixture) => run("git", ["checkout", "--detach"], { cwd: fixture.repo }),
    "wrong branch": (fixture) => run("git", ["checkout", "-qb", "release-candidate"], { cwd: fixture.repo }),
    "tracked dirty tree": (fixture) => fs.appendFileSync(fixture.projectYml, "changed: true\n"),
    "untracked dirty tree": (fixture) => fs.writeFileSync(path.join(fixture.repo, "unexpected.txt"), "dirty\n"),
    "missing gate": (fixture) => fs.unlinkSync(path.join(fixture.evidence, "release-gate.json")),
    "malformed gate": (fixture) => writeMode(path.join(fixture.evidence, "release-gate.json"), "{bad json\n"),
    "unknown gate key": (fixture) => mutateJson(path.join(fixture.evidence, "release-gate.json"), (gate) => { gate.unexpected = true; }),
    "live HEAD mismatch": (fixture) => run("git", ["commit", "--allow-empty", "-qm", "different-head"], { cwd: fixture.repo }),
    "live project digest mismatch": (fixture) => mutateJson(path.join(fixture.evidence, "release-gate.json"), (gate) => { gate.project_yml_sha256 = "0".repeat(64); }),
    "manifest digest mismatch": (fixture) => mutateJson(path.join(fixture.evidence, "release-gate.json"), (gate) => { gate.verification_manifest_sha256 = "0".repeat(64); }),
    "receipt artifact mismatch": (fixture) => fs.appendFileSync(path.join(fixture.evidence, "strict_lint.log"), "tampered\n"),
  };

  for (const [name, mutate] of Object.entries(cases)) {
    const fixture = createFixture();
    try {
      mutate(fixture);
      const { result, calls } = runDeploy(fixture);
      assert.notEqual(result.status, 0, name);
      assert.deepEqual(calls, [], name);
    } finally {
      disposeFixture(fixture);
    }
  }
});

test("valid packet deploys Functions then parentodo-dev Rules then Fastlane", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeploy(fixture);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(calls, [
      "firebase deploy --only functions --project parentodo-4e4c6 --non-interactive",
      "firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6 --non-interactive",
      "bundle exec fastlane dev skip_tests:true",
    ]);
  } finally {
    disposeFixture(fixture);
  }
});

function writeLatestPointer(fixture) {
  const latest = path.join(fixture.tmp, "release-latest");
  fs.writeFileSync(latest, `${fixture.evidence}\n`);
  return latest;
}

test("tf-deploy reuses the receipts already sealed for HEAD", () => {
  const fixture = createFixture();
  try {
    const { result, calls, verifierCalls } = runDeploy(fixture, {
      RELEASE_EVIDENCE_DIR: "",
      LATEST_EVIDENCE_FILE: writeLatestPointer(fixture),
    });

    assert.equal(result.status, 0, result.stderr);
    assert.equal(verifierCalls, "", "must not re-run the local gate");
    assert.deepEqual(calls, [
      "firebase deploy --only functions --project parentodo-4e4c6 --non-interactive",
      "firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6 --non-interactive",
      "bundle exec fastlane dev skip_tests:true",
    ]);
  } finally {
    disposeFixture(fixture);
  }
});

test("tf-deploy re-creates the receipts when the latest ones belong to another commit", () => {
  const fixture = createFixture();
  try {
    const { result, calls, verifierCalls } = runDeploy(fixture, {
      RELEASE_EVIDENCE_DIR: "",
      LATEST_EVIDENCE_FILE: writeLatestPointer(fixture),
      EXPECTED_RELEASE_SHA: "1".repeat(40),
    });

    assert.notEqual(result.status, 0);
    assert.equal(verifierCalls, "release-verify\n");
    assert.deepEqual(calls, []);
  } finally {
    disposeFixture(fixture);
  }
});

test("mutation after Functions blocks Rules and Fastlane", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeploy(fixture, { MUTATE_AFTER_FUNCTIONS: "1" });
    assert.notEqual(result.status, 0);
    assert.deepEqual(calls, ["firebase deploy --only functions --project parentodo-4e4c6 --non-interactive"]);
  } finally {
    disposeFixture(fixture);
  }
});

test("mutation after Rules blocks Fastlane", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeploy(fixture, { MUTATE_AFTER_RULES: "1" });
    assert.notEqual(result.status, 0);
    assert.deepEqual(calls, [
      "firebase deploy --only functions --project parentodo-4e4c6 --non-interactive",
      "firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6 --non-interactive",
    ]);
  } finally {
    disposeFixture(fixture);
  }
});

test("bundler lockfile rewrites never reach the checkout during or after tf-deploy", () => {
  for (const bundleExit of ["0", "1"]) {
    const fixture = createFixture();
    try {
      const { result } = runDeploy(fixture, { BUNDLE_REWRITES_LOCK: "1", BUNDLE_EXIT: bundleExit });
      assert.equal(result.status === 0, bundleExit === "0", result.stderr);
      const statusDuringBundle = fs.readFileSync(path.join(fixture.tmp, "calls.log.status-during-bundle"), "utf8");
      assert.equal(statusDuringBundle, "", `tree seen by the fastlane lane, bundle exit ${bundleExit}`);
      assert.equal(run("git", ["status", "--porcelain"], { cwd: fixture.repo }), "", `tree after exit, bundle exit ${bundleExit}`);
    } finally {
      disposeFixture(fixture);
    }
  }
});

test("local-build remains deployment-free and tf-deploy remains valid bash", () => {
  assert.doesNotMatch(localBuildSource, /TestFlight|fastlane dev|fastlane release|--deploy/);
  const result = spawnSync("bash", ["-n", scriptPath], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
});

test("--app-only uploads the app and deploys no backend (the S-3 TestFlight-only order)", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeployArgs(fixture, ["--app-only"]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(calls.filter((c) => c.startsWith("firebase")), []);
    assert.equal(calls.filter((c) => c.startsWith("bundle exec fastlane dev")).length, 1);
  } finally {
    disposeFixture(fixture);
  }
});

test("--backend-only deploys Functions and parentodo-dev Rules and uploads no app", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeployArgs(fixture, ["--backend-only"]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(calls, [
      "firebase deploy --only functions --project parentodo-4e4c6 --non-interactive",
      "firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6 --non-interactive",
    ]);
  } finally {
    disposeFixture(fixture);
  }
});

test("--dry-run validates the release gate and calls no deploy tool", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeployArgs(fixture, ["--dry-run"]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(calls, []);
    assert.match(result.stdout, /dry-run: would run firebase deploy --only functions/);
    assert.match(result.stdout, /dry-run: would run bundle exec fastlane dev skip_tests:true/);
    assert.match(result.stdout, /Nothing was deployed/);
    assert.doesNotMatch(result.stdout, /Pruning inactive worktree DerivedData/);
  } finally {
    disposeFixture(fixture);
  }
});

test("--dry-run without receipts for HEAD starts no release-verify and deploys nothing", () => {
  const fixture = createFixture();
  try {
    const { result, calls, verifierCalls } = runDeployArgs(fixture, ["--dry-run"], { EXPECTED_RELEASE_SHA: "0".repeat(40) });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(calls, []);
    assert.equal(verifierCalls, "");
    assert.match(result.stdout, /a real run starts release-verify\.sh first/);
  } finally {
    disposeFixture(fixture);
  }
});

test("unknown options and an empty plan are refused before any check", () => {
  const fixture = createFixture();
  try {
    for (const args of [["--prod"], ["--app-only", "--backend-only"]]) {
      const { result, calls } = runDeployArgs(fixture, args);
      assert.equal(result.status, 2, args.join(" "));
      assert.match(result.stderr, /Fix: /);
      assert.deepEqual(calls, []);
    }
  } finally {
    disposeFixture(fixture);
  }
});

test("tf-deploy uploads the app only after the privacy check passes on the archived app", () => {
  const fixture = createFixture();
  try {
    const { result, calls } = runDeployArgs(fixture, ["--app-only"], laneEnv(fixture.tmp, "clean"));
    assert.equal(result.status, 0, result.stderr);
    assertCheckedBeforeUpload(calls, "Debug");
  } finally {
    disposeFixture(fixture);
  }
});

test("a privacy hit, an archive with no app, or no archive stops tf-deploy before any upload", () => {
  for (const [executable, evidence] of [
    ["loc-link.dylib", /otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/],
    ["no-app", /FAIL: no app binary at \S+Parentodo\.xcarchive\/Products\/Applications\/Parentodo\.app\/Parentodo/],
    [null, /the archive step left no archive/],
  ]) {
    const fixture = createFixture();
    try {
      const { result, calls } = runDeployArgs(fixture, ["--app-only"], laneEnv(fixture.tmp, executable));
      assert.notEqual(result.status, 0, String(executable));
      assert.match(result.stderr, evidence);
      assert.ok(calls.includes("fastlane build_ios_app Debug"), calls.join("\n"));
      assert.deepEqual(calls.filter((c) => UPLOAD.test(c)), [], String(executable));
      assert.doesNotMatch(result.stdout, /Pruning inactive worktree DerivedData|deployment completed/);
    } finally {
      disposeFixture(fixture);
    }
  }
});

test("the prod release lane checks the archived Release app before any upload", () => {
  const clean = runLane("release", "clean");
  assert.equal(clean.result.status, 0, clean.result.stderr);
  assertCheckedBeforeUpload(clean.calls, "Release");
  const hit = runLane("release", "loc-link.dylib");
  assert.notEqual(hit.result.status, 0);
  assert.match(hit.result.stderr, /otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/);
  assert.deepEqual(hit.calls.filter((c) => UPLOAD.test(c)), []);
});
