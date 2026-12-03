#!/bin/bash
# preflight-doctor.sh — pre-build health check for Parentodo iOS.
#
# Runs 23 checks distilled from 30 days of session friction:
#   repo identity, worktree consistency, firebase project, firestore index parity, plist presence,
#   xcodegen freshness, token freshness, localization tables, domain budgets,
#   script tests, split equivalence, scheme declarations, DerivedData lock, DD disk usage, SPM mid-resolve,
#   emulator stale lock, stale long-running build, dSYM config, uncommitted
#   overlap, keychain hint, main-branch warn, TLS CA overrides, functions runtime.
#
# Exit codes:
#   0 = ok (possibly with warnings)
#   1 = ok with fixes applied
#   2 = REFUSED (unsafe to build — caller must not proceed)
#   3 = internal error
#
# Flags:
#   --json        also write JSON to /tmp/parentodo-preflight.json
#   --json-only   emit nothing on stdout; write JSON only
#   --no-fix      report only; skip auto-remediation
#   --strict      treat warnings as refusals
#   --quiet       suppress info lines (still show warn/refuse)
#   --script-tests run only the script-test check (the harness gate row; PARENTODO_HARNESS_GATE=1 skips no stamp)
#   -h|--help     usage
#
# Design notes:
#   - Does NOT set -e; we want every check to run regardless of earlier results.
#   - All remediation actions are idempotent and safe to re-run.
#   - JSON emission uses python3 for correctness; falls back to hand-rolled if missing.

set -uo pipefail

# ── Arg parse ───────────────────────────────────────────────────────────────
EMIT_JSON=false
JSON_ONLY=false
NO_FIX=false
STRICT=false
QUIET=false
SCRIPT_TESTS_ONLY=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)         EMIT_JSON=true; shift ;;
    --json-only)    EMIT_JSON=true; JSON_ONLY=true; QUIET=true; shift ;;
    --no-fix)       NO_FIX=true; shift ;;
    --strict)       STRICT=true; shift ;;
    --quiet)        QUIET=true; shift ;;
    --script-tests) SCRIPT_TESTS_ONLY=true; shift ;;
    -h|--help)
      sed -n '2,24p' "$0"
      exit 0 ;;
    *)
      echo "[preflight] ERROR: unknown flag '$1'" >&2
      exit 3 ;;
  esac
done

# ── Constants ───────────────────────────────────────────────────────────────
EXPECTED_REPO_NAME="parentodoos"
EXPECTED_FIREBASE_PROJECT="parentodo-4e4c6"
IOS_SUBDIR="parentodo-ios"
PLIST_SOURCE_NAME="GoogleService-Info-dev.plist"
PLIST_RESOURCE_REL="Parentodo/Resources/GoogleService-Info.plist"
DERIVED_DATA_MIN_FREE_GB=10
EMULATOR_LOCK_DIR="${PREFLIGHT_EMULATOR_LOCK_DIR:-/tmp/parentodo-emulators.lock}"
EMULATOR_OWNER_FILE="${PREFLIGHT_EMULATOR_OWNER_FILE:-/tmp/parentodo-emulators/owner}"
JSON_PATH="${PREFLIGHT_JSON_PATH:-/tmp/parentodo-preflight.json}"
if [ -n "${PREFLIGHT_DD_HANDOFF_PATH:-}" ]; then
  PREFLIGHT_DD_HANDOFF_EXTERNAL=true
else
  PREFLIGHT_DD_HANDOFF_PATH="/tmp/parentodo-preflight-dd-path.$$"
  PREFLIGHT_DD_HANDOFF_EXTERNAL=false
fi
PREFLIGHT_DD_HANDOFF_OWNED=false

# ── State ───────────────────────────────────────────────────────────────────
# Each check appends a compact record: "id|severity|passed|applied|msg|remediation"
CHECKS=()
REFUSALS=()
WARNINGS=()
AUTO_FIXES=()
INFO=()

