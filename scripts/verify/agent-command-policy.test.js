const assert = require("node:assert/strict");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { evaluate, runHook } = require("./agent-command-policy");

const refused = (command) => evaluate(command);
const idOf = (command) => (evaluate(command).allowed ? "allowed" : evaluate(command).id);

test("refuses the raw xcodebuild that the committed settings.json allowed (f3080ca7 era, line 12)", () => {
  const command = "xcodebuild -project Parentodo.xcodeproj -scheme Parentodo -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath /tmp/wt-phase10b-day2 build";
  const verdict = refused(command);
  assert.equal(verdict.id, "RAW-XCODEBUILD");
  assert.match(verdict.message, /Fix: .*scripts\/build\/xcodebuild-test\.sh/);
});

test("refuses raw xcodebuild hidden behind wrappers, env, cd and remote shells", () => {
  for (const command of [
    "cd parentodo-ios && xcodebuild test -scheme ParentodoUITests -only-testing:ParentodoUITests/UserFlowUITests",
    "~/.local/bin/buildslot xcodebuild build -scheme Parentodo",
    "FOO=1 caffeinate -i /usr/bin/xcodebuild -scheme Parentodo",
    "xcrun xcodebuild build-for-testing -scheme Parentodo",
    "hc exec --on imac /bin/zsh -lc 'cd ~/parentodoos && xcodebuild test -scheme Parentodo'",
    "bash -c \"xcodebuild -scheme Parentodo archive\"",
    "(cd parentodo-ios; xcodebuild -scheme Parentodo) | tee log",
  ]) {
    assert.equal(idOf(command), "RAW-XCODEBUILD", command);
  }
});

test("allows the wrappers and read-only xcodebuild queries", () => {
  for (const command of [
    "scripts/build/xcodebuild-test.sh check -only-testing:ParentodoUITests/UserFlowUITests/testSignupOnboardingGuideThenTodoLifecycle",
    "~/.local/bin/buildslot scripts/build/xcodebuild-test.sh test -derivedDataPath /tmp/dd -destination 'platform=iOS Simulator,id=X' -only-testing:ParentodoTests/A",
    "~/.local/bin/buildslot ./scripts/local-build.sh --phase unit",
    "scripts/build/xcodebuild-isolated.sh build -scheme Parentodo",
    "xcodebuild -version",
    "xcodebuild -list -project parentodo-ios/Parentodo.xcodeproj",
    "grep -n xcodebuild scripts/build/local-build.sh",
    "echo 'xcodebuild test is refused'",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("refuses the piped index-delete answer from lane C (mine-omo-1, 04:08:28)", () => {
  const verdict = refused("printf 'n\\n' | firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6");
  assert.equal(verdict.id, "DEPLOY-PROMPT-ANSWERED");
  assert.match(verdict.message, /your own terminal/);
});

test("routes the functions-otel raw deploy (mine-omo-wt S-2) to tf-deploy.sh", () => {
  const verdict = refused("firebase deploy --only functions:transitionTodoStatus --project parentodo-4e4c6");
  assert.equal(verdict.id, "DEPLOY-USE-WRAPPER");
  assert.match(verdict.message, /tf-deploy\.sh --backend-only/);
  assert.equal(idOf("cd functions && npx firebase deploy --only firestore:parentodo-dev"), "DEPLOY-USE-WRAPPER");
});

test("keeps production, deletions, index removal and migrations for the human", () => {
  for (const command of [
    "firebase deploy --project parentodo-4e4c6",
    "firebase deploy --only firestore:parentodo-prod",
    "firebase deploy --only 'firestore:(default)'",
    "firebase deploy --only hosting",
    "firebase deploy --only functions,firestore:parentodo-dev --force",
    "firebase firestore:delete --recursive /families",
    "firebase functions:delete transitionTodoStatus",
    "firebase firestore:databases:delete parentodo-dev",
    "cd parentodo-ios && bundle exec fastlane release",
    "fastlane prod",
    "./scripts/local-build.sh --deploy prod",
    "git push origin dev/build:main",
    "git push origin prod/build",
    "gcloud firestore databases delete --database=parentodo-dev",
    "gcloud firestore import gs://bucket/x",
    "gsutil rm -r gs://bucket/x",
    "node scripts/tools/migrate-inclusive-window-end.js --apply --project parentodo-4e4c6",
    "node scripts/tools/delete-activity-collection.js --apply",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
});

test("allows the low-risk deploy path and everyday commands", () => {
  for (const command of [
    "scripts/release/tf-deploy.sh",
    "scripts/release/tf-deploy.sh --app-only --dry-run",
    "scripts/release/release-verify.sh",
    "firebase emulators:start --only auth,firestore",
    "firebase use",
    "firebase functions:log --only transitionTodoStatus",
    "git push -u origin guard/agentguard",
    "git push origin HEAD",
    "node scripts/tools/backfill-guide-anchors.js --dry-run",
    "node scripts/tools/migrate-inclusive-window-end.js --apply --emulator",
    "node --test scripts/tools/delete-activity-collection.test.js",
    "cd parentodo-ios && bundle exec fastlane test",
    "gcloud functions logs read",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
  assert.equal(idOf("fastlane dev skip_tests:true"), "DEPLOY-USE-WRAPPER");
  assert.equal(idOf("./scripts/local-build.sh --deploy dev"), "DEPLOY-USE-WRAPPER");
});

test("the hook fails closed on a payload it cannot read", () => {
  assert.equal(runHook("not json").code, 2);
  assert.match(runHook("not json").stderr, /could not run/);
  assert.equal(runHook(JSON.stringify({ tool_name: "Bash", tool_input: {} })).code, 2);
  assert.equal(runHook(JSON.stringify({ tool_name: "Bash", tool_input: { command: "ls" } })).code, 0);
  const blocked = runHook(JSON.stringify({ tool_name: "Bash", tool_input: { command: "xcodebuild build" } }));
  assert.equal(blocked.code, 2);
  assert.match(blocked.stderr, /^RAW-XCODEBUILD: .*Fix: /);
});

test("the .claude hook script blocks through the real entry point and names no off switch", () => {
  const hook = path.join(__dirname, "..", "..", ".claude", "hooks", "bash-guard.sh");
  const run = (command) => spawnSync("bash", [hook], {
    input: JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command } }),
    encoding: "utf8",
    env: { ...process.env, CLAUDE_PROJECT_DIR: path.join(__dirname, "..", "..") },
  });
  const blocked = run("firebase deploy --only functions");
  assert.equal(blocked.status, 2, blocked.stderr);
  assert.match(blocked.stderr, /DEPLOY-USE-WRAPPER/);
  assert.doesNotMatch(blocked.stderr, /=off|disable this|skip this check/i);
  assert.equal(run("git status").status, 0);
  const noNode = spawnSync("/bin/bash", [hook], { input: "{}", encoding: "utf8", env: { PATH: "/nonexistent", CLAUDE_PROJECT_DIR: path.join(__dirname, "..", "..") } });
  assert.equal(noNode.status, 2);
  assert.match(noNode.stderr, /could not run/);
});
