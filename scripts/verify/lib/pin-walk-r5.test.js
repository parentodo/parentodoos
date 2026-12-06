"use strict";
// Review r5 of harness-scope: F1-F5 of the pin-walk attack. Each form was ALLOWED at 28806c79 and hid a file the
// walk cannot name. changed-paths.test.js holds the older classes and is at its line budget, so these sit here.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { pinProblems } = require("./pin-walk");

const PROBE = "scripts/verify/checks.d/46-probe.sh";
const PROBE_HEAD = "#!/usr/bin/env bash\n# run-checks: push-range\n# run-checks: runner scripts/verify/probe.js\n# run-checks: runner scripts/verify/lib/helper.sh\n";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

function pinRepo(t, edits = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "pin-walk-r5-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const files = {
    "scripts/verify/run-checks.sh": "#!/usr/bin/env bash\nset -euo pipefail\n",
    [PROBE]: PROBE_HEAD + 'set -euo pipefail\nnode "$(dirname "$0")/../probe.js"\nsource scripts/verify/lib/helper.sh\n',
    "scripts/verify/probe.js": '"use strict";\nconst path = require("node:path");\nconst { execFileSync, spawnSync } = require("node:child_process");\nconst n = "./peek-new";\n',
    "scripts/verify/lib/helper.sh": "probe_helper() { :; }\n",
    "scripts/verify/peek-new.js": "module.exports = 1;\n",
    "scripts/verify/peek-new.mjs": "export default 1;\n",
    "scripts/verify/peek-new.sh": "true\n",
    "functions/src/peek-new.js": "module.exports = 1;\n",
  };
  for (const [rel, text] of Object.entries({ ...files, ...edits })) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), typeof text === "function" ? text(files[rel]) : text, { mode: 0o755 });
  }
  for (const args of [["init", "-q"], ["add", "-A"]]) assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  return root;
}
const FUNCTIONS_JUDGED = { judged: { [PROBE]: [{ re: /^functions\/(src|test)\//, why: "the code the probe check tests" }] } };
const append = (line) => (text) => text + line + "\n";
const runner = (rel) => ({ [PROBE]: (text) => text.replace("set -euo pipefail\n", "# run-checks: runner " + rel + "\nset -euo pipefail\n") });
const listed = (rel, edits) => ({ ...runner(rel), ...edits });

// A split-quoted path keeps the text scan from catching the form for the walk's other reason.
test("F1-F5 of review r5: a run site that disagrees with the name or first line, a unicode escape in JS, git's program forms, a shebang's env -S options and $0 in a sourced helper fail the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const MSG = (rel, text) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " " + text);
  const GIT = "git git is git in a form that can run a file or code";
  const cases = [
    ["F1: bash of a .js that holds shell", listed("scripts/verify/peek.js", {
      [helper]: append("bash scripts/verify/peek.js"),
      "scripts/verify/peek.js": 'bash "scripts/verify/peek"-new.sh\n',
    }), MSG("scripts/verify/peek.js", "is run as a shell script but its name says JavaScript")],
    ["F1: a .js whose first line says bash", listed("scripts/verify/peek.js", {
      [helper]: append("scripts/verify/peek.js"),
      "scripts/verify/peek.js": '#!/bin/bash\nbash "scripts/verify/peek"-new.sh\n',
    }), MSG("scripts/verify/peek.js", "has a name that says JavaScript and a first line that says a shell script")],
    ["F1: a .sh whose first line says node, run by bash", listed("scripts/verify/peek.sh", {
      [helper]: append("bash scripts/verify/peek.sh"),
      "scripts/verify/peek.sh": '#!/usr/bin/env node\nbash "scripts/verify/peek"-new.sh\n',
    }), MSG("scripts/verify/peek.sh", "is run as a shell script but its first line says JavaScript")],
    ["F2: a unicode-escaped require", { [js]: append('\\u0072equire("./peek-new");') }, AT(js + ":5", "\\\\u \\\\u a \\\\u escape")],
    ["F3: git rebase --exec", { [helper]: append("git rebase --exec 'bash \"scripts/verify/peek\"-new.sh' HEAD~1") }, AT(helper + ":2", GIT)],
    ["F3: git rebase -ix", { [helper]: append("git rebase -ix 'bash \"scripts/verify/peek\"-new.sh' HEAD~1") }, AT(helper + ":2", GIT)],
    ["F3: git bisect run", { [helper]: append('git bisect run bash "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F3: git ls-remote --upload-pack", { [helper]: append('git ls-remote --upload-pack="scripts/verify/peek"-new.sh origin') }, AT(helper + ":2", GIT)],
    ["F3: git -c core.fsmonitor", { [helper]: append('git -c core.fsmonitor="scripts/verify/peek"-new.sh status') }, AT(helper + ":2", GIT)],
    ["F3: git -ccore.fsmonitor= in one word", { [helper]: append('git -ccore.fsmonitor="scripts/verify/peek"-new.sh status') }, AT(helper + ":2", GIT)],
    ["F3: git --config-env=core.fsmonitor=", { [helper]: append("git --config-env=core.fsmonitor=FS status") }, AT(helper + ":2", GIT)],
    ["F3: git config core.fsmonitor", { [helper]: append('git config core.fsmonitor "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F3: git config -f FILE core.fsmonitor", { [helper]: append('git config -f /tmp/pin-walk-r5.cfg core.fsmonitor "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F3: git config -fFILE core.fsmonitor", { [helper]: append('git config -f/tmp/pin-walk-r5.cfg core.fsmonitor "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F3: git config --file FILE core.fsmonitor", { [helper]: append('git config --file /tmp/pin-walk-r5.cfg core.fsmonitor "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F3: git config -t bool core.fsmonitor", { [helper]: append('git config -t bool core.fsmonitor "scripts/verify/peek"-new.sh') }, AT(helper + ":2", GIT)],
    ["F4: a shebang env -S node -r", listed("scripts/verify/peek-run", {
      [helper]: append("scripts/verify/peek-run"),
      "scripts/verify/peek-run": "#!/usr/bin/env -S node -r ./peek-mod.js\nconsole.log(1);\n",
      "peek-mod.js": "module.exports = 1;\n",
    }), new RegExp("^" + PROBE + ": peek-mod\\.js \\(named by scripts/verify/peek-run\\) is on no list")],
    ["F4: a shebang env -S bash -c", listed("scripts/verify/peek-run", {
      [helper]: append("scripts/verify/peek-run"),
      "scripts/verify/peek-run": "#!/usr/bin/env -S bash -c 'bash \"scripts/verify/peek\"-new.sh'\n",
    }), new RegExp("^" + PROBE + ": scripts/verify/peek-new\\.sh \\(named by scripts/verify/peek-run:1\\) is on no list")],
    ["F4: a shebang env node -r without -S", listed("scripts/verify/peek-run", {
      [helper]: append("scripts/verify/peek-run"),
      "scripts/verify/peek-run": "#!/usr/bin/env node -r ./peek-mod.js\nconsole.log(1);\n",
      "peek-mod.js": "module.exports = 1;\n",
    }), new RegExp("^" + PROBE + ": peek-mod\\.js \\(named by scripts/verify/peek-run\\) is on no list")],
    ["F5: $0 in a sourced helper hides behind a same-named file beside it", {
      [PROBE]: (text) => text.replace("set -euo pipefail\n", "# run-checks: runner scripts/verify/lib/peek-new.sh\nset -euo pipefail\n"),
      [helper]: append('bash "$(dirname "$0")/peek-new.sh"'),
      "scripts/verify/lib/peek-new.sh": "true\n",
      "scripts/verify/checks.d/peek-new.sh": "true\n",
    }, new RegExp("^" + PROBE + ": scripts/verify/checks\\.d/peek-new\\.sh \\(named by " + helper + ":2\\) is on no list")],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("F1-F5 of review r5: a .sh run by bash, a \\u escape inside a string or a comment, the ordinary git forms, a plain shebang and ${BASH_SOURCE[0]} in a sourced helper pass the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["F1: a .sh run by bash", listed("scripts/verify/peek-new.sh", { [helper]: append("bash scripts/verify/peek-new.sh") })],
    ["F2: a unicode escape inside a string and a comment", { [js]: append('console.log("\\u0072equire"); // \\u0065val') }],
    ["F3: git status, -c, rebase --continue, bisect start, config, fetch", { [helper]: append("git status >/dev/null\ngit -c user.name=x log -1 >/dev/null\ngit rebase --continue >/dev/null\ngit bisect start >/dev/null\ngit config user.name x\ngit fetch origin >/dev/null") }],
    ["F3: git config core.fsmonitor reads the value", { [helper]: append("git config core.fsmonitor >/dev/null") }],
    ["F3: git -c core.fsmonitor=false disables it", { [helper]: append("git -c core.fsmonitor=false status >/dev/null") }],
    ["F4: a plain env shebang", {
      [PROBE]: (text) => text.replace("set -euo pipefail\n", "# run-checks: runner scripts/verify/peek-run\n# run-checks: runner scripts/verify/peek-new.sh\nset -euo pipefail\n"),
      [helper]: append("scripts/verify/peek-run"),
      "scripts/verify/peek-run": "#!/usr/bin/env bash\nbash scripts/verify/peek-new.sh\n",
    }],
    ["F4: a bare env -S bash shebang", listed("scripts/verify/peek-run", {
      [helper]: append("scripts/verify/peek-run"),
      "scripts/verify/peek-run": "#!/usr/bin/env -S bash\ntrue\n",
    })],
    ["F5: ${BASH_SOURCE[0]} in a sourced helper keeps the helper's folder", listed("scripts/verify/lib/peek-new.sh", {
      [helper]: append('bash "$(dirname "${BASH_SOURCE[0]}")/peek-new.sh"'),
      "scripts/verify/lib/peek-new.sh": "true\n",
      "scripts/verify/checks.d/peek-new.sh": "true\n",
    })],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

// Issue #117: each form reached a scripts/tools file without the walk naming it, so the narrowed HARNESS rule could
// let a lane push skip a check that the merge gate then runs.
test("a check that reaches a scripts/tools file in the #117 forms names that file", (t) => {
  const js = "scripts/verify/probe.js";
  const tools = { "scripts/tools/x.js": "module.exports = 1;\n", "scripts/tools/calendar-oracle/calendar-oracle.py": "print(1)\n" };
  const NAMED = (rel) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by ");
  const cases = [
    ["a cd into scripts/tools and then a relative name", { [PROBE]: append('(cd "$root/scripts/tools" && node x.js)') }, "scripts/tools/x.js"],
    ["a path built from segments and required", { [js]: append('require(path.join(__dirname, "..", "tools", "x.js"));') }, "scripts/tools/x.js"],
    ["a path built from segments and kept", { [js]: append('const tool = path.join(__dirname, "..", "tools", "x.js");') }, "scripts/tools/x.js"],
    ["a path resolved from segments", { [js]: append("const tool = path.resolve(__dirname, '../tools/x.js');") }, "scripts/tools/x.js"],
    ["a subfolder named whole", { [PROBE]: append("export PYTHONPATH=scripts/tools/calendar-oracle") }, "scripts/tools/calendar-oracle/calendar-oracle.py"],
    ["a subfolder named whole with a trailing slash", { [PROBE]: append('export PYTHONPATH="$root/scripts/tools/calendar-oracle/"') }, "scripts/tools/calendar-oracle/calendar-oracle.py"],
    ["a non-.js name followed by a shell character", { [PROBE]: append("python3 scripts/tools/calendar-oracle/calendar-oracle.py>/dev/null") }, "scripts/tools/calendar-oracle/calendar-oracle.py"],
  ];
  const missed = cases.filter(([, edits, rel]) => !pinProblems(pinRepo(t, { ...tools, ...edits }), FUNCTIONS_JUDGED).some((p) => NAMED(rel).test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
  assert.deepEqual(pinProblems(pinRepo(t, { ...tools, [js]: append('const tool = path.join(__dirname, "..", "..", "..", "elsewhere");') }), FUNCTIONS_JUDGED), [], "a path outside the repo names nothing");
});
