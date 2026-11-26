const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const udid = "AAAAAAAA-1111-2222-3333-444444444444";
const iphone12 = (runtimeUdid, name = "iPhone 12") => ({
  udid: runtimeUdid, name, state: "Booted", isAvailable: true,
  deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12",
});

// Simulator's File > Open Simulator menu as tab-separated click paths. With devices in one runtime the
// menu is flat (plus hidden "iOS 17.5 (21F79) - <name>" alternates); with devices in two it nests them
// under one submenu per runtime, titled without the build, each holding the same alternates (as dumped on
// imac, 2026-11-16).
const FLAT_MENU = ["iPhone 12", "iOS 17.5 (21F79) - iPhone 12", "Pool iPhone 12 A", "iOS 17.5 (21F79) - iPhone 12"];
const NESTED_MENU = [
  "iOS 26.3\tiPhone 12", "iOS 26.3\tiOS 26.3 (23D8133) - iPhone 12", "iOS 26.3\tPool iPhone 12 A", "iOS 26.3\tiOS 26.3 (23D8133) - iPhone 12",
  "iOS 26.5\tiPhone 12", "iOS 26.5\tiOS 26.5 (23F77) - iPhone 12", "iOS 26.5\tiPhone 17", "iOS 26.5\tiOS 26.5 (23F77) - iPhone 17",
];

const skipDeviceHub = fs.existsSync("/Volumes/Build/Applications/DeviceHub.app") && "DeviceHub takes precedence on this Mac";

