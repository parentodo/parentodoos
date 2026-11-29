"use strict";

const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const { raised, parseRenames, ratchetedIDs } = require("./check-arch-ratchet-raise");
const { BASELINE, SOURCES, entry, doc, scratchRepo, runCheck, LAYER_CONFIG, layerConfig, newEntries, repoWithConfig } = require("./check-arch-ratchet-raise.fixture");

const today = fs.readFileSync(path.join(__dirname, "..", "..", BASELINE), "utf8");

// No past instance: the baseline is new in this lane. The fixtures are the ways to cheat it.
test("a raised count fails and names the old number", () => {
  const problems = raised(doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }), doc({ NO_RAW_NOW: { "Models/A.swift": entry(3) } }));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /^ARCH_RATCHET_RAISED: .*raises Models\/A\.swift from 2 to 3.* at scripts\/verify\/arch-ratchet-baseline\.json:1\. Fix: set the count back to 2/);
});

test("a new entry fails and says how to keep a rename", () => {
  const problems = raised(doc({}), doc({ CONCURRENCY_ESCAPE_HATCH: { "Models/B.swift": entry(1) } }));
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /adds a new entry for Models\/B\.swift.*Fix: delete the entry.*If you renamed the file, stage the rename/);
});

// Review r5 probe: JSON.parse keeps the last duplicate and the Swift checker kept the first, so
// "count 2, then count 1" for one file passed both checks.
const twice = '{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 2, "reason": "old"}, "Models/A.swift": {"count": 1, "reason": "old"}}}}';

test("a file listed twice in one rule fails", () => {
  const problems = raised(doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }), twice);
  assert.strictEqual(problems.length, 1);
  assert.match(problems[0], /^ARCH_RATCHET_DUPLICATE_KEY: rules\.NO_RAW_NOW lists "Models\/A\.swift" twice.* at scripts\/verify\/arch-ratchet-baseline\.json:1\. Fix: delete one of the two "Models\/A\.swift" entries/);
});

test("a duplicate spelled with an escape or inside an entry fails; one file under two rules passes", () => {
  const escaped = String.raw`{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "reason": "a"}, "Models/\u0041.swift": {"count": 1, "reason": "b"}}}}`;
  assert.match(raised(escaped, escaped)[0], /^ARCH_RATCHET_DUPLICATE_KEY: /);
  const inner = '{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "count": 1, "reason": "a"}}}}';
  assert.match(raised(inner, inner)[0], /^ARCH_RATCHET_DUPLICATE_KEY: rules\.NO_RAW_NOW\["Models\/A\.swift"\] lists "count" twice/);
  const two = doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, NO_AMBIENT_CALENDAR: { "Models/A.swift": entry(1) } });
  assert.deepStrictEqual(raised(two, two), []);
});

test("--staged refuses a duplicate key even when HEAD has no baseline", (t) => {
  const repo = scratchRepo(t, "dev/build");
  repo.git("rm", "-q", BASELINE);
  repo.git("commit", "-q", "-m", "no baseline");
  repo.put(BASELINE, twice);
  repo.git("add", BASELINE);
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /^ARCH_RATCHET_DUPLICATE_KEY: /);
});

test("lowering and deleting pass", () => {
  const base = doc({ NO_RAW_NOW: { "Models/A.swift": entry(2), "Models/C.swift": entry(1) } });
  assert.deepStrictEqual(raised(base, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } })), []);
});

test("today's baseline compared with itself passes", () => {
  assert.deepStrictEqual(raised(today, today), []);
});

