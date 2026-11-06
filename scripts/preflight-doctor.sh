#!/bin/bash
# preflight-doctor.sh — pre-build health check for Parentodo iOS.
#
# Runs 18 checks distilled from 30 days of session friction:
#   repo identity, worktree consistency, firebase project, plist presence,
#   xcodegen freshness, token freshness, localization tables, domain budgets,
#   script tests, DerivedData lock, DD disk usage, SPM mid-resolve,
#   emulator stale lock, stale long-running build, dSYM config, uncommitted
#   overlap, keychain hint, main-branch warn.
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

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)      EMIT_JSON=true; shift ;;
    --json-only) EMIT_JSON=true; JSON_ONLY=true; QUIET=true; shift ;;
    --no-fix)    NO_FIX=true; shift ;;
    --strict)    STRICT=true; shift ;;
    --quiet)     QUIET=true; shift ;;
    -h|--help)
      sed -n '2,22p' "$0"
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
DERIVED_DATA_GB_THRESHOLD=5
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

# 1. Repo identity — refuse if not inside parentodoos
check_repo_identity() {
  if [ -z "$REPO_TOPLEVEL" ]; then
    err "not inside a git repo"
    record repo_identity refuse false false "not inside a git repo" none
    return
  fi
  # For worktrees, compare against the main repo basename too.
  local effective="$REPO_BASENAME"
  if [ "$IS_WORKTREE" = true ] && [ -n "$MAIN_REPO_DIR" ]; then
    effective="$(basename "$MAIN_REPO_DIR")"
  fi
  if [ "$effective" != "$EXPECTED_REPO_NAME" ]; then
    err "expected repo '$EXPECTED_REPO_NAME', got '$effective'"
    record repo_identity refuse false false "expected repo '$EXPECTED_REPO_NAME', got '$effective'" none
    return
  fi
  ok "repo identity ($effective)"
  record repo_identity refuse true false "inside $effective" none
}

# 2. Worktree consistency — the toplevel must exist and be registered
check_worktree_consistency() {
  if [ ! -d "$REPO_TOPLEVEL" ]; then
    err "worktree toplevel missing: $REPO_TOPLEVEL"
    record worktree_consistency refuse false false "worktree toplevel missing" none
    return
  fi
  if ! git worktree list 2>/dev/null | grep -qF "$REPO_TOPLEVEL"; then
    warn "current dir not in 'git worktree list' — detached or orphaned"
    record worktree_consistency warn false false "not registered in git worktree list" none
    return
  fi
  ok "worktree registered"
  record worktree_consistency refuse true false "registered" none
}

# 3. Main-branch warn
check_branch() {
  if [ "$BRANCH" = "main" ]; then
    warn "on 'main' branch — feature work should branch from dev/build"
    record branch warn false false "on main branch" manual
  else
    ok "branch=$BRANCH"
    record branch info true false "branch=$BRANCH" none
  fi
}

# 4. Firebase active project
check_firebase_project() {
  if ! command -v firebase >/dev/null 2>&1; then
    warn "firebase CLI not installed"
    record firebase_project warn false false "firebase CLI missing" manual
    return
  fi
  local active
  active="$(cd "${REPO_TOPLEVEL:-.}" && firebase use 2>/dev/null | grep -Eo '[a-z0-9-]+ \(' | head -1 | tr -d ' (' || echo "")"
  if [ -z "$active" ]; then
    # Fall back to parsing differently
    active="$(cd "${REPO_TOPLEVEL:-.}" && firebase use 2>/dev/null | tail -1 | awk '{print $NF}' | tr -d '()')"
  fi
  if [ "$active" = "$EXPECTED_FIREBASE_PROJECT" ]; then
    ok "firebase project=$active"
    record firebase_project refuse true false "firebase project=$active" none
    return
  fi
  if [ "$NO_FIX" = true ]; then
    err "firebase project='$active' (expected $EXPECTED_FIREBASE_PROJECT) — rerun without --no-fix"
    record firebase_project refuse false false "firebase project mismatch: $active" manual
    return
  fi
  say "fixing: firebase use $EXPECTED_FIREBASE_PROJECT"
  if (cd "${REPO_TOPLEVEL:-.}" && firebase use "$EXPECTED_FIREBASE_PROJECT") >/dev/null 2>&1; then
    ok "firebase project fixed → $EXPECTED_FIREBASE_PROJECT"
    record firebase_project refuse true true "switched firebase to $EXPECTED_FIREBASE_PROJECT" auto
  else
    err "failed to switch firebase project (was '$active')"
    record firebase_project refuse false false "failed to switch firebase project" manual
  fi
}

