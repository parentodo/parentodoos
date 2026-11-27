"use strict";
// The red table: for every check in scripts/verify/checks.d, the input that must turn it red. A check written and
// tested only on passing input can go green for ever without judging anything; this table is what makes each one
// fail once, in checks-red-fixtures.test.js (the whole table, in preflight's script tests) and in check 65 (at commit
// time, the delegated rows a staged file can change).
// One row per checks.d file, keyed by its file name. The keys are compared with the folder (parity), so a check with
// no row and a row with no check both fail by name. A new check is one new row.
//   local(red, ...more)   the check runs directly on a lane clone (PARENTODO_CHECK_ROOT), green before the breaks and
//                         red after. One red:
//     id        the finding ID the red line starts with
//     breaks    data, applied in order, then staged with git add -A:
//                 { copy: <file under scripts/verify/fixtures>, to: <repo path> }
//                 { edit: <repo path>, find, replace }    find must occur exactly once, so a stale break fails
//                 { remove: <repo path> }
//                 { write: <new repo path>, text, mode }   the path must not exist yet
//                 { link: <new repo path>, target }        a symlink
//     says      text only this break makes the check print, on the red line
//     at        the repo path the red line names after " at " (default: the target of the first break)
//     cites     more texts the output must hold, for a check whose red line points at lines above it
//     args      what the check gets after the breaks (default --staged)
//     control   what it gets before them (default --all); this run must pass and must not record a skip
//     given     breaks applied and staged before the control, when only a staged change makes the check judge
//   delegated({ file, name, why })   the red case is the test <name> of the script test <file>; lib/red-proof.js
//                         proves it by running that test, then again with the check ended before it judges
const fs = require("node:fs");
const path = require("node:path");

const local = (...reds) => ({ kind: "local", reds: reds.map((red) => ({ args: ["--staged"], control: ["--all"], ...red })) });
const delegated = ({ file, name, why }) => ({ kind: "delegated", file, name, why });

const SOURCES = "parentodo-ios/Parentodo/Sources/";
const ARCH_BASELINE = "scripts/verify/arch-ratchet-baseline.json";
const TOOLS = "scripts/tools/";
const CHECKS = "scripts/verify/checks.d/";
const GREEN_OK_COUNTS = "scripts/verify/green-ok-counts.json";

