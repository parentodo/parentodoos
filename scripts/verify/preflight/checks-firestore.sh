# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record). Firestore-side checks live here so
# checks.sh stays under the 500-line scripts-sh modularity budget.

# 4b. Firestore index parity — every named database holds the indexes the file declares
# A named database can exist with rules deployed and zero composite indexes; the
# collection-group queries then fail with FAILED_PRECONDITION at run time. On
# 2026-11-08 parentodo-prod had 0 of 11 and the anchor resumer failed every tick.
check_firestore_index_parity() {
  local root="${REPO_TOPLEVEL:-.}" declared dbs db live missing="" unknown="" out rc
  local indexes_file="$root/firestore.indexes.json" firebase_file="$root/firebase.json"
  if [ ! -f "$indexes_file" ] || [ ! -f "$firebase_file" ]; then
    info "skipping firestore_index_parity (no firestore config)"
    record firestore_index_parity info true false "skipped: no firestore config" none
    return
  fi
  if ! command -v gcloud >/dev/null 2>&1; then
    info "skipping firestore_index_parity (gcloud missing)"
    record firestore_index_parity info true false "skipped: gcloud missing" none
    return
  fi
  declared="$(python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1])).get("indexes",[])))' "$indexes_file" 2>/dev/null)" || declared=""
  dbs="$(python3 -c 'import json,sys;print(" ".join(c["database"] for c in json.load(open(sys.argv[1]))["firestore"] if c.get("database") and c["database"] != "(default)"))' "$firebase_file" 2>/dev/null)" || dbs=""
  if [ -z "$declared" ] || [ -z "$dbs" ]; then
    info "skipping firestore_index_parity (unreadable firestore config)"
    record firestore_index_parity info true false "skipped: unreadable config" none
    return
  fi
  for db in $dbs; do
    out="$(gcloud firestore indexes composite list --project "$EXPECTED_FIREBASE_PROJECT" --database "$db" --format='value(name)' 2>/dev/null)"; rc=$?
    if [ "$rc" -ne 0 ]; then unknown="$unknown $db"; continue; fi
    live="$(printf '%s' "$out" | grep -c .)"
    if [ "$live" -lt "$declared" ]; then missing="$missing $db($live/$declared)"; fi
  done
  if [ -n "$missing" ]; then
    warn "firestore index drift:$missing — deploy with: firebase deploy --only firestore:<db>"
    record firestore_index_parity warn false false "index drift:$missing" manual
    return
  fi
  ok "firestore index parity (${declared} per database${unknown:+, unchecked:$unknown})"
  record firestore_index_parity info true false "parity ok (${declared} per database)" none
}
