# Sourced by build/lib/test-passes.sh. Lets the unit pass skip the render and
# felt suites in build/render-suites.txt while their inputs match the last
# unit pass that ran them and passed in this worktree with this toolchain.
# Every failure to compute the key runs everything.

source "$SCRIPT_DIR/lib/input-digest.sh"

RENDER_SUITES_MANIFEST="$SCRIPT_DIR/render-suites.txt"
RENDER_SKIP_FLAGS=()
RENDER_SKIP_DIGEST=""
RENDER_SKIP_STAMP=""

render_manifest_entries() {
  awk -v kind="$1" '$1 == kind && NF == 2 { print $2 }' "$RENDER_SUITES_MANIFEST"
}

# Xcode version plus the simulator's runtime and model. The UDID is left out:
# build slots lease different devices of the same model.
render_toolchain() {
  local simulator_id="$1" xcode devices device
  xcode="$(xcodebuild -version 2>/dev/null)" && [ -n "$xcode" ] || return 1
  # Read the whole list first: awk stops at the match, and a writer cut off
  # mid-pipe would fail the call under pipefail (SIGPIPE).
  devices="$(xcrun simctl list devices 2>/dev/null)" || return 1
  device="$(awk -v id="($simulator_id)" '
    /^-- / { runtime = $0; next }
    id != "()" && index($0, id) {
      line = $0
      sub(/[[:space:]]+\([0-9A-Fa-f-]+\)[[:space:]]+\([^()]*\)[[:space:]]*$/, "", line)
      sub(/^[[:space:]]+/, "", line)
      print runtime " " line
      found = 1
      exit
    }
    END { exit !found }' <<< "$devices")" || return 1
  printf '%s\n%s\n' "$xcode" "$device"
}

# Tracked and untracked (not ignored) files under the manifest's input paths.
render_input_files() {
  local repo="$1" inputs=() path
  while IFS= read -r path; do
    [ -n "$path" ] && inputs+=("$path")
  done < <(render_manifest_entries input)
  [ "${#inputs[@]}" -gt 0 ] || return 1
  (
    set -o pipefail
    cd "$repo" &&
    git -c core.quotePath=false ls-files -co --exclude-standard -- "${inputs[@]}" |
      perl -ne 'chomp; print "$_\n" if -f $_' |
      LC_ALL=C sort -u
  )
}

# render_digest <repo> <simulator id>: prints the key, or fails with a reason on
# stderr. A suite declared outside the input paths fails it, since an edit to
# that suite would not change the key.
render_digest() {
  local repo="$1" simulator_id="$2" toolchain files suites suite declared file
  toolchain="$(render_toolchain "$simulator_id")" || {
    echo "$LOG_PREFIX render suites: could not read the Xcode version or simulator $simulator_id" >&2
    return 1
  }
  suites="$(render_manifest_entries suite)" && [ -n "$suites" ] || {
    echo "$LOG_PREFIX render suites: no suites in $RENDER_SUITES_MANIFEST" >&2
    return 1
  }
  files="$(render_input_files "$repo")" && [ -n "$files" ] || {
    echo "$LOG_PREFIX render suites: could not list their input files" >&2
    return 1
  }
  for suite in $suites; do
    declared="$(cd "$repo" && grep -rlE \
      "^[[:space:]]*(@MainActor[[:space:]]+)?(final[[:space:]]+)?(class|struct)[[:space:]]+${suite}([^A-Za-z0-9_]|\$)" \
      parentodo-ios/ParentodoTests 2>/dev/null)" || {
      echo "$LOG_PREFIX render suites: $suite is not declared in parentodo-ios/ParentodoTests" >&2
      return 1
    }
    while IFS= read -r file; do
      grep -qxF "$file" <<< "$files" || {
        echo "$LOG_PREFIX render suites: $suite is declared in $file, outside the input paths" >&2
        return 1
      }
    done <<< "$declared"
  done
  printf '%s\n' "$files" | input_digest "$repo" "$toolchain
$(cat "$RENDER_SUITES_MANIFEST")"
}

# render_skip_prepare <repo> <simulator id> <force full run: true|false>: fills
# RENDER_SKIP_FLAGS when the key matches the stamp, and otherwise remembers the
# key so render_skip_record_pass can stamp it. Outside a git checkout it does
# nothing, so the unit pass runs exactly as before.
render_skip_prepare() {
  local repo="$1" simulator_id="$2" force="$3" stamp digest line suite
  RENDER_SKIP_FLAGS=()
  RENDER_SKIP_DIGEST=""
  RENDER_SKIP_STAMP=""
  stamp="$(input_stamp_path "$repo" parentodo-render-suites.stamp)"
  [ -n "$stamp" ] || return 0
  if ! digest="$(render_digest "$repo" "$simulator_id")" || [ -z "$digest" ]; then
    log "render suites run: their input digest could not be computed"
    return 0
  fi
  RENDER_SKIP_STAMP="$stamp"
  RENDER_SKIP_DIGEST="$digest"
  if [ "$force" = true ]; then
    log "render suites run: --no-skip"
    return 0
  fi
  line="$(cat "$stamp" 2>/dev/null || true)"
  if [ -z "$line" ] || [ "${line%% *}" != "$digest" ]; then
    log "render suites run: inputs changed since the last passing unit pass, or none recorded"
    return 0
  fi
  for suite in $(render_manifest_entries suite); do
    RENDER_SKIP_FLAGS+=("-skip-testing:ParentodoTests/$suite")
  done
  # A run that skipped them proves nothing new about them, so the stamp keeps its time.
  RENDER_SKIP_DIGEST=""
  log "render suites skipped: inputs unchanged since ${line#* } (${#RENDER_SKIP_FLAGS[@]} suites; --no-skip runs them)"
}

# Called after a passing unit pass that ran the render suites. A tree edited
# while the tests ran gets no stamp, so the next run covers the edit.
render_skip_record_pass() {
  local repo="$1" simulator_id="$2" now
  [ -n "$RENDER_SKIP_DIGEST" ] && [ -n "$RENDER_SKIP_STAMP" ] || return 0
  now="$(render_digest "$repo" "$simulator_id" 2>/dev/null)" || now=""
  if [ "$now" != "$RENDER_SKIP_DIGEST" ]; then
    log "render suites: inputs changed during the unit pass; no stamp written"
    return 0
  fi
  printf '%s %s\n' "$RENDER_SKIP_DIGEST" "$(date '+%Y-%m-%d %H:%M:%S')" > "$RENDER_SKIP_STAMP" 2>/dev/null || true
}
