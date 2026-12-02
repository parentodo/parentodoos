const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { waitQuiet, pendingExecutions } = require("./wait-emulator-quiet.js");

function logWith(lines) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "wait-quiet-")), "log");
  fs.writeFileSync(file, lines.join("\n"));
  return file;
}

test("pending counts a begun execution until its Finished line arrives", () => {
  assert.equal(pendingExecutions(logWith(['i  functions: Beginning execution of "a"'])), 1);
  assert.equal(pendingExecutions(logWith(['i  functions: Beginning execution of "a"', 'i  functions: Finished "a" in 1ms'])), 0);
});

test("a busy emulator times out without failing, and a quiet one resolves at once", async () => {
  const busy = logWith(['i  functions: Beginning execution of "a"']);
  assert.equal(await waitQuiet(busy, 50, 300), false);
  const quiet = logWith(['i  functions: Beginning execution of "a"', 'i  functions: Finished "a" in 1ms']);
  assert.equal(await waitQuiet(quiet, 50, 300), true);
});

test("an execution that finishes while we wait ends the wait", async () => {
  const log = logWith(['i  functions: Beginning execution of "a"']);
  setTimeout(() => fs.appendFileSync(log, '\ni  functions: Finished "a" in 5ms\n'), 100);
  assert.equal(await waitQuiet(log, 100, 5000), true);
});
