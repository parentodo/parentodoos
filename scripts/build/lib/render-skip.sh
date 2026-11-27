# Sourced by build/lib/test-passes.sh. Lets the unit pass skip the render and
# felt suites in build/render-suites.txt while their inputs match the last
# unit pass that ran them and passed in this worktree with this toolchain.
# Each manifest group has its own key and stamp. Every failure to compute a
# group's key runs that group, except the felt-scroll group, which is off
# unless PARENTODO_FELT_SCROLL=1 (owner decision 2026-11-22). The merge gate
# (MERGE_GATE=true) reads no stamp, since a stamp is a file its own user can
# write, but a passing gate still records one for lane builds.

source "$SCRIPT_DIR/lib/input-digest.sh"

RENDER_SUITES_MANIFEST="$SCRIPT_DIR/render-suites.txt"
RENDER_SKIP_FLAGS=()
# Owner decision 2026-11-22: the felt scroll group is off unless
# PARENTODO_FELT_SCROLL=1. --no-skip alone does not turn it on. With the opt-in
# the group follows its own stamp, and --no-skip forces it over a matching one.
FELT_SCROLL_GROUP="felt-scroll"
# Groups that ran, and their keys, for render_skip_record_pass to stamp.
RENDER_STAMP_GROUPS=()
RENDER_STAMP_DIGESTS=()

render_groups() {
  awk '$1 == "group" && NF == 2 { print $2 }' "$RENDER_SUITES_MANIFEST"
}

# render_manifest_entries <group> <suite|input>
render_manifest_entries() {
  awk -v group="$1" -v kind="$2" '
    $1 == "group" { current = $2; next }
    current == group && $1 == kind && NF == 2 { print $2 }' "$RENDER_SUITES_MANIFEST"
}

# The group's own lines, so editing one group's list does not rerun the other.
render_group_lines() {
  awk -v group="$1" '
    $1 == "group" { current = $2 }
    current == group && $0 !~ /^[[:space:]]*#/ && NF { print }' "$RENDER_SUITES_MANIFEST"
}

