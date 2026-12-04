#!/usr/bin/env node
"use strict";
// Starts one functions emulator runtime per (default)-database Firestore trigger before the suites run.
// The emulator spawns a runtime for a trigger on its first event, and under a loaded Mac that spawn alone
// has outlasted a test's 15 s wait. Each warm-up write lands under a throwaway family; once every trigger
// has logged "Finished", the (default) database is cleared so the suites start from the same empty state.
//
// Usage: warm-emulator-triggers.js <firebase output log> <project id>
// Env: FIRESTORE_EMULATOR_HOST (required), PARENTODO_EMULATOR_WARMUP_SECONDS (600),
//      PARENTODO_EMULATOR_WARM_WORKERS (runtimes per trigger, 1).
const fs = require("node:fs");

const FAMILY = `emulator-warmup-${process.pid}`;
const TRIGGERS = [
  { name: "onTodoCreatedEmulator", write: (doc, i) => doc.set(`todos/warmup-${i}`, 0) },
  { name: "onMemberUpdatedEmulator", write: (doc, i) => doc.set(`members/warmup-${i}`, 1) },
  { name: "onMemberDeletedEmulator", write: (doc, i) => doc.remove(`members/warmup-${i}`) },
];

function fail(message) {
  console.error(`[emulator warm-up] ${message}`);
  process.exit(1);
}

function documents(host, project) {
  const base = `http://${host}/v1/projects/${project}/databases/(default)/documents/family/${FAMILY}`;
  const call = async (method, path, body) => {
    const response = await fetch(`${base}/${path}`, {
      method,
      headers: { authorization: "Bearer owner", "content-type": "application/json" },
      body: body && JSON.stringify(body),
    });
    if (!response.ok) fail(`${method} ${path} returned ${response.status}: ${await response.text()}`);
  };
  return {
    set: (path, value) => call("PATCH", path, { fields: { warmup: { integerValue: String(value) } } }),
    remove: (path) => call("DELETE", path),
  };
}

function finishedCount(log, name) {
  return log.split("\n").filter((line) => line.includes(`Finished "`) && line.includes(`-${name}"`)).length;
}

async function main() {
  const [logPath, project] = process.argv.slice(2);
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  if (!logPath || !project || !host) fail("usage: FIRESTORE_EMULATOR_HOST=host:port warm-emulator-triggers.js <log> <project>");
  const seconds = Number(process.env.PARENTODO_EMULATOR_WARMUP_SECONDS || 600);
  const workers = Number(process.env.PARENTODO_EMULATOR_WARM_WORKERS || 1);

  const startLog = fs.readFileSync(logPath, "utf8");
  const known = new Set(TRIGGERS.map((trigger) => trigger.name));
  const loaded = [...startLog.matchAll(/functions\[[^\]]*?-(\w+Emulator)\]: firestore function initialized/g)].map((m) => m[1]);
  const unwarmed = loaded.filter((name) => !known.has(name));
  if (unwarmed.length) {
    fail(`no warm-up write for ${unwarmed.join(", ")}. Add a row for it to TRIGGERS in scripts/verify/warm-emulator-triggers.js.`);
  }

  const doc = documents(host, project);
  const began = Date.now();
  await Promise.all(Array.from({ length: workers }, (_, i) => doc.set(`members/warmup-${i}`, 0)));
  for (const trigger of TRIGGERS) {
    await Promise.all(Array.from({ length: workers }, (_, i) => trigger.write(doc, i)));
  }

  const deadline = began + seconds * 1000;
  const pending = new Set(TRIGGERS.map((trigger) => trigger.name));
  for (;;) {
    const log = fs.readFileSync(logPath, "utf8").slice(startLog.length);
    for (const name of pending) {
      if (finishedCount(log, name) >= workers) {
        pending.delete(name);
        console.log(`[emulator warm-up] ${name} finished ${workers} run(s) ${((Date.now() - began) / 1000).toFixed(1)}s after its warm-up write`);
      }
    }
    if (pending.size === 0) break;
    if (Date.now() > deadline) {
      const lines = [...pending].map((name) => `${name} (${finishedCount(log, name)} of ${workers})`);
      fail(`waited ${seconds}s and the functions emulator never finished ${lines.join(", ")} after its warm-up write. The trigger did not run, so the suites would time out on it. Log: ${logPath}`);
    }
    await new Promise((resolve) => setTimeout(resolve, 200));
  }

  const clear = await fetch(`http://${host}/emulator/v1/projects/${project}/databases/(default)/documents`, { method: "DELETE" });
  if (!clear.ok) fail(`clearing the warm-up data returned ${clear.status}`);
}

main().catch((error) => fail(error.stack || String(error)));
