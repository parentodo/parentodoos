#!/usr/bin/env node
"use strict";
// node run-with-limit.js <limit ms> <marker> <command> [arg]...
// Runs the command with inherited stdio. At the limit it writes the marker file and sends SIGTERM, so a node --test
// runner can stop the test files it started, then SIGKILL after the grace. spawnSync alone sends one signal and waits
// forever for a child that ignores it. The child's exit code, or its signal re-raised here, is this process's own.
const fs = require("node:fs");
const { spawn } = require("node:child_process");

const GRACE_MS = 30 * 1000; // bound-ok: grace between SIGTERM and SIGKILL after the run limit
const [limit, marker, command, ...args] = process.argv.slice(2);
const child = spawn(command, args, { stdio: "inherit" });
const timer = setTimeout(() => {
  fs.writeFileSync(marker, "");
  child.kill("SIGTERM");
  setTimeout(() => child.kill("SIGKILL"), GRACE_MS).unref();
}, Number(limit));
child.on("exit", (code, signal) => {
  clearTimeout(timer);
  if (signal) process.kill(process.pid, signal);
  else process.exit(code);
});
