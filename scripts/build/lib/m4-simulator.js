#!/usr/bin/env node
// The one M4 simulator guard. The M4 builds and tests only on the iPhone Duo simulator: the user checks the foldable
// layout there, and an M4 agent once booted an iPhone 12 on it. Every script that picks, boots or targets a simulator
// calls this (from shell through lib/m4-simulator.sh); scripts/verify/check-simulator-guard.js fails a script that does not.
//   node m4-simulator.js simulator <label> [udid] [how]       print the UDID to use, or refuse (exit 2)
//   node m4-simulator.js destination <label> <dest> [how]     print the xcodebuild destination unchanged, or refuse (exit 2)
// how: the Fix's instruction for choosing the Duo in the caller's own terms, with {udid} for the Duo's UDID.
// Off the M4 both print their input unchanged. The M4 is named by LocalHostName in lib/m4-simulator.sh; tests stub scutil.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const M4_LOCAL_HOSTNAME = fs.readFileSync(path.join(__dirname, "m4-simulator.sh"), "utf8").match(/^M4_LOCAL_HOSTNAME=(\S+)$/m)[1];
const DUO_TYPE = ".iPhone-Duo";

function machineIsM4() {
  const result = spawnSync("scutil", ["--get", "LocalHostName"], { encoding: "utf8" });
  return result.status === 0 && result.stdout.trim() === M4_LOCAL_HOSTNAME;
}

function refuse(label, why, fix) {
  console.error(`${label}: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${why}. Fix: ${fix}`);
  process.exit(2);
}

function availableDevices(label) {
  const result = spawnSync("xcrun", ["simctl", "list", "devices", "available", "--json"], { encoding: "utf8", timeout: 600000 });
  try {
    return Object.values(JSON.parse(result.stdout).devices || {}).flat();
  } catch {
    return refuse(label, "xcrun simctl list devices available --json gave no device list", "check that Xcode is selected (xcode-select -p), then run the same command again");
  }
}

const BY_ENV = "set PARENTODO_SIMULATOR_ID={udid} (the iPhone Duo), or leave it unset so the Duo is picked";
const BY_DESTINATION = "pass -destination 'platform=iOS Simulator,id={udid}' (the iPhone Duo)";

// The UDID to use: off the M4 the one requested ("" when none); on the M4 the iPhone Duo, or the process exits 2.
function m4Simulator(label, requested = "", how = BY_ENV) {
  if (!machineIsM4()) return requested;
  const devices = availableDevices(label);
  const duos = devices.filter((d) => d.isAvailable !== false && String(d.deviceTypeIdentifier || "").endsWith(DUO_TYPE));
  const useDuo = duos.length === 1
    ? `${how.replaceAll("{udid}", duos[0].udid)}, then run the same command again`
    : duos.length === 0
      ? "ask the owner to restore the iPhone Duo simulator; do not create, boot or use another device"
      : `${(how === BY_ENV ? "set PARENTODO_SIMULATOR_ID={udid}" : how).replaceAll("{udid}", "<udid>")}, where <udid> is one of ${duos.map((d) => `${d.udid} (${d.name})`).join(", ")}, then run the same command again`;
  if (!requested) {
    if (duos.length === 1) return duos[0].udid;
    return refuse(label, duos.length ? `PARENTODO_SIMULATOR_ID is unset and ${duos.length} iPhone Duo simulators exist` : "no available iPhone Duo simulator exists", useDuo);
  }
  if (duos.some((d) => d.udid === requested)) return requested;
  const named = devices.find((d) => d.udid === requested);
  return refuse(label, `${requested} is ${named ? named.name : "not an available simulator"}`, useDuo);
}

// An xcodebuild -destination: off the M4 unchanged; on the M4 a generic destination (no device), or an id= naming the Duo.
function m4Destination(label, destination, how = BY_DESTINATION) {
  if (!machineIsM4()) return destination;
  if (/^generic\//.test(destination.trim())) return destination;
  const id = destination.split(",").map((field) => field.trim()).find((field) => field.startsWith("id="));
  if (!id) {
    const duo = m4Simulator(label, "", how);
    return refuse(label, `the destination '${destination}' names a simulator by name, not by id`, `${how.replaceAll("{udid}", duo)}, then run the same command again`);
  }
  m4Simulator(label, id.slice(3), how);
  return destination;
}

module.exports = { machineIsM4, m4Simulator, m4Destination };

if (require.main === module) {
  const [mode, label, value = "", how] = process.argv.slice(2);
  if (mode === "simulator" && label) console.log(m4Simulator(label, value, how || undefined));
  else if (mode === "destination" && label && value) console.log(m4Destination(label, value, how || undefined));
  else {
    console.error("usage: m4-simulator.js simulator <label> [udid] [how] | destination <label> <destination> [how]");
    process.exit(4);
  }
}
