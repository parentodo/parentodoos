#!/usr/bin/env node
// VERIFY_ARCH_PARITY: scripts/verify/verify-arch.sh must check what the Xcode build checks.
// verify-arch.sh runs SwiftLint, the architecture checker, the symlink check and the iOS source scans as git-hook
// checks 10, 11, 14 and 15 (run-checks.sh --only), so this fails when check 10's SwiftLint flags differ from the
// "[Lint] SwiftLint" phase in project.yml, when verify-arch.sh no longer runs all four checks, or when check 11 runs the checker without building it first (a stale
// binary gave 38 false violations on 2026-11-17).
// Git hooks run it through scripts/verify/checks.d/30-verify-arch-parity.sh.
"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");

// Flags that change what is printed or which paths are named, not what is reported. "--" ends the flags.
const IGNORED_FLAGS = new Set(["--no-cache", "--quiet", "--force-exclude", "--"]);
const VERIFY_ARCH = "scripts/verify/verify-arch.sh";
const SWIFTLINT_CHECK = "scripts/verify/checks.d/10-swiftlint.sh";
const ARCHITECTURE_CHECK = "scripts/verify/checks.d/11-architecture.sh";
const ROUTED = ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans"];
const PROJECT_YML = "parentodo-ios/project.yml";

// The routed line's text alone passes under an "exit" above it or inside "if false", so verify-arch.sh also runs in a
// scratch copy (review r4 P3). Each command it calls there logs its argv and exits 0: the siblings and sourced files
// below, and the tools on PATH. REAL_TOOLS run for real. Any other command fails the probe, so it never passes silently.
const STUB = '#!/bin/sh\nprintf "%s\\n" "${0##*/} $*" >> "$PARITY_LOG"\n';
const STUBS = {
  "scripts/verify/run-checks.sh": STUB + 'exit "${PARITY_ROUTED_STATUS:-0}"\n',
  "scripts/verify/check-ds-catalog.sh": STUB,
  "scripts/build/build-paths.sh": STUB + 'echo "$PARITY_DIR/derived-data"\n',
  "scripts/build/lib/input-digest.sh": "input_digest() { cat >/dev/null; }\n",
  "bin/swift": STUB,
  "bin/xcode-select": STUB,
  "bin/node": STUB,
};
const REAL_TOOLS = ["dirname", "find", "sort", "tail", "mkdir", "uname"];
// bash's own line for a missing command, the same in bash 3.2 (macOS /bin/bash) and 5.
const UNSTUBBED = /^.*: line \d+: (.*): (?:command not found|No such file or directory)$/gm;

function lineOf(text, index) {
  return text.slice(0, index).split("\n").length;
}

/** Each SwiftLint invocation as { flags, line }; flags are "--strict", "--config .swiftlint.yml". */
function swiftlintCalls(text) {
  const joined = text.replace(/\\\n\s*/g, " ");
  const calls = [];
  for (const match of joined.matchAll(/\bswiftlint\s+((?:lint\s+)?--[^|;&\n]*)/g)) {
    const tokens = match[1].trim().split(/\s+/);
    const flags = [];
    for (let i = 0; i < tokens.length; i += 1) {
      if (!tokens[i].startsWith("--") || IGNORED_FLAGS.has(tokens[i])) continue;
      const takesValue = tokens[i] === "--config" || tokens[i] === "--baseline";
      flags.push(takesValue ? `${tokens[i]} ${tokens[i + 1]}` : tokens[i]);
      if (takesValue) i += 1;
    }
    const raw = text.indexOf(match[0].split(/\s+/).slice(0, 2).join(" "));
    calls.push({ flags: flags.sort(), line: raw >= 0 ? lineOf(text, raw) : 1 });
  }
  return calls;
}

