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

// Round 3: where the parser cannot be sure what the shell reads, it refuses or reads more, never less.
const pairs = (n) => "{,}".repeat(n);
test("a brace past the word budget or with a substitution inside refuses its line, whatever it names", () => {
  for (const command of [
    "git commit -m x -n" + pairs(9),
    "git commit -n" + pairs(9) + " -m x",
    "git commit -{n,n}" + pairs(8) + " -m x",
    "git commit -m x --no-v{erify,erify}" + pairs(8),
    "git commit -m x --no-verify{,$(true)}",
    "firebase de{ploy,ploy}" + pairs(8),
    "printf %s x" + pairs(9),
    "echo x{,`true`}",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    const command = atKey(words, KEY[name], (x) => x + "{,$(true)}");
    assert.equal(evaluate(command).allowed, false, command);
  }
});

test("the brace expander is charged to the work budget", () => {
  const braces = "{".repeat(1600) + "}".repeat(1600);
  for (const command of ["echo {1..256}'" + braces + "'", "echo {1..256}'" + braces + "'; firebase deploy"]) {
    assert.equal(evaluate(command).id, "PARSE-BUDGET", command.slice(0, 40));
  }
});

test("a # that may not start a comment does not hide what comes after it", () => {
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    for (const command of [
      "echo ${x:-{a} # $(" + line(words) + ")}",
      "x=A; echo $(( #x )); " + line(words),
      "x=A; (( #x )); " + line(words),
      "echo \\${ # it's\n" + line(words),
      "bash -c " + quote("echo $${ # it's\n" + line(words)),
      "bash -c " + quote("echo ${x:-{a} # it's\n" + line(words) + " }"),
      "F=(a # it's\nb)\n" + line(words),
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
});

test("a heredoc that ssh in a group, a subshell or a process substitution reads is read in full", () => {
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    const body = "x=1; $x " + line(words);
    for (const command of [
      "{ ssh imac; } <<'EOF'\n" + body + "\nEOF",
      "( ssh imac ) <<'EOF'\n" + body + "\nEOF",
      "ssh imac < <(cat <<'EOF'\n" + body + "\nEOF\n)",
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
});

test("every parameter default, alternate and assign form is judged with its word in place", () => {
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    for (const form of ["${=x:-", "${~x:-", "${^x:-", "${@:-", "${*:-", "${a[1]:-", "${x-", "${x:=", "${x=", "${x:+", "${x+"]) {
      const command = atKey(words, KEY[name], (x) => form + x + "}");
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
});

test("round-3 lane forms stay allowed", () => {
  for (const command of [
    "F=(a # the first file\nb)\necho $F",
    "echo $(( 1 + 2 )) # it's fine",
    "echo ${#x} ${x#-} ${x%-*} ${a[-1]}",
    "git -C ${W:-.} push origin fix/x",
    "ssh imac uptime; cat > /tmp/b.md <<'EOF'\nBuild it (see a.md). Then push your branch.\nEOF",
    "mkdir -p out/{a,b} && cp x{,.bak}",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("an append or subscript assignment in front of a command does not hide it", () => {
  for (const words of [...Object.values(FORBIDDEN), ["firebase", "deploy", "--only", "functions"]]) {
    for (const prefix of ["X+=1 ", "X+=(a) ", "FOO+=bar ", "a[1]+=x ", "env X+=1 ", "env X.Y=1 ", "declare X+=1; ", "typeset X+=1 && "]) {
      assert.equal(evaluate(prefix + line(words)).allowed, false, prefix + line(words));
    }
  }
  for (const command of [
    "GIT_CONFIG_COUNT+=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
    "PS4+='$(firebase deploy)' bash -xc :",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const command of ["X+=1 git status", "PATH+=:/opt/bin node --version", "F+=(a b); echo $F", "env X+=1 git log -1"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a # after \"$${\" or glued to a \"(\" in a word does not hide what comes after it", () => {
  for (const words of Object.values(FORBIDDEN)) {
    for (const command of ["echo $${x:-a # $(" + line(words) + ")}", ": /tm(#x|p); " + line(words)]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    const command = atKey(words, KEY[name], (x) => "${x::=" + x + "}");
    assert.equal(evaluate(command).allowed, false, command);
  }
  const files = Array.from({ length: 60 }, (_, n) => "  f" + n + ".js # it's file " + n).join("\n");
  for (const command of ["( # a note\ngit status )", "echo $$ # the pid", "ls *.(js|ts) # it's fine", "F=(\n" + files + "\n)\ngit push origin fix/x"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

// Round 4: a redirect is not a word of the command, and the "#" rule is one rule wherever the parser reads.
const REDIRECTS = [">x", "> x", "2>x", "2>&1", ">&2", "&>x", "&>>x", ">>x", "<x", "< x", "<&0", ">|x", "2>&-", "0<<<x", ">>&x", ">>& x", ">&|x", ">&!x", "&>|x", "&>>|x"];
test("a redirect before the program, between program and verb or among the arguments does not hide the command", () => {
  for (const words of Object.values(FORBIDDEN)) {
    const [program, ...rest] = words;
    for (const redirect of REDIRECTS) {
      for (const command of [
        redirect + " " + line(words),
        line([program, redirect, ...rest]),
        line([...words.slice(0, -1), redirect, words[words.length - 1]]),
        "env " + redirect + " " + line(words),
        "bash -c " + quote(redirect + " " + line(words)),
      ]) {
        assert.equal(evaluate(command).allowed, false, command);
      }
    }
  }
  for (const command of [">x xcodebuild test -scheme P", "2>&1 echo x > .git/parentodo-gate-rows", ">| .git/parentodo-checked-trees echo x"]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const command of [
    "git status 2>&1 | tail -5",
    ">/tmp/out.log 2>&1 node scripts/x.js",
    "git push origin fix/x >/dev/null 2>&1",
    "exec 3>&-; git log -1",
    "echo a>b; cat <b",
    "cat <<< 'git push origin HEAD:main' > notes.txt",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a # in nested quotes, $[ ], $(( )) or a substitution body follows the same comment rule", () => {
  for (const words of Object.values(FORBIDDEN)) {
    const w = line(words);
    for (const command of [
      'echo "${x:-" # "}" ; ' + w,
      'echo "${x:-"\'"}" ; ' + w + ' ; echo "\'"',
      "x=A; echo $[ #x ]; " + w,
      'x=A; echo "$(echo $(( #x )))"; ' + w + '; echo "\'"',
      'echo "$(: /tm(#x|p))"; ' + w + '; echo "\'"',
      'echo "$(echo ${x:-a # b})"; ' + w + '; echo "\'"',
      'echo "$(echo $[ #x ])"; ' + w + '; echo "\'"',
      "x=A; echo $(( #x + $(" + w + ") ))",
      "x=A; echo $(( #x + `" + w + "` ))",
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const command of ['echo "${x:-" # "}"; git status', "echo $[ 1 + 2 ] # it's", "echo $(( 16#ff )) # it's", 'echo "$(echo a # it\'s\n)"']) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a non-ASCII assignment name and a pattern substitution do not hide the command", () => {
  for (const [name, words] of Object.entries(FORBIDDEN)) {
    for (const command of ["é=1 " + line(words), atKey(words, KEY[name], (x) => "${x/#/" + x + "}"), atKey(words, KEY[name], (x) => "${x//y/" + x + "}")]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const command of ["é=1 git status", "echo ${x/#/a} ${p//\\//-}"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a $(( that is not pure arithmetic is a command substitution of a subshell, as in zsh and bash", () => {
  for (const words of Object.values(FORBIDDEN)) {
    const w = line(words);
    for (const command of [
      "echo $((" + w + ");(true))",
      "x=$((cd functions && npm run build) && (" + w + "))",
      "echo $((" + w + ")|(cat))",
      'echo "$((' + w + ');(true))"',
      "echo $((" + w + ") # it's\n)",
      'echo "$((true) # it\'s\n)"; ' + w + '; echo "\'"',
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const command of ["echo $(( (1+2)*3 ))", "echo $(( (1) + (2) ))", "n=$(( $(wc -l < f) + 1 ))", "y=$(( (x+1) ))", "echo $( (echo a); (echo b) )"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
  // Both shells give a math error, but the dev/build reader refuses it, and the guard allows only what both readers allow.
  assert.equal(evaluate("echo $((firebase deploy))").allowed, false);
});

test("a # right after a subshell ( inside $( ) is a comment, and the line after it is judged", () => {
  for (const words of Object.values(FORBIDDEN)) {
    const w = line(words);
    for (const command of [
      'echo "$( (# don\'t\n echo x) )"; ' + w + '; echo "\'"',
      'echo "$( (#\'\n echo x) )"; ' + w + '; echo "\'"',
      'echo "$(true; (#x\'\n echo y) )"; ' + w + '; echo "\'"',
      'echo "$( (# note\n ' + w + ') )"',
      'echo "$(echo "${x:-" # "}")"; ' + w + '; echo "\'"',
      'echo "$(echo (#x) )"; ' + w,
      'echo "$(ls (#i)readme*)"; ' + w,
      'x="$(print -l (#q) )"; ' + w,
      'echo "$( (#x) )"; ' + w,
      'echo "$(true; (#x) )"; ' + w,
    ]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
  for (const command of ["x=$( (cd functions && npm ls) 2>&1 )", 'echo "$( (# a note\n echo x) )"']) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a quoted or escaped digit glued to a redirect is an argument, and a redirect alone into a check-pass store is refused", () => {
  for (const command of [
    'git commit -m "1">/dev/null --no-verify',
    "git commit -m \\1>/dev/null --no-verify",
    'nice -n "5">/dev/null git push origin HEAD:main',
    "sudo -u '501'>/dev/null git push origin HEAD:main",
    'repeat "2">/dev/null firebase deploy',
    'git config core.hooksPath "0">/dev/null',
    "> .git/parentodo-gate-rows",
    "2> .git/parentodo-gate-rows",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const command of ["git status 2>/dev/null", "npm test 2>&1 | tail -20", "tail -f x &>> y", "cmd <&- ; echo ok", "ls >| /tmp/l"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a bash subscript with nested brackets or blanks in front of a command is an assignment, and the command is judged", () => {
  const plain = [...Object.values(FORBIDDEN).map(line), "fastlane release", "xcodebuild test -scheme P", "gsutil rm -r gs://parentodo-prod"];
  for (const w of plain) {
    const id = evaluate(w).id;
    for (const command of ["a[b[1]]=x " + w, "a[1 + 1]=x " + w, "a[$(x)]=y " + w, "a[b[c[1]] + 2]=x " + w, "X=1 a[1 + 1]=x b[2]+=y " + w]) {
      assert.equal(evaluate(command).id, id, command);
    }
  }
  for (const command of ['printf "[%s]" a[1 + 1]', "a[1 + 1]=x echo hi", "a[b[1]]=x; git status"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a backslash-newline inside double quotes is removed before the words are judged", () => {
  for (const command of ['git commit "--no-ver\\\nify" -m x', 'git push origin "HEAD:ma\\\nin"', 'firebase "dep\\\nloy"']) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  assert.equal(evaluate('echo "a\\\nb"').allowed, true);
});

test("a process substitution is a word of its command, so the words after it are judged with the program", () => {
  for (const command of [
    "git commit -F <(echo msg) --no-verify",
    "git commit -F <(printf 'fix: x\\n') -n",
    "git commit -m x < <(true) --no-verify",
    "git commit -m x >(true) --no-verify",
    "git commit -m x 2>(true) --no-verify",
    "git commit =(true) --no-verify",
    "git push origin <(true) HEAD:main",
    "git push 2> >(tee /tmp/e) origin HEAD:main",
    "npx firebase-tools --token <(cat t) deploy",
    "firebase <(true) deploy",
    "git update-ref <(true) refs/parentodo-checks/x HEAD",
    "cat <(firebase deploy)",
  ]) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const command of [
    "diff <(git show a:f) <(git show b:f) 2>&1 | head",
    "comm -13 <(sort a) <(sort b) > /tmp/c",
    "while read l; do echo $l; done < <(git log --oneline -3)",
    "gh pr view 1 --json body > >(jq .)",
    "git push -u origin fix/x 2> >(tee /tmp/e)",
    "git commit -F <(echo msg)",
    "F=(a b)",
    "echo a=(b)",
  ]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a long open subscript in front of a command spends the work budget instead of taking quadratic time", () => {
  for (const command of ["a[" + "1 ".repeat(20000) + "; git status", "a=1 ".repeat(2000) + "b[" + "1 ".repeat(3000) + "; git status"]) {
    assert.equal(evaluate(command).id, "PARSE-BUDGET", command.slice(0, 40));
  }
  assert.equal(evaluate("git add " + Array.from({ length: 5000 }, (_, i) => "f" + i).join(" ")).allowed, true);
});

test("a long run of wrappers or wrapper flags in front of a command spends the work budget", () => {
  for (const command of ["nice ".repeat(5000) + "true", "env " + "-i ".repeat(5000) + "true"]) {
    assert.equal(evaluate(command).id, "PARSE-BUDGET", command.slice(0, 40));
  }
  assert.equal(evaluate("a=1 ".repeat(5000) + "git status").allowed, true);
});

test("a backslash-newline right after $ is removed before ${ or $( is read", () => {
  for (const command of ["git $\\\n{x:-push} origin HEAD:main", "git commit -m x $\\\n{x:---no-verify}", 'git "$\\\n{x:-push}" origin HEAD:main', 'echo "$\\\n(firebase deploy)"']) {
    assert.equal(evaluate(command).allowed, false, command);
  }
  for (const command of ['git commit -m "line one \\\nline two"', "echo 'a\\\nb' && git status", "git commit -m 'fix\\\n--no-verify text'"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a program name in capitals is the same program, since the macOS disk ignores case", () => {
  for (const command of [
    "GIT push origin HEAD:main",
    "Git commit --no-verify -m x",
    "GIT-PUSH origin HEAD:main",
    "FIREBASE deploy",
    "/usr/local/bin/Firebase deploy",
    "XCODEBUILD test -scheme P",
    "ENV firebase deploy",
    "BASH -c 'git push origin HEAD:main'",
    "HC exec --on opti -- firebase deploy",
    "SSH mac <<EOF\nfirebase deploy\nEOF",
    "echo x | XARGS GIT push origin",
  ]) {
    const lower = command.replace(/\b(GIT-PUSH|GIT|Git|FIREBASE|Firebase|XCODEBUILD|ENV|BASH|HC|SSH|XARGS)\b/g, (word) => word.toLowerCase());
    assert.equal(evaluate(lower).allowed, false, lower);
    assert.equal(evaluate(command).id, evaluate(lower).id, command);
  }
  for (const command of ["GIT status", "Makefile-check --help"]) {
    assert.equal(evaluate(command).allowed, true, command);
  }
});

test("a redirect in front of a forbidden command after a quoted word on the line is still a redirect", () => {
  for (const words of Object.values(FORBIDDEN)) {
    for (const command of ['echo "x"; 2>/dev/null ' + line(words), "echo 'a' && 2>&1 " + line(words)]) {
      assert.equal(evaluate(command).allowed, false, command);
    }
  }
});
