#!/usr/bin/env node
// The runtime-neutral Bash guard: one place that judges a shell command an agent wants to run in this repo, whatever
// runtime runs the agent. The rules live in scripts/verify/agent-command-policy.js; this file is their entry point.
//
// Input: one JSON event on stdin.
//   { "tool": "bash", "command": "<the command line>", "cwd": "<folder the command runs in>", "commit_refusal": "<text>" }
// tool: the guard judges "bash" and allows every other tool. cwd: optional, the guard's own folder when absent.
// commit_refusal: optional. The runtime's playbook gate sets it to the refusal text while the agent has not read its
// playbooks; a command that may make a commit is then refused with exactly that text.
// Output: exit 0 allows. Exit 2 refuses, with the reason on stderr. An event the guard cannot read is refused.
//
// Adapter contract. A runtime adapter only turns its own hook payload into this event, runs this file (or judge()),
// and turns exit 2 and stderr into its own refusal; it holds no rule. The adapters: .claude/hooks/bash-guard.sh with
// scripts/agent/claude-code.js (Claude Code), .pi/extensions/parentodo-guard.js (pi), and scripts/agent/prime-agent.sh
// with scripts/agent/prime-agent.js (prime-agent, through its shell command prefix). scripts/agent/adapters.test.js
// holds all of them to this file's answer. docs/policies/operations/agent-harness.md lists what each one cannot see.
"use strict";

const { makeEvaluator, liveWorld } = require("../verify/agent-command-policy");

const EVENT_FIX = "Fix: send one JSON event on stdin as the header of scripts/agent/guard.js describes; if this repeats, tell the owner the runtime adapter changed.";
const ALLOW = { code: 0, stderr: "" };

const unreadable = (why) => ({ code: 2, stderr: "BASH-GUARD: Bash safety check could not run: " + why + ". " + EVENT_FIX + "\n" });

// event: as the header describes. world: as evaluate() takes it; without one the guard reads the live lock, and git
// and files from the event's cwd.
function judge(event, world = null) {
  if (event.tool !== "bash") return ALLOW;
  const at = typeof event.cwd === "string" ? event.cwd : process.cwd();
  const verdict = makeEvaluator(event.commit_refusal || null)(event.command, 0, false, world || liveWorld(at));
  return verdict.allowed ? ALLOW : { code: 2, stderr: verdict.message + "\n" };
}

function judgeText(input) {
  let event;
  try {
    event = JSON.parse(input);
  } catch (error) {
    return unreadable("the event is not JSON (" + error.message + ")");
  }
  if (event === null || typeof event !== "object" || Array.isArray(event)) return unreadable("the event is not a JSON object");
  if (typeof event.tool !== "string") return unreadable("the event has no tool");
  if (event.tool === "bash" && typeof event.command !== "string") return unreadable("the bash event has no command");
  return judge(event);
}

module.exports = { judge, judgeText };

if (require.main === module) {
  let input = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => { input += chunk; });
  process.stdin.on("end", () => {
    const { code, stderr } = judgeText(input);
    if (stderr) process.stderr.write(stderr);
    process.exit(code);
  });
}
