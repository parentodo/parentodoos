const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check } = require("./check-skill-links");

const repo = path.join(__dirname, "..", "..");

function tree(skills) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "skill-links-"));
  for (const name of skills) {
    fs.mkdirSync(path.join(root, ".agents", "skills", name), { recursive: true });
    fs.writeFileSync(path.join(root, ".agents", "skills", name, "SKILL.md"), "---\nname: " + name + "\n---\n");
  }
  return root;
}

test("fails on the 531a63e8 layout: skills in .agents/skills and no .claude/skills at all", () => {
  const root = tree(["verify-todo-lifecycle", "formal-scheduler"]);
  const violations = check(root, { requireTracked: false });
  assert.equal(violations.length, 2);
  assert.equal(
    violations[0],
    "SKILLS-LINKED: .agents/skills/formal-scheduler is not linked in .claude/skills, so Claude sessions cannot load it at .claude/skills/formal-scheduler:1. Fix: ln -sfn ../../.agents/skills/formal-scheduler .claude/skills/formal-scheduler && git add .claude/skills/formal-scheduler.",
  );
});

test("fails on a copied folder and on a dangling link", () => {
  const root = tree(["local-build"]);
  fs.mkdirSync(path.join(root, ".claude", "skills", "local-build"), { recursive: true });
  fs.symlinkSync("../../.agents/skills/gone", path.join(root, ".claude", "skills", "gone"));
  const violations = check(root, { requireTracked: false }).join("\n");
  assert.match(violations, /local-build is not a symlink/);
  assert.match(violations, /\.claude\/skills\/gone points to no skill/);
});

test("passes on today's tree, every link tracked", () => {
  assert.deepEqual(check(repo), []);
});