test("an entry follows a rename with the same or a lower count, never a higher one", () => {
  const base = doc({ NO_RAW_NOW: { "Views/Old.swift": entry(2) } });
  const renames = new Map([["Views/New.swift", "Views/Old.swift"]]);
  assert.deepStrictEqual(raised(base, doc({ NO_RAW_NOW: { "Views/New.swift": entry(2) } }), renames), []);
  assert.deepStrictEqual(raised(base, doc({ NO_RAW_NOW: { "Views/New.swift": entry(1) } }), renames), []);
  const higher = raised(base, doc({ NO_RAW_NOW: { "Views/New.swift": entry(3) } }), renames);
  assert.match(higher[0], /moves Views\/Old\.swift to Views\/New\.swift and raises it from 2 to 3/);
  const kept = raised(base, doc({ NO_RAW_NOW: { "Views/Old.swift": entry(2), "Views/New.swift": entry(2) } }), renames);
  assert.strictEqual(kept.length, 1, "the old entry cannot also stay");
});

test("git rename output is read below Sources only", () => {
  const out = [
    "R091", `${SOURCES}/Views/Old.swift`, `${SOURCES}/Views/New.swift`,
    "M", `${SOURCES}/Models/A.swift`,
    "R100", "docs/a.md", "docs/b.md",
    "",
  ].join("\0");
  assert.deepStrictEqual([...parseRenames(out)], [["Views/New.swift", "Views/Old.swift"]]);
});

test("--all fails closed when neither dev/build nor origin/dev/build exists", (t) => {
  const repo = scratchRepo(t, "main");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }));
  const result = runCheck(repo.root, "--all");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /^ARCH_RATCHET_RAISED: cannot find dev\/build or origin\/dev\/build .* at scripts\/verify\/arch-ratchet-baseline\.json:1\. Fix: run: git fetch origin dev\/build\./m);
  const named = runCheck(repo.root, "--all", { PARENTODO_RATCHET_BASE: "no-such-ref" });
  assert.strictEqual(named.status, 1, named.out);
  assert.match(named.out, /cannot find no-such-ref .*Fix: set PARENTODO_RATCHET_BASE/);
});

test("--all compares with origin/dev/build when there is no local dev/build", (t) => {
  const repo = scratchRepo(t, "main");
  repo.git("update-ref", "refs/remotes/origin/dev/build", "HEAD");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }));
  const result = runCheck(repo.root, "--all");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /raises Models\/A\.swift from 1 to 2/);
});

// Review r2 of split-equivalence-early: the first ref that existed won, so a stale local dev/build hid a newer
// origin/dev/build. An entry that dev/build removed after the stale point and that HEAD adds back must be red.
for (const [stale, newer] of [["refs/heads/dev/build", "refs/remotes/origin/dev/build"], ["refs/remotes/origin/dev/build", "refs/heads/dev/build"]]) {
  test(`--all compares with the newer base: ${stale.split("/").slice(2).join("/")} stale, ${newer.split("/").slice(2).join("/")} newer`, (t) => {
    const repo = scratchRepo(t, "lane");
    repo.git("update-ref", stale, "HEAD");
    repo.put(BASELINE, doc({}));
    repo.git("commit", "-qam", "the site is fixed");
    repo.git("update-ref", newer, "HEAD");
    repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }));
    repo.git("commit", "-qam", "the lane adds the entry back"); // HEAD at a ref's tip never vouches for itself (review r3)
    const result = runCheck(repo.root, "--all");
    assert.strictEqual(result.status, 1, result.out);
    assert.match(result.out, /adds a new entry for Models\/A\.swift \(1\)/);
  });
}

// Review r3 of split-equivalence-early: every merge base is judged, and a push of dev/build is judged against the
// remote side of the push, never against HEAD.
test("--all judges every merge base: an entry the origin side removed cannot come back in a lane that holds both tips", (t) => {
  const repo = scratchRepo(t, "base");
  const base = repo.git("rev-parse", "HEAD").trim();
  repo.git("checkout", "-q", "-b", "fixed");
  repo.put(BASELINE, doc({}));
  repo.git("commit", "-qam", "the site is fixed on origin");
  repo.git("update-ref", "refs/remotes/origin/dev/build", "HEAD");
  repo.git("checkout", "-q", "-b", "lane", base);
  repo.put("notes.txt", "local\n");
  repo.git("add", "-A");
  repo.git("commit", "-qm", "local dev/build moves");
  repo.git("update-ref", "refs/heads/dev/build", "HEAD");
  repo.git("merge", "-q", "--no-edit", "fixed");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }));
  const result = runCheck(repo.root, "--all");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /adds a new entry for Models\/A\.swift \(1\)/);
});

