# The git metadata review-receipt.sh reads: GIT_DIR_ABS, COMMON_DIR, GRAFTS and SHALLOW_FLAG.
# One git process reads every value; the order it prints is pinned in review-receipt-git-budget.test.js.
# A parent that already read them passes them in PARENTODO_GIT_META. It counts only when the files on disk show it is
# the repository of this working directory, with no grafts and no shallow file; any other value (forged, stale, or of
# another clone) is ignored and git is asked, so it can neither move the receipt store nor hide a GRAFTS or SHALLOW
# refusal.
git_meta_is_ours() {
  local git_dir common grafts shallow dir line
  IFS=$'\n' read -r -d '' git_dir common grafts shallow <<<"$1" || true
  # Each moves the repository, the grafts or the shallow file away from what the walk below sees.
  [ -z "${GIT_DIR:-}${GIT_COMMON_DIR:-}${GIT_GRAFT_FILE:-}${GIT_SHALLOW_FILE:-}" ] || return 1
  [ "$grafts" = "$common/info/grafts" ] && [ "$shallow" = false ] && [ ! -e "$common/shallow" ] || return 1
  dir="$(pwd -P)"
  case "$dir/" in "$git_dir"/* | "$common"/*) return 1 ;; esac
  while [ -n "$dir" ] && [ ! -e "$dir/.git" ]; do dir="${dir%/*}"; done
  if [ -d "$dir/.git" ]; then
    [ "$dir/.git" = "$git_dir" ] && [ "$git_dir" = "$common" ] && [ ! -e "$git_dir/commondir" ]
  else
    [ -f "$dir/.git" ] && read -r line <"$dir/.git" && [ "$line" = "gitdir: $git_dir" ] &&
      read -r line <"$git_dir/commondir" && [ "$(cd "$git_dir" && cd "$line" && pwd -P)" = "$common" ]
  fi
}
read_git_meta() {
  local meta="${PARENTODO_GIT_META:-}"
  if [ -z "$meta" ] || ! git_meta_is_ours "$meta"; then
    meta="$(git rev-parse --path-format=absolute --git-dir --git-common-dir --git-path info/grafts --is-shallow-repository)"
  fi
  IFS=$'\n' read -r -d '' GIT_DIR_ABS COMMON_DIR GRAFTS SHALLOW_FLAG <<<"$meta" || true
}
