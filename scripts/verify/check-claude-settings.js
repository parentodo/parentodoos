#!/usr/bin/env node
// CLAUDE-SETTINGS: the committed .claude/settings.json applies to every contributor's session
// (the designer's too), so it may not pre-approve dangerous commands or foreign paths, and its
// safety hooks must exist, stay wired and fail closed.
//   node scripts/verify/check-claude-settings.js [--root <dir>]
"use strict";
const fs = require("node:fs");
const { isDeepStrictEqual } = require("node:util");
const path = require("node:path");

const BANNED_ALLOWS = [
  [/\b(python3?|ruby|perl)\s+-[ce]\b|\bnode\s+-(e|p)\b|\b(ba|z)?sh\s+-c\b/, "pre-approves inline interpreter code, which can run anything"],
  [/\bgh\s+(pr|api|repo|release)\b/, "pre-approves gh commands that can merge, release or rewrite the repo"],
  [/\bgit\s+(commit|push|merge|reset|rebase)\b/, "pre-approves a git write"],
  [/(^|[\s(\/])xcodebuild\b/, "pre-approves raw xcodebuild, which skips the scripts/build wrappers"],
  [/\b(firebase|fastlane|gcloud|gsutil)\b|tf-deploy|release-verify/, "pre-approves a deploy or release tool"],
  [/\/Users\/[^/\s)]+\/|\/home\/[^/\s)]+\//, "names one person's home folder, which does not exist on other Macs"],
  [/^Bash(\(\*\))?$/, "pre-approves every shell command"],
];
const PLAYBOOK_GATE = ".claude/hooks/poteto-playbook-gate.sh";
// The row's whole value is its stdout, so only this exact handler counts: another command, type, timeout, async or args field can stop the warning from ever reaching the session.
const SESSION_HOME_HANDLER = { type: "command", command: 'bash "$CLAUDE_PROJECT_DIR"/scripts/verify/check-session-home.sh "$CLAUDE_PROJECT_DIR" || echo "SESSION-HOME: check-session-home.sh could not run, so this folder\'s hooks were not compared"' };
// [event, matcher, script, arguments, exact handler (optional)]. The SessionStart hook installs the git hooks in every new clone or worktree.
const REQUIRED_HOOKS = [
  ["PreToolUse", "Bash", ".claude/hooks/bash-guard.sh", ""],
  ["PreToolUse", "Write|Edit|MultiEdit", ".claude/hooks/axiom-routing-gate.sh", ""],
  ["PostToolUse", "Read", ".claude/hooks/axiom-routing-gate.sh", ""],
  ["SessionStart", "startup|resume", "scripts/install-git-hooks.sh", " --ensure || exit 2"],
  ["SessionStart", "startup|resume|clear|compact|fork", "scripts/verify/check-session-home.sh", "", SESSION_HOME_HANDLER],
  ["PostToolUse", "Skill", PLAYBOOK_GATE, ""],
  ["PostToolUse", "Read", PLAYBOOK_GATE, ""],
  ["PreToolUse", "Write|Edit|MultiEdit|NotebookEdit", PLAYBOOK_GATE, ""],
  ["SessionStart", "compact", PLAYBOOK_GATE, ""],
];
const OFF_SWITCH = [
  /\[\s*"?\$\{?[A-Za-z_][A-Za-z0-9_]*(:-)?\}?"?\s*==?\s*"?(off|0|false|skip|disable[d]?)"?\s*\]\s*&&\s*exit\s+0/,
  /[A-Z_]{4,}=(off|0|false|skip)\b/,
];

function lineOf(text, needle) {
  const index = text.indexOf(needle);
  return index === -1 ? 1 : text.slice(0, index).split("\n").length;
}

