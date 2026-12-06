// The pi adapter of scripts/agent/guard.js. pi loads it from .pi/extensions once the project is trusted; it turns a
// bash tool call into the guard's neutral event, runs the guard, and blocks the call with the guard's stderr when the
// guard exits 2. It holds no rule. Any other failure to run the guard blocks too (fail closed).
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const guard = fileURLToPath(new URL("../../scripts/agent/guard.js", import.meta.url));

export function judgeToolCall(toolName, input, cwd) {
  if (toolName !== "bash") return undefined;
  const event = { tool: "bash", command: input?.command, cwd };
  const run = spawnSync(process.execPath, [guard], { input: JSON.stringify(event), encoding: "utf8" });
  if (run.status === 0) return undefined;
  if (run.status === 2) return { block: true, reason: run.stderr };
  return {
    block: true,
    reason: "BASH-GUARD: Bash safety check could not run: " + guard + " ended with " + (run.error?.message || "exit " + run.status) +
      ". Fix: run 'node --test scripts/agent/guard.test.js' and repair the failure, then retry.\n",
  };
}

export default function (pi) {
  pi.on("tool_call", (event, ctx) => judgeToolCall(event.toolName, event.input, ctx.cwd));
}