// Runs verify-arch.sh (its text) with every call stubbed; routedStatus is what the run-checks.sh stub exits with, and
// mergeGate sets MERGE_GATE=true as the merge gate does for every row.
function probe(verifyArch, routedStatus, mergeGate) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "verify-arch-parity-"));
  try {
    for (const [rel, text] of Object.entries({ ...STUBS, [VERIFY_ARCH]: verifyArch })) {
      fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
      fs.writeFileSync(path.join(dir, rel), text, { mode: 0o755 });
    }
    fs.mkdirSync(path.join(dir, "parentodo-ios"));
    for (const tool of REAL_TOOLS) {
      const found = spawnSync("sh", ["-c", 'command -v "$1"', "sh", tool], { encoding: "utf8" }).stdout.trim();
      if (found) fs.symlinkSync(found, path.join(dir, "bin", tool));
    }
    const log = path.join(dir, "calls.log");
    fs.writeFileSync(log, "");
    const env = { PATH: path.join(dir, "bin"), HOME: dir, TMPDIR: dir, PARITY_LOG: log, PARITY_DIR: dir, PARITY_ROUTED_STATUS: String(routedStatus), ...(mergeGate ? { MERGE_GATE: "true" } : {}) };
    const bash = spawnSync("sh", ["-c", "command -v bash"], { encoding: "utf8" }).stdout.trim() || "bash";
    const run = spawnSync(bash, [path.join(dir, VERIFY_ARCH)], { cwd: dir, env, encoding: "utf8" });
    return { status: run.status, stderr: run.stderr || "", calls: fs.readFileSync(log, "utf8").split("\n").filter(Boolean) };
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function routedRunProblems(verifyArch, line) {
  const at = `at ${VERIFY_ARCH}:${line}`;
  for (const mergeGate of [false, true]) {
    const how = mergeGate ? " with MERGE_GATE=true, as the merge gate runs it" : "";
    const passing = probe(verifyArch, 0, mergeGate);
    const unstubbed = [...passing.stderr.matchAll(UNSTUBBED)].map((m) => m[1]);
    if (unstubbed.length) {
      return [`VERIFY_ARCH_PARITY: verify-arch.sh calls ${unstubbed.join(", ")}, which the parity probe does not stub, so it cannot tell whether the run-checks.sh line runs, ${at}. Fix: add a stub to STUBS (or a tool to REAL_TOOLS) in scripts/verify/check-verify-arch-parity.js.`];
    }
    const reached = passing.calls.some((call) => {
      const m = /^run-checks\.sh --all --only (\S+)$/.exec(call);
      return m && ROUTED.every((id) => m[1].split(",").includes(id));
    });
    if (!reached) {
      return [`VERIFY_ARCH_PARITY: verify-arch.sh has the run-checks.sh line, but a run of it with every command stubbed never calls run-checks.sh --all --only ${ROUTED.join(",")}${how} (an exit, a false condition or a return comes first), so the merge gate would skip those checks, ${at}. Fix: run that line at the top level of verify-arch.sh, on every path.`];
    }
    if (passing.status !== 0) {
      return [`VERIFY_ARCH_PARITY: verify-arch.sh exits ${passing.status} when every command it calls passes${how}, so the probe cannot tell whether a failing run-checks.sh fails it, ${at}. Fix: end verify-arch.sh with exit "$status".`];
    }
    if (probe(verifyArch, 1, mergeGate).status === 0) {
      return [`VERIFY_ARCH_PARITY: verify-arch.sh exits 0 when its run-checks.sh call fails${how}, so the merge gate would pass with checks ${ROUTED.join(", ")} failing, ${at}. Fix: keep "|| status=1" on that line and end with exit "$status".`];
    }
  }
  return [];
}

function check(projectYml, verifyArch, swiftlintCheck, architectureCheck) {
  const problems = [];
  const build = swiftlintCalls(projectYml);
  const local = swiftlintCalls(swiftlintCheck);
  if (build.length !== 1) {
    problems.push(`VERIFY_ARCH_PARITY: expected one SwiftLint call in the Xcode build phase, found ${build.length}, at ${PROJECT_YML}:1. Fix: keep exactly one "swiftlint lint ..." line in the "[Lint] SwiftLint" phase.`);
    return problems;
  }
  const want = build[0].flags.join(" ");
  for (const call of local.length ? local : [{ flags: [], line: 1 }]) {
    if (call.flags.join(" ") !== want) {
      problems.push(`VERIFY_ARCH_PARITY: check 10 runs SwiftLint with "${call.flags.join(" ")}" but the Xcode build uses "${want}", at ${SWIFTLINT_CHECK}:${call.line}. Fix: give its "swiftlint lint" call the flags ${want} so a local pass means the build passes.`);
    }
  }

  // The whole line, so a commented-out call, an echo of it, or a call whose failure is ignored ("|| true") does not count.
  const routed = /^"\$SCRIPT_DIR\/run-checks\.sh" --all --only (\S+) \|\| status=1$/m.exec(verifyArch);
  const missing = ROUTED.filter((id) => !(routed && routed[1].split(",").includes(id)));
  if (missing.length) {
    const names = missing.length > 1 ? `${missing.slice(0, -1).join(", ")} and ${missing.at(-1)}` : missing[0];
    problems.push(`VERIFY_ARCH_PARITY: verify-arch.sh does not run ${names} through run-checks.sh, so the merge gate would skip what ${missing.length > 1 ? "they check" : "it checks"}, at ${VERIFY_ARCH}:1. Fix: keep the line "$SCRIPT_DIR/run-checks.sh" --all --only ${ROUTED.join(",")} || status=1 in verify-arch.sh.`);
  } else {
    problems.push(...routedRunProblems(verifyArch, lineOf(verifyArch, routed.index)));
  }

  const run = architectureCheck.search(/"\$binary" parentodo-ios\/Parentodo\/Sources/);
  const buildStep = architectureCheck.search(/swift build[^\n]*--product architecture-check/);
  if (run < 0) {
    problems.push(`VERIFY_ARCH_PARITY: cannot find the architecture-check call in check 11, so a stale checker would go unseen, at ${ARCHITECTURE_CHECK}:1. Fix: run the checker as "$binary" parentodo-ios/Parentodo/Sources after its "swift build ... --product architecture-check" line, or update the pattern in scripts/verify/check-verify-arch-parity.js in the same commit.`);
  } else if (buildStep < 0 || buildStep > run) {
    problems.push(`VERIFY_ARCH_PARITY: check 11 runs the architecture checker without building it first, so an old binary can report old rules, at ${ARCHITECTURE_CHECK}:${lineOf(architectureCheck, run)}. Fix: build it with "swift build -c release --package-path $package ... --product architecture-check" before that line when the binary for this version of the rules is missing.`);
  }
  return problems;
}

function main() {
  const root = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
  const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
  const problems = check(read(PROJECT_YML), read(VERIFY_ARCH), read(SWIFTLINT_CHECK), read(ARCHITECTURE_CHECK));
  for (const problem of problems) console.log(problem);
  process.exit(problems.length ? 1 : 0);
}

if (require.main === module) main();

module.exports = { swiftlintCalls, check };
