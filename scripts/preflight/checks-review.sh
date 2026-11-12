# review_gate: the merge gate is repo-local git config, so a fresh clone is
# unprotected until something arms it. Arming here means every checkout that
# builds is protected without anyone remembering to run the installer.
check_review_gate() {
  local root="${REPO_TOPLEVEL:-.}" hooks installed=false
  if ! git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
    info "skipping review_gate (not a git checkout)"
    record review_gate info true false "skipped: not a git checkout" none
    return
  fi
  hooks="$(git -C "$root" config --get core.hooksPath 2>/dev/null || true)"
  if [ "$hooks" != "scripts/git-hooks" ]; then
    if [ "$NO_FIX" = true ]; then
      warn "review gate is not armed; run scripts/install-git-hooks.sh"
      record review_gate warn false false "review gate not armed" "scripts/install-git-hooks.sh"
      return
    fi
    if ! "$root/scripts/install-git-hooks.sh" >/dev/null 2>&1; then
      warn "could not arm the review gate; run scripts/install-git-hooks.sh"
      record review_gate warn false false "review gate install failed" "scripts/install-git-hooks.sh"
      return
    fi
    installed=true
  fi
  if [ ! -x "$root/scripts/git-hooks/pre-merge-commit" ]; then
    warn "review gate hook is missing or not executable"
    record review_gate warn false false "pre-merge-commit hook missing" "chmod +x scripts/git-hooks/pre-merge-commit"
    return
  fi
  if [ "$installed" = true ]; then
    ok "review gate armed (core.hooksPath=scripts/git-hooks)"
    record review_gate refuse true true "review gate installed" none
  else
    ok "review gate armed (core.hooksPath=scripts/git-hooks)"
    record review_gate refuse true false "review gate armed" none
  fi
}
