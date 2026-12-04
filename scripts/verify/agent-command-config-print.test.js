const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy.js");

// A git config can hold a token (a url.*.insteadOf with a password, an http.extraHeader), so the guard refuses a command
// that prints whole config values. Each git form below printed a sentinel value with real git
// (r4-guard/git-print-probe.out); each --name-only form printed none.
const PRINTS = [
  "git config --list",
  "git config -l",
  "git config -zl",
  "git config --li",
  "git config --global --list",
  "git config -f ~/.gitconfig --list",
  "git -C ../lane config --list",
  "git config list",
  "git config list --global",
  "git config --list --show-origin",
  "git config --show-origin --list",
  "git config --no-name-only --list",
  "git config --name-only --no-name-only --list",
  "git config --get-regexp x",
  "git config --get-r x",
  "git config --null --get-regexp include",
  "git config --get-regexp '^filter\\.'",
  "git config --file .git/config --get-regexp .",
  "git config --get-regexp x --name-only",
  "git config get --regexp x",
  "git config get --all --regexp x",
  "git config get --show-names --regexp x",
  "git config --get-urlmatch http https://a.example/",
  "git config get --url=https://a.example/ http",
  "git var -l",
];
const FILE_READS = [
  "cat ~/.gitconfig",
  "cat $HOME/.gitconfig",
  'cat "$HOME/.gitconfig"',
  "cat ${HOME}/.gitconfig",
  "less ~/.config/git/config",
  "cat $XDG_CONFIG_HOME/git/config",
  "more .git/config",
  "cat .git/config",
  "cat .git//config",
  "head -50 ../lane/.git/config",
  "tail .git/worktrees/wt/config.worktree",
  "cat .git/worktrees/*/config.worktree",
  "cat .git/config.worktree",
  "cat /etc/gitconfig",
  "grep url .git/config",
  "grep -e url ~/.gitconfig",
  "rg token ~/.gitconfig",
  "awk 1 ~/.gitconfig",
  "sed -n p .git/config",
  "bat .git/config",
  "/bin/cat ~/.gitconfig",
  "cat < .git/config",
  "cat .git/conf*",
  "cat ~/.git*",
  "cat $HOME/.git*",
  "grep --regexp=url .git/config",
  "sed -ep .git/config",
  "bash -c 'cat ~/.gitconfig'",
  "git status && cat .git/config",
];

const notRefused = (commands) => commands.filter((command) => {
  const verdict = evaluate(command);
  return verdict.id !== "CONFIG-VALUES-PRINT" || !/Fix: use --name-only; read one key with git config --get <key> only when it holds no secret/.test(verdict.message);
});

test("refuses every git command that printed whole config values", () => {
  assert.deepEqual(notRefused(PRINTS), []);
});

test("refuses a print of a git config file: cat, less, more, head, tail, grep, awk, sed, bat and an input redirect", () => {
  assert.deepEqual(notRefused(FILE_READS), []);
});

test("the refusal says that a config can hold a token", () => {
  assert.match(evaluate("git config --list").message, /^CONFIG-VALUES-PRINT: .*config values.*token/);
});

test("key names only, one named key, and other reads stay allowed", () => {
  assert.deepEqual([
    "git config --name-only --list",
    "git config --list --name-only",
    "git config list --name-only",
    "git config --show-origin --name-only --list",
    "git config --name-o --list",
    "git config --name-only --get-regexp x",
    "git config get --regexp --name-only x",
    "git config --name-only --get-urlmatch http https://a.example/",
    "git config --get user.name",
    "git config get user.name",
    "git config --get-all remote.origin.fetch",
    "git config get --all x.k",
    "git config user.name",
    "git config core.hooksPath",
    "git var GIT_EDITOR",
    "git branch --list",
    "cp .git/config /tmp/config",
    "ls .git ~/.config/git",
    "grep -rn '.git/config' docs",
    "rg '~/.gitconfig' docs",
    "grep -n include .gitignore",
    "cat README.md",
    "cat *",
    "head -5 *.md",
    "echo .git/config",
  ].filter((command) => !evaluate(command).allowed), []);
});
