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

const [mode, requested = ""] = process.argv.slice(2);
const devices = Object.values(JSON.parse(run("xcrun", ["simctl", "list", "devices", "available", "--json"])).devices).flat();
const matches = devices.filter((device) =>
  device.name === "iPhone 18 Pro" && device.isAvailable !== false &&
  device.deviceTypeIdentifier === "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro");
if (matches.length !== 1) refuse("exactly one existing iPhone 18 Pro simulator is required");
const simulator = matches[0];

switch (mode) {
  case "destination": {
    const entries = requested.split(",").map((field) => field.trim().split("="));
    const fields = new Map(entries);
    if (entries.length !== 2 || fields.size !== 2 ||
        fields.get("platform") !== "iOS Simulator" || fields.get("id") !== simulator.udid) {
      refuse(`UI tests require platform=iOS Simulator,id=${simulator.udid}`);
    }
    break;
  }
  case "select":
  case "prepare": {
    if (requested && requested !== simulator.udid) refuse(`UI tests require iPhone 18 Pro (${simulator.udid})`);
    if (mode === "prepare") {
      if (devices.some((device) => device.state === "Booted" && device.udid !== simulator.udid)) {
        refuse("another simulator is booted; UI tests require only iPhone 18 Pro");
      }
      run("bash", [path.join(__dirname, "sim-guard.sh"), "prepare", simulator.udid], 120000);
      run("bash", [path.join(__dirname, "open-simulator-gui.sh")]);
      run("xcrun", ["swift", path.join(__dirname, "check-ui-simulator-viewer.swift"), simulator.name]);
    }
    break;
  }
  default:
    refuse("usage: ui-test-simulator.js select [UDID] | destination <destination> | prepare <UDID>");
}
console.log(simulator.udid);
