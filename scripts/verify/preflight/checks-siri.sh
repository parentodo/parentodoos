
check_siri_dialogs() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/scripts/verify/check-siri-dialogs.js" ]; then
    info "skipping siri_dialogs (checker missing)"
    record siri_dialogs info true false "skipped: no checker" none
    return
  fi
  if ! command -v node >/dev/null 2>&1; then
    warn "node not installed; cannot verify Siri dialog tables"
    record siri_dialogs warn false false "node not installed" manual
    return
  fi
  local output
  if output=$(cd "$root" && node scripts/verify/check-siri-dialogs.js 2>&1); then
    ok "Siri dialog tables cover every shipped localization"
    record siri_dialogs refuse true false "siri dialogs complete" none
  else
    err "Siri dialog tables incomplete; add Siri.strings for the new language"
    printf '%s\n' "$output" >&2
    record siri_dialogs refuse false false "siri dialog tables incomplete" manual
  fi
}
