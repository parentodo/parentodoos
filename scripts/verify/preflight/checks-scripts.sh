#!/bin/bash
# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record). Script-tree checks live here so
# checks.sh stays under the 500-line scripts-sh modularity budget.

check_script_references() {
  local out
  if out="$(cd "$REPO_TOPLEVEL" && node scripts/verify/check-script-references.js 2>&1)"; then
    ok "every script is referenced or allowlisted with a reason"
    record script_references refuse true false "script references ok" none
  else
    warn "a script has no caller: $(echo "$out" | grep -c '^  scripts/') file(s)"
    record script_references warn false false "$(echo "$out" | grep '^  scripts/' | tr '\n' ' ')" "scripts/verify/script-references-allowlist.json"
    echo "$out" | sed 's/^/    /' | head -8
  fi
}
