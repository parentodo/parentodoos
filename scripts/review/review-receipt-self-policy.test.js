const assert = require("node:assert/strict");
const test = require("node:test");
const { scenario, recordSelf } = require("./review-receipt.fixture.js");

for (const file of [
  "functions/README.md",
  "README.md",
  "GLOSSARY.md",
  ".agents/skills/x/SKILL.md",
  ".claude/settings.json",
  "AGENTS.md",
  "CLAUDE.md",
  "scripts/AGENTS.md",
  "parentodo-ios/ParentodoTests/AGENTS.md",
  "docs/AGENTS.md",
  "docs/sub/CLAUDE.md",
  "docs/agents/issue-tracker.md",
  "docs/.obsidian/app.json",
  "docs/skills/x.md",
  "docs/a/hooks/x.md",
  "docs/.claude/settings.json",
  "docs/x/.agents/skills.md",
]) {
  test(`self receipt refused: ${file} is policy or configuration, not a doc`, (t) => {
    const { repo, base, head } = scenario(t, null, { [file]: "x\n" });
    const recorded = recordSelf(repo, `${base}..${head}`);
    assert.notEqual(recorded.status, 0, "record --self must refuse a policy path");
    assert.ok(recorded.stderr.includes(file), `${file} missing from: ${recorded.stderr}`);
  });
}