# ── Output helpers ──────────────────────────────────────────────────────────
RED=$'\033[31m'; YEL=$'\033[33m'; GRN=$'\033[32m'; DIM=$'\033[2m'; RST=$'\033[0m'
if [ "$JSON_ONLY" = true ] || [ ! -t 1 ]; then
  RED=""; YEL=""; GRN=""; DIM=""; RST=""
fi

say()  { [ "$JSON_ONLY" = true ] && return 0; echo "[preflight] $1"; }
info() { [ "$QUIET" = true ] && return 0; echo "[preflight] ${DIM}$1${RST}"; }
warn() { [ "$JSON_ONLY" = true ] && return 0; echo "[preflight] ${YEL}WARN${RST}  $1"; }
err()  { [ "$JSON_ONLY" = true ] && return 0; echo "[preflight] ${RED}REFUSE${RST} $1"; }
ok()   { [ "$QUIET" = true ] && return 0; echo "[preflight] ${GRN}ok${RST}    $1"; }

record() {
  # record id severity passed applied msg remediation
  CHECKS+=("$1|$2|$3|$4|$5|$6")
  case "$2" in
    refuse) [ "$3" = "false" ] && REFUSALS+=("$5") ;;
    warn)   [ "$3" = "false" ] && WARNINGS+=("$5") ;;
  esac
  [ "$4" = "true" ] && AUTO_FIXES+=("$5")
}
cleanup_preflight_dd_handoff() {
  local exit_status=$?
  if [ "$PREFLIGHT_DD_HANDOFF_OWNED" = true ] \
     && [ -f "$PREFLIGHT_DD_HANDOFF_PATH" ] \
     && [ ! -L "$PREFLIGHT_DD_HANDOFF_PATH" ]; then
    rm -f "$PREFLIGHT_DD_HANDOFF_PATH" || true
  fi
  return "$exit_status"
}

write_preflight_dd_handoff() {
  local derived_data_path="$1"

  if [ "$PREFLIGHT_DD_HANDOFF_EXTERNAL" = false ]; then
    if [ -e "$PREFLIGHT_DD_HANDOFF_PATH" ] || [ -L "$PREFLIGHT_DD_HANDOFF_PATH" ]; then
      return 1
    fi
    if ! (umask 077; set -o noclobber; : > "$PREFLIGHT_DD_HANDOFF_PATH"); then
      return 1
    fi
    PREFLIGHT_DD_HANDOFF_OWNED=true
  fi

  if [ ! -f "$PREFLIGHT_DD_HANDOFF_PATH" ] || [ -L "$PREFLIGHT_DD_HANDOFF_PATH" ]; then
    return 1
  fi
  printf '%s\n' "$derived_data_path" > "$PREFLIGHT_DD_HANDOFF_PATH"
}

trap cleanup_preflight_dd_handoff EXIT

# ── Resolve repo context early (needed by almost every check) ───────────────
REPO_TOPLEVEL="$(git rev-parse --show-toplevel 2>/dev/null || echo "")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
REPO_BASENAME="$(basename "${REPO_TOPLEVEL:-unknown}")"
GIT_COMMON_DIR="$(git rev-parse --git-common-dir 2>/dev/null || echo "")"
MAIN_REPO_DIR=""
IS_WORKTREE=false
if [ -n "$GIT_COMMON_DIR" ]; then
  # .git dir of the main checkout is the parent of the common git dir
  MAIN_REPO_DIR="$(cd "$(dirname "$GIT_COMMON_DIR")" && pwd 2>/dev/null || echo "")"
  if [ -n "$REPO_TOPLEVEL" ] && [ "$REPO_TOPLEVEL" != "$MAIN_REPO_DIR" ]; then
    IS_WORKTREE=true
  fi
fi
BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
WORKTREE_NAME="$(basename "${REPO_TOPLEVEL:-unknown}")"
IOS_DIR="${REPO_TOPLEVEL:-.}/$IOS_SUBDIR"

