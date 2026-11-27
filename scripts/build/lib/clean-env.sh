# Sourced first by each git hook. clean_env <scope> <hook> <args...>: when the environment holds a name that
# clean-env.allow does not pass for <scope>, the hook starts again under /bin/bash -p with only the names it passes, so
# no caller variable (BASH_ENV, NODE_OPTIONS, RUBYOPT, PYTHONPATH, a switch nobody listed) reaches what the hook runs.
# It starts again instead of unsetting, because bash cannot unset an exported function (BASH_FUNC_x%%).
clean_env_table="$(dirname "${BASH_SOURCE[0]}")/clean-env.allow"
clean_env_patterns=()

clean_env_passes() {
  local pattern
  for pattern in ${clean_env_patterns[@]+"${clean_env_patterns[@]}"}; do
    case "$pattern" in
      *'*') [[ "$1" == "${pattern%\*}"* ]] && return 0 ;;
      *) [ "$1" = "$pattern" ] && return 0 ;;
    esac
  done
  return 1
}

clean_env() {
  local scope="$1" pattern line_scope entry dirty="" kept=()
  shift
  [ -r "$clean_env_table" ] || {
    printf 'HOOKS: %s is missing, so this hook cannot drop the caller environment, at %s:1. Fix: git checkout dev/build -- scripts/build/lib\n' "$clean_env_table" "$clean_env_table" >&2
    exit 1
  }
  while read -r pattern line_scope _; do
    case "$pattern" in '' | '#'*) continue ;; esac
    if [ "$line_scope" = all ] || [ "$line_scope" = "$scope" ]; then clean_env_patterns+=("$pattern"); fi
  done <"$clean_env_table"
  while IFS= read -r -d '' entry; do
    if clean_env_passes "${entry%%=*}"; then kept+=("$entry"); else dirty=1; fi
  done < <(/usr/bin/env -0)
  [ -z "$dirty" ] || exec /usr/bin/env -i ${kept[@]+"${kept[@]}"} /bin/bash -p "$@"
}
