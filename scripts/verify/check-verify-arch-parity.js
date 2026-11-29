#!/usr/bin/env node
// VERIFY_ARCH_PARITY: scripts/verify/verify-arch.sh must check what the Xcode build checks.
// verify-arch.sh runs SwiftLint and the architecture checker as git-hook checks 10 and 11 (run-checks.sh --only), so
// this fails when check 10's SwiftLint flags differ from the "[Lint] SwiftLint" phase in project.yml, when
// verify-arch.sh no longer runs both checks, when verify-arch.sh or check 11 --staged stops calling the shared rule tests
// (scripts/verify/arch-rule-tests.sh), or when check 11 runs the checker without building it first (a stale
// binary gave 38 false violations on 2026-11-17).
// Git hooks run it through scripts/verify/checks.d/30-verify-arch-parity.sh.
"use strict";

const fs = require("fs");
const path = require("path");

// Flags that change what is printed or which paths are named, not what is reported. "--" ends the flags.
const IGNORED_FLAGS = new Set(["--no-cache", "--quiet", "--force-exclude", "--"]);
const VERIFY_ARCH = "scripts/verify/verify-arch.sh";
const SWIFTLINT_CHECK = "scripts/verify/checks.d/10-swiftlint.sh";
const ARCHITECTURE_CHECK = "scripts/verify/checks.d/11-architecture.sh";
const ROUTED = ["10-swiftlint", "11-architecture"];
const PROJECT_YML = "parentodo-ios/project.yml";
const RULE_TESTS = "scripts/verify/arch-rule-tests.sh";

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
    problems.push(`VERIFY_ARCH_PARITY: verify-arch.sh does not run ${missing.join(" and ")} through run-checks.sh, so the merge gate would skip what ${missing.length > 1 ? "they check" : "it checks"}, at ${VERIFY_ARCH}:1. Fix: keep the line "$SCRIPT_DIR/run-checks.sh" --all --only ${ROUTED.join(",")} || status=1 in verify-arch.sh.`);
  }

  if (!/^"\$SCRIPT_DIR\/arch-rule-tests\.sh" \|\| status=1$/m.test(verifyArch)) {
    problems.push(`VERIFY_ARCH_PARITY: verify-arch.sh does not run the architecture rule tests, so a broken rule would pass the merge gate, at ${VERIFY_ARCH}:1. Fix: keep the line "$SCRIPT_DIR/arch-rule-tests.sh" || status=1 in verify-arch.sh.`);
  }
  if (!/^ {2}output="\$\(ARCH_TESTS_SCRATCH_PATH="[^"]*" scripts\/verify\/arch-rule-tests\.sh 2>&1\)" \|\| status=\$\?$/m.test(architectureCheck)) {
    problems.push(`VERIFY_ARCH_PARITY: check 11 --staged does not run ${RULE_TESTS}, so a staged rule change is not judged by its tests, at ${ARCHITECTURE_CHECK}:1. Fix: run it after the checker passes when a file under parentodo-ios/ArchitectureRules is staged, as output="$(ARCH_TESTS_SCRATCH_PATH=... ${RULE_TESTS} 2>&1)" || status=$?.`);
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
