"use strict";
// #117: the walk seeded only the push-range checks and run-checks.sh, so a scripts/tools file that a git hook or a
// .claude/settings.json hook command reaches went on no list and a lane push could skip the check it changes.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { pinProblems } = require("./pin-walk");

const PROBE = "scripts/verify/checks.d/46-probe.sh";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

function pinRepo(t, edits = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "pin-walk-seeds-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const files = {
    "scripts/verify/run-checks.sh": "#!/usr/bin/env bash\nset -euo pipefail\n",
    [PROBE]: "#!/usr/bin/env bash\n# run-checks: push-range\nset -euo pipefail\n",
    "scripts/tools/peek.js": "module.exports = 1;\n",
    "scripts/tools/peek.py": "print(1)\n",
    ...edits,
  };
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), text, { mode: 0o755 });
  }
  for (const args of [["init", "-q"], ["add", "-A"]]) assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  return root;
}
const HOOK = "scripts/build/git-hooks/pre-commit";
const HOOKS_DIR = 'hooks_dir="$(CDPATH= cd -- "${0%/*}" && pwd)"\n';
const settings = (command) => JSON.stringify({ hooks: { PreToolUse: [{ matcher: "Bash", hooks: [{ type: "command", command }] }] } });
const unlisted = (seed, rel, by) => seed + ": " + rel + " (named by " + by + ") is on no list";

