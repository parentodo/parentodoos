// Waits of the script tests that end on an event, never on a clock: a line a child writes, or a word a child sends
// through a FIFO. Each one rejects when the child ends first, so a broken child fails its test and does not hang it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

// The first text the child writes to the stream.
function firstText(child, stream) {
  return new Promise((resolve, reject) => {
    stream.once("data", (chunk) => resolve(String(chunk)));
    child.once("close", (code) => reject(new Error("the child ended with exit " + code + " and wrote nothing")));
  });
}

function fifo(dir, name) {
  const file = path.join(dir, name);
  assert.equal(spawnSync("mkfifo", [file]).status, 0, "mkfifo " + file);
  return file;
}

// A writer for the FIFO that does not wait for a reader; false when nobody reads it.
function nudge(file, text = "") {
  try {
    const fd = fs.openSync(file, fs.constants.O_WRONLY | fs.constants.O_NONBLOCK);
    fs.writeSync(fd, text);
    fs.closeSync(fd);
    return true;
  } catch {
    return false;
  }
}

// What a process the child started wrote to the FIFO (echo up > fifo). When the child ends first, the pending read
// is released so that it does not keep this process alive.
function told(child, file) {
  return new Promise((resolve, reject) => {
    fs.promises.readFile(file, "utf8").then(resolve, reject);
    child.once("close", (code) => {
      nudge(file);
      reject(new Error("the child ended with exit " + code + " before anything wrote to " + file));
    });
  });
}

module.exports = { firstText, fifo, nudge, told };
