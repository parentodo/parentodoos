#!/usr/bin/env node
"use strict";
// Prints the commits a branch lands on (lib/landing-base.js), one per line, for check_script_tests. Exit 1 when no
// base can be named, so the caller runs the whole script-test set. Not a check: nothing calls this by check id.
const path = require("node:path");
const { landingBase } = require(path.join(__dirname, "..", "lib", "landing-base.js"));

if (require.main === module) {
  const found = landingBase(process.cwd(), undefined, process.env);
  if (found.error) process.exit(1);
  process.stdout.write(found.commits.join("\n"));
}
