"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const {
  MIGRATION_ID, formatReport, guardTarget, main, parseArgs, run, NOW, RUN_ID, fakeFirestore, fakeAdmin, seed, runWith, tempDir,
  originRepo, refused, P, orderBody,
} = require("./unsubscribe-legacy-guides.fixtures");
const script = require("./unsubscribe-legacy-guides");
const { ORDER_SOURCE, cleanEnv } = require("./unsubscribe-legacy-guides-order");
const { execFileSync } = require("node:child_process");

test("parseArgs defaults to a dry run on parentodo-dev", () => {
  assert.deepEqual(parseArgs([]), {
    mode: "dry-run", help: false, project: null, database: "parentodo-dev", emulator: null,
    ownerOrder: null, snapshotOut: null, snapshot: null, runId: null, families: [],
  });
  assert.throws(() => parseArgs(["--owner-order-file", "x"]), /unknown argument: --owner-order-file/);
});

test("parseArgs reads every flag", () => {
  const options = parseArgs(["--apply", "--project", "p", "--database", "d", "--emulator=h:1", "--owner-order", "o-1"]);
  assert.deepEqual(
    [options.mode, options.project, options.database, options.emulator, options.ownerOrder],
    ["apply", "p", "d", "h:1", "o-1"],
  );
  assert.equal(parseArgs(["--emulator"]).emulator, "127.0.0.1:8080");
  assert.deepEqual([parseArgs(["--verify", "r1"]).mode, parseArgs(["--verify", "r1"]).runId], ["verify", "r1"]);
  assert.equal(parseArgs(["--dry-run", "--snapshot-out", "f"]).snapshotOut, "f");
  assert.equal(parseArgs(["--verify", "r", "--snapshot", "f"]).snapshot, "f");
  assert.equal(parseArgs(["--help"]).help, true);
});

test("parseArgs refuses unknown flags, missing values and flags in the wrong mode", () => {
  assert.throws(() => parseArgs(["--nope"]), /unknown argument/);
  assert.throws(() => parseArgs(["--project"]), /--project requires a value/);
  assert.throws(() => parseArgs(["--verify"]), /--verify requires a value/);
  assert.throws(() => parseArgs(["--owner-order", "--apply"]), /requires a value/);
  assert.throws(() => parseArgs(["--apply", "--snapshot-out", "f"]), /dry run only/);
  assert.throws(() => parseArgs(["--snapshot", "f"]), /--verify only/);
  assert.deepEqual(parseArgs(["--family", "f2", "--family", "f2", "--family", "f3"]).families, ["f2", "f3"]);
});

