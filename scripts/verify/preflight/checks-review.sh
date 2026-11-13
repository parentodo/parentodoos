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
  if [ "$hooks" != "scripts/build/git-hooks" ]; then
    if [ "$NO_FIX" = true ]; then
      warn "review gate is not armed; run scripts/install-git-hooks.sh"
      record review_gate warn false false "review gate not armed" "scripts/install-git-hooks.sh"
      return
    fi
    if ! "$root/scripts/build/install-git-hooks.sh" >/dev/null 2>&1; then
      warn "could not arm the review gate; run scripts/install-git-hooks.sh"
      record review_gate warn false false "review gate install failed" "scripts/install-git-hooks.sh"
      return
    fi
    installed=true
  fi
  if [ ! -x "$root/scripts/build/git-hooks/pre-merge-commit" ]; then
    warn "review gate hook is missing or not executable"
    record review_gate warn false false "pre-merge-commit hook missing" "chmod +x scripts/build/git-hooks/pre-merge-commit"
    return
  fi
  if [ "$installed" = true ]; then
    ok "review gate armed (core.hooksPath=scripts/build/git-hooks)"
    record review_gate refuse true true "review gate installed" none
  else
    ok "review gate armed (core.hooksPath=scripts/build/git-hooks)"
    record review_gate refuse true false "review gate armed" none
  fi
}

check_merge_receipts() {
  local merges missing=0 sha gate_sha
  gate_sha="$(git -C "$REPO_TOPLEVEL" log --format=%H --reverse -- scripts/review/review-receipt.sh 2>/dev/null | head -1)"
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
    if ! ( cd "$REPO_TOPLEVEL" && ./scripts/review/review-receipt.sh verify-report "$merged_head" >/dev/null 2>&1 ); then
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
