# Sourced by build/local-build.sh and build/build-slot.sh.
# The M4 builds and tests only on the iPhone Duo simulator: the user checks the foldable layout there, and an M4
# agent once booted an iPhone 12 on it. The machine is named by its LocalHostName (hc machine jasons-macbook-air;
# imac is Jasons-MacBook-Pro and opti Jasons-Mac-Pro, both unrestricted). Tests stub scutil on PATH.
M4_LOCAL_HOSTNAME=Jasons-MacBook-Air

machine_is_m4() { [ "$(scutil --get LocalHostName 2>/dev/null || true)" = "$M4_LOCAL_HOSTNAME" ]; }

# m4_simulator <label> [udid]: print the simulator UDID to use. Off the M4 it prints the UDID as given. On the M4 an
# empty UDID becomes the one available iPhone Duo, and any other device is refused with exit 2 and a Fix line.
m4_simulator() {
  local label="$1" requested="${2:-}"
  if ! machine_is_m4; then
    printf '%s\n' "$requested"
    return 0
  fi
  xcrun simctl list devices available --json 2>/dev/null | M4_LABEL="$label" M4_REQUESTED="$requested" node -e '
const label = process.env.M4_LABEL, requested = process.env.M4_REQUESTED;
const refuse = (why, fix) => { console.error(label + ": this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but " + why + ". Fix: " + fix); process.exit(2); };
let devices = [];
try { devices = Object.values(JSON.parse(require("fs").readFileSync(0, "utf8")).devices || {}).flat(); }
catch { refuse("xcrun simctl list devices available --json gave no device list", "check that Xcode is selected (xcode-select -p), then run the same command again"); }
const duos = devices.filter((d) => d.isAvailable !== false && String(d.deviceTypeIdentifier || "").endsWith(".iPhone-Duo"));
const useDuo = duos.length === 1
  ? "set PARENTODO_SIMULATOR_ID=" + duos[0].udid + " (the iPhone Duo), or leave it unset so the Duo is picked, then run the same command again"
  : duos.length === 0
    ? "ask the owner to restore the iPhone Duo simulator; do not create, boot or use another device"
    : "set PARENTODO_SIMULATOR_ID to one of " + duos.map((d) => d.udid + " (" + d.name + ")").join(", ") + ", then run the same command again";
if (!requested) {
  if (duos.length === 1) { console.log(duos[0].udid); process.exit(0); }
  refuse(duos.length ? "PARENTODO_SIMULATOR_ID is unset and " + duos.length + " iPhone Duo simulators exist" : "no available iPhone Duo simulator exists", useDuo);
}
if (duos.some((d) => d.udid === requested)) { console.log(requested); process.exit(0); }
const named = devices.find((d) => d.udid === requested);
refuse(requested + " is " + (named ? named.name : "not an available simulator"), useDuo);
'
}