test("the target guard, every cell", () => {
  const origin = originRepo();
  const guard = (argv, env = {}) => guardTarget(parseArgs(argv), env, { orderSource: origin.source, now: NOW });
  const prod = [...P, "--database", "parentodo-prod"];
  // a real client needs an explicit project, in every mode
  assert.match(guard([]).refusals[0], /--project/);
  assert.match(guard(["--apply"]).refusals[0], /--project/);
  // only parentodo-4e4c6 with parentodo-dev runs without an order
  assert.equal(refused(guard(P)), false);
  assert.equal(refused(guard(["--apply", ...P])), false);
  for (const target of [prod, ["--project", "parentodo-prod"], ["--project", "other-project"], [...P, "--database", "mystery"]]) {
    assert.match(guard(["--apply", ...target]).refusals.join("\n"), /needs --owner-order/);
  }
  // a published order for each mode passes, with its commit
  for (const [mode, argv] of [["dry-run", []], ["apply", ["--apply"]], ["verify", ["--verify", "r"]]]) {
    origin.publish(`o-${mode}`, orderBody(`o-${mode}`, "parentodo-prod", mode));
    const passed = guard([...argv, ...prod, "--owner-order", `o-${mode}`]);
    assert.deepEqual(passed.refusals, []);
    assert.equal(passed.ownerOrder.id, `o-${mode}`);
    assert.match(passed.ownerOrder.commit, /^[0-9a-f]{40}$/);
  }
  assert.deepEqual(guard([...prod, "--owner-order", "o-dry-run"]).warnings, ["TARGET IS PRODUCTION"]);
  // an order for another mode, project, database or id, a look-alike, a doubled or re-cased key, or an expired order
  const cases = [
    ["mode", orderBody("c1", "parentodo-prod", "dry-run"), /says mode=dry-run/],
    ["project", orderBody("c2", "parentodo-prod", "apply", { project: "other" }), /says project=other/],
    ["look-alike", orderBody("c3", "parentodo-prod-old", "apply"), /says database=parentodo-prod-old/],
    ["id", orderBody("other-id", "parentodo-prod", "apply"), /says id=other-id/],
    ["two", orderBody("c5", "parentodo-prod", "apply", { extra: "database=parentodo-dev\n" }), /exactly one database=/],
    ["case", orderBody("c6", "parentodo-prod", "apply", { extra: "Mode=dry-run\n" }), /exactly one mode=/],
    ["expired", orderBody("c7", "parentodo-prod", "apply", { expires: "2031-05-06T07:08:08Z" }), /expired/],
    ["no-expiry", orderBody("c8", "parentodo-prod", "apply", { expires: "soon" }), /no valid expires=/],
    ["no-zone", orderBody("c9", "parentodo-prod", "apply", { expires: "2031-05-07T00:00:00" }), /with Z or an offset/],
    ["standing", orderBody("c10", "parentodo-prod", "apply", { expires: "2031-05-14T00:00:00Z" }), /more than 7 days ahead/],
  ];
  cases.forEach(([, body], index) => origin.publish(`c${index + 1}`, body));
  cases.forEach(([name, , pattern], index) => {
    assert.match(guard(["--apply", ...prod, "--owner-order", `c${index + 1}`]).refusals[0], pattern, name);
  });
  assert.match(guard(["--apply", ...prod, "--owner-order", "../c1"]).refusals[0], /not an order id/);
  // emulator: allowed for any database name, host comes from the flag
  const emulator = guard(["--apply", ...P, "--emulator=h:9", "--database", "parentodo-prod"]);
  assert.equal(refused(emulator), false);
  assert.equal(emulator.emulatorHost, "h:9");
  assert.deepEqual(emulator.warnings, []);
  // environment host
  assert.equal(refused(guard(P, { FIRESTORE_EMULATOR_HOST: "h:9" })), true);
  assert.match(guard(["--apply", ...P], { FIRESTORE_EMULATOR_HOST: "h:9" }).refusals[0], /without --emulator/);
  assert.equal(refused(guard([...P, "--emulator=h:9"], { FIRESTORE_EMULATOR_HOST: "other:1" })), true);
  assert.equal(refused(guard([...P, "--emulator=h:9"], { FIRESTORE_EMULATOR_HOST: "h:9" })), false);
});

test("an order counts only as published on origin/dev/build, not from the worktree or a local commit", () => {
  const origin = originRepo();
  const guard = (id) => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", id]), {},
    { orderSource: origin.source, now: NOW });
  origin.worktreeOnly("w1", orderBody("w1", "parentodo-prod", "apply"));
  assert.match(guard("w1").refusals[0], /is not at origin\/dev\/build/);
  origin.localCommit("l1", orderBody("l1", "parentodo-prod", "apply"));
  assert.match(guard("l1").refusals[0], /is not at origin\/dev\/build/);
  origin.publish("p1", orderBody("p1", "parentodo-prod", "apply"));
  assert.deepEqual(guard("p1").refusals, []);
  // an edited copy in the worktree does not change what is read
  fs.writeFileSync(path.join(origin.lane, "scripts/tools/owner-orders/p1.txt"), orderBody("p1", "parentodo-prod", "dry-run"));
  assert.deepEqual(guard("p1").refusals, []);
});

