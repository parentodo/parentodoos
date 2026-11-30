const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { entries, allowed, cleanEnv } = require("./lib/clean-env");
const { check } = require("../verify/check-gate-no-skip");

const root = path.join(__dirname, "..", "..");

// Names only: the env of gate-runner.js for train G on the M4, 2026-11-27, started from an agent session.
const SEEN_ON_M4 = {
  "gate runner": "__CF_USER_TEXT_ENCODING __CFBundleIdentifier AI_AGENT CLAUDE_CODE_CHILD_NOTES_DIR CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_EXECPATH CLAUDE_CODE_EXPERIMENTAL_CODE_MODE CLAUDE_CODE_MESSAGING_SOCKET CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_SESSION_ID CLAUDE_EFFORT CLAUDE_PID CLAUDECODE COLORTERM COMMAND_MODE COREPACK_ENABLE_AUTO_PIN GIT_EDITOR HC_SCOPE HC_TERMINAL_ID HC_TERMINAL_SOCKET HOME LANG LaunchInstanceID LOGNAME NoDefaultCurrentDirectoryInExePath OLDPWD OSLogRateLimit PATH PWD SECURITYSESSIONID SHELL SHLVL SSH_AUTH_SOCK TERM TERM_PROGRAM TMPDIR USER XPC_SERVICE_NAME",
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
const documented = (name) => entries.some((e) => (e.scope === "dropped" || e.scope === "machine") && e.name === name);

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
  for (const name of ["USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "TERM", "__CF_USER_TEXT_ENCODING"]) assert.equal(allowed(name, "row") && allowed(name, "hook"), true, name);
  for (const scope of ["row", "hook"]) assert.ok(cleanEnv({}, scope).PATH && cleanEnv({}, scope).HOME, scope + " gets no PATH or HOME");
});

test("a variable a check tells the user to set on a git command reaches the git hooks", () => {
  const told = everyScript().flatMap((f) => [...read(f).matchAll(/\b(PARENTODO_[A-Z0-9_]+)=(?:<[^>]*>|\S*) git (?:commit|push|merge)\b/g)].map((m) => [m[1], f]));
  assert.ok(told.some(([name]) => name === "PARENTODO_FIGMA_NODE"), "check-pinned-test-values.js no longer names PARENTODO_FIGMA_NODE");
  for (const [name, file] of told) assert.equal(allowed(name, "hook"), true, file + " tells the user to set " + name + " on a git command, and the hooks drop it");
});

test("cleanEnv keeps git's own variables for a hook and drops them for a row", () => {
  const env = { GIT_INDEX_FILE: "/x/index", GIT_DIR: "/x/.git", LC_ALL: "C", PYTHONPATH: "/x" };
  assert.deepEqual(cleanEnv(env, "hook"), { GIT_INDEX_FILE: "/x/index", GIT_DIR: "/x/.git", LC_ALL: "C", ...cleanEnv({}, "hook") });
  assert.deepEqual(cleanEnv(env, "row"), { LC_ALL: "C", ...cleanEnv({}, "row") });
});

test("cleanEnv drops the git config of the caller for a hook and a locale name the table does not list for both", () => {
  const env = { GIT_DIR: "/x/.git", GIT_CONFIG_GLOBAL: "/x/g", GIT_CONFIG_SYSTEM: "/x/s", GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "core.fsmonitor", GIT_CONFIG_VALUE_0: "/x/m", GIT_CONFIG_PARAMETERS: "'core.fsmonitor=/x/m'", GIT_SSH_COMMAND: "/x/ssh", LC_HIDDEN: "postBuildScripts" };
  assert.deepEqual(cleanEnv(env, "hook"), { GIT_DIR: "/x/.git", ...cleanEnv({}, "hook") });
  assert.deepEqual(cleanEnv(env, "row"), cleanEnv({}, "row"));
});

test("cleanEnv drops every cloud credential name of the caller and sets the credential fence", () => {
  const credentials = {
    GOOGLE_APPLICATION_CREDENTIALS: "/x/adc.json", CLOUDSDK_CONFIG: "/x/gcloud", CLOUDSDK_AUTH_ACCESS_TOKEN_FILE: "/x/token", GOOGLE_CLOUD_PROJECT: "parentodo-4e4c6",
    GCLOUD_PROJECT: "parentodo-4e4c6", FIREBASE_TOKEN: "1//x", AWS_ACCESS_KEY_ID: "AKIA", AWS_SECRET_ACCESS_KEY: "s", GH_TOKEN: "ghp", GITHUB_TOKEN: "ghp", XDG_CONFIG_HOME: "/x/config",
    GIT_PUSH_TOKEN: "ghp", APP_STORE_CONNECT_API_KEY: "k", OPENAI_API_KEY: "k", google_application_credentials: "/x/adc.json",
  };
  for (const scope of ["row", "hook"]) {
    const got = cleanEnv(credentials, scope);
    assert.deepEqual(Object.keys(credentials).filter((name) => allowed(name, scope)), [], scope);
    assert.equal(got.GOOGLE_APPLICATION_CREDENTIALS, "/var/empty/no-credentials.json", scope);
    assert.equal(got.CLOUDSDK_CONFIG, "/var/empty", scope);
    assert.deepEqual(Object.keys(got).filter((name) => name in credentials && got[name] === credentials[name]), [], scope + " keeps a caller credential");
    assert.equal(fs.existsSync(got.GOOGLE_APPLICATION_CREDENTIALS), false, scope + ": the fence names a file");
    const xdg = scope === "hook" ? path.join(os.userInfo().homedir, ".config", "parentodo-no-cloud") : undefined;
    assert.equal(got.XDG_CONFIG_HOME, xdg, scope + ": firebase-tools takes its login from another folder");
  }
});

function bashCleanEnv(t, env, scope) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-clean-env-scope-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const f of ["clean-env.sh", "clean-env.allow"]) fs.copyFileSync(path.join(__dirname, "lib", f), path.join(dir, f));
  const probe = path.join(dir, "probe");
  fs.writeFileSync(probe, '#!/bin/bash -p\n. "${0%/*}/clean-env.sh"\nclean_env ' + scope + ' "$0" "$@"\n/usr/bin/env -0\n', { mode: 0o755 });
  const r = spawnSync(probe, [], { env, encoding: "utf8" });
  assert.equal(r.status, 0, scope + ": " + r.stdout + r.stderr);
  const seen = Object.fromEntries(r.stdout.split("\0").filter(Boolean).map((kv) => [kv.slice(0, kv.indexOf("=")), kv.slice(kv.indexOf("=") + 1)]));
  for (const name of ["PWD", "OLDPWD", "SHLVL", "_"]) delete seen[name];
  return seen;
}

