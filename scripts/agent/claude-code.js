#!/usr/bin/env node
// The Claude Code adapter of scripts/agent/guard.js. .claude/hooks/bash-guard.sh runs it with the PreToolUse payload on
// stdin and the playbook gate's verdict in --commit-refusal; it turns the payload into the neutral event and judges it.
"use strict";

const { judge } = require("./guard");

const PAYLOAD_FIX = "Fix: retry the command; if this repeats, tell the owner the Claude Code hook input changed.";

// commitRefusal: the playbook gate's refusal text, or null. world: as judge() takes it.
function runHook(input, commitRefusal = null, world = null) {
  let payload;
  try {
    payload = JSON.parse(input);
  } catch (error) {
    return { code: 2, stderr: "BASH-GUARD: Bash safety check could not run: the hook payload is not JSON (" + error.message + "). " + PAYLOAD_FIX + "\n" };
  }
  if (payload?.tool_name && payload.tool_name !== "Bash") return judge({ tool: payload.tool_name }, world);
  const command = payload?.tool_input?.command;
  if (typeof command !== "string") {
    return { code: 2, stderr: "BASH-GUARD: Bash safety check could not run: the payload has no tool_input.command. " + PAYLOAD_FIX + "\n" };
  }
  return judge({ tool: "bash", command, cwd: payload.cwd, commit_refusal: commitRefusal }, world);
}

module.exports = { runHook };

if (require.main === module) {
  const at = process.argv.indexOf("--commit-refusal");
  if (at === -1 || process.argv[at + 1] === undefined) {
    process.stderr.write("BASH-GUARD: Bash safety check could not run: bash-guard.sh passed no playbook verdict (--commit-refusal). Fix: run 'git checkout -- .claude/hooks/bash-guard.sh' in this checkout, then retry the command.\n");
    process.exit(2);
  }
  const commitRefusal = process.argv[at + 1] || null;
  let input = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => { input += chunk; });
  process.stdin.on("end", () => {
    const { code, stderr } = runHook(input, commitRefusal);
    if (stderr) process.stderr.write(stderr);
    process.exit(code);
  });
}
