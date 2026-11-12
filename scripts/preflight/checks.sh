# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record) and the REFUSALS array.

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
  if (cd "$root" && node --test scripts/local-build.test.js scripts/local-build-emulator.test.js scripts/check-modularity.test.js scripts/preflight-doctor.test.js scripts/generate-tokens.test.js scripts/check-split-equivalence.test.js scripts/check-schemes.test.js scripts/check-functions-runtime.test.js scripts/check-functions-telemetry.test.js scripts/check-siri-dialogs.test.js parentodo-ios/scripts/gate-stamp.test.js >/dev/null 2>&1); then
    ok "script tests pass"
    record script_tests warn true false "script tests pass" none
    return
  fi
  warn "a script test failed; run 'node --test scripts/local-build.test.js scripts/check-modularity.test.js' to see it"
  record script_tests refuse false false "script test failed" manual
}

# 6f. Split equivalence — a behaviour-preserving split must not drop a test
check_split_equivalence() {
  local root="${REPO_TOPLEVEL:-.}"
  if ! command -v node >/dev/null 2>&1; then
    warn "node not installed; cannot verify split equivalence"
    record split_equivalence warn false false "node not installed" manual
    return
  fi
  local base
  base=$(cd "$root" && git merge-base HEAD dev/build 2>/dev/null || true)
  if [ -z "$base" ]; then
    info "skipping split_equivalence (no dev/build merge base)"
    record split_equivalence info true false "skipped: no merge base" none
    return
  fi
  local out
  if out=$(cd "$root" && node scripts/check-split-equivalence.js "$base" HEAD 2>&1); then
    ok "no test dropped since $(cd "$root" && git rev-parse --short "$base")"
    record split_equivalence refuse true false "split equivalent" none
    return
  fi
  printf '%s\n' "$out" | grep -E 'ERROR' | head -5 | sed 's/^\[split-equivalence\]/[preflight]/'
  warn "a test or suite struct went missing since the merge base; run node scripts/check-split-equivalence.js"
  record split_equivalence refuse false false "split equivalence broken" manual
}

# 6g. Scheme declarations — one explicit scheme stops xcodegen autocreating the other
check_scheme_declarations() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/parentodo-ios/project.yml" ]; then
    info "skipping scheme_declarations (project.yml missing)"
    record scheme_declarations info true false "skipped: no project.yml" none
    return
  fi
  if [ ! -f "$root/scripts/check-schemes.js" ]; then
    info "skipping scheme_declarations (checker missing)"
    record scheme_declarations info true false "skipped: no checker" none
    return
  fi
  if ! command -v node >/dev/null 2>&1; then
    warn "node not installed; cannot verify scheme declarations"
    record scheme_declarations warn false false "node not installed" manual
    return
  fi
  local out
  if out=$(cd "$root" && node scripts/check-schemes.js 2>&1); then
    ok "Parentodo and ParentodoUITests schemes declared; UI scheme carries the emulator offset"
    record scheme_declarations refuse true false "schemes declared" none
    return
  fi
  printf '%s\n' "$out" | grep -E 'ERROR' | head -5 | sed 's/^\[schemes\]/[preflight]/'
  warn "a scheme declaration is missing or misplaced; run node scripts/check-schemes.js"
  record scheme_declarations refuse false false "scheme declaration broken" manual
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
  local isolated
  isolated="$(derived_data_root)/wt-$WORKTREE_NAME"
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
  local worktree_dd_root="${CLEAN_WORKTREE_DERIVED_DATA_ROOT:-$(derived_data_root)}"
  local kb gb_int
  kb=$( { du -sk "$dd_root"/Parentodo-* "$worktree_dd_root"/wt-* 2>/dev/null || true; } | awk '{s+=$1} END {print s+0}')
  if [ -z "${CLEAN_WORKTREE_DERIVED_DATA_ROOT:-}" ] && [ "$worktree_dd_root" != /tmp ]; then
    kb=$((kb + $(du -sk /tmp/wt-* 2>/dev/null | awk '{s+=$1} END {print s+0}' || true)))
  fi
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

# 21. TLS trust — a dead CA override breaks fastlane match mid-deploy with a misleading error
check_tls_trust() {
  local var value
  for var in SSL_CERT_FILE CURL_CA_BUNDLE; do
    value="$(printenv "$var" 2>/dev/null || true)"
    [ -z "$value" ] && continue
    if [ ! -f "$value" ] || [ ! -s "$value" ]; then
      err "$var points at a missing or empty bundle: $value"
      record tls_trust refuse false false "$var -> $value (missing or empty)" manual
      return
    fi
    if ! grep -q "BEGIN CERTIFICATE" "$value" 2>/dev/null; then
      err "$var does not contain a PEM certificate bundle: $value"
      record tls_trust refuse false false "$var -> $value (no certificate)" manual
      return
    fi
  done
  ok "TLS CA overrides are absent or valid"
  record tls_trust refuse true false "no broken CA override" none
}