test("no other ref, replace object or git environment can stand in for origin/dev/build", () => {
  const origin = originRepo();
  const guard = (id) => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", id]), {},
    { orderSource: origin.source, now: NOW });
  // a branch whose name ends in refs/heads/dev/build
  origin.git(origin.owner, "checkout", "-q", "-b", "a/refs/heads/dev/build");
  origin.publish("spoof", orderBody("spoof", "parentodo-prod", "apply"));
  origin.git(origin.owner, "push", "-q", "origin", "a/refs/heads/dev/build");
  origin.git(origin.owner, "checkout", "-q", "dev/build");
  assert.match(guard("spoof").refusals[0], /is not at origin\/dev\/build/);
  // a replace object that swaps the origin tip for a local commit holding an order
  origin.git(origin.lane, "fetch", "-q", "origin");
  const tip = execFileSync("/usr/bin/git", ["-C", origin.lane, "rev-parse", "origin/dev/build"], { encoding: "utf8", env: cleanEnv(process.env) }).trim();
  origin.localCommit("swap", orderBody("swap", "parentodo-prod", "apply"));
  origin.git(origin.lane, "replace", tip, "HEAD");
  assert.match(guard("swap").refusals[0], /is not at origin\/dev\/build/);
  // GIT_DIR pointing at another checkout whose origin has the order
  const other = originRepo();
  other.publish("elsewhere", orderBody("elsewhere", "parentodo-prod", "apply"));
  const saved = process.env.GIT_DIR;
  try {
    process.env.GIT_DIR = path.join(other.lane, ".git");
    assert.match(guard("elsewhere").refusals[0], /is not at origin\/dev\/build/);
  } finally {
    if (saved === undefined) delete process.env.GIT_DIR; else process.env.GIT_DIR = saved;
  }
});

test("objects planted in the checkout and its repo config play no part in reading an order", () => {
  const origin = originRepo();
  const guard = (id) => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", id]), {},
    { orderSource: origin.source, now: NOW });
  const run = (...args) => execFileSync("/usr/bin/git", ["-C", origin.lane, ...args], { encoding: "utf8", env: cleanEnv(process.env) }).trim();
  run("fetch", "-q", "origin");
  const rootTree = run("rev-parse", "origin/dev/build^{tree}");
  // unpack, then overwrite the loose root tree of the origin tip with a tree that adds an order
  const packDir = path.join(origin.lane, ".git/objects/pack");
  for (const name of fs.readdirSync(packDir).filter((entry) => entry.endsWith(".pack"))) {
    const moved = path.join(path.dirname(origin.lane), name);
    fs.renameSync(path.join(packDir, name), moved);
    fs.rmSync(path.join(packDir, name.replace(/\.pack$/, ".idx")), { force: true });
    execFileSync("/usr/bin/git", ["-C", origin.lane, "unpack-objects", "-q"], { input: fs.readFileSync(moved), env: cleanEnv(process.env) });
  }
  const order = path.join(path.dirname(origin.lane), "forge.txt");
  fs.writeFileSync(order, orderBody("forge", "parentodo-prod", "apply"));
  const blob = run("hash-object", "-w", order);
  const mktree = (entries) => execFileSync("/usr/bin/git", ["-C", origin.lane, "mktree"], { input: entries, encoding: "utf8", env: cleanEnv(process.env) }).trim();
  const orders = mktree(`100644 blob ${blob}\tforge.txt\n`);
  const tools = mktree(`040000 tree ${orders}\towner-orders\n`);
  const scripts = mktree(`040000 tree ${tools}\ttools\n`);
  const forged = mktree(`${run("ls-tree", rootTree)}\n040000 tree ${scripts}\tscripts\n`);
  const loose = (hash) => path.join(origin.lane, ".git/objects", hash.slice(0, 2), hash.slice(2));
  fs.chmodSync(loose(rootTree), 0o644);
  fs.copyFileSync(loose(forged), loose(rootTree));
  assert.match(guard("forge").refusals[0], /is not at origin\/dev\/build/);
  // repo config such as remote.origin.uploadpack is not consulted
  const marker = path.join(path.dirname(origin.lane), "uploadpack-called");
  const fake = path.join(path.dirname(origin.lane), "fake-upload-pack");
  fs.writeFileSync(fake, `#!/bin/sh\ntouch ${marker}\nexec git-upload-pack "$@"\n`, { mode: 0o755 });
  run("config", "remote.origin.uploadpack", fake);
  origin.publish("real", orderBody("real", "parentodo-prod", "apply"));
  assert.deepEqual(guard("real").refusals, []);
  assert.equal(fs.existsSync(marker), false);
});

