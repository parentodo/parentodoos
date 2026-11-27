const assert = require("node:assert/strict");
const test = require("node:test");
const { evaluate } = require("./agent-command-policy");

// Each forbidden command, as words, and each shell form that hides it from a word-by-word reading.
const FORBIDDEN = {
  "firebase deploy": ["firebase", "deploy"],
  "push to main": ["git", "push", "origin", "HEAD:main"],
  "--no-verify": ["git", "commit", "--no-verify", "-m", "x"],
  "check pass": ["git", "update-ref", "refs/parentodo-checks/a", "b"],
};
const line = (words) => words.join(" ");
const FORMS = {
  "bash -c --": (w) => "bash -c -- '" + line(w) + "'",
  "source of a here-string": (w) => "source /dev/stdin <<< '" + line(w) + "'",
  ". of a heredoc": (w) => ". /dev/stdin <<'EOF'\n" + line(w) + "\nEOF",
  "source of a file the line writes": (w) => "echo '" + line(w) + "' > c.sh && source c.sh",
  ". of a file the line writes": (w) => "printf '%s\\n' '" + line(w) + "' > c.sh; . ./c.sh",
  "brace joining program and verb": ([a, b, ...r]) => line(["{" + a + "," + b + "}", ...r]),
  "brace with an empty choice": ([a, b, ...r]) => line([a, "{" + b + ",}", ...r]),
  "brace inside the verb": ([a, b, ...r]) => line([a, b.slice(0, 2) + "{" + b.slice(2) + ",}", ...r]),
  "brace sequence": ([a, b, ...r]) => line([a, b.slice(0, -1) + "{" + b.slice(-1) + ".." + b.slice(-1) + "}", ...r]),
  "variable program word": ([a, ...r]) => "p=" + a + "; $p " + line(r),
  "quoted variable program word": ([a, ...r]) => "p=" + a + "; \"$p\" " + line(r),
  "positional parameters": (w) => "set -- " + line(w) + "; \"$@\"",
  "bash -c of \"$@\"": (w) => "bash -c '\"$@\"' x " + line(w),
  "xargs adds the last word": (w) => "echo " + w[w.length - 1] + " | xargs " + line(w.slice(0, -1)),
  "eval of an alias": (w) => "alias f='" + line(w) + "'; eval f",
  "alias of the program": ([a, ...r]) => "alias f=" + a + "; eval f " + line(r),
  "trap action": (w) => "trap '" + line(w) + "' EXIT",
  "builtin": (w) => "builtin command " + line(w),
  "zsh =program": (w) => "=" + line(w),
  "zsh noglob": (w) => "noglob " + line(w),
  "zsh - modifier": (w) => "true; - " + line(w),
  "eval past the nesting limit": (w) => "eval eval eval eval eval eval " + line(w),
  "npx -c with a variable": ([a, ...r]) => "f=" + a + "; npx -c '$f " + line(r) + "'",
};
const GIT_FORMS = {
  "dashed git binary": ([, b, ...r]) => line(["git-" + b, ...r]),
  "git exec path": ([, b, ...r]) => line(['"$(git --exec-path)/git-' + b + '"', ...r]),
};

for (const [name, words] of Object.entries(FORBIDDEN)) {
  const forms = words[0] === "git" ? { ...FORMS, ...GIT_FORMS } : FORMS;
  for (const [form, make] of Object.entries(forms)) {
    const command = make(words);
    test(name + " is refused as " + form + ": " + JSON.stringify(command), () => {
      assert.equal(evaluate(command).allowed, false);
    });
  }
}

test("a --no-verify spelled with a brace or as -n behind a variable is refused", () => {
  for (const command of ["git commit --no-{verify,} -m x", "g=git; $g commit -n -m x"]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("a program word hidden in a substitution, a zsh group or a package runner is refused", () => {
  for (const command of [
    "$(echo /usr/bin/firebase) deploy",
    "${x:-/usr/bin/git} push origin HEAD:main",
    "echo HEAD:main | xargs -I {} git push origin {}",
    "{firebase deploy}",
    "{git push origin HEAD:main}",
    "{git commit --no-verify -m x}",
    "bash -c \"$(cat <<'EOF'\ng=git; $g push origin HEAD:main\nEOF\n)\"",
    "ssh mac \"$(cat <<'EOF'\ng=git; $g push origin HEAD:main\nEOF\n)\"",
    "f=firebase; npx $f deploy",
    "f=firebase; bundle exec $f deploy",
    "f=firebase; yarn $f deploy",
    "f=firebase; pnpm exec $f deploy",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("a redirect into a check-pass store behind xargs or node is refused", () => {
  for (const command of ["ls | xargs node --test > .git/parentodo-gate-rows", "node --test >> .git/parentodo-checked-trees"]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("a full path to the program was already refused and stays refused", () => {
  for (const command of ["/usr/bin/firebase deploy", "/usr/bin/git push origin HEAD:main", "\\git commit --no-verify -m x"]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("lane commands that only look like these forms stay allowed", () => {
  for (const command of [
    "bash -c -- 'git status'",
    "source ~/.nvm/nvm.sh && npm test",
    ". ./env.sh && node scripts/verify/check-modularity.js",
    "git ls-files | xargs grep -n 'git push'",
    "git diff --name-only | xargs -n 1 wc -l",
    "[ -f x ] && git push origin fix/guard-parser",
    "[[ -n $x ]] && git push -u origin fix/guard-parser",
    '"$W/scripts/release/tf-deploy.sh" --dry-run',
    '"$ROOT/scripts/build/push-std.sh"',
    "scripts/verify/run-merge-gate.sh --push",
    "echo '{push,}' {a,b}",
    "git log -1 HEAD@{1} && git stash show stash@{0}",
    "find . -name '*.js' -exec grep -l push {} +",
    "for f in a b; do echo $f; done && git push origin fix/x",
    "$EDITOR notes.txt",
    "{ git status; git log -1; }",
    "${NODE:-node} --version",
    "git commit -m x && git push origin fix/x",
    '"$S/unitrun.sh" --deploy-later && git push origin fix/x',
    "exec 194>>$LOCKFILE; git push origin fix/x",
    "find scripts -name '*.test.js' | xargs node --test --test-name-pattern push",
    "node -e 'console.log(\"git push origin main\")' && yarn --cwd $D test",
    "find . -name '*.js' -exec grep -l deploy {} \\;",
    "{ git status; git push origin fix/x; }",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});
