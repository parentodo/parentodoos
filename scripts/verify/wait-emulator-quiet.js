#!/usr/bin/env node
"use strict";
// Waits until the Functions emulator has no trigger execution in flight, then exits 0. arg1 is the copy of the
// emulator's output; arg2 the quiet window in ms (default 2000); arg3 the timeout in ms (default 120000). A test's
// writes fire triggers that finish after the test ends, and a trigger still running when the next file starts made
// the account deletion callable defer to the sweeper (row 5 flake of 2026-12-01 and 2026-12-02). Exit 0 on timeout
// with a note on stderr: the suite's own limits report a stuck emulator, and a quiet wait must not fail a run.
const fs = require("node:fs");

function pendingExecutions(log) {
  const text = fs.readFileSync(log, "utf8");
  const begun = (text.match(/functions: Beginning execution of/g) || []).length;
  const finished = (text.match(/functions: Finished "/g) || []).length;
  return begun - finished;
}

function waitQuiet(log, quietMs, timeoutMs, now = Date.now) {
  return new Promise((resolve) => {
    const started = now();
    let quietSince = null;
    const tick = () => {
      let pending;
      try {
        pending = pendingExecutions(log);
      } catch {
        pending = 1;
      }
      if (pending <= 0) {
        if (quietSince === null) quietSince = now();
        if (now() - quietSince >= quietMs) return resolve(true);
      } else {
        quietSince = null;
      }
      if (now() - started >= timeoutMs) return resolve(false);
      setTimeout(tick, Math.min(250, Math.max(10, quietMs)));
    };
    tick();
  });
}

if (require.main === module) {
  const [log, quietRaw, timeoutRaw] = process.argv.slice(2);
  if (!log) {
    console.error("usage: wait-emulator-quiet.js <emulator log> [quiet ms] [timeout ms]");
    process.exit(2);
  }
  waitQuiet(log, Number(quietRaw) || 2000, Number(timeoutRaw) || 120000).then((quiet) => {
    if (!quiet) console.error("wait-emulator-quiet: the emulator did not go quiet in time; continuing");
    process.exit(0);
  });
}

module.exports = { waitQuiet, pendingExecutions };
