"use strict";
// The selector behind the git hooks' test checks: which test files a change can affect, from a list recorded by
// running the tests under scripts/verify/functions-test-trace.js, and the proof that the list is complete.
// scripts/verify/functions-test-deps.js (the Cloud Functions unit tests) and scripts/verify/script-test-deps.js (the
// script tests) are configs of testDeps(). Each config's file header says what its list covers.
//   --select            changed repo paths on stdin, NUL-separated. stdout: "full", "some" or "none", then one selected
//                       test file per line. stderr: one line that says what was selected and why.
//   --run <test>...     run these tests under the tracer; fail when one fails or reads a path its entry lacks.
//   --check             run every test under the tracer; fail when one fails, reads a path its entry lacks, has no
//                       entry, or the list names a test that is gone.
//   --current           no test run: fail when a test file has no entry or the list names a test that is gone.
//   --record [<test>...] run every test (or these) under the tracer and write their entries.
// Any error while selecting gives the full set, never an empty one.
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const TRACER = "scripts/verify/functions-test-trace.js";
const LIB = "scripts/verify/lib/test-deps.js";
// An entry that records an untraced child for the reader; it never selects a test by itself.
const NOTE = "#";

// A changed path counts for an entry when it is that path or lies under it: a test that probed a missing folder is
// affected by the first file added there.
// Compared without case: on a case-insensitive disk (macOS) a new FOO.js is what require("./foo") finds. The selection
// can only grow by it.
const affects = (entry, changed) => {
  if (entry.startsWith(NOTE)) return false;
  if (entry === "*") return true;
  const [lowEntry, lowChanged] = [entry.toLowerCase(), changed.toLowerCase()];
  return lowChanged === lowEntry || lowChanged.startsWith(lowEntry.endsWith("/") ? lowEntry : lowEntry + "/");
};
// A recorded read is covered by its own line, by a listed folder above it, or by "*".
const covered = (paths, read) => paths.has(read) || (!read.startsWith(NOTE) && (paths.has("*") || [...paths].some((entry) => entry.endsWith("/") && read.startsWith(entry))));

