# Sourced by scripts/preflight-doctor.sh. `firebase use` can print 'login?'
# under gate load (a transient auth/config miss), so the active read and the
# switch each retry a bounded number of times before the check refuses.
read_firebase_active() {
  local attempts="$1" delay="$2" attempt out active
  for (( attempt = 1; attempt <= attempts; attempt++ )); do
    out="$(cd "${REPO_TOPLEVEL:-.}" && firebase use 2>/dev/null || true)"
    active="$(printf '%s\n' "$out" | grep -Eo '[a-z0-9-]+ \(' | sed -n 1p | tr -d ' (' || true)"
    if [ -z "$active" ]; then
      # Fall back to parsing differently
      active="$(printf '%s\n' "$out" | tail -1 | awk '{print $NF}' | tr -d '()' || true)"
    fi
    case "$active" in
      ''|*'login?'*) ;;
      *) printf '%s\n' "$active"; return 0 ;;
    esac
    if [ "$attempt" -lt "$attempts" ]; then sleep "$delay"; fi
  done
  printf '%s\n' "$active"
  return 1
}

check_firebase_project() {
  if ! command -v firebase >/dev/null 2>&1; then
    warn "firebase CLI not installed"
    record firebase_project warn false false "firebase CLI missing" manual
    return
  fi
  local attempts="${PREFLIGHT_FIREBASE_ATTEMPTS:-3}"
  local delay="${PREFLIGHT_FIREBASE_RETRY_DELAY:-2}"
  local active
  active="$(read_firebase_active "$attempts" "$delay" || true)"
  if [ "$active" = "$EXPECTED_FIREBASE_PROJECT" ]; then
    ok "firebase project=$active"
    record firebase_project refuse true false "firebase project=$active" none
    return
  fi
  if [ "$NO_FIX" = true ]; then
    err "firebase project='$active' (expected $EXPECTED_FIREBASE_PROJECT) after $attempts attempts — rerun without --no-fix"
    record firebase_project refuse false false "firebase project mismatch: $active after $attempts attempts" manual
    return
  fi
  say "fixing: firebase use $EXPECTED_FIREBASE_PROJECT"
  local attempt switched=false
  for (( attempt = 1; attempt <= attempts; attempt++ )); do
    if (cd "${REPO_TOPLEVEL:-.}" && firebase use "$EXPECTED_FIREBASE_PROJECT") >/dev/null 2>&1; then
      switched=true
      break
    fi
    if [ "$attempt" -lt "$attempts" ]; then sleep "$delay"; fi
  done
  if [ "$switched" = true ]; then
    ok "firebase project fixed → $EXPECTED_FIREBASE_PROJECT"
    record firebase_project refuse true true "switched firebase to $EXPECTED_FIREBASE_PROJECT" auto
  else
    err "failed to switch firebase project after $attempts attempts (was '$active')"
    record firebase_project refuse false false "failed to switch firebase project after $attempts attempts" manual
  fi
}