// A break whose text a check of this folder would refuse in this file too (a banned word, a tight bound, a simulator
// pick) is a file under scripts/verify/fixtures/red-fixtures, which those checks do not read.
const RED = {
  "10-swiftlint.sh": local({
    id: "SWIFTLINT",
    breaks: [{ write: SOURCES + "Models/RedFixtureLongLine.swift", text: `let redFixtureLongLine = "${"x".repeat(140)}"\n` }],
    says: "Line Length Violation",
  }),
  // 11 (and 32, which runs it) prints the checker's error lines and then one ARCH line that points at them ("at the
  // file:line of each [ARCH:...] error above"), so "at" is that wording and cites holds the error line of the break.
  "11-architecture.sh": local({
    id: "ARCH",
    breaks: [{ write: SOURCES + "Models/RedFixtureNow.swift", text: "import Foundation\n\nfunc redFixtureNow() -> Date { Date() }\n" }],
    at: "the file",
    says: "break an architecture rule",
    cites: [SOURCES + "Models/RedFixtureNow.swift:3:32: error: [ARCH:NO_RAW_NOW]"],
  }),
  "12-project-yml.sh": local({
    id: "PROJECT-YML",
    breaks: [{ edit: "parentodo-ios/project.yml", find: "\noptions:\n", replace: "\noptions:\n  bundleIdPrefix: com.parentodo\n" }],
    says: "bundleIdPrefix makes the bundle id depend on a default",
  }),
  "13-doc-source-paths.sh": local({
    id: "DOC-PATH",
    breaks: [{ write: "docs/red-fixture-doc-path.md", text: `See ${SOURCES}RedFixture/NoSuchFile.swift.\n` }],
    says: "RedFixture/NoSuchFile.swift",
  }),
  "14-doc-line-cites.sh": local({
    id: "DOC_LINE_EOF",
    breaks: [{ write: "docs/red-fixture-cite.md", text: "See scripts/verify/run-checks.sh:99999.\n" }],
    says: "cites scripts/verify/run-checks.sh:99999",
  }),
  "14-symlinks.sh": local({
    id: "SYMLINK",
    breaks: [{ link: "docs/red-fixture-link.md", target: "INDEX.md" }],
    says: "docs/red-fixture-link.md",
  }),
  "20-shell-pipefail.sh": local({
    id: "SHELL-PIPEFAIL",
    breaks: [{ write: TOOLS + "red-fixture-pipe.sh", text: "#!/bin/bash\nset -eu\nls | wc -l\n", mode: 0o755 }],
    says: "pipes commands without pipefail",
  }),
  "21-modularity.sh": local({
    id: "MODULARITY",
    breaks: [{ write: TOOLS + "red-fixture-long.sh", text: "#!/bin/bash\n" + "true\n".repeat(520) }],
    says: "has 521 lines, over the 500-line budget",
  }),
  // 22: the two scripts as they were at 99c7fa85, before the lane fixed them, and a count no marker stands behind.
  "22-green-paths.sh": local(
    {
      id: "GREEN-PATH",
      breaks: [{ copy: "green-paths/80-commit-subject-99c7fa85.sh.fixture", to: CHECKS + "80-commit-subject.sh" }],
      says: '"exit 0" ends the check before its last statement',
    },
    {
      id: "SWALLOWED-RESULT",
      breaks: [{ copy: "green-paths/12-project-yml-99c7fa85.sh.fixture", to: CHECKS + "12-project-yml.sh" }],
      says: '"|| true" throws away the exit of grep',
    },
    {
      id: "GREEN-PATH",
      breaks: [{ edit: GREEN_OK_COUNTS, find: '"scripts/verify/checks.d/80-commit-subject.sh": {\n        "count": 1', replace: '"scripts/verify/checks.d/80-commit-subject.sh": {\n        "count": 2' }],
      says: 'has 1 "# green-ok" on a GREEN-PATH hit and scripts/verify/green-ok-counts.json says 2',
    },
  ),
  "30-verify-arch-parity.sh": local({
    id: "VERIFY_ARCH_PARITY",
    breaks: [{ edit: "scripts/verify/verify-arch.sh", find: "--all --only 10-swiftlint,11-architecture || status=1", replace: "--all --only 11-architecture || status=1" }],
    says: "does not run 10-swiftlint through run-checks.sh",
  }),
  "31-arch-ratchet-raise.sh": local({
    id: "ARCH_RATCHET_RAISED",
    breaks: [{ edit: ARCH_BASELINE, find: '"CONCURRENCY_ESCAPE_HATCH": {\n      "App/BackgroundTaskRegistrar.swift": {\n        "count": 1,', replace: '"CONCURRENCY_ESCAPE_HATCH": {\n      "App/BackgroundTaskRegistrar.swift": {\n        "count": 2,' }],
    says: "raises App/BackgroundTaskRegistrar.swift from 1 to 2",
  }),
  // 32 --all always passes (11 --all judges the tree), so its control is a staged baseline edit that changes no count.
  "32-arch-baseline-sites.sh": local({
    id: "ARCH",
    control: ["--staged"],
    given: [{ edit: ARCH_BASELINE, find: '"reason": "UncheckedSendableBox carries the BGTask', replace: '"reason": "The UncheckedSendableBox carries the BGTask' }],
    breaks: [{ edit: ARCH_BASELINE, find: '"NO_RAW_NOW": {\n      "App/BackgroundTaskRegistrar.swift": {\n        "count": 1,', replace: '"NO_RAW_NOW": {\n      "App/BackgroundTaskRegistrar.swift": {\n        "count": 2,' }],
    at: "the file",
    says: "break an architecture rule",
    cites: ["arch-ratchet-baseline.json:1:1: error: [ARCH:ARCH_RATCHET_STALE] App/BackgroundTaskRegistrar.swift now has 1 [ARCH:NO_RAW_NOW] sites but the baseline says 2"],
  }),
  "40-formal-sync.sh": local(
    {
      id: "FORMAL_SYNC",
      breaks: [{ edit: SOURCES + "App/RescheduleCoordinator+Scheduling.swift", find: "import Foundation\n", replace: "import Foundation\n// An edit with no re-sync of the model.\n" }],
      at: ".agents/skills/formal-scheduler/coverage.txt",
      says: "is covered by the formal-scheduler formal model but the model was not re-synced in this commit (1 covered file(s) staged)",
    },
    {
      id: "FORMAL_SYNC",
      breaks: [{ remove: SOURCES + "App/RescheduleCoordinator+Scheduling.swift" }],
      at: ".agents/skills/formal-scheduler/coverage.txt",
      says: "(1 covered file(s) staged, 1 of them deleted)",
    },
  ),
  "41-tokens.sh": local({
    id: "TOKENS",
    breaks: [{ edit: SOURCES + "DesignSystem/Tokens/DSFont.swift", find: "// Auto-generated from DTCG tokens. Do not edit.\nimport SwiftUI\n", replace: "// Auto-generated from DTCG tokens. Do not edit.\n// Edited by hand.\nimport SwiftUI\n" }],
    says: "does not match tokens/tokens.json",
  }),
  "42-glossary.sh": local({
    id: "GLOSSARY",
    breaks: [{ copy: "red-fixtures/glossary-banned-word.js.fixture", to: TOOLS + "red-fixture-glossary.js" }],
    says: "is a banned domain word",
  }),
  "43-formal-model.sh": delegated({
    file: "scripts/verify/check-formal-model.test.js",
    name: "main exits 1 on a refusal and 0 on a skip, and the hook wrapper runs the same script on the tree under check",
    why: "a stale trace needs TLC and java, which that test replaces with a stub",
  }),
  "45-project-config.sh": local({
    id: "CONFIG:SWIFT6_REQUIRED",
    breaks: [{ write: "parentodo-ios/project-red-fixture.yml", text: 'settings:\n  SWIFT_VERSION: "5.0"\n' }],
    says: "SWIFT_VERSION is 5.0",
  }),
  "46-swiftlint-ratchet.sh": local({
    id: "SWIFTLINT_RATCHET",
    breaks: [{ write: SOURCES + "Views/RedFixtureView.swift", text: 'import SwiftUI\n\nstruct RedFixtureView: View {\n    var body: some View {\n        Text("x").padding(72)\n    }\n}\n' }],
    says: "no_magic_number_in_view has a new site",
  }),
  "50-functions-tests.sh": delegated({
    file: "scripts/verify/hook-checks.test.js",
    name: "50-functions-tests names the network when npm ci fails, and a failing test when the tests fail",
    why: "a failing functions test needs installed dependencies, which that test's sandbox stubs",
  }),
  "51-functions-static.sh": local({
    id: "FUNCTIONS:SYNTAX",
    breaks: [{ write: "functions/tools/red-fixture-syntax.js", text: "const broken = ;\n" }],
    says: "Unexpected token",
  }),
  "52-require-exports.sh": local({
    id: "REQUIRE:MISSING_EXPORT",
    breaks: [{ write: TOOLS + "red-fixture-require.js", text: 'const { noSuchExport } = require("../verify/lib/select");\nmodule.exports = { noSuchExport };\n' }],
    says: "noSuchExport is taken from scripts/verify/lib/select.js",
  }),
  "55-repo-guards.sh": local({
    id: "FN_OTEL_PIN",
    breaks: [{ edit: "functions/package.json", find: '"@opentelemetry/api": "1.9.0"', replace: '"@opentelemetry/api": "^1.9.0"' }],
    says: "@opentelemetry/api is '^1.9.0', not exact 1.9.0",
  }),
  "60-test-no-skip.sh": local({
    id: "TEST_NO_SKIP",
    breaks: [{ write: TOOLS + "red-fixture-skip.test.js", text: 'const test = require("node:test");\ntest.skip("never runs", () => {});\n' }],
    says: "a test is switched off",
  }),
  // 61, TEST_LINE_SCAN: SignOutCallSiteTests as it was at 8756773e, which counted the lines that held a call.
  "61-test-hygiene.sh": local(
    {
      id: "TEST_NO_SLEEP",
      breaks: [{ write: "parentodo-ios/ParentodoTests/RedFixtureSleepTests.swift", text: "import Testing\n\n@Test func redFixtureSleeps() async throws {\n    try await Task.sleep(for: .seconds(1))\n}\n" }],
      says: "a test waits a fixed amount of wall time",
    },
    {
      id: "TEST_LINE_SCAN",
      breaks: [{ copy: "test-hygiene/SignOutCallSiteTests-8756773e.swift.fixture", to: "parentodo-ios/ParentodoTests/RedFixtureLineScanTests.swift" }],
      says: "splits it into lines and tests each line for text",
    },
  ),
  "62-pinned-test-values.sh": local({
    id: "TEST_PINNED_VALUE",
    breaks: [{ edit: "parentodo-ios/ParentodoTests/DSMetricTests.swift", find: "#expect(DSControlHeight.fieldMultiline == 152)", replace: "#expect(DSControlHeight.fieldMultiline == 153)" }],
    says: "152 -> 153",
  }),
  "63-test-renames.sh": local({
    id: "TEST_RENAME",
    breaks: [{ remove: "scripts/verify/check-skill-links.test.js" }],
    says: "test 'js: fails on a copied folder and on a dangling link' is in HEAD but gone from the staged change",
  }),
  "64-tight-bounds.sh": local({
    id: "TIGHT_BOUND",
    breaks: [{ copy: "red-fixtures/tight-bound.test.js.fixture", to: TOOLS + "red-fixture-bound.test.js" }],
    says: "is 1 s, below the floor of 5 min",
  }),
  // 65 itself: a check with no row, and the commit-time proof on a delegated row whose red test was renamed away.
  "65-red-fixtures.sh": local(
    {
      id: "RED-FIXTURE",
      args: ["--all"],
      breaks: [{ write: "scripts/verify/checks.d/99-red-fixture-unproven.sh", text: "#!/usr/bin/env bash\n# run-checks: tree\nexit 0\n", mode: 0o755 }],
      says: "99-red-fixture-unproven.sh has no red entry",
    },
    {
      id: "RED-FIXTURE",
      breaks: [{ edit: "scripts/verify/hook-checks.test.js", find: 'test("50-functions-tests names the network when npm ci fails, and a failing test when the tests fail"', replace: 'test("50-functions-tests names the network when npm ci fails"' }],
      says: 'no test named "50-functions-tests names the network when npm ci fails, and a failing test when the tests fail" ran',
    },
  ),
  // 70, 72 and 73: the files 531a63e8 committed (scripts/verify/fixtures/agentguard).
  "70-skill-references.sh": local({
    id: "SKILL-REFS",
    breaks: [{ copy: "agentguard/verify-custom-todo-SKILL-531a63e8.md.fixture", to: ".agents/skills/verify-custom-todo/SKILL.md" }],
    says: "the UDID AAD7F7FD-176E-43CC-B4-E95740162DFB is malformed",
  }),
  "71-skill-links.sh": local({
    id: "SKILLS-LINKED",
    breaks: [{ remove: ".claude/skills/local-dev" }],
    says: ".agents/skills/local-dev is not linked in .claude/skills",
  }),
  "72-claude-settings.sh": local({
    id: "CLAUDE-SETTINGS",
    breaks: [{ copy: "agentguard/settings-531a63e8.json.fixture", to: ".claude/settings.json" }],
    says: "pre-approves a git write",
  }),
  "73-raw-xcodebuild.sh": local({
    id: "RAW-XCODEBUILD",
    breaks: [{ copy: "agentguard/verify-onboarding-SKILL-531a63e8.md.fixture", to: ".agents/skills/verify-onboarding/SKILL.md" }],
    says: "runs raw xcodebuild 1 time(s), baseline 0",
  }),
  "74-merge-gate.sh": delegated({
    file: "scripts/verify/merge-gate.test.js",
    name: "a pushed unstamped logic merge fails run-checks.sh --commit, the pre-push path, in its detached snapshot",
    why: "the check judges a merge commit pushed to dev/build, which needs a second repo and the push variables",
  }),
  "75-simulator-guard.sh": local({
    id: "SIMULATOR-GUARD",
    breaks: [{ copy: "red-fixtures/simulator-pick.sh.fixture", to: TOOLS + "red-fixture-sim.sh" }],
    says: "picks a simulator without the M4 guard",
  }),
  // 80 judges a message, not the tree: the break is the message file, and the control is a message that passes.
  "80-commit-subject.sh": local({
    id: "COMMIT-MSG",
    args: ["--commit-msg", "COMMIT_EDITMSG"],
    control: ["--commit-msg", "scripts/verify/fixtures/red-fixtures/commit-msg-good.fixture"],
    breaks: [{ write: "COMMIT_EDITMSG", text: "Fixed the thing\n" }],
    says: 'the first line "Fixed the thing" is not in the form',
  }),
};