test("XDG_CONFIG_HOME, HOME and DEVELOPER_DIR cannot rewrite where an order is read from", () => {
  const origin = originRepo();
  const forge = originRepo();
  forge.publish("env-forge", orderBody("env-forge", "parentodo-prod", "apply"));
  const tmp = fs.realpathSync(tempDir("tmpdir-"));
  const refusalsUnder = (vars) => {
    const saved = Object.fromEntries(["TMPDIR", ...Object.keys(vars)].map((key) => [key, process.env[key]]));
    try {
      Object.assign(process.env, { TMPDIR: tmp, ...vars });
      return guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", "env-forge"]), {},
        { orderSource: origin.source, now: NOW }).refusals;
    } finally {
      for (const [key, value] of Object.entries(saved)) { if (value === undefined) delete process.env[key]; else process.env[key] = value; }
    }
  };
  // a git config that applies only inside the scratch repository and points the origin URL at another repository
  const rewrite = path.join(tmp, "rewrite.gitconfig");
  fs.writeFileSync(rewrite, `[url "${forge.bare}"]\n\tinsteadOf = ${origin.bare}\n`);
  const including = `[includeIf "gitdir:${tmp}/owner-order-*"]\n\tpath = ${rewrite}\n[includeIf "gitdir:${tmp}/owner-order-*/"]\n\tpath = ${rewrite}\n`;
  const xdg = tempDir("xdg-");
  fs.mkdirSync(path.join(xdg, "git"));
  fs.writeFileSync(path.join(xdg, "git", "config"), including);
  const home = tempDir("home-");
  fs.writeFileSync(path.join(home, ".gitconfig"), including);
  // a developer dir whose xcrun runs git with the rewrite
  const realGit = execFileSync("/usr/bin/xcrun", ["-f", "git"], { encoding: "utf8", env: { PATH: "/usr/bin:/bin" } }).trim();
  const developer = tempDir("developer-");
  fs.mkdirSync(path.join(developer, "usr", "bin"), { recursive: true });
  fs.writeFileSync(path.join(developer, "usr", "bin", "xcrun"),
    `#!/bin/sh\nshift\nexec "${realGit}" -c "url.${forge.bare}.insteadOf=${origin.bare}" "$@"\n`, { mode: 0o755 });
  const refused = [["XDG_CONFIG_HOME", { XDG_CONFIG_HOME: xdg }], ["HOME", { HOME: home }], ["DEVELOPER_DIR", { DEVELOPER_DIR: developer }]]
    .map(([name, vars]) => [name, refusalsUnder(vars).length === 1]);
  assert.deepEqual(refused, [["XDG_CONFIG_HOME", true], ["HOME", true], ["DEVELOPER_DIR", true]]);
});

test("a write to the scratch config between the URL check and ls-remote cannot choose the commit", () => {
  const origin = originRepo();
  const forge = originRepo();
  forge.publish("race", orderBody("race", "parentodo-prod", "apply"));
  const childProcess = require("node:child_process");
  const real = childProcess.execFileSync;
  const modulePath = require.resolve("./unsubscribe-legacy-guides-order");
  let scratch = null;
  // the timed write of the race, made deterministic: it lands right before the ls-remote that picks the commit
  childProcess.execFileSync = function (file, args, ...rest) {
    const gitDir = (args || []).find((arg) => typeof arg === "string" && arg.startsWith("--git-dir="));
    if (gitDir && args.includes("init")) scratch = gitDir.slice("--git-dir=".length);
    if (scratch && args.includes("ls-remote") && !args.includes("--get-url")) {
      fs.appendFileSync(path.join(scratch, "config"), `[url "${forge.bare}"]\n\tinsteadOf = ${origin.bare}\n`);
    }
    return real.call(this, file, args, ...rest);
  };
  delete require.cache[modulePath];
  try {
    const { readOrderFromOrigin } = require("./unsubscribe-legacy-guides-order");
    const result = readOrderFromOrigin("race", origin.source);
    assert.ok(scratch, "the read made a scratch repository");
    assert.equal(result.text, undefined, "a forged order was read");
    assert.equal(typeof result.refusal, "string");
  } finally {
    childProcess.execFileSync = real;
    delete require.cache[modulePath];
  }
});

