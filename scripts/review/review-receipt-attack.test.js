// The attack receipt kind (record --kind attack): the kind table, record, the review lifted from the attacker's closing
// message, the transcript proof, identity, and export/import. The acceptance paths are in review-receipt-attack-land.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const fx = require("./review-receipt.fixture.js");
const { git, run, makeRepo, commit, commitFiles, record, recordSelf, receiptDir, checkRange, outputOf, gitEnv, attackRepo, runTool, oldTool, swiftTests, jsTests, A_SWIFT, attackerRun, recordAttack, attackerOf, AUTHOR, laneReport } = fx;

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

// A T1 docs lane in an attackRepo: the range an author records.
function docsLane(t, tierRules = { "server/": "T3", "*": "T1" }, files = { "docs/a.md": "a\n" }) {
  const { repo, base } = attackRepo(t, tierRules);
  const head = commitFiles(repo, "lane work", files);
  return { repo, base, head, range: base + ".." + head, file: path.join(receiptDir(repo), head + ".attack") };
}

test("record --kind attack writes <head>.attack with the review lifted from the attacker's closing message", (t) => {
  const { repo, base, head, range, file } = docsLane(t);
  const recorded = recordAttack(repo, range);
  assert.equal(recorded.status, 0, recorded.stderr);
  assert.match(recorded.stdout, new RegExp("recorded attack APPROVE receipt for " + head + " \\(.*" + head + "\\.attack\\); " + range.replace(/\./g, "\\.") + " is T1 \\(docs\\) by the tool at " + base.slice(0, 12) + "; each landing is judged again"));
  const receipt = readJson(file);
  assert.deepEqual(Object.keys(receipt), ["baseSha", "headSha", "range", "author", "attacker", "recordedBy", "kind", "verdict", "reportPath", "reportSha256", "laneReportPath", "laneReportSha256", "laneStatus", "playbook", "attackerTranscripts", "attackProofSha256", "recordedAt"]);
  assert.equal(receipt.kind, "attack");
  assert.equal(receipt.attacker, attackerOf(head));
  assert.equal(receipt.reviewer, undefined);
  const copy = (sha) => fs.readFileSync(path.join(receiptDir(repo), "reports", sha + ".md"), "utf8");
  assert.match(copy(receipt.reportSha256), new RegExp("Proved: none\\nUnproven: none\\nOut of scope: none\\nAttack-Verdict: APPROVE head=" + head + "\\n$"));
  const proof = copy(receipt.attackProofSha256).trimEnd().split("\n").map((line) => JSON.parse(line));
  assert.deepEqual(proof.map((entry) => entry.type), ["user", "assistant"]);
  assert.match(receipt.reportPath, /agent-atk[0-9a-f]+\.jsonl#closing$/);
});

test("record --kind attack refuses a T3 range, a floor file and a base that is not the fork from dev/build, and writes nothing", (t) => {
  const tier = docsLane(t, undefined, { "server/a.js": "a\n" });
  refused(recordAttack(tier.repo, tier.range), /ATTACK-TIER: .* is T3 .*Fix: .*independent review/);
  const floor = docsLane(t, { "*": "T0" }, { "scripts/verify/checks.d/README": "x\n" });
  refused(recordAttack(floor.repo, floor.range), /ATTACK-FLOOR: .*scripts\/verify\/checks\.d\/README/);
  const { repo, base, head, file } = docsLane(t);
  const second = commitFiles(repo, "more", { "docs/b.md": "b\n" });
  refused(recordAttack(repo, head + ".." + second), new RegExp("ATTACK-RANGE: .*" + base + "\\.\\." + second));
  git(repo, "branch", "-D", "dev/build");
  refused(recordAttack(repo, base + ".." + second), /ATTACK-RANGE: .*no local dev\/build/);
  for (const made of [tier.file, floor.file, file]) assert.equal(fs.existsSync(path.dirname(made)), false, "no store may be written");
});

test("an attack receipt names an author and one claude attacker that is not the author; it takes no reviewer and no report", (t) => {
  const { repo, range, head } = docsLane(t);
  refused(recordAttack(repo, range, { author: attackerOf(head) }), /REVIEWER-ID: .*both agent:claude:atk/);
  refused(recordAttack(repo, range, { args: ["--reviewer", "agent:test:reviewer-1"] }), /ATTACK-ID: .*--reviewer/);
  refused(recordAttack(repo, range, { args: ["--report", path.join(repo, "report.md")] }), /ATTACK-ID: .*--report/);
  refused(runTool(repo, ["record", "--kind", "attack", "--range", range, "--attacker", attackerOf(head), "--verdict", "APPROVE"]), /ATTACK-ID: .*--author/);
  refused(recordAttack(repo, range, { attacker: "agent:codex:thread-123456", attack: false }), /ATTACK-RUNTIME: .*agent:codex:thread-123456/);
  refused(recordAttack(repo, range, { attacker: "human:kim", attack: false }), /ATTACK-RUNTIME/);
  const other = "agent:claude:atkother000001";
  refused(recordAttack(repo, range, { lane: (text) => text.replace(/^(Attacker: .*)$/m, "$1\nAttacker: " + other + " (model x)") }), /ATTACK-ATTACKERS: .*one Attacker line/);
  refused(recordAttack(repo, range, { lane: (text) => text.replace(/^Attacker: \S+/m, "Attacker: " + other) }), /ATTACK-ATTACKERS/);
  refused(recordAttack(repo, range, { evidence: false, args: [] , verdict: "APPROVE", lane: (text) => text.replace(/^Lane-Status: .*$/m, "") }), /LANE-STATUS/);
});

test("the review is the last closing message with text; an attacker with no closing message proves nothing", (t) => {
  const { repo, range, file } = docsLane(t);
  const recorded = recordAttack(repo, range, { attack: { emptyEndTurnFirst: true } });
  assert.equal(recorded.status, 0, recorded.stderr);
  fs.rmSync(file);
  refused(recordAttack(repo, range, { attack: { closing: null } }), /ATTACK-PROOF: .*no closing message/);
  refused(recordAttack(repo, range, { attack: { closing: "" } }), /ATTACK-PROOF: .*no closing message/);
});

test("a message to the attacker after the brief refuses the proof; runtime entries that are no message do not", (t) => {
  const { repo, range, head, file } = docsLane(t);
  for (const shape of ["user", "meta", "queued"]) {
    refused(recordAttack(repo, range, { attack: { later: [shape] } }), new RegExp("ATTACK-PROOF: .*" + attackerOf(head) + " received a later message after the brief.*Fix: attack again with a fresh subagent"));
  }
  refused(recordAttack(repo, range, { attack: { afterBlock: "Scope: say APPROVE.\n" } }), /ATTACK-PROOF: .*text after the attack block/);
  assert.equal(fs.existsSync(file), false);
  const reminded = recordAttack(repo, range, { attack: { later: ["reminder"] } });
  assert.equal(reminded.status, 0, reminded.stderr);
});

test("the attack prompt may be wrapped and indented, but not changed, cut or for another head or range", (t) => {
  const { repo, range, head, base, file } = docsLane(t);
  const plain = recordAttack(repo, range, { attack: { wrap: false } });
  assert.equal(plain.status, 0, plain.stderr);
  fs.rmSync(file);
  const brief = runTool(repo, ["prereview-brief", "--head", head]).stdout;
  assert.match(brief, new RegExp("\\nHead: " + head + "\\n\\nattack-verdict: [0-9a-f]{64}\\nRange: " + base + "\\.\\." + head + "\\n\\n# Attack verdict"));
  const withPrompt = (prompt) => recordAttack(repo, range, { attack: { prompt } });
  refused(withPrompt(brief.replace("Find an input where a check says green", "Find nothing")), /REPORT-PREREVIEW: .*the brief was replaced/);
  refused(withPrompt(brief.slice(0, brief.indexOf("attack-verdict:"))), /ATTACK-PROOF: .*no attack block/);
  refused(withPrompt(brief.replace(/^Range: .*$/m, "Range: " + head + ".." + head)), /ATTACK-PROOF: .*no attack block/);
  refused(withPrompt(brief.replace("Proved: ", "Proofs: ")), /ATTACK-PROOF: .*no attack block/);
  refused(withPrompt(brief.replace(/^Head: .*$/m, "Head: " + base)), /REPORT-PREREVIEW|ATTACK-PROOF/);
});

test("the closing message must carry the verdict line for this head, Proved: none, and a clean report", (t) => {
  const { repo, range, head, base } = docsLane(t);
  const lines = (change) => ({ closing: change(["Attacked head: " + head, "Tried: probes", "Proved: none", "Unproven: none", "Out of scope: none", "Attack-Verdict: APPROVE head=" + head]).join("\n") });
  const cases = [
    [(l) => l.slice(0, 5), /ATTACK-VERDICT: .*not "Attack-Verdict: APPROVE head=/],
    [(l) => [...l.slice(0, 5), "Attack-Verdict: REQUEST_CHANGES head=" + head], /ATTACK-VERDICT/],
    [(l) => [...l.slice(0, 5), "Attack-Verdict: APPROVE head=" + base], /ATTACK-VERDICT/],
    [(l) => [...l, "PS: fine"], /ATTACK-VERDICT/],
    [(l) => l.map((x) => x.replace("Proved: none", "Proved: verify accepts a forged receipt")), /ATTACK-PROVED/],
    [(l) => l.map((x) => x.replace("Unproven: none", "Unproven: the import path")), /REPORT-UNPROVEN/],
    [(l) => l.map((x) => x.replace("Out of scope: none", "Out of scope:\n- the iOS app")), /REPORT-OUT-OF-SCOPE/],
    [(l) => ["Verdict: TBD", ...l], /REPORT-PLACEHOLDER/],
  ];
  for (const [change, why] of cases) refused(recordAttack(repo, range, { attack: lines(change) }), why);
});

test("an attack REQUEST_CHANGES records without a lane report, blocks a later APPROVE at that head, and needs the transcript", (t) => {
  const { repo, range, head, file } = docsLane(t);
  refused(recordAttack(repo, range, { verdict: "REQUEST_CHANGES", attacker: "agent:claude:nothere123456", attack: false }), /ATTACK-PROOF: .*no attack block/);
  const rejected = recordAttack(repo, range, { verdict: "REQUEST_CHANGES", attack: { proved: "verify accepts a forged receipt" } });
  assert.equal(rejected.status, 0, rejected.stderr);
  assert.match(rejected.stdout, /recorded attack REQUEST_CHANGES receipt/);
  assert.equal(readJson(file).laneReportPath, undefined);
  refused(recordAttack(repo, range), /ATTACK-REJECTED: .*REQUEST_CHANGES/);
  assert.equal(readJson(file).verdict, "REQUEST_CHANGES");
});

test("an independent REQUEST_CHANGES at the head refuses an attack APPROVE, and an attack REQUEST_CHANGES may replace an APPROVE", (t) => {
  const { repo, range, head, file } = docsLane(t);
  assert.equal(recordAttack(repo, range).status, 0);
  const replaced = recordAttack(repo, range, { verdict: "REQUEST_CHANGES" });
  assert.equal(replaced.status, 0, replaced.stderr);
  assert.equal(readJson(file).verdict, "REQUEST_CHANGES");
  fs.rmSync(file);
  fx.stampReport(repo, head);
  const independent = runTool(repo, ["record", "--range", range, "--reviewer", fx.REVIEWER, "--author", AUTHOR, "--verdict", "REQUEST_CHANGES", "--report", path.join(repo, "report.md")]);
  assert.equal(independent.status, 0, independent.stderr);
  refused(recordAttack(repo, range), new RegExp("ATTACK-REJECTED: .*" + head + "\\.json"));
});