# 5. GoogleService-Info-dev.plist present
check_plist_present() {
  local src="$IOS_DIR/$PLIST_SOURCE_NAME"
  if [ -f "$src" ]; then
    ok "plist present: $PLIST_SOURCE_NAME"
    record plist_present refuse true false "$PLIST_SOURCE_NAME present" none
    return
  fi
  # Only auto-copy in worktree mode (the main repo should have it directly)
  if [ "$IS_WORKTREE" = true ] && [ -n "$MAIN_REPO_DIR" ]; then
    local origin="$MAIN_REPO_DIR/$IOS_SUBDIR/$PLIST_SOURCE_NAME"
    if [ -f "$origin" ] && [ "$NO_FIX" = false ]; then
      cp "$origin" "$src"
      ok "plist copied from main repo"
      record plist_present refuse true true "copied $PLIST_SOURCE_NAME from main repo" auto
      return
    fi
  fi
  err "missing $PLIST_SOURCE_NAME at $src"
  record plist_present refuse false false "missing $PLIST_SOURCE_NAME" manual
}

# 6. xcodegen freshness — Resources plist must be at least as new as source plist
check_xcodegen_fresh() {
  local src="$IOS_DIR/$PLIST_SOURCE_NAME"
  local generated="$IOS_DIR/$PLIST_RESOURCE_REL"
  if [ ! -f "$src" ]; then
    info "skipping xcodegen_fresh (source plist missing)"
    record xcodegen_fresh info true false "skipped: source plist missing" none
    return
  fi
  local regen=false
  if [ ! -f "$generated" ]; then
    regen=true
  elif [ "$src" -nt "$generated" ]; then
    regen=true
  fi
  if [ "$regen" = false ]; then
    ok "generated plist up to date"
    record xcodegen_fresh warn true false "generated plist fresh" none
    return
  fi
  if [ "$NO_FIX" = true ]; then
    warn "generated plist stale; rerun with xcodegen generate"
    record xcodegen_fresh warn false false "generated plist stale" manual
    return
  fi
  if command -v xcodegen >/dev/null 2>&1; then
    say "fixing: xcodegen generate"
    if (cd "$IOS_DIR" && xcodegen generate >/dev/null 2>&1); then
      # Also refresh the resource copy from the correct source plist
      cp "$src" "$generated" 2>/dev/null || true
      ok "xcodegen regenerated"
      record xcodegen_fresh warn true true "xcodegen regenerated" auto
    else
      warn "xcodegen generate failed"
      record xcodegen_fresh warn false false "xcodegen generate failed" manual
    fi
  else
    warn "xcodegen not installed"
    record xcodegen_fresh warn false false "xcodegen not installed" manual
  fi
}