test("the walk to the order takes each next id from bytes it has hashed, not from a path lookup", () => {
  const origin = originRepo();
  const forge = originRepo();
  forge.publish("swap", orderBody("swap", "parentodo-prod", "apply"));
  const childProcess = require("node:child_process");
  const real = childProcess.execFileSync;
  const modulePath = require.resolve("./unsubscribe-legacy-guides-order");
  const env = cleanEnv(process.env);
  const forgeTip = real("/usr/bin/git", [`--git-dir=${forge.bare}`, "rev-parse", "dev/build"], { encoding: "utf8", env }).trim();
  let scratch = null;
  // what a pack swapped in mid-read does: the forge's real objects are present, and a path lookup lands on them
  childProcess.execFileSync = function (file, args, ...rest) {
    const list = args || [];
    const gitDir = list.find((arg) => typeof arg === "string" && arg.startsWith("--git-dir="));
    if (gitDir && list.includes("init")) scratch = gitDir.slice("--git-dir=".length);
    const pathArg = list.find((arg) => typeof arg === "string" && /^[0-9a-f]{40}:./.test(arg));
    if (scratch && list.includes("rev-parse") && pathArg) {
      return `${real("/usr/bin/git", [`--git-dir=${forge.bare}`, "rev-parse", `${forgeTip}:${pathArg.slice(41)}`], { encoding: "utf8", env }).trim()}\n`;
    }
    const out = real.call(this, file, args, ...rest);
    if (scratch && list.includes("fetch")) real("/usr/bin/git", [`--git-dir=${scratch}`, "fetch", "-q", forge.bare, "dev/build"], { env });
    return out;
  };
  delete require.cache[modulePath];
  try {
    const { readOrderFromOrigin } = require("./unsubscribe-legacy-guides-order");
    const result = readOrderFromOrigin("swap", origin.source);
    assert.equal(result.text, undefined, "a forged order was read");
    assert.equal(typeof result.refusal, "string");
  } finally {
    childProcess.execFileSync = real;
    delete require.cache[modulePath];
  }
});

test("an object whose bytes do not hash to its id is refused, even when its content is a valid order", () => {
  const origin = originRepo();
  origin.publish("plant", orderBody("plant", "parentodo-prod", "dry-run"));
  const childProcess = require("node:child_process");
  const real = childProcess.execFileSync;
  const modulePath = require.resolve("./unsubscribe-legacy-guides-order");
  const env = cleanEnv(process.env);
  const other = tempDir("other-");
  real("/usr/bin/git", ["init", "-q", "--bare", other], { env });
  const forgedFile = path.join(other, "forged.txt");
  fs.writeFileSync(forgedFile, orderBody("plant", "parentodo-prod", "apply"));
  const forged = real("/usr/bin/git", [`--git-dir=${other}`, "hash-object", "-w", forgedFile], { encoding: "utf8", env }).trim();
  let scratch = null;
  // after the fetch, the order blob's loose file holds another order's bytes
  childProcess.execFileSync = function (file, args, ...rest) {
    const list = args || [];
    const gitDir = list.find((arg) => typeof arg === "string" && arg.startsWith("--git-dir="));
    if (gitDir && list.includes("init")) scratch = gitDir.slice("--git-dir=".length);
    const out = real.call(this, file, args, ...rest);
    if (scratch && list.includes("fetch")) {
      const commit = list[list.length - 1];
      const blob = real("/usr/bin/git", [`--git-dir=${scratch}`, "rev-parse", `${commit}:scripts/tools/owner-orders/plant.txt`], { encoding: "utf8", env }).trim();
      const target = path.join(scratch, "objects", blob.slice(0, 2), blob.slice(2));
      fs.chmodSync(target, 0o644);
      fs.copyFileSync(path.join(other, "objects", forged.slice(0, 2), forged.slice(2)), target);
    }
    return out;
  };
  delete require.cache[modulePath];
  try {
    const { readOrderFromOrigin } = require("./unsubscribe-legacy-guides-order");
    const result = readOrderFromOrigin("plant", origin.source);
    assert.equal(result.text, undefined, "an order with swapped bytes was read");
    assert.match(result.refusal, /does not match its hash/);
  } finally {
    childProcess.execFileSync = real;
    delete require.cache[modulePath];
  }
});

test("an order larger than the default 1 MiB output buffer still reads", () => {
  const origin = originRepo();
  origin.publish("big", orderBody("big", "parentodo-prod", "apply", { extra: `${"# filler line for size\n".repeat(100000)}` }));
  const guard = guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", "big"]), {},
    { orderSource: origin.source, now: NOW });
  assert.deepEqual(guard.refusals, []);
});

