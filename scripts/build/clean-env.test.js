const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { entries, allowed, cleanEnv } = require("./lib/clean-env");
const { check } = require("../verify/check-gate-no-skip");

const root = path.join(__dirname, "..", "..");

const SEEN_ON_M4 = {
  "agent session": "__CF_USER_TEXT_ENCODING __CFBundleIdentifier AI_AGENT CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_EXECPATH CLAUDE_CODE_EXPERIMENTAL_CODE_MODE CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_SESSION_ID CLAUDE_EFFORT CLAUDE_PID CLAUDECODE COLORTERM COMMAND_MODE COREPACK_ENABLE_AUTO_PIN GIT_EDITOR HC_SCOPE HC_TERMINAL_ID HC_TERMINAL_SOCKET HOME LANG LaunchInstanceID LOGNAME NoDefaultCurrentDirectoryInExePath OSLogRateLimit PATH PWD SECURITYSESSIONID SHELL SHLVL SSH_AUTH_SOCK TERM TERM_PROGRAM TMPDIR USER XPC_SERVICE_NAME",
  "interactive login zsh": "_P9K_SSH_TTY ANDROID_AVD_HOME ANDROID_HOME BUN_INSTALL EDITOR FIGMA_TOKEN FIRECRAWL_API_KEY FPATH GITHUB_TOKEN GO11MODULE GRADLE_USER_HOME HOME HOMEBREW_CELLAR HOMEBREW_PREFIX HOMEBREW_REPOSITORY INFOPATH JAVA_HOME LANG LOGNAME OLDPWD OPENGATEWAY_API_KEY OPENROUTER_API_KEY P9K_SSH PATH PWD RBENV_SHELL SHELL SHLVL TERM TYPESAFE_API_KEY USER",
};

function loginNames() {
  if (!fs.existsSync("/bin/zsh")) return [];
  const env = { HOME: process.env.HOME, USER: process.env.USER, LOGNAME: process.env.USER, SHELL: "/bin/zsh", TERM: "dumb", PATH: "/usr/bin:/bin" };
  const r = spawnSync("/bin/zsh", ["-l", "-c", "/usr/bin/env -0"], { env, encoding: "utf8", timeout: 600000 });
  assert.equal(r.status, 0, "a login zsh failed to start");
  return r.stdout.split("\0").filter(Boolean).map((kv) => kv.slice(0, kv.indexOf("=")));
}

const read = (rel) => fs.readFileSync(path.join(root, rel), "utf8");
const gateFiles = () => check(root).files;
const everyScript = () => spawnSync("git", ["ls-files", "scripts"], { cwd: root, encoding: "utf8" }).stdout.split("\n")
  .filter((f) => f && !/(\.test\.js|\.fixture\.js|\.md|\.txt)$/.test(f) && fs.statSync(path.join(root, f), { throwIfNoEntry: false })?.isFile());
const word = (name) => new RegExp("(^|[^A-Za-z0-9_])" + name + "([^A-Za-z0-9_]|$)");
const documented = (name) => entries.some((e) => e.scope === "dropped" && e.name === name);

test("each line of clean-env.allow has a scope and a reason, names one variable at most once, and matches PARENTODO_ names exactly", () => {
  const names = entries.map((e) => e.name);
  assert.deepEqual(names.filter((n, i) => names.indexOf(n) !== i), []);
  for (const e of entries) if (e.name.startsWith("PARENTODO_")) assert.ok(!e.name.includes("*"), e.name + " matches by prefix");
  for (const name of ["MERGE_GATE", "BUILD_SLOT", "BASH_ENV", "NODE_OPTIONS", "PYTHONPATH", "RUBYOPT", "DEVELOPER_DIR", "GIT_DIR"]) assert.equal(allowed(name, "row"), false, name + " reaches a row");
});

test("every PARENTODO_ variable the gate closure reads has a line in clean-env.allow", () => {
  const missing = new Map();
  for (const file of gateFiles()) {
    const text = read(file);
    for (const m of text.matchAll(/\$\{?(PARENTODO_[A-Z0-9_]+)|process\.env\.(PARENTODO_[A-Z0-9_]+)|process\.env\[["'](PARENTODO_[A-Z0-9_]+)/g)) {
      const name = m[1] || m[2] || m[3];
      if (new RegExp("^\\s*(?:local\\s+|export\\s+|readonly\\s+)?" + name + "=", "m").test(text)) continue;
      if (!entries.some((e) => e.name === name)) missing.set(name, file);
    }
  }
  assert.deepEqual([...missing].map(([n, f]) => n + " (" + f + ")"), []);
});

test("a login env and the env of the agent session that starts gates lose nothing a row or a git hook reads", () => {
  const sets = { ...Object.fromEntries(Object.entries(SEEN_ON_M4).map(([k, v]) => [k, v.split(" ")])), "fresh login zsh": loginNames() };
  const closures = { row: gateFiles(), hook: everyScript() };
  const lost = [];
  for (const [scope, files] of Object.entries(closures)) {
    const texts = files.map((f) => [f, read(f)]);
    for (const [set, names] of Object.entries(sets)) {
      for (const name of names.filter((n) => n.length > 2)) {
        if (allowed(name, scope) || documented(name)) continue;
        const at = texts.find(([, text]) => word(name).test(text));
        if (at) lost.push(scope + ": " + name + " of the " + set + " env is read in " + at[0]);
      }
    }
  }
  assert.deepEqual(lost, []);
  for (const name of ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "TERM", "__CF_USER_TEXT_ENCODING"]) assert.equal(allowed(name, "row") && allowed(name, "hook"), true, name);
});

test("a variable a check tells the user to set on a git command reaches the git hooks", () => {
  const told = everyScript().flatMap((f) => [...read(f).matchAll(/\b(PARENTODO_[A-Z0-9_]+)=(?:<[^>]*>|\S*) git (?:commit|push|merge)\b/g)].map((m) => [m[1], f]));
  assert.ok(told.some(([name]) => name === "PARENTODO_FIGMA_NODE"), "check-pinned-test-values.js no longer names PARENTODO_FIGMA_NODE");
  for (const [name, file] of told) assert.equal(allowed(name, "hook"), true, file + " tells the user to set " + name + " on a git command, and the hooks drop it");
});

test("cleanEnv keeps git's own variables for a hook and drops them for a row", () => {
  const env = { PATH: "/bin", GIT_INDEX_FILE: "/x/index", GIT_DIR: "/x/.git", LC_ALL: "C", PYTHONPATH: "/x" };
  assert.deepEqual(cleanEnv(env, "hook"), { PATH: "/bin", GIT_INDEX_FILE: "/x/index", GIT_DIR: "/x/.git", LC_ALL: "C" });
  assert.deepEqual(cleanEnv(env, "row"), { PATH: "/bin", LC_ALL: "C" });
});