const CHECK_NAME = /^\d\d-[a-z0-9-]+\.sh$/;
const TABLE = "scripts/verify/red-fixtures.js";

// The folder and the table name the same checks. Returns one { at, problem, fix } per difference.
function parity(root, table = RED) {
  const dir = path.join(root, "scripts/verify/checks.d");
  const checks = fs.existsSync(dir) ? fs.readdirSync(dir).filter((name) => CHECK_NAME.test(name)).sort() : [];
  const problems = [];
  if (checks.length === 0) problems.push({ at: "scripts/verify/checks.d", problem: "scripts/verify/checks.d holds no check, so no red entry can be compared", fix: "restore the checks with git checkout dev/build -- scripts/verify/checks.d" });
  for (const check of checks) {
    if (!Object.hasOwn(table, check)) problems.push({ at: "scripts/verify/checks.d/" + check, problem: `${check} has no red entry, so nothing shows that it can fail`, fix: `add a row for ${check} to RED in ${TABLE}: local(...) with a break that turns it red, or delegated(...) naming the test that fails when the check ends before it judges` });
  }
  for (const key of Object.keys(table)) {
    if (!checks.includes(key)) problems.push({ at: TABLE, problem: `the red entry ${key} names no check in scripts/verify/checks.d`, fix: `delete the row ${key} from RED in ${TABLE}, or restore scripts/verify/checks.d/${key}` });
  }
  return problems;
}

// The repo paths a break edits, removes or overwrites. A change to one of them can make that break stale, so the
// script-test stamp of preflight reads this list (script_tests_digest_inputs in preflight/checks-scripts.sh).
function brokenPaths(table = RED) {
  const steps = Object.values(table).flatMap((entry) => (entry.reds || []).flatMap((red) => [...(red.given || []), ...red.breaks]));
  return [...new Set(steps.map((step) => step.edit || step.remove || step.to).filter(Boolean))].sort();
}

if (require.main === module) {
  if (process.argv.length !== 3 || process.argv[2] !== "--broken-paths") {
    process.stderr.write("usage: red-fixtures.js --broken-paths\n");
    process.exitCode = 2;
  } else {
    for (const one of brokenPaths()) console.log(one);
  }
}

module.exports = { RED, local, delegated, parity, brokenPaths };
