const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy.js");

// These keys make git run a command (filter drivers, diff textconv, fsmonitor), read another attribute file
// (core.attributesFile, attr.tree), or rewrite or hide checked-out files, so the clean-tree checks would judge bytes the
// commit does not hold. Each value is one sample of a key class.
const TRUST_KEYS = [
  "filter.rw.smudge", "filter.rw.clean", "filter.rw.process", "filter.rw.required", "filter..smudge", "Filter.RW.Smudge",
  "core.fsmonitor", "CORE.fsMonitor", "core.attributesFile", "core.ATTRIBUTESFILE",
  "attr.tree", "Attr.Tree", "diff.x.textconv", "diff..textconv", "DIFF.x.TextConv",
];
// An included config file can set core.hooksPath, so these keep dev/build's GIT-HOOK-SKIP refusal.
const INCLUDE_KEYS = ["include.path", "INCLUDE.Path", "includeIf.gitdir:/Volumes/.path", "includeif.onbranch:main.PATH"];
const WRITE_ROUTES = [
  (k) => "git config " + k + " v",
  (k) => "git config --add " + k + " v",
  (k) => "git config --unset " + k,
  (k) => "git config --unset-all " + k,
  (k) => "git config --replace-all " + k + " v",
  (k) => "git config set " + k + " v",
  (k) => "git config set --append " + k + " v",
  (k) => "git config unset " + k,
  (k) => "git config unset --all " + k,
  (k) => "git config --file .git/config " + k + " v",
  (k) => "git config -f .git/config " + k + " v",
  (k) => "git config --global " + k + " v",
  (k) => "git config --local " + k + " v",
  (k) => "git config --worktree " + k + " v",
  (k) => "git config --system --unset " + k,
  (k) => "git config " + k + " v --local",
  (k) => "git -c " + k + "=v status",
  (k) => "git -c " + k + "=v checkout -- scripts",
  (k) => "git --config-env=" + k + "=ENVV status",
  (k) => "git --config-env " + k + "=ENVV commit -m x",
  (k) => "git clone -c " + k + "=v src dst",
  (k) => "git clone --config " + k + "=v src dst",
  (k) => "git clone --config=" + k + "=v src dst",
  (k) => "cd ../lane && git config " + k + " v",
];
const TRUST_SECTIONS = ["filter", "filter.rw", "Filter.rw", "diff.x", "attr"];
const INCLUDE_SECTIONS = ["include", "Include", "include.x", "includeIf.gitdir:/x/", "includeif"];
const SECTION_ROUTES = [
  (s) => "git config --remove-section " + s,
  (s) => "git config remove-section " + s,
  (s) => "git config --rename-section " + s + " x.y",
  (s) => "git config --rename-section x.y " + s,
  (s) => "git config rename-section x.y " + s,
  (s) => "git config --global --rename-section " + s + " x.y",
];

// Every command whose verdict is not an id refusal with a Fix line, so a red run names them all.
function notRefused(commands, id = "GIT-CONFIG-TRUST") {
  return commands.filter((command) => {
    const verdict = evaluate(command);
    return verdict.id !== id || !/Fix: /.test(verdict.message) || (id === "GIT-HOOK-SKIP" && !/the git hooks/.test(verdict.message));
  });
}
const notHookSkip = (commands) => notRefused(commands, "GIT-HOOK-SKIP");

test("refuses every git config write of a filter driver command, and names the fix", () => {
  assert.deepEqual(notRefused(TRUST_KEYS.filter((key) => /^filter\./i.test(key)).flatMap((key) => WRITE_ROUTES.map((route) => route(key)))), []);
});

test("refuses a git config write of every trust key, by each git config form, -c, --config-env and clone -c", () => {
  assert.deepEqual(notRefused(TRUST_KEYS.flatMap((key) => WRITE_ROUTES.map((route) => route(key)))), []);
});

test("an include key or section keeps its GIT-HOOK-SKIP refusal on every route", () => {
  assert.deepEqual(notHookSkip(INCLUDE_KEYS.flatMap((key) => WRITE_ROUTES.map((route) => route(key)))), []);
  assert.deepEqual(notHookSkip(INCLUDE_SECTIONS.flatMap((section) => SECTION_ROUTES.map((route) => route(section)))), []);
});

