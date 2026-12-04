#!/bin/bash
# Time limit, in seconds, for the unit test pass. Sourced by test-passes.sh, and by preflight-doctor.sh for the
# stale-build warning in preflight/checks.sh.
#
# The full state-graph replay runs in the unit pass (owner decision 2026-11-22). It takes about 13 min
# on the Apple-silicon M4 but over 30 min on the loaded Intel gate Macs, so the limit follows the CPU
# architecture, not the hostname: 9000 s on Apple silicon, 18000 s on Intel (5 times the 1800 s and 3600 s that
# fit an idle Mac; owner order 2026-11-26: slow is normal on the shared build Macs). When the full merge gate replays
# every reconciler graph shard (FSCHED_GRAPH_SHARDS=all, owner rule Q-F3; 2001 s on the Intel imac since fix S6
# doubled the graphs) the limit grows by 2400 s. TEST_TIMEOUT overrides.
# PARENTODO_CPU_ARCH (arm64 or x86_64) overrides the detected architecture, for tests.

host_cpu_arch() {
  if [ -n "${PARENTODO_CPU_ARCH:-}" ]; then
    printf '%s\n' "$PARENTODO_CPU_ARCH"
    return
  fi
  # uname -m says x86_64 for a process under Rosetta on Apple silicon; this sysctl says the real CPU.
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = "1" ]; then
    printf 'arm64\n'
    return
  fi
  uname -m
}

unit_pass_timeout_seconds() {
  if [ -n "${TEST_TIMEOUT:-}" ]; then
    printf '%s\n' "$TEST_TIMEOUT"
    return
  fi
  local limit
  case "$(host_cpu_arch)" in
    x86_64|i386) limit=18000 ;;
    *) limit=9000 ;;
  esac
  if [ "${FSCHED_GRAPH_SHARDS:-}" = "all" ]; then limit=$((limit + 2400)); fi
  printf '%s\n' "$limit"
}