test("a scripts/tools file that a git hook or a settings hook command reaches fails the pin test when it is on no list", (t) => {
  const cases = [
    ["a hook runs it", { [HOOK]: "#!/bin/bash -p\nnode scripts/tools/peek.js\n" }, unlisted(HOOK, "scripts/tools/peek.js", HOOK + ":2")],
    ["a lib the hook sources through its folder cds into scripts/tools", {
      "scripts/build/git-hooks/pre-push": "#!/bin/bash -p\n" + HOOKS_DIR + '. "$hooks_dir/../lib/hook-lib.sh"\n',
      "scripts/build/lib/hook-lib.sh": "(cd scripts/tools && node peek.js)\n",
    }, unlisted("scripts/build/git-hooks/pre-push", "scripts/tools/peek.js", "scripts/build/lib/hook-lib.sh")],
    ["a helper the hook runs joins the path from segments", {
      "scripts/build/git-hooks/post-merge": "#!/bin/bash -p\nnode scripts/verify/hook-helper.js\n",
      "scripts/verify/hook-helper.js": 'const path = require("node:path");\nrequire(path.join(__dirname, "..", "tools", "peek.js"));\n',
    }, unlisted("scripts/build/git-hooks/post-merge", "scripts/tools/peek.js", "scripts/verify/hook-helper.js")],
    ["a settings hook command runs it", { ".claude/settings.json": settings('node "$CLAUDE_PROJECT_DIR"/scripts/tools/peek.js') }, unlisted(".claude/settings.json", "scripts/tools/peek.js", ".claude/settings.json:1")],
    ["a script a settings hook command runs names a .py with a shell character after it", {
      ".claude/settings.json": settings('"$CLAUDE_PROJECT_DIR"/.claude/hooks/guard.sh'),
      ".claude/hooks/guard.sh": "#!/bin/bash\npython3 scripts/tools/peek.py>/dev/null\n",
    }, unlisted(".claude/settings.json", "scripts/tools/peek.py", ".claude/hooks/guard.sh")],
    ["a settings hook command quotes the whole path", { ".claude/settings.json": settings('node "$CLAUDE_PROJECT_DIR/scripts/tools/peek.js"') }, unlisted(".claude/settings.json", "scripts/tools/peek.js", ".claude/settings.json:1")],
    ["a settings statusLine command runs it", { ".claude/settings.json": JSON.stringify({ statusLine: { type: "command", command: "node scripts/tools/peek.js" } }) }, unlisted(".claude/settings.json", "scripts/tools/peek.js", ".claude/settings.json:1")],
    ["a hook uses ${0%/*} in the path itself", { "scripts/build/git-hooks/commit-msg": '#!/bin/bash -p\nnode "${0%/*}/../../tools/peek.js"\n' }, unlisted("scripts/build/git-hooks/commit-msg", "scripts/tools/peek.js", "scripts/build/git-hooks/commit-msg:2")],
    ["a hook folder set from dirname -- \"$0\" without outer quotes", {
      "scripts/build/git-hooks/pre-push": '#!/bin/bash -p\nhere=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)\nnode "$here/../../tools/peek.js"\n',
    }, unlisted("scripts/build/git-hooks/pre-push", "scripts/tools/peek.js", "scripts/build/git-hooks/pre-push:3")],
    ["the shell parser refuses a hook", { [HOOK]: "#!/bin/bash -p\npython3 scripts/tools/peek.py\nif\n" }, HOOK + ": " + HOOK + ":1"],
    ["a hook runs it with /bin/bash -p through its folder", { [HOOK]: "#!/bin/bash -p\n" + HOOKS_DIR + '/bin/bash -p "$hooks_dir/../../tools/peek.sh"\n', "scripts/tools/peek.sh": "true\n" }, unlisted(HOOK, "scripts/tools/peek.sh", HOOK + ":3")],
    ["a hook runs a helper with /bin/bash -p, and the helper runs it", {
      [HOOK]: "#!/bin/bash -p\n" + HOOKS_DIR + '/bin/bash -p "$hooks_dir/../../verify/helper.sh"\n',
      "scripts/verify/helper.sh": "node scripts/tools/peek.js\n",
    }, unlisted(HOOK, "scripts/tools/peek.js", "scripts/verify/helper.sh:1")],
    ["a hook runs it with /usr/bin/env node", { [HOOK]: "#!/bin/bash -p\n/usr/bin/env node scripts/tools/peek.js\n" }, unlisted(HOOK, "scripts/tools/peek.js", HOOK + ":2")],
    ["a hook runs it through a variable set from its folder", {
      "scripts/build/git-hooks/pre-push": "#!/bin/bash -p\n" + HOOKS_DIR + 'stamp_tool="$hooks_dir/../../tools/peek.js"\nnode "$stamp_tool" check\n',
    }, unlisted("scripts/build/git-hooks/pre-push", "scripts/tools/peek.js", "scripts/build/git-hooks/pre-push:4")],
    ["a settings problem names the line of the command in the file", {
      ".claude/settings.json": JSON.stringify({ permissions: { allow: [] }, statusLine: { type: "command", command: "node scripts/tools/peek.js" } }, null, 2),
    }, unlisted(".claude/settings.json", "scripts/tools/peek.js", ".claude/settings.json:7")],
    ["a hook site the walk cannot read", { [HOOK]: "#!/bin/bash -p\nnode \"$1\"\n" }, HOOK + ": " + HOOK + ":2 node \"$1\""],
    ["a hook runs a command the walk does not know", { [HOOK]: "#!/bin/bash -p\nlock_path \"$1\"\n" }, HOOK + ": " + HOOK + ":2 lock_path"],
    ["a dynamic line in a hook answers its own parser refusal", { [HOOK]: "#!/bin/bash -p\n# run-checks: dynamic " + HOOK + ":1 '' -> none\nif\n" }, HOOK + ": " + HOOK + ":1"],
    ["a malformed dynamic line in a hook", { [HOOK]: "#!/bin/bash -p\n# run-checks: dynamic nonsense\n" }, HOOK + ":2: a dynamic line reads"],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits)).some((p) => p.startsWith(expected))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("a test-side answer reads a hook site the walk cannot, its paths join the walk, and a stale one fails", (t) => {
  const repo = pinRepo(t, { [HOOK]: "#!/bin/bash -p\nnode \"$1\"\n" });
  assert.deepEqual(pinProblems(repo, { answers: [HOOK + ':2 "$1" -> none'] }), []);
  assert.ok(pinProblems(repo, { answers: [HOOK + ':2 "$1" -> scripts/tools/peek.js'] }).some((p) => p.startsWith(unlisted(HOOK, "scripts/tools/peek.js", HOOK + ":2"))));
  assert.ok(pinProblems(repo, { answers: [HOOK + ':2 "$1" -> none', HOOK + ':7 "$2" -> none'] }).some((p) => p.startsWith("answers[1]: the answer names " + HOOK + ':7 "$2", where no hook or settings walk finds such a site')));
});

test("a JUDGED entry of a hook must name a site that names a file it matches", (t) => {
  const repo = pinRepo(t, { [HOOK]: "#!/bin/bash -p\nnode scripts/tools/peek.js\n" });
  const judged = (via) => ({ judged: { [HOOK]: [{ re: /^scripts\/tools\//, why: "the probe", via: [via] }] } });
  assert.deepEqual(pinProblems(repo, judged(HOOK + ":2")), []);
  const data = pinRepo(t, { [HOOK]: "#!/bin/bash -p\nnode scripts/verify/gate.js\npython3 scripts/tools/peek.py\n", "scripts/verify/gate.js": 'const TOOLS = "scripts/tools/";\n' });
  assert.ok(pinProblems(data, judged("scripts/verify/gate.js#text")).some((p) => p.startsWith(unlisted(HOOK, "scripts/tools/peek.py", HOOK))), "an entry for another file's text covers a name in the hook's own text");
  assert.deepEqual(pinProblems(repo, judged(HOOK + ":9")), [
    unlisted(HOOK, "scripts/tools/peek.js", HOOK + ":2") + ". Fix: add it to HARNESS in scripts/verify/lib/changed-paths.js, to the runner list of the push-range check it changes, or a JUDGED entry with the reason when the naming site does not run it",
    HOOK + ": the JUDGED entry /^scripts\\/tools\\// names via " + HOOK + ":9, which names no file it matches in this walk",
  ]);
});

test("a hook passes when the scripts/tools file is on a push-range runner list, or a file it names is no scripts/tools file", (t) => {
  const runner = { [PROBE]: "#!/usr/bin/env bash\n# run-checks: push-range\n# run-checks: runner scripts/tools/peek.js\nset -euo pipefail\n" };
  const cases = [
    ["a hook runs a file on a runner list", { ...runner, [HOOK]: "#!/bin/bash -p\nnode scripts/tools/peek.js\n" }],
    ["a hook names other files in text only", { [HOOK]: "#!/bin/bash -p\nprintf 'Fix: run scripts/verify/peek-new.js\\n'\n" }],
    ["a settings hook command runs a script that names no scripts/tools file", {
      ".claude/settings.json": settings('"$CLAUDE_PROJECT_DIR"/.claude/hooks/guard.sh'),
      ".claude/hooks/guard.sh": "#!/bin/bash\ncat scripts/verify/peek-new.js\n",
    }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits))]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});