test("refuses renaming or removing a section that holds a trust key", () => {
  assert.deepEqual(notRefused(TRUST_SECTIONS.flatMap((section) => SECTION_ROUTES.map((route) => route(section)))), []);
});

test("refuses the option spellings that hide the key from a positional reading", () => {
  assert.deepEqual(notRefused([
    "git --config-env=filter.a=b.smudge=X status",
    "git config --unset-a filter.rw.smudge",
    "git config --remove-sec filter.rw",
    "git config --rename-sec filter.rw x.y",
    "git config -t bool filter.rw.required true",
    "git clone -cfilter.rw.smudge=cat src dst",
    "git clone --conf=diff.x.textconv=cat src dst",
    "git clone -ccore.fsmonitor=/tmp/x src dst",
  ]), []);
  assert.deepEqual(notHookSkip([
    "git config --fil /tmp/x include.path /tmp/evil.cfg",
    "git --config-env=includeIf.onbranch:a=b.path=X status",
    "git clone -qc include.path=/tmp/evil.cfg src dst",
    "git clone -cinclude.path=/tmp/evil.cfg src dst",
    "git clone -cincludeIf.gitdir:/x/.path=/tmp/evil.cfg src dst",
  ]), []);
});

test("a read option given as another option's value, or after --, does not make a write a read", () => {
  assert.deepEqual(notRefused([
    "git config --comment --get filter.rw.smudge cat",
    "git config --default --list diff.x.textconv cat",
    "git config -zf --get core.fsmonitor /tmp/x",
    "git config -- attr.tree HEAD",
    "git config --add -- diff.x.textconv --get",
  ]), []);
  assert.deepEqual(notHookSkip([
    "git config --comm -l include.path /tmp/evil.cfg",
    "git config -f -l include.path /tmp/evil.cfg",
    "git config -- include.path /tmp/evil.cfg",
    "git config --add -- include.path --get",
    "git config -- include.path --get",
  ]), []);
});

test("refuses --attr-source and a config editor, which can set any key", () => {
  assert.deepEqual(notRefused([
    "git --attr-source HEAD status",
    "git --attr-source=4b825dc642cb6eb9a060e54bf8d69288fbee4904 status",
    "git config --edit",
    "git config -e --local",
    "git config edit --local",
    "GIT_EDITOR=true git config --edit",
  ]), []);
});

test("the refusal says why: these keys run a command, read another file, or hide checked-out bytes", () => {
  assert.match(evaluate("git config filter.rw.smudge cat").message,
    /^GIT-CONFIG-TRUST: .*run a command.*another config or attribute file.*rewrite or hide checked-out files.*\. Fix: /);
});

test("core.hooksPath keeps its GIT-HOOK-SKIP refusal on every route", () => {
  for (const command of [
    "git config core.hooksPath /dev/null",
    "git config --unset-a core.hooksPath",
    "git config -t bool core.hooksPath x",
    "git config --remove-section core",
    "git config --rename-sec core x.y",
    "git config --comm -l core.hooksPath /dev/null",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.id, "GIT-HOOK-SKIP", command);
    assert.match(verdict.message, /changing core\.hooksPath, or an include\.path or includeIf\.\*\.path that can set it, turns off the git hooks.*Fix: leave core\.hooksPath alone/, command);
  }
  for (const command of [
    "git -c core.hooksPath=/dev/null commit -m x",
    "git --config-env=core.hooksPath=X commit -m x",
    "git clone -c core.hooksPath=/dev/null src dst",
    "git clone --config=core.hooksPath=/dev/null src dst",
    "git clone -ccore.hooksPath=/dev/null src dst",
  ]) {
    assert.equal(evaluate(command).id, "GIT-HOOK-SKIP", command);
  }
});

