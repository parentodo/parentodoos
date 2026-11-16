const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

function refuse(message) {
  console.error(`[ui-tests] ${message}`);
  process.exit(2);
}

function run(command, args, timeout = 30000) {
  const result = spawnSync(command, args, { encoding: "utf8", timeout });
  if (result.error || result.status !== 0) {
    refuse(`${command} failed: ${result.error?.message || result.stderr || "visible viewer unavailable"}`);
  }
  return result.stdout;
}

const IPHONE_12 = "com.apple.CoreSimulator.SimDeviceType.iPhone-12";

function maxBooted() {
  const line = fs.readFileSync(path.join(__dirname, "sim-guard.sh"), "utf8").match(/^MAX_BOOTED=(\d+)\s*$/m);
  if (!line) refuse("MAX_BOOTED not found in sim-guard.sh");
  return Number(line[1]);
}

const [mode, requested = ""] = process.argv.slice(2);
const devices = Object.values(JSON.parse(run("xcrun", ["simctl", "list", "devices", "available", "--json"])).devices).flat();
const iphone12s = devices.filter((device) => device.isAvailable !== false && device.deviceTypeIdentifier === IPHONE_12);

function resolveTarget(udid) {
  const target = iphone12s.find((device) => device.udid === udid);
  if (!target) refuse(`UI tests require an available iPhone 12-type simulator (${udid})`);
  return target;
}

function defaultTarget() {
  const named = iphone12s.filter((device) => device.name === "iPhone 12");
  if (named.length !== 1) refuse("exactly one existing iPhone 12 simulator is required");
  return named[0];
}

// Simulator.app draws a device window a moment after it is asked to, so the check is polled.
function waitForViewer(name) {
  const pollMs = Number(process.env.PARENTODO_VIEWER_POLL_MS || 2000);
  const check = ["swift", path.join(__dirname, "check-ui-simulator-viewer.swift"), name];
  for (let attempt = 1; attempt <= 30; attempt++) {
    const result = spawnSync("xcrun", check, { encoding: "utf8", timeout: 120000 });
    if (result.status === 0) return;
    if (attempt === 30) refuse(`no visible viewer for ${name}: ${result.stderr || result.error?.message || "check failed"}`);
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, pollMs);
  }
}

let simulator;
switch (mode) {
  case "destination": {
    const entries = requested.split(",").map((field) => field.trim().split("="));
    const fields = new Map(entries);
    if (entries.length !== 2 || fields.size !== 2 || fields.get("platform") !== "iOS Simulator" || !fields.get("id")) {
      refuse("UI tests require platform=iOS Simulator,id=<iPhone 12 UDID>");
    }
    simulator = resolveTarget(fields.get("id"));
    break;
  }
  case "select":
    simulator = requested ? resolveTarget(requested) : defaultTarget();
    break;
  case "prepare": {
    if (!requested) refuse("prepare requires a UDID");
    simulator = resolveTarget(requested);
    const others = devices.filter((device) => device.state === "Booted" && device.udid !== simulator.udid).length;
    if (others >= maxBooted()) refuse(`${others} other simulators are booted; at most ${maxBooted() - 1} others may be booted`);
    run("bash", [path.join(__dirname, "sim-guard.sh"), "prepare", simulator.udid], 120000);
    run("bash", [path.join(__dirname, "open-simulator-gui.sh"), simulator.udid]);
    waitForViewer(simulator.name);
    break;
  }
  default:
    refuse("usage: ui-test-simulator.js select [UDID] | destination <destination> | prepare <UDID>");
}
console.log(simulator.udid);
