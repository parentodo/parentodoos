const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "tf-deploy.sh");
const source = fs.readFileSync(scriptPath, "utf8");
const localBuildPath = path.join(__dirname, "local-build.sh");
const localBuildSource = fs.readFileSync(localBuildPath, "utf8");
const rulesTestConfigPath = path.join(__dirname, "..", "firebase.rules-test.json");
const rulesTestConfig = JSON.parse(fs.readFileSync(rulesTestConfigPath, "utf8"));

test("tf-deploy is manual and does not poll or mutate branches", () => {
  assert.doesNotMatch(source, /launchctl|git fetch|git pull|git reset|LAST_SUCCESS|poll/i);
  assert.match(source, /EXPECTED_BRANCH="dev\/build"/);
  assert.match(source, /git status --porcelain/);
});

test("tf-deploy verifies app and backend before deployment", () => {
  const appTests = source.indexOf('"$SCRIPT_DIR/local-build.sh"');
  const functionTests = source.indexOf("npm test");
  const emulatorTests = source.indexOf("npm --prefix functions run test:emulator");
  assert.match(source, /--config "\$REPO_DIR\/firebase\.rules-test\.json"/);
  assert.match(source, /FUNCTIONS_EMULATOR_HOST=127\.0\.0\.1:5001/);
  const functionDeploy = source.indexOf("firebase deploy --only functions");
  const rulesDeploy = source.indexOf("firebase deploy --only firestore:parentodo-dev");
  const appDeploy = source.indexOf("bundle exec fastlane dev skip_tests:true");
  assert.ok(appTests >= 0);
  assert.ok(functionTests > appTests);
  assert.ok(emulatorTests > functionTests);
  assert.ok(functionDeploy > emulatorTests);
  assert.ok(rulesDeploy > functionDeploy);
  assert.ok(appDeploy > rulesDeploy);
});

test("tf-deploy deploys dev Rules before the app", () => {
  assert.match(source, /firebase deploy --only firestore:parentodo-dev --project/);
});
test("tf-deploy uses the dev Firebase and app deployment targets", () => {
  assert.equal(rulesTestConfig.firestore.rules, "parentodo-ios/firestore.rules");
  assert.equal(rulesTestConfig.functions.source, "functions");

  assert.match(source, /PROJECT_ID="parentodo-4e4c6"/);
  assert.match(source, /firebase deploy --only functions --project "\$PROJECT_ID"/);
  assert.deepEqual(
    source.match(/^firebase deploy[^\n]*$/gm)?.filter((command) => command.includes("firestore")),
    ['firebase deploy --only firestore:parentodo-dev --project "$PROJECT_ID"'],
  );
  assert.match(source, /bundle exec fastlane dev skip_tests:true/);
  assert.doesNotMatch(source, /fastlane release/);

  const deployCommands = source.match(/^firebase deploy[^\n]*$/gm) ?? [];
  for (const command of deployCommands) {
    assert.match(command, /--only/);
    assert.match(command, /--project "\$PROJECT_ID"/);
  }
});

test("local-build has no TestFlight or deployment mode", () => {
  assert.doesNotMatch(localBuildSource, /TestFlight|fastlane dev|fastlane release|--deploy/);
  const result = spawnSync("bash", ["-n", localBuildPath], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
});

test("tf-deploy remains valid bash", () => {
  const result = spawnSync("bash", ["-n", scriptPath], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
});
