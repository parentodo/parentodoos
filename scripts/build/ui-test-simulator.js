const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { m4Simulator, m4Destination } = require("./lib/m4-simulator");

function refuse(message) {
  console.error(`[ui-tests] ${message}`);
  process.exit(2);
}

function run(command, args, timeout = 300000) {
  const result = spawnSync(command, args, { encoding: "utf8", timeout });
  if (result.error || result.status !== 0) {
    refuse(`${command} failed: ${result.error?.message || result.stderr || "visible viewer unavailable"}`);
  }
  return result.stdout;
}

const IPHONE_12 = "com.apple.CoreSimulator.SimDeviceType.iPhone-12";
// The user tests the foldable layout on the iPhone Duo, so it runs UI tests too; no other type does.
const UI_DEVICE_TYPES = new Set([IPHONE_12, "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"]);

function maxBooted() {
  const line = fs.readFileSync(path.join(__dirname, "sim-guard.sh"), "utf8").match(/^MAX_BOOTED=(\d+)\s*$/m);
  if (!line) refuse("MAX_BOOTED not found in sim-guard.sh");
  return Number(line[1]);
}

const [mode, requested = ""] = process.argv.slice(2);
const devices = Object.values(JSON.parse(run("xcrun", ["simctl", "list", "devices", "available", "--json"])).devices).flat();
const uiDevices = devices.filter((device) => device.isAvailable !== false && UI_DEVICE_TYPES.has(device.deviceTypeIdentifier));

function resolveTarget(udid) {
  const target = uiDevices.find((device) => device.udid === udid);
  if (!target) refuse(`UI tests require an available iPhone 12-type or iPhone Duo simulator (${udid})`);
  return target;
}

function defaultTarget() {
  const named = uiDevices.filter((device) => device.deviceTypeIdentifier === IPHONE_12 && device.name === "iPhone 12");
  if (named.length !== 1) refuse("exactly one existing iPhone 12 simulator is required");
  return named[0];
}

// Simulator.app draws a device window a moment after it is asked to, so the check is polled.
// Returns the last failure, or "" once the viewer is visible.
function waitForViewer(name, attempts) {
  const pollMs = Number(process.env.PARENTODO_VIEWER_POLL_MS || 2000); // bound-ok: poll interval of the viewer wait, limits no work
  const check = ["swift", path.join(__dirname, "check-ui-simulator-viewer.swift"), name];
  let failure = "";
  for (let attempt = 1; attempt <= attempts; attempt++) {
    const result = spawnSync("xcrun", check, { encoding: "utf8", timeout: 600000 });
    if (result.status === 0) return "";
    failure = result.stderr || result.error?.message || "check failed";
    if (attempt < attempts) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, pollMs);
  }
  return failure;
}

let simulator;
switch (mode) {
  case "destination": {
    m4Destination("[ui-tests]", requested);
    const entries = requested.split(",").map((field) => field.trim().split("="));
    const fields = new Map(entries);
    if (entries.length !== 2 || fields.size !== 2 || fields.get("platform") !== "iOS Simulator" || !fields.get("id")) {
      refuse("UI tests require platform=iOS Simulator,id=<iPhone 12 or iPhone Duo UDID>");
    }
    simulator = resolveTarget(fields.get("id"));
    break;
  }
  case "select": {
    // On the M4 the guard names the iPhone Duo even when nothing is requested; elsewhere the default is "iPhone 12".
    const pick = m4Simulator("[ui-tests]", requested);
    simulator = pick ? resolveTarget(pick) : defaultTarget();
    break;
  }
  case "viewer": {
    if (!requested) refuse("viewer requires a UDID");
    simulator = resolveTarget(m4Simulator("[ui-tests]", requested, "use {udid} (the iPhone Duo) as the UI test simulator"));
    const failure = waitForViewer(simulator.name, 1);
    if (failure) refuse(`no visible viewer for ${simulator.name}: ${failure}`);
    break;
  }
  case "prepare": {
    if (!requested) refuse("prepare requires a UDID");
    simulator = resolveTarget(m4Simulator("[ui-tests]", requested, "use {udid} (the iPhone Duo) as the UI test simulator"));
    const others = devices.filter((device) => device.state === "Booted" && device.udid !== simulator.udid).length;
    if (others >= maxBooted()) refuse(`${others} other simulators are booted; at most ${maxBooted() - 1} others may be booted`);
    run("bash", [path.join(__dirname, "sim-guard.sh"), "prepare", simulator.udid], 600000);
    // open-simulator-gui.sh retries the menu for 600s and cuts each osascript call at 300s (the defaults), so it ends by
    // about 1200s, inside this bound.
    const openWindow = () => run("bash", [path.join(__dirname, "open-simulator-gui.sh"), simulator.udid], 1500000);
    openWindow();
    if (!waitForViewer(simulator.name, 50)) break;
    // Simulator.app draws windows only for devices booted while it runs, so a device booted
    // before it launched stays windowless until it boots again. The caller holds its lock.
    const user = spawnSync("bash", ["-c", 'source "$1"; simulator_xcodebuild_pid "$2"', "_", path.join(__dirname, "sim-pool.sh"), simulator.udid], { encoding: "utf8" }).stdout.trim();
    if (user) refuse(`${simulator.name} has no visible window, and xcodebuild pid ${user} is using it, so it is not rebooted. Open its window, or retry after that run ends.`);
    console.error(`[ui-tests] ${simulator.name} has no visible window; rebooting it so Simulator.app draws one`);
    spawnSync("xcrun", ["simctl", "shutdown", simulator.udid], { encoding: "utf8", timeout: 600000 });
    run("xcrun", ["simctl", "boot", simulator.udid], 600000);
    openWindow();
    const failure = waitForViewer(simulator.name, 150);
    if (failure) refuse(`no visible viewer for ${simulator.name}: ${failure}`);
    break;
  }
  default:
    refuse("usage: ui-test-simulator.js select [UDID] | destination <destination> | viewer <UDID> | prepare <UDID>");
}
console.log(simulator.udid);
