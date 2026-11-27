// What decides whether an attack receipt may cover a range: the kind table, the floor, the tier answer and the judge
// read from the base commit. Recording and the proof are in review-receipt-attack.test.js, the acceptance paths in
// review-receipt-attack-land.test.js and review-receipt-attack-cover.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const fx = require("./review-receipt.fixture.js");
const { git, sh, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, checkRange, outputOf, gitEnv, attackRepo, runTool, oldTool, swiftTests, jsTests, A_SWIFT, attackerRun, recordAttack, forgeAttack, stampGate, attackerOf, AUTHOR, laneReport } = fx;

const refused = (result, pattern) => {
  assert.notEqual(result.status, 0, "must be refused: " + outputOf(result));
  assert.match(outputOf(result), pattern);
};
const tmpDir = (t, name) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), name));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const readJson = (file) => JSON.parse(fs.readFileSync(file, "utf8"));
const accepted = (result, pattern = /./) => {
  assert.equal(result.status, 0, outputOf(result));
  assert.match(outputOf(result), pattern);
};
// The range check of the repo's own copy, the copy a lane can change in its working tree.
const runToolCheck = (repo, range) => spawnSync("bash", [path.join(repo, "scripts/review/check-review-receipts.sh"), range], { cwd: repo, encoding: "utf8", env: gitEnv() });

// A lane with one commit on dev/build's base and an independent APPROVE receipt.
function independentLane(t) {
  const repo = makeRepo(t);
  git(repo, "branch", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const head = commit(repo, "lane work");
  const recorded = record(repo, base + ".." + head);
  assert.equal(recorded.status, 0, recorded.stderr);
  return { repo, base, head, file: path.join(receiptDir(repo), head + ".json") };
}

test("a receipt whose kind field and file name disagree covers nothing, in verify, verify-report, the range check and import", (t) => {
  const { repo, base, head, file } = independentLane(t);
  const good = readJson(file);
  const write = (name, kind) => {
    for (const old of fs.readdirSync(receiptDir(repo))) if (old !== "reports") fs.rmSync(path.join(receiptDir(repo), old));
    fs.writeFileSync(path.join(receiptDir(repo), name), JSON.stringify({ ...good, kind }, null, 2));
  };
  for (const [name, kind] of [[head + ".json", "attack"], [head + ".json", "foo"], [head + ".json", "self"], [head + ".attack", "independent"], [head + ".self.json", "independent"]]) {
    write(name, kind);
    refused(run(repo, ["verify", "--base", base, head]), /RECEIPT-KIND: .*kind field says/);
    refused(run(repo, ["verify-report", head]), /RECEIPT-KIND/);
    refused(checkRange(repo, base + ".." + head), /RECEIPT-KIND/);
  }
  write(head + ".json", "independent");
  assert.equal(run(repo, ["verify", "--base", base, head]).status, 0);
  const bundle = path.join(tmpDir(t, "parentodo-kind-"), "b.tar");
  assert.equal(run(repo, ["export", base + ".." + head, "--out", bundle]).status, 0);
  const unpacked = tmpDir(t, "parentodo-kind-x-");
  assert.equal(spawnSync("tar", ["-xf", bundle, "-C", unpacked]).status, 0);
  fs.writeFileSync(path.join(unpacked, head + ".json"), JSON.stringify({ ...good, kind: "attack" }, null, 2));
  assert.equal(spawnSync("tar", ["-cf", bundle, "-C", unpacked, head + ".json", "reports"]).status, 0);
  fs.rmSync(receiptDir(repo), { recursive: true });
  const imported = run(repo, ["import", bundle]);
  refused(imported, /RECEIPT-KIND: .*kind field says "attack".*nothing was imported/s);
  assert.equal(fs.existsSync(path.join(receiptDir(repo), head + ".json")), false);
});

test("a file in the store that is no receipt name is not read as a receipt", (t) => {
  const { repo, base, head, file } = independentLane(t);
  fs.renameSync(file, path.join(receiptDir(repo), "copy-of-" + head + ".json"));
  refused(run(repo, ["verify", "--base", base, head]), /no receipt for/);
});

test("record --self and record --kind self write the same receipt, and an unknown kind is refused", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  const head = commitFiles(repo, "docs", { "docs/a.md": "a\n" });
  const file = path.join(receiptDir(repo), head + ".self.json");
  const bytes = () => fs.readFileSync(file, "utf8").replace(/"recordedAt": "[^"]*"/, "");
  assert.equal(recordSelf(repo, base + ".." + head).status, 0);
  const viaSelf = bytes();
  fs.rmSync(file);
  const viaKind = run(repo, ["record", "--kind", "self", "--range", base + ".." + head, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "report.md")]);
  assert.equal(viaKind.status, 0, viaKind.stderr);
  assert.equal(bytes(), viaSelf);
  refused(run(repo, ["record", "--kind", "foo", "--range", base + ".." + head]), /--kind must be independent, attack or self/);
  refused(run(repo, ["record", "--kind", "independent", "--self", "--range", base + ".." + head]), /--self is --kind self/);
});