test("--all on a push of dev/build compares with the remote side of the push", (t) => {
  const repo = scratchRepo(t, "dev/build");
  const remote = repo.git("rev-parse", "HEAD").trim();
  repo.git("update-ref", "refs/remotes/origin/dev/build", remote);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }));
  repo.git("commit", "-qam", "a local merge raises the count");
  const pushed = runCheck(repo.root, "--all", { PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: remote });
  assert.strictEqual(pushed.status, 1, pushed.out);
  assert.match(pushed.out, /raises Models\/A\.swift from 1 to 2/);
  const plain = runCheck(repo.root, "--all");
  assert.strictEqual(plain.status, 1, plain.out);
  assert.match(plain.out, /raises Models\/A\.swift from 1 to 2/);
});

// 2026-11-27: a lane push whose head was the local dev/build tip was judged against a stale origin/dev/build, so a
// raise that had already landed was judged again. Pre-push sets PARENTODO_PUSH_REF to the lane ref and
// PARENTODO_PUSH_BASE to "".
for (const landed of [true, false]) {
  test(`--all on a lane push ${landed ? "whose head is the local dev/build tip judges no landed raise" : "of a head that has not landed judges its raise"}`, (t) => {
    const repo = scratchRepo(t, "lane");
    const stale = repo.git("rev-parse", "HEAD").trim();
    repo.git("update-ref", "refs/remotes/origin/dev/build", stale);
    repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }));
    repo.git("commit", "-qam", "raise the count");
    repo.git("update-ref", "refs/heads/dev/build", landed ? "HEAD" : stale);
    const pushed = runCheck(repo.root, "--all", { PARENTODO_PUSH_REF: "refs/heads/integ/train", PARENTODO_PUSH_BASE: "" });
    if (landed) assert.strictEqual(pushed.status, 0, pushed.out);
    else {
      assert.strictEqual(pushed.status, 1, pushed.out);
      assert.match(pushed.out, /raises Models\/A\.swift from 1 to 2/);
    }
  });
}

// Attack r1: a lane push kept any ref equal to HEAD, so PARENTODO_RATCHET_BASE=HEAD made HEAD its own base.
test("--all on a lane push never takes PARENTODO_RATCHET_BASE=HEAD as its own base", (t) => {
  const repo = scratchRepo(t, "lane");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }));
  repo.git("commit", "-qam", "raise the count");
  const pushed = runCheck(repo.root, "--all", { PARENTODO_PUSH_REF: "refs/heads/integ/train", PARENTODO_PUSH_BASE: "", PARENTODO_RATCHET_BASE: "HEAD" });
  assert.strictEqual(pushed.status, 1, pushed.out);
  assert.match(pushed.out, /ARCH_RATCHET_RAISED: HEAD is the tip of HEAD and no remote side of the push is known/);
});

test("--all passes when the base has no baseline yet", (t) => {
  const repo = scratchRepo(t, "dev/build");
  repo.git("rm", "-q", BASELINE);
  repo.git("commit", "-q", "-m", "no baseline");
  repo.git("checkout", "-q", "-b", "lane");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }));
  repo.git("add", "-A");
  repo.git("commit", "-qm", "the lane adds a baseline"); // HEAD at the dev/build tip would leave no base (review r3)
  const result = runCheck(repo.root, "--all");
  assert.strictEqual(result.status, 0, result.out);
});

