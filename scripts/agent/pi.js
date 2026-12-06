// The pi adapter of scripts/agent/guard.js. pi loads it through the "extensions" list of ~/.pi/agent/settings.json.
// It turns a bash tool call into the guard's neutral event, runs the guard, and blocks the call with the guard's stderr
// when the guard exits 2. It holds no rule. Outside a checkout of the clone that holds this file it allows everything,
// so the user-wide setting changes nothing in other repositories. Any other failure to run the guard blocks (fail closed).
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const guard = path.join(here, "guard.js");
const commonDir = (cwd) => {
  const run = spawnSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd, encoding: "utf8" });
  return run.status === 0 ? run.stdout.trim() : null;
};
const mine = commonDir(here);

// The tool call -> the pi verdict: undefined allows, { block, reason } refuses.
export function judgeBash(command, cwd) {
  const run = spawnSync(process.execPath, [guard], { input: JSON.stringify({ tool: "bash", command, cwd }), encoding: "utf8" });
  if (run.status === 0) return undefined;
  if (run.status === 2) return { block: true, reason: run.stderr };
  return {
    block: true,
    reason: "BASH-GUARD: Bash safety check could not run: " + guard + " ended with " + (run.error?.message || "exit " + run.status) +
      ". Fix: run 'node --test scripts/agent/adapters.test.js' and repair the failure, then retry.\n",
  };
}

export function onToolCall(event, ctx) {
  if (event.toolName !== "bash" || commonDir(ctx.cwd) !== mine) return undefined;
  return judgeBash(event.input?.command, ctx.cwd);
}

export default function (pi) {
  pi.on("tool_call", onToolCall);
}
