"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const LIB = path.resolve(__dirname, "../../.agents/skills/formal-sync-scheduler/lib.sh");
const TEMPORAL = "Error: Temporal properties were violated.\n";

// Runs lib.sh's run_tlc on a cfg with a fake java that prints tlcLog, then asks stopped_on for each name.
function verdict(cfgText, tlcLog, names) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sync-verdict-"));
  try {
    const java = path.join(dir, "java");
    fs.writeFileSync(java, '#!/usr/bin/env bash\ncat "$FAKE_TLC_LOG"\n', { mode: 0o755 });
    fs.writeFileSync(path.join(dir, "tlc-output.txt"), tlcLog);
    fs.writeFileSync(path.join(dir, "run.cfg"), cfgText);
    const script = [
      'source "$1"; shift',
      'run_tlc "$DIR/Spec.tla" "$DIR/run.cfg" "$DIR/out"',
      'for n in "$@"; do if stopped_on "$n"; then echo "$n yes"; else echo "$n no"; fi; done',
    ].join("\n");
    const run = spawnSync("bash", ["-c", script, "verdict", LIB, ...names], {
      encoding: "utf8",
      env: { ...process.env, JAVA: java, TLA2TOOLS: path.join(dir, "none.jar"), DIR: dir, FAKE_TLC_LOG: path.join(dir, "tlc-output.txt") },
    });
    assert.equal(run.status, 0, run.stderr);
    return Object.fromEntries(run.stdout.trim().split("\n").map((l) => l.split(" ")));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

const cfg = (...blocks) => ["SPECIFICATION LiveSpec", "CONSTANTS", "    FIX = {}", ...blocks, "CHECK_DEADLOCK FALSE", ""].join("\n");

test("a temporal counterexample names the one property the run checks", () => {
  assert.deepEqual(verdict(cfg("PROPERTIES", "    QueueDrains"), TEMPORAL, ["QueueDrains"]), { QueueDrains: "yes" });
});

test("a temporal counterexample names no property when the run checks two", () => {
  const out = verdict(cfg("PROPERTIES", "    QueueDrains", "    QueueDrainsBut108"), TEMPORAL, ["QueueDrains", "QueueDrainsBut108"]);
  assert.deepEqual(out, { QueueDrains: "no", QueueDrainsBut108: "no" });
});

test("a temporal counterexample is not a stop on an invariant", () => {
  assert.deepEqual(verdict(cfg("INVARIANTS", "    DeadEndIsQuiet"), TEMPORAL, ["DeadEndIsQuiet"]), { DeadEndIsQuiet: "no" });
});

test("a property checked outside the PROPERTIES block makes a temporal counterexample unnamed", () => {
  const text = cfg("PROPERTY RetriesSettle", "PROPERTIES", "    QueueDrains");
  assert.deepEqual(verdict(text, TEMPORAL, ["QueueDrains", "RetriesSettle"]), { QueueDrains: "no", RetriesSettle: "no" });
});

test("a comment or a second name in the PROPERTIES block makes a temporal counterexample unnamed", () => {
  const commented = cfg("PROPERTIES", "    QueueDrains", "    \\* RetriesSettle", "    RetriesSettle");
  assert.deepEqual(verdict(commented, TEMPORAL, ["QueueDrains", "RetriesSettle"]), { QueueDrains: "no", RetriesSettle: "no" });
  const twoOnOneLine = cfg("PROPERTIES", "    QueueDrains RetriesSettle");
  assert.deepEqual(verdict(twoOnOneLine, TEMPORAL, ["QueueDrains", "RetriesSettle"]), { QueueDrains: "no", RetriesSettle: "no" });
});

test("an invariant or action property violation names that one only", () => {
  const inv = verdict(cfg("INVARIANTS", "    DeadEndIsQuiet"), "Error: Invariant DeadEndIsQuiet is violated.\n", ["DeadEndIsQuiet", "QueueDrains"]);
  assert.deepEqual(inv, { DeadEndIsQuiet: "yes", QueueDrains: "no" });
  const act = verdict(cfg("PROPERTIES", "    NoApplyOnRejectedDoc"), "Error: Action property NoApplyOnRejectedDoc is violated.\n", ["NoApplyOnRejectedDoc"]);
  assert.deepEqual(act, { NoApplyOnRejectedDoc: "yes" });
});

test("a run with no error stops on nothing", () => {
  const out = verdict(cfg("PROPERTIES", "    QueueDrains"), "Model checking completed. No error has been found.\n", ["QueueDrains"]);
  assert.deepEqual(out, { QueueDrains: "no" });
});