test("a GIT_CONFIG_* assignment that sets a trust key stays refused", () => {
  for (const command of [
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=filter.rw.smudge GIT_CONFIG_VALUE_0=cat git checkout -- scripts",
    "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=include.path GIT_CONFIG_VALUE_0=/tmp/evil.cfg git commit -m x",
    "GIT_CONFIG_PARAMETERS=\"'core.fsmonitor'='/tmp/x'\" git status",
    "export GIT_CONFIG_KEY_0=diff.x.textconv",
    "env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=attr.tree GIT_CONFIG_VALUE_0=HEAD git status",
  ]) {
    assert.equal(evaluate(command).id, "GIT-HOOK-SKIP", command);
  }
});

test("refuses a GIT_ATTR_SOURCE assignment or export", () => {
  assert.deepEqual(notRefused([
    "GIT_ATTR_SOURCE=4b825dc642cb6eb9a060e54bf8d69288fbee4904 git commit -m x",
    "export GIT_ATTR_SOURCE=HEAD",
    "declare -x GIT_ATTR_SOURCE=HEAD",
    "GIT_ATTR_SOURCE+=HEAD git status",
    "GIT_ATTR_SOURCE=HEAD bash -c 'git status'",
    "env GIT_ATTR_SOURCE=HEAD scripts/review/review-receipt.sh record --self",
    "GIT_ATTR_SOURCE=HEAD node scripts/verify/gate-runner.js",
    "export GIT_ATTR_SOURCE",
    "read GIT_ATTR_SOURCE",
    ": ${GIT_ATTR_SOURCE:=HEAD}",
  ]), []);
});

const withPattern = (key) => ["git config --get " + key + " pattern", "git config --local --get-all " + key + " pattern"];

test("a read with a value pattern stays allowed", () => {
  assert.deepEqual(TRUST_KEYS.flatMap(withPattern).filter((command) => !evaluate(command).allowed), []);
});

test("a hook-skip key with a value pattern keeps dev/build's GIT-HOOK-SKIP refusal", () => {
  assert.deepEqual(notHookSkip([...INCLUDE_KEYS, "core.hooksPath"].flatMap(withPattern)), []);
});

test("reads and other keys stay allowed", () => {
  const refused = [
    ...[...TRUST_KEYS, ...INCLUDE_KEYS].flatMap((key) => [
      "git config --get " + key, "git config --get-all " + key, "git config get " + key, "git config " + key, "git config -t bool " + key,
    ]),
    "git config --get-regexp '^filter\\.'",
    "git config --null --get-regexp include",
    "git config --list --show-origin",
    "git config -l",
    "git config --get -- include.path",
    "git config --comment=x --get include.path",
    "git config -zl",
    "git config list --local",
    "git config user.name x",
    "git config --add remote.origin.fetch +refs/heads/x:refs/remotes/origin/x",
    "git -c color.ui=never status",
    "git --config-env=color.ui=COLOR status",
    "git clone -c color.ui=never src dst",
    "git clone src dst",
  ].filter((command) => !evaluate(command).allowed);
  assert.deepEqual(refused, []);
});

test("GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM and GIT_CONFIG name no config file but /dev/null or nothing", () => {
  assert.deepEqual(notRefused([
    "GIT_CONFIG_GLOBAL=/tmp/x git commit -m x",
    "GIT_CONFIG_SYSTEM=/tmp/x git status",
    "GIT_CONFIG=/tmp/x git status",
    "env GIT_CONFIG_GLOBAL=/tmp/x git commit -m x",
    "export GIT_CONFIG_GLOBAL=/tmp/x",
    "GIT_CONFIG_GLOBAL+=/dev/null git commit -m x",
    "GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=~/.evil git commit -m x",
    "export GIT_CONFIG_GLOBAL",
    "read GIT_CONFIG_SYSTEM",
    ": ${GIT_CONFIG_GLOBAL:=/tmp/x}",
  ]), []);
  const refused = [
    "GIT_CONFIG_GLOBAL=/dev/null git commit -m x",
    "GIT_CONFIG_GLOBAL= git status",
    "GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL=/dev/null git log",
    "env GIT_CONFIG_GLOBAL=/dev/null git status",
  ].filter((command) => !evaluate(command).allowed);
  assert.deepEqual(refused, []);
});
