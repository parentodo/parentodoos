#!/usr/bin/env node
"use strict";
// RISK-TIER: how risky a landing range is, from its changed paths alone. One table answers the merge gate (which gate
// must pass) and the receipt rule (which review may cover the range), so the two cannot drift apart.
//   T0  docs                                      short gate t0
//   T1  tests that nothing else loads             short gate t1
//   T3  everything else                           the train, with the design or the full gate
// Callers run the copy of this file that the BASE of the range holds, so a lane cannot lower its own tier by editing
// the rules: merge-gate.js and scripts/review/lib/self-eligible.sh each read it from git, and
// scripts/review/lib/risk-tier.sh does the same for a person. For that the file loads node builtins only and finds
// the repo from the working directory, never from its own path.
//   node risk-tier.js --tier <base> <head>    three lines: tier, sorted tokens, one reason sentence
//   node risk-tier.js --plan <base> <head>    KEY=VALUE lines: TIER TOKENS TRACK REASON GATE ACCEPTS RECEIPT STEP* HIT* FLOOR*
//   node risk-tier.js --paths <file>...       the plan lines for a path list, each path taken as modified at HEAD
//   node lib/pin-walk-reach.js | node risk-tier.js --report
//                                             read only: the class of every tracked path under CLASS_TABLE, what the pin
//                                             walk reaches (the list on stdin), and the MOVE_PENDING draft (#202); no
//                                             verdict reads it yet
// --tier and --plan always exit 0; a range they cannot judge is T3 with the token unknown.
const { execFileSync } = require("node:child_process");

/** @typedef {"T0"|"T1"|"T3"} Tier */
/** @typedef {"docs"|"tests"|"scripts"|"ios"|"server"|"web"|"policy"|"gate"|"config"|"unknown"} Token */
/** @typedef {"t0"|"t1"|"design"|"full"|"calendar"} GateKind  design, full and calendar are all T3 */
/** @typedef {"self"|"independent"} ReceiptFloor */
/** @typedef {"A"|"B"|"MIXED"} Track  A is product and server work, B is the harness; MIXED is an unknown path or both */
/** @typedef {{path:string, status:string, oldMode:string, newMode:string}} Change  one entry of git diff --raw --no-renames */
/** @typedef {{free:Set<string>, clash:Set<string>}} Facts  script tests no other file names, paths that meet another path when letter case is ignored */
/** @typedef {{id:string, test:(c:Change, f:Facts)=>boolean, tier:Tier, token:Token, gate:GateKind, receipt:ReceiptFloor, track:Track|((c:Change)=>Track), why:string}} Rule */
/** @typedef {{tier:Tier, tokens:Token[], track:Track, reason:string, gate:GateKind, receipt:ReceiptFloor, hits:{path:string, rule:string}[]}} Verdict */

// The Macs check out on a file system that ignores letter case, so docs/agents.md is docs/AGENTS.md there.
const POLICY = /^docs\/(agents|\.obsidian)\/|(^|\/)(skills|hooks|\.claude|\.agents)\/|(^|\/)[^/]*(AGENTS|CLAUDE)[^/]*\.md$|^(README|GLOSSARY)\.md$/i;
const IOS = /^parentodo-ios\//;
const IOS_TEST = /^parentodo-ios\/Parentodo(UI)?Tests\//;
const DESIGN = /^parentodo-ios\/Parentodo\/Sources\/(Views|DesignSystem)\/|\.xcstrings$|(^|\/)Assets\.xcassets\/|^parentodo-ios\/ParentodoTests\/(RenderTests\/|(DS[A-Za-z]*|DesignSystem[A-Za-z]*|DesignToken[A-Za-z]*)Tests\.swift$)/;
const FN_TEST = /^functions\/test\//;
// Top level only: functions/tools/unit-tests.js, which npm test and check 50 run, reads functions/test/*.test.js.
const FN_UNIT_TEST = /^functions\/test\/(?![^/]*\.integration\.test\.js$)[^/]+\.test\.js$/;
const SCRIPT_TEST = /^scripts\/.*\.test\.js$/;
const SERVER = /^functions\/(src\/|index\.js$)|^firestore\.|^storage\.rules$|^firebase(\.[\w-]+)?\.json$|^\.firebaserc$/;
// The merge gate runs calendar oracle tier B on top of the full gate for these paths (diff-risk.js CALENDAR_PATHS and
// GATES.calendar); the two lists name the same paths on purpose, and risk-tier.test.js pins that they agree.
const CALENDAR = /^functions\/src\/lifecycle-(dates|shift|selection|operations|retention)\.js$|^functions\/test\/calendar-oracle\/|^functions\/test\/calendar-oracle-known\.json$|^parentodo-ios\/ParentodoTests\/Fixtures\/CalendarOracle\/|^scripts\/tools\/calendar-oracle\//;
const CONFIG = /(^|\/)package(-lock)?\.json$|(^|\/)project\.yml$|^\.github\/|^Makefile$/;
// Repository files no product path owns: a dot entry at the top that no earlier row takes. They keep the unknown row's
// tier, token, gate and receipt exactly; the row exists only to give each one a track, so the top-level pin in
// track.test.js can require A or B of every tracked path.
const REPO_FILES = /^\.[a-z]/;
const isTest = (file) => IOS_TEST.test(file) || FN_TEST.test(file) || SCRIPT_TEST.test(file);
const gone = (c) => c.status === "D";
const row = (id, test, tier, token, gate, receipt, track, why) => ({ id, test: test instanceof RegExp ? (c) => test.test(c.path) : test, tier, token, gate, receipt, track, why });

