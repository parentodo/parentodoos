"use strict";

// The formal-scheduler cfgs are generated (gen-cfgs.js from cfgs.txt), and check.sh regenerates every cfg and refuses
// any difference before TLC runs (review fsched-pins r2 finding A). A hand edit to a cfg, such as commenting out its
// INVARIANTS block or substituting an invariant, therefore fails by construction. Each case copies the skill folder,
// makes one edit, and requires check.sh --manifest to refuse it.

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const REPO = path.join(__dirname, "..", "..");
const SKILL = path.join(REPO, ".agents", "skills", "formal-scheduler");

function copySkill() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "fsched-manifest-"));
  for (const name of fs.readdirSync(SKILL)) {
    if (/\.(cfg|tla|txt|sh|js)$/.test(name)) fs.copyFileSync(path.join(SKILL, name), path.join(dir, name));
  }
  return dir;
}

function manifest(dir) {
  const r = spawnSync("bash", [path.join(dir, "check.sh"), "--manifest"], {
    encoding: "utf8",
    env: { ...process.env, TLA_TOOLCHAIN: path.join(REPO, "scripts", "verify", "lib", "tla-toolchain.sh") },
  });
  return { status: r.status, output: (r.stdout || "") + (r.stderr || "") };
}

const edit = (dir, file, fn) => fs.writeFileSync(path.join(dir, file), fn(fs.readFileSync(path.join(dir, file), "utf8")));
function refused(dir, pattern) {
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, pattern);
}

test("the committed skill folder passes: every cfg is what cfgs.txt generates", () => {
  const r = manifest(SKILL);
  assert.equal(r.status, 0, r.output);
  assert.match(r.output, /MANIFEST: OK/);
});

test("P1: a cfg whose INVARIANTS block is commented out with (* *) is refused", () => {
  const dir = copySkill();
  edit(dir, "LaunchWipeNoKeep.cfg", (t) => t.replace(/^INVARIANTS\n/m, "(*\nINVARIANTS\n").replace(/^CHECK_DEADLOCK/m, "*)\nCHECK_DEADLOCK"));
  refused(dir, /MANIFEST: LaunchWipeNoKeep\.cfg is not what cfgs\.txt generates/);
});

test("P2: a cfg that redefines an invariant with <- is refused", () => {
  const dir = copySkill();
  edit(dir, "K_Core.cfg", (t) => t.replace(/^CONSTANTS\n/m, "CONSTANTS\n    NoLostChange <- NoDuplicateChannel\n"));
  refused(dir, /MANIFEST: K_Core\.cfg is not what cfgs\.txt generates/);
});

test("a bound cut by hand in a cfg is refused", () => {
  const dir = copySkill();
  edit(dir, "K_Core.cfg", (t) => t.replace(/MaxPasses = 2/, "MaxPasses = 0"));
  refused(dir, /MANIFEST: K_Core\.cfg is not what cfgs\.txt generates/);
});

test("a cfg file that cfgs.txt does not describe is refused", () => {
  const dir = copySkill();
  fs.copyFileSync(path.join(dir, "K_Core.cfg"), path.join(dir, "K_Extra.cfg"));
  refused(dir, /MANIFEST: K_Extra\.cfg is not described in cfgs\.txt/);
});

test("a substitute line is refused: substitutions are not in the cfg schema", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg K_Core\b.*\n)/m, "$1    substitute NoLostChange <- NoDuplicateChannel   # a reason\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: "substitute" is not a key of the cfg schema/);
});

// Review fsched-pins r3 finding 2: TLC's cfg parser is token based, so a constant value that carries "A <- B" is a
// substitution. Every value must have its constant's shape, and no rendered token may hold <-, (*, \* or a newline.
test("a constant value that carries a substitution is refused (the r3 probe)", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg LaunchWipeNoKeep\b[\s\S]*?\n\s+PRIO = )FALSE/m, "$1FALSE NoBlindWipe <- NoDuplicateChannel"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: PRIO = FALSE NoBlindWipe <- NoDuplicateChannel is not a boolean/);
});

test("a key the cfg schema does not name is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg K_Core\b.*\n)/m, "$1    MaxSomething = 1\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: "MaxSomething" is not a key of the cfg schema/);
});

test("a constraint operand that is not a plain identifier is refused", () => {
  // Since review r5 the operand lives in gen-cfgs.js's CONSTRAINTS schema, not in cfgs.txt.
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace('CodeTodayRace: ["OnlyReadyStarts"', 'CodeTodayRace: ["OnlyReadyStarts \\\\*"'));
  refused(dir, /MANIFEST: gen-cfgs\.js CONSTRAINTS gives CodeTodayRace OnlyReadyStarts \\\*, which is not a state constraint/);
});

