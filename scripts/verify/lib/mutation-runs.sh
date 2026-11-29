# Sourced by the mutation runners (.agents/skills/*/mutations.sh): which mutants a run selects, and the rule that a
# run which judges no mutant fails. Bash 3.2: callers pass an id list as ${ONLY[@]+"${ONLY[@]}"} under set -u.

# mutation_ids_check <n> [id ...]: exits 1 unless every id is a mutant number from 1 to n, named once.
mutation_ids_check() {
  local n="$1" id seen=" "
  shift
  for id in "$@"; do
    if [[ ! "$id" =~ ^[1-9][0-9]{0,8}$ ]] || (( id > n )); then
      echo "MUTATIONS: no mutant numbered $id (mutations.txt has $n)" >&2
      exit 1
    fi
    if [[ "$seen" == *" $id "* ]]; then
      echo "MUTATIONS: mutant $id is named twice" >&2
      exit 1
    fi
    seen="$seen$id "
  done
}

# mutation_selected <num> [id ...]: true when no id is given or num is one of them.
mutation_selected() {
  local num="$1" id
  shift
  [[ $# -eq 0 ]] && return 0
  for id in "$@"; do
    [[ "$id" == "$num" ]] && return 0
  done
  return 1
}

# mutation_runs_verdict <ran> [n]: prints how many mutants the run judged (a filtered run prints fewer than n,
# so its success line cannot claim n), and exits 1 when no mutant ran.
mutation_runs_verdict() {
  if [[ "$1" -eq 0 ]]; then
    echo "MUTATIONS: no mutant ran; a run that judges nothing fails" >&2
    exit 1
  fi
  echo "MUTATIONS: judged $1 of ${2:-$1} mutants"
}
