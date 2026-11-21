#!/usr/bin/env node
// VERIFY_ARCH_PARITY: scripts/verify/verify-arch.sh must check what the Xcode build checks.
// Fails when its SwiftLint flags differ from the "[Lint] SwiftLint" phase in project.yml, or
// when it runs the architecture checker without building it first (a stale binary).
// Git hooks run it through scripts/verify/checks.d/30-verify-arch-parity.sh.
"use strict";

const fs = require("fs");
const path = require("path");

const IGNORED_FLAGS = new Set(["--no-cache", "--quiet"]);
const VERIFY_ARCH = "scripts/verify/verify-arch.sh";
const PROJECT_YML = "parentodo-ios/project.yml";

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

function check(projectYml, verifyArch) {
  const problems = [];
  const build = swiftlintCalls(projectYml);
  const local = swiftlintCalls(verifyArch);
  if (build.length !== 1) {
    problems.push(`VERIFY_ARCH_PARITY: expected one SwiftLint call in the Xcode build phase, found ${build.length}, at ${PROJECT_YML}:1. Fix: keep exactly one "swiftlint lint ..." line in the "[Lint] SwiftLint" phase.`);
    return problems;
  }
  const want = build[0].flags.join(" ");
  for (const call of local.length ? local : [{ flags: [], line: 1 }]) {
    if (call.flags.join(" ") !== want) {
      problems.push(`VERIFY_ARCH_PARITY: verify-arch.sh runs SwiftLint with "${call.flags.join(" ")}" but the Xcode build uses "${want}", at ${VERIFY_ARCH}:${call.line}. Fix: use "swiftlint lint ${want} --no-cache Parentodo/Sources" so a local pass means the build passes.`);
    }
  }

  const run = verifyArch.search(/release\/architecture-check"? Parentodo\/Sources/);
  const buildStep = verifyArch.search(/swift build[^\n]*--product architecture-check/);
  if (run < 0) {
    problems.push(`VERIFY_ARCH_PARITY: cannot find the architecture-check call, so a stale checker would go unseen, at ${VERIFY_ARCH}:1. Fix: run the checker as "$scratch/release/architecture-check" Parentodo/Sources right after its "swift build ... --product architecture-check" line, or update the pattern in scripts/verify/check-verify-arch-parity.js in the same commit.`);
  } else if (buildStep < 0 || buildStep > run) {
    problems.push(`VERIFY_ARCH_PARITY: verify-arch.sh runs the architecture checker without building it first, so an old binary can report old rules, at ${VERIFY_ARCH}:${lineOf(verifyArch, run)}. Fix: run "swift build -c release --package-path ArchitectureRules --product architecture-check" on the line before.`);
  }
  return problems;
}

function main() {
  const root = process.env.PARENTODO_CHECK_ROOT || path.resolve(__dirname, "../..");
  const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
  const problems = check(read(PROJECT_YML), read(VERIFY_ARCH));
  for (const problem of problems) console.log(problem);
  process.exit(problems.length ? 1 : 0);
}

if (require.main === module) main();

module.exports = { swiftlintCalls, check };
