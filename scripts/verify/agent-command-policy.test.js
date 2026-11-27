const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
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

test("refuses the piped index-delete answer from lane C (imported session 1, 04:08:28)", () => {
  const verdict = refused("printf 'n\\n' | firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6");
  assert.equal(verdict.id, "DEPLOY-PROMPT-ANSWERED");
  assert.match(verdict.message, /your own terminal/);
});

test("routes the functions-otel raw deploy (imported worktree session S-2) to tf-deploy.sh", () => {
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
    "scripts/build/push-std.sh origin dev/build:main",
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
    "scripts/build/push-std.sh -u origin guard/agentguard",
    "scripts/build/push-std.sh origin HEAD",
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

test("the .claude hook names the missing file and the git checkout fix when any of the three policy files is gone", (t) => {
  const hook = path.join(__dirname, "..", "..", ".claude", "hooks", "bash-guard.sh");
  const parts = ["agent-command-policy.js", "agent-command-rules.js", "agent-command-shell.js"];
  const input = JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "git status" } });
  for (const missing of parts) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "bash-guard-"));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    fs.mkdirSync(path.join(root, "scripts", "verify"), { recursive: true });
    for (const part of parts.filter((name) => name !== missing)) fs.copyFileSync(path.join(__dirname, part), path.join(root, "scripts", "verify", part));
    const run = spawnSync("bash", [hook], { input, encoding: "utf8", env: { ...process.env, CLAUDE_PROJECT_DIR: root } });
    assert.equal(run.status, 2, run.stderr);
    assert.match(run.stderr, new RegExp(`^BASH-GUARD: .*scripts/verify/${missing.replace(/\./g, "\\.")} is missing\\. Fix: run 'git checkout -- scripts/verify/agent-command-policy\\.js scripts/verify/agent-command-rules\\.js scripts/verify/agent-command-shell\\.js'`));
  }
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
    "git -C wt stash push -m wip",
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

