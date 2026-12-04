clean_env_table="${BASH_SOURCE[0]%/*}/clean-env.allow"
clean_env_patterns=()
clean_env_drops=()

clean_env_matches() {
  case "$2" in
    *'*') [[ "$1" == "${2%\*}"* ]] ;;
    '*'*) [[ "$1" == *"${2#\*}" ]] ;;
    *) [ "$1" = "$2" ] ;;
  esac
}

clean_env_is_fence() {
  local fence
  for fence in "${@:2}"; do [ "$fence" = "$1" ] && return 0; done
  return 1
}

clean_env_names_fence() {
  local fence
  for fence in "${@:2}"; do [ "${fence%%=*}" = "$1" ] && return 0; done
  return 1
}

clean_env_passes() {
  local pattern
  for pattern in ${clean_env_drops[@]+"${clean_env_drops[@]}"}; do clean_env_matches "$1" "$pattern" && return 1; done
  for pattern in ${clean_env_patterns[@]+"${clean_env_patterns[@]}"}; do clean_env_matches "$1" "$pattern" && return 0; done
  return 1
}

# firebase-tools takes a login it finds in the XDG_CONFIG_HOME fence, and writes files of its own there.
# A value with ., .. or / at the end names what a link in it points at, so [ -L ] passes it and find empties that.
clean_env_empty_fence() {
  local left
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in */ | */. | */.. | */./* | */../* | *//*) return 1 ;; esac
  [ ! -L "$1" ] || return 1
  [ -e "$1" ] || return 0
  /usr/bin/find "$1" -mindepth 1 -delete || :
  [ -d "$1" ] && left="$(/bin/ls -A "$1")" && [ -z "$left" ]
}

clean_env_refuse() {
  printf 'HOOKS: %s, so %s cannot drop the caller environment, at %s:1. Fix: %s\n' "$1" "${0##*/}" "$clean_env_table" "$2" >&2
  exit 1
}

# It starts again instead of unsetting, because bash -p does not import an exported function (BASH_FUNC_x%%), so it
# cannot unset it. git puts its own folder first on a hook's PATH, so a hook always starts again once.
clean_env() {
  local scope="$1" pattern line_scope value entry fence passwd home path="" path_ok="" home_ok="" restarted="" dirty="" fenced=0 kept=() fences=()
  shift
  [ -r "$clean_env_table" ] || clean_env_refuse "$clean_env_table is missing" "git checkout dev/build -- scripts/build/lib"
  passwd="$(/usr/bin/id -P 2>/dev/null || /usr/bin/getent passwd "$(/usr/bin/id -u)")" || true
  passwd="${passwd%:*}"
  home="${passwd##*:}"
  case "$home" in /*) [ -d "$home" ] ;; *) false ;; esac || clean_env_refuse "the passwd entry of this user (/usr/bin/id -P) names no home folder" "fix the user record of this Mac"
  while read -r pattern line_scope value _; do
    case "$pattern" in '' | '#'*) continue ;; esac
    case "$line_scope" in
      all | "$scope") clean_env_patterns+=("$pattern") ;;
      row) [ "$scope" != runner ] || clean_env_patterns+=("$pattern") ;;
      dropped) clean_env_drops+=("$pattern") ;;
      path)
        case "$pattern" in '~/'*) pattern="$home/${pattern#'~/'}" ;; esac
        path="${path:+$path:}$pattern"
        ;;
      fence:*)
        case "$value" in '~/'*) value="$home/${value#'~/'}" ;; esac
        case ",${line_scope#fence:}," in *",$scope,"*) fences+=("$pattern=$value") ;; esac
        ;;
    esac
  done <"$clean_env_table"
  while IFS= read -r -d '' entry; do
    case "${entry%%=*}" in
      PATH) if [ "$entry" = "PATH=$path" ]; then path_ok=1; else dirty=1; fi ;;
      HOME) if [ "$entry" = "HOME=$home" ]; then home_ok=1; else dirty=1; fi ;;
      PARENTODO_CLEAN_ENV_RESTARTED) restarted=1 ;;
      *)
        if clean_env_is_fence "$entry" ${fences[@]+"${fences[@]}"}; then
          fenced=$((fenced + 1))
        elif clean_env_names_fence "${entry%%=*}" ${fences[@]+"${fences[@]}"} || ! clean_env_passes "${entry%%=*}"; then
          dirty=1
        else
          kept+=("$entry")
        fi
        ;;
    esac
  done < <(/usr/bin/env -0)
  [ -n "$path_ok" ] && [ -n "$home_ok" ] && [ "$fenced" -eq "${#fences[@]}" ] || dirty=1
  if [ -z "$dirty" ]; then
    for fence in ${fences[@]+"${fences[@]}"}; do
      clean_env_empty_fence "${fence#*=}" || clean_env_refuse "the fence $fence still holds something after clean_env emptied it, or it is a link, or it is not a normalized absolute path: a fence value is a normalized absolute path, with no ., .. or / at the end" "fix the value in $clean_env_table to a normalized path, then remove the folder it names (rm -rf) and rerun; it must be missing or an empty folder"
    done
    unset PARENTODO_CLEAN_ENV_RESTARTED
    return 0
  fi
  [ -z "$restarted" ] || clean_env_refuse "the environment was still not clean after one restart" "a name the shell sets itself needs an all line in $clean_env_table"
  exec /usr/bin/env -i ${kept[@]+"${kept[@]}"} ${fences[@]+"${fences[@]}"} PATH="$path" HOME="$home" PARENTODO_CLEAN_ENV_RESTARTED=1 /bin/bash -p "$@"
}
