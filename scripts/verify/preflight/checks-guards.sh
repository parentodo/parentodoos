# Sourced by scripts/verify/preflight-doctor.sh; uses the caller's helpers (ok, info, err, record).
# Rows that stop a lane before a build runs on a tree that cannot build.

# functions/node_modules — without it every functions test and the emulator suite die with a misleading error
check_functions_dependencies() {
  local root="${REPO_TOPLEVEL:-.}"
  if [ ! -f "$root/functions/package.json" ]; then
    info "skipping functions_dependencies (no functions package)"
    record functions_dependencies info true false "skipped: no functions package" none
    return
  fi
  if [ -d "$root/functions/node_modules" ]; then
    ok "functions/node_modules present"
    record functions_dependencies refuse true false "functions/node_modules present" none
    return
  fi
  if [ "$NO_FIX" = false ] && [ "$IS_WORKTREE" = true ] && [ -n "$MAIN_REPO_DIR" ] && [ -d "$MAIN_REPO_DIR/functions/node_modules" ]; then
    ln -sfn "$MAIN_REPO_DIR/functions/node_modules" "$root/functions/node_modules"
    ok "functions/node_modules linked from the main repo"
    record functions_dependencies refuse true true "linked functions/node_modules from the main repo" auto
    return
  fi
  err "functions/node_modules missing. Run: cd functions && npm ci"
  record functions_dependencies refuse false false "functions/node_modules missing. Run: cd functions && npm ci" manual
}

# Every .swift file on disk must be in the generated Xcode project, or the build silently omits it
check_xcodegen_sources() {
  local root="${REPO_TOPLEVEL:-.}" pbx missing
  pbx="$root/$IOS_SUBDIR/Parentodo.xcodeproj/project.pbxproj"
  if [ ! -f "$pbx" ]; then
    info "skipping xcodegen_sources (project not generated yet)"
    record xcodegen_sources info true false "skipped: no generated project" none
    return
  fi
  missing="$(cd "$root/$IOS_SUBDIR" && find Parentodo/Sources ParentodoTests ParentodoUITests -name '*.swift' -print0 2>/dev/null \
    | while IFS= read -r -d '' f; do grep -qF "/* $(basename "$f") " "$pbx" || printf '%s\n' "$f"; done | head -5)"
  if [ -z "$missing" ]; then
    ok "every .swift file is in the generated Xcode project"
    record xcodegen_sources refuse true false "all sources in pbxproj" none
    return
  fi
  err "$(printf '%s' "$missing" | head -1) is not in the generated Xcode project. Run: cd $IOS_SUBDIR && xcodegen generate"
  record xcodegen_sources refuse false false "$(printf '%s' "$missing" | head -1) is not in the generated Xcode project. Run: cd $IOS_SUBDIR && xcodegen generate" manual
}