test("a git mv with its entry moved passes --staged and --all; moving the entry to another file fails", (t) => {
  const repo = scratchRepo(t, "dev/build");
  repo.git("checkout", "-q", "-b", "lane");
  repo.git("mv", `${SOURCES}/Models/A.swift`, `${SOURCES}/Models/Renamed.swift`);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/Renamed.swift": entry(1) } }));
  repo.git("add", BASELINE);
  const staged = runCheck(repo.root, "--staged");
  assert.strictEqual(staged.status, 0, staged.out);
  repo.git("commit", "-q", "-m", "rename");
  const all = runCheck(repo.root, "--all");
  assert.strictEqual(all.status, 0, all.out);

  repo.put(`${SOURCES}/Models/Other.swift`, "struct Other { let made = Date() }\n");
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/Other.swift": entry(1) } }));
  repo.git("add", "-A");
  const moved = runCheck(repo.root, "--staged");
  assert.strictEqual(moved.status, 1, moved.out);
  assert.match(moved.out, /adds a new entry for Models\/Other\.swift/);
});

// The same-commit exception: a rule id that this commit adds to ratchetedRuleIDs may bring its first entries.
const RULE_TABLE = "parentodo-ios/ArchitectureRules/Sources/architecture-check/Rules+Views.swift";

test("raised: entries of a newly ratcheted id pass, a raised count of that id and any other id still fail", () => {
  const base = doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } });
  const head = doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries });
  assert.deepStrictEqual(raised(base, head, new Map(), new Set(["UI_NEW_RULE"])), []);
  assert.strictEqual(raised(base, head, new Map(), new Set()).length, 1, "without the exception it is a new entry");
  const other = doc({ NO_RAW_NOW: { "Models/A.swift": entry(1), "Models/B.swift": entry(1) }, ...newEntries });
  assert.match(raised(base, other, new Map(), new Set(["UI_NEW_RULE"]))[0], /the NO_RAW_NOW baseline adds a new entry for Models\/B\.swift/);
});

test("--staged: one commit that adds the id to the set and its entries passes", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

// No past instance: guards the exception from becoming a standing licence for the id.
test("--staged: an id that HEAD already ratchets cannot get a new entry (not the same commit)", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW", "UI_NEW_RULE"]);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(2\)/);
});

// No past instance: a hard ban moved into the ratchet would otherwise turn every violation into an allowed entry.
test("--staged: an id that exists at HEAD as a hard ban cannot be moved into the set with entries", (t) => {
  const repo = scratchRepo(t, "dev/build");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW"]));
  repo.put(RULE_TABLE, 'let rules = [.forbid(ruleID: "UI_NEW_RULE", message: "x")]\n');
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "hard ban");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/);
});

// No past instance: the exception is for the new id only.
test("--staged: raising an old id in the commit that adds a new id still fails", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the NO_RAW_NOW baseline raises Models\/A\.swift from 1 to 2/);
  assert.doesNotMatch(result.out, /UI_NEW_RULE/);
});

// No past instance: an unreadable set must not read as "every id is new".
test("--staged: a set that cannot be parsed gives no exception", (t) => {
  for (const [name, broken] of [["no block", "extension LayerConfig {}\n"], ["no string ids", layerConfig([])]]) {
    const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
    repo.put(LAYER_CONFIG, broken);
    repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
    repo.git("add", "-A");
    const result = runCheck(repo.root, "--staged");
    assert.strictEqual(result.status, 1, `${name}: ${result.out}`);
  }
  const brokenBase = repoWithConfig(t, []);
  brokenBase.put(LAYER_CONFIG, layerConfig(["UI_NEW_RULE"]));
  brokenBase.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  brokenBase.git("add", "-A");
  assert.strictEqual(runCheck(brokenBase.root, "--staged").status, 1, "a base set with no ids is unreadable");
  const missingFile = scratchRepo(t, "dev/build");
  missingFile.put(LAYER_CONFIG, layerConfig(["UI_NEW_RULE"]));
  missingFile.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  missingFile.git("add", "-A");
  assert.strictEqual(runCheck(missingFile.root, "--staged").status, 1, "no config at HEAD gives no exception");
});

