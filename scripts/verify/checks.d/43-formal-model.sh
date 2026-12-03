#!/usr/bin/env bash
# run-checks: push-range
# run-checks: outside
# run-checks: runner scripts/verify/check-formal-model.js
# run-checks: runner scripts/verify/check-formal-sync.js
# run-checks: runner scripts/verify/lib/repo-files.js
# run-checks: runner scripts/verify/checks.d/40-formal-sync.sh
# run-checks: runner scripts/build/lib/gate-hold-check.sh
# run-checks: runner scripts/build/gate-running.sh
# run-checks: runner scripts/verify/lib/tla-toolchain.sh
# FORMAL_TRACES: see scripts/verify/check-formal-model.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
# run-checks: dynamic .agents/skills/formal-date-scheduler/check-traces-current.sh:22 "$TLA_TOOLCHAIN" -> scripts/verify/lib/tla-toolchain.sh
# run-checks: dynamic .agents/skills/formal-date-scheduler/check.sh:29 "$TLA_TOOLCHAIN" -> scripts/verify/lib/tla-toolchain.sh
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:30 "$TLA_TOOLCHAIN" -> scripts/verify/lib/tla-toolchain.sh
# run-checks: dynamic scripts/verify/check-formal-model.js:140 'model.skill + "/" + name' -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/check-traces-current.sh:19 "${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/check.sh:26 "${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:27 "${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/check-traces-current.sh:35 "$EXPORT" -> .agents/skills/formal-date-scheduler/export-traces.sh
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:33 '"${NODE:-$(command -v node || true)}"' -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:35 "$JAVA" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:46 "$JAVA" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/export-traces.sh:58 "$NODE" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/check.sh:37 "$JAVA" -> none
# run-checks: dynamic .agents/skills/formal-date-scheduler/check.sh:55 "$JAVA" -> none
# run-checks: dynamic scripts/verify/check-formal-model.js:96 'path.join(root, rel)' -> .agents/skills/formal-date-scheduler/check-traces-current.sh .agents/skills/formal-date-scheduler/check.sh
# run-checks: dynamic scripts/verify/check-formal-model.js:104 ask -> scripts/build/lib/gate-hold-check.sh
# run-checks: dynamic scripts/verify/check-formal-model.js:102 'path.join(root, "scripts/build/lib/gate-hold-check.sh")' -> none
# run-checks: dynamic scripts/verify/lib/tla-toolchain.sh:30 '"$(command -v java || true)" "${HOME}/.local/bin/java" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java' -> none
# run-checks: dynamic scripts/verify/lib/tla-toolchain.sh:31 "$candidate" -> none
# run-checks: dynamic scripts/build/lib/gate-hold-check.sh:16 '"$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/flock-unit.sh"' -> none
# run-checks: dynamic scripts/build/lib/gate-hold-check.sh:50 lock_holder_at -> none
# run-checks: dynamic scripts/build/lib/gate-hold-check.sh:53 lock_holder_at -> none
# run-checks: dynamic scripts/build/lib/gate-hold-check.sh:63 lock_checked -> none
# run-checks: dynamic scripts/build/gate-running.sh:25 '"$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/flock-unit.sh"' -> none
# run-checks: dynamic scripts/build/gate-running.sh:27 lock_holder_at -> none
# run-checks: dynamic scripts/build/gate-running.sh:32 lock_checked -> none
exec node scripts/verify/check-formal-model.js "${@:---all}"
