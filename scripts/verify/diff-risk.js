#!/usr/bin/env node
// Classifies a diff by risk so the merge gate scales with it. Nobody is stopped from editing
// any path; the tier only decides which gate must pass before the change merges.
//   docs    docs/** outside the policy folders: no build gate (receipt rules still apply)
//   design  only screens, design system, tokens, strings, assets, render tests, Figma notes
//   full    anything else (logic, server, rules, config, scripts, policy)
//   calendar  calendar code, its oracle or its fixtures: the full gate and calendar oracle tier B
// A symlink shows its target under the link's own path (the app build compiles a .swift link under Sources as app
// source), so with --range a changed file also counts at the path of each link that points at it or at a folder
// holding it. Names compare exactly, and a changed middle link of a chain or a changed folder or gitlink above a link's
// target maps to no link, so it keeps the tier of its own path. Check 14 (14-symlinks.sh), which verify-arch.sh runs in
// the design and full gates, refuses every link but the two allowed shapes. Policy names compare case-insensitively,
// because the Macs' disks ignore case: agents.md behind CLAUDE.md -> AGENTS.md is policy on its own path (issue #137).
// --paths classifies the list alone.
// CLI:
//   node scripts/verify/diff-risk.js --range <base>..<head>   print the plan of the range and its gate rows (for a
//                                                             person; MERGE-GATE asks merge-gate.js)
//   node scripts/verify/diff-risk.js --paths a b ...           same, for a path list taken as modified at HEAD
"use strict";
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const lister = require("./lib/changed-paths.js");