// osascript stub: `osascript - list` prints the menu's top-level titles, `osascript - click <title>...`
// succeeds only when that path exists in the menu. hang makes every call hang like a stuck System Events (sleep 120); the
// fixture then sets a 5s per-call guard and a 30s window, so only the script's own guard ends each call, long before the
// test bound. A stub that answers gets a 300s guard, far above any load delay: under a full `node --test` run on imac the
// stub's answer came after 5s and the menu read as "nothing".
function fixture(t, { devices, menu, hang = false }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "open-sim-gui-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  for (const file of ["open-simulator-gui.sh", "ui-test-simulator.js", "sim-pool.sh"]) {
    fs.copyFileSync(path.join(__dirname, file), path.join(root, file));
  }
  fs.mkdirSync(path.join(root, "lib"));
  for (const lib of ["m4-simulator.js", "m4-simulator.sh"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(root, "lib", lib));
  fs.writeFileSync(path.join(root, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo "${FAKE_LOCAL_HOSTNAME:-Test-Mac}"\n', { mode: 0o755 });
  fs.writeFileSync(path.join(root, "sim-guard.sh"), "#!/bin/bash\nMAX_BOOTED=2\nexit 0\n");
  fs.writeFileSync(path.join(root, "devices.json"), JSON.stringify({ devices }));
  fs.writeFileSync(path.join(root, "menu.tsv"), menu.map((line) => `${line}\n`).join(""));
  const stub = (name, body) => fs.writeFileSync(path.join(root, name), `#!/bin/bash\n${body}\n`, { mode: 0o755 });
  stub("xcrun", `case "$1" in simctl) /bin/cat "${root}/devices.json" ;; swift) exit 0 ;; *) exit 99 ;; esac`);
  stub("xcode-select", `printf '%s\\n' "${root}/Xcode/Contents/Developer"`);
  stub("open", `printf '%s\\n' "$*" >> "${root}/open.log"`);
  stub("osascript", `${hang ? "exec sleep 120" : ""}
shift
mode="$1"; shift
case "$mode" in
  list) /usr/bin/cut -f1 "${root}/menu.tsv" | /usr/bin/awk '!seen[$0]++' ;;
  click)
    item=$(IFS=$'\\t'; printf '%s' "$*")
    printf '%s\\n' "$item" >> "${root}/clicks.log"
    /usr/bin/grep -qxF "$item" "${root}/menu.tsv" ;;
  *) exit 98 ;;
esac`);
  const env = { ...process.env, PATH: `${root}:${process.env.PATH}` };
  delete env.PARENTODO_SIMULATOR_GUI;
  delete env.PARENTODO_SIMULATOR_MENU_CALL_SECONDS;
  Object.assign(env, hang
    ? { PARENTODO_SIMULATOR_MENU_CALL_SECONDS: "5", PARENTODO_SIMULATOR_WINDOW_SECONDS: "30" }
    : { PARENTODO_SIMULATOR_MENU_CALL_SECONDS: "300" });
  const clicks = () => (fs.existsSync(path.join(root, "clicks.log")) ? fs.readFileSync(path.join(root, "clicks.log"), "utf8").trim().split("\n") : []);
  const open = (extraEnv = {}) => spawnSync("bash", [path.join(root, "open-simulator-gui.sh"), udid], { encoding: "utf8", timeout: 1500000, env: { ...env, ...extraEnv } });
  const prepare = () => spawnSync(process.execPath, [path.join(root, "ui-test-simulator.js"), "prepare", udid], { encoding: "utf8", timeout: 3000000, env });
  const opened = () => (fs.existsSync(path.join(root, "open.log")) ? fs.readFileSync(path.join(root, "open.log"), "utf8") : "");
  return { open, prepare, clicks, opened };
}

test("with devices in two runtimes, the device is opened from its own runtime's submenu", { skip: skipDeviceHub }, (t) => {
  const { open, clicks } = fixture(t, {
    devices: {
      "com.apple.CoreSimulator.SimRuntime.iOS-26-3": [iphone12("EEEEEEEE-1111-2222-3333-444444444444")],
      "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [iphone12(udid)],
    },
    menu: NESTED_MENU,
  });
  const result = open();
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(clicks(), ["iOS 26.5\tiPhone 12"]);
});

test("with devices in one runtime, the device is opened from the flat menu", { skip: skipDeviceHub }, (t) => {
  const { open, clicks } = fixture(t, {
    devices: { "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [iphone12(udid, "Pool iPhone 12 A")] },
    menu: FLAT_MENU,
  });
  const result = open();
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(clicks(), ["Pool iPhone 12 A"]);
});

test("a menu without the device fails with what the menu offered", { skip: skipDeviceHub }, (t) => {
  const { open } = fixture(t, {
    devices: { "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [iphone12(udid, "Pool iPhone 12 B")] },
    menu: NESTED_MENU,
  });
  const result = open({ PARENTODO_SIMULATOR_WINDOW_SECONDS: "2" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /could not open the Simulator window for Pool iPhone 12 B \(iOS 26\.5\)/);
  assert.match(result.stderr, /iOS 26\.3, iOS 26\.5/);
});

for (const bad of ["abc", "0", "00", "000", "-3", "2.5"]) {
  test(`PARENTODO_SIMULATOR_MENU_CALL_SECONDS=${bad} is refused with the fix, not read as no guard`, { skip: skipDeviceHub }, (t) => {
    const { open, clicks } = fixture(t, {
      devices: { "com.apple.CoreSimulator.SimRuntime.iOS-17-5": [iphone12(udid, "Pool iPhone 12 A")] },
      menu: FLAT_MENU,
    });
    const result = open({ PARENTODO_SIMULATOR_MENU_CALL_SECONDS: bad });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /PARENTODO_SIMULATOR_MENU_CALL_SECONDS=.* Fix: unset it/);
    assert.deepEqual(clicks(), []);
  });
}

test("prepare reports the window failure itself, not its own timeout, when System Events hangs", { skip: skipDeviceHub }, (t) => {
  const { prepare } = fixture(t, {
    devices: { "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [iphone12(udid)] },
    menu: NESTED_MENU,
    hang: true,
  });
  // The fixture shortens the guard and the window; the defaults must still end inside the bound prepare gives the script.
  const gui = fs.readFileSync(path.join(__dirname, "open-simulator-gui.sh"), "utf8");
  const defaultOf = (re, what) => { const m = gui.match(re); assert.ok(m, `open-simulator-gui.sh no longer declares ${what} as ${re}`); return Number(m[1]); };
  const menuCall = defaultOf(/^MENU_CALL_SECONDS="\$\{PARENTODO_SIMULATOR_MENU_CALL_SECONDS:-(\d+)\}"$/m, "the MENU_CALL_SECONDS default");
  const windowSeconds = defaultOf(/\$\{PARENTODO_SIMULATOR_WINDOW_SECONDS:-(\d+)\}/, "the window default");
  const bound = fs.readFileSync(path.join(__dirname, "ui-test-simulator.js"), "utf8").match(/"open-simulator-gui\.sh"\), simulator\.udid\], (\d+)\)/);
  assert.ok(bound, "ui-test-simulator.js no longer bounds open-simulator-gui.sh with a literal");
  assert.ok((windowSeconds + 2 * menuCall) * 1000 < Number(bound[1]), `the ${windowSeconds}s window plus two ${menuCall}s menu calls does not fit the ${bound[1]} ms prepare gives open-simulator-gui.sh`);
  const result = prepare();
  assert.equal(result.status, 2);
  assert.doesNotMatch(result.stderr, /ETIMEDOUT/);
  assert.match(result.stderr, /could not open the Simulator window for iPhone 12/);
});

// Review round 2, finding 4: opening Simulator with -CurrentDeviceUDID boots that device, and the script took any UDID.
test("on the M4, a UDID other than the iPhone Duo is refused before Simulator opens", (t) => {
  const duo = "DDDDDDDD-0000-4000-8000-00000000D0D0";
  const root = fixture(t, {
    devices: { "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [iphone12(udid), { ...iphone12(duo, "iPhone Duo"), deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" }] },
    menu: FLAT_MENU,
  });
  const result = root.open({ FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Air" });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`open-simulator-gui: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${udid} is iPhone 12\\. Fix: pass ${duo} \\(the iPhone Duo\\) as the UDID`));
  assert.equal(result.stdout, "");
  assert.deepEqual(root.clicks(), []);
  assert.equal(root.opened(), "", "Simulator was opened");
});