test("--all: an id new relative to the landing base passes, an id the base already ratchets fails", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
  repo.git("update-ref", "refs/heads/dev/build", "HEAD");
  repo.git("checkout", "-q", "-b", "lane");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "the lane adds the rule and its entries");
  const env = { PARENTODO_RATCHET_BASE: "dev/build" };
  const fresh = runCheck(repo.root, "--all", env);
  assert.strictEqual(fresh.status, 0, fresh.out);

  const already = repoWithConfig(t, ["NO_RAW_NOW", "UI_NEW_RULE"]);
  already.git("update-ref", "refs/heads/dev/build", "HEAD");
  already.git("checkout", "-q", "-b", "lane");
  already.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  already.git("add", "-A");
  already.git("commit", "-q", "-m", "the lane adds entries to a ratcheted id");
  const late = runCheck(already.root, "--all", env);
  assert.strictEqual(late.status, 1, late.out);
  assert.match(late.out, /the UI_NEW_RULE baseline adds a new entry/);
});

// Review guide-s1 r1: a renamed id is not a new id. A commit that drops a rule id gets no exception.
const ruleTable = (ids) => `let rules = [\n${ids.map((id) => `    .forbid(ruleID: "${id}", message: "x"),\n`).join("")}]\n`;
const oldRatchet = { UI_NO_REPOSITORY: { "Models/A.swift": entry(12) } };

/** A scratch repo whose base ratchets UI_NO_REPOSITORY (A.swift: 12), declares its rule, and ratchets nothing else. */
function repoWithRatchetedRule(t, branch = "dev/build") {
  const repo = scratchRepo(t, branch);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY"]));
  repo.put(BASELINE, doc(oldRatchet));
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "ratcheted rule");
  return repo;
}

test("--staged: renaming a ratcheted id and raising its count in the same commit fails", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPO_ACCESS"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NO_REPO_ACCESS"]));
  repo.put(BASELINE, doc({ UI_NO_REPO_ACCESS: { "Models/A.swift": entry(17), "Models/B.swift": entry(3) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NO_REPO_ACCESS baseline adds a new entry for Models\/A\.swift \(17\)/);
  assert.match(result.out, /the UI_NO_REPO_ACCESS baseline adds a new entry for Models\/B\.swift \(3\)/);
});

test("--staged: renaming a hard-ban id into a new ratcheted id with entries fails", (t) => {
  const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
  repo.put(RULE_TABLE, ruleTable(["UI_HARD_BAN"]));
  repo.git("add", "-A");
  repo.git("commit", "-q", "-m", "a hard ban");
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/);
});

test("--staged: a genuinely new id beside unchanged old ids passes", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ ...oldRatchet, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

test("--staged: removing an old ratcheted id with its entries while adding a new id with entries fails", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/);
});

test("--all: a rename relative to the landing base fails, a plain addition passes", (t) => {
  const env = { PARENTODO_RATCHET_BASE: "dev/build" };
  const renamed = repoWithRatchetedRule(t);
  renamed.git("update-ref", "refs/heads/dev/build", "HEAD");
  renamed.git("checkout", "-q", "-b", "lane");
  renamed.put(LAYER_CONFIG, layerConfig(["UI_NO_REPO_ACCESS"]));
  renamed.put(RULE_TABLE, ruleTable(["UI_NO_REPO_ACCESS"]));
  renamed.put(BASELINE, doc({ UI_NO_REPO_ACCESS: { "Models/A.swift": entry(17), "Models/B.swift": entry(3) } }));
  renamed.git("add", "-A");
  renamed.git("commit", "-q", "-m", "rename");
  const bad = runCheck(renamed.root, "--all", env);
  assert.strictEqual(bad.status, 1, bad.out);
  assert.match(bad.out, /the UI_NO_REPO_ACCESS baseline adds a new entry for Models\/A\.swift \(17\)/);

  const added = repoWithRatchetedRule(t);
  added.git("update-ref", "refs/heads/dev/build", "HEAD");
  added.git("checkout", "-q", "-b", "lane");
  added.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  added.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  added.put(BASELINE, doc({ ...oldRatchet, ...newEntries }));
  added.git("add", "-A");
  added.git("commit", "-q", "-m", "add");
  const ok = runCheck(added.root, "--all", env);
  assert.strictEqual(ok.status, 0, ok.out);
});