test("a note that could open a TLC comment or a substitution is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg K_Core\b.*\n)/m, "$1    note see (* here\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: a note may not hold <-, \(\*, \*\) or \\\*/);
});

test("a cfg in cfgs.txt with no expected.txt row is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t.replace(/^LaunchWipeNoKeep .*\n/m, ""));
  refused(dir, /MANIFEST: LaunchWipeNoKeep has no row in expected\.txt/);
});

test("an expected.txt row whose cfg is gone is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t + "K_Gone  pass  auto  fast\n");
  refused(dir, /MANIFEST: expected\.txt names K_Gone, which cfgs\.txt does not describe/);
});

test("an invariant mutations.txt kills with but cfgs.txt does not list is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(invariants .*) NoBlindWipe\b/m, "$1"));
  refused(dir, /MANIFEST: mutations\.txt kills with NoBlindWipe, which cfgs\.txt does not list/);
});

test("an invariant listed but not defined in the model is refused", () => {
  const dir = copySkill();
  edit(dir, "RescheduleCoordinator.tla", (t) => t.replace(/^NoLostDay ==/m, "NoLostDayRenamed =="));
  refused(dir, /MANIFEST: cfgs\.txt lists NoLostDay, which RescheduleCoordinator\.tla does not define/);
});

test("an expected failure moved out of the fast set is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t.replace(/^(LaunchWipeNoKeep\s+NoBlindWipe\s+1\s+)fast/m, "$1deep"));
  refused(dir, /MANIFEST: LaunchWipeNoKeep expects NoBlindWipe but is not in the fast set/);
});

// Review fsched-pins r4 finding 1: TLC's tokenizer ends a \* comment at a CR, so a CR inside a note injected any
// directive ("CONSTRAINT Init") with the manifest OK. cfgs.txt must be UTF-8 with no control byte but tab and LF,
// and notes never reach a cfg.
test("a CR inside a cfgs.txt note is refused (the r4 probe)", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg DayRefresh\b.*\n)/m, "$1    note same bounds as before\rCONSTRAINT Init\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: byte 0x0d is a control character/);
});

test("a cfgs.txt that is not UTF-8 is refused", () => {
  const dir = copySkill();
  const bytes = fs.readFileSync(path.join(dir, "cfgs.txt"));
  fs.writeFileSync(path.join(dir, "cfgs.txt"), Buffer.concat([bytes, Buffer.from([0x23, 0x20, 0xff, 0x0a])]));
  refused(dir, /MANIFEST: cfgs\.txt is not valid UTF-8/);
});

test("notes never reach a cfg: a cfg holds only a fixed comment with the notes' hash", () => {
  const text = fs.readFileSync(path.join(SKILL, "LaunchWipeNoKeep.cfg"), "utf8");
  assert.doesNotMatch(text, /S6, S7 and S8 without S8b/);
  assert.match(text, /^\\\* notes: in cfgs\.txt, sha256 [0-9a-f]{12}$/m);
});

test("a repeated omitset or invariants line is refused", () => {
  // Since review r5 omit sets live in gen-cfgs.js's OMITS schema; cfgs.txt keeps only the invariants line.
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(invariants .*\n)/m, "$1invariants NoDuplicateChannel\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: the invariants line is given twice/);
});

test("an omit set that a cfg's constants contradict is refused (r5: noday on a cfg that has days and dayArm)", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace('cfgs: ["ActivationCtxFix"', 'cfgs: ["DayRefresh", "ActivationCtxFix"'));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: DayRefresh omits NoStaleDayWhileReady \(omit set noday\), but its constants break the set's reason/);
});

test("check.sh refuses a cfg that holds a keyword outside the allowed set, as a second line on the output", () => {
  const dir = copySkill();
  edit(dir, "K_Core.cfg", (t) => t + "VIEW GraphView\n");
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /CFG-OUTPUT: K_Core\.cfg holds VIEW/);
});

// Review fsched-pins r5: a weakening knob may exist only where the schema names it. Omit sets and CONSTRAINT lines
// are fixed in gen-cfgs.js by cfg name, each with its reason; cfgs.txt cannot add one. Every pass cfg names a mutant
// it must fail (check.sh runs it), so a knob that empties a cfg shows as a red run.
test("r5 probe: constraint Init on DayRefresh is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg DayRefresh\b.*\n)/m, "$1    constraint Init   # same bounds as before\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: "constraint" is not a key of the cfg schema/);
});

test("r5 probe: omit=noday on DayRefresh is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^cfg DayRefresh\b.*$/m, "cfg DayRefresh omit=noday"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: "cfg DayRefresh omit=noday" is not "cfg <Name> \[export\]"/);
});

