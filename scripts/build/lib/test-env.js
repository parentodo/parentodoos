// The environment of every child a script test starts. A test is sealed from the caller's skip and cache switches:
// a gate run with PARENTODO_RENDER_NO_SKIP=1 once reached the local-build.sh children of local-build.test.js, and its
// render-stamp cases saw "render suites run: --no-skip" (2026-11-24). A case that wants a switch sets it in extra.
// Machine and slot context (simulator, ports, lease and config folders, the checked root and ratchet base) passes
// through: only these switches go.
const os = require("node:os");
const path = require("node:path");

const SEALED = [
  // A nested node --test with it skips its files and exits 0.
  "NODE_TEST_CONTEXT",
  // An inherited lease: build-slot.sh treats it as its own and stops acquiring.
  "BUILD_SLOT",
  // check-formal-model.js and gen-cfgs.js compare against it instead of the merge base with dev/build (review r9b F1).
  "FORMAL_POLICY_BASE",
  // The full merge gate's local-build row sets it (diff-risk.js FULL_LOCAL_BUILD_ROW), and that row's preflight runs the
  // script tests: a fixture's unit pass would get the longer limit and TEST_RUNNER_FSCHED_GRAPH_SHARDS=all.
  "FSCHED_GRAPH_SHARDS",
  "PARENTODO_AUDIT_ATTEMPTS",
  // The autopilot loop's state folder and HOLD file: a test child that inherited either would read or honour the
  // caller's loop instead of its fixture.
  "PARENTODO_AUTOPILOT_DIR",
  "PARENTODO_AUTOPILOT_HOLD",
  // The autopilot loop's target repo, order, claim ttl and hold: a caller's value would point the loop at another
  // repo, change which issue it claims, or honour a hold the test did not set (autopilot.js).
  "AUTOPILOT_REPO",
  "AUTOPILOT_ORDER",
  "AUTOPILOT_CLAIM_TTL",
  "AUTOPILOT_HOLD",
  "PARENTODO_AXIOM_GATE",
  "PARENTODO_BUILD_LOG",
  "PARENTODO_BUILD_NO_SLOT",
  // run-checks.sh adds a "<check> <seconds>s" line per check, which a test that reads the runner output does not expect.
  "PARENTODO_CHECKS_TIMING",
  // The functions suite hands its copy of the emulator log to the account-deletion tests, which wait for the log to go
  // quiet between tests; a child that inherits the suite's path reads the right log.
  "PARENTODO_EMULATOR_LOG",
  // The hook check pool's size, like GATE_JOBS: a test child that inherits it runs a different number of check processes.
  "PARENTODO_CHECK_JOBS",
  "PARENTODO_CHECK_NAME",
  "PARENTODO_CHECK_SKIP_DIR",
  // clean-env.sh's restart mark: a child that inherits it is refused as a second restart instead of being cleaned.
  "PARENTODO_CLEAN_ENV_RESTARTED",
  "PARENTODO_CPU_ARCH",
  "PARENTODO_EMULATORS_ALLOW_STALE_LEASE",
  "PARENTODO_FELT_SCROLL",
  "PARENTODO_FIGMA_NODE",
  "PARENTODO_GATE_NO_CACHE",
  // Set by row A of a short merge gate: with it, MERGE-GATE run by hand on dev/build judges nothing.
  "PARENTODO_GATE_ROW",
  // The gh command nightly-issue.js runs: a caller's value would run instead of the fake a test sets up.
  "PARENTODO_GH",
  // The time limit of each gh call in nightly-issue.js: a caller's value would cut the fake's calls short.
  "PARENTODO_GH_TIMEOUT_MS",
  // The harness gate row sets it for its script tests, which then ignore the script-test stamps and run the full
  // list: a test child that inherited it would run the full list inside a normal run.
  "PARENTODO_HARNESS_GATE",
  // The hook slot pool: a caller's hook name, held slot or timing log path would reach the hook scripts a test starts,
  // make a child believe it already holds a slot, or write into the caller's timing log.
  "PARENTODO_HOOK",
  "PARENTODO_HOOK_SLOT_HELD",
  "PARENTODO_HOOK_TIMING_LOG",
  // The nightly job, its installer and its status line: a caller's command, folder or timing would reach the fakes a
  // test sets up, or point the status line at the caller's results.
  "PARENTODO_LAUNCHCTL",
  "PARENTODO_LAUNCH_AGENTS_DIR",
  "PARENTODO_NIGHTLY_BRANCH",
  "PARENTODO_NIGHTLY_GATE_CMD",
  "PARENTODO_NIGHTLY_ISSUE_CMD",
  "PARENTODO_NIGHTLY_ISSUE_REPO",
  "PARENTODO_NIGHTLY_KILL_GRACE_SECONDS",
  "PARENTODO_NIGHTLY_LATEST_DIR",
  "PARENTODO_NIGHTLY_MAX_WAIT_SECONDS",
  "PARENTODO_NIGHTLY_ORACLE_CMD",
  "PARENTODO_NIGHTLY_POLL_SECONDS",
  "PARENTODO_NIGHTLY_STALE_SECONDS",
  "PARENTODO_NIGHTLY_SUITES",
  "PARENTODO_NIGHTLY_SWEEP_WORKTREE",
  "PARENTODO_NIGHTLY_WATCH_SECONDS",
  // The two-track supervisor runs a base pin against the head tree: a child that inherited it would read another
  // tree's data instead of this checkout's.
  "PARENTODO_PIN_ROOT",
  "PARENTODO_PUSH_BASE",
  "PARENTODO_PUSH_REF",
  // The documented test override of the quarantine date: an earlier caller date activates more entries, so a child
  // that inherited it skips a different set of script tests.
  "PARENTODO_QUARANTINE_TODAY",
  // The landing tool and the release script mark a commit or a push; a test child that inherits a mark would land
  // on a protected branch or write main.
  "PARENTODO_LANDING",
  "PARENTODO_RELEASE",
  "PARENTODO_RELEASE_TAG",
  "PARENTODO_RENDER_NO_SKIP",
  "PARENTODO_REPLAY_CACHE_DIR",
  "PARENTODO_REPLAY_NO_CACHE",
  "PARENTODO_REPLAY_ONLY",
  "PARENTODO_REPLAY_OWN_HEAD_SECONDS",
  // sync-replay-full.sh runs a buildslot command and a driver a test fakes; a caller's command would run instead.
  "PARENTODO_SYNC_FULL_BUILDSLOT",
  "PARENTODO_SYNC_FULL_XCODEBUILD_TEST",
  // A caller's stall time would change when a stub part is stopped, the same as PARENTODO_TEST_STALL_SECONDS.
  "PARENTODO_SYNC_FULL_STALL_SECONDS",
  "PARENTODO_REPLAY_TIER",
  "PARENTODO_SCRIPT_TESTS_STAMP",
  "PARENTODO_SKIP_KEYCHAIN_RESET",
  "PARENTODO_TEST_PASS_DERIVED_DATA_PATH",
  // gate-runner.js gives it to every merge gate row; a test child that inherits it reads no recorded pass, so the cases
  // that check a pass is used would fail inside the gate.
  "MERGE_GATE",
  // A caller's stall time or poll would change when every fixture pass gives up.
  "PARENTODO_TEST_STALL_POLL_SECONDS",
  "PARENTODO_TEST_STALL_SECONDS",
  // functions-test-deps.js --record owns these: a test child that inherits them writes its reads into the caller's trace.
  "PARENTODO_TRACE_DIR",
  "PARENTODO_TRACE_ROOT",
  "PARENTODO_TRACE_TEST",
  // The train's root, gate, gh and push substitutes: a test child that inherited one would run the caller's loop
  // instead of its fixture.
  "PARENTODO_TRAIN_GATE",
  "PARENTODO_TRAIN_GH",
  "PARENTODO_TRAIN_PUSH",
  "PARENTODO_TRAIN_ROOT",
  // The train reads receipts from another checkout (train-manifest.js): a sealed child that inherited the caller's
  // store would read receipts the test did not record.
  "PARENTODO_REVIEW_RECEIPTS_DIR",
  // A parent review script's git-dir, common-dir, grafts and shallow batch: review-receipt.sh ignores one that is not
  // its own working directory's repository, and a test child runs in a fixture repository, never the caller's.
  "PARENTODO_GIT_META",
  "PARENTODO_UI_RUN_TICKET",
  // firebase-tools reads it on every emulator start; a caller's value made the 450 s emulator-start cases see 900.
  "FUNCTIONS_DISCOVERY_TIMEOUT",
  // xcodebuild hands it to the test process as PARENTODO_ANCHOR_REPLAY; set in a caller, the unit pass would replay the
  // anchor shards the --gate anchor pass owns and skip its own.
  "TEST_RUNNER_PARENTODO_ANCHOR_REPLAY",
];