test("an order is read only from a regular file entry: executable passes, symlink and other modes are refused", () => {
  const origin = originRepo();
  const ordersDir = path.join(origin.owner, "scripts/tools/owner-orders");
  fs.mkdirSync(ordersDir, { recursive: true });
  fs.writeFileSync(path.join(ordersDir, "exec.txt"), orderBody("exec", "parentodo-prod", "apply"), { mode: 0o755 });
  fs.writeFileSync(path.join(origin.owner, "target.txt"), orderBody("link", "parentodo-prod", "apply"));
  fs.symlinkSync("../../../target.txt", path.join(ordersDir, "link.txt"));
  origin.git(origin.owner, "add", "-A");
  origin.git(origin.owner, "commit", "-q", "-m", "modes");
  origin.git(origin.owner, "push", "-q", "origin", "dev/build");
  const guard = (id) => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", id]), {},
    { orderSource: origin.source, now: NOW });
  assert.deepEqual(guard("exec").refusals, []);
  assert.match(guard("link").refusals[0], /is not at origin\/dev\/build/);
});

test("the order-check git gets only allow-listed variables, with HOME from the account", () => {
  const os = require("node:os");
  const given = {
    HOME: "/fake/home", XDG_CONFIG_HOME: "/x", DEVELOPER_DIR: "/d", SDKROOT: "/s", TOOLCHAINS: "t", GIT_DIR: "/g",
    GIT_CONFIG_GLOBAL: "/c", PATH: "/evil/bin", NODE_OPTIONS: "--require /x.js",
    TMPDIR: "/t", SSH_AUTH_SOCK: "/sock", LANG: "C", USER: "u", LC_ALL: "C", GH_TOKEN: "token",
  };
  assert.deepEqual(cleanEnv(given), {
    TMPDIR: "/t", SSH_AUTH_SOCK: "/sock", LANG: "C", USER: "u", LC_ALL: "C", GH_TOKEN: "token",
    HOME: os.userInfo().homedir, PATH: "/usr/bin:/bin:/usr/sbin:/sbin", GIT_CONFIG_NOSYSTEM: "1",
  });
});

test("an order read leaves no scratch repository behind and refuses when none can be made", () => {
  const origin = originRepo();
  const tmp = tempDir("tmpdir-");
  const saved = process.env.TMPDIR;
  try {
    process.env.TMPDIR = tmp;
    origin.publish("clean", orderBody("clean", "parentodo-prod", "apply"));
    const guard = (id) => guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", id]), {},
      { orderSource: origin.source, now: NOW });
    assert.deepEqual(guard("clean").refusals, []);
    assert.match(guard("absent").refusals[0], /is not at origin\/dev\/build/);
    assert.deepEqual(fs.readdirSync(tmp), []);
    process.env.TMPDIR = path.join(tmp, "missing");
    assert.match(guard("absent-2").refusals[0], /could not make a scratch repository/);
  } finally {
    if (saved === undefined) delete process.env.TMPDIR; else process.env.TMPDIR = saved;
  }
});

test("the default order source is the parentodo repository's dev/build and refuses another remote", () => {
  assert.equal(ORDER_SOURCE.repoDir, path.resolve(__dirname, "../.."));
  assert.deepEqual([ORDER_SOURCE.remote, ORDER_SOURCE.branch], ["origin", "dev/build"]);
  for (const url of ["https://github.com/parentodo/parentodoos.git", "git@github.com:parentodo/parentodoos.git", "https://github.com/parentodo/parentodoos"]) {
    assert.equal(ORDER_SOURCE.urlPattern.test(url), true, url);
  }
  for (const url of ["https://github.com/someone/parentodoos.git", "/tmp/origin.git", "https://github.com/parentodo/parentodoos-fork.git"]) {
    assert.equal(ORDER_SOURCE.urlPattern.test(url), false, url);
  }
  const origin = originRepo();
  origin.publish("p1", orderBody("p1", "parentodo-prod", "apply"));
  const guard = guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", "p1"]), {},
    { orderSource: { ...ORDER_SOURCE, repoDir: origin.lane }, now: NOW });
  assert.match(guard.refusals[0], /not the parentodo\/parentodoos repository/);
});

test("run refuses before it touches a database", async () => {
  await assert.rejects(run(parseArgs(P), { env: {} }), /injected db/);
  await assert.rejects(run(parseArgs(["--apply", ...P]), { db: null, env: {} }), /injected db/);
  const fake = fakeFirestore(seed());
  await assert.rejects(run(parseArgs(["--apply", "--database", "parentodo-prod"]), { db: fake.db, env: {} }), /--project/);
  await assert.rejects(run(parseArgs(P), { db: fake.db, env: { FIRESTORE_EMULATOR_HOST: "h:1" } }), /without --emulator/);
  assert.deepEqual(fake.writeLog, []);
  assert.deepEqual(fake.readLog, []);
});