test("a CONSTRAINT in any cfg but CodeTodayRace and CodeTodayDrop is refused on the output", () => {
  const dir = copySkill();
  edit(dir, "K_Core.cfg", (t) => t.replace(/^CHECK_DEADLOCK/m, "CONSTRAINT\n    OnlyReadyStarts\nCHECK_DEADLOCK"));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /CFG-OUTPUT: K_Core\.cfg holds CONSTRAINT, which only CodeTodayRace and CodeTodayDrop may hold/);
});

test("a pass cfg that names no mutant is refused", () => {
  // Since review r6 the cfg-to-mutant pairs live in gen-cfgs.js's MUTANTS schema.
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace(/^  K_Perm: \[.*\],\n/m, ""));
  refused(dir, /MANIFEST: K_Perm passes in expected\.txt but MUTANTS names no mutant for it/);
});

test("a mutant that mutations.txt does not hold, or a control block, is refused", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace(/^  K_Perm: \[\["M2", "QuiescentDeniedEmpty"\]\],$/m, '  K_Perm: [["M5", "QuiescentDeniedEmpty"]],'));
  refused(dir, /MANIFEST: K_Perm's mutant M5 is a control block/);
});

// Review fsched-pins r6: the vacuity run must fail on the exact invariant its block names, the cfg-to-mutant pairs
// and the fast set are fixed in the schema, constants have per-cfg floors, and a policy change prints a summary.
test("r6 probe: lowering a bound below its floor is refused (DayRefresh MaxDays 1 -> 0)", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/(cfg DayRefresh\n(?:    .*\n)*?    MaxDays = )1/, "$10"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: DayRefresh MaxDays = 0 is below its floor 1/);
});

test("r6 probe: a mutant named in cfgs.txt is refused (the pairs are in the schema)", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(cfg DayRefresh\n)/m, "$1    mutant M18\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: "mutant" is not a key of the cfg schema/);
});

test("a MUTANTS pair whose invariant is not the one its block names is refused", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace(/^  DayRefresh: \[\["M20", "NoStaleDayWhileReady"\]\],$/m, '  DayRefresh: [["M18", "NoStaleDayWhileReady"]],'));
  refused(dir, /MANIFEST: DayRefresh's mutant M18 names NoBlindWipe in mutations\.txt, not NoStaleDayWhileReady/);
});

test("every invariant must be the target of a fast pass cfg's mutant", () => {
  const dir = copySkill();
  // Every pair that targets NoLostChange goes (K_Core's M13 and the seed fingerprints' M13 and M14).
  edit(dir, "gen-cfgs.js", (t) => t.replace(/, \["M1[34]", "NoLostChange"\]/g, ""));
  refused(dir, /MANIFEST: no fast pass cfg's mutant targets NoLostChange/);
});

test("r6 probe: a fixed fast cfg moved to deep is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t.replace(/^(DayRefresh\s+pass\s+auto\s+)fast/m, "$1deep"));
  refused(dir, /MANIFEST: DayRefresh must stay in the fast set \(gen-cfgs\.js FAST\)/);
});

test("a policy change prints a one-line summary of what got weaker", () => {
  const dir = copySkill();
  const git = (...args) => spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" });
  git("init", "-q"); git("add", "-A");
  git("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-qm", "base");
  git("branch", "dev/build");
  edit(dir, "gen-cfgs.js", (t) => t.replace(/cfgs: \["ActivationCtxFix"/, 'cfgs: ["DayRefreshSuspendedCopy", "ActivationCtxFix"').replace(/^(  K_Core: \[.*)\]\],$/m, "$1], [\"M11\", \"QuiescentClaimsMatchOS\"]],"));
  edit(dir, "cfgs.txt", (t) => t.replace(/(cfg K_Fail\n(?:    .*\n)*?    MaxPasses = )(\d+)/, (m, a, b) => a + (Number(b) + 1)));
  const r = manifest(dir);
  assert.match(r.output, /POLICY: K_Fail MaxPasses \d+ -> \d+ \(stronger\)/, r.output);
  assert.match(r.output, /POLICY: K_Core gains mutant M11 \(QuiescentClaimsMatchOS\)/, r.output);
});

// Review fsched-pins r7: POLICY compares with the merge base with dev/build and covers a CONSTRAINT operand and a
// rewritten mutant body; a mutant may not rewrite an invariant; FAST names need a fast row; every row has a DISTINCT.
function gitCopy() {
  const dir = copySkill();
  const git = (...args) => spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" });
  git("init", "-q"); git("add", "-A");
  git("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-qm", "base");
  git("branch", "dev/build");
  git("checkout", "-qb", "lane");
  git("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-q", "--allow-empty", "-m", "lane work");
  return { dir, git };
}