test("--staged: dropping an id from the set while its rule stays still gives no exception for a new id", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["NO_RAW_NOW", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/);
});

// No past instance: a block-commented id is not in the set, so it must not earn the exception.
test("ratchetedIDs: a block-commented id is not read, and --staged gives it no exception", (t) => {
  const withComments = layerConfig(["NO_RAW_NOW"]).replace(
    '"NO_RAW_NOW",\n',
    '"NO_RAW_NOW",\n        /* "UI_NEW_RULE",\n           "UI_OTHER_RULE", */\n        // "UI_THIRD_RULE",\n'
  );
  assert.deepStrictEqual([...ratchetedIDs(withComments)], ["NO_RAW_NOW"]);
  const repo = repoWithConfig(t, ["NO_RAW_NOW"]);
  repo.put(LAYER_CONFIG, withComments);
  repo.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(2\)/);
});

// Review guide-s1 r1 attempt 2: judge by the baseline content. A newly ratcheted id gets no exception when the same
// commit removes or lowers any old entry, however the ids are spelled.
const dead = (id) => `// Renamed from ruleID: "${id}"\n`;

test("--staged: a rename that keeps the old id as a dead set member and a comment, and raises the count, fails", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NO_REPO_ACCESS"]));
  repo.put(RULE_TABLE, dead("UI_NO_REPOSITORY") + ruleTable(["UI_NO_REPO_ACCESS"]));
  repo.put(BASELINE, doc({ UI_NO_REPO_ACCESS: { "Models/A.swift": entry(17), "Models/B.swift": entry(3) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NO_REPO_ACCESS baseline adds a new entry for Models\/A\.swift \(17\)/);
});

test("--staged: a split that lowers an old entry and adds the moved sites under a new id fails", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ UI_NO_REPOSITORY: { "Models/A.swift": entry(10) }, UI_NEW_RULE: { "Models/A.swift": entry(9) } }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 1, result.out);
  assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(9\)/);
});

test("--staged: a new id with an old entry removed or lowered in the same commit fails", (t) => {
  const twoOld = { UI_NO_REPOSITORY: { "Models/A.swift": entry(12), "Models/B.swift": entry(3) } };
  for (const [name, old] of [
    ["entry removed", { UI_NO_REPOSITORY: { "Models/A.swift": entry(12) } }],
    ["id block removed", {}],
    ["count lowered", { UI_NO_REPOSITORY: { "Models/A.swift": entry(12), "Models/B.swift": entry(2) } }],
  ]) {
    const repo = repoWithRatchetedRule(t);
    repo.put(BASELINE, doc(twoOld));
    repo.git("add", "-A");
    repo.git("commit", "-q", "-m", "two old entries");
    repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
    repo.put(RULE_TABLE, ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
    repo.put(BASELINE, doc({ ...old, ...newEntries }));
    repo.git("add", "-A");
    const result = runCheck(repo.root, "--staged");
    assert.strictEqual(result.status, 1, `${name}: ${result.out}`);
    assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/, name);
  }
});

