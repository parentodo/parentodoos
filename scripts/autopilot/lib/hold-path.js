"use strict";
// One HOLD source for the landing path, in the order train.sh uses: an explicit file, then the autopilot dir, then the
// default dir. The guard, the autopilot, pr-verdict and the train must read the same file, or an operator's stop
// reaches only one.
const os = require("node:os");
const path = require("node:path");

function holdPath(env = process.env, home = os.homedir()) {
  if (env.PARENTODO_AUTOPILOT_HOLD) return env.PARENTODO_AUTOPILOT_HOLD;
  const dir = env.PARENTODO_AUTOPILOT_DIR || path.join(home, ".claude", "orchestrate", "parentodo-autopilot");
  return path.join(dir, "HOLD");
}

module.exports = { holdPath };