[ "$QUIET" = false ] && say "repo=$REPO_BASENAME branch=$BRANCH worktree=$IS_WORKTREE ios=$IOS_DIR"

# ═══════════════════════════════════════════════════════════════════════════
# CHECKS
# ═══════════════════════════════════════════════════════════════════════════

source "$SCRIPT_DIR/../build/build-paths.sh"
source "$SCRIPT_DIR/../build/lib/unit-timeout.sh"
source "$SCRIPT_DIR/preflight/checks.sh"
source "$SCRIPT_DIR/preflight/checks-firebase.sh"
source "$SCRIPT_DIR/preflight/checks-review.sh"
source "$SCRIPT_DIR/preflight/checks-scripts.sh"
source "$SCRIPT_DIR/preflight/checks-telemetry.sh"
source "$SCRIPT_DIR/preflight/checks-firestore.sh"
source "$SCRIPT_DIR/preflight/checks-siri.sh"
source "$SCRIPT_DIR/preflight/checks-guards.sh"
source "$SCRIPT_DIR/preflight/checks-privacy.sh"

if [ "$SCRIPT_TESTS_ONLY" = true ]; then
  # The harness gate row: the one check that runs the whole script-test set, with no claim about the rest of the tree.
  check_script_tests
else
  check_repo_identity
  # If repo identity failed, skip the rest — every other check depends on it
  if [ ${#REFUSALS[@]} -gt 0 ]; then
    :
  else
    check_worktree_consistency
    check_branch
    check_firebase_project
    check_firestore_index_parity
    check_plist_present
    check_xcodegen_fresh
    check_xcodegen_sources
    check_functions_dependencies
    check_tokens_fresh
    check_localization_tables
    check_siri_dialogs
    check_modularity_budgets
    check_script_tests
    check_privacy_code
    check_split_equivalence
    check_scheme_declarations
    check_review_gate
    check_script_references
    check_merge_receipts
    check_dd_lock
    check_dd_usage
    check_spm_resolve
    check_emulator_lock
    check_stale_build
    check_simulator_guard
    [ -x "$SCRIPT_DIR/check-recorder-hygiene.sh" ] && check_recorder_hygiene
    check_keychain_hint
    check_dsym_config
    check_uncommitted_overlap
    check_tls_trust
    check_functions_runtime
    check_functions_telemetry
  fi
fi

# ── Determine status ────────────────────────────────────────────────────────
STATUS="ok"
[ ${#AUTO_FIXES[@]} -gt 0 ] && STATUS="fix_applied"
[ ${#WARNINGS[@]} -gt 0 ] && STATUS="warn"
[ ${#REFUSALS[@]} -gt 0 ] && STATUS="refused"
if [ "$STRICT" = true ] && [ "$STATUS" = "warn" ]; then
  STATUS="refused"
  # Promote warnings to refusals under --strict
  for w in "${WARNINGS[@]}"; do REFUSALS+=("$w (strict)"); done
fi

# ── JSON emission ───────────────────────────────────────────────────────────
emit_json() {
  python3 - <<PYEOF
import json, os, datetime
checks_raw = """$(printf '%s\n' "${CHECKS[@]}")"""
checks = []
for line in checks_raw.strip().splitlines():
    if not line.strip(): continue
    parts = line.split("|", 5)
    if len(parts) < 6: continue
    cid, sev, passed, applied, msg, remediation = parts
    checks.append({
        "id": cid, "severity": sev,
        "passed": passed == "true",
        "applied": applied == "true",
        "message": msg,
        "remediation": remediation,
    })
payload = {
    "timestamp": datetime.datetime.utcnow().isoformat() + "Z",
    "repo": os.environ.get("REPO_TOPLEVEL", ""),
    "branch": os.environ.get("BRANCH", ""),
    "worktree": os.environ.get("WORKTREE_NAME", ""),
    "is_worktree": os.environ.get("IS_WORKTREE", "false") == "true",
    "status": os.environ.get("STATUS", "ok"),
    "checks": checks,
    "refusals":  [r for r in """$(printf '%s\n' "${REFUSALS[@]}")""".splitlines() if r],
    "warnings":  [w for w in """$(printf '%s\n' "${WARNINGS[@]}")""".splitlines() if w],
    "auto_fixes":[f for f in """$(printf '%s\n' "${AUTO_FIXES[@]}")""".splitlines() if f],
}
out = json.dumps(payload, indent=2, ensure_ascii=False)
with open("$JSON_PATH", "w") as f:
    f.write(out + "\n")
if not ${JSON_ONLY,,}:
    pass
else:
    print(out)
PYEOF
}

# Always emit JSON (skill doc promises /tmp/parentodo-preflight.json is always written)
if true; then
  export REPO_TOPLEVEL BRANCH WORKTREE_NAME IS_WORKTREE STATUS
  # Bash 3 on macOS doesn't support ${VAR,,} — use plain Python check via env instead
  JSON_ONLY_ENV=$([ "$JSON_ONLY" = true ] && echo true || echo false)
  export JSON_ONLY_ENV
  python3 - <<PYEOF
import json, os, datetime
raw = """$(printf '%s\n' "${CHECKS[@]}")"""
checks = []
for line in raw.strip().splitlines():
    if not line.strip(): continue
    parts = line.split("|", 5)
    if len(parts) < 6: continue
    cid, sev, passed, applied, msg, remediation = parts
    checks.append({"id": cid, "severity": sev,
                   "passed": passed == "true",
                   "applied": applied == "true",
                   "message": msg, "remediation": remediation})
refusals = [r for r in """$(printf '%s\n' "${REFUSALS[@]+"${REFUSALS[@]}"}")""".splitlines() if r]
warnings = [w for w in """$(printf '%s\n' "${WARNINGS[@]+"${WARNINGS[@]}"}")""".splitlines() if w]
auto_fixes = [f for f in """$(printf '%s\n' "${AUTO_FIXES[@]+"${AUTO_FIXES[@]}"}")""".splitlines() if f]
payload = {
    "timestamp": datetime.datetime.utcnow().isoformat() + "Z",
    "repo": os.environ.get("REPO_TOPLEVEL", ""),
    "branch": os.environ.get("BRANCH", ""),
    "worktree": os.environ.get("WORKTREE_NAME", ""),
    "is_worktree": os.environ.get("IS_WORKTREE", "false") == "true",
    "status": os.environ.get("STATUS", "ok"),
    "checks": checks, "refusals": refusals,
    "warnings": warnings, "auto_fixes": auto_fixes,
}
out = json.dumps(payload, indent=2, ensure_ascii=False)
with open("$JSON_PATH", "w") as f: f.write(out + "\n")
if os.environ.get("JSON_ONLY_ENV") == "true":
    print(out)
PYEOF
fi

# ── Human summary ───────────────────────────────────────────────────────────
if [ "$JSON_ONLY" = false ]; then
  echo ""
  say "── summary ──"
  say "status=$STATUS  checks=${#CHECKS[@]}  refusals=${#REFUSALS[@]}  warnings=${#WARNINGS[@]}  fixes=${#AUTO_FIXES[@]}"
  for f in "${AUTO_FIXES[@]+"${AUTO_FIXES[@]}"}"; do echo "  ${GRN}fix${RST}  $f"; done
  for w in "${WARNINGS[@]+"${WARNINGS[@]}"}"; do echo "  ${YEL}warn${RST} $w"; done
  for r in "${REFUSALS[@]+"${REFUSALS[@]}"}"; do echo "  ${RED}STOP${RST} $r"; done
  say "json written to $JSON_PATH"
fi

# ── Exit ────────────────────────────────────────────────────────────────────
case "$STATUS" in
  refused)     exit 2 ;;
  fix_applied) exit 1 ;;
  warn)        [ "$STRICT" = true ] && exit 2 || exit 0 ;;
  *)           exit 0 ;;
esac