const SCOPE_CALLER = {
  PARENTODO_CPU_ARCH: "arm64", PARENTODO_GATE_JOBS: "2", PARENTODO_CHECKS_TIMING: "1", GIT_DIR: "/x/.git", LANG: "C",
  GOOGLE_APPLICATION_CREDENTIALS: "/x/adc.json", CLOUDSDK_CONFIG: "/x/gcloud", XDG_CONFIG_HOME: "/x/config", PATH: "/x/bin:/usr/bin:/bin", HOME: "/x",
};
const SCOPE_KEEPS = {
  row: { PARENTODO_CPU_ARCH: "arm64", LANG: "C" },
  runner: { PARENTODO_CPU_ARCH: "arm64", PARENTODO_GATE_JOBS: "2", LANG: "C" },
};

test("the runner keeps the row names and its own and gets the Google fences but no XDG_CONFIG_HOME, in both readers", (t) => {
  for (const [scope, keeps] of Object.entries(SCOPE_KEEPS)) {
    const want = { ...keeps, GOOGLE_APPLICATION_CREDENTIALS: "/var/empty/no-credentials.json", CLOUDSDK_CONFIG: "/var/empty", PATH: cleanEnv({}, scope).PATH, HOME: os.userInfo().homedir };
    assert.deepEqual(cleanEnv(SCOPE_CALLER, scope), want, "clean-env.js, " + scope);
    assert.deepEqual(bashCleanEnv(t, SCOPE_CALLER, scope), want, "clean-env.sh, " + scope);
  }
});