const DESIGN = [
  [/^parentodo-ios\/Parentodo\/Sources\/Views\//, "screen code (Views)"],
  [/^parentodo-ios\/Parentodo\/Sources\/DesignSystem\//, "design system"],
  [/^tokens\/tokens\.json$/, "design tokens"],
  [/\.xcstrings$/, "localized strings"],
  [/(^|\/)Assets\.xcassets\//, "image and color assets"],
  [/^parentodo-ios\/ParentodoTests\/RenderTests\//, "render tests"],
  [/^parentodo-ios\/ParentodoTests\/(DS[A-Za-z]*|DesignSystem[A-Za-z]*|DesignToken[A-Za-z]*)Tests\.swift$/, "design system metric tests"],
  [/^docs\/figma-(sync|screenshot)\//, "Figma notes and screenshots"],
];
const POLICY_DOCS = /^docs\/(agents|\.obsidian)\/|(^|\/)(skills|hooks|\.claude|\.agents)\/|(^|\/)(AGENTS|CLAUDE)\.md$/i;
const RANK = { docs: 0, design: 1, full: 2, calendar: 3 };

// --gate adds the merge-gate=only replay row FormalAnchorGraphReplayRest (the anchor graph shards the unit pass leaves
// out), while GATE_ANCHOR_REPLAY_PASS in scripts/build/local-build.sh is on; off by owner order 2026-11-26.
// FSCHED_GRAPH_SHARDS=all replays every reconciler graph shard (owner rule Q-F3). --formal-checked-by-gate: the
// check-formal-model.js --gate row ran formal-scheduler/check.sh on this tree, so local-build does not run it again
// (lib/formal-step.sh).
const FULL_LOCAL_BUILD_ROW = "FSCHED_GRAPH_SHARDS=all ~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit,integration,app --formal-checked-by-gate";
const FORMAL_ROW = "node scripts/verify/check-formal-model.js --gate";
// Offset 450 keeps the emulator suites off the build-slot offsets local-build leases, the default suite and the
// rules (300) and lifecycle (420) suites; functions-emulator-gate.test.js checks every fixed port (firebase-tools
// picks a free Firestore websocket port). Two runs at 450 on one Mac take turns on its emulator lease.
const FUNCTIONS_EMULATOR_ROW = "scripts/verify/run-functions-emulator-suite.sh --port-offset 450";
const CALENDAR_TIER_B_ROW = "node functions/test/calendar-oracle/tier-b.js";
const CALENDAR_PATHS = [
  /^functions\/src\/lifecycle-(dates|shift|selection|operations|retention)\.js$/,
  /^functions\/test\/calendar-oracle\//,
  /^functions\/test\/calendar-oracle-known\.json$/,
  /^parentodo-ios\/ParentodoTests\/Fixtures\/CalendarOracle\//,
  /^scripts\/tools\/calendar-oracle\//,
];

const FULL = [
  "scripts/verify/verify-arch.sh",
  "scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,11-architecture,14-symlinks,15-ios-source-scans,50-functions-tests",
  FORMAL_ROW,
  FULL_LOCAL_BUILD_ROW,
  FUNCTIONS_EMULATOR_ROW,
];

// The harness rows. A change to the gate or its scripts must not be able to weaken the check that judges it: the base
// commit's own supervisor and pin tests run on the head tree, every check runs, and every script test runs with no stamp
// skip. {base} is the range's base sha. The first row is a separate entry point so a lane that edits the supervisor
// cannot neuter it: it extracts and runs the base copy (docs/plans/process/build-process-two-track-2026-12-02.md).
const HARNESS = [
  "node scripts/verify/two-track-base-check.js {base} HEAD",
  "PARENTODO_GATE_ROW=1 scripts/verify/run-checks.sh --all",
  "PARENTODO_HARNESS_GATE=1 scripts/verify/preflight-doctor.sh --script-tests",
];

// A build-orchestration change is the one product row the design keeps for a harness range: a B change to scripts/build
// still runs the unit build. merge-gate.js appends it when the range touches that folder.
const HARNESS_BUILD_ROW = "~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit";
const HARNESS_BUILD_NEEDS = /^scripts\/build\//;

// The run-checks.sh rows: every git-hook check on the tree that lands, less the ones another row of the tier runs
// (verify-arch.sh: 10, 11, 14, 15; the functions phase of the full local-build row: 50). hook-tiers.test.js computes
// what the rows of a tier reach and fails unless that is every check in scripts/verify/checks.d, exactly once.
const GATES = {
  docs: [],
  design: [
    "node scripts/tools/generate-tokens.js --check",
    "scripts/verify/check-ds-catalog.sh",
    "node scripts/verify/check-localization-tables.js",
    "scripts/verify/verify-arch.sh",
    "scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,11-architecture,14-symlinks,15-ios-source-scans",
    "~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit",
  ],
  full: FULL,
  calendar: [...FULL, CALENDAR_TIER_B_ROW],
  harness: HARNESS,
};

// A row that starts only once another row of its gate has passed (gate-runner.js); every other row starts at once.
// The emulator suite's fixed waits fail beside the unit pass's CPU load (full gates on 48d5cf18 and eb40f848).
const AFTER = {
  [FUNCTIONS_EMULATOR_ROW]: FULL_LOCAL_BUILD_ROW,
  [CALENDAR_TIER_B_ROW]: FUNCTIONS_EMULATOR_ROW,
};

// The AFTER entries for one gate (none for a short gate, whose rows are not in GATES). A misspelt entry would drop its
// order without a word, so an entry whose row is in no gate, or whose awaited row is missing from a gate its row is
// in, throws.
function afterFor(kind, gates = GATES, after = AFTER) {
  for (const [row, awaited] of Object.entries(after)) {
    if (!Object.values(gates).some((rows) => rows.includes(row))) {
      throw new Error("diff-risk.js AFTER: '" + row + "' is not a GATES row. Fix: name the row exactly as GATES lists it.");
    }
    for (const [name, rows] of Object.entries(gates)) {
      if (rows.includes(row) && !rows.includes(awaited)) {
        throw new Error("diff-risk.js AFTER: '" + row + "' waits for '" + awaited + "', which GATES." + name + " lacks. Fix: name a row of GATES." + name + " exactly.");
      }
    }
  }
  return Object.fromEntries(Object.entries(after).filter(([row]) => (gates[kind] || []).includes(row)));
}

// Rows a full-tier gate needs only when the landing range touches one of their paths. merge-gate.js drops the other
// rows from the plan, because a row whose inputs the range leaves untouched has the verdict an earlier landing gated.
// The formal row stays reachable for a change to any file a model covers: check 40 (FORMAL_SYNC) refuses that change
// unless the same commit moves that model's coverage.txt in its skill folder, which ".agents/skills/formal-" matches.
const NEEDS = {
  [FUNCTIONS_EMULATOR_ROW]: [
    /^functions\//,
    /(^|\/)firestore\.rules$/,
    /(^|\/)storage\.rules$/,
    /(^|\/)firestore\.indexes\.json$/,
    /(^|\/)firebase[^/]*\.json$/,
    /(^|\/)\.firebaserc$/,
    // The row's own runner and the helpers it sources or runs, so a change to them still runs the row.
    /^scripts\/verify\/run-functions-emulator-suite\.sh$/,
    /^scripts\/verify\/lib\/emulator-/,
    /^scripts\/verify\/(warm-emulator-triggers|wait-emulator-quiet)\.js$/,
    /^scripts\/dev\/emulator-/,
  ],
  [FORMAL_ROW]: [
    /^\.agents\/skills\/formal-/,
    /^functions\/src\/lifecycle-/,
    /^scripts\/verify\/check-formal-(model|sync)\.js$/,
    /^scripts\/verify\/lib\/(mutation-runs|tla-toolchain)\.sh$/,
    /(^|\/)FormalTraces\//,
    /(^|\/)FormalReconciler/,
  ],
};

function neededRows(rows, files) {
  return rows.filter((row) => !(row in NEEDS) || NEEDS[row].some((pattern) => files.some((file) => pattern.test(file))));
}

// readBy: docs path -> why it needs the full gate (testReaders); the docs tier runs no test, so a doc a test reads
// cannot have it.
function tierOf(file, readBy = new Map()) {
  if (CALENDAR_PATHS.some((pattern) => pattern.test(file))) return { tier: "calendar", why: "calendar code, its oracle or its fixtures" };
  if (POLICY_DOCS.test(file)) return { tier: "full", why: "policy or agent configuration" };
  const design = DESIGN.find(([pattern]) => pattern.test(file));
  if (design) return { tier: "design", why: design[1] };
  if (file.startsWith("docs/")) return readBy.has(file) ? { tier: "full", why: readBy.get(file) } : { tier: "docs", why: "documentation" };
  return { tier: "full", why: "logic, server, rules, scripts or configuration" };
}

const MAX_LINK_HOPS = 40; // the ELOOP limit of Linux; macOS gives up at 32
const MAX_SHOWN = 10000;

// The repo path that a link at rel with this text leads to, resolved one name at a time as the OS does (a link on the
// way is replaced by its own text, so ".." after a linked folder leaves the folder it leads to), or null when it is
// absolute, leaves the repo or loops. textOf: link path -> link text.
function realPath(rel, text, textOf) {
  if (text.startsWith("/")) return null;
  const done = path.posix.dirname(rel) === "." ? [] : path.posix.dirname(rel).split("/");
  const todo = text.split("/");
  for (let hops = 0; todo.length;) {
    const name = todo.shift();
    if (name === "" || name === ".") continue;
    if (name === "..") {
      if (!done.length) return null;
      done.pop();
      continue;
    }
    done.push(name);
    const link = textOf.get(done.join("/"));
    if (link === undefined) continue;
    if (link.startsWith("/") || ++hops > MAX_LINK_HOPS) return null;
    done.pop();
    todo.unshift(...link.split("/"));
  }
  return done.join("/");
}

// Each path a change shows up at, mapped to the changed file it shows: the changed files, then the paths links give
// them (links: [{rel, target}] of the tree under judgment), round after round for a link inside a linked folder. A
// chain never takes a link twice: that only repeats names the path already holds, so the tier stays, and a loop ends.
// null when the paths pass MAX_SHOWN (many loop links).
function reached(paths, links) {
  const textOf = new Map(links.map(({ rel, target }) => [rel, target]));
  const resolved = links.map(({ rel, target }) => ({ rel, to: realPath(rel, target, textOf) })).filter(({ to }) => to);
  const seen = new Map(paths.map((file) => [file, file]));
  let frontier = paths.map((file) => ({ file, used: new Set() }));
  while (frontier.length) {
    const next = [];
    for (const { file, used } of frontier) {
      for (const link of resolved) {
        if (used.has(link) || (file !== link.to && !file.startsWith(link.to + "/"))) continue;
        const shown = link.rel + file.slice(link.to.length);
        if (seen.has(shown)) continue;
        if (seen.size >= MAX_SHOWN) return null;
        seen.set(shown, seen.get(file));
        next.push({ file: shown, used: new Set(used).add(link) });
      }
    }
    frontier = next;
  }
  return seen;
}

const TEST_DEPS = "scripts/verify/functions-test-deps.txt";
const SUITE_TABLES = ["scripts/build/replay-suites.txt", "scripts/build/render-suites.txt"];
// Where a test names a fixture file: oracle.js and the python build the path from pieces, so only the basename shows.
const SCRIPT_TESTS = ":(glob)scripts/**/*.test.js";
const TEST_SOURCES = ["functions/test/", "parentodo-ios/ParentodoTests/", "parentodo-ios/ParentodoUITests/", "scripts/tools/", SCRIPT_TESTS];

function gitOut(cwd, args, codes = [0]) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
  if (!codes.includes(result.status)) throw new Error("git " + args.slice(0, 3).join(" ") + " failed: " + String(result.stderr || result.error).trim().split("\n")[0]);
  return result.stdout;
}

// The path itself, a folder above it, or a glob whose * also crosses "/" (as scripts/build/replay-inputs.js covers).
function under(spec, file) {
  const plain = spec.replace(/\/+$/, "");
  if (file === plain || file.startsWith(plain + "/")) return true;
  if (!/[*?]/.test(plain)) return false;
  return new RegExp("^" + plain.replace(/[.+^$(){}|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "(/.*)?$").test(file);
}

// docs paths -> Map(doc -> why) for each doc a test of the tree at {cwd, tree} reads. A source the tree lacks reads
// nothing; one that cannot be read or parsed marks every doc, so a read failure never yields the docs tier.
function testReaders(docs, at) {
  const found = new Map();
  const mark = (doc, reader) => found.has(doc) || found.set(doc, "read by a test: " + reader);
  try {
    // ls-tree and grep take paths from the folder they run in; the sources are repo paths.
    const cwd = gitOut(at.cwd, ["rev-parse", "--show-toplevel"]).trim();
    const tree = at.tree;
    const listed = gitOut(cwd, ["ls-tree", "-z", tree, "--", TEST_DEPS, ...SUITE_TABLES]).split("\0").filter(Boolean);
    const text = new Map(listed.map((entry) => [entry.slice(entry.indexOf("\t") + 1), gitOut(cwd, ["cat-file", "blob", entry.split(/\s/)[2]])]));
    (text.get(TEST_DEPS) || "").split("\n").forEach((line, index) => {
      if (line === "" || line.startsWith("#")) return;
      const fields = line.split("\t");
      if (fields.length !== 2 || !fields[0] || !fields[1]) throw new Error(TEST_DEPS + ":" + (index + 1) + " is not a 'test<TAB>path' line");
      for (const doc of docs) if (under(fields[1], doc)) mark(doc, fields[0]);
    });
    for (const table of SUITE_TABLES) {
      const rows = (text.get(table) || "").split("\n").map((line) => line.replace(/#.*/, "")).join("\n").replace(/\\\n/g, "").split("\n");
      for (const [id, ...tokens] of rows.map((row) => row.trim().split(/\s+/).filter(Boolean))) {
        for (const spec of tokens.filter((token) => token.startsWith("in=")).map((token) => token.slice(3))) {
          for (const doc of docs) if (under(spec, doc)) mark(doc, table + " row " + id);
        }
      }
    }
    const left = docs.filter((doc) => !found.has(doc));
    const owners = new Map();
    for (const file of gitOut(cwd, ["ls-tree", "-r", "-z", "--name-only", tree]).split("\0").filter(Boolean)) {
      const base = path.posix.basename(file);
      owners.set(base, (owners.get(base) || 0) + 1);
    }
    // A basename that several tracked files share (README.md) names none of them, so it counts only with its parent.
    const nameOf = (doc) => {
      const base = path.posix.basename(doc);
      return (owners.get(base) || 0) > 1 ? path.posix.basename(path.posix.dirname(doc)) + "/" + base : base;
    };
    const names = [...new Set(left.map(nameOf))];
    const grep = (patterns, paths) => gitOut(cwd, ["grep", "-l", "-z", "-a", "-F", ...patterns.flatMap((p) => ["-e", p]), tree, "--", ...paths], [0, 1])
      .split("\0").filter(Boolean).map((hit) => hit.slice(hit.indexOf(":") + 1));
    const sources = at.allScriptTests ? TEST_SOURCES.filter((source) => source !== SCRIPT_TESTS) : TEST_SOURCES;
    const named = names.length ? grep(names, sources) : [];
    for (const name of named.length ? names : []) {
      const [reader] = grep([name], named);
      if (reader) for (const doc of left) if (nameOf(doc) === name) mark(doc, reader);
    }
  } catch (error) {
    const why = "the files that say which tests read it could not be read (" + error.message + ")";
    return new Map(docs.map((doc) => [doc, why]));
  }
  return found;
}

// at: {cwd, tree} of the tree under judgment, whose tests decide which docs they read; without it (--paths) the
// list is classified alone. at.allScriptTests: the gate runs every script test, so a script test reading a doc
// raises nothing.
function classify(paths, links = [], at = null) {
  const shown = reached(paths, links);
  if (!shown) {
    const why = "symlinks show it at more than " + MAX_SHOWN + " paths, so their tiers cannot be listed (check 14 refuses such links)";
    const tier = paths.some((file) => tierOf(file).tier === "calendar") ? "calendar" : "full";
    return { tier, reasons: paths.map((file) => file + ": " + why), gate: GATES[tier] };
  }
  const docs = [...shown.keys()].filter((file) => tierOf(file).tier === "docs");
  const readBy = at && docs.length ? testReaders(docs, at) : new Map();
  let tier = "docs";
  const reasons = [];
  const linkRels = new Set(links.map(({ rel }) => rel));
  for (const file of paths.filter((file) => linkRels.has(file))) {
    reasons.push(file + ": a symlink, which check 14 must judge (a chain of them under docs/ can build a skill folder)");
    tier = "full";
  }
  for (const [file, changed] of shown) {
    const result = tierOf(file, readBy);
    if (RANK[result.tier] >= RANK.full) reasons.push(changed + ": " + result.why + (changed === file ? "" : " (read as " + file + " through a symlink)"));
    if (RANK[result.tier] > RANK[tier]) tier = result.tier;
  }
  return { tier, reasons, gate: GATES[tier] };
}

function changedPaths(range, cwd) {
  return lister.changedPaths({ root: cwd, from: range });
}

module.exports = { classify, tierOf, changedPaths, afterFor, neededRows, GATES, RANK, HARNESS_BUILD_ROW, HARNESS_BUILD_NEEDS };

if (require.main === module) {
  const argv = process.argv.slice(2);
  let paths;
  let links = [];
  let at = null;
  if (argv[0] === "--range" && argv[1]) {
    paths = changedPaths(argv[1].includes("...") ? argv[1] : argv[1].replace("..", "..."), process.cwd());
    at = { cwd: process.cwd(), tree: argv[1].split(/\.\.\.?/)[1] || "HEAD" };
    links = lister.symlinks(at.cwd, at.tree);
  } else if (argv[0] === "--paths") paths = argv.slice(1);
  else {
    console.error("usage: diff-risk.js --range <base>..<head> | --paths <file>...");
    process.exit(2);
  }
  const { tier, reasons, gate } = classify(paths, links, at);
  console.log("DIFF-RISK tier=" + tier + " files=" + paths.length);
  for (const reason of reasons.slice(0, 10)) console.log("  needs the " + tier + " gate: " + reason);
  for (const step of gate) console.log("  gate: " + step);
}
