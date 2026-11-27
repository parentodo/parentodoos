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

// Round 2: forms the pre-review attack found. KEY is the word a quote, a parameter default or a comment can hide.
const KEY = { "firebase deploy": 1, "push to main": 1, "--no-verify": 2, "check pass": 2 };
const quote = (text) => "'" + text.replace(/'/g, "'\\''") + "'";
const nest = (text, n) => (n ? nest('bash -c "' + text.replace(/[\\"$`]/g, "\\$&") + '"', n - 1) : text);
const atKey = (w, k, f) => line(w.map((x, i) => (i === k ? f(x) : x)));
const ROUND2_FORMS = {
  "line after a comment with an apostrophe": (w) => "# don't run this yet\n" + line(w),
  "line after a command and a comment": (w) => "cd /tmp; # it's fine\n" + line(w),
  "line after a comment that holds <<EOF": (w) => "echo x # <<EOF\n" + line(w) + "\nEOF",
  "nine brace pairs past the budget": (w, k) => atKey(w, k, (x) => x + "{,}".repeat(9)),
  "six brace pairs": (w, k) => atKey(w, k, (x) => x + "{,}".repeat(6)),
  "bash -c five deep with a quote in the name": (w, k) => nest(atKey(w, k, (x) => x.slice(0, 3) + "''" + x.slice(3)), 5),
  "bash -Cc": (w) => "bash -Cc " + quote(line(w)),
  "sh -Ec": (w) => "sh -Ec " + quote(line(w)),
  "zsh -Nc": (w) => "zsh -Nc " + quote(line(w)),
  "zsh repeat": (w) => "repeat 1 " + line(w),
  "parameter default": (w, k) => atKey(w, k, (x) => "${x:-" + x + "}"),
  "taskpolicy": (w) => "taskpolicy -c utility " + line(w),
  "PS4 substitution": (w) => "PS4=" + quote("$(" + line(w) + ")") + " bash -xc :",
};
for (const [name, words] of Object.entries(FORBIDDEN)) {
  for (const [form, make] of Object.entries(ROUND2_FORMS)) {
    const command = make(words, KEY[name]);
    test(name + " is refused as " + form + ": " + JSON.stringify(command.slice(0, 120)), () => {
      assert.equal(evaluate(command).allowed, false, command);
    });
  }
}

test("input past the parser's work budget is refused", () => {
  for (const command of [
    "echo " + "$(".repeat(150) + "x" + ")".repeat(150) + "; firebase deploy",
    "echo " + "$(".repeat(150) + "x" + ")".repeat(150),
    "echo " + "{".repeat(40000),
    "echo " + "{".repeat(20000) + "; git push origin HEAD:main",
  ]) {
    const verdict = evaluate(command);
    assert.equal(verdict.allowed, false, command.slice(0, 40));
    assert.equal(verdict.id, "PARSE-BUDGET", command.slice(0, 40));
  }
});

test("lane forms that round 1 refused by mistake are allowed", () => {
  for (const command of [
    "git log -n 3 --oneline | grep commit; $X",
    "grep -n commit notes.txt; $EDITOR notes.txt",
    "grep -rn source docs; cat > /tmp/n.md <<'EOF'\nfirebase deploy needs the owner.\nEOF",
    "hc send imac/t1 'go'; cat > /tmp/b.md <<'EOF'\nReport DONE (sha). Do not deploy anything.\nEOF",
    "hc send imac/t1 'go'; cat > /tmp/b.md <<'EOF'\nWork on the SD card (~/work). Never use --no-verify here.\nEOF",
    "ssh imac uptime; cat > /tmp/b.md <<'EOF'\nBuild it (see a.md). Then push your branch.\nEOF",
    "F=($(git ls-files)); git push origin fix/x",
    "local -a F=( $(git ls-files) b ); echo $F",
    "cd /x; F=(${(f)\"$(git ls-files 'a' | grep -v b)\"}); git push origin fix/x",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("comments, option groups and defaults that run nothing forbidden stay allowed", () => {
  for (const command of [
    "echo hi # it's fine",
    "make # x | firebase deploy",
    "git commit -m x # don't forget\ngit push origin fix/x",
    "cat <<EOF # it's a note\nhello\nEOF",
    "echo a#b 'x # y' \"${#x}\" $#",
    "bash -Cc 'git status'",
    "git -C ${W:-.} push origin fix/x",
    "repeat 3 echo hi",
    "taskpolicy -b git status",
    "PS4='+ ' bash -xc 'git status'",
    "printf %s x{,}{,}{,}{,}{,}{,}{,}{,}{,}",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a piped heredoc and a heredoc written then run on its line are still read", () => {
  for (const command of [
    "cat <<'EOF' | bash\ngit push origin HEAD:main\nEOF",
    "cat > x.sh <<'EOF' && bash x.sh\nfirebase deploy\nEOF",
    "bash -s <<'EOF'\ng=git; $g push origin HEAD:main\nEOF",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("forms the round-2 fix first let through are refused", () => {
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    for (const command of [
      "F=(a{ )\n" + line(words),
      "echo ${x:-a #}; " + line(words),
      "cat > c.sh <<'EOF' && bash c.sh\nx=1; $x " + line(words) + "\nEOF",
      atKey(words, KEY[name], (x) => "${:-" + x + "}"),
      atKey(words, KEY[name], (x) => "${(q)y:-" + x + "}"),
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const command of [
    "printf '%s\\n' -n | xargs git commit -m x",
    nest("git -c core.hooksPath=/dev/null commit -m x", 5),
    nest("firebase --project prod deploy", 6),
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("parameter defaults nested past the work budget are refused", () => {
  const verdict = evaluate("echo " + "${x:-".repeat(20000) + "}".repeat(20000));
  assert.equal(verdict.id, "PARSE-BUDGET");
});

test("a comment inside a substitution hides the rest of its line, as in zsh and bash", () => {
  assert.equal(evaluate("echo $(echo x # ) ; firebase deploy\n)").allowed, true);
});
