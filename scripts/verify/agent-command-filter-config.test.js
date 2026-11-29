const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy.js");

// A filter driver runs on checkout and on git status, so it can rewrite the checked-out judge scripts while git status
// calls the tree clean: the same trust as core.hooksPath.
test("refuses every git config write of a filter driver command, and names the fix", () => {
  for (const command of [
    "git config filter.rw.smudge 'sed s/a/b/'",
    "git config --local filter.rw.clean cat",
    "git config --global filter.lfs.process 'git-lfs filter-process'",
    "git config --add filter.rw.required true",
    "git config --unset filter.rw.smudge",
    "git config set filter.rw.Smudge cat",
    "git config --file .git/config filter.rw.clean cat",
    "git config rename-section old filter.rw",
    "git -c filter.rw.smudge=cat checkout -- scripts",
    "git -c Filter.rw.Clean=cat status",
    "git --config-env=filter.rw.process=CMD status",
    "cd ../lane && git config filter.rw.smudge cat",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.allowed, false, command);
    assert.match(verdict.message, /filter/, command);
    assert.match(verdict.message, /Fix: /, command);
  }
  for (const command of [
    "git config --get filter.lfs.smudge",
    "git config get filter.rw.clean",
    "git config --get-regexp '^filter\\.'",
    "git config filter.rw.clean",
    "git config user.name x",
    "git -c color.ui=never status",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});
