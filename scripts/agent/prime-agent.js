#!/usr/bin/env node
// Cuts the agent's command out of the bash -c script prime-agent runs and judges it with scripts/agent/guard.js.
// prime-agent writes <prefix>\n<command> and may wrap that in its completion fence: lines before the prefix, and after
// the command a closing "}" line (with fd closes) followed by "__prime_status=$?". The prefix line carries the marker
// "# parentodo-guard"; the command is every line after it up to that closing line, or to the end when there is none.
"use strict";

const { judge } = require("./guard");

const MARKER = "# parentodo-guard";
const FIX = "Fix: set the prime-agent shellCommandPrefix to the line in the header of scripts/agent/prime-agent.sh, and keep bash as its shell; if this repeats, tell the owner the prime-agent script layout changed.";

function commandOf(script) {
  const lines = script.split("\n");
  const start = lines.findIndex((line) => line.endsWith(MARKER));
  if (start === -1) return null;
  let end = lines.length;
  for (let i = lines.length - 2; i > start; i--) {
    if (/^\}( \d+>&-)*$/.test(lines[i]) && lines[i + 1] === "__prime_status=$?") { end = i; break; }
  }
  return lines.slice(start + 1, end).join("\n");
}

function runPrefix(script, cwd, world = null) {
  const command = typeof script === "string" ? commandOf(script) : null;
  if (command === null) {
    return { code: 2, stderr: "BASH-GUARD: Bash safety check could not run: the script prime-agent ran has no line ending in \"" + MARKER + "\", so the command cannot be found. " + FIX + "\n" };
  }
  return judge({ tool: "bash", command, cwd }, world);
}

module.exports = { commandOf, runPrefix };

if (require.main === module) {
  const { code, stderr } = runPrefix(process.argv[2], process.cwd());
  if (stderr) process.stderr.write(stderr);
  process.exit(code);
}