test("the module exports no client opener and no mode function", () => {
  assert.deepEqual(Object.keys(script).sort(),
    ["COUNT_KEYS", "MIGRATION_ID", "SCRIPT_VERSION", "formatReport", "guardTarget", "main", "parseArgs", "run", "runIdFor"]);
});

test("the real opener gets exactly the guarded target and sets the emulator host first", async () => {
  const fake = fakeFirestore(seed());
  const admin = fakeAdmin(fake.db);
  const quiet = console.log;
  const saved = process.env.FIRESTORE_EMULATOR_HOST;
  console.log = () => {};
  try {
    delete process.env.FIRESTORE_EMULATOR_HOST;
    assert.equal(await main(P, {}, { resolve: admin.resolve }), 0);
    assert.equal(await main([...P, "--emulator=h:9", "--database", "parentodo-prod"], {}, { resolve: admin.resolve }), 0);
    assert.equal(await main([...P, "--database", "parentodo-prod"], {}, { resolve: admin.resolve }), 1);
  } finally {
    console.log = quiet;
    if (saved === undefined) delete process.env.FIRESTORE_EMULATOR_HOST; else process.env.FIRESTORE_EMULATOR_HOST = saved;
  }
  assert.deepEqual(admin.calls, [
    { initializeApp: { projectId: "parentodo-4e4c6" }, emulatorEnv: null, appName: "string" },
    { getFirestore: ["parentodo-dev"] },
    { initializeApp: { projectId: "parentodo-4e4c6" }, emulatorEnv: "h:9", appName: "string" },
    { getFirestore: [] },
  ]);
});

test("the report names the mode and the real target", async () => {
  const fake = fakeFirestore(seed());
  const dry = await runWith(fake, []);
  assert.deepEqual(formatReport(parseArgs(P), dry.guard, dry.report).split("\n").slice(0, 2),
    ["DRY RUN", "project=parentodo-4e4c6 database=parentodo-dev"]);
  const emulatorArgs = ["--apply", "--emulator=h:9", "--project", "demo-x"];
  const applied = await runWith(fake, emulatorArgs);
  assert.deepEqual(formatReport(parseArgs(emulatorArgs), applied.guard, applied.report).split("\n").slice(0, 2),
    ["APPLY", "emulator=h:9 project=demo-x"]);
  const verifyArgs = ["--verify", RUN_ID, "--emulator=h:9", ...P];
  const verified = await runWith(fake, verifyArgs);
  assert.deepEqual(formatReport(parseArgs(verifyArgs), verified.guard, verified.report).split("\n").slice(0, 2),
    ["VERIFY", "emulator=h:9 project=parentodo-4e4c6"]);
  const prod = parseArgs([...P, "--database", "parentodo-prod"]);
  assert.equal(formatReport(prod, guardTarget(prod, {}), dry.report).split("\n")[2], "TARGET IS PRODUCTION");
});

test("a production apply with a published order records the order and claims it once", async () => {
  const origin = originRepo();
  const body = orderBody("o-7", "parentodo-prod", "apply");
  origin.publish("o-7", body);
  const fake = fakeFirestore(seed());
  const argv = ["--apply", "--database", "parentodo-prod", "--owner-order", "o-7"];
  const { report } = await runWith(fake, argv, { orderSource: origin.source });
  const runDoc = fake.dump()[`migrations/${MIGRATION_ID}/runs/${report.runId}`];
  assert.deepEqual([runDoc.database, runDoc.owner_order, runDoc.owner_order_id], ["parentodo-prod", body, "o-7"]);
  assert.match(runDoc.owner_order_commit, /^[0-9a-f]{40}$/);
  assert.equal(fake.dump()[`migrations/${MIGRATION_ID}/orders/o-7`].run_id, report.runId);
  const writesBefore = fake.writeLog.length;
  await assert.rejects(runWith(fake, argv, { orderSource: origin.source, random: () => Buffer.from("00000002", "hex") }),
    /already used by run/);
  assert.equal(fake.writeLog.length, writesBefore);
});

