#!/bin/bash
# Time limit, in seconds, for the merge gate's anchor pass (local-build.sh --gate). The unit pass replays every 16th
# shard of the anchor graphs; the anchor pass replays the other 255 in a test process of its own, so the unit pass
# keeps its limit. Sourced by test-passes.sh after unit-timeout.sh, whose host_cpu_arch it uses.
#
# Measured on the M4 (Apple silicon), all 272 shards: 1080 s wall idle, 1963 s at load average about 40. So 2700 s
# there. No Intel Mac has run this replay; the state graph replay is about 2.5 times slower on Intel (unit-timeout.sh),
# so Intel gets 6000 s. TEST_TIMEOUT overrides every pass.

anchor_pass_timeout_seconds() {
  if [ -n "${TEST_TIMEOUT:-}" ]; then
    printf '%s\n' "$TEST_TIMEOUT"
    return
  fi
  case "$(host_cpu_arch)" in
    x86_64|i386) printf '6000\n' ;;
    *) printf '2700\n' ;;
  esac
}