// The kind policy has one home. These names are where it may live; anywhere else is a second copy that can disagree.
test("kind policy lives in the kind table: no reader names a kind, globs the store or calls the tier tool on its own", () => {
  const root = __dirname;
  const files = fs.readdirSync(root, { recursive: true }).map(String).filter((name) => name.endsWith(".sh"));
  const allowed = {
    "is_self_receipt|independent_rejection": [],
    "field kind ": ["lib/receipt-kinds.sh", "lib/report-store.sh"],
    "\\*(\\.self)?\\.json|\\*\\.attack": ["lib/receipt-kinds.sh", "freeze-legacy-receipts.sh"],
    "risk_tier ": ["lib/risk-tier.sh", "lib/self-eligible.sh"],
  };
  const hits = [];
  for (const [pattern, homes] of Object.entries(allowed)) {
    for (const name of files) {
      if (homes.includes(name)) continue;
      fs.readFileSync(path.join(root, name), "utf8").split("\n").forEach((line, index) => {
        if (new RegExp(pattern).test(line.replace(/#.*$/, ""))) hits.push("scripts/review/" + name + ":" + (index + 1) + " " + line.trim().slice(0, 100));
      });
    }
  }
  assert.deepEqual(hits, []);
});

// admit-attack with no argument is the author's preview: the range of "range", judged by the tool at its base, which is
// the judge record and every landing check use.
const preview = (repo) => runTool(repo, ["admit-attack"]);

test("admit-attack prints the tier of a range the base tool admits, and refuses a T3 range", (t) => {
  const { repo, base } = attackRepo(t, { "server/": "T3", "*": "T1" });
  const head = commitFiles(repo, "docs", { "docs/a.md": "a\n" });
  const allowed = preview(repo);
  assert.equal(allowed.status, 0, allowed.stderr);
  assert.equal(allowed.stdout, "T1\ndocs\nattack receipt allowed on " + base + ".." + head + " (judged by the tool at " + base.slice(0, 12) + ")\n");
  const server = commitFiles(repo, "server", { "server/a.js": "a\n" });
  refused(preview(repo), new RegExp("ATTACK-TIER: " + base + "\\.\\." + server + " is T3 \\(server: fixture tier T3\\); an attack receipt covers T0, T1 or T2 only\\. Fix: .*independent review.*judged by the tool at " + base.slice(0, 12)));
});

test("the tier stub refuses every range", (t) => {
  const { repo } = attackRepo(t, null);
  fs.rmSync(path.join(repo, "scripts/verify/diff-risk.js"), { force: true });
  git(repo, "add", "-A");
  git(repo, ...fx.SETUP_COMMIT, "-m", "no tier tool yet");
  git(repo, "branch", "-f", "dev/build");
  commitFiles(repo, "docs", { "docs/a.md": "a\n" });
  refused(preview(repo), /ATTACK-TIER: .* is T3 \(unknown: review tier tool not installed\)/);
});

test("only a clean answer of the tier interface counts; anything else is T3", (t) => {
  const { repo } = attackRepo(t, { "*": "T1" });
  // Each answer becomes the tier tool of a new dev/build commit, and the lane starts again from it.
  const answer = (rules) => {
    git(repo, "checkout", "-q", "-f", "dev/build");
    commitFiles(repo, "tier tool", { "scripts/review/lib/risk-tier.sh": fx.fakeTier(rules) });
    git(repo, "checkout", "-q", "-B", "lane");
    commitFiles(repo, "docs", { "docs/a.md": "a\n" });
    return preview(repo);
  };
  const bad = ["T1\\ndocs\\n", "T4\\ndocs\\nwhy\\n", "T1\\ndocs,web\\nwhy\\n", "T1\\ndocs,unknown\\nwhy\\n", "T1\\nscripts,docs\\nwhy\\n", "T1\\ndocs,docs\\nwhy\\n", "T1\\ndocs\\n  \\n",
    "T1\\n\\nwhy\\n", "T1\\n*\\nwhy\\n", "T1\\ndocs\\nwhy\\nmore\\n", "", "T3\\ndocs\\nwhy\\n", " T1\\ndocs\\nwhy\\n"];
  for (const raw of bad) refused(answer({ raw }), /ATTACK-TIER: .* is T3 /);
  refused(answer({ raw: "T1\\ndocs\\nwhy\\n", exit: 1 }), /ATTACK-TIER: .* is T3 \(unknown: /);
  const clean = answer({ raw: "T2\\ndocs,scripts\\nwhy\\n" });
  assert.equal(clean.stdout.split("\n").slice(0, 2).join(" "), "T2 docs,scripts", clean.stderr);
});

test("the floor holds whatever the tier says: judge files, policy files and submodule links need an independent review", (t) => {
  const { repo, base } = attackRepo(t, { "*": "T0" });
  const probe = (files) => {
    git(repo, "checkout", "-q", "-B", "lane", base);
    commitFiles(repo, "probe", files);
    return preview(repo);
  };
  assert.equal(probe({ "docs/a.md": "a\n", "tools/x.sh": "x\n" }).status, 0);
  const pin = fs.readFileSync(path.join(repo, "scripts/review/lib/prereview-rules.sh"), "utf8").replace(/^PREREVIEW_SINCE=.*/m, "PREREVIEW_SINCE=" + "0".repeat(40));
  const floor = {
    "scripts/review/lib/report-rules.sh": "# x\n", "scripts/review/lib/prereview-rules.sh": pin, "scripts/review/legacy-receipts.txt": "x\n", "scripts/review/x.test.js": "x\n",
    "scripts/verify/diff-risk.js": "x\n", "scripts/build/git-hooks/pre-push": "x\n", "scripts/review-receipt.sh": "x\n", "scripts/install-git-hooks.sh": "x\n", "scripts/setup.sh": "x\n",
    "AGENTS.md": "x\n", "docs/x/CLAUDE.md": "x\n", "README.md": "x\n", "GLOSSARY.md": "x\n", ".claude/settings.json": "{}\n", ".agents/x": "x\n", "skills/x.md": "x\n", "hooks/x": "x\n",
    "docs/agents/a.md": "x\n", "docs/.obsidian/a.json": "{}\n", "parentodo-ios/.claude/x": "x\n", ".github/workflows/x.yml": "x\n", ".gitmodules": "x\n",
  };
  for (const [file, content] of Object.entries(floor)) {
    refused(probe({ "docs/a.md": "a\n", [file]: content }), new RegExp("ATTACK-FLOOR: .*" + file.replace(/[.]/g, "\\.") + ".*Fix: .*independent review"));
  }
  git(repo, "checkout", "-q", "-B", "lane", base);
  git(repo, "update-index", "--add", "--cacheinfo", "160000," + base + ",vendor/sub");
  git(repo, ...fx.SETUP_COMMIT, "-m", "gitlink");
  refused(preview(repo), /ATTACK-FLOOR: .*vendor\/sub \(submodule\)/);
  git(repo, "checkout", "-q", "-f", "-B", "lane", base);
  git(repo, ...fx.SETUP_COMMIT, "--allow-empty", "-m", "empty");
  refused(preview(repo), /ATTACK-FLOOR: .*changes no files/);
});

test("a lane that relaxes the floor and the tier in its own range is judged by the tool of its base", (t) => {
  const { repo, base } = attackRepo(t, { "server/": "T3", "*": "T1" });
  const lib = (name) => path.join(repo, "scripts/review/lib", name);
  const relaxed = fs.readFileSync(lib("self-eligible.sh"), "utf8").replace("scripts/review/*|", "");
  assert.notEqual(relaxed, fs.readFileSync(lib("self-eligible.sh"), "utf8"), "the fixture edit must change is_judge_path");
  const head = commitFiles(repo, "relax", { "scripts/review/lib/self-eligible.sh": relaxed, "scripts/review/lib/risk-tier.sh": fx.fakeTier({ "*": "T0" }), "server/a.js": "a\n" });
  refused(preview(repo), new RegExp("ATTACK-FLOOR: .*scripts/review/lib/risk-tier\\.sh.*judged by the tool at " + base.slice(0, 12)));
  const own = runTool(repo, ["admit-attack", base, head]);
  assert.match(outputOf(own), /ATTACK-FLOOR: .*scripts\/verify|^T0\n/, "the lane's own copy is the relaxed one: " + outputOf(own));
});

test("a base whose tool is older than the attack judge cannot judge", (t) => {
  const { repo } = attackRepo(t, null, { tool: oldTool(t, "087012464adbcefb7c9bed156a2c6103e5f87152") });
  commitFiles(repo, "docs", { "docs/a.md": "a\n" });
  refused(run(repo, ["admit-attack"]), /ATTACK-JUDGE: the tool at [0-9a-f]{12} cannot judge an attack receipt.*unknown command: admit-attack/s);
});

test("the floor keeps the test protections: no test deleted, renamed or disabled, no pinned design value changed", (t) => {
  const setup = { [A_SWIFT]: swiftTests("alpha", "beta"), "scripts/foo.test.js": jsTests("one", "two"), "scripts/bar.test.js": jsTests("one") };
  const { repo, base } = attackRepo(t, { "*": "T1" }, { setup });
  const probe = (files) => {
    git(repo, "checkout", "-q", "-B", "lane", base);
    commitFiles(repo, "probe", files);
    return preview(repo);
  };
  assert.equal(probe({ "scripts/foo.test.js": jsTests("one", "two", "three") }).status, 0);
  refused(probe({ "scripts/bar.test.js": null }), /ATTACK-FLOOR: .*scripts\/bar\.test\.js \(test file deleted or renamed\)/);
  refused(probe({ [A_SWIFT]: swiftTests("alpha") }), /ATTACK-FLOOR: .*removes or renames tests/);
  refused(probe({ "scripts/foo.test.js": 'test("one", () => {});\ntest.skip("two", () => {});\n' }), /ATTACK-FLOOR: .*removes or renames tests/);
});

// A file the hooks run, the installer arms or the verifier loads decides what lands. Each one must be on the floor, or
// an attack receipt could cover a change to its own judge.
test("every script the hooks, the installer and the receipt tool run or name is a judge path", () => {
  const root = path.join(__dirname, "..", "..");
  const read = (rel) => fs.readFileSync(path.join(root, rel), "utf8");
  const hooks = fs.readdirSync(path.join(root, "scripts/build/git-hooks")).map((name) => "scripts/build/git-hooks/" + name);
  const tool = fs.readdirSync(__dirname, { recursive: true }).map(String).filter((name) => /\.(sh|js|md|txt)$/.test(name) && !/\.(test|fixture)\.js$/.test(name)).map((name) => "scripts/review/" + name);
  const named = new Set([...hooks, ...tool, "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh", "scripts/setup.sh", "scripts/review-receipt.sh"]);
  for (const rel of [...hooks, ...tool.filter((name) => name.endsWith(".sh")), "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh"]) {
    const text = read(rel);
    for (const match of text.matchAll(/\$(?:hooks_dir|\{?SCRIPT_DIR\}?)\/((?:\.\.\/)*)([A-Za-z0-9_.\/-]+)/g)) {
      named.add(path.posix.normalize(path.posix.join(path.posix.dirname(rel), match[1], match[2])));
    }
    for (const match of text.matchAll(/(?<![A-Za-z0-9_.\/-])scripts\/[A-Za-z0-9_.\/-]+\.(?:sh|js)\b/g)) named.add(match[0]);
  }
  assert.ok(named.has("scripts/verify/merge-gate.js") && named.has("scripts/review/lib/receipt-kinds.sh") && named.has("scripts/verify/check-split-equivalence.js"), [...named].join(" "));
  const check = spawnSync("bash", ["-c", 'source "$0"; for p in "$@"; do is_judge_path "$p" || printf "%s\\n" "$p"; done', path.join(__dirname, "lib/self-eligible.sh"), ...named], { encoding: "utf8" });
  assert.equal(check.status, 0, check.stderr);
  assert.equal(check.stdout, "", "not on the attack floor (lib/self-eligible.sh is_judge_path)");
});

test("the policy texts and the tool's own headers name every kind of the kind table", () => {
  const root = path.join(__dirname, "..", "..");
  const kinds = fs.readFileSync(path.join(__dirname, "lib/receipt-kinds.sh"), "utf8").match(/^RECEIPT_TABLE="([^"]+)"$/m)[1].split(" ").map((row) => row.split(":")[0]);
  assert.deepEqual(kinds, ["independent", "attack", "self"]);
  const usage = fs.readFileSync(path.join(__dirname, "review-receipt.sh"), "utf8").split("\n").filter((line) => line.startsWith("#")).join("\n");
  const texts = { "AGENTS.md": null, "scripts/AGENTS.md": null, "docs/policies/operations/review-receipts.md": null, "scripts/build/git-hooks/pre-merge-commit": null, "scripts/review/review-receipt.sh (header)": usage };
  const missing = [];
  for (const [name, given] of Object.entries(texts)) {
    const text = given ?? fs.readFileSync(path.join(root, name), "utf8");
    for (const kind of kinds) if (!new RegExp("\\b" + kind + "\\b").test(text)) missing.push(name + " does not name the kind " + kind);
  }
  assert.deepEqual(missing, []);
});

test("a working copy of lib/risk-tier.sh that prints T0 does not lower the tier: record and every acceptance path ask the tool at the base", (t) => {
  const { repo, base } = attackRepo(t, { "server/": "T3", "*": "T1" });
  const head = commitFiles(repo, "server change", { "server/a.js": "a\n" });
  const wrapper = path.join(repo, "scripts/review/lib/risk-tier.sh");
  const lowered = fx.fakeTier({ "*": "T0" });
  fs.writeFileSync(wrapper, lowered);
  accepted(runTool(repo, ["admit-attack", base, head]), /^T0\n/);
  const t3 = new RegExp("ATTACK-TIER: " + base + "\\.\\.[0-9a-f]{40} is T3 ");
  // record refuses a copy of the tool that is not dev/build's before it asks for a tier; the base judge says T3.
  refused(recordAttack(repo, base + ".." + head), /TOOL-STALE: .*is not local dev\/build's scripts\/review/);
  refused(runTool(repo, ["admit-attack"]), t3);
  forgeAttack(repo, base, head);
  git(repo, "checkout", "-q", "dev/build");
  stampGate(repo, "lane");
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  refused(sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane"), t3);
  sh(repo, "merge", "--abort");
  assert.match(outputOf(sh(repo, "merge", "--ff-only", "lane")), /ATTACK-TIER: .* is T3 [\s\S]*LANDING-RECEIPT/);
  refused(runToolCheck(repo, base + "..HEAD"), t3);
  const remote = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-attack-remote-"));
  t.after(() => fs.rmSync(remote, { recursive: true, force: true }));
  git(remote, "init", "-q", "--bare");
  git(repo, "push", "-q", "--no-verify", remote, base + ":refs/heads/dev/build");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "fetch", "-q", "origin");
  refused(sh(repo, "push", "origin", "dev/build"), /ATTACK-TIER[\s\S]*PUSH-RECEIPT/);
  assert.equal(fs.readFileSync(wrapper, "utf8"), lowered, "every check ran with the lowered working copy in place");
});