render_stamp_name() {
  printf 'parentodo-render-suites.%s.stamp\n' "$1"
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

# Tracked and untracked (not ignored) files matching the group's input pathspecs.
render_input_files() {
  local repo="$1" group="$2" inputs=() path
  while IFS= read -r path; do
    [ -n "$path" ] && inputs+=("$path")
  done < <(render_manifest_entries "$group" input)
  [ "${#inputs[@]}" -gt 0 ] || return 1
  (
    set -o pipefail
    cd "$repo" &&
    git -c core.quotePath=false ls-files -co --exclude-standard -- "${inputs[@]}" |
      perl -ne 'chomp; print "$_\n" if -f $_' |
      LC_ALL=C sort -u
  )
}

# render_digest <repo> <group> <toolchain>: prints the group's key, or fails
# with a reason on stderr. A suite that ParentodoTests no longer declares, or
# declares in a file outside the group's inputs, fails it: a rename would leave
# a skip flag that matches nothing, and an edit to that file would not change
# the key.
render_digest() {
  local repo="$1" group="$2" toolchain="$3" files suites suite declared file
  suites="$(render_manifest_entries "$group" suite)" && [ -n "$suites" ] || {
    echo "$LOG_PREFIX render suites: group $group has no suites in $RENDER_SUITES_MANIFEST" >&2
    return 1
  }
  files="$(render_input_files "$repo" "$group")" && [ -n "$files" ] || {
    echo "$LOG_PREFIX render suites: could not list the input files of group $group" >&2
    return 1
  }
  for suite in $suites; do
    suite_decl="^[[:space:]]*(@MainActor[[:space:]]+)?(final[[:space:]]+)?(class|struct)[[:space:]]+${suite}([^A-Za-z0-9_]|\$)"
    declared="$(cd "$repo" && grep -rlE "$suite_decl" parentodo-ios/ParentodoTests 2>/dev/null)" || {
      echo "$LOG_PREFIX render suites: $suite is not declared in parentodo-ios/ParentodoTests" >&2
      return 1
    }
    while IFS= read -r file; do
      grep -qxF "$file" <<< "$files" || {
        echo "$LOG_PREFIX render suites: $suite is declared in $file, outside the inputs of group $group" >&2
        return 1
      }
    done <<< "$declared"
  done
  printf '%s\n' "$files" | input_digest "$repo" "$toolchain
$(render_group_lines "$group")"
}

# render_skip_prepare <repo> <simulator id> <force full run: true|false>: adds
# a group's suites to RENDER_SKIP_FLAGS when its key matches its stamp, and
# otherwise remembers the key so render_skip_record_pass can stamp it. Outside
# a git checkout it only applies the felt-scroll off switch.
render_skip_prepare() {
  local repo="$1" simulator_id="$2" force="$3" toolchain="" group digest line suite count read_stamp=true
  RENDER_SKIP_FLAGS=()
  RENDER_STAMP_GROUPS=()
  RENDER_STAMP_DIGESTS=()
  if [ "${PARENTODO_FELT_SCROLL:-0}" != 1 ]; then
    for suite in $(render_manifest_entries "$FELT_SCROLL_GROUP" suite); do
      RENDER_SKIP_FLAGS+=("-skip-testing:ParentodoTests/$suite")
    done
    log "felt scroll test is OFF by owner decision (2026-11-22); run it on purpose with PARENTODO_FELT_SCROLL=1 (add --no-skip to force it)"
  fi
  [ -n "$(input_stamp_path "$repo" probe)" ] || return 0
  toolchain="$(render_toolchain "$simulator_id")" || {
    echo "$LOG_PREFIX render suites: could not read the Xcode version or simulator $simulator_id" >&2
    toolchain=""
  }
  [ "$force" = true ] && log "render suites run: --no-skip"
  [ "${MERGE_GATE:-false}" = true ] && log "render suites run: the merge gate reads no render stamp"
  [ "$force" = true ] || [ "${MERGE_GATE:-false}" = true ] && read_stamp=false
  for group in $(render_groups); do
    [ "$group" = "$FELT_SCROLL_GROUP" ] && [ "${PARENTODO_FELT_SCROLL:-0}" != 1 ] && continue
    if [ -z "$toolchain" ] || ! digest="$(render_digest "$repo" "$group" "$toolchain")" || [ -z "$digest" ]; then
      log "render suites run: their input digest could not be computed (group $group)"
      continue
    fi
    line=""
    [ "$read_stamp" = false ] || line="$(cat "$(input_stamp_path "$repo" "$(render_stamp_name "$group")")" 2>/dev/null || true)"
    if [ -z "$line" ] || [ "${line%% *}" != "$digest" ]; then
      [ "$read_stamp" = false ] ||
        log "render suites run: inputs changed since the last passing unit pass, or none recorded (group $group)"
      RENDER_STAMP_GROUPS+=("$group")
      RENDER_STAMP_DIGESTS+=("$digest")
      continue
    fi
    # A run that skips them proves nothing new about them, so the stamp keeps its time.
    count=0
    for suite in $(render_manifest_entries "$group" suite); do
      RENDER_SKIP_FLAGS+=("-skip-testing:ParentodoTests/$suite")
      count=$((count + 1))
    done
    log "render suites skipped: inputs unchanged since ${line#* } (group $group, $count suites; --no-skip runs them)"
  done
}

# Called after a passing unit pass. Stamps each group that ran; a group whose
# inputs were edited while the tests ran gets no stamp, so the next run covers
# the edit.
render_skip_record_pass() {
  local repo="$1" simulator_id="$2" toolchain now i=0 group
  [ "${#RENDER_STAMP_GROUPS[@]}" -gt 0 ] || return 0
  toolchain="$(render_toolchain "$simulator_id")" || toolchain=""
  while [ "$i" -lt "${#RENDER_STAMP_GROUPS[@]}" ]; do
    group="${RENDER_STAMP_GROUPS[$i]}"
    now=""
    [ -z "$toolchain" ] || now="$(render_digest "$repo" "$group" "$toolchain" 2>/dev/null)" || now=""
    if [ "$now" != "${RENDER_STAMP_DIGESTS[$i]}" ]; then
      log "render suites: inputs changed during the unit pass; no stamp written (group $group)"
    else
      printf '%s %s\n' "$now" "$(date '+%Y-%m-%d %H:%M:%S')" \
        > "$(input_stamp_path "$repo" "$(render_stamp_name "$group")")" 2>/dev/null || true
    fi
    i=$((i + 1))
  done
}