test("r7 probe: a mutant whose old text rewrites an invariant's definition is refused", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace('CodeTodayDrop: ["OnlyReadyStarts"', 'CodeTodayDrop: ["Quiescent"'));
  edit(dir, "mutations.txt", (t) => t.replace(/(## M2 [^\n]*\n)[\s\S]*?(?=\n## )/, "$1--- old\nQuiescentDeniedEmpty ==\n+++ new\nQuiescentDeniedEmpty == gen = 1\nQDE0 ==\n"));
  refused(dir, /MANIFEST: mutations\.txt block M2 rewrites the definition of invariant QuiescentDeniedEmpty/);
});

test("POLICY compares with the merge base with dev/build: a committed change on the lane still prints", () => {
  const { dir, git } = gitCopy();
  edit(dir, "cfgs.txt", (t) => t.replace(/(cfg K_Fail\n(?:    .*\n)*?    MaxPasses = )(\d+)/, (m, a, b) => a + (Number(b) + 1)));
  spawnSync("node", [path.join(dir, "gen-cfgs.js")], { encoding: "utf8" });
  git("add", "-A"); git("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-qm", "raise a bound");
  const r = manifest(dir);
  assert.match(r.output, /POLICY: base [0-9a-f]{12} \(merge base with dev\/build\)/, r.output);
  assert.match(r.output, /POLICY: K_Fail MaxPasses \d+ -> \d+ \(stronger\)/, r.output);
});

test("POLICY reads dev/build as a branch: a tag named dev/build at the lane head does not hide a committed change", () => {
  const { dir, git } = gitCopy();
  const base = git("rev-parse", "refs/heads/dev/build").stdout.trim();
  edit(dir, "cfgs.txt", (t) => t.replace(/(cfg K_Fail\n(?:    .*\n)*?    MaxPasses = )(\d+)/, (m, a, b) => a + (Number(b) + 1)));
  spawnSync("node", [path.join(dir, "gen-cfgs.js")], { encoding: "utf8" });
  git("add", "-A"); git("-c", "user.name=t", "-c", "user.email=t@x", "commit", "-qm", "raise a bound");
  git("tag", "dev/build");
  git("tag", "origin/dev/build");
  let r = manifest(dir);
  assert.match(r.output, new RegExp("POLICY: base " + base.slice(0, 12) + " \\(merge base with dev/build\\)"), r.output);
  assert.match(r.output, /POLICY: K_Fail MaxPasses \d+ -> \d+ \(stronger\)/, r.output);
  git("update-ref", "refs/remotes/origin/dev/build", base);
  git("branch", "-D", "dev/build");
  r = manifest(dir);
  assert.match(r.output, new RegExp("POLICY: base " + base.slice(0, 12) + " \\(merge base with origin/dev/build\\)"), "with no local dev/build, origin's branch is the base, not the tag: " + r.output);
  assert.match(r.output, /POLICY: K_Fail MaxPasses \d+ -> \d+ \(stronger\)/, r.output);
});

test("POLICY prints a CONSTRAINT operand change and a rewritten mutant block", () => {
  const { dir } = gitCopy();
  edit(dir, "gen-cfgs.js", (t) => t.replace('CodeTodayDrop: ["OnlyReadyStarts"', 'CodeTodayDrop: ["Quiescent"'));
  edit(dir, "mutations.txt", (t) => t.replace(/(## M2 [^\n]*\n)/, "$1\n"));
  spawnSync("node", [path.join(dir, "gen-cfgs.js")], { encoding: "utf8" });
  const r = manifest(dir);
  assert.match(r.output, /POLICY: CodeTodayDrop CONSTRAINT \{OnlyReadyStarts\} -> \{Quiescent\} \(weaker unless removed\)/, r.output);
  assert.match(r.output, /POLICY: mutations\.txt block M2 changed \(weaker unless reviewed\)/, r.output);
});

test("r7 N1: a FAST cfg turned into an export cfg without its fast row is refused", () => {
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^cfg CodeTodayRace$/m, "cfg CodeTodayRace export"));
  edit(dir, "expected.txt", (t) => t.replace(/^CodeTodayRace .*\n/m, ""));
  refused(dir, /MANIFEST: gen-cfgs\.js FAST names CodeTodayRace, which has no fast row in expected\.txt/);
});

test("every expected.txt row has a recorded distinct-state count", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace(/^  CodeTodayDrop: \d+,\n/m, ""));
  refused(dir, /MANIFEST: CodeTodayDrop has no recorded distinct-state count in gen-cfgs\.js DISTINCT/);
});

test("r8 probe: a recorded distinct count that is not a positive safe integer is refused (1e21 would disable the floor)", () => {
  const dir = copySkill();
  edit(dir, "gen-cfgs.js", (t) => t.replace(/^  CodeTodayDrop: 401697,$/m, "  CodeTodayDrop: 1e21,"));
  refused(dir, /MANIFEST: gen-cfgs\.js DISTINCT gives CodeTodayDrop 1e\+21, which is not a positive safe integer/);
});