test("PATH ends with the per-user tool folder under the passwd home, every folder absolute, the same in both readers", (t) => {
  const local = path.join(os.userInfo().homedir, ".local/bin");
  for (const scope of ["row", "hook", "runner"]) {
    const dirs = cleanEnv({}, scope).PATH.split(":");
    assert.equal(dirs.at(-1), local, scope + ": " + dirs.join(":"));
    assert.ok(dirs.every((dir) => path.isAbsolute(dir)), scope + ": " + dirs.join(":"));
  }
  assert.equal(bashCleanEnv(t, SCOPE_CALLER, "row").PATH, cleanEnv({}, "row").PATH, "clean-env.sh and clean-env.js build another PATH");
});

test("PATH and HOME of a row and a hook come from this Mac, whatever the caller sets", () => {
  for (const scope of ["row", "hook"]) {
    const got = cleanEnv({ PATH: "/fake/bin:/usr/bin:/bin", HOME: "/fake/home" }, scope);
    assert.equal(got.HOME, os.userInfo().homedir, scope);
    assert.equal(got.PATH, cleanEnv({}, scope).PATH, scope + ": PATH depends on the caller");
    assert.ok(got.PATH.split(":").every((dir) => path.isAbsolute(dir) && !dir.startsWith("/fake")), scope + ": " + got.PATH);
  }
});

test("the env names an attacker slips through are dropped in row, hook and runner; HOME is the passwd home; git's work tree and index reach a hook only", (t) => {
  const attack = { "BASH_FUNC_x%%": "() { :; }", SHELLOPTS: "xtrace", NODE_PATH: "/x/node", GIT_CONFIG: "/x/config", GIT_EXEC_PATH: "/x/git", DYLD_INSERT_LIBRARIES: "/x/lib.dylib", HOME: "/fake/home" };
  const gitOwn = { GIT_WORK_TREE: "/x/tree", GIT_INDEX_FILE: "/x/index" };
  for (const scope of ["row", "hook", "runner"]) {
    const got = cleanEnv({ ...attack, ...gitOwn }, scope);
    for (const name of Object.keys(attack).filter((n) => n !== "HOME")) assert.equal(name in got, false, scope + " passes " + name);
    assert.equal(got.HOME, os.userInfo().homedir, scope + ": HOME");
    for (const [name, value] of Object.entries(gitOwn)) assert.equal(got[name], scope === "hook" ? value : undefined, scope + ": " + name);
  }
  const viaBash = bashCleanEnv(t, { ...attack, ...gitOwn }, "row");
  assert.deepEqual(Object.keys(viaBash).filter((n) => n in attack && n !== "HOME" || n in gitOwn), [], "clean-env.sh row passes an attack name");
  assert.equal(viaBash.HOME, os.userInfo().homedir, "clean-env.sh row: HOME");
});

test("clean-env.js refuses a table whose fence value ends in /, since a link before that slash is followed", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-clean-env-slash-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const real = fs.readFileSync(path.join(__dirname, "lib", "clean-env.allow"), "utf8");
  const reshape = [(v) => v + "/", (v) => v + "/.", (v) => path.posix.dirname(v) + "/x/../" + path.posix.basename(v), (v) => path.posix.basename(v)];
  const got = reshape.map((change, i) => {
    const table = real.replace(/^(XDG_CONFIG_HOME\s+fence:\S+\s+)(\S+)/m, (_, head, value) => head + change(value));
    assert.notEqual(table, real, "clean-env.allow has no XDG_CONFIG_HOME fence line");
    const at = path.join(dir, String(i));
    fs.mkdirSync(at);
    fs.copyFileSync(path.join(__dirname, "lib", "clean-env.js"), path.join(at, "clean-env.js"));
    fs.writeFileSync(path.join(at, "clean-env.allow"), table);
    try {
      require(path.join(at, "clean-env.js"));
      return [change("~/v"), "read"];
    } catch (e) {
      return [change("~/v"), /clean-env\.allow:\d+: a fence value is a normalized absolute path, with no \., \.\. or \/ at the end/.test(e.message) ? "refused" : e.message];
    }
  });
  assert.deepEqual(got, reshape.map((change) => [change("~/v"), "refused"]));
});