// The dev/build lock settings (lib/flock-unit.sh). A child gets a lock path of this test process, which nothing holds,
// so a child that takes the lock (a push, a gate) never takes the lock of this Mac; a test that takes a lock names its
// own in extra. The path adds a lock and replaces none: build-slot.sh, local-build.sh and the other heavy commands
// still ask the lock of this Mac (lib/gate-hold-check.sh), so a test that starts one fails with GATE-HOLD when it is
// run by hand beside a merge gate. As a row of that gate it starts.
const SEALED_PREFIX = "PARENTODO_DEV_LOCK";
const FREE_LOCK = path.join(os.tmpdir(), "parentodo-test-free-lock." + process.pid);
// git config of the caller: push-std.sh refuses every one of these names, so a caller's GIT_CONFIG_NOSYSTEM=1 failed the
// --push rows. A case that wants one sets it in extra.
const GIT_CONFIG_PREFIX = "GIT_CONFIG";

function sealedEnv(extra = {}) {
  const env = { ...process.env };
  for (const name of Object.keys(env)) if (SEALED.includes(name) || name.startsWith(SEALED_PREFIX) || name.startsWith(GIT_CONFIG_PREFIX)) delete env[name];
  return { ...env, PARENTODO_DEV_LOCK_PATH: FREE_LOCK, ...extra };
}

module.exports = { SEALED, SEALED_PREFIX, sealedEnv };
