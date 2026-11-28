# Sourced by local-build.sh before the test passes. Uses its log, REPO_DIR, IOS_DIR and DERIVED_DATA_PATH.
# build-slot.sh sources it for xcode_project_ready only, which uses none of them.

# Refuses, before any wait for a slot, an xcodebuild command that cannot build: its -project (or, with none, the
# folder it runs in, when that holds project.yml) has no generated project.pbxproj, or one older than the project.yml
# beside it. xcodebuild exits 74 on a missing project only after the lease: the imac waited 1.5 h for a slot first
# (2026-11-26). Usage: xcode_project_ready <label> <command...>. Prints the Fix and returns 2.
# Known limit: it compares mtimes only. A project.pbxproj newer than project.yml that misses a source file added since
# the last xcodegen generate (a merge that adds a test file) passes, and that file does not build. local-build.sh
# catches it (regenerate_project_if_stale compares the file set), and so does preflight (xcodegen_first_missing_source);
# a raw build-slot.sh run -- xcodebuild ... does not.
xcode_project_ready() {
  local label="$1" arg prev="" project="" xcodebuild=false dir pbx
  shift
  for arg in "$@"; do
    [ "${arg##*/}" != xcodebuild ] || xcodebuild=true
    [ "$prev" != -project ] || project="$arg"
    [ "$prev" != -workspace ] || return 0
    prev="$arg"
  done
  [ "$xcodebuild" = true ] || return 0
  if [ -n "$project" ]; then
    dir="$(dirname "$project")"
    pbx="$project/project.pbxproj"
  else
    [ -f project.yml ] || return 0
    dir="$PWD"
    pbx="$(ls -d ./*.xcodeproj/project.pbxproj 2>/dev/null | sed -n 1p)"
    [ -n "$pbx" ] || pbx="$PWD/<name>.xcodeproj/project.pbxproj"
  fi
  if [ ! -f "$pbx" ]; then
    echo "$label: $pbx is missing: this worktree has no generated Xcode project, so xcodebuild would exit 74, and only after the wait for a slot. Fix: if Parentodo/Resources/GoogleService-Info.plist is missing, copy GoogleService-Info-dev.plist (tracked, beside project.yml) to it, then run (cd $dir && xcodegen generate), then run the same command again." >&2
    return 2
  fi
  if [ -f "$dir/project.yml" ] && [ "$dir/project.yml" -nt "$pbx" ]; then
    echo "$label: $dir/project.yml is newer than $pbx, so the generated Xcode project can miss what project.yml now lists. Fix: run (cd $dir && xcodegen generate), then run the same command again." >&2
    return 2
  fi
}

# local-build checks these before it waits for a slot: after the wait, a missing plist or xcodegen would fail a run
# that waited for nothing.
xcode_build_prerequisites() {
  provision_google_service_plist
  command -v xcodegen >/dev/null 2>&1 && return 0
  log "ERROR: xcodegen is not installed, so the Xcode project cannot be generated. Fix: brew install xcodegen (or make setup INSTALL=1), then run the same command again." >&2
  exit 1
}

# XcodeGen rewrites Parentodo.xcodeproj on every run, and a new project.pbxproj mtime
# invalidates Xcode's cached build description (measured: +8.4 s on the next build).
# Regenerate only when project.yml, the xcodegen version, or the SET of project files
# changed. Build outputs and the generated project are excluded from the file set.
xcodegen_signature() {
  (
    cd "$IOS_DIR" || exit 1
    find . \
      \( -name '*.xcodeproj' -o -name build -o -name .derivedData -o -name .build \) -prune \
      -o -type f -print 2>/dev/null
    shasum project.yml 2>/dev/null
    xcodegen --version 2>/dev/null
  ) | LC_ALL=C sort | shasum | cut -d' ' -f1
}