test("--staged: a commit that only lowers or removes old entries passes", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(BASELINE, doc({ UI_NO_REPOSITORY: { "Models/A.swift": entry(10) } }));
  repo.git("add", "-A");
  assert.strictEqual(runCheck(repo.root, "--staged").status, 0, "lowered");
  repo.put(BASELINE, doc({}));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

test("--staged: a rule id that survives only in a comment or a block comment of the head rule sources gives no exception", (t) => {
  for (const hidden of [dead("UI_NO_REPOSITORY"), '/* ruleID: "UI_NO_REPOSITORY" */\n', '/* a /* nested */ ruleID: "UI_NO_REPOSITORY" */\n']) {
    const repo = repoWithRatchetedRule(t);
    repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
    repo.put(RULE_TABLE, hidden + ruleTable(["UI_NEW_RULE"]));
    repo.put(BASELINE, doc({ ...oldRatchet, ...newEntries }));
    repo.git("add", "-A");
    const result = runCheck(repo.root, "--staged");
    assert.strictEqual(result.status, 1, result.out);
    assert.match(result.out, /the UI_NEW_RULE baseline adds a new entry/);
  }
});

test("--staged: a rule id that is a literal in a string with // before it still counts", (t) => {
  const repo = repoWithRatchetedRule(t);
  repo.put(LAYER_CONFIG, layerConfig(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(RULE_TABLE, 'let url = "http://x" // c\n' + ruleTable(["UI_NO_REPOSITORY", "UI_NEW_RULE"]));
  repo.put(BASELINE, doc({ ...oldRatchet, ...newEntries }));
  repo.git("add", "-A");
  const result = runCheck(repo.root, "--staged");
  assert.strictEqual(result.status, 0, result.out);
});

test("--all: a split fails, a plain shrink passes, and a new id beside unchanged entries passes", (t) => {
  const env = { PARENTODO_RATCHET_BASE: "dev/build" };
  const lane = (repo, ids, baseline, rules = ids) => {
    repo.git("update-ref", "refs/heads/dev/build", "HEAD");
    repo.git("checkout", "-q", "-b", "lane");
    repo.put(LAYER_CONFIG, layerConfig(ids));
    repo.put(RULE_TABLE, ruleTable(rules));
    repo.put(BASELINE, doc(baseline));
    repo.git("add", "-A");
    repo.git("commit", "-q", "-m", "lane");
    return runCheck(repo.root, "--all", env);
  };
  const split = lane(repoWithRatchetedRule(t), ["UI_NO_REPOSITORY", "UI_NEW_RULE"], {
    UI_NO_REPOSITORY: { "Models/A.swift": entry(10) },
    UI_NEW_RULE: { "Models/A.swift": entry(9) },
  });
  assert.strictEqual(split.status, 1, split.out);
  assert.match(split.out, /the UI_NEW_RULE baseline adds a new entry for Models\/A\.swift \(9\)/);
  const shrink = lane(repoWithRatchetedRule(t), ["UI_NO_REPOSITORY"], { UI_NO_REPOSITORY: { "Models/A.swift": entry(10) } });
  assert.strictEqual(shrink.status, 0, shrink.out);
  const fresh = lane(repoWithRatchetedRule(t), ["UI_NO_REPOSITORY", "UI_NEW_RULE"], { ...oldRatchet, ...newEntries });
  assert.strictEqual(fresh.status, 0, fresh.out);
  const dried = lane(repoWithRatchetedRule(t), ["UI_NO_REPOSITORY", "UI_NEW_RULE"], { ...oldRatchet, ...newEntries }, ["UI_NEW_RULE"]);
  assert.strictEqual(dried.status, 1, dried.out);
});

test("raised: a renamed file that keeps its count is not a removed old entry, a lowered one is", () => {
  const base = doc({ OLD: { "Models/A.swift": entry(2) } });
  const renames = new Map([["Models/C.swift", "Models/A.swift"]]);
  const moved = doc({ OLD: { "Models/C.swift": entry(2) }, ...newEntries });
  assert.deepStrictEqual(raised(base, moved, renames, new Set(["UI_NEW_RULE"])), []);
  const lowered = doc({ OLD: { "Models/C.swift": entry(1) }, ...newEntries });
  assert.strictEqual(raised(base, lowered, renames, new Set(["UI_NEW_RULE"])).length, 1);
});
