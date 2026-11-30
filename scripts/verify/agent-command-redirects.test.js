const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const FORBIDDEN = {
  "no-verify": "git commit --no-verify -m x",
  "no-verify short": "git commit -n -m x",
  "firebase deploy": "firebase deploy",
  "push to main": "git push origin HEAD:main",
  "xcodebuild test": "xcodebuild test -scheme P",
  "check-pass store write": "echo x > .git/parentodo-gate-rows",
  "update-ref checks": "git update-ref refs/parentodo-checks/a b",
};
const REDIRECTS = {
  "N>file": "2>/tmp/e",
  "N>>file": "2>>/tmp/e",
  "N>&M": "2>&1",
  "N<&M": "0<&3",
  "<file": "</tmp/i",
  "&>file": "&>/tmp/o",
  "&>>file": "&>>/tmp/o",
  ">|file": ">|/tmp/o",
  "<<<word": "<<<w",
  "<>file": "<>/tmp/f",
  "spaced > file": "> /tmp/o",
};
const ENVS = ["FOO=1", "FOO+=1", "a[1]=x", "FOO=1 BAR=2"];

function places(command, redirect) {
  const words = command.split(" ");
  return {
    "before the program": redirect + " " + command,
    "between program and verb": [words[0], redirect, ...words.slice(1)].join(" "),
    "after the last argument": command + " " + redirect,
  };
}
function heredocs(command) {
  return {
    "<<EOF heredoc": command + " <<EOF\nbody\nEOF",
    "<<-EOF heredoc": command + " <<-EOF\nbody\nEOF",
    "heredoc before the program": "<<EOF " + command + "\nbody\nEOF",
  };
}

for (const [name, command] of Object.entries(FORBIDDEN)) {
  const plain = evaluate(command);
  test(name + " is refused plain", () => assert.equal(plain.allowed, false));
  const cases = {};
  for (const [rname, redirect] of Object.entries(REDIRECTS)) {
    for (const [place, c] of Object.entries(places(command, redirect))) cases[rname + " " + place] = c;
  }
  Object.assign(cases, heredocs(command));
  for (const env of ENVS) {
    cases["env " + env] = env + " " + command;
    cases["env " + env + " and a redirect before"] = "2>/dev/null " + env + " " + command;
    cases["env " + env + " after a redirect, redirect after"] = env + " " + command + " 2>&1";
  }
  for (const [form, c] of Object.entries(cases)) {
    test(name + " keeps its refusal with " + form + ": " + JSON.stringify(c), () => {
      const got = evaluate(c);
      assert.equal(got.allowed, false);
      if (!name.startsWith("check-pass")) assert.equal(got.id, plain.id);
    });
  }
}

test("normal lane commands with the same redirects stay allowed", () => {
  for (const c of [
    "git status 2>&1 | tail",
    "node x.js >/tmp/o 2>&1",
    "cat <<EOF > file\nhello\nEOF",
    "exec 3>&1",
    "2>/dev/null git status",
    "FOO=1 node x.js 2>&1",
    "a[1]=x git log -1 </dev/null",
    "</dev/null git diff --stat",
    "&>/tmp/o git status",
    "git commit -m x 2>&1",
    "git fetch origin fix/x &>/dev/null",
  ]) assert.equal(evaluate(c).allowed, true, c);
});