# The plist is gitignored, so a fresh worktree starts without it. xcodegen snapshots
# resources at generate time; generating before the copy produces a project that never
# bundles it, and the app then crashes at launch with FirebaseCore I-COR000003.
# Its one source is the tracked dev plist of the same checkout. An existing plist is kept: the
# [Firebase] build phase copies the dev or prod plist over it whenever Xcode runs that phase.
# A symlink or a non-file at either path is refused: cp would write through the link or into
# the directory, or copy a file from outside the checkout.
provision_google_service_plist() {
  local plist="$IOS_DIR/Parentodo/Resources/GoogleService-Info.plist"
  local source="$IOS_DIR/GoogleService-Info-dev.plist"
  local checkout folder up
  checkout="$(cd "$IOS_DIR" 2>/dev/null && pwd -P)" || checkout=""
  if [ -z "$checkout" ] || [ ! "$(dirname "$checkout")" -ef "$REPO_DIR" ]; then
    log "ERROR: $IOS_DIR is missing or resolves outside $REPO_DIR, so the plist cannot be provisioned in it" >&2
    log "Fix: git -C $REPO_DIR checkout -- parentodo-ios (it puts the tracked folder back in place of a symlink), then run the same command again." >&2
    exit 1
  fi
  folder="$(cd "$IOS_DIR/Parentodo/Resources" 2>/dev/null && pwd -P)" || folder=""
  # -ef compares inodes: pwd -P keeps the letter case a link was written in, and the disk ignores case.
  up="$folder"
  while [ "${#up}" -gt 1 ]; do
    up="$(dirname "$up")"
    if [ "$up" -ef "$checkout" ]; then break; fi
  done
  if [ ! "$up" -ef "$checkout" ]; then
    log "ERROR: $IOS_DIR/Parentodo/Resources is missing or resolves outside $IOS_DIR, so the plist cannot be provisioned in it" >&2
    log "Fix: git -C $IOS_DIR checkout -- Parentodo (it puts the tracked folders back in place of a symlink), then run the same command again." >&2
    exit 1
  fi
  if [ -L "$plist" ] || { [ -e "$plist" ] && [ ! -f "$plist" ]; }; then
    log "ERROR: $plist is a symlink or not a regular file, so it cannot be provisioned" >&2
    log "Fix: rm -rf -- $plist (it is gitignored), then run the same command again." >&2
    exit 1
  fi
  if [ -f "$plist" ]; then
    return 0
  fi
  if [ -L "$source" ]; then
    log "ERROR: the source $source is a symlink; git tracks it as a regular file" >&2
    log "Fix: git -C $REPO_DIR checkout -- parentodo-ios/GoogleService-Info-dev.plist, then run the same command again." >&2
    exit 1
  fi
  if [ -f "$source" ]; then
    cp "$source" "$plist"
    log "Provisioned $plist from $source"
    return 0
  fi
  log "ERROR: missing $plist, and its source $source is missing too" >&2
  log "Fix: git -C $REPO_DIR checkout -- parentodo-ios/GoogleService-Info-dev.plist (it is tracked), then run the same command again." >&2
  exit 1
}

assert_generated_project_references_plist() {
  local pbxproj="$IOS_DIR/Parentodo.xcodeproj/project.pbxproj"
  [ -f "$pbxproj" ] || return 0
  if grep -q 'GoogleService-Info.plist' "$pbxproj"; then
    return 0
  fi
  log "ERROR: generated project does not reference GoogleService-Info.plist" >&2
  log "Delete Parentodo.xcodeproj and run this script again once the plist is in place." >&2
  exit 1
}

regenerate_project_if_stale() {
  local pbxproj="$IOS_DIR/Parentodo.xcodeproj/project.pbxproj"
  local stamp="$DERIVED_DATA_PATH/.xcodegen.signature"
  local signature
  signature="$(xcodegen_signature || true)"
  if [ "${MERGE_GATE:-false}" != true ] && [ -n "$signature" ] && [ -f "$pbxproj" ] && [ -f "$stamp" ] \
     && [ "$(cat "$stamp" 2>/dev/null)" = "$signature" ]; then
    log "Xcode project matches project.yml and the project file set; skipping xcodegen"
    return 0
  fi
  log "Regenerating Xcode project..."
  (cd "$IOS_DIR" && xcodegen generate)
  assert_generated_project_references_plist
  if [ -n "$signature" ]; then
    printf '%s\n' "$signature" > "$stamp"
  fi
}