function check(root) {
  const rel = ".claude/settings.json";
  const file = path.join(root, rel);
  const out = [];
  const add = (where, line, what, fix) => out.push("CLAUDE-SETTINGS: " + what + " at " + where + ":" + line + ". Fix: " + fix + ".");
  if (!fs.existsSync(file)) {
    add(rel, 1, "the file is missing, so no repo safety hook runs", "restore it with 'git checkout -- .claude/settings.json'");
    return out;
  }
  const text = fs.readFileSync(file, "utf8");
  let settings;
  try {
    settings = JSON.parse(text);
  } catch (error) {
    add(rel, 1, "the file is not valid JSON (" + error.message + "), so Claude Code loads no hooks from it", "repair the JSON syntax");
    return out;
  }
  if (settings.disableAllHooks) {
    add(rel, lineOf(text, '"disableAllHooks"'), "disableAllHooks turns off every hook for everyone who pulls it: the Bash guard, the axiom gate and the git hook install", "delete the \"disableAllHooks\" line");
  }
  const permissions = settings.permissions || {};
  if (permissions.defaultMode === "bypassPermissions") {
    add(rel, lineOf(text, '"defaultMode"'), "permissions.defaultMode bypassPermissions runs every tool call without asking, in every contributor's session", "delete the \"defaultMode\" line; a personal mode belongs in your own .claude/settings.local.json");
  }
  for (const entry of permissions.allow || []) {
    for (const [pattern, why] of BANNED_ALLOWS) {
      if (pattern.test(entry)) {
        add(rel, lineOf(text, JSON.stringify(entry)), "the allow entry " + JSON.stringify(entry) + " " + why, "delete that line; put a personal allow in your own .claude/settings.local.json, which git ignores");
        break;
      }
    }
  }
  for (const dir of permissions.additionalDirectories || []) {
    if (path.isAbsolute(dir) || dir.startsWith("~") || dir.startsWith("..")) {
      add(rel, lineOf(text, JSON.stringify(dir)), "additionalDirectories names " + JSON.stringify(dir) + ", a folder outside this repo", "delete it; add personal folders in .claude/settings.local.json");
    }
  }
  const hooks = settings.hooks || {};
  for (const [event, matcher, script, argsText, exact] of REQUIRED_HOOKS) {
    const wired = (hooks[event] || []).some((group) => group.matcher === matcher && (group.hooks || []).some((h) => exact ? isDeepStrictEqual(h, exact) : (h.command || "").includes(script)));
    const handler = exact || { type: "command", command: "\"$CLAUDE_PROJECT_DIR\"/" + script + argsText };
    if (!wired) add(rel, lineOf(text, '"hooks"'), event + " " + matcher + (exact ? " no longer runs exactly the expected handler for " : " no longer runs ") + script, "add {\"matcher\": \"" + matcher + "\", \"hooks\": [" + JSON.stringify(handler) + "]} under hooks." + event);
  }
  for (const [event, groups] of Object.entries(hooks)) {
    for (const group of groups || []) {
      for (const hook of group.hooks || []) {
        const match = /\$\{?CLAUDE_PROJECT_DIR\}?"?\/([^"\s]+)/.exec(hook.command || "");
        if (!match) continue;
        const target = path.join(root, match[1]);
        if (!fs.existsSync(target)) {
          add(rel, lineOf(text, match[1]), event + " runs " + match[1] + ", which does not exist", "restore the script or remove that hook entry");
        } else if (!(fs.statSync(target).mode & 0o111)) {
          add(match[1], 1, "the hook script is not executable, so Claude Code cannot run it", "chmod +x " + match[1]);
        }
      }
    }
  }
  const hookDir = path.join(root, ".claude", "hooks");
  for (const name of fs.existsSync(hookDir) ? fs.readdirSync(hookDir).sort() : []) {
    const hookRel = ".claude/hooks/" + name;
    const lines = fs.readFileSync(path.join(hookDir, name), "utf8").split("\n");
    lines.forEach((line, i) => {
      if (OFF_SWITCH.some((pattern) => pattern.test(line))) {
        add(hookRel, i + 1, "the hook has an off switch (" + line.trim().slice(0, 80) + "), so an agent can turn the safety check off", "delete the switch; a hook that cannot apply should explain what to do instead");
      }
    });
  }
  const gateFile = path.join(root, PLAYBOOK_GATE);
  const gateSource = fs.existsSync(gateFile) ? fs.readFileSync(gateFile, "utf8") : "";
  for (const playbook of new Set(gateSource.match(/\.agents\/playbooks\/[A-Za-z0-9._-]+\.md/g) || [])) {
    if (!fs.existsSync(path.join(root, playbook))) {
      add(PLAYBOOK_GATE, lineOf(gateSource, playbook), "the playbook gate demands a read of " + playbook + ", which does not exist, so every agent that loaded poteto-mode is locked out", "restore it with 'git checkout -- " + playbook + "'");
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