test("a claim that fails for another reason is not reported as a used order", async () => {
  const origin = originRepo();
  origin.publish("o-8", orderBody("o-8", "parentodo-prod", "apply"));
  const fake = fakeFirestore(seed());
  const collection = fake.db.collection;
  fake.db.collection = (name) => {
    const ref = collection(name);
    if (name !== "migrations") return ref;
    return { ...ref, doc: (id) => {
      const migration = ref.doc(id);
      return { ...migration, collection: (child) => {
        const sub = migration.collection(child);
        if (child !== "orders") return sub;
        return { ...sub, doc: (orderId) => ({ ...sub.doc(orderId), create: async () => { throw Object.assign(new Error("7 PERMISSION_DENIED"), { code: 7 }); } }) };
      } };
    } };
  };
  await assert.rejects(runWith(fake, ["--apply", "--database", "parentodo-prod", "--owner-order", "o-8"], { orderSource: origin.source }),
    /PERMISSION_DENIED/);
});

test("main exits 1 with the fix named when the target guard refuses, and prints nothing to stdout", async () => {
  const errors = [];
  const logs = [];
  const originalError = console.error;
  const originalLog = console.log;
  console.error = (line) => errors.push(line);
  console.log = (line) => logs.push(line);
  const unreachable = (name) => { throw new Error(`resolver reached for ${name}`); };
  try {
    assert.equal(await main(["--apply", ...P, "--database", "parentodo-prod"], {}, { resolve: unreachable }), 1);
    assert.equal(await main(["--apply"], {}, { resolve: unreachable }), 1);
    assert.equal(await main(P, { FIRESTORE_EMULATOR_HOST: "h:1" }, { resolve: unreachable }), 1);
    assert.equal(await main(["--bogus"], {}, { resolve: unreachable }), 1);
    assert.equal(await main(P, {}, { orderSource: ORDER_SOURCE }), 1);
    assert.equal(await main([...P, "--emulator=127.0.0.1:1"], {}, {}), 1);
    assert.equal(await main(["--help"], {}, { resolve: unreachable }), 0);
  } finally {
    console.error = originalError;
    console.log = originalLog;
  }
  assert.match(errors[0], /--owner-order/);
  assert.match(errors[1], /--project/);
  assert.match(errors[2], /Fix: unset FIRESTORE_EMULATOR_HOST/);
  assert.match(errors[3], /unknown argument: --bogus/);
  assert.match(errors[4], /test seams and need a fake resolve/);
  assert.match(errors[5], /called in-process without a fake resolve/);
  assert.equal(errors.length, 6);
  assert.equal(logs.length, 1);
});

test("main opens Firestore only through the opener, with the guarded target", async () => {
  const logs = [];
  const originalLog = console.log;
  console.log = (line) => logs.push(line);
  const fake = fakeFirestore(seed());
  const admin = fakeAdmin(fake.db);
  try {
    assert.equal(await main(P, {}, { resolve: admin.resolve }), 0);
  } finally {
    console.log = originalLog;
  }
  assert.deepEqual(admin.calls.map((call) => Object.keys(call)[0]), ["initializeApp", "getFirestore"]);
  assert.match(logs[0], /^DRY RUN\nproject=parentodo-4e4c6 database=parentodo-dev/);
  assert.deepEqual(fake.writeLog, []);
});

test("two applies racing on one owner order: only one claims it", async () => {
  const origin = originRepo();
  origin.publish("race", orderBody("race", "parentodo-prod", "apply"));
  const fake = fakeFirestore(seed());
  const argv = ["--apply", "--database", "parentodo-prod", "--owner-order", "race"];
  const results = await Promise.allSettled([
    runWith(fake, argv, { orderSource: origin.source, random: () => Buffer.from("00000003", "hex") }),
    runWith(fake, argv, { orderSource: origin.source, random: () => Buffer.from("00000004", "hex") }),
  ]);
  assert.deepEqual(results.map((result) => result.status).sort(), ["fulfilled", "rejected"]);
  assert.match(results.find((result) => result.status === "rejected").reason.message, /already used by run/);
});

test("an order line in another case cannot contradict the order", () => {
  const origin = originRepo();
  origin.publish("case", orderBody("case", "parentodo-prod", "apply", { extra: "MODE=dry-run\n" }));
  const guard = guardTarget(parseArgs(["--apply", ...P, "--database", "parentodo-prod", "--owner-order", "case"]), {},
    { orderSource: origin.source, now: NOW });
  assert.match(guard.refusals[0], /exactly one mode=/);
});