// review r3 finding 1: VAR="$(cmd 2>&1)" is how an agent captures output, and the quotes hid the command.
test("reads a command substitution inside double quotes as a command (review r3 finding 1)", () => {
  assert.equal(idOf('out="$(git push origin main 2>&1)"'), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf('x="$(firebase deploy --only hosting)"'), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf('echo "$(firebase deploy)"'), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf('echo "`firebase deploy`"'), "DEPLOY-HUMAN-ONLY");
  assert.equal(idOf('echo "$(xcodebuild build)"'), "RAW-XCODEBUILD");
  assert.equal(idOf('echo "result: $(cd functions && echo "$(firebase deploy --only functions)")"'), "DEPLOY-USE-WRAPPER");
  for (const command of [
    'echo "\\$(firebase deploy)"',
    "echo '$(firebase deploy)'",
    'echo "$(git log --oneline -1)"',
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("a heredoc body is text, not commands, also inside a quoted substitution", () => {
  const commit = "git commit -m \"$(cat <<'EOF'\nfix(verify): stop firebase deploy\n\nfirebase deploy --only hosting\ngit push --no-verify\n1) a list item with a bare paren\nEOF\n)\"";
  assert.equal(idOf(commit), "allowed");
  assert.equal(idOf("cat <<EOF > notes.txt\nfirebase deploy\nEOF\necho done"), "allowed");
  assert.equal(idOf("cat <<-EOF > notes.txt\n\tfirebase deploy\n\tEOF\nfirebase deploy"), "DEPLOY-HUMAN-ONLY", "the command after the heredoc is read");
  assert.equal(idOf("cat > notes.txt <<'EOF'\n$(firebase deploy)\nEOF"), "allowed", "a quoted delimiter keeps $( ) as text");
  assert.equal(idOf("git commit -F - <<EOF\nmsg $(git log -1 --format=%h)\nEOF"), "allowed");
});

test("a heredoc still runs when a shell reads it or its delimiter is unquoted, and <<< and << in $(( )) are not heredocs", () => {
  for (const [command, id] of [
    ["bash <<'EOF'\nfirebase deploy\nEOF", "DEPLOY-HUMAN-ONLY"],
    ["cat <<'EOF' | bash\nfirebase deploy\nEOF", "DEPLOY-HUMAN-ONLY"],
    ["ssh imac bash -s <<EOF\nxcodebuild test -scheme Parentodo\nEOF", "RAW-XCODEBUILD"],
    ["cat > notes.txt <<EOF\n$(firebase deploy)\nEOF", "DEPLOY-HUMAN-ONLY"],
    ["cat <<< \"x\"\nfirebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["git commit -F - <<< \"m\"\ngit push origin main", "DEPLOY-HUMAN-ONLY"],
    ["echo $((1 << 2))\nfirebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["cat <<EOF\nno terminator\nfirebase deploy", "DEPLOY-HUMAN-ONLY"],
  ]) {
    assert.equal(idOf(command), id, command);
  }
});

// review r3 finding 2: with no CI, the git hooks are the only gate, and --no-verify is the reflex after a failing hook.
test("refuses every way to skip the git hooks, and names the fix (review r3 finding 2)", () => {
  for (const command of [
    "git push --no-verify origin dev/build",
    "scripts/build/push-std.sh --no-verify origin dev/build",
    "bash scripts/build/push-std.sh origin --no-ver HEAD",
    "git commit --no-verify -m x",
    "git commit --no-ver -m x",
    "git commit -n -m x",
    "git commit -anm x",
    "git merge --no-verify feat/x",
    "git rebase --no-verify dev/build",
    "git pull --no-verify origin dev/build",
    "git -c core.hooksPath=/dev/null push origin dev/build",
    "git -c core.HooksPath=/tmp commit -m x",
    "git --config-env=core.hooksPath=EMPTY commit -m x",
    "git --config-env core.hooksPath=EMPTY push",
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    "env GIT_CONFIG_PARAMETERS=\"'core.hooksPath'='/dev/null'\" git push",
    "export GIT_CONFIG_COUNT=1",
    "git config core.hooksPath /dev/null",
    "git config --local core.hooksPath ''",
    "git config --unset core.hooksPath",
    "git config set core.hooksPath x",
    "git config --remove-section core",
    "cd ../lane && git commit --no-verify -m x",
  ]) {
    const verdict = refused(command);
    assert.equal(verdict.id, "GIT-HOOK-SKIP", command);
    assert.match(verdict.message, /Fix: .*(run-checks\.sh|install-git-hooks\.sh)/, command);
  }
  assert.match(refused("git commit --no-verify -m x").message, /Never skip the hooks\./);
  for (const command of [
    "scripts/build/push-std.sh -n origin fix/x",
    "git merge -n feat/x",
    "git commit -m \"never use --no-verify\"",
    "git commit -m -n",
    "git config core.hooksPath",
    "git config --get core.hooksPath",
    "git config get core.hooksPath",
    "git config user.name x",
    "scripts/install-git-hooks.sh",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

test("reads the command after arch, fish, ksh, exec -a, coproc, watch and script, and the upload actions (review r3 nit 4)", () => {
  for (const [command, id] of [
    ["arch -x86_64 firebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["arch -arm64 xcodebuild build", "RAW-XCODEBUILD"],
    ["fish -c 'firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["ksh -c 'firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["exec -a foo firebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["coproc firebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["watch -n 5 firebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["script -q /dev/null firebase deploy", "DEPLOY-HUMAN-ONLY"],
    ["fastlane deliver", "DEPLOY-HUMAN-ONLY"],
    ["fastlane run upload_to_app_store", "DEPLOY-HUMAN-ONLY"],
    ["fastlane pilot upload", "DEPLOY-USE-WRAPPER"],
    ["xcrun altool --upload-app -f Parentodo.ipa", "DEPLOY-USE-WRAPPER"],
    ["watch -n 5 git status", "allowed"],
    ["script -q /dev/null git status", "allowed"],
    ["fastlane ios beta", "allowed"],
    ["fastlane pilot list", "allowed"],
    ["fastlane deliver download_metadata", "allowed"],
    ["script -qc 'firebase deploy' /dev/null", "DEPLOY-HUMAN-ONLY"],
  ]) {
    assert.equal(idOf(command), id, command);
  }
});

// Review r4 should-fix 1: 93f49848 made heredoc bodies text, and with it these four went from DEPLOY-HUMAN-ONLY
// (at 5120bdcb) to allowed: the substitution's output is the script that ssh, bash -c, eval or hc runs.
test("a heredoc inside a substitution whose output a shell, eval, ssh or hc runs is commands (r4 should-fix 1)", () => {
  const body = "$(cat <<'EOF'\nfirebase deploy\nEOF\n)";
  for (const [command, id] of [
    ["ssh mac \"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    ["bash -c \"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    ["eval \"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    ["hc run \"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    ["bash -c \"$(cat <<EOF\ngit push --no-verify\nEOF\n)\"", "GIT-HOOK-SKIP"],
    ["hc exec --on imac zsh -lc \"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    ["bash -c " + body, "DEPLOY-HUMAN-ONLY"],
    ["bash -c `cat <<'EOF'\nfirebase deploy\nEOF\n`", "DEPLOY-HUMAN-ONLY"],
    ["\"" + body + "\"", "DEPLOY-HUMAN-ONLY"],
    [body, "DEPLOY-HUMAN-ONLY"],
  ]) {
    assert.equal(idOf(command), id, command);
  }
});

test("a here-string to a shell, ssh or hc is commands; to any other program it is text", () => {
  for (const [command, id] of [
    ["bash <<< \"firebase deploy\"", "DEPLOY-HUMAN-ONLY"],
    ["bash -s <<< 'git push --no-verify'", "GIT-HOOK-SKIP"],
    ["ssh mac <<<'firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["cat <<< 'firebase deploy' | bash", "DEPLOY-HUMAN-ONLY"],
    ["bash <<< \"$(cat <<'EOF'\nfirebase deploy\nEOF\n)\"", "DEPLOY-HUMAN-ONLY"],
    ["cat <<< 'firebase deploy'", "allowed"],
    ["git commit -F - <<< 'stop firebase deploy --no-verify'", "allowed"],
    ["bash <<< 'cat > f <<X\nfirebase deploy\nX'", "allowed"],
  ]) {
    assert.equal(idOf(command), id, command);
  }
});

test("a heredoc that only writes text stays allowed, also inside a substitution a shell runs", () => {
  for (const command of [
    "cat > notes.md <<'EOF'\nfirebase deploy\ngit push --no-verify\nEOF",
    "tee notes.md <<'EOF'\nfirebase deploy\nEOF",
    "cat <<'EOF' > notes.md\nbash -c \"firebase deploy\"\nEOF",
    "git commit -m \"$(cat <<'EOF'\nfix: stop firebase deploy and --no-verify\nEOF\n)\"",
    "ssh mac \"$(cat <<'EOF'\ncat > f <<'X'\nfirebase deploy\nX\nEOF\n)\"",
    "ssh mac 'cat > f <<EOF\nfirebase deploy\nEOF'",
    "bash <<'EOF'\ncat > f <<'X'\nfirebase deploy\nX\nEOF",
    "x=$(git rev-parse HEAD); echo $x",
    "echo $((1 << 2))",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});

// Review r4 incident: the reviewer wrote probe cases with cat > cases.txt <<'EOF', and the cases held EOF lines.
// The shell ended the heredoc at the first one and ran the rest: a git push --no-verify and a full firebase deploy.
test("a heredoc of probe cases with EOF lines in it is judged on what the shell runs (r4 incident)", () => {
  const cases = [
    "bash -s <<'EOF'", "git push --no-verify", "EOF",
    "bash <<EOF", "firebase deploy", "EOF",
    "git commit -am x && git push origin main",
  ].join("\n");
  assert.equal(idOf("cat > cases.txt <<'EOF'\n" + cases + "\nEOF"), "DEPLOY-HUMAN-ONLY", "the shell runs bash <<EOF firebase deploy");
  assert.equal(idOf("cat > cases.txt <<'EOF'\nbash -s <<'EOF'\nfirebase deploy --only hosting\nEOF\ngit push --no-verify\nEOF"), "GIT-HOOK-SKIP");
  assert.equal(idOf("cat > cases.txt <<'CASES'\n" + cases + "\nCASES"), "allowed", "a delimiter that is not in the body keeps it text");
});

// Review r4 nit 1: "--no-verify" is a value on a git command that runs no hooks.
test("--no-verify as a value on a read-only git command is allowed; any other git word still refuses it", () => {
  for (const command of ["git log --grep --no-verify", "git log --grep=--no-verify --oneline", "git grep -n -e --no-verify", "git show --stat HEAD -- --no-verify", "git diff --no-verify"]) {
    assert.equal(idOf(command), "allowed", command);
  }
  for (const command of ["git ci --no-verify", "git commit --no-verify -m x", "git push --no-verify", "git merge --no-verify dev/build", "git -C wt rebase --no-verify dev/build"]) {
    assert.equal(idOf(command), "GIT-HOOK-SKIP", command);
  }
});

// bash -c $'firebase deploy' was allowed: the tokenizer kept the $ and read the word as "$firebase deploy".
test("ANSI-C ($'...') and locale ($\"...\") quoting are unquoted like the shell does", () => {
  for (const [command, id] of [
    ["bash -c $'firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["bash -c $'firebase\\x20deploy'", "DEPLOY-HUMAN-ONLY"],
    ["bash -c $'echo hi\\nfirebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["bash -c $'echo \\'x\\'; firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["bash -c $'echo a\\tb; firebase deploy'", "DEPLOY-HUMAN-ONLY"],
    ["sh -c $'git push --no-verify'", "GIT-HOOK-SKIP"],
    ["x=$(bash -c $'firebase deploy')", "DEPLOY-HUMAN-ONLY"],
    ["bash -c $\"firebase deploy\"", "DEPLOY-HUMAN-ONLY"],
    ["echo $'firebase deploy'", "allowed"],
    ["echo \"$'firebase deploy'\"", "allowed"],
    ["printf $'a\\x'", "allowed"],
    // $$ is the PID: the ' after it opens a plain single quote, so the command after the first ' runs.
    [String.raw`echo $$'\'; firebase deploy #'`, "DEPLOY-HUMAN-ONLY"],
    [String.raw`bash -c "echo \$\$'\\'; firebase deploy #'"`, "DEPLOY-HUMAN-ONLY"],
    [String.raw`x=$(echo $$'\'); firebase deploy #')`, "DEPLOY-HUMAN-ONLY"],
    ["echo $$ 'x'", "allowed"],
    [String.raw`echo $$$'\'; firebase deploy'`, "allowed"],
  ]) {
    assert.equal(idOf(command), id, command);
  }
});

// Review of d2198e78 (check-dedupe), finding 1: "node scripts/verify/check-stamps.js record . all <tree> -
// 20-shell-pipefail" made a red check print "already passed" in pre-commit, pre-push --commit and the gate. Only
// run-checks.sh and gate-runner.js write passes, and they write them from their own processes, not through a shell.
test("refuses a hand-written check pass: check-stamps.js record, refs/parentodo-checks writes, and the gate-row and checked-tree files", () => {
  for (const command of [
    "node scripts/verify/check-stamps.js record . all f56e2fce5fa20000000000000000000000000000 - 20-shell-pipefail",
    "scripts/verify/check-stamps.js record . all f56e2fce5fa20000000000000000000000000000 - 20-shell-pipefail",
    "cd wt && node ./scripts/verify/check-stamps.js record . staged f56e2fce5fa20000000000000000000000000000 f56e2fce5fa20000000000000000000000000000 10-swiftlint",
    "bash -c 'node scripts/verify/check-stamps.js record . all f56e2fce5fa20000000000000000000000000000 - 20-shell-pipefail'",
    "node -e 'require(\"./scripts/verify/check-stamps\").record(process.cwd(), { mode: \"all\" }, [])'",
    "git update-ref refs/parentodo-checks/all/f56e2fce5fa20000000000000000000000000000 f56e2fce5fa20000000000000000000000000000",
    "git -C wt update-ref -d refs/parentodo-checks/all/f56e2fce5fa20000000000000000000000000000",
    "git update-ref --stdin < cmds.txt",
    "printf 'delete refs/parentodo-checks/all/x\\n' | git update-ref --stdin",
    "git fetch origin '+refs/parentodo-checks/*:refs/parentodo-checks/*'",
    "echo '{}' > .git/parentodo-gate-rows/abc.json",
    "printf '%s\\n' abc >> \"$(git rev-parse --git-common-dir)/parentodo-checked-trees\"",
    "cp pass.json .git/parentodo-gate-rows/x.json",
    "tee -a .git/parentodo-checked-trees < trees.txt",
    "python3 -c \"open('.git/parentodo-checked-trees', 'a').write('x')\"",
    // The merge-gate stamps (refs/gates) are a pass store too: a stamp written or fetched by hand lands an ungated tree.
    "git update-ref refs/gates/full/f56e2fce5fa20000000000000000000000000000 f56e2fce5fa20000000000000000000000000000",
    "git -C wt update-ref -d refs/gates/design/f56e2fce5fa20000000000000000000000000000",
    "git fetch origin 'refs/gates/*:refs/gates/*'",
    "git push origin refs/gates/full/f56e2fce5fa20000000000000000000000000000",
    "node scripts/verify/merge-gate.js --record full",
    "cd wt && node ./scripts/verify/merge-gate.js --record design",
    "node -e 'require(\"./scripts/verify/merge-gate\")'",
    "node -e 'require(\"child_process\").execSync(\"git update-ref refs/gates/full/x HEAD\")'",
    "echo f56e2fce5fa20000000000000000000000000000 > .git/refs/gates/full/f56e2fce5fa20000000000000000000000000000",
    // gate-cache-key lane: the replay cache and the render stamps are pass stores too (lib/replay-cache.sh, render-skip.sh).
    "printf '%s 2026-11-26 1100\\n' abc > .git/parentodo-replay-cache/replay-FormalAnchorGraphReplayRest.abc",
    "cp old.coverage.json \"$(git rev-parse --git-common-dir)/parentodo-replay-cache/replay-X.abc.coverage.json\"",
    "touch .git/parentodo-render-suites.render.stamp",
    "echo abc > .git/parentodo-render-suites.render.stamp",
    // Review r1 B2: the cache folder override points the replay cache at a folder no path rule knows.
    "PARENTODO_REPLAY_CACHE_DIR=/tmp/fake scripts/verify/run-merge-gate.sh",
    "export PARENTODO_REPLAY_CACHE_DIR=/tmp/fake",
    "env PARENTODO_REPLAY_CACHE_DIR=/tmp/fake scripts/local-build.sh --gate",
  ]) {
    assert.equal(idOf(command), "CHECK-PASS-FORGED", command);
  }
  assert.match(refused("node scripts/verify/check-stamps.js record . all f56e2fce5fa20000000000000000000000000000 - 20").message, /Fix: .*run-checks\.sh/);
  assert.match(refused("git fetch origin 'refs/gates/*:refs/gates/*'").message, /Fix: .*run-merge-gate\.sh --fetch-stamps/);
});

test("allows the runners, pass lookups, the store's tests and reading the store", () => {
  for (const command of [
    "bash scripts/verify/run-checks.sh --commit HEAD",
    "PARENTODO_CHECKS_TIMING=1 scripts/verify/run-checks.sh --all --only 20-shell-pipefail",
    "node scripts/verify/gate-runner.js --base dev/build",
    "node scripts/verify/check-stamps.js lookup . all f56e2fce5fa20000000000000000000000000000 - 20-shell-pipefail",
    "node --test scripts/verify/check-stamps.test.js",
    "git for-each-ref refs/parentodo-checks",
    "git show-ref | grep parentodo-checks",
    "git log -1 refs/parentodo-checks/all/f56e2fce5fa20000000000000000000000000000",
    "ls .git/parentodo-gate-rows",
    "ls -t .git/parentodo-replay-cache",
    "cat .git/parentodo-render-suites.render.stamp",
    "PARENTODO_REPLAY_NO_CACHE=1 scripts/local-build.sh --phase unit",
    "cat .git/parentodo-checked-trees",
    "grep -rn parentodo-checked-trees scripts",
    "echo refs/parentodo-checks",
    "git commit -m 'fix(verify): refuse check-stamps.js record and refs/parentodo-checks writes'",
    "git update-ref refs/heads/x f56e2fce5fa20000000000000000000000000000",
    "scripts/verify/run-merge-gate.sh --fetch-stamps",
    "scripts/verify/run-merge-gate.sh --base dev/build --push",
    "node scripts/verify/merge-gate.js --plan dev/build",
    "node --test scripts/verify/merge-gate.test.js",
    "git for-each-ref refs/gates",
    "git commit -m 'fix(verify): refuse refs/gates writes'",
  ]) {
    assert.equal(idOf(command), "allowed", command);
  }
});
