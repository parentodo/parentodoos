const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const http = require("node:http");
const os = require("node:os");
const path = require("node:path");
const { execFile } = require("node:child_process");

const SCRIPT = path.join(__dirname, "warm-emulator-triggers.js");
const LOADED = ["onTodoCreatedEmulator", "onMemberUpdatedEmulator", "onMemberDeletedEmulator"]
  .map((name) => `✔  functions[us-central1-${name}]: firestore function initialized.`)
  .join("\n");

function triggerFor(method, url, body) {
  if (method === "PATCH" && url.includes("/todos/")) return "onTodoCreatedEmulator";
  if (method === "PATCH" && url.includes("/members/") && body.includes('"1"')) return "onMemberUpdatedEmulator";
  if (method === "DELETE" && url.includes("/members/")) return "onMemberDeletedEmulator";
  return null;
}

async function warmUp({ runs = LOADED.split("\n").map((line) => line.match(/-(\w+)\]/)[1]), loaded = LOADED, seconds = "300" } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "warm-triggers-test-"));
  const log = path.join(dir, "firebase.log");
  fs.writeFileSync(log, `${loaded}\ni  Running script: node --test\n`);
  const requests = [];
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => { body += chunk; });
    req.on("end", () => {
      requests.push(`${req.method} ${req.url}`);
      const trigger = triggerFor(req.method, req.url, body);
      if (trigger && runs.includes(trigger)) {
        fs.appendFileSync(log, `i  functions: Beginning execution of "us-central1-${trigger}"\ni  functions: Finished "us-central1-${trigger}" in 3ms\n`);
      }
      res.end("{}");
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const result = await new Promise((resolve) => {
    execFile(process.execPath, [SCRIPT, log, "demo-project"], {
      env: { PATH: process.env.PATH, FIRESTORE_EMULATOR_HOST: `127.0.0.1:${server.address().port}`, PARENTODO_EMULATOR_WARMUP_SECONDS: seconds },
    }, (error, stdout, stderr) => resolve({ status: error ? error.code : 0, stdout, stderr }));
  });
  server.close();
  fs.rmSync(dir, { recursive: true, force: true });
  return { ...result, requests };
}

const CLEAR = "DELETE /emulator/v1/projects/demo-project/databases/(default)/documents";

test("every trigger finishing its warm-up write lets the suites start on a cleared database", async () => {
  const result = await warmUp();
  assert.equal(result.status, 0, result.stderr);
  for (const name of ["onTodoCreatedEmulator", "onMemberUpdatedEmulator", "onMemberDeletedEmulator"]) {
    assert.match(result.stdout, new RegExp(`${name} finished 1 run`));
  }
  assert.equal(result.requests.at(-1), CLEAR);
});

test("a trigger that never runs fails the warm-up, naming the trigger and the wait, and leaves the data in place", async () => {
  const result = await warmUp({ runs: ["onTodoCreatedEmulator", "onMemberUpdatedEmulator"], seconds: "1" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /waited 1s and the functions emulator never finished onMemberDeletedEmulator \(0 of 1\)/);
  assert.doesNotMatch(result.stderr, /onMemberUpdatedEmulator/);
  assert.ok(!result.requests.includes(CLEAR));
});

test("a loaded (default)-database trigger with no warm-up write fails before any write", async () => {
  const loaded = `${LOADED}\n✔  functions[us-central1-onGuideCreatedEmulator]: firestore function initialized.`;
  const result = await warmUp({ loaded });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /no warm-up write for onGuideCreatedEmulator/);
  assert.deepEqual(result.requests, []);
});
