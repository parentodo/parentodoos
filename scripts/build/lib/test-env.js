// The environment of every child a script test starts. A test is sealed from the caller's skip and cache switches:
// a gate run with PARENTODO_RENDER_NO_SKIP=1 once reached the local-build.sh children of local-build.test.js, and its
// render-stamp cases saw "render suites run: --no-skip" (2026-11-24). A case that wants a switch sets it in extra.
// Machine and slot context (simulator, ports, lease and config folders, the checked root and ratchet base) passes
// through: only these switches go.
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
  "PARENTODO_AXIOM_GATE",
  "PARENTODO_BUILD_LOG",
  "PARENTODO_BUILD_NO_SLOT",
  // run-checks.sh adds a "<check> <seconds>s" line per check, which a test that reads the runner output does not expect.
  "PARENTODO_CHECKS_TIMING",
  "PARENTODO_CPU_ARCH",
  "PARENTODO_EMULATORS_ALLOW_STALE_LEASE",
  "PARENTODO_FELT_SCROLL",
  "PARENTODO_FIGMA_NODE",
  "PARENTODO_GATE_JOBS",
  "PARENTODO_GATE_NO_CACHE",
  // The nightly job, its installer and its status line: a caller's command, folder or timing would reach the fakes a
  // test sets up, or point the status line at the caller's results.
  "PARENTODO_LAUNCHCTL",
  "PARENTODO_LAUNCH_AGENTS_DIR",
  "PARENTODO_NIGHTLY_CMD",
  "PARENTODO_NIGHTLY_GATE_CMD",
  "PARENTODO_NIGHTLY_KILL_GRACE_SECONDS",
  "PARENTODO_NIGHTLY_LATEST_DIR",
  "PARENTODO_NIGHTLY_MAX_WAIT_SECONDS",
  "PARENTODO_NIGHTLY_POLL_SECONDS",
  "PARENTODO_NIGHTLY_STALE_SECONDS",
  "PARENTODO_NIGHTLY_WATCH_SECONDS",
  "PARENTODO_PUSH_BASE",
  "PARENTODO_PUSH_REF",
  "PARENTODO_RENDER_NO_SKIP",
  "PARENTODO_REPLAY_CACHE_DIR",
  "PARENTODO_REPLAY_NO_CACHE",
  "PARENTODO_REPLAY_ONLY",
  "PARENTODO_REPLAY_OWN_HEAD_SECONDS",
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
  "PARENTODO_UI_RUN_TICKET",
  // firebase-tools reads it on every emulator start; a caller's value made the 450 s emulator-start cases see 900.
  "FUNCTIONS_DISCOVERY_TIMEOUT",
  // xcodebuild hands it to the test process as PARENTODO_ANCHOR_REPLAY; set in a caller, the unit pass would replay the
  // anchor shards the --gate anchor pass owns and skip its own.
  "TEST_RUNNER_PARENTODO_ANCHOR_REPLAY",
];

function sealedEnv(extra = {}) {
  const env = { ...process.env };
  for (const name of SEALED) delete env[name];
  return { ...env, ...extra };
}

module.exports = { SEALED, sealedEnv };
