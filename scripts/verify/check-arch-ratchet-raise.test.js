"use strict";

const test = require("node:test");
const assert = require("node:assert");
const { execFileSync, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { raised, parseRenames } = require("./check-arch-ratchet-raise");

const SCRIPT = path.join(__dirname, "check-arch-ratchet-raise.js");
const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const SOURCES = "parentodo-ios/Parentodo/Sources";
const RULE_SET = "parentodo-ios/ArchitectureRules/Sources/architecture-check/LayerConfig+Sources.swift";
const today = fs.readFileSync(path.join(__dirname, "..", "..", BASELINE), "utf8");
const entry = (count) => ({ count, reason: "old" });
const doc = (rules) => JSON.stringify({ rules });

// A hook may run this test with GIT_DIR and GIT_INDEX_FILE set; they must not reach the scratch repos.
const cleanEnv = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_")));

/** A scratch repo whose first commit, on branch `branch`, holds Models/A.swift and a baseline of one site. */
function scratchRepo(t, branch) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ratchet-raise-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) =>
    execFileSync("git", ["-c", "core.hooksPath=/dev/null", "-c", "user.name=t", "-c", "user.email=t@t", ...args], {
      cwd: root,
      env: cleanEnv,
      encoding: "utf8",
    });
  const put = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), text);
  };
  git("init", "-q", "-b", branch);
  put(`${SOURCES}/Models/A.swift`, "struct A {\n    let made = Date()\n    let name = \"a\"\n    let size = 1\n}\n");
  put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) } }));
  put(RULE_SET, 'extension LayerConfig {\n    static let ratchetedRuleIDs: Set<String> = ["NO_RAW_NOW"]\n}\n');
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  return { root, git, put };
}

function runCheck(root, mode, env = {}) {
  const result = spawnSync("node", [SCRIPT, mode], { env: { ...cleanEnv, PARENTODO_CHECK_ROOT: root, ...env }, encoding: "utf8" });
  return { status: result.status, out: result.stdout + result.stderr };
}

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

// S1 of the Guide park: the four UI rules arrive with a baseline of today's violations. A rule the same landing adds
// to ratchetedRuleIDs has no old sites to go down, so its entries are allowed there and nowhere else.
test("a rule newly added to ratchetedRuleIDs may bring its baseline; an old or zero-entry rule may not", () => {
  const fresh = doc({ UI_NO_GUIDE_STATE: { "Views/GuideDetailView.swift": entry(12) } });
  assert.deepStrictEqual(raised(doc({}), fresh, new Map(), new Set(["UI_NO_GUIDE_STATE"])), []);
  assert.strictEqual(raised(doc({}), fresh).length, 1, "without the rule in the same landing the new entry is still refused");
  const old = raised(doc({ NO_RAW_NOW: { "Models/A.swift": entry(2) } }), doc({ NO_RAW_NOW: { "Models/A.swift": entry(3) } }), new Map(), new Set(["NO_RAW_NOW"]));
  assert.strictEqual(old.length, 1, "the exception covers new rule ids only");
  const zero = raised(doc({ VIEW_NO_SWALLOWED_ASYNC_ERROR: {} }), doc({ VIEW_NO_SWALLOWED_ASYNC_ERROR: { "Models/B.swift": entry(1) } }));
  assert.strictEqual(zero.length, 1, "a ratcheted rule that already has a (zero-entry) baseline gains no entry");
});

test("--staged lets a new rule id in only when the same commit adds it to ratchetedRuleIDs", (t) => {
  const baseline = doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, UI_NO_GUIDE_STATE: { "Views/GuideDetailView.swift": entry(12) } });
  const withRule = scratchRepo(t, "dev/build");
  withRule.put(BASELINE, baseline);
  withRule.put(RULE_SET, 'extension LayerConfig {\n    static let ratchetedRuleIDs: Set<String> = ["NO_RAW_NOW", "UI_NO_GUIDE_STATE"]\n}\n');
  withRule.git("add", "-A");
  const passed = runCheck(withRule.root, "--staged");
  assert.strictEqual(passed.status, 0, passed.out);

  // Review 2026-12-01: quoting the id in any added source line was enough. It must be in ratchetedRuleIDs.
  const quoted = scratchRepo(t, "dev/build");
  quoted.put(BASELINE, baseline);
  quoted.put("parentodo-ios/ArchitectureRules/Sources/architecture-check/Notes.swift", 'let uiGuideState = "UI_NO_GUIDE_STATE"\n');
  quoted.git("add", "-A");
  const refused = runCheck(quoted.root, "--staged");
  assert.strictEqual(refused.status, 1, refused.out);
  assert.match(refused.out, /ARCH_RATCHET_RAISED: the UI_NO_GUIDE_STATE baseline adds a new entry/);

  // The rule is already ratcheted with a zero-entry baseline, and its id is quoted in the staged sources.
  const zero = scratchRepo(t, "dev/build");
  zero.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, VIEW_NO_SWALLOWED_ASYNC_ERROR: {} }));
  zero.put(RULE_SET, 'extension LayerConfig {\n    static let ratchetedRuleIDs: Set<String> = ["NO_RAW_NOW", "VIEW_NO_SWALLOWED_ASYNC_ERROR"]\n}\n');
  zero.git("commit", "-qam", "the rule arrives with no sites");
  zero.put(BASELINE, doc({ NO_RAW_NOW: { "Models/A.swift": entry(1) }, VIEW_NO_SWALLOWED_ASYNC_ERROR: { "Models/B.swift": entry(1) } }));
  zero.put("parentodo-ios/ArchitectureRules/Sources/architecture-check/Notes.swift", 'let swallowed = "VIEW_NO_SWALLOWED_ASYNC_ERROR"\n');
  zero.git("add", "-A");
  const zeroed = runCheck(zero.root, "--staged");
  assert.strictEqual(zeroed.status, 1, zeroed.out);
  assert.match(zeroed.out, /ARCH_RATCHET_RAISED: the VIEW_NO_SWALLOWED_ASYNC_ERROR baseline adds a new entry/);
});
