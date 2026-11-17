# Sourced by local-build.sh before the test passes. Uses its log, IOS_DIR and DERIVED_DATA_PATH.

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
require_google_service_plist() {
  local plist="$IOS_DIR/Parentodo/Resources/GoogleService-Info.plist"
  if [ -f "$plist" ]; then
    return 0
  fi
  log "ERROR: missing $plist" >&2
  log "Copy it from the primary checkout before building; copying it later cannot fix an already generated project." >&2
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
  if [ -n "$signature" ] && [ -f "$pbxproj" ] && [ -f "$stamp" ] \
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
