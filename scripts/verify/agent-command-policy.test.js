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

test("reads the firebase subcommand after global flags that take a value (review r1 finding 2)", () => {
  for (const command of [
    "firebase --project parentodo-prod deploy --only firestore:rules",
    "firebase -P prod deploy",
    "firebase --config firebase.json --account a@b.c deploy",
    "firebase --project parentodo-4e4c6 firestore:delete --recursive /families",
    "firebase -P prod functions:delete transitionTodoStatus",
    "firebase --unknown-flag value deploy",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  assert.equal(idOf("firebase -P parentodo-4e4c6 deploy --only functions"), "DEPLOY-USE-WRAPPER");
  assert.equal(idOf("firebase --project parentodo-4e4c6 functions:log --only x"), "allowed");
  assert.equal(idOf("firebase -P parentodo-4e4c6 emulators:start --only auth,firestore"), "allowed");
});

test("checks a script run through a shell without -c (review r1 finding 3)", () => {
  for (const command of [
    "bash scripts/local-build.sh --deploy prod",
    "sh -x scripts/local-build.sh --deploy prod",
    "bash -o pipefail scripts/local-build.sh --deploy prod",
    "zsh -- scripts/local-build.sh --deploy prod",
    "bash scripts/tools/migrate-inclusive-window-end.js --apply",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  assert.equal(idOf("bash scripts/local-build.sh --deploy dev"), "DEPLOY-USE-WRAPPER");
  assert.equal(idOf("bash scripts/release/tf-deploy.sh --dry-run"), "allowed");
  assert.equal(idOf("bash -lc 'xcodebuild build'"), "RAW-XCODEBUILD");
  assert.equal(idOf("bash"), "allowed");
  assert.equal(idOf("bash -O extglob scripts/local-build.sh --deploy prod"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("npx -c 'firebase deploy'"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("npx -c 'eslint .'"), "allowed");
});

test("reads the git subcommand after -C, -c and --git-dir, and maps npx firebase-tools (review r1 finding 4)", () => {
  for (const command of [
    "git -C /Volumes/Build/Worktrees/x push origin main",
    "git -c core.hooksPath=/dev/null push origin HEAD:main",
    "git --git-dir=/x/.git --work-tree /x push origin prod/build",
    "git --no-pager -C wt push -f origin dev/build:main",
    "npx firebase-tools deploy --only hosting",
    "npx -y firebase-tools@latest deploy --only hosting",
    "npx --yes -p firebase-tools firebase deploy",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  for (const command of [
    "git -C wt commit -m \"push origin main\"",
    "git -C wt push -u origin guard/agentguard",
    "git -C wt log --oneline main",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("unwraps eval like sh -c (review r1 nit 7)", () => {
  assert.equal(idOf("eval \"xcodebuild build\""), "RAW-XCODEBUILD");
  assert.equal(idOf("eval firebase deploy"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("eval echo hi"), "allowed");
});

test("gcloud reads its command words, not the values of a log filter (review r1 nit 8)", () => {
  assert.equal(idOf("gcloud logging read \"textPayload:delete\" --limit 10"), "allowed");
  assert.equal(idOf("gcloud logging read 'textPayload:\"import failed\"' --project parentodo-4e4c6"), "allowed");
  for (const command of [
    "gcloud firestore databases delete --database=parentodo-dev",
    "gcloud --project parentodo-4e4c6 firestore databases delete --database=parentodo-dev",
    "gcloud firestore import gs://bucket/x",
    "gcloud firestore export gs://bucket/x",
    "gcloud firestore databases restore --source-backup=x",
    "gcloud functions delete transitionTodoStatus --region us-central1",
    "gcloud --quiet storage rm gs://bucket/x",
    "gcloud firestore bulk-delete --collection-ids=families",
    "gcloud projects remove-iam-policy-binding x --member=y --role=z",
    "gcloud storage rsync --delete-unmatched-destination-objects a gs://b",
    "gsutil -m rm -r gs://bucket/x",
    "gsutil -o Credentials:x=y rb gs://bucket",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
});

test("reads the command after shell keywords if, then, do, else, elif, while and ! (review r2 finding 2)", () => {
  for (const command of [
    "if [ -n \"$X\" ]; then firebase deploy --only hosting; fi",
    "for i in 1; do firebase deploy; done",
    "while true; do firebase deploy; done",
    "until false; do firebase deploy; done",
    "if [ -f x ]; then echo; else firebase deploy; fi",
    "if false; then :; elif firebase deploy; then :; fi",
    "! firebase deploy",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  assert.equal(idOf("if [ -f x ]; then xcodebuild build; fi"), "RAW-XCODEBUILD");
  assert.equal(idOf("if [ -f x ]; then echo ok; fi"), "allowed");
  assert.equal(idOf("for f in *.md; do grep -n firebase \"$f\"; done"), "allowed");
});

test("reads the fastlane lane after the platform word, as in parentodo-ios/fastlane/Fastfile (review r2 finding 2)", () => {
  assert.equal(idOf("fastlane ios dev"), "DEPLOY-USE-WRAPPER");
  assert.equal(idOf("cd parentodo-ios && bundle exec fastlane ios dev skip_tests:true"), "DEPLOY-USE-WRAPPER");
  assert.equal(idOf("fastlane ios release"), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf("fastlane ios test"), "allowed");
});

test("maps package runners to the binary they run (review r2 finding 2)", () => {
  for (const command of [
    "npm exec firebase deploy",
    "npm exec -- firebase deploy",
    "npm x firebase-tools deploy",
    "yarn firebase deploy",
    "yarn dlx firebase-tools deploy",
    "pnpm dlx firebase-tools@latest deploy",
    "pnpm exec firebase deploy",
    "bunx firebase-tools deploy",
    "bun x firebase-tools deploy",
    "node node_modules/.bin/firebase deploy",
    "./node_modules/.bin/firebase deploy",
    "npm exec --prefix functions firebase deploy",
    "pnpm --filter functions exec firebase deploy",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  for (const command of ["yarn install", "yarn", "yarn test", "npm install", "npm exec eslint .", "pnpm install", "npm run lint"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("unwraps hc exec|run and ssh to the command they run elsewhere (review r2 finding 2)", () => {
  for (const command of [
    "hc run --on opti firebase deploy",
    "hc exec --on opti firebase deploy",
    "hc exec --on opti --cwd ~/p --env A=1 --timeout 60 -- firebase deploy",
    "hc run --name w1 --bg --on imac 'firebase deploy --only hosting'",
    "ssh opti 'firebase deploy'",
    "ssh -p 22 -i ~/.ssh/k opti firebase deploy --only hosting",
    "ssh -t opti 'cd ~/p && firebase deploy'",
    "ssh opti -t 'firebase deploy'",
    "ssh opti -p 22 -o BatchMode=yes firebase deploy",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  assert.equal(idOf("ssh imac 'cd ~/p && xcodebuild test -scheme Parentodo'"), "RAW-XCODEBUILD");
  for (const command of ["ssh opti ls", "ssh opti", "hc run reviewer \"review src/x.rs\"", "hc exec --on opti git status"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("skips the values of wrapper flags: timeout -s, env -u and -S, xcrun --sdk, node -r (review r2 finding 2)", () => {
  for (const command of [
    "timeout -s KILL 10 firebase deploy",
    "timeout --signal KILL -k 5 10 firebase deploy",
    "env -u FOO firebase deploy",
    "env -S \"firebase deploy\"",
    "env -S'firebase deploy'",
    "sudo -u ci firebase deploy",
    "node -r ./x scripts/migrate-x.js --apply",
    "node --require ./x scripts/tools/delete-activity-collection.js --apply",
  ]) {
    assert.equal(idOf(command), "DEPLOY-HUMAN-ONLY", command);
  }
  assert.equal(idOf("xcrun --sdk iphoneos xcodebuild build"), "RAW-XCODEBUILD");
  assert.equal(idOf("caffeinate -t 600 xcodebuild build"), "RAW-XCODEBUILD");
  for (const command of ["timeout -s KILL 10 ls", "env -u FOO ls", "xcrun -f xcodebuild", "xcrun --sdk iphoneos --show-sdk-path", "node -e \"console.log(1)\"", "node --test scripts/tools/delete-activity-collection.test.js", "node --test --test-name-pattern xcodebuild scripts/verify/x.test.js", "node --test --test-reporter spec scripts/verify/x.test.js"]) {
    assert.equal(idOf(command), "allowed", command);
  }
});