// The files a repo shell script sources by a literal path, one level deep: source or . with "$SCRIPT_DIR/...",
// "$DIR/...", "$(dirname "$0")/..." or "$(cd "$(dirname "$0")" && pwd)/..." (next to the script), "$REPO_DIR/...",
// "$ROOT/...", "$root/..." or "$REPO_ROOT/..." (from the top of the repo), or a plain repo path. Only files that
// exist count; a computed path ("$dir/$name") and the files those files source do not.
const SOURCE_FORMS = [
  { re: /^"?\$\(cd "?\$\(dirname "?\$0"?\)"? && pwd\)\/([A-Za-z0-9_./-]+)"?(?=\s|;|$)/, here: true },
  { re: /^"?\$\(dirname "?\$0"?\)\/([A-Za-z0-9_./-]+)"?(?=\s|;|$)/, here: true },
  { re: /^"?\$\{?(?:SCRIPT_DIR|DIR)\}?\/([A-Za-z0-9_./-]+)"?(?=\s|;|$)/, here: true },
  { re: /^"?\$\{?(?:REPO_DIR|ROOT|root|REPO_ROOT)\}?\/([A-Za-z0-9_./-]+)"?(?=\s|;|$)/, here: false },
  { re: /^"?([A-Za-z0-9_][A-Za-z0-9_./-]*)"?(?=\s|;|$)/, here: false },
];
function sourcedBy(script, root) {
  let text;
  try { text = fs.readFileSync(path.join(root, script), "utf8"); } catch { return []; }
  if (!/\.(sh|bash)$/.test(script) && !/^#!.*\b(ba)?sh\b/.test(text.split("\n", 1)[0])) return [];
  const found = new Set();
  for (const line of text.split("\n")) {
    const match = /^\s*(?:source|\.)\s+(\S.*)$/.exec(line);
    if (!match) continue;
    const form = SOURCE_FORMS.find(({ re }) => re.test(match[1]));
    if (!form) continue;
    const named = form.re.exec(match[1])[1];
    const file = form.here ? path.posix.join(path.posix.dirname(script), named) : path.posix.normalize(named);
    if (file.startsWith("..") || file === script) continue;
    try { if (fs.statSync(path.join(root, file)).isFile()) found.add(file); } catch {}
  }
  return [...found].sort();
}

function testDeps(config) {
  // config: label (the finding prefix), manifest, self, harness and harnessDirs (a change there selects the full set),
  // resolution (a path that changes how node loads every module), listTests(root), runDir (node --test's cwd), children
  // ("star" or "listed", see recorded), gateOnly (optional: a checked-in "test<TAB>reason" file of tests the hook never
  // runs, see select), and the words of the messages: noneWho, testsAt, recordWhat, failedWhat, failedAt,
  // runHint(tests), fullRunHint.
  const { label, manifest: MANIFEST, self: SELF, harness: HARNESS, harnessDirs: HARNESS_DIRS, resolution: RESOLUTION, listTests, runDir, children, gateOnly: GATE_ONLY } = config;
  const RECORD_FIX = (tests) => "Fix: node " + SELF + " --record" + tests.map((t) => " " + t).join("") + " && git add " + MANIFEST;
  const HEADER = "# Generated by: node " + SELF + " --record. One line per " + (children === "star" ? "unit test" : "test file") + " and repo path it loads or reads (a tab between them).\n"
    + (children === "star"
      ? "# \"dir/\" is a folder the test lists or probes, \"*\" a test that starts a command whose reads cannot be traced. Do not edit by hand.\n"
      : "# \"dir/\" is a folder the test lists or probes. \"#child <command> <repo paths>|cwd\" names a command that is not node, which the\n"
        + "# test starts on the repo: its own reads are not traced (only the scripts it names and the files they source are). Do not edit by hand.\n");

  // text -> Map(test -> Set(path)). A line that is not "test<TAB>path" throws: a half-merged list must not select less.
  function parseManifest(text) {
    const entries = new Map();
    text.split("\n").forEach((line, index) => {
      if (line === "" || line.startsWith("#")) return;
      const fields = line.split("\t");
      if (fields.length !== 2 || !fields[0] || !fields[1] || /^[<=>]{7}/.test(line)) throw new Error(MANIFEST + ":" + (index + 1) + " is not a 'test<TAB>path' line");
      if (!entries.has(fields[0])) entries.set(fields[0], new Set());
      entries.get(fields[0]).add(fields[1]);
    });
    return entries;
  }

  function formatManifest(entries) {
    const lines = [];
    for (const [test, paths] of entries) for (const one of paths) lines.push(test + "\t" + one);
    return HEADER + lines.sort().join("\n") + "\n";
  }

  // The gate-only file: Map(test -> reason). A line that is not "test<TAB>reason" throws (the selector then runs the
  // full set).
  function parseGateOnly(text) {
    const entries = new Map();
    (text || "").split("\n").forEach((line, index) => {
      if (line === "" || line.startsWith("#")) return;
      const fields = line.split("\t");
      if (fields.length !== 2 || !fields[0] || !fields[1].trim()) throw new Error(GATE_ONLY + ":" + (index + 1) + " is not a 'test<TAB>reason' line");
      entries.set(fields[0], fields[1].trim());
    });
    return entries;
  }

  // { kind: "full" | "some" | "none", tests, deferred: [{test, reason}], reason }. Pure: changed paths, the manifest
  // text, the test files on disk, and the gate-only text. A gate-only test that a change selects is not run but
  // deferred, and named (the hook prints "deferred to the gate: <file>"); a staged gate-only test file still runs.
  function select(changed, manifestText, tests, gateOnlyText = "") {
    const gateOnly = parseGateOnly(gateOnlyText);
    const defer = (picked) => {
      const run = [], deferred = [];
      for (const one of picked) (gateOnly.has(one.test) && one.why !== "is changed" ? deferred : run).push(one);
      return { run, deferred: deferred.map(({ test }) => ({ test, reason: gateOnly.get(test) })) };
    };
    const all = tests.length;
    for (const file of changed) {
      const low = file.toLowerCase();
      const full = (why) => {
        const { run, deferred } = defer(tests.map((test) => ({ test, why: changed.some((one) => one.toLowerCase() === test.toLowerCase()) ? "is changed" : "full" })));
        return { kind: "full", tests: run.map(({ test }) => test), deferred, reason: label + ": full set (" + (deferred.length ? run.length + " of " + all : all) + "): " + file + " changed, and it can change " + why };
      };
      if (HARNESS.includes(low) || HARNESS_DIRS.some((dir) => low.startsWith(dir))) return full("what every test does");
      if (RESOLUTION(low)) return full("how node finds or reads every module");
    }
    const entries = parseManifest(manifestText);
    const picked = [];
    for (const test of tests) {
      const paths = entries.get(test);
      let why = null;
      if (changed.some((file) => file.toLowerCase() === test.toLowerCase())) why = "is changed";
      else if (!paths) why = "has no entry in " + path.basename(MANIFEST);
      else {
        const hit = changed.find((file) => [...paths].some((entry) => affects(entry, file)));
        if (paths.has("*")) why = children === "star" ? "starts a command whose reads cannot be traced" : "lists or probes the top of the repo";
        else if (hit) why = "reads " + hit;
      }
      if (why) picked.push({ test, why });
    }
    const { run, deferred } = defer(picked);
    if (run.length === 0) {
      return { kind: "none", tests: [], deferred, reason: label + ": no " + config.noneWho + " " + (deferred.length ? "outside the gate-only list " : "") + "reads a changed file (" + changed.length + " changed), 0 of " + all + " run" };
    }
    const shown = run.slice(0, 3).map(({ test, why }) => path.basename(test) + " " + why).join("; ") + (run.length > 3 ? "; and " + (run.length - 3) + " more" : "");
    return {
      kind: "some",
      tests: run.map(({ test }) => test),
      deferred,
      reason: label + ": " + run.length + " of " + all + " test files selected (" + shown + "), " + (all - picked.length) + " skipped: they read no changed file",
    };
  }
  const deferredLines = (plan) => (plan.deferred || []).map(({ test, reason }) => label + ": deferred to the gate: " + test + " (" + reason + ")");
  const readGateOnly = (root) => (GATE_ONLY ? fs.readFileSync(path.join(root, GATE_ONLY), "utf8") : "");

  // select() that cannot answer "none" by mistake: every failure is the full set.
  function selectOrFull(changed, root) {
    let tests;
    try {
      tests = listTests(root);
      return select(changed, fs.readFileSync(path.join(root, MANIFEST), "utf8"), tests, readGateOnly(root));
    } catch (error) {
      return { kind: "full", tests: tests || [], reason: label + ": full set (" + (tests ? tests.length : "every test") + "): selector error: " + String(error && error.message).split("\n")[0].split(root + path.sep).join("") };
    }
  }

  // Runs the tests under the tracer. { status, traces: Map(test -> { reads:Set, blind:Set, children:Set }), errors }
  // jobs: at most this many test files at once (the git hook), else node --test's own concurrency.
  function runTraced(tests, root, stdio = "inherit", jobs = 0) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-test-trace-"));
    try {
      const env = { ...process.env, PARENTODO_TRACE_DIR: dir, PARENTODO_TRACE_ROOT: root };
      // An outer node --test (the script tests) must not make this runner or its children look like its own children.
      delete env.NODE_TEST_CONTEXT;
      delete env.PARENTODO_TRACE_TEST;
      env.NODE_OPTIONS = ((env.NODE_OPTIONS || "") + " --require " + JSON.stringify(path.join(root, TRACER))).trim();
      const args = ["--test", ...(jobs ? ["--test-concurrency=" + jobs] : []), ...tests.map((test) => path.relative(runDir, test))];
      const result = spawnSync(process.execPath, args, { cwd: path.join(root, runDir), stdio, env, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
      const traces = new Map();
      const errors = [];
      for (const name of fs.readdirSync(dir)) {
        let test = null;
        for (const line of fs.readFileSync(path.join(dir, name), "utf8").split("\n")) {
          if (!line) continue;
          const [kind, value] = JSON.parse(line);
          if (kind === "test") {
            test = value;
            if (!traces.has(test)) traces.set(test, { reads: new Set(), blind: new Set(), children: new Set() });
          } else if (kind === "error") errors.push(value);
          else if (test && kind === "read") traces.get(test).reads.add(value);
          else if (test && kind === "blind") traces.get(test).blind.add(value);
          else if (test && kind === "child") traces.get(test).children.add(JSON.stringify(value));
          else throw new Error("trace " + name + " has a record before its test line: " + line);
        }
      }
      return { status: result.status === null ? 1 : result.status, traces, errors, stdout: result.stdout, stderr: result.stderr };
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }

  // What a traced run of the test proves it reads: the manifest paths of one test.
  // children "star": a command that is not node makes the test "*" (always selected).
  // children "listed": the repo paths such a command names, and the files a named shell script sources (sourcedBy),
  // are reads; the command itself is a "#child" line, so a later lane can see what is not traced.
  // A file under a folder the test lists adds nothing: any change in that folder selects the test already.
  function recorded(test, trace, root) {
    const paths = new Set([test, ...trace.reads]);
    if (children === "star") {
      if (trace.blind.size) paths.add("*");
    } else {
      for (const text of trace.children || []) {
        const { cmd, cwd, paths: named } = JSON.parse(text);
        if (!named.length && !cwd) continue;
        for (const one of named) {
          paths.add(one);
          for (const sourced of sourcedBy(one, root)) paths.add(sourced);
        }
        paths.add(NOTE + "child " + cmd + " " + (named.length ? named.join(" ") : "cwd"));
      }
    }
    const folders = [...paths].filter((one) => one.endsWith("/"));
    for (const one of [...paths]) if (one !== test && !one.startsWith(NOTE) && folders.some((folder) => one !== folder && one.startsWith(folder))) paths.delete(one);
    // A path git ignores (a test's own run file, such as .firebase-emulators.functions-suite.<pid>.json) is never in a
    // staged change or a push, so it can select nothing; listing it would only make the list differ on each run.
    const plain = [...paths].filter((one) => one !== test && one !== "*" && !one.startsWith(NOTE));
    if (plain.length) {
      const ignored = spawnSync("git", ["check-ignore", "--stdin", "-z"], { cwd: root, input: plain.join("\0") + "\0", encoding: "utf8" });
      if (ignored.status === 0) for (const one of ignored.stdout.split("\0")) paths.delete(one);
    }
    return paths;
  }

  // One line per finding. tests: the test files that ran. full: also compare the list of tests with the manifest.
  function findings(tests, run, manifestText, full, root) {
    const lines = run.errors.map((text) => label + ":DEPS_TRACER: the read tracer failed (" + text + "), so the inputs of the tests are unknown, at " + TRACER + ":1. Fix: repair the tracer for this node version, then run node " + SELF + " --check");
    let entries;
    try {
      entries = parseManifest(manifestText === null ? "" : manifestText);
    } catch (error) {
      return [...lines, label + ":DEPS_STALE: " + error.message + ", at " + MANIFEST + ":1. " + RECORD_FIX([])];
    }
    const stale = [];
    for (const test of tests) {
      const trace = run.traces.get(test);
      if (!trace || !trace.reads.has(test)) {
        lines.push(label + ":DEPS_UNTRACED: " + test + " ran without the read tracer (no record of the test file itself), so nobody knows what it reads, at " + test + ":1. Fix: run node " + SELF + " --check and read its output; a test must not clear NODE_OPTIONS.");
        continue;
      }
      const missing = [...recorded(test, trace, root)].filter((read) => !covered(entries.get(test) || new Set(), read)).sort();
      if (missing.length === 0) continue;
      stale.push(test);
      lines.push(label + ":DEPS_STALE: " + test + " reads " + missing.length + " path(s) that " + MANIFEST + " does not list for it (" + missing.slice(0, 3).join(", ") + (missing.length > 3 ? ", ..." : "") + "), so a change to them would not select this test, at " + MANIFEST + ":1.");
    }
    if (stale.length) lines.push(label + ":DEPS_STALE: " + RECORD_FIX(full ? [] : stale));
    if (full) lines.push(...goneLines(tests, entries));
    return lines;
  }

  function goneLines(tests, entries) {
    const gone = [...entries.keys()].filter((test) => !tests.includes(test)).sort();
    return gone.length ? [label + ":DEPS_STALE: " + MANIFEST + " names " + gone.length + " test file(s) that no longer exist (" + gone.slice(0, 3).join(", ") + "), at " + MANIFEST + ":1. " + RECORD_FIX([])] : [];
  }

  const readManifest = (root) => (fs.existsSync(path.join(root, MANIFEST)) ? fs.readFileSync(path.join(root, MANIFEST), "utf8") : null);

  // The list and the test files on disk name the same tests. No test runs.
  function current(root) {
    const tests = listTests(root);
    let entries;
    try {
      entries = parseManifest(readManifest(root) || "");
    } catch (error) {
      console.error(label + ":DEPS_STALE: " + error.message + ", at " + MANIFEST + ":1. " + RECORD_FIX([]));
      return 1;
    }
    const missing = tests.filter((test) => !entries.has(test));
    const lines = goneLines(tests, entries);
    if (GATE_ONLY) {
      try {
        const gone = [...parseGateOnly(readGateOnly(root)).keys()].filter((test) => !tests.includes(test));
        if (gone.length) lines.push(label + ":GATE_ONLY_STALE: " + GATE_ONLY + " names " + gone.join(", ") + ", which is no script test file, at " + GATE_ONLY + ":1. Fix: delete the line, or name the renamed test.");
      } catch (error) {
        lines.push(label + ":GATE_ONLY_STALE: " + error.message + ", at " + GATE_ONLY + ":1. Fix: write each line as <test><TAB><one-line reason>.");
      }
    }
    if (missing.length) lines.unshift(label + ":DEPS_STALE: " + missing.length + " test file(s) have no entry in " + MANIFEST + " (" + missing.slice(0, 3).join(", ") + (missing.length > 3 ? ", ..." : "") + "), so no change would select them, at " + MANIFEST + ":1. " + RECORD_FIX(missing));
    for (const line of lines) console.error(line);
    return lines.length ? 1 : 0;
  }

  function runAndCheck(tests, full, root, jobs = 0) {
    if (tests.length === 0) {
      console.error(label + ":NO_TESTS: no test file to run at " + config.testsAt + ":1. Fix: restore the test files.");
      return 1;
    }
    const run = runTraced(tests, root, "inherit", jobs);
    const lines = findings(tests, run, readManifest(root), full, root);
    for (const line of lines) console.error(line);
    if (run.status !== 0) console.error(label + ":TESTS_FAILED: " + config.failedWhat + " failed (listed above) at " + config.failedAt + ":1. Fix: run " + (full ? config.fullRunHint : config.runHint(tests)) + ", then fix each failing test.");
    return run.status !== 0 || lines.length ? 1 : 0;
  }

  function record(only, root) {
    const all = listTests(root);
    const tests = only.length ? only : all;
    const unknown = tests.filter((test) => !all.includes(test));
    if (unknown.length) {
      console.error(label + ":DEPS_RECORD: " + unknown.join(", ") + " is not " + config.recordWhat + ", from the top of the repo). Fix: name existing test files, or pass none to record every test.");
      return 2;
    }
    const started = Date.now();
    const run = runTraced(tests, root);
    for (const text of run.errors) console.error(label + ":DEPS_TRACER: " + text);
    const untraced = tests.filter((test) => !run.traces.get(test) || !run.traces.get(test).reads.has(test));
    if (run.errors.length || untraced.length) {
      console.error(label + ":DEPS_UNTRACED: no trace for " + (untraced.join(", ") || "some reads") + ", so nothing was written, at " + TRACER + ":1. Fix: repair the tracer, then record again.");
      return 1;
    }
    // A list that cannot be read (a half-merged one) is replaced: only a full record can do that.
    let entries = new Map();
    if (only.length) {
      try {
        entries = parseManifest(readManifest(root) || "");
      } catch (error) {
        console.error(label + ":DEPS_RECORD: " + error.message + ", so the lines of the other tests cannot be kept. Fix: node " + SELF + " --record && git add " + MANIFEST);
        return 1;
      }
    }
    for (const test of [...entries.keys()]) if (!all.includes(test)) entries.delete(test);
    for (const test of tests) entries.set(test, recorded(test, run.traces.get(test), root));
    fs.writeFileSync(path.join(root, MANIFEST), formatManifest(entries));
    const count = [...entries.values()].reduce((sum, paths) => sum + paths.size, 0);
    console.error(path.basename(SELF, ".js") + ": recorded " + tests.length + " test file(s) in " + Math.round((Date.now() - started) / 1000) + " s; " + MANIFEST + " now has " + entries.size + " tests and " + count + " lines" + (run.status === 0 ? "" : "; SOME TESTS FAILED (exit " + run.status + "), so a failing test may have stopped before it read everything"));
    return run.status === 0 ? 0 : 1;
  }

  function main(argv, root) {
    const [mode, ...rest] = argv;
    if (mode === "--select") {
      let plan;
      try {
        plan = selectOrFull(fs.readFileSync(0, "utf8").split("\0").filter(Boolean), root);
      } catch (error) {
        plan = { kind: "full", tests: [], reason: label + ": full set: selector error: " + String(error && error.message).split("\n")[0] };
      }
      console.error([plan.reason, ...deferredLines(plan)].join("\n"));
      console.log([plan.kind, ...(plan.kind === "some" || (plan.kind === "full" && GATE_ONLY) ? plan.tests : [])].join("\n"));
      return 0;
    }
    // --run --jobs <n> <test>...: at most n files at once.
    if (mode === "--run" && rest[0] === "--jobs" && /^[1-9][0-9]?$/.test(rest[1] || "") && rest.length > 2) return runAndCheck(rest.slice(2), false, root, Number(rest[1]));
    if (mode === "--run" && rest.length && rest[0] !== "--jobs") return runAndCheck(rest, false, root);
    if (mode === "--check" && rest.length === 0) return runAndCheck(listTests(root), true, root);
    if (mode === "--check" && rest[0] === "--jobs" && /^[1-9][0-9]?$/.test(rest[1] || "") && rest.length === 2) return runAndCheck(listTests(root), true, root, Number(rest[1]));
    if (mode === "--current" && rest.length === 0) return current(root);
    if (mode === "--record") return record(rest, root);
    console.error("usage: " + path.basename(SELF) + " --select | --run [--jobs <n>] <test>... | --check [--jobs <n>] | --current | --record [<test>...]");
    return 2;
  }

  return { select, selectOrFull, parseManifest, parseGateOnly, formatManifest, findings, recorded, runTraced, listTests, current, record, runAndCheck, main, MANIFEST, HARNESS, HARNESS_DIRS };
}

module.exports = { testDeps, affects, covered, sourcedBy, TRACER, LIB };