# 6b. Design token generation — tokens/tokens.json is the source of truth
check_tokens_fresh() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/tokens/tokens.json" ]; then
    info "skipping tokens_fresh (tokens/tokens.json missing)"
    record tokens_fresh info true false "skipped: no token source" none
    return
  fi
  if ! command -v node >/dev/null 2>&1; then
    warn "node not installed; cannot verify generated tokens"
    record tokens_fresh warn false false "node not installed" manual
    return
  fi
  if (cd "$root" && node scripts/generate-tokens.js --check >/dev/null 2>&1); then
    ok "generated tokens match tokens/tokens.json"
    record tokens_fresh warn true false "tokens fresh" none
    return
  fi
  if [ "$NO_FIX" = true ]; then
    warn "generated tokens stale; run 'node scripts/generate-tokens.js'"
    record tokens_fresh warn false false "generated tokens stale" manual
    return
  fi
  if (cd "$root" && node scripts/generate-tokens.js >/dev/null 2>&1); then
    ok "tokens regenerated from tokens/tokens.json"
    record tokens_fresh warn true true "tokens regenerated" auto
  else
    warn "token regeneration failed"
    record tokens_fresh warn false false "token regeneration failed" manual
  fi
}

# 6c. Domain budgets — a file two agents edit must stay a slice, not a god file
check_modularity_budgets() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/scripts/check-modularity.js" ]; then
    info "skipping modularity (checker missing)"
    record modularity info true false "skipped: no checker" none
    return
  fi
  if (cd "$root" && node scripts/check-modularity.js >/dev/null 2>&1); then
    ok "every file is inside its domain budget"
    record modularity warn true false "inside budgets" none
    return
  fi
  warn "a file grew past its domain budget; run 'node scripts/check-modularity.js' for the list"
  record modularity refuse false false "over budget" manual
}

# 6d. Localization tables — every call site must resolve in its domain table
check_localization_tables() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/scripts/check-localization-tables.js" ]; then
    info "skipping localization tables (checker missing)"
    record localization info true false "skipped: no checker" none
    return
  fi
  if (cd "$root" && node scripts/check-localization-tables.js >/dev/null 2>&1); then
    ok "localization call sites resolve in their domain tables"
    record localization warn true false "tables resolve" none
    return
  fi
  warn "a localized string points at a table that lacks it; run 'node scripts/check-localization-tables.js'"
  record localization refuse false false "unresolved reference" manual
}

# 6e. Script tests — the pipeline's own unit tests, which a build otherwise never runs
check_script_tests() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/scripts/local-build.test.js" ]; then
    info "skipping script tests (fixtures missing)"
    record script_tests info true false "skipped: no fixtures" none
    return
  fi
  if (cd "$root" && node --test scripts/local-build.test.js scripts/check-modularity.test.js scripts/preflight-doctor.test.js scripts/generate-tokens.test.js >/dev/null 2>&1); then
    ok "script tests pass"
    record script_tests warn true false "script tests pass" none
    return
  fi
  warn "a script test failed; run 'node --test scripts/local-build.test.js scripts/check-modularity.test.js' to see it"
  record script_tests refuse false false "script test failed" manual
}

