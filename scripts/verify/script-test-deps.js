#!/usr/bin/env node
"use strict";
// Which script tests (scripts/**/*.test.js and parentodo-ios/scripts/**/*.test.js) a change can affect, and the proof
// that the answer is complete. scripts/verify/script-test-deps.txt lists, per test file, every repo path it loads or
// reads; it is written by running the tests under scripts/verify/script-test-trace.js, never by hand.
//   --select [--root <dir>] [--manifest <file>]
//                       changed repo paths on stdin, NUL-separated. stdout: "full", "some" or "none", then one selected
//                       test file per line. stderr: one line that says what was selected and why, ending with
//                       selected=, unselectable= and skipped= counts. Any error: full.
//   --run <test>...     run these tests under the tracer; fail when one fails or reads a path its entry lacks.
//   --run --gate --base <sha>
//                       select from base..HEAD with the base commit's own selector, run the subset under the tracer,
//                       write the closure record, and never write the bare whole-suite digest record.
//   --run --gate --every
//                       run every test under the tracer (the t2 row).
//   --check             run every test under the tracer; fail when one fails, reads a path its entry lacks, has no
//                       entry, the list names a test that is gone, or the list differs from a regeneration.
//   --record [<test>...] run every test (or these) under the tracer and write their entries.
//   --current           no test run: a test without an entry, an entry naming a gone test, or an unreadable list.
// A node major.minor change runs the full set but never fails --check or --run on its own.
const fs = require("node:fs");
const path = require("node:path");
const deps = require("./lib/script-test-deps.js");

const ROOT = path.resolve(__dirname, "../..");

function main(argv) {
  const [mode, ...rest] = argv;
  if (mode === "--select") {
    let root = ROOT;
    let manifest = null;
    for (let i = 0; i < rest.length; i++) {
      if (rest[i] === "--root" && rest[i + 1]) root = path.resolve(rest[++i]);
      else if (rest[i] === "--manifest" && rest[i + 1]) manifest = path.resolve(rest[++i]);
      else {
        console.error("usage: script-test-deps.js --select [--root <dir>] [--manifest <file>]");
        return 2;
      }
    }
    let plan;
    try {
      plan = deps.selectOrFull(fs.readFileSync(0, "utf8").split("\0").filter(Boolean), root, manifest === null ? null : fs.readFileSync(manifest, "utf8"));
    } catch (error) {
      plan = { kind: "full", tests: [], reason: "SCRIPT_TESTS: full set: selector error: " + String(error && error.message).split("\n")[0] };
    }
    console.error(plan.reason);
    console.log([plan.kind, ...(plan.kind === "some" ? plan.tests : [])].join("\n"));
    return 0;
  }
  if (mode === "--run" && rest[0] === "--gate") {
    const flags = rest.slice(1);
    const every = flags.includes("--every");
    const at = flags.indexOf("--base");
    const base = at >= 0 ? flags[at + 1] : process.env.PARENTODO_GATE_BASE;
    if (!every && !base) {
      console.error("SCRIPT_TESTS: full set: --run --gate needs --base <sha> or --every");
      return deps.runAndCheck(deps.listTests(ROOT), { full: true }, ROOT);
    }
    return deps.runGate({ base, every }, ROOT);
  }
  if (mode === "--run" && rest.length) return deps.runAndCheck(rest, { full: false }, ROOT);
  if (mode === "--check" && rest.length === 0) return deps.runAndCheck(deps.listTests(ROOT), { exact: true, full: true }, ROOT);
  if (mode === "--current" && rest.length === 0) return deps.current(ROOT);
  if (mode === "--record") return deps.record(rest, ROOT);
  console.error("usage: script-test-deps.js --select [--root <dir>] [--manifest <file>] | --run <test>... | --run --gate (--base <sha> | --every) | --check | --current | --record [<test>...]");
  return 2;
}

process.exitCode = main(process.argv.slice(2));
