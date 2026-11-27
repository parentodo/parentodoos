clean_env_table="${BASH_SOURCE[0]%/*}/clean-env.allow"
clean_env_patterns=()
clean_env_drops=()

clean_env_matches() {
  case "$2" in
    *'*') [[ "$1" == "${2%\*}"* ]] ;;
    *) [ "$1" = "$2" ] ;;
  esac
}

clean_env_passes() {
  local pattern
  for pattern in ${clean_env_drops[@]+"${clean_env_drops[@]}"}; do clean_env_matches "$1" "$pattern" && return 1; done
  for pattern in ${clean_env_patterns[@]+"${clean_env_patterns[@]}"}; do clean_env_matches "$1" "$pattern" && return 0; done
  return 1
}

clean_env_refuse() {
  printf 'HOOKS: %s, so this hook cannot drop the caller environment, at %s:1. Fix: %s\n' "$1" "$clean_env_table" "$2" >&2
  exit 1
}

# It starts again instead of unsetting, because bash cannot unset an exported function (BASH_FUNC_x%%). PATH and HOME
# come from this Mac, never from the caller. git puts its own folder first on a hook's PATH, so a hook always starts
# again once.
clean_env() {
  local scope="$1" pattern line_scope entry passwd home path="" path_ok="" home_ok="" restarted="" dirty="" kept=()
  shift
  [ -r "$clean_env_table" ] || clean_env_refuse "$clean_env_table is missing" "git checkout dev/build -- scripts/build/lib"
  passwd="$(/usr/bin/id -P 2>/dev/null || /usr/bin/getent passwd "$(/usr/bin/id -u)")" || true
  passwd="${passwd%:*}"
  home="${passwd##*:}"
  case "$home" in /*) [ -d "$home" ] ;; *) false ;; esac || clean_env_refuse "the passwd entry of this user (/usr/bin/id -P) names no home folder" "fix the user record of this Mac"
  while read -r pattern line_scope _; do
    case "$pattern" in '' | '#'*) continue ;; esac
    case "$line_scope" in
      all | "$scope") clean_env_patterns+=("$pattern") ;;
      dropped) clean_env_drops+=("$pattern") ;;
      path) path="${path:+$path:}$pattern" ;;
    esac
  done <"$clean_env_table"
  while IFS= read -r -d '' entry; do
    case "${entry%%=*}" in
      PATH) if [ "$entry" = "PATH=$path" ]; then path_ok=1; else dirty=1; fi ;;
      HOME) if [ "$entry" = "HOME=$home" ]; then home_ok=1; else dirty=1; fi ;;
      PARENTODO_CLEAN_ENV_RESTARTED) restarted=1 ;;
      *) if clean_env_passes "${entry%%=*}"; then kept+=("$entry"); else dirty=1; fi ;;
    esac
  done < <(/usr/bin/env -0)
  [ -n "$path_ok" ] && [ -n "$home_ok" ] || dirty=1
  if [ -z "$dirty" ]; then
    unset PARENTODO_CLEAN_ENV_RESTARTED
    return 0
  fi
  [ -z "$restarted" ] || clean_env_refuse "the environment was still not clean after one restart" "a name the shell sets itself needs an all line in $clean_env_table"
  exec /usr/bin/env -i ${kept[@]+"${kept[@]}"} PATH="$path" HOME="$home" PARENTODO_CLEAN_ENV_RESTARTED=1 /bin/bash -p "$@"
}
