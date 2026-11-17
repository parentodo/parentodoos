# Skip-when-unchanged helpers shared by the preflight script tests
# (verify/preflight/checks-scripts.sh) and the unit pass render suites
# (build/lib/render-skip.sh). Sourced; no strict-mode assumptions.

# input_digest <root> <key>: reads repo-relative file paths, one per line, on
# stdin and prints one hash over <key>, every file's content and every file's
# executable bit. Any file that cannot be read fails the call with no output,
# so the caller runs instead of skipping.
input_digest() {
  local root="$1" key="$2" inputs digest
  inputs="$(cat)"
  [ -n "$inputs" ] || return 1
  # cut prints a hash even when shasum failed partway, so print only on success.
  digest="$(
    set -o pipefail
    {
      printf '%s\n' "$key" &&
      printf '%s\n' "$inputs" | (cd "$root" && tr '\n' '\0' | xargs -0 shasum) &&
      printf '%s\n' "$inputs" | (cd "$root" && perl -ne 'chomp; print "executable $_\n" if -x $_')
    } | shasum | cut -d' ' -f1
  )" || return 1
  [ -n "$digest" ] || return 1
  printf '%s\n' "$digest"
}

# input_stamp_path <root> <name>: prints <git dir of root's worktree>/<name>, a
# per-worktree stamp location, or nothing when root is not in a git checkout.
input_stamp_path() {
  local root="$1" name="$2" git_dir
  git_dir="$(cd "$root" && git rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  [ -z "$git_dir" ] || printf '%s/%s\n' "$git_dir" "$name"
}
