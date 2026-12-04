# The files in the working copy that the checks run from: the runner and the checks, the hooks, the clean-env and
# check-slot libraries the hooks load, and this list. A hook trusts a checked tree only while these are the same as in
# the commit it judges. pre-push and post-merge both read this one list.
check_inputs=(scripts/verify scripts/build/git-hooks scripts/build/lib/clean-env.sh scripts/build/lib/clean-env.allow scripts/build/lib/check-inputs.sh scripts/build/lib/hook-slots.sh)
check_inputs_named="$(printf '%s, ' "${check_inputs[@]}")"
check_inputs_named="${check_inputs_named%, }"
check_inputs_named="${check_inputs_named%, *} or ${check_inputs_named##*, }"
same_checks() { git diff --quiet "$1" -- "${check_inputs[@]}" 2>/dev/null; }
