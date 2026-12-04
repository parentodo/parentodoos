"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const SKILL = path.resolve(__dirname, "../../.agents/skills/formal-sync-scheduler");

function runWithoutJar(dir) {
  const out = path.join(os.tmpdir(), `sync-mutations-out-${process.pid}`);
  const run = spawnSync("bash", [path.join(dir, "mutations.sh"), out], {
    encoding: "utf8",
    env: { ...process.env, TLA2TOOLS: path.join(os.tmpdir(), "no-such-tla2tools.jar") },
  });
  return { code: run.status, stderr: run.stderr };
}

function assertParsed(result) {
  assert.doesNotMatch(result.stderr, /mutations\.txt:/, "the parser refused mutations.txt");
  assert.match(result.stderr, /tla2tools\.jar not found/);
  assert.equal(result.code, 2);
}

test("the committed mutations.txt parses", () => {
  assertParsed(runWithoutJar(SKILL));
});

test("a block whose to: line has no value parses (a mutant that deletes its from text)", () => {
  // mutations.sh sources scripts/verify/lib/mutation-runs.sh three folders above the skill, so the temp
  // copy keeps that layout instead of a flat folder.
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sync-mutations-"));
  const dir = path.join(root, ".agents/skills/formal-sync-scheduler");
  const lib = path.join(root, "scripts/verify/lib");
  fs.mkdirSync(dir, { recursive: true });
  fs.mkdirSync(lib, { recursive: true });
  for (const name of ["mutations.sh", "lib.sh"]) fs.copyFileSync(path.join(SKILL, name), path.join(dir, name));
  for (const name of ["mutation-runs.sh", "tla-toolchain.sh"]) fs.copyFileSync(path.resolve(__dirname, "../../scripts/verify/lib", name), path.join(lib, name));
  fs.writeFileSync(path.join(dir, "mutations.txt"), [
    "invariant: A",
    "cfg: A-decided.cfg",
    "file: A-decided.cfg",
    "from: \"LC5\", ",
    "to:",
    "",
  ].join("\n"));
  try {
    assertParsed(runWithoutJar(dir));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