# 22. Functions runtime — a decommissioned runtime fails the deploy after every gate passed
check_functions_runtime() {
  local root="${REPO_TOPLEVEL:-.}" out rc
  [ -f "$root/functions/package.json" ] || { info "skipping functions_runtime (no functions package)"; record functions_runtime info true false "skipped: no functions package" none; return; }
  [ -f "$root/scripts/check-functions-runtime.js" ] || { info "skipping functions_runtime (checker missing)"; record functions_runtime info true false "skipped: no checker" none; return; }
  out="$(cd "$root" && node scripts/check-functions-runtime.js 2>&1)"; rc=$?
  case "$rc" in
    0) ok "$out"; record functions_runtime refuse true false "runtime matches deploy" none ;;
    2) warn "$out"; record functions_runtime warn false false "no engines.node" manual ;;
    *) printf '%s\n' "$out" | grep -E 'ERROR' | head -3 | sed 's/^\[functions-runtime\]/[preflight]/'
       warn "functions runtime is not deployable; run node scripts/check-functions-runtime.js"
       record functions_runtime refuse false false "functions runtime not deployable" manual ;;
  esac
}

check_recorder_hygiene() {
  if "$SCRIPT_DIR/check-recorder-hygiene.sh" >/dev/null 2>&1; then ok "one recorder per simulator (record-proof.sh)"; record recorder_hygiene refuse true false "recorder hygiene ok" none
  else warn "a recorder runs outside record-proof.sh; stop it and re-record"; record recorder_hygiene warn false false "recorder outside record-proof.sh" manual; fi }

check_script_references() {
  local out
  if out="$(cd "$REPO_TOPLEVEL" && node scripts/check-script-references.js 2>&1)"; then
    ok "every script is referenced or allowlisted with a reason"
    record script_references refuse true false "script references ok" none
  else
    warn "a script has no caller: $(echo "$out" | grep -c '^  scripts/') file(s)"
    record script_references warn false false "$(echo "$out" | grep '^  scripts/' | tr '\n' ' ')" "scripts/script-references-allowlist.json"
    echo "$out" | sed 's/^/    /' | head -8
  fi
}

check_merge_receipts() {
  local merges missing=0 sha gate_sha
  gate_sha="$(git -C "$REPO_TOPLEVEL" log --format=%H --reverse -- scripts/review-receipt.sh 2>/dev/null | head -1)"
  merges="$(git -C "$REPO_TOPLEVEL" log --merges --first-parent -8 --format=%H dev/build 2>/dev/null || true)"
  [ -n "$merges" ] || { info "no merge commits on dev/build yet"; record merge_receipts info true false "no merges" none; return; }
  while IFS= read -r sha; do
    [ -n "$sha" ] || continue
    local merged_head
    merged_head="$(git -C "$REPO_TOPLEVEL" rev-parse --verify --quiet "$sha^2" || true)"
    if [ -z "$merged_head" ]; then
      info "skipping $(git -C "$REPO_TOPLEVEL" log -1 --format=%h "$sha"): not a two-parent merge"
      continue
    fi
    if [ -n "$gate_sha" ] && git -C "$REPO_TOPLEVEL" merge-base --is-ancestor "$merged_head" "$gate_sha" 2>/dev/null; then
      continue
    fi
    if ! ( cd "$REPO_TOPLEVEL" && ./scripts/review-receipt.sh verify-report "$merged_head" >/dev/null 2>&1 ); then
      missing=$((missing + 1))
      echo "    merge without a covering receipt: $(git -C "$REPO_TOPLEVEL" log -1 --oneline "$sha") (merged head ${merged_head:0:8})"
    fi
  done <<EOF
$merges
EOF
  if [ "$missing" -eq 0 ]; then
    ok "every recent merge carries a review receipt"
    record merge_receipts refuse true false "merges carry receipts" none
  else
    warn "$missing recent merge(s) carry no review receipt; a merge bypassed the hook (--no-verify)"
    record merge_receipts warn false false "$missing merge(s) without receipt" "scripts/install-git-hooks.sh"
  fi
}

# ═══════════════════════════════════════════════════════════════════════════
# RUN
# ═══════════════════════════════════════════════════════════════════════════
