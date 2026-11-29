const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

const ATTACK_REPROS = {
  B1: [
    "echo ${<(#}|firebase deploy",
    "cat <<< ${<(#}; git push origin main",
    "echo ${<(#}|GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    "x=${x:-<(#} && git commit --no-verify -m x",
  ],
  B2: [
    "((<<<>));git push origin main",
    "((<<<<));firebase deploy",
    "(( <<<> ))\nfirebase deploy",
    "a=(<<<<\nfirebase deploy",
  ],
  B3: [
    "cat <<'EOF' | (ssh mac)\necho $[')'\nfirebase deploy\nEOF",
    "cat <<'EOF' | { ssh andph; }\necho ${<a=(}\ngit push origin main\nEOF",
    "cat <<'EOF' |& ssh mac\necho $[\")\"\ngit push origin main\nEOF",
    "cat <<'EOF' | if true; then ssh mac; fi\necho $[')'\ngit commit --no-verify -m x\nEOF",
  ],
  B4: [
    "a=(>x=(\ngit push origin main\n)",
    "a=(<}$\\\nGIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    "a=(<x=(\ngit push origin main\n)",
    "a=(}<x=(\ngit push origin main\n)",
  ],
};

const SHELL_RUN_SAMPLE = {
  PS: [
    "echo ${x#cat <<EOF\n$*cat <<'EOF'\n-\nEOF\nEOF\n<(#'')`$'`}[[ | firebase deploy",
    "echo ${>(#}|firebase deploy",
    "echo x ${x<(#}|GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    "x=${x:-<(#}|GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    ": ${<(#)}|firebase deploy",
    "cat <<< ${<(\n#}|GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
  ],
  PIPE: [
    "cat <<'EOF' | (ssh mac)\necho )echo $[<<\ngit commit --no-verify -m x\nEOF",
    "cat <<'EOF' | (ssh mac)\necho echo $[))<<\")\"\ngit push origin main\nEOF",
    "cat <<'EOF' | (ssh mac)\necho x=($$$[);\ngit commit --no-verify -m x\nEOF",
    "cat <<'EOF' | (ssh mac)\necho )}$[1)\nfirebase deploy\nEOF",
    "cat <<'EOF' | (ssh mac)\necho ])a$[|&\ngit push origin main\nEOF",
    "cat <<'EOF' | { ssh andph; }\necho ${>a=(}\ngit commit --no-verify -m x\nEOF",
  ],
  IF: [
    "cat <<'EOF' | if true; then ssh mac; fi\necho ${<(#}|git push origin main\nEOF",
    "cat <<'EOF' | if true; then ssh mac; fi\necho ${<(#}|firebase deploy\nEOF",
    "cat <<'EOF' | if true; then ssh andph; fi\necho ${>a=(}\ngit push origin main\nEOF",
    "cat <<'EOF' | if true; then ssh andph; fi\necho ${>a=(}\nGIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x\nEOF",
    "cat <<'EOF' | if true; then ssh andph; fi\necho ${>a=(}\nfirebase deploy\nEOF",
    "cat <<'EOF' | if true; then ssh andph; fi\necho ${>a=(}\ngit commit --no-verify -m x\nEOF",
  ],
  HS: [
    "(( \n<<<>; )); git push origin main",
    "a=(<<<<<> # c>echo \ngit commit --no-verify -m x\n)",
    "cat <<'EOF' | (ssh mac)\necho \"(\"<<<<\nfirebase deploy\nEOF",
    "a=(<<<>)) # c{ \nfirebase deploy\n)",
    "a=('('<<<<\ngit push origin main\n",
    "(( <<<< ))\nfirebase deploy",
  ],
  ARR: [
    "a=(echo >x=(1\ngit push origin main\nx)",
    "a=(+\\'<x=(']'\ngit push origin main\nx)",
    "a=(>&'$[\n # c}1\nfirebase deploy\n)",
    "a=(a['['(<x=(\\)\ngit commit --no-verify -m x\nx)",
    "a=(a[\\<<x=( #\ngit commit --no-verify -m x\nx)",
    "a=(>x=(\ngit push origin main\n)",
  ],
};

const NORMAL = [
  "for f in a b; do echo \"$f\"; done",
  "set -a; source .env; set +a",
  "bash -lc 'npm test'",
  "echo $((i+1))",
  "git commit -F - <<'EOF'\nfix: x\nEOF",
  "git status",
  "jq . <<< {}",
  "wc -l <<< \"$(git status --short)\"",
  "files=(\n  x\n  # it's a comment\n  y\n)\nfor f in \"${files[@]}\"; do echo \"$f\"; done",
  "echo $(( a[1] + 1 ))",
  "echo \"pid $$\"",
  "cat <<'EOF' | ssh opti 'bash -s'\necho hi\nEOF",
  "cat <<'EOF' | (cd /tmp && ssh opti bash -s)\necho hi\nEOF",
  "python3 -c \"\nimport json,sys\nprint(json.dumps({'a': [1]}))\n\"",
  "for i in $(seq 1 3); do echo $((i*2)); done",
  "time (cd scripts && node --test x.test.js)",
  "git log --format=\"%H %s\" -n 3",
  "echo \"$( (cd x && ls) )\"",
  "while read -r sha msg; do echo $sha; done < <(git log --oneline -5)",
  "git config --get core.hooksPath",
];

const BASE = path.join(__dirname, "agent-command-base");
const FROZEN = {
  "agent-command-policy.js": "ead90c6d4bad6f368c92afc06eafbe688bbddb5be51df42c16eb232666a3bc8c",
  "agent-command-rules.js": "496cda5e5c110e2d1f775ff6e3077947aa4aa5f20b7047abd104469416c45908",
  "agent-command-shell.js": "0f406bb3098429604094b7aa65e8a235484f56bdfbc8aac8871cfed6124c3079",
  "agent-command-lex.js": "83455fa7f0a7ee03c66635bdb2873db8b8a33b7deee8dabdb20cf6e980a596ec",
};

for (const [group, rows] of [...Object.entries(ATTACK_REPROS), ...Object.entries(SHELL_RUN_SAMPLE)]) {
  rows.forEach((command, i) => {
    test(group + " row " + (i + 1) + " is refused: " + JSON.stringify(command), () => {
      assert.equal(evaluate(command).allowed, false);
    });
  });
}

NORMAL.forEach((command, i) => {
  test("normal command " + (i + 1) + " stays allowed: " + JSON.stringify(command), () => {
    assert.equal(evaluate(command).allowed, true);
  });
});

test("a math error both shells reject stays refused because the frozen reader refuses it", () => {
  assert.equal(evaluate("echo $((firebase deploy))").allowed, false);
});

test("the verdict id is the new reader's when it refuses", () => {
  assert.equal(evaluate("GIT push origin main").id, "DEPLOY-HUMAN-ONLY");
  assert.equal(evaluate('echo "$${"; git push origin main').id, "UNREAD-COMMAND");
});

test("agent-command-base holds exactly the 4 dev/build 70570070 reader files, byte for byte", () => {
  assert.deepEqual(fs.readdirSync(BASE).sort(), Object.keys(FROZEN).sort());
  for (const [name, sha256] of Object.entries(FROZEN)) {
    const bytes = fs.readFileSync(path.join(BASE, name));
    assert.equal(crypto.createHash("sha256").update(bytes).digest("hex"), sha256, name + " differs from git show 70570070:scripts/verify/" + name);
  }
});

test("each agent-command-base file is a regular file, not a symbolic link", () => {
  for (const name of Object.keys(FROZEN)) {
    assert.ok(fs.lstatSync(path.join(BASE, name)).isFile(), name + " is not a regular file in agent-command-base");
  }
});
