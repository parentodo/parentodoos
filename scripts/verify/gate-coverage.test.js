// Fails when a check the full merge gate runs disappears: a GATES.full row (the run-checks row among them), a phase the
// local-build row selects, the line in the script that phase runs, or the checks a row runs through --only. The table no
// longer carries the two rows that ran tests a second time (node --test 'scripts/**/*.test.js' and
// cd functions && npm test): preflight's check_script_tests and local-build's functions phase, which this test asserts,
// run the same tests. The functions phase is git-hook check 50 with --all, which runs functions-test-deps.js --check:
// every unit test file of the npm test glob, plus the proof that the list the git hooks select tests from is complete.
// The hooks run a selection; this gate is where the full set always runs.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { GATES, afterFor, HARNESS_BUILD_ROW } = require("./diff-risk");
const { stripComments: stripJsComments } = require("../../functions/tools/js-tokens");

const ROOT = path.resolve(__dirname, "../..");
const LOCAL_BUILD = "scripts/build/local-build.sh";
const LOCAL_BUILD_ROW = /(^|\s)scripts\/local-build\.sh(\s|$)/;
const EMULATOR_SUITE = "scripts/verify/run-functions-emulator-suite.sh";
const FUNCTIONS_DEPS = "scripts/verify/functions-test-deps.js";
const FUNCTIONS_CHECK = "scripts/verify/checks.d/50-functions-tests.sh";
const VERIFY_ARCH_ROW = /(^|\s)scripts\/verify\/verify-arch\.sh(\s|$)/;

// The file without its comments, whole-line or trailing: a gate row's line inside a comment is not wired. .js goes
// through the repo's tokenizer, which knows strings, backtick strings and regex literals; everything else is shell.
const code = (text, rel = "") => (rel.endsWith(".js") ? stripJsComments(text) : stripShellComments(text));

