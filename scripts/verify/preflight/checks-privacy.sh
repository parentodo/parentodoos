# Runs the privacy scan (scripts/verify/privacy-code-scan.js) on every preflight. It has no stamp of its own and does
# not ride the script-test stamp, whose digest leaves out the app Sources the scan reads, so an edit to one Swift file
# is scanned on the next run (about 100 ms).
check_privacy_code() {
  local root="${REPO_TOPLEVEL:-.}" output
  if [ ! -f "$root/scripts/verify/privacy-code-scan.js" ]; then
    err "scripts/verify/privacy-code-scan.js is missing, so nothing checks the app for tracking or location use"
    record privacy_code refuse false false "privacy-code-scan.js missing" manual
    return
  fi
  if output=$(cd "$root" && node scripts/verify/privacy-code-scan.js 2>&1); then
    ok "the app takes on no tracking or location use"
    record privacy_code refuse true false "no tracking or location use" none
  else
    err "the app takes on tracking or location use, or the scan could not run"
    printf '%s\n' "$output" >&2
    record privacy_code refuse false false "tracking or location use found" manual
  fi
}
