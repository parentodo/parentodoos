const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const script = path.join(__dirname, "link-skills.sh");

function makeRepo(t, skills = ["alpha", "beta"]) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "link-skills-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "scripts/agent"), { recursive: true });
  fs.copyFileSync(script, path.join(root, "scripts/agent/link-skills.sh"));
  for (const name of skills) {
    fs.mkdirSync(path.join(root, ".agents/skills", name), { recursive: true });
    fs.writeFileSync(path.join(root, ".agents/skills", name, "SKILL.md"), `# ${name}\n`);
  }
  return root;
}

function run(root, ...args) {
  return spawnSync("bash", [path.join(root, "scripts/agent/link-skills.sh"), ...args], { encoding: "utf8" });
}

const link = (root, name) => path.join(root, ".claude/skills", name);

test("claude mode links every skill with a relative symlink and a second run changes nothing", (t) => {
  const root = makeRepo(t);
  assert.equal(run(root, "claude").status, 0);
  assert.equal(fs.readlinkSync(link(root, "alpha")), "../../.agents/skills/alpha");
  assert.ok(fs.existsSync(path.join(link(root, "beta"), "SKILL.md")));
  const before = fs.lstatSync(link(root, "alpha")).ino;
  assert.equal(run(root, "claude").status, 0);
  assert.equal(fs.lstatSync(link(root, "alpha")).ino, before);
  assert.equal(run(root, "claude", "--check").status, 0);
});

test("--check lists a missing and a stale link, exits 1 and changes nothing", (t) => {
  const root = makeRepo(t);
  fs.mkdirSync(path.join(root, ".claude/skills"), { recursive: true });
  fs.symlinkSync("../../elsewhere", link(root, "alpha"));
  const result = run(root, "claude", "--check");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /LINK-SKILLS: stale: \.claude\/skills\/alpha/);
  assert.match(result.stderr, /LINK-SKILLS: missing: \.claude\/skills\/beta/);
  assert.match(result.stderr, /Fix: run scripts\/agent\/link-skills\.sh claude/);
  assert.equal(fs.readlinkSync(link(root, "alpha")), "../../elsewhere");
  assert.equal(fs.existsSync(link(root, "beta")), false);
});

test("claude mode repairs a stale link and removes a link whose skill is gone", (t) => {
  const root = makeRepo(t);
  fs.mkdirSync(path.join(root, ".claude/skills"), { recursive: true });
  fs.symlinkSync("../../elsewhere", link(root, "alpha"));
  fs.symlinkSync("../../.agents/skills/gone", link(root, "gone"));
  assert.equal(run(root, "claude").status, 0);
  assert.equal(fs.readlinkSync(link(root, "alpha")), "../../.agents/skills/alpha");
  assert.throws(() => fs.lstatSync(link(root, "gone")));
});

test("claude mode refuses to overwrite a real directory and says how to fix it", (t) => {
  const root = makeRepo(t);
  fs.mkdirSync(link(root, "alpha"), { recursive: true });
  const result = run(root, "claude");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /LINK-SKILLS: \.claude\/skills\/alpha is a real file or directory.*Fix: move it to \.agents\/skills\/alpha/);
  assert.equal(fs.lstatSync(link(root, "alpha")).isDirectory(), true);
});

test("pi and prime-agent modes only verify .agents/skills and create nothing", (t) => {
  const root = makeRepo(t);
  for (const mode of ["pi", "prime-agent"]) {
    const result = run(root, mode);
    assert.equal(result.status, 0);
    assert.match(result.stdout, new RegExp(`${mode}: reads \\.agents/skills itself`));
  }
  assert.equal(fs.existsSync(path.join(root, ".claude")), false);
  assert.equal(fs.existsSync(path.join(root, ".pi")), false);
});

test("pi mode fails when .agents/skills has no skill directory", (t) => {
  const root = makeRepo(t, []);
  const result = run(root, "pi", "--check");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /LINK-SKILLS: .*\.agents\/skills does not exist.*Fix: run this inside a parentodoos checkout/);
});

test("an unknown mode prints usage and exits 2", (t) => {
  const result = run(makeRepo(t), "vim");
  assert.equal(result.status, 2);
  assert.match(result.stderr, /usage: scripts\/agent\/link-skills\.sh/);
});
