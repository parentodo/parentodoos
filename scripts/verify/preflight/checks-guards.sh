# Sourced by scripts/verify/preflight-doctor.sh; uses the caller's helpers (ok, info, err, record).
# Rows that stop a lane before a build runs on a tree that cannot build.

# functions/node_modules — without it every functions test and the emulator suite die with a misleading error
check_functions_dependencies() {
  local root="${REPO_TOPLEVEL:-.}" modules lock
  modules="$root/functions/node_modules"
  lock="$root/functions/package-lock.json"
  if [ ! -f "$root/functions/package.json" ]; then
    info "skipping functions_dependencies (no functions package)"
    record functions_dependencies info true false "skipped: no functions package" none
    return
  fi
  source "$SCRIPT_DIR/../build/lib/functions-deps.sh"
  # An install for another package-lock.json is not current: the gate (50-functions-tests.sh) refuses it, and
  # local-build's functions phase ran on its old deps (review of 2e8c8d06).
  if functions_deps_installed "$modules" && ! functions_deps_stale "$modules" "$lock"; then
    ok "$FUNCTIONS_DEPS_OK"
    record functions_dependencies refuse true false "$FUNCTIONS_DEPS_OK" none
    return
  fi
  # Only a link or an empty folder is replaced; a folder with files is someone's install and stays.
  if [ "$NO_FIX" = false ] && [ "$IS_WORKTREE" = true ] && [ -n "$MAIN_REPO_DIR" ] \
     && functions_deps_installed "$MAIN_REPO_DIR/functions/node_modules" \
     && ! functions_deps_stale "$MAIN_REPO_DIR/functions/node_modules" "$lock" \
     && { [ -L "$modules" ] || [ ! -e "$modules" ] || rmdir "$modules" 2>/dev/null; }; then
    ln -sfn "$MAIN_REPO_DIR/functions/node_modules" "$modules"
    ok "functions/node_modules linked from the main repo"
    record functions_dependencies refuse true true "linked functions/node_modules from the main repo" auto
    return
  fi
  if functions_deps_stale "$modules" "$lock"; then
    err "$FUNCTIONS_DEPS_STALE"
    record functions_dependencies refuse false false "$FUNCTIONS_DEPS_STALE" manual
    return
  fi
  err "$FUNCTIONS_DEPS_MISSING"
  record functions_dependencies refuse false false "$FUNCTIONS_DEPS_MISSING" manual
}

# The first .swift file on disk that the generated project at $1 does not list.
xcodegen_first_missing_source() {
  (cd "$root/$IOS_SUBDIR" && find Parentodo/Sources ParentodoTests ParentodoUITests -name '*.swift' -print0 2>/dev/null \
    | while IFS= read -r -d '' f; do grep -F -e "/* $(basename "$f") " -- "$1" >/dev/null || printf '%s\n' "$f"; done | sed -n 1p)
}

# Every .swift file on disk must be in the generated Xcode project, or the build silently omits it.
# The project is generated and ignored, so a checkout that gained a file since its last generate (a reused worktree)
# is regenerated here; check_xcodegen_fresh regenerates only when the plist copy is stale. A missing plist does not
# stop the generate: project.yml lists the Resources copy as optional, so the project bundles it once the [Firebase]
# build phase writes it (parentodo-ios/scripts/project-yml-resources.test.js), and plist_present refuses a missing
# source plist in its own row.
check_xcodegen_sources() {
  local root="${REPO_TOPLEVEL:-.}" pbx missing msg xcodegen="${PREFLIGHT_XCODEGEN:-xcodegen}"
  pbx="$root/$IOS_SUBDIR/Parentodo.xcodeproj/project.pbxproj"
  if [ ! -f "$pbx" ]; then
    info "skipping xcodegen_sources (project not generated yet)"
    record xcodegen_sources info true false "skipped: no generated project" none
    return
  fi
  missing="$(xcodegen_first_missing_source "$pbx")"
  if [ -z "$missing" ]; then
    ok "every .swift file is in the generated Xcode project"
    record xcodegen_sources refuse true false "all sources in pbxproj" none
    return
  fi
  msg="$missing is not in the generated Xcode project. Run: cd $IOS_SUBDIR && xcodegen generate"
  if [ "$NO_FIX" = false ] && ! command -v "$xcodegen" >/dev/null 2>&1; then
    msg="$missing is not in the generated Xcode project, and xcodegen is not installed. Run: brew install xcodegen && cd $IOS_SUBDIR && xcodegen generate"
  elif [ "$NO_FIX" = false ]; then
    say "fixing: xcodegen generate ($missing is not in the generated Xcode project)"
    if ! (cd "$root/$IOS_SUBDIR" && "$xcodegen" generate >/dev/null 2>&1); then
      msg="xcodegen generate failed while adding $missing to the Xcode project. Run: cd $IOS_SUBDIR && xcodegen generate, and fix the error it prints"
    else
      missing="$(xcodegen_first_missing_source "$pbx")"
      if [ -z "$missing" ]; then
        ok "xcodegen regenerated; every .swift file is in the generated Xcode project"
        record xcodegen_sources refuse true true "regenerated the Xcode project: it did not list every .swift file" auto
        return
      fi
      msg="$missing is not in the Xcode project even after xcodegen generate. Fix: add its folder to the target sources in $IOS_SUBDIR/project.yml"
    fi
  fi
  err "$msg"
  record xcodegen_sources refuse false false "$msg" manual
}
