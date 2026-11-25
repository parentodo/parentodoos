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
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/constraint OnlyReadyStarts /, "constraint OnlyReadyStarts\\* "));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: constraint OnlyReadyStarts\\\* is not a plain identifier/);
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
  const dir = copySkill();
  edit(dir, "cfgs.txt", (t) => t.replace(/^(omitset noday .*\n)/m, "$1omitset noday NoStaleDayWhileReady NoLostChange   # r\n"));
  refused(dir, /MANIFEST: cfgs\.txt:\d+: omitset noday is defined twice/);
});

test("check.sh refuses a cfg that holds a keyword outside the allowed set, as a second line on the output", () => {
  const dir = copySkill();
  edit(dir, "K_Core.cfg", (t) => t + "VIEW GraphView\n");
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /CFG-OUTPUT: K_Core\.cfg holds VIEW/);
});
