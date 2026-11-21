#!/usr/bin/env node
// SKILLS-LINKED: every project skill in .agents/skills/<name> needs a tracked symlink
// .claude/skills/<name> -> ../../.agents/skills/<name>, or Claude Code sessions in a fresh
// clone or worktree cannot load it. Dangling links fail too.
//   node scripts/verify/check-skill-links.js [--root <dir>]
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

function tracked(root) {
  const result = spawnSync("git", ["-C", root, "ls-files", "-z", "--", ".claude/skills"], { encoding: "utf8" });
  if (result.status !== 0) return null;
  return new Set(result.stdout.split("\0").filter(Boolean));
}

function check(root, { requireTracked = true } = {}) {
  const out = [];
  const skillsDir = path.join(root, ".agents", "skills");
  const linkDir = path.join(root, ".claude", "skills");
  const names = fs.existsSync(skillsDir)
    ? fs.readdirSync(skillsDir).filter((n) => fs.existsSync(path.join(skillsDir, n, "SKILL.md"))).sort()
    : [];
  const inGit = requireTracked ? tracked(root) : null;
  for (const name of names) {
    const rel = ".claude/skills/" + name;
    const link = path.join(linkDir, name);
    const want = "../../.agents/skills/" + name;
    const fix = "ln -sfn " + want + " " + rel + " && git add " + rel;
    let stat = null;
    try { stat = fs.lstatSync(link); } catch {}
    if (!stat) {
      out.push("SKILLS-LINKED: .agents/skills/" + name + " is not linked in .claude/skills, so Claude sessions cannot load it at " + rel + ":1. Fix: " + fix + ".");
      continue;
    }
    if (!stat.isSymbolicLink() || fs.readlinkSync(link) !== want) {
      out.push("SKILLS-LINKED: " + rel + " is not a symlink to " + want + " at " + rel + ":1. Fix: rm -rf " + rel + " && " + fix + ".");
      continue;
    }
    if (inGit && !inGit.has(rel)) {
      out.push("SKILLS-LINKED: " + rel + " exists here but is not tracked, so other clones do not get it at " + rel + ":1. Fix: git add " + rel + ".");
    }
  }
  for (const name of fs.existsSync(linkDir) ? fs.readdirSync(linkDir).sort() : []) {
    if (!names.includes(name)) {
      const rel = ".claude/skills/" + name;
      out.push("SKILLS-LINKED: " + rel + " points to no skill in .agents/skills at " + rel + ":1. Fix: git rm " + rel + " (or restore .agents/skills/" + name + "/SKILL.md).");
    }
  }
  return out;
}

module.exports = { check };

if (require.main === module) {
  const at = process.argv.indexOf("--root");
  const root = at === -1 ? path.join(__dirname, "..", "..") : path.resolve(process.argv[at + 1]);
  const violations = check(root);
  for (const v of violations) console.error(v);
  process.exit(violations.length ? 1 : 0);
}
