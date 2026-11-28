const assert = require("node:assert/strict");
const test = require("node:test");
const { makeEvaluator } = require("./agent-command-policy");

const LAUNCHES = {
  "claude": "claude -p x",
  "claude version suffix": "claude-2.1.332 -p x",
  "CLAUDE any case": "CLAUDE -p x",
  "codex": "codex exec x",
  "pi": "pi -p x",
  "opencode": "opencode run x",
  "gemini": "gemini -p x",
  "aider": "aider --message x",
  "cursor-agent": "cursor-agent -p x",
  "brief-run": "brief-run --on local --name x --brief b.md",
  "review-run": "review-run --on opti --name x --brief b.md",
  "opti-run": "opti-run x 81859ab8 -- node --test a.js",
  "hc run": "hc run --name x -- claude",
  "hc spawn": "hc spawn --on imac --name imac-x claude",
  "hc send": "hc send opti-x go",
  "hc keys": "hc keys opti-x Enter",
  "npx runner": "npx @anthropic-ai/claude-code -p x",
  "bunx runner": "bunx @anthropic-ai/claude-code -p x",
  "pnpm dlx runner": "pnpm dlx @anthropic-ai/claude-code -p x",
  "npm exec runner": "npm exec @openai/codex exec x",
};
const REDIRECTS = {
  "<file": "</dev/null",
  "< file": "< /dev/null",
  "N<file": "3</dev/null",
  "N>file": "2>/dev/null",
  ">file": ">/tmp/o",
  "> file": "> /tmp/o",
  ">>file": ">>/tmp/o",
  "&>file": "&>/tmp/o",
  "&>>file": "&>>/tmp/o",
  "N>&M": "2>&1",
  "N<&M": "0<&3",
  "<<<word": "<<<w",
  ">|file": ">|/tmp/o",
  "<>file": "<>/tmp/f",
  "N>file fd 3": "3>/tmp/o",
};

function places(command, redirect) {
  const words = command.split(" ");
  return {
    "before the program": redirect + " " + command,
    "between program and args": [words[0], redirect, ...words.slice(1)].join(" "),
    "after the last argument": command + " " + redirect,
  };
}
function heredocs(command) {
  return {
    "<<EOF heredoc before the program": "<<EOF " + command + "\nbody\nEOF",
    "<<EOF heredoc after the last argument": command + " <<EOF\nbody\nEOF",
  };
}

const unread = makeEvaluator("X");
const read = makeEvaluator(null);

for (const [name, command] of Object.entries(LAUNCHES)) {
  test(name + " plain is refused while unread", () => assert.equal(unread(command).id, "PLAYBOOK-NOT-READ"));
  test(name + " plain is allowed once read", () => assert.equal(read(command).allowed, true));
  const cases = {};
  for (const [rname, redirect] of Object.entries(REDIRECTS)) {
    for (const [place, c] of Object.entries(places(command, redirect))) cases[rname + " " + place] = c;
  }
  Object.assign(cases, heredocs(command));
  for (const [form, c] of Object.entries(cases)) {
    test(name + " with " + form + " is refused while unread: " + JSON.stringify(c), () => {
      const got = unread(c);
      assert.equal(got.allowed, false);
      assert.equal(got.id, "PLAYBOOK-NOT-READ");
    });
    test(name + " with " + form + " is allowed once read: " + JSON.stringify(c), () => assert.equal(read(c).allowed, true));
  }
}

for (const c of [
  "2>/dev/null git status",
  "</dev/null hc ls",
  "</dev/null hc list",
  "2>&1 hc capacity",
  "hc 2>/dev/null read x",
  "hc read x 2>&1",
  "&>/tmp/o cat claude-notes.md",
  "<<<w cat",
  ">/tmp/o echo claude",
  "3</dev/null ls opti-run-logs",
  "2>/dev/null cat brief-run.sh",
  "</dev/null git log --grep codex",
]) {
  test("non-launch command with a redirect is allowed while unread: " + JSON.stringify(c), () => assert.equal(unread(c).allowed, true));
}