// A "#" starts a comment when it begins a word: at the start of a line or after blank, ";", "|", "&", "(" or "`". Not inside
// quotes, and not as $#, ${#x} or \#.
function stripShellComments(text) {
  return text.split("\n").map((line) => {
    let quote = null;
    for (let i = 0; i < line.length; i += 1) {
      const c = line[i];
      if (quote) {
        if (c === "\\" && quote === '"') i += 1;
        else if (c === quote) quote = null;
      } else if (c === "\\") i += 1;
      else if (c === '"' || c === "'") quote = c;
      else if (c === "#" && (i === 0 || /[\s;|&(`]/.test(line[i - 1]))) return line.slice(0, i);
    }
    return line;
  }).join("\n");
}

// local-build.sh with every script it sources or runs through "$SCRIPT_DIR/..." inlined after the line that names it,
// so a check stays found when it moves into a lib file, and the order of the lines is the order they run in.
function localBuildCode(repo, rel = LOCAL_BUILD, seen = new Set()) {
  if (seen.has(rel)) return "";
  seen.add(rel);
  return code(repo.read(rel) || "", rel)
    .split("\n")
    .map((line) => {
      const named = /"\$SCRIPT_DIR\/([A-Za-z0-9_./-]+\.sh)"/.exec(line);
      const target = named && path.posix.normalize(path.posix.join("scripts/build", named[1]));
      return target && target.startsWith("scripts/build/") ? line + "\n" + localBuildCode(repo, target, seen) : line;
    })
    .join("\n");
}

const PHASES = ["rules", "functions", "unit", "integration", "ui", "app"];
// The exact words before scripts/local-build.sh on each tier's row. gate-runner.js runs a row through bash -c, so any
// other word there ("true ||", a second FSCHED_GRAPH_SHARDS= assignment) can run nothing and exit 0.
const LOCAL_BUILD_PREFIX = { full: ["FSCHED_GRAPH_SHARDS=all", "~/.local/bin/buildslot"], design: ["~/.local/bin/buildslot"] };
// The words of a GATES row after scripts/local-build.sh may be only --gate, one --phase list and, on the full row,
// --formal-checked-by-gate. Any other flag can make local-build exit 0 with no test pass (--help, --clean-only), lower
// a floor (--min-coverage) or replace the list (a second --phase: the last one wins). { error } names the word.
function localBuildArgs(row, tier) {
  // The calendar gate runs every full row, so its local-build row is the full row.
  if (tier === "calendar") tier = "full";
  if (!LOCAL_BUILD_PREFIX[tier]) return { error: "no local-build row is expected on tier " + tier };
  // bash reads a newline as the end of a command, so "buildslot \n scripts/local-build.sh" runs the script outside it.
  if (!/^\S+( \S+)*$/.test(row)) return { error: "separates its words with other than one space each" };
  const words = row.split(" ");
  const at = words.indexOf("scripts/local-build.sh");
  if (at === -1 || words.lastIndexOf("scripts/local-build.sh") !== at) return { error: "names local-build.sh other than once as scripts/local-build.sh" };
  const prefix = words.slice(0, at).join(" ");
  if (prefix !== LOCAL_BUILD_PREFIX[tier].join(" ")) return { error: "runs \"" + prefix + "\" before scripts/local-build.sh; the " + tier + " row allows exactly \"" + LOCAL_BUILD_PREFIX[tier].join(" ") + "\"" };
  const run = { gate: false, formal: false, phases: null };
  for (let i = at + 1; i < words.length; i++) {
    const word = words[i];
    if (word === "--gate" && !run.gate) run.gate = true;
    else if (word === "--formal-checked-by-gate" && !run.formal && tier === "full") run.formal = true;
    else if (word === "--phase" && !run.phases && i + 1 < words.length) {
      const list = words[++i].split(",");
      if (!list.every((p) => PHASES.includes(p)) || new Set(list).size !== list.length) return { error: "--phase " + words[i] + " is not a list of distinct phases of " + PHASES.join(",") };
      run.phases = new Set(list);
    } else {
      const why = word === "--phase" && !run.phases ? " with no list" : word === "--formal-checked-by-gate" && tier !== "full" ? " on the " + tier + " row" : ["--gate", "--phase", "--formal-checked-by-gate"].includes(word) ? " a second time" : "";
      return { error: "passes " + word + why + "; allowed: --gate, --phase <list> once, --formal-checked-by-gate on the full row" };
    }
  }
  return run.phases ? run : { error: "passes no --phase list" };
}

// What the full gate's local-build row runs. null: no such row, or a word localBuildArgs refuses.
function localBuild(rows) {
  const row = rows.find((r) => LOCAL_BUILD_ROW.test(r));
  const run = row && localBuildArgs(row, "full");
  return run && !run.error ? run : null;
}
const EMULATOR_PHASES = ["unit", "integration", "ui"];
const replayTable = (repo) => repo.read("scripts/build/replay-suites.txt") !== null;
const anchorSuite = (repo) => repo.read("parentodo-ios/ParentodoTests/FormalAnchorGraphReplayTests.swift") !== null;

// phases: each entry must be selected (an array: any one of them). gate: the row must pass --gate. line: the invocation,
// matched on the file without comment lines; after: a marker the invocation must follow. inRow: the file belongs to
// that GATES.full row instead of the local-build row.
const CHECKS = [
  { name: "verify-arch row", row: VERIFY_ARCH_ROW },
  { name: "verify-arch runs SwiftLint, the architecture checker, the symlink check and the iOS source scans (checks 10, 11, 14 and 15)", inRow: VERIFY_ARCH_ROW, file: "scripts/verify/verify-arch.sh", line: /run-checks\.sh" --all --only 10-swiftlint,11-architecture,14-symlinks,15-ios-source-scans \|\| status=1/ },
  { name: "check-formal-model --gate row", row: /(^|\s)node scripts\/verify\/check-formal-model\.js --gate(\s|$)/ },
  { name: "preflight-doctor", phases: [], file: LOCAL_BUILD, line: /verify\/preflight-doctor\.sh"; then/ },
  { name: "script tests (preflight check_script_tests)", phases: [], file: "scripts/verify/preflight-doctor.sh", line: /^\s*check_script_tests\s*$/ },
  { name: "script tests run node --test", phases: [], file: "scripts/verify/preflight/checks-scripts.sh", line: /run_script_test_run \S+ node --test "\$\{list\[@\]\}"/ },
  { name: "rules suite", phases: ["rules"], file: LOCAL_BUILD, line: /run-rules-suite\.sh/, after: /phase_selected rules/ },
  { name: "functions unit tests phase (check 50)", phases: ["functions"], file: LOCAL_BUILD, line: /verify\/run-checks\.sh" --all --only 50-functions-tests(;|\s*$)/, after: /phase_selected functions/ },
  { name: "functions check 50 --all runs --check", phases: ["functions"], file: FUNCTIONS_CHECK, line: /^\s*\*\) out="\$\(node "\$deps" --check 2>&1\)" \|\| status=\$\? ;;$/ },
  { name: "functions --check runs every unit test file", phases: ["functions"], file: FUNCTIONS_DEPS, line: /mode === "--check" && rest\.length === 0\) process\.exitCode = runAndCheck\(unitTests\(\), true\);/ },
  { name: "functions --check takes its files from the npm test glob", phases: ["functions"], file: FUNCTIONS_DEPS, line: /^const unitTests = \(root = ROOT\) => testFiles\(path\.join\(root, "functions\/test"\)\)\.unit\.map\(/ },
  { name: "functions --check fails on a failing test", phases: ["functions"], file: FUNCTIONS_DEPS, line: /^  return run\.status !== 0 \|\| lines\.length \? 1 : 0;$/ },
  // The check-formal-model --gate row runs it (MODELS, FORMAL_RECONCILER gate scripts); the local-build row passes
  // --formal-checked-by-gate, so its unit phase does not run it a second time (lib/formal-step.sh, review fsched-pins r9).
  { name: "formal-scheduler check.sh", viaGateRow: true, file: "scripts/verify/check-formal-model.js", line: /^\s*gate: \["check\.sh", /, after: /id: "FORMAL_RECONCILER"/, executable: ".agents/skills/formal-scheduler/check.sh" },
  { name: "unit pass", phases: ["unit"], file: LOCAL_BUILD, line: /run_test_pass "unit"/ },
  // Required once the unit pass hands the suites in scripts/build/replay-suites.txt to runs of their own: one
  // run_test_pass per row, started by replay_start (leased simulators) and replay_finish (the run's own simulator,
  // and the wait for the others). A row with a recorded pass is not run, so the check that its inputs are complete
  // must run first.
  { name: "replay input check", phases: ["unit"], file: LOCAL_BUILD, line: /replay-inputs\.js" check "\$REPO_DIR"/, when: replayTable },
  { name: "replay pass", phases: ["unit"], file: LOCAL_BUILD, line: /run_test_pass "replay-\$\{REPLAY_RUN_NAMES\[\$i\]\}"/, when: replayTable },
  { name: "replay pass on the run's own simulator", phases: ["unit"], file: LOCAL_BUILD, line: /^\s*replay_finish\s*$/, when: replayTable },
  { name: "anchor rest row in the merge gate", phases: ["unit"], gate: true, file: LOCAL_BUILD, line: /^\s*\[ "\$\{MERGE_GATE:-false\}" = true \] \|\| continue$/, after: /replay_field "\$row" merge-gate/, when: anchorSuite },
  { name: "anchor rest row is merge-gate=only in replay-suites.txt", phases: ["unit"], file: "scripts/build/replay-suites.txt", line: /^FormalAnchorGraphReplayRest suite=FormalAnchorGraphReplayTests\b.*\smerge-gate=only(\s|$)/, when: anchorSuite },
  { name: "integration pass", phases: ["integration"], file: LOCAL_BUILD, line: /run_test_pass "integration"/ },
  { name: "coverage gate", phases: ["unit", "integration"], file: LOCAL_BUILD, line: /^\s*below\)\s*$/, after: /Checking code coverage/ },
  { name: "privacy scan (preflight check_privacy_code)", preflight: true, phases: [], file: "scripts/verify/preflight-doctor.sh", line: /^\s*check_privacy_code\s*$/ },
  { name: "built Info.plist privacy check", phases: ["app"], file: LOCAL_BUILD, line: /MERGE_GATE="\$MERGE_GATE" node "\$SCRIPT_DIR\/\.\.\/verify\/privacy-code-scan\.js" --built "\$APP_PATH"/, after: /Debug-iphonesimulator\/Parentodo\.app"/ },
  { name: "Siri artifact check", phases: ["app"], file: LOCAL_BUILD, line: /validate-siri-artifact\.js" "\$APP_PATH"/, after: /Debug-iphonesimulator\/Parentodo\.app"/ },
  { name: "accessibility audit", phases: ["app"], file: LOCAL_BUILD, line: /until run_accessibility_audit; do/, after: /Debug-iphonesimulator\/Parentodo\.app"/, executable: "parentodo-ios/scripts/accessibility-audit.sh" },
  {
    name: "functions emulator suite row",
    row: new RegExp("(^|\\s)" + EMULATOR_SUITE.replace(/[.]/g, "\\.") + "(\\s|$)"),
    // Required once diff-risk.js names the suite or the lane that adds its row (functions-emulator-gate.test.js) has landed.
    when: (repo) => (repo.read("scripts/verify/diff-risk.js") || "").includes(EMULATOR_SUITE) || repo.read("scripts/verify/functions-emulator-gate.test.js") !== null,
  },
];

const expanded = new WeakMap();

function holds(check, rows, repo) {
  if (check.when && !check.when(repo)) return true;
  if (check.row) return rows.some((r) => check.row.test(r));
  if (check.inRow) {
    if (!rows.some((r) => check.inRow.test(r))) return false;
  } else if (!check.viaGateRow) {
    const run = localBuild(rows);
    if (!run || (check.gate && !run.gate)) return false;
    if (!check.phases.every((p) => [].concat(p).some((one) => run.phases.has(one)))) return false;
  }
  if (check.executable && !repo.executable(check.executable)) return false;
  if (check.file === LOCAL_BUILD && !expanded.has(repo)) {
    const all = localBuildCode(repo).split("\n");
    expanded.set(repo, { lines: all, fns: shellFunctions(all) });
  }
  // check_script_tests is a function of checks-scripts.sh that preflight-doctor.sh calls; its own check asserts the call.
  const { lines, fns } = check.file === LOCAL_BUILD ? expanded.get(repo) : { lines: code(repo.read(check.file) || "", check.file).split("\n"), fns: [] };
  const from = check.after ? lines.findIndex((l) => check.after.test(l)) : 0;
  const memo = new Map();
  return from !== -1 && lines.some((l, i) => check.line.test(l) && reached(lines, i, from, fns, 0, memo));
}

// Shell functions as line ranges: "name() { ...; }" on one line, or up to the "}" at the same indent.
function shellFunctions(lines) {
  const fns = [];
  lines.forEach((l, start) => {
    const m = /^(\s*)([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{(.*)$/.exec(l);
    if (!m) return;
    if (/\}\s*$/.test(m[3])) return fns.push({ name: m[2], start, end: start });
    const end = lines.findIndex((x, i) => i > start && x === m[1] + "}");
    if (end !== -1) fns.push({ name: m[2], start, end });
  });
  return fns;
}

// Line i runs: it sits at or after line from, or inside a function that a line which runs calls.
function reached(lines, i, from, fns, depth = 0, memo = new Map()) {
  const fn = fns.filter((f) => f.start <= i && i <= f.end).sort((a, b) => a.end - a.start - (b.end - b.start))[0];
  if (!fn) return i >= from;
  if (depth > 5) return false;
  if (!memo.has(fn)) {
    memo.set(fn, false);
    const call = new RegExp("(^|[^A-Za-z0-9_-])" + fn.name + "([^A-Za-z0-9_-]|$)");
    memo.set(fn, lines.some((l, j) => (j < fn.start || j > fn.end) && call.test(l) && reached(lines, j, from, fns, depth + 1, memo)));
  }
  return memo.get(fn);
}

const missingChecks = (rows, repo) => CHECKS.filter((c) => !holds(c, rows, repo)).map((c) => c.name);

const TEST_PASSES = "scripts/build/lib/test-passes.sh";
const LANE_FORMAL_STEP = /^\s*if \[ "\$FORMAL_CHECKED_BY_GATE" = true \]; then run_formal_scheduler_step gate; else run_formal_scheduler_step \|\| exit 1; fi$/;
function laneFormalStep(repo) {
  const lines = code(repo.read(TEST_PASSES) || "").split("\n");
  const start = lines.findIndex((l) => /^if phases_need_emulators; then$/.test(l));
  const end = lines.findIndex((l, i) => i > start && /^(else|fi)$/.test(l));
  if (start === -1 || end === -1) return false;
  const fns = shellFunctions(lines);
  return lines.some((l, i) => start < i && i < end && LANE_FORMAL_STEP.test(l) && reached(lines, i, 0, fns));
}

const files = new Map();
const disk = {
  read: (rel) => {
    if (!files.has(rel)) files.set(rel, fs.existsSync(path.join(ROOT, rel)) ? fs.readFileSync(path.join(ROOT, rel), "utf8") : null);
    return files.get(rel);
  },
  executable: (rel) => fs.existsSync(path.join(ROOT, rel)) && (fs.statSync(path.join(ROOT, rel)).mode & 0o111) !== 0,
};
const DUPLICATES = ["node --test 'scripts/**/*.test.js'", "cd functions && npm test"];

test("every check of the full gate is wired today", () => {
  assert.deepEqual(missingChecks(GATES.full, disk), []);
});

// Merge commits skip the commit hook, so verify-arch.sh is where check 15 sees a tree that only a merge makes. A merge
// that changes only screens gets the design tier (pre-review attack on fix/ios-scan-checks, 8f5fc252).
test("every tier that runs for an app source change runs verify-arch.sh", () => {
  assert.deepEqual(["design", "full"].filter((tier) => !GATES[tier].some((r) => VERIFY_ARCH_ROW.test(r))), []);
});

test("the table runs neither duplicate row and still keeps every check", () => {
  assert.deepEqual(GATES.full.filter((r) => DUPLICATES.includes(r)), []);
  assert.deepEqual(missingChecks(GATES.full, disk), []);
});

test("deleting any one check is reported by name", () => {
  for (const check of CHECKS) {
    if (check.row) {
      const repo = check.when ? { ...disk, read: (rel) => (rel === "scripts/verify/functions-emulator-gate.test.js" ? "" : disk.read(rel)) } : disk;
      const rows = check.when ? [...GATES.full, EMULATOR_SUITE + " --port-offset 450"] : GATES.full;
      assert.deepEqual(missingChecks(rows, repo), [], check.name + " present");
      const inside = CHECKS.filter((c) => c.inRow === check.row).map((c) => c.name);
      assert.deepEqual(missingChecks(rows.filter((r) => !check.row.test(r)), repo), [check.name, ...inside], check.name);
      continue;
    }
    const forced = (rel) => (check.when && rel === "scripts/build/replay-suites.txt" ? disk.read(rel) || "" : disk.read(rel));
    const cut = { ...disk, read: (rel) => forced(rel) && forced(rel).split("\n").filter((l) => !check.line.test(l)).join("\n") };
    assert.deepEqual(missingChecks(GATES.full, cut), [check.name], check.name);
    if (check.executable) assert.deepEqual(missingChecks(GATES.full, { ...disk, executable: (rel) => rel !== check.executable && disk.executable(rel) }), [check.name], check.name + " not executable");
  }
});

test("a check's line that survives only in a trailing comment is reported missing", () => {
  let mutated = 0;
  for (const check of CHECKS.filter((c) => c.line)) {
    const cut = { ...disk, read: (rel) => commentOut(disk.read(rel), check.line, rel.endsWith(".js") ? "//" : "#") };
    const before = [...new Set([check.file, ...(check.file === LOCAL_BUILD ? localBuildFiles() : [])])].filter((rel) => commentOut(disk.read(rel), check.line, "#") !== disk.read(rel));
    if (!before.length) continue;
    mutated += 1;
    assert.deepEqual(missingChecks(GATES.full, cut), [check.name], check.name);
  }
  assert.ok(mutated >= 10, "only " + mutated + " checks had a line to move into a comment");
});

function commentOut(text, pattern, marker) {
  if (text === null) return text;
  const lines = text.split("\n");
  const out = [];
  for (const line of lines) {
    if (!pattern.test(line)) { out.push(line); continue; }
    let host = out.length - 1;
    while (host >= 0 && (/^\s*($|#|\/\/|\}\s*$)/.test(out[host]) || /\\$/.test(out[host]))) host -= 1;
    if (host < 0) return text;
    out[host] += " " + marker + " " + line.trim();
  }
  return out.join("\n");
}

function localBuildFiles() {
  return fs.readdirSync(path.join(ROOT, "scripts/build"), { recursive: true }).filter((n) => n.endsWith(".sh")).map((n) => "scripts/build/" + n);
}

test("dropping a phase from the local-build row, or the row itself, reports the checks that phase runs", () => {
  const row = GATES.full.find((r) => LOCAL_BUILD_ROW.test(r));
  const without = (phase) => GATES.full.map((r) => (r === row ? r.replace(/--phase\s+\S+/, (m) => m.split(/[\s,]/).filter((p) => p !== phase).join(",").replace("--phase,", "--phase ")) : r));
  assert.deepEqual(missingChecks(without("rules"), disk), ["rules suite"]);
  assert.deepEqual(missingChecks(without("functions"), disk), CHECKS.filter((c) => c.name.startsWith("functions ") && !c.row).map((c) => c.name));
  assert.equal(CHECKS.filter((c) => c.name.startsWith("functions ") && !c.row).length, 5);
  const unitChecks = ["unit pass", ...CHECKS.filter((c) => (c.when === replayTable || c.when === anchorSuite) && c.when(disk)).map((c) => c.name)];
  assert.deepEqual(missingChecks(without("unit"), disk), [...unitChecks, "coverage gate"]);
  const noEmulatorPhase = GATES.full.map((r) => (r === row ? r.replace(/--phase\s+\S+/, "--phase rules,functions,app") : r));
  assert.deepEqual(missingChecks(noEmulatorPhase, disk), [...unitChecks, "integration pass", "coverage gate"]);
  assert.deepEqual(missingChecks(without("integration"), disk), ["integration pass", "coverage gate"]);
  assert.deepEqual(missingChecks(without("app"), disk), ["built Info.plist privacy check", "Siri artifact check", "accessibility audit"]);
  assert.deepEqual(missingChecks(GATES.full.filter((r) => r !== row), disk), CHECKS.filter((c) => !c.row && !c.inRow && !c.viaGateRow && (!c.when || c.when(disk))).map((c) => c.name));
});

test("dropping --gate from the local-build row reports the anchor rest row alone", () => {
  const row = GATES.full.find((r) => LOCAL_BUILD_ROW.test(r));
  assert.match(row, /(^|\s)--gate(\s|$)/);
  assert.deepEqual(missingChecks(GATES.full.map((r) => (r === row ? r.replace(/\s--gate(?=\s|$)/, "") : r)), disk), ["anchor rest row in the merge gate"]);
});

test("outside the gate, the emulator phases run the formal step and its failure stops local-build", () => {
  assert.ok(laneFormalStep(disk), TEST_PASSES + " calls run_formal_scheduler_step || exit 1 under phases_need_emulators");
  const passes = disk.read(TEST_PASSES);
  const mutants = {
    "step replaced by :": passes.replace(/^.*run_formal_scheduler_step gate.*$/m, "  :"),
    "failure ignored": passes.replace("run_formal_scheduler_step || exit 1; fi", "run_formal_scheduler_step; fi"),
    "gate branch taken always": passes.replace('if [ "$FORMAL_CHECKED_BY_GATE" = true ]', "if true"),
    "outside the emulator phases": passes.replace("if phases_need_emulators; then", "if phase_selected ui; then"),
  };
  for (const [name, text] of Object.entries(mutants)) {
    assert.notEqual(text, passes, name + " changed the file");
    assert.equal(laneFormalStep({ ...disk, read: (rel) => (rel === TEST_PASSES ? text : disk.read(rel)) }), false, name);
  }
});

// The --phase list is read by phases.sh, not by this test's parser: run it on the row's list.
test("local-build's phase parser selects the phases the row names, and unit and integration in one run", () => {
  const list = /--phase\s+(\S+)/.exec(GATES.full.find((r) => LOCAL_BUILD_ROW.test(r)))[1];
  const script = 'LOG_PREFIX=t; DEVICE=false; source scripts/build/lib/phases.sh; select_phases "$1" false || exit 9; for p in rules functions unit integration app; do phase_selected "$p" && echo "$p"; done; phases_need_emulators && echo emulators';
  const r = spawnSync("bash", ["-c", script, "phases", list], { cwd: ROOT, encoding: "utf8" });
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(r.stdout.trim().split("\n"), ["rules", "functions", "unit", "integration", "app", "emulators"]);
});

test("the full gate starts the functions emulator suite row only once the local-build row has passed", () => {
  const emulator = GATES.full.find((r) => r.startsWith(EMULATOR_SUITE));
  assert.ok(emulator, "no emulator suite row in GATES.full");
  assert.equal(afterFor("full")[emulator], GATES.full.find((r) => LOCAL_BUILD_ROW.test(r)));
});

test("an order entry whose row is in no tier, or whose awaited row is missing from the waiting row's tier, is refused", () => {
  const gates = { docs: [], design: ["a"], full: ["a", "b"] };
  assert.deepEqual(afterFor("full", gates, { b: "a" }), { b: "a" });
  assert.deepEqual(afterFor("design", gates, { b: "a" }), {});
  assert.throws(() => afterFor("full", gates, { c: "a" }), /'c' is not a GATES row/);
  assert.throws(() => afterFor("full", gates, { b: "c" }), /'b' waits for 'c', which GATES\.full lacks/);
  assert.throws(() => afterFor("full", gates, { a: "b" }), /'a' waits for 'b', which GATES\.design lacks/);
});

// A tier ranked above full (calendar) gates every full row plus its own rows, so a calendar-only train still runs
// every full row, the run-checks row among them, or 14-doc-line-cites would never run on it.
test("every tier ranked at or above full runs every full row", () => {
  const { RANK } = require("./diff-risk");
  for (const [tier, rank] of Object.entries(RANK)) {
    if (rank >= RANK.full) assert.deepEqual(GATES.full.filter((row) => !GATES[tier].includes(row)), [], tier + " lacks these full rows");
  }
});

test("every GATES row that runs local-build.sh passes only --gate, one --phase list and --formal-checked-by-gate", () => {
  const rows = Object.entries(GATES).flatMap(([tier, list]) => list.filter((r) => /local-build\.sh/.test(r)).map((r) => [tier, r]));
  assert.deepEqual([...new Set(rows.map(([tier]) => tier))].sort(), ["calendar", "design", "full"]);
  for (const [tier, row] of rows) assert.equal(localBuildArgs(row, tier).error, undefined, "GATES." + tier + ' row "' + row + '"');
  const design = localBuildArgs(GATES.design.find((r) => LOCAL_BUILD_ROW.test(r)), "design");
  assert.ok(design.gate && design.phases.has("unit"), "the design gate's local-build runs --gate and the unit phase");
  // The harness build row is appended at plan time, not a GATES row, so this test carries its form check.
  const harness = localBuildArgs(HARNESS_BUILD_ROW, "design");
  assert.equal(harness.error, undefined, "HARNESS_BUILD_ROW: " + harness.error);
  assert.ok(harness.gate && harness.phases.has("unit"), "the harness build row runs --gate and the unit phase");
});

test("a local-build row with any other word runs none of the local-build checks, in any place of the row", () => {
  const local = CHECKS.filter((c) => !c.row && !c.inRow && !c.viaGateRow && (!c.when || c.when(disk))).map((c) => c.name);
  const words = ["--clean-only", "--skip-tests", "--device", "--skip-preflight", "--help", "-h", "--min-coverage 0", "--phase app", "--gate", "--clean", "--no-skip", "--phase", "--formal-checked-by-gate", "||", "true", "true ||", "FSCHED_GRAPH_SHARDS=", "FSCHED_GRAPH_SHARDS=all"];
  for (const tier of ["full", "design"]) {
    const row = GATES[tier].find((r) => LOCAL_BUILD_ROW.test(r));
    const places = [
      (r, w) => w + " " + r,
      (r, w) => r.replace(/^\S+/, (first) => first + " " + w),
      (r, w) => r.replace(" scripts/local-build.sh ", " " + w + " scripts/local-build.sh "),
      (r, w) => r.replace(" --phase ", " " + w + " --phase "),
      (r, w) => r.replace(" --gate", " --gate " + w),
      (r, w) => r + " " + w,
    ];
    for (const word of words) {
      for (const place of places) {
        const mutant = place(row, word);
        assert.notEqual(mutant, row, word);
        assert.match(localBuildArgs(mutant, tier).error || "", /^passes |^--phase |^runs ".*" before scripts\/local-build\.sh; the (full|design) row allows exactly /, tier + ": " + mutant);
        if (tier === "full") assert.deepEqual(missingChecks(GATES.full.map((r) => (r === row ? mutant : r)), disk), local, mutant);
      }
    }
    const gaps = row.split(" ").length - 1;
    for (const sep of ["\n", " \n ", "\t", "  ", "\u00a0"]) {
      for (let gap = 0; gap < gaps; gap++) {
        const mutant = row.split(" ").map((w, i) => (i === 0 ? w : (i === gap + 1 ? sep : " ") + w)).join("");
        assert.match(localBuildArgs(mutant, tier).error || "", /^separates /, tier + ": " + JSON.stringify(mutant));
        if (tier === "full") assert.deepEqual(missingChecks(GATES.full.map((r) => (r === row ? mutant : r)), disk), local, JSON.stringify(mutant));
      }
    }
  }
  for (const bad of ["--phase unit,app;true", "--phase unit,unit", "--phase bogus"]) assert.match(localBuildArgs(GATES.design.find((r) => LOCAL_BUILD_ROW.test(r)).replace("--phase unit", bad), "design").error || "", /^--phase /, bad);
  assert.match(localBuildArgs("~/.local/bin/buildslot scripts/local-build.sh --gate", "design").error, /no --phase list/);
  assert.match(localBuildArgs("~/.local/bin/buildslot scripts/build/local-build.sh --gate --phase unit", "design").error, /other than once/);
});

test("each tier's local-build row is read by that tier's words, not by the row's own text", () => {
  const full = GATES.full.find((r) => LOCAL_BUILD_ROW.test(r));
  const design = GATES.design.find((r) => LOCAL_BUILD_ROW.test(r));
  assert.match(localBuildArgs(full.replace(/^FSCHED_GRAPH_SHARDS=all /, ""), "full").error, /^runs "~\/\.local\/bin\/buildslot" before scripts\/local-build\.sh; the full row allows exactly "FSCHED_GRAPH_SHARDS=all ~\/\.local\/bin\/buildslot"$/);
  assert.match(localBuildArgs("FSCHED_GRAPH_SHARDS=all " + design, "design").error, /^runs "FSCHED_GRAPH_SHARDS=all ~\/\.local\/bin\/buildslot" before scripts\/local-build\.sh; the design row allows exactly/);
  assert.match(localBuildArgs(design + " --formal-checked-by-gate", "design").error, /^passes --formal-checked-by-gate on the design row; /);
  assert.equal(localBuildArgs(full, "design").error.startsWith("runs "), true);
});