# 7. DerivedData build.db lock — detect concurrent xcodebuild
check_dd_lock() {
  # Gather active xcodebuild processes (excluding our own pgroup)
  local our_ppid=$$
  local active_count
  active_count=$(pgrep -fl xcodebuild 2>/dev/null | grep -v "^$our_ppid " | wc -l | tr -d ' ')
  if [ "$active_count" -eq 0 ]; then
    ok "no concurrent xcodebuild"
    record dd_lock refuse true false "no concurrent xcodebuild" none
    return
  fi
  # Two live builds on one DerivedData path block each other on its build.db.
  local shared
  shared=$(ps -ww -axo command= 2>/dev/null \
    | grep -E '[/ ]xcodebuild([[:space:]]|$)' \
    | sed -n 's/.*-derivedDataPath \([^ ]*\).*/\1/p' | sort | uniq -d | head -3 | tr '\n' ' ')
  if [ -n "$shared" ]; then
    warn "two live xcodebuild share one build.db ($shared) — they block on each other; use scripts/xcodebuild-isolated.sh"
    record dd_lock warn false false "shared build.db: $shared" manual
  fi
  # Concurrent build in progress. If we're in a worktree, recommend isolated DD.
  local isolated="/tmp/wt-$WORKTREE_NAME"
  if [ "$IS_WORKTREE" = true ]; then
    info "concurrent xcodebuild detected ($active_count); recommending -derivedDataPath $isolated"
    if ! mkdir -p "$isolated"; then
      err "could not create isolated DerivedData at $isolated"
      record dd_lock refuse false false "could not create isolated DerivedData" manual
      return
    fi
    if ! write_preflight_dd_handoff "$isolated"; then
      err "could not write this invocation's DerivedData handoff"
      record dd_lock refuse false false "could not write DerivedData handoff" manual
      return
    fi
    export XCODEBUILD_DERIVED_DATA_PATH="$isolated"
    warn "concurrent xcodebuild → using isolated DD at $isolated"
    record dd_lock warn true true "isolated DerivedData to $isolated" auto
    return
  fi
  # In main repo with a concurrent build — we are the one at risk
  warn "concurrent xcodebuild on main repo ($active_count procs) — build may contend on build.db"
  record dd_lock warn false false "concurrent xcodebuild on main repo" manual
}

# 8. DerivedData disk usage
check_dd_usage() {
  local dd_root="$HOME/Library/Developer/Xcode/DerivedData"
  local worktree_dd_root="${CLEAN_WORKTREE_DERIVED_DATA_ROOT:-/tmp}"
  local kb
  local gb_int

  kb=$(
    du -sk "$dd_root"/Parentodo-* "$worktree_dd_root"/wt-* 2>/dev/null \
      | awk '{s+=$1} END {print s+0}'
  )
  [ "$kb" -eq 0 ] && { ok "no DerivedData yet"; record dd_usage info true false "no DerivedData" none; return; }
  gb_int=$((kb / 1048576))
  if [ "$gb_int" -ge "$DERIVED_DATA_GB_THRESHOLD" ]; then
    warn "DerivedData=${gb_int}G including worktree caches (threshold ${DERIVED_DATA_GB_THRESHOLD}G) — consider ./scripts/clean-derived-data.sh --worktrees --force"
    record dd_usage warn false false "DerivedData=${gb_int}G including worktree caches" manual
  else
    ok "DerivedData=${gb_int}G"
    record dd_usage info true false "DerivedData=${gb_int}G" none
  fi
}

# 9. SPM mid-resolve
check_spm_resolve() {
  if pgrep -fl "swift-package|swift package resolve" >/dev/null 2>&1; then
    err "SPM resolve in progress — do not build or Package.resolved will corrupt"
    record spm_resolve refuse false false "SPM resolve in progress" manual
    return
  fi
  ok "no SPM resolve in progress"
  record spm_resolve refuse true false "no SPM resolve" none
}

# 10. Emulator stale lock
check_emulator_lock() {
  if [ ! -d "$EMULATOR_LOCK_DIR" ]; then
    ok "no stale emulator lock"
    record emulator_lock warn true false "no stale emulator lock" none
    return
  fi
  # Check owner PID if present
  local owner=""
  [ -f "$EMULATOR_OWNER_FILE" ] && owner="$(cat "$EMULATOR_OWNER_FILE" 2>/dev/null || echo "")"
  if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
    ok "emulator lock held by live PID $owner"
    record emulator_lock warn true false "emulator lock live (PID $owner)" none
    return
  fi
  if [ "$NO_FIX" = true ]; then
    warn "stale emulator lock (owner ${owner:-unknown} dead) — remove $EMULATOR_LOCK_DIR"
    record emulator_lock warn false false "stale emulator lock" manual
    return
  fi
  rm -rf "$EMULATOR_LOCK_DIR"
  rm -f "$EMULATOR_OWNER_FILE"
  ok "stale emulator lock cleared"
  record emulator_lock warn true true "cleared stale emulator lock" auto
}

