const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const script = path.join(__dirname, "sim-guard.sh");
const udid = "AAAAAAAA-1111-2222-3333-444444444444";

function fixture(t, fail = "") {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sim-prepare-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const statePath = path.join(root, "state.json");
  // Runs as another Mac than the M4, whose Duo-only guard lib/m4-simulator.test.js covers.
  fs.writeFileSync(path.join(root, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo Test-Mac\n', { mode: 0o755 });
  fs.writeFileSync(statePath, JSON.stringify({
    booted: false, boots: 0, data: "existing app and OS data",
    services: {
      "com.apple.PosterBoard": { loaded: true, disabled: false },
      "com.apple.chronod": { loaded: true, disabled: false },
      "com.apple.siriactionsd": { loaded: true, disabled: false },
    },
  }));
  fs.writeFileSync(path.join(root, "xcrun"), `#!/usr/bin/env node
const fs = require("node:fs");
const file = process.env.PREPARE_STATE;
const state = JSON.parse(fs.readFileSync(file, "utf8"));
const args = process.argv.slice(3);
const save = () => fs.writeFileSync(file, JSON.stringify(state));
if (args[0] === "list") {
  console.log("    iPhone (${udid}) (" + (state.booted ? "Booted" : "Shutdown") + ")");
} else if (args[0] === "boot") {
  state.booted = true; state.boots++; save();
} else if (args[0] === "bootstatus") {
  process.exit(state.booted ? 0 : 1);
} else if (args[0] === "spawn") {
  const operation = args[3];
  if (operation === process.env.PREPARE_FAIL) process.exit(1);
  const service = state.services[args[4].split("/").pop()];
  if (!service) process.exit(2);
  if (operation === "disable") service.disabled = true;
  else if (operation === "print") process.exit(service.loaded ? 0 : 1);
  else if (operation === "bootout") service.loaded = false;
  else process.exit(2);
  save();
} else {
  // A whole-device reset, deletion, or creation is forbidden.
  process.exit(99);
}
`, { mode: 0o755 });
  return {
    state: () => JSON.parse(fs.readFileSync(statePath, "utf8")),
    run: () => spawnSync("bash", [script, "prepare", udid], {
      encoding: "utf8", timeout: 300000,
      env: {
        ...process.env, PATH: `${root}:${process.env.PATH}`, TMPDIR: root,
        SIMCTL_BIN: "xcrun simctl", PREPARE_STATE: statePath, PREPARE_FAIL: fail,
      },
    }),
  };
}

test("prepare disables wallpaper and widgets while preserving Siri and device data on repeat runs", (t) => {
  const f = fixture(t);
  for (let run = 0; run < 2; run++) {
    const result = f.run();
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.state(), {
      booted: true, boots: 1, data: "existing app and OS data",
      services: {
        "com.apple.PosterBoard": { loaded: false, disabled: true },
        "com.apple.chronod": { loaded: false, disabled: true },
        "com.apple.siriactionsd": { loaded: true, disabled: false },
      },
    });
  }
});

for (const operation of ["disable", "bootout"]) {
  test(`prepare fails when launchctl ${operation} fails`, (t) => {
    const result = fixture(t, operation).run();
    assert.equal(result.status, 1, result.stderr);
  });
}
