# Sourced by a check: select_staged <ID> [--present|--deleted] -- <pathspec>...
# The one way a check ends early because nothing is staged for it to judge (scripts/verify/lib/select.js decides).
#   something staged under the pathspecs   returns, SELECTED holds the paths and SELECT_SCOPE says what to judge:
#                                          "staged", the SELECTED paths; "all", the whole tree, because one of the
#                                          paths is the check's own (its script, a script it runs, sources or loads,
#                                          this helper) and the commit changes how the check judges. A check that
#                                          hands SELECTED to its logic as the list of files to judge must read it.
#                                          A deleted own path counts too, so under --present SELECTED may then be
#                                          empty: read SELECT_SCOPE before the list.
#   nothing staged                         records "skipped: <ID>: ..." (the runner's folder, else descriptor 3) and exit 0
#   git or node failed                     prints "<ID>: ... at scripts/verify/lib/select.js:1. Fix: ..." and exit 1
# No pathspec lists every staged path. The check runs from its tree root, so the folder is $PARENTODO_CHECK_ROOT or the
# current one. bash 3.2: no mapfile.
SELECTED=()
SELECT_SCOPE=staged
# The calling check's own script is judged too: BASH_SOURCE[1] is the file that called select_staged, so a check run by hand
# (no runner variables) names itself as the runner's PARENTODO_CHECK_NAME does. select.js adds select.js and select.sh.
select_staged() {
  local id="$1" out status=0 path line own=()
  shift
  if [ -n "${BASH_SOURCE[1]:-}" ]; then own=(--own "scripts/verify/checks.d/$(basename "${BASH_SOURCE[1]}")"); fi
  out="$(mktemp "${TMPDIR:-/tmp}/select.XXXXXX")"
  node "$(dirname "${BASH_SOURCE[0]}")/select.js" --id "$id" -z ${own[@]+"${own[@]}"} "$@" >"$out" || status=$?
  case "$status" in
    0|4) SELECTED=()
       SELECT_SCOPE=staged
       [ "$status" -eq 0 ] || SELECT_SCOPE=all
       while IFS= read -r -d '' path; do SELECTED+=("$path"); done <"$out"
       rm -f "$out" ;;
    3) line="$(cat "$out")"
       rm -f "$out"
       if [ -n "$line" ]; then { printf '%s\n' "$line" >&3; } 2>/dev/null || printf '%s\n' "$line" >&2; fi
       exit 0 ;;
    *) # Exit 1 with a line on stdout is select.js's own finding; anything else (node missing, a crash, no select.js) has no line.
       if [ "$status" -eq 1 ] && [ -s "$out" ]; then cat "$out"
       else echo "$id: the staged paths could not be listed (scripts/verify/lib/select.js ended with exit $status) at scripts/verify/lib/select.js:1. Fix: run node scripts/verify/lib/select.js --id $id -- from the repo root and read its error."; fi
       rm -f "$out"
       exit 1 ;;
  esac
}