# 11. Long-running build detection (stale launchd / fastlane)
check_stale_build() {
  # find fastlane/xcodebuild that has been running > 900s
  local stale=""
  while read -r pid etime cmd; do
    [ -z "$pid" ] && continue
    # etime like "15:02" or "1-02:15:30"
    local total_sec
    if [[ "$etime" == *-* ]]; then
      local days=${etime%%-*}
      local rest=${etime#*-}
      total_sec=$((days * 86400 + $(echo "$rest" | awk -F: '{ if(NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }') ))
    else
      total_sec=$(echo "$etime" | awk -F: '{ if(NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }')
    fi
    if [ "${total_sec:-0}" -gt 900 ]; then
      stale+="pid=$pid age=${total_sec}s cmd=${cmd:0:60}\n"
    fi
  done < <(ps -axo pid=,etime=,command= | grep -E 'fastlane|xcodebuild' | grep -v grep)
  if [ -n "$stale" ]; then
    warn "long-running build procs (>15 min):"$'\n'"$(printf "$stale")"
    record stale_build warn false false "long-running build procs" manual
  else
    ok "no stale builds"
    record stale_build warn true false "no stale builds" none
  fi
}

# 12. Keychain reset hint (informational)
check_keychain_hint() {
  info "dev reinstall tip: 'xcrun simctl launch booted com.2pac.parentodo.dev --resetAuth' for fresh login"
  record keychain_hint info true false "resetAuth hint available" manual
}

# 13. dSYM project.yml config
check_dsym_config() {
  local yml="$IOS_DIR/project.yml"
  [ ! -f "$yml" ] && { info "skipping dsym_config (no project.yml)"; record dsym_config info true false "no project.yml" none; return; }
  if grep -q "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym" "$yml"; then
    ok "project.yml has dwarf-with-dsym"
    record dsym_config warn true false "dwarf-with-dsym set" none
  else
    warn "project.yml missing 'DEBUG_INFORMATION_FORMAT: dwarf-with-dsym' — crashlytics dSYM upload will fail"
    record dsym_config warn false false "dwarf-with-dsym missing" manual
  fi
}

# 14. Uncommitted parallel-session overlap
check_uncommitted_overlap() {
  local dirty_count
  dirty_count=$(cd "${REPO_TOPLEVEL:-.}" && git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  if [ "$dirty_count" -eq 0 ]; then
    ok "working tree clean"
    record uncommitted_overlap info true false "clean" none
    return
  fi
  # Check for other active claude/tmux/fastlane sessions touching this repo
  local other_sessions
  other_sessions=$(pgrep -fl "claude|fastlane|xcodebuild" 2>/dev/null | grep -v grep | grep -v "^$$ " | wc -l | tr -d ' ')
  if [ "$other_sessions" -gt 1 ]; then
    warn "$dirty_count uncommitted file(s) AND $other_sessions other dev procs — confirm you're not overwriting a parallel session (\`git status\`)"
    record uncommitted_overlap warn false false "uncommitted + parallel procs" manual
  else
    ok "$dirty_count uncommitted file(s); no parallel sessions"
    record uncommitted_overlap info true false "$dirty_count uncommitted" none
  fi
}

# ═══════════════════════════════════════════════════════════════════════════
# RUN
# ═══════════════════════════════════════════════════════════════════════════
check_repo_identity
# If repo identity failed, skip the rest — every other check depends on it
if [ ${#REFUSALS[@]} -gt 0 ]; then
  :
else
  check_worktree_consistency
  check_branch
  check_firebase_project
  check_plist_present
  check_xcodegen_fresh
  check_tokens_fresh
  check_localization_tables
  check_modularity_budgets
  check_script_tests
  check_dd_lock
  check_dd_usage
  check_spm_resolve
  check_emulator_lock
  check_stale_build
  check_keychain_hint
  check_dsym_config
  check_uncommitted_overlap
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
