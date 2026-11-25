"use strict";

// check.sh --manifest (.agents/skills/formal-scheduler): the gate runs check.sh with the fast set only, so a cfg, an
// invariant or an expected.txt row that silently disappears would leave it green (review fsched-pins finding 5).
// Each case copies the skill folder, makes one such edit, and requires the manifest check to refuse it.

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
    if (/\.(cfg|tla|txt|sh)$/.test(name)) fs.copyFileSync(path.join(SKILL, name), path.join(dir, name));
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

test("the committed skill folder passes the manifest check", () => {
  const r = manifest(SKILL);
  assert.equal(r.status, 0, r.output);
  assert.match(r.output, /MANIFEST: OK/);
});

test("a cfg with no expected.txt row is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t.replace(/^LaunchWipeNoKeep .*\n/m, ""));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: LaunchWipeNoKeep\.cfg has no row in expected\.txt/);
});

test("an expected.txt row whose cfg is gone is refused", () => {
  const dir = copySkill();
  fs.rmSync(path.join(dir, "K_Fail.cfg"));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: expected\.txt names K_Fail, which has no K_Fail\.cfg/);
});

test("an invariant dropped from the cfgs is refused (the reviewer's NoBlindWipe probe)", () => {
  const dir = copySkill();
  for (const name of fs.readdirSync(dir).filter((n) => n.endsWith(".cfg") && n !== "LaunchWipeNoKeep.cfg")) {
    edit(dir, name, (t) => t.replace(/^\s+NoBlindWipe\n/m, ""));
  }
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: K_Core\.cfg does not check NoBlindWipe/);
});

test("an invariant dropped from invariants.txt while mutations.txt still kills with it is refused", () => {
  const dir = copySkill();
  edit(dir, "invariants.txt", (t) => t.replace(/ NoBlindWipe\b/, ""));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: mutations\.txt kills with NoBlindWipe, which invariants\.txt does not list/);
});

test("an invariant listed but not defined in the model is refused", () => {
  const dir = copySkill();
  edit(dir, "RescheduleCoordinator.tla", (t) => t.replace(/^NoLostDay ==/m, "NoLostDayRenamed =="));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: invariants\.txt lists NoLostDay, which RescheduleCoordinator\.tla does not define/);
});

test("an expected failure moved out of the fast set is refused", () => {
  const dir = copySkill();
  edit(dir, "expected.txt", (t) => t.replace(/^(LaunchWipeNoKeep\s+NoBlindWipe\s+1\s+)fast/m, "$1deep"));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: LaunchWipeNoKeep expects NoBlindWipe but is not in the fast set/);
});

test("an omission with no matching cfg change is refused, so omit lines cannot drift from the cfgs", () => {
  const dir = copySkill();
  edit(dir, "K_Perm.cfg", (t) => t.replace(/^(\s+)NoBlindWipe\n/m, "$1NoBlindWipe\n$1NoStaleDayWhileReady\n"));
  const r = manifest(dir);
  assert.equal(r.status, 1, r.output);
  assert.match(r.output, /MANIFEST: K_Perm\.cfg checks NoStaleDayWhileReady, which invariants\.txt omits for it/);
});
