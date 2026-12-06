"use strict";
// What changed-paths.test.js tells pinProblems about the walks from the git hooks and .claude/settings.json: the JUDGED
// entries of those seeds, and the answers for the sites the walk cannot read (the text of a "# run-checks: dynamic"
// line, which neither file can hold). A group names the repo file its sites run, or says why they run none. An answer
// or a JUDGED via that no walk uses fails, so this file follows the hooks.
const site = (file, lines, arg, paths = "none") => lines.map((line) => file + ":" + line + " " + (arg === "" || /\s/.test(arg) ? "'" + arg + "'" : arg) + " -> " + paths);

// pre-commit and pre-merge-commit run merge-gate.js --staged.
const MERGE_HOOK = [
  { re: /^scripts\/tools\//, why: "merge-gate.js loads diff-risk.js, whose text names scripts/tools as data (the TEST_SOURCES folder, the design gate row); diff-risk.js runs only git, and gate-runner.js runs the rows in the merge gate, not in the hook", via: ["scripts/verify/diff-risk.js#text"] },
  { re: /^scripts\/verify\/functions-test-deps\.js$/, why: "impact-manifest.js runs it with --select, which reads functions-test-deps.txt and runs no test", via: ["scripts/verify/lib/impact-manifest.js:67"], opaque: "its test runs belong to check 50, which judges them" },
];
const judged = { "scripts/build/git-hooks/pre-commit": MERGE_HOOK, "scripts/build/git-hooks/pre-merge-commit": MERGE_HOOK };

const answers = [
  // judge-tools.sh sets JUDGE_SCRIPTS to this tree's scripts/ or to a git archive of the base's scripts/: the same path.
  ...site("scripts/build/git-hooks/pre-commit", [39, 40], '"$JUDGE_SCRIPTS/review/review-receipt.sh"', "scripts/review/review-receipt.sh"),
  ...site("scripts/build/git-hooks/pre-merge-commit", [24, 25], '"$JUDGE_SCRIPTS/review/review-receipt.sh"', "scripts/review/review-receipt.sh"),
  ...site("scripts/build/git-hooks/pre-push", [346], '"$JUDGE_SCRIPTS/review/check-review-receipts.sh"', "scripts/review/check-review-receipts.sh"),
  ...site("scripts/build/git-hooks/judge-tools.sh", [23], "tar"),
  // The base's risk-tier.js, written to a temporary folder from git, and the fixed paths set in the caller.
  ...site("scripts/verify/merge-gate.js", [87], 'path.join(scratch, "risk-tier.js")', "scripts/verify/risk-tier.js"),
  ...site("scripts/review/lib/self-eligible.sh", [18], '"$dir/risk-tier.js"', "scripts/verify/risk-tier.js"),
  ...site("scripts/review/lib/self-eligible.sh", [67], '"$SPLIT_CHECK"', "scripts/verify/check-split-equivalence.js"),
  ...site("scripts/review/lib/self-eligible.sh", [78], '"$pinned"', "scripts/verify/check-pinned-test-values.js"),
  ...site("scripts/verify/lib/impact-manifest.js", [67], "tool", "scripts/verify/functions-test-deps.js"),
  // The values those sites read: a temporary folder, the caller's SPLIT_CHECK, a path the walk does not compute.
  ...site("scripts/verify/merge-gate.js", [84], 'fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-tier-"))'),
  ...site("scripts/review/lib/self-eligible.sh", [15], '"$(mktemp -d "${TMPDIR:-/tmp}/receipt-floor.XXXXXX")"'),
  ...site("scripts/review/lib/self-eligible.sh", [73], '"${SPLIT_CHECK%/*}/check-pinned-test-values.js"'),
  ...site("scripts/verify/lib/impact-manifest.js", [64], 'path.join(root, "scripts/verify/functions-test-deps.js")'),
  // clean_env re-runs its own caller ("$@") with a clean environment.
  ...site("scripts/build/lib/clean-env.sh", [100], '${kept[@]+"${kept[@]}"}'),
  ...site("scripts/build/lib/clean-env.sh", [52, 86], ""),
  // Programs that read or write data and run no repo file.
  ...site("scripts/build/lib/clean-env.sh", [55], "/usr/bin/getent"),
  ...site(".claude/hooks/axiom-routing-gate.sh", [24, 26, 27, 28, 29, 30, 48, 51, 75], "jq"),
  ...site(".claude/hooks/poteto-playbook-gate.sh", [23], "jq"),
  ...site("scripts/review/lib/report-store.sh", [104, 163, 165, 170, 173], "tar"),
  ...site("scripts/review/lib/report-store.sh", [185, 198], "cmp"),
  ...site("scripts/review/lib/report-rules.sh", [170], "od"),
  ...site("scripts/review/lib/report-rules.sh", [194], "sha256sum"),
  ...site("scripts/review/lib/receipt-field.sh", [108], "sha256sum"),
  ...site("scripts/review/lib/merge-shape.sh", [153], "awk"),
  ...site("scripts/review/lib/verify-report.sh", [15, 16], "eval"),
  // eval of the shell assignments an awk printed from git output or receipt fields (ANA_/AND_ flags, RFI_ values).
  ...site("scripts/review/lib/ancestry.sh", [52], "eval"),
  ...site("scripts/review/lib/receipt-field.sh", [105], "eval"),
  ...site("scripts/build/install-git-hooks.sh", [36], "chmod"),
  // A Set of node option names the agent-command policy refuses; no node runs there.
  ...["--require", "--import", "--loader", "--experimental-loader"].flatMap((flag) => [
    ...site("scripts/verify/agent-command-policy.js", [18], flag),
    ...site("scripts/verify/agent-command-base/agent-command-policy.js", [15], flag),
  ]),
  // The owner's own sync script in $HOME, outside the repo.
  ...site(".claude/settings.json", [93], '"$HOME/.claude/scripts/vault-sync.sh"'),
];

module.exports = { judged, answers };