// The first row that takes a change judges it; the last row takes everything. A T0 or T1 row is a promise that the
// short gate of that tier is enough for the path, so a new row belongs there only with a pin that shows it.
/** @type {Rule[]} */
const RULES = [
  row("gitlink", (c) => c.oldMode === "160000" || c.newMode === "160000", "T3", "unknown", "full", "independent", "MIXED", "a submodule link"),
  row("case-clash", (c, f) => f.clash.has(c.path), "T3", "unknown", "full", "independent", "MIXED", "a path that differs from another path only in letter case"),
  row("policy", POLICY, "T3", "policy", "full", "independent", "B", "policy or agent configuration"),
  row("calendar", CALENDAR, "T3", "server", "calendar", "independent", "A", "calendar code, its oracle or its fixtures"),
  row("ios-design-test-lost", (c) => gone(c) && IOS_TEST.test(c.path) && DESIGN.test(c.path), "T3", "ios", "design", "independent", "A", "a deleted design test"),
  row("ios-design-test", (c) => IOS_TEST.test(c.path) && DESIGN.test(c.path), "T3", "ios", "design", "self", "A", "design tests of the app"),
  row("ios-test", (c) => !gone(c) && IOS_TEST.test(c.path), "T3", "ios", "full", "self", "A", "tests of the app"),
  row("ios-design", DESIGN, "T3", "ios", "design", "independent", "A", "screen, design system, strings or asset files"),
  // Script tooling under parentodo-ios is the harness, not the app: same tier, gate and receipt as the ios row.
  row("ios-scripts", /^parentodo-ios\/scripts\//, "T3", "gate", "full", "independent", "B", "script tooling for the app"),
  row("ios", IOS, "T3", "ios", "full", "independent", "A", "app code or its project (a deleted app test too)"),
  row("figma-notes", /^docs\/figma-(sync|screenshot)\//i, "T3", "docs", "design", "self", "A", "Figma notes or screenshots"),
  row("docs-policy", /^docs\/policies\//i, "T0", "docs", "t0", "self", "B", "policy documents"),
  row("docs", /^docs\//, "T0", "docs", "t0", "self", "A", "docs"),
  row("test-lost", (c) => gone(c) && isTest(c.path), "T3", "tests", "full", "independent", (c) => (SCRIPT_TEST.test(c.path) ? "B" : "A"), "a deleted test file"),
  row("fn-unit-test", FN_UNIT_TEST, "T1", "tests", "t1", "self", "A", "functions unit tests"),
  row("fn-test-harness", FN_TEST, "T3", "tests", "full", "self", "A", "a functions test helper, fixture or emulator suite"),
  row("script-test", (c, f) => SCRIPT_TEST.test(c.path) && f.free.has(c.path), "T1", "tests", "t1", "self", "B", "script tests that no other file names"),
  row("script-test-named", SCRIPT_TEST, "T3", "tests", "full", "self", "B", "a script test that another file names"),
  row("tokens", /^tokens\/tokens\.json$/, "T3", "config", "design", "independent", "A", "the design tokens"),
  row("gate", /^scripts\/|^functions\/tools\//, "T3", "gate", "full", "independent", "B", "gate, hook, check or tool code"),
  row("server", SERVER, "T3", "server", "full", "independent", "A", "server code, rules or indexes"),
  row("web", /^parentodo-web\//, "T3", "web", "full", "independent", "A", "web app code"),
  row("config", CONFIG, "T3", "config", "full", "independent", (c) => (/^project\.yml$/.test(c.path) || /^functions\//.test(c.path) ? "A" : "B"), "package, project or CI configuration"),
  row("repo-files", REPO_FILES, "T3", "unknown", "full", "independent", "B", "repository, agent or editor configuration"),
  row("design-source", /^designs\//, "T3", "unknown", "full", "independent", "A", "design source files"),
  row("repo-tools", /^tools\//, "T3", "unknown", "full", "independent", "B", "repository tooling"),
  row("unknown", () => true, "T3", "unknown", "full", "independent", "MIXED", "a path no rule knows"),
];

// Which gates a stamp of each kind stands for. Not a rank: the design rows run no script test. The calendar gate runs
// the full rows plus calendar oracle tier B, so a calendar stamp covers every kind, and no other kind covers calendar.
const COVERS = { calendar: ["calendar", "full", "design", "t1", "t0"], full: ["full", "design", "t1", "t0"], design: ["design"], t1: ["t1", "t0"], t0: ["t0"] };
const GATE_KINDS = ["t0", "t1", "design", "full", "calendar"];
const accepts = (gate) => GATE_KINDS.filter((kind) => COVERS[kind].includes(gate));

// The rows of the short gates. {base} becomes the base sha, so the pass of a range-dependent row cannot stand for
// another range. A row with "needs" runs only when that file of the base holds that text: the per-file script-test
// run is the selector of fix/script-test-deps, which landed without its --run, --gate, --base and --every flags. Until
// the base has them, t0 runs without that row (orSkip) and t1 plans ask for the full gate.
// PARENTODO_GATE_ROW: on dev/build, MERGE-GATE inside this row would ask for the stamp that this gate is about to record.
const SELECTOR = "scripts/verify/script-test-deps.js";
const EVERY_CHECK = { cmd: "PARENTODO_GATE_ROW=1 scripts/verify/run-checks.sh --all" };
const CHANGED_SCRIPT_TESTS = { cmd: "node " + SELECTOR + " --run --gate --base {base}", needs: [SELECTOR, '"--gate"'] };
const SHORT_ROWS = {
  t0: [EVERY_CHECK, { ...CHANGED_SCRIPT_TESTS, orSkip: true }],
  t1: [EVERY_CHECK, CHANGED_SCRIPT_TESTS],
};

// Script tests that judge every script test or the whole tree, so a new test or doc can fail one although it names
// none of them (preflight-doctor.test.js refuses a test that reads an app file the script-test digest lacks). The
// selector row picks tests by their recorded inputs and misses these, so every t0 and t1 gate runs them: this list,
// plus each test the deps listing of the base records with a whole-tree input.
const SCANNERS = ["scripts/build/clean-env.test.js", "scripts/build/gate-hold.test.js", "scripts/build/push-std.test.js", "scripts/verify/check-formal-model.test.js", "scripts/verify/check-shell-pipefail.test.js", "scripts/verify/check-test-hygiene.test.js", "scripts/verify/check-test-no-skip.test.js", "scripts/verify/lib/changed-paths-harness.test.js", "scripts/verify/preflight-doctor-digest-inputs.test.js", "scripts/verify/preflight-doctor-digest.test.js", "scripts/verify/preflight-doctor.test.js"];
const DEPS_LISTING = "scripts/verify/script-test-deps.txt";
const WHOLE_TREE_INPUTS = ["*", "scripts/", "parentodo-ios/scripts/"];
const SCAN = { cmd: "node --test {scanners}" };
SHORT_ROWS.t0.push(SCAN);
SHORT_ROWS.t1.push(SCAN);

/** Boundary. The scanners the base holds. @returns {string[]} */
function scanners(base, cwd) {
  const recorded = (git(cwd, ["show", base + ":" + DEPS_LISTING], [128]) || "").split("\n").map((line) => line.split("\t")).filter(([test, input]) => WHOLE_TREE_INPUTS.includes(input) && /^[\w./-]+\.test\.js$/.test(test)).map(([test]) => test);
  const held = new Set(git(cwd, ["ls-tree", "-r", "-z", "--name-only", base, "--", ...SCANNERS, ...recorded]).split("\0"));
  return [...new Set([...SCANNERS, ...recorded])].filter((file) => held.has(file)).sort();
}

const TIERS = ["T0", "T1", "T3"];
const RECEIPTS = ["self", "independent"];
const higher = (order, a, b) => (order.indexOf(a) >= order.indexOf(b) ? a : b);
// Docs ride with the design gate, as they did before T0 existed. The design rows run no test, so design joined with
// t1 is the full gate.
function joinGate(a, b) {
  if (a === b) return a;
  if (a === "calendar" || b === "calendar") return "calendar";
  if (a === "design" || b === "design") return a === "t0" || b === "t0" ? "design" : "full";
  return higher(["t0", "t1", "full"], a, b);
}

/**
 * Pure. The highest tier and receipt and the joined gate over all changes. No change is T0 with no token. Without
 * facts every script test counts as named.
 * @param {Change[]} changes @param {Partial<Facts>} [facts] @returns {Verdict}
 */
function judge(changes, facts = {}) {
  const known = { free: facts.free || new Set(), clash: facts.clash || new Set() };
  const judged = changes.map((c) => ({ change: c, rule: RULES.find((rule) => rule.test(c, known)) }));
  const hits = judged.map(({ change, rule }) => ({ path: change.path, rule }));
  const tier = hits.reduce((top, hit) => higher(TIERS, top, hit.rule.tier), "T0");
  const gate = hits.reduce((top, hit) => joinGate(top, hit.rule.gate), "t0");
  const tokens = new Set(hits.map((hit) => hit.rule.token));
  if (hits.some((hit) => IOS.test(hit.path))) tokens.add("ios");
  // A range's track is the one track every path names; A and B together, or any MIXED or unknown path, is MIXED.
  const tracks = judged.map(({ change, rule }) => (typeof rule.track === "function" ? rule.track(change) : rule.track));
  const track = tracks.length === 0 ? "A" : tracks.includes("MIXED") || new Set(tracks).size > 1 ? "MIXED" : tracks[0];
  // The gate of the paths that are not harness paths: a MIXED range runs the harness rows plus this gate's rows.
  const productGate = hits.filter((_, i) => tracks[i] !== "B").reduce((top, hit) => joinGate(top, hit.rule.gate), "t0");
  let reason = "No file changed.";
  if (hits.length) {
    const top = hits.filter((hit) => hit.rule.tier === tier);
    const first = top.find((hit) => hit.rule.gate === gate) || top[0];
    const what = tier === "T3" ? first.rule.why[0].toUpperCase() + first.rule.why.slice(1) : "Only " + [...new Set(hits.map((hit) => hit.rule.why))].join(" and ");
    reason = what + " changed (" + first.path + (hits.length > 1 ? " and " + (hits.length - 1) + " more" : "") + ").";
  }
  return {
    tier, tokens: [...tokens].sort(), track, reason, gate, productGate,
    receipt: hits.reduce((top, hit) => higher(RECEIPTS, top, hit.rule.receipt), "self"),
    hits: hits.map((hit) => ({ path: hit.path, rule: hit.rule.id })),
  };
}

/** Pure. The track of one path, taken as a modified file at HEAD. */
const trackOf = (file) => judge([{ path: file, status: "M", oldMode: "100644", newMode: "100644" }]).track;

// A replace ref is local state that swaps one object for another with no change in the range, so git reads without them.
const GIT_ENV = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };

// null for an exit status the caller expects (git grep with no match, a missing path); any other failure throws.
function git(cwd, args, expected = []) {
  try {
    return execFileSync("git", ["-c", "core.quotePath=false", ...args], { cwd, env: GIT_ENV, encoding: "utf8", maxBuffer: 512 * 1024 * 1024, stdio: ["ignore", "pipe", "pipe"] });
  } catch (error) {
    if (expected.includes(error.status)) return null;
    throw error;
  }
}

const resolve = (cwd, rev) => git(cwd, ["rev-parse", "--verify", "--quiet", "--end-of-options", rev + "^{commit}"]).trim();

/** Boundary. null when base is not an ancestor of head. @returns {Change[]|null} */
function changesOf(base, head, cwd = process.cwd()) {
  if (git(cwd, ["merge-base", "--is-ancestor", base, head], [1]) === null) return null;
  // diff.ignoreSubmodules is local config, and "git -c" on a merge or push reaches the hooks: it would hide a link.
  // --no-relative keeps paths from the repo top when a person runs this from a subfolder (diff.relative, as changed-paths.js).
  const parts = git(cwd, ["diff", "--raw", "-z", "--no-renames", "--no-abbrev", "--ignore-submodules=none", "--no-relative", base, head]).split("\0");
  const changes = [];
  for (let i = 0; i + 1 < parts.length; i += 2) {
    const [oldMode, newMode, , , status] = parts[i].slice(1).split(" ");
    changes.push({ path: parts[i + 1], status: status[0], oldMode, newMode });
  }
  return changes;
}

// Who may name a file: every tracked file at the revision but docs and tests. The query is a plain text search for
// the file's stem (no folder, no extension), so it can only find too much: a comment that names the file counts.
const NAMERS = [":(top)", ":(top,exclude)docs", ":(top,exclude,glob)**/*.test.js", ":(top,exclude)functions/test", ":(top,exclude)parentodo-ios/ParentodoTests", ":(top,exclude)parentodo-ios/ParentodoUITests"];
// The deps listings name every script test by design, so for the T1 rule they do not count.
const DEPS_LISTINGS = [":(top,exclude)scripts/verify/script-test-deps.txt", ":(top,exclude)scripts/verify/script-test-gate-only.txt", ":(top,exclude,glob)scripts/verify/functions-test-deps*"];
const stemOf = (file) => file.slice(file.lastIndexOf("/") + 1).replace(/\.[^.]*$/, "");
// A shorter stem is in half the repo's lines; it counts as named without a search.
const SHORTEST_STEM = 4;

function grepLines(rev, needles, pathspec, cwd) {
  if (!needles.length) return [];
  // -a, not -I: -I skips what attributes call binary, and those come from the working tree and the git dir, not from rev.
  const out = git(cwd, ["grep", "-a", "-F", "-n", "-z", ...needles.flatMap((needle) => ["-e", needle]), rev, "--", ...pathspec], [1]);
  return (out || "").split("\n").filter(Boolean).map((line) => {
    const [file, , ...text] = line.split("\0");
    return { file: file.slice(rev.length + 1), text: text.join("\0") };
  });
}

/** Boundary. For each path, the files that name its stem at rev; a path nobody names has no entry. @returns {Map<string, string[]>} */
function namers(rev, paths, pathspec, cwd) {
  const searched = paths.filter((file) => stemOf(file).length >= SHORTEST_STEM);
  const lines = grepLines(rev, [...new Set(searched.map(stemOf))], pathspec, cwd);
  const out = new Map();
  for (const file of paths) {
    const stem = stemOf(file);
    const by = searched.includes(file) ? [...new Set(lines.filter((line) => line.file !== file && line.text.includes(stem)).map((line) => line.file))] : ["(a stem under " + SHORTEST_STEM + " characters)"];
    if (by.length) out.set(file, by);
  }
  return out;
}

/** Pure. The paths that hold a file or folder name which a path of among spells in another letter case. among holds paths. @returns {Set<string>} */
function clashing(paths, among) {
  const spellings = new Map();
  const parts = (file) => {
    const out = [];
    for (let at = file.length; at > 0; at = file.lastIndexOf("/", at - 1)) out.push(file.slice(0, at));
    return out;
  };
  for (const file of among) {
    for (const part of parts(file)) spellings.set(part.toLowerCase(), (spellings.get(part.toLowerCase()) || new Set()).add(part));
  }
  return new Set(paths.filter((file) => parts(file).some((part) => spellings.get(part.toLowerCase()).size > 1)));
}

/** Boundary. The changed paths that clash in letter case with a path of the head tree or of the range. @returns {Set<string>} */
function caseClashes(head, changes, cwd) {
  const paths = changes.map((c) => c.path);
  return clashing(paths, [...git(cwd, ["ls-tree", "-r", "-z", "--name-only", head]).split("\0").filter(Boolean), ...paths]);
}

/** Boundary. What judge() cannot see in a path: asked on the head tree. @returns {Facts} */
function factsFor(head, changes, cwd = process.cwd()) {
  const tests = changes.filter((c) => !gone(c) && SCRIPT_TEST.test(c.path)).map((c) => c.path);
  const named = namers(head, tests, [...NAMERS, ...DEPS_LISTINGS], cwd);
  return { free: new Set(tests.filter((file) => !named.has(file))), clash: caseClashes(head, changes, cwd) };
}

const UNKNOWN = { tier: "T3", tokens: ["unknown"], track: "MIXED", gate: "full", accepts: ["full"], receipt: "independent", rows: [], hits: [] };

/** The verdict of base..head with the gate that can run today, the gate kinds that cover it and the short rows. */
function planFor(base, head, cwd = process.cwd()) {
  const changes = changesOf(base, head, cwd);
  if (!changes) return { ...UNKNOWN, reason: "The base " + base.slice(0, 12) + " is not an ancestor of " + head.slice(0, 12) + "; merge the base into the lane first." };
  const verdict = judge(changes, factsFor(head, changes, cwd));
  let gate = verdict.gate;
  let rows = [];
  if (SHORT_ROWS[gate]) {
    const missing = SHORT_ROWS[gate].filter((r) => r.needs && git(cwd, ["grep", "-q", "-F", "-e", r.needs[1], base, "--", r.needs[0]], [1, 128]) === null);
    if (missing.every((r) => r.orSkip)) rows = SHORT_ROWS[gate].filter((r) => !missing.includes(r)).map((r) => r.cmd.replace("{base}", base).replace("{scanners}", scanners(base, cwd).join(" "))).filter((cmd) => cmd !== "node --test ");
    else gate = "full";
  }
  return { ...verdict, gate, accepts: accepts(gate), rows };
}

// A path may hold a line break; the callers read these lines one per line.
const oneLine = (text) => String(text).replace(/[\x00-\x1f\x7f]/g, "?");
const tierLines = (plan) => [plan.tier, plan.tokens.join(","), oneLine(plan.reason)];
const planLines = (plan) => [
  "TIER=" + plan.tier, "TOKENS=" + plan.tokens.join(","), "TRACK=" + plan.track, "REASON=" + oneLine(plan.reason), "GATE=" + plan.gate, "ACCEPTS=" + plan.accepts.join(","), "RECEIPT=" + plan.receipt,
  ...(plan.track === "MIXED" ? ["PRODUCT_GATE=" + plan.productGate] : []),
  ...plan.rows.map((step) => "STEP=" + step), ...plan.hits.map((hit) => "HIT=" + oneLine(hit.path) + " " + hit.rule),
  ...plan.hits.map((hit) => [hit, RULES.find((rule) => rule.id === hit.rule)]).filter(([, rule]) => rule.receipt !== "self").map(([hit, rule]) => "FLOOR=" + rule.receipt + " " + oneLine(hit.path) + " (" + rule.why + ")"),
];

// The classes of the merge gate simplification (#201, design section 1): a class is the set of gates a path needs, so
// app = {app}, harness = {harness}, none = {} and unknown = {app, harness}. The first row that takes a path wins.
// Only --report reads this table yet.
/** @typedef {"app"|"harness"|"none"|"unknown"} PathClass */
/** @typedef {{path:string, mode:string, clash:boolean}} TrackedPath */
const classRow = (cls, test) => ({ cls, test: test instanceof RegExp ? (f) => test.test(f.path) : test });
const CLASS_TABLE = [
  classRow("unknown", (f) => f.mode === "160000" || f.mode === "120000" || f.clash),
  classRow("none", /(^|\/)[^/]*(AGENTS|CLAUDE)[^/]*\.md$|^(README|GLOSSARY)\.md$/i),
  // The formal row runs the model files, so the app gate observes them; their prose stays none.
  classRow("app", /^\.agents\/skills\/formal-[^/]+\/(?!.*\.md$)/),
  classRow("none", /^scripts\/dev\/|^tools\/|^package(-lock)?\.json$|^Makefile$/),
  // git archive, which makes every base copy, follows .gitattributes.
  classRow("harness", /^scripts\/(verify|review|build|autopilot)\/|^scripts\/[^/]+$|^\.gitattributes$|^\.gitmodules$/),
  classRow("app", /^(parentodo-ios|parentodo-web|functions|tokens)\/|^firebase[^/]*\.json$|^firestore\.[^/]+$|^storage\.rules$|^\.firebaserc$/),
  // The design also lists one agent tool folder here; check 55 (TOOL_WORDS) refuses its name in scripts/, so it is unknown.
  classRow("none", /^(docs|designs|\.agents|\.claude|\.github|\.vscode|\.serena)\/|^\.ouroboros|^\.gitignore$|^\.mcp\.json$/),
  classRow("unknown", () => true),
];
const CLASSES = ["app", "harness", "none", "unknown"];
/** Pure. @param {TrackedPath} f @returns {PathClass} */
const classOf = (f) => CLASS_TABLE.find((row) => row.test(f)).cls;
const RUNNABLE = /\.(?:sh|bash|zsh|js|cjs|mjs|py|rb|pl)$/;
const TEST_SUPPORT = /\.(?:test|fixture)\.\w+$|\/fixtures\//;

/**
 * Pure. The --report lines. A move candidate is "in" when the walk reaches a file that is not harness, and "out" when
 * a runnable file under scripts/ is harness or unknown and the walk does not reach it. Tests and their fixtures never are.
 * @param {{path:string, mode:string}[]} files @param {Set<string>} reached
 */
function reportLines(files, reached) {
  const clash = clashing(files.map((f) => f.path), files.map((f) => f.path));
  const rows = files.map((f) => ({ ...f, cls: classOf({ ...f, clash: clash.has(f.path) }), reached: reached.has(f.path) }));
  const count = (list) => CLASSES.map((cls) => cls + " " + list.filter((r) => r.cls === cls).length);
  const runnable = (r) => RUNNABLE.test(r.path) || (!/\.[^/]*$/.test(r.path) && r.mode === "100755");
  const moves = rows.filter((r) => !isTest(r.path) && !TEST_SUPPORT.test(r.path)).flatMap((r) => {
    if (r.reached && (r.cls === "none" || r.cls === "unknown")) return ["in\t" + r.cls + "\t" + oneLine(r.path)];
    if (!r.reached && (r.cls === "harness" || r.cls === "unknown") && r.path.startsWith("scripts/") && runnable(r)) return ["out\t" + r.cls + "\t" + oneLine(r.path)];
    return [];
  });
  const walked = rows.filter((r) => r.reached);
  return [
    "FORMAT=report/1", "PATHS=" + rows.length, ...count(rows).map((c) => "CLASS=" + c),
    "REACHED=" + walked.length, ...count(walked).map((c) => "REACHED_CLASS=" + c),
    ...moves.sort().map((m) => "MOVE_PENDING=" + m), ...rows.map((r) => "PATH=" + r.cls + "\t" + oneLine(r.path)),
  ];
}

/** Boundary. The --report lines for the index of the repo at cwd. reachText lists the walk's reach, one path per line. */
function report(cwd, reachText) {
  const top = git(cwd, ["rev-parse", "--show-toplevel"]).trim();
  const files = [...new Map(git(top, ["ls-files", "-s", "-z"]).split("\0").filter(Boolean).map((entry) => {
    const file = entry.slice(entry.indexOf("\t") + 1);
    return [file, { path: file, mode: entry.slice(0, 6) }];
  })).values()];
  return reportLines(files, new Set(reachText.split("\n").filter(Boolean)));
}

module.exports = { RULES, COVERS, SHORT_ROWS, SCANNERS, accepts, judge, trackOf, changesOf, factsFor, planFor };

if (require.main === module) {
  const [mode, ...rest] = process.argv.slice(2);
  const cwd = process.cwd();
  if (mode === "--tier" || mode === "--plan") {
    let plan;
    try {
      if (rest.length !== 2) throw new Error("it takes <base> <head>");
      plan = planFor(resolve(cwd, rest[0]), resolve(cwd, rest[1]), cwd);
    } catch (error) {
      plan = { ...UNKNOWN, reason: "The tier tool could not judge the range (" + String(error.message).split("\n")[0] + ")." };
    }
    console.log((mode === "--tier" ? tierLines(plan) : planLines(plan)).join("\n"));
  } else if (mode === "--paths" && rest.length) {
    const changes = rest.map((file) => ({ path: file, status: "M", oldMode: "100644", newMode: "100644" }));
    const verdict = judge(changes, factsFor("HEAD", changes, cwd));
    console.log(planLines({ ...verdict, accepts: accepts(verdict.gate), rows: [] }).join("\n"));
  } else if (mode === "--report" && !rest.length && !process.stdin.isTTY) {
    // A stream read: readFileSync(0) fails with EAGAIN while the walk upstream is still running.
    let reach = "";
    process.stdin.setEncoding("utf8").on("data", (chunk) => { reach += chunk; }).on("end", () => console.log(report(cwd, reach).join("\n")));
  } else {
    console.error("usage: risk-tier.js --tier <base> <head> | --plan <base> <head> | --paths <file>... | --report");
    process.exit(2);
  }
}
