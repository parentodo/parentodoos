#!/bin/bash
# The merge train: several reviewed lanes ride one branch, the gate runs once on the combined tree, and the owner (or
# the PR's designer) merges the pull request. The train never merges a pull request.
#   train.sh start [--id <id>] [--base <ref>]     create integ/train-<id> and its worktree; print the path
#   train.sh add <rev> --issue <n>                merge a lane whose head has an APPROVE receipt
#   train.sh gate [--session <label>]             run the merge gate once and send its stamp with --push
#   train.sh review                               check the APPROVE receipt at the train tip
#   train.sh manifest|status                      read the train's manifest or its one status line
#   train.sh land [--attestation <json>]          push the train and open the pull request with the manifest body
#                                                 and the card, filled from the autopilot lane's attestation
#   train.sh drop <issue|rev>                     take back the last lane
#   train.sh bisect                               make a prefix branch per lane merge
#   train.sh close --pr <n>                       verify the landed tree and close the lane issues
# A train command runs in the train worktree, except start, which runs in the checkout it branches from.
# Exit: 0 done; 2 usage or a bad state (a gate-row lane, a non-last drop, an expired card); 3 blocked (HOLD,
# missing receipt, pending gate, already gated, unmerged PR); 4 a conflict returned to the lane; 1 a check failed
# after acting.
set -euo pipefail
# Replace refs would let local state choose another ancestry, tree or stamp than the commit that lands, including the
# tree a `git merge` checks out. No train command needs them, so ignore them for every read.
export GIT_NO_REPLACE_OBJECTS=1

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifest_js="$here/lib/train-manifest.js"

usage() {
  cat >&2 <<'EOF'
usage: train.sh start [--id <id>] [--base <ref>]
       train.sh add <rev> --issue <n>
       train.sh gate [--session <label>]
       train.sh review [--kind <interrogate|independent>]
       train.sh manifest
       train.sh status
       train.sh land [--attestation <json>]
       train.sh drop <issue|rev>
       train.sh bisect
       train.sh close --pr <n>
EOF
  exit 2
}

# One HOLD source, in the same order merge-guard and the autopilot resolve it: an explicit file, then the autopilot
# dir, then the default dir.
hold() {
  local file="${PARENTODO_AUTOPILOT_HOLD:-${PARENTODO_AUTOPILOT_DIR:-$HOME/.claude/orchestrate/parentodo-autopilot}/HOLD}"
  if [ -e "$file" ]; then
    echo "train: HOLD is set at $file, so '$1' refuses to act. Fix: remove the HOLD file when the owner lets the train move." >&2
    exit 3
  fi
}

require_clean() {
  local dirty
  dirty="$(git status --porcelain --untracked-files=normal --ignore-submodules=none)"
  if [ -n "$dirty" ]; then
    echo "train: the worktree has uncommitted or untracked files, so a merge or a stamp would not describe what moves. Fix: commit or stash them, then rerun." >&2
    exit 2
  fi
}

json_field() {
  node -e 'let s="";process.stdin.on("data",d=>{s+=d}).on("end",()=>{let v=JSON.parse(s);for(const k of process.argv[1].split("."))v=v[k];process.stdout.write(String(v))})' "$1"
}

lane_rows() {
  node -e 'let s="";process.stdin.on("data",d=>{s+=d}).on("end",()=>{for(const l of JSON.parse(s).lanes)process.stdout.write(l.merge+" "+(l.issue!=null?l.issue:l.name)+"\n")})'
}

pick_lane() {
  node -e 'let s="";process.stdin.on("data",d=>{s+=d}).on("end",()=>{const l=JSON.parse(s).lanes.find(x=>String(x.issue)===process.argv[1]||String(x.head).startsWith(process.argv[1])||x.name===process.argv[1]);if(!l)process.exit(3);process.stdout.write(l.merge+" "+l.head+" "+(l.issue!=null?l.issue:l.name))})' "$1"
}

cmd_start() {
  hold start
  local id="" base=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --id) [ $# -ge 2 ] || usage; id="$2"; shift 2 ;;
      --base) [ $# -ge 2 ] || usage; base="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  # The local dev/build is the base when it exists, because it can be ahead of origin/dev/build and a stale origin
  # base would make the train judge a range the lanes did not branch from. Fall back to origin, then fail.
  if [ -z "$base" ]; then
    if git rev-parse --verify --quiet refs/heads/dev/build >/dev/null; then
      base="refs/heads/dev/build"
    elif git rev-parse --verify --quiet refs/remotes/origin/dev/build >/dev/null; then
      base="refs/remotes/origin/dev/build"
    else
      echo "train: this clone has no dev/build to branch from." >&2
      exit 2
    fi
  fi
  if [ -z "$id" ]; then
    local today count
    today="$(date +%Y%m%d)"
    count="$(git for-each-ref --format='%(refname)' "refs/heads/integ/train-${today}-*" | wc -l)"
    count="${count// /}"
    id="${today}-$((count + 1))"
  fi
  local branch="integ/train-$id"
  local existing="" current="" line list
  list="$(git worktree list --porcelain)"
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) current="${line#worktree }" ;;
      "branch refs/heads/$branch") existing="$current" ;;
    esac
  done <<<"$list"
  if [ -n "$existing" ]; then
    echo "$existing"
    return 0
  fi
  if git rev-parse --verify --quiet "refs/heads/$branch" >/dev/null; then
    echo "train: branch $branch exists but has no worktree. Fix: pick another --id, or remove the branch." >&2
    exit 2
  fi
  local root wt base_sha gitdir
  if [ -n "${PARENTODO_TRAIN_ROOT:-}" ]; then
    root="$PARENTODO_TRAIN_ROOT"
  else
    root="$(bash "$here/../build/build-paths.sh" worktree-root)"
  fi
  wt="$root/train-$id"
  base_sha="$(git rev-parse --verify "$base^{commit}")" || { echo "train: cannot resolve the base $base to a commit." >&2; exit 2; }
  mkdir -p "$root"
  git worktree add -b "$branch" "$wt" "$base_sha" >/dev/null
  # Record the base the train was cut at, so the manifest and the lane receipts judge one base (issue #173) instead of a
  # merge base that moves with origin.
  gitdir="$(git -C "$wt" rev-parse --path-format=absolute --git-dir)"
  printf '%s\n' "$base_sha" > "$gitdir/parentodo-train-base"
  echo "$wt"
}

cmd_add() {
  hold add
  local rev="" issue=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --issue) [ $# -ge 2 ] || usage; issue="$2"; shift 2 ;;
      -*) usage ;;
      *) [ -z "$rev" ] || usage; rev="$1"; shift ;;
    esac
  done
  [ -n "$rev" ] && [ -n "$issue" ] || usage
  case "$issue" in
    *[!0-9]*) echo "train: --issue needs the lane's issue number, not '$issue'." >&2; exit 2 ;;
  esac
  require_clean
  local head d0 touched
  head="$(git rev-parse --verify --quiet "$rev^{commit}")" || { echo "train: cannot resolve $rev to a commit." >&2; exit 2; }
  d0="$(node "$manifest_js" --base)"
  local paths
  paths="$(node scripts/verify/lib/changed-paths.js --from "$(git merge-base "$d0" "$head")" --to "$head")"
  touched="$(printf '%s\n' "$paths" | grep -E '^(scripts/|\.githooks/|functions/tools/)')" || touched=""
  if [ -n "$touched" ]; then
    echo "train: lane #$issue changes the gate row ($(printf '%s' "$touched" | tr '\n' ' ')), so it cannot ride the train as a lane. Fix: gate and review it as its own train." >&2
    exit 2
  fi
  node "$manifest_js" --check-lane "$head" "$d0" >/dev/null
  local before merge_rc=0
  before="$(git rev-parse HEAD)"
  git merge --no-ff -m "chore(train): merge #$issue" -m "Issue: #$issue" "$head" >/dev/null || merge_rc=$?
  if [ "$merge_rc" -ne 0 ]; then
    if git rev-parse --verify --quiet MERGE_HEAD >/dev/null; then
      git merge --abort >/dev/null 2>&1 || true
    fi
    echo "train: lane #$issue conflicts with the train. Fix: resolve the conflict in the lane, re-gate and re-review it, then add it again." >&2
    exit 4
  fi
  if [ "$(git rev-parse HEAD)" = "$before" ] || [ "$(git rev-parse 'HEAD^2')" != "$head" ]; then
    echo "train: lane #$issue is already in the train, so the merge made no lane commit. Fix: add a new lane head, or read 'train.sh manifest'." >&2
    exit 2
  fi
}

cmd_gate() {
  hold gate
  local session=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  require_clean
  local d0 tree gate rc=0
  d0="$(node "$manifest_js" --base)"
  tree="$(git rev-parse 'HEAD^{tree}')"
  if node "$manifest_js" --covered "$tree" "$d0" >/dev/null; then
    echo "train: the gate already passed for tree $tree and base $d0. Fix: change the tree and gate again, or run 'train.sh review'." >&2
    exit 3
  fi
  gate="${PARENTODO_TRAIN_GATE:-scripts/verify/run-merge-gate.sh}"
  if [ -n "$session" ]; then
    "$gate" --base "$d0" --session "$session" --push || rc=$?
  else
    "$gate" --base "$d0" --push || rc=$?
  fi
  [ "$rc" -eq 0 ] || exit "$rc"
  if ! node "$manifest_js" --covered "$tree" "$d0" >/dev/null; then
    echo "train: the gate exited 0 but wrote no stamp for tree $tree and base $d0, so the tree is not gated. Fix: rerun the gate, or check its stamp record." >&2
    exit 1
  fi
}

cmd_review() {
  hold review
  local kind="independent"
  while [ $# -gt 0 ]; do
    case "$1" in
      --kind) [ $# -ge 2 ] || usage; kind="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  case "$kind" in
    interrogate|independent) ;;
    *) echo "train: --kind is interrogate or independent, not '$kind'." >&2; exit 2 ;;
  esac
  local manifest state d0 tip path required tipkind rc=0
  manifest="$(node "$manifest_js" --json)"
  state="$(printf '%s' "$manifest" | json_field state)"
  case "$state" in
    gated|reviewed|landed) ;;
    *) echo "train: the train is $state, not gated. Fix: run the gate first ('train.sh gate'), then get the tip receipt." >&2; exit 3 ;;
  esac
  d0="$(printf '%s' "$manifest" | json_field base.sha)"
  tip="$(printf '%s' "$manifest" | json_field head.sha)"
  # The manifest's receipt is the APPROVE receipt at the tip for base D, the same check --check-lane runs.
  path="$(printf '%s' "$manifest" | json_field receipt.path 2>/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    {
      printf 'train: no APPROVE receipt at %s. Fix: record one with:\n' "$tip"
      printf 'scripts/review/review-receipt.sh record --range %s..%s --reviewer <agent:<runtime>:<session>|human:<name>> --author <author id> --verdict APPROVE --report <review report> --evidence <lane report>\n' "$d0" "$tip"
    } >&2
    exit 3
  fi
  # The train tip is an independent review of the integration; a lane self receipt cannot stand for it.
  tipkind="$(printf '%s' "$manifest" | json_field receipt.kind 2>/dev/null || true)"
  if [ "$tipkind" = "self" ]; then
    echo "train: the tip receipt is a self receipt, and the train tip needs an independent review. Fix: get an independent review receipt at the tip." >&2
    exit 3
  fi
  # A train that touches the gate, tier, base, hook or trust paths needs an interrogate-panel tip review, not one
  # reviewer; the manifest names which it is. The record ties the kind and scope to this head.
  required="$(printf '%s' "$manifest" | json_field review.required.kind)"
  if [ "$required" = "interrogate" ] && [ "$kind" != "interrogate" ]; then
    echo "train: this train touches the gate, tier, base, hook or trust paths, so its tip review is an interrogate panel, not one reviewer. Fix: run the interrogate panel, then 'train.sh review --kind interrogate'." >&2
    exit 3
  fi
  node "$manifest_js" --record-review "$kind" "$tip" >/dev/null
  echo "$kind APPROVE receipt $path for $tip (scope integration)"
}

cmd_manifest() {
  [ $# -eq 0 ] || usage
  node "$manifest_js" --json
}

cmd_status() {
  [ $# -eq 0 ] || usage
  node "$manifest_js" --status
}

cmd_land() {
  hold land
  local attestation=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --attestation) [ $# -ge 2 ] || usage; attestation="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  require_clean
  git fetch --quiet origin dev/build || { echo "train: cannot fetch origin/dev/build, so the base and the stale check cannot be trusted. Fix: check the network and the remote, then rerun." >&2; exit 1; }
  local manifest state
  manifest="$(node "$manifest_js" --json)"
  state="$(printf '%s' "$manifest" | json_field state)"
  case "$state" in
    reviewed|landed) ;;
    *) echo "train: the train is $state. Fix: run the gate ('train.sh gate') and get the tip review ('train.sh review') before landing." >&2; exit 3 ;;
  esac
  local stale
  stale="$(printf '%s' "$manifest" | json_field stale)"
  if [ "$stale" != "false" ]; then
    echo "train: origin/dev/build $stale is not an ancestor of the train base D, so the card expired. Fix: rebuild the train on origin/dev/build, gate the new merge tree and review it again." >&2
    exit 2
  fi
  # The guard fixes D as origin/dev/build, and the policy makes it the only integration line. A base cut from a local
  # dev/build ahead of origin has not reached origin yet, so the card would name a D the guard does not see.
  local base origin
  base="$(printf '%s' "$manifest" | json_field base.sha)"
  origin="$(git rev-parse --verify refs/remotes/origin/dev/build)"
  if [ "$origin" != "$base" ]; then
    echo "train: the train base D $base is not origin/dev/build ($origin). The base must reach origin/dev/build first. Fix: push D to origin/dev/build (owner, release only), then rerun land." >&2
    exit 2
  fi
  local push gh branch id card recommendation view created num issues issue stamp rc=0
  push="${PARENTODO_TRAIN_PUSH:-scripts/build/push-std.sh}"
  gh="${PARENTODO_TRAIN_GH:-gh}"
  "$push" -u origin HEAD
  # Read again after the push: the pushed train branch makes the PR body's state landed.
  manifest="$(node "$manifest_js" --json)"
  # The gate sent its stamp with --push; land must never send one, because pre-push refuses a stamp without the gate lock.
  for stamp in $(printf '%s' "$manifest" | node "$manifest_js" --stamps --stdin); do
    [ -n "$stamp" ] || continue
    if [ -z "$(git ls-remote origin "$stamp")" ]; then
      echo "train: the gate stamp $stamp is not on origin, so the merging clone cannot fetch it. Fix: run 'train.sh gate' again (it sends the stamp with --push), then check scripts/verify/fetch-gate-stamps.sh on the merging clone." >&2
      exit 1
    fi
  done
  branch="$(printf '%s' "$manifest" | json_field branch)"
  id="$(printf '%s' "$manifest" | json_field id)"
  if [ -n "$attestation" ]; then
    recommendation="$(printf '%s' "$manifest" | node "$manifest_js" --recommendation --stdin "$attestation")"
  else
    recommendation="$(printf '%s' "$manifest" | node "$manifest_js" --recommendation --stdin)"
  fi
  view="$("$gh" pr view "$branch" --json number,url 2>/dev/null)" || rc=$?
  num=""
  if [ "$rc" -eq 0 ]; then
    num="$(printf '%s' "$view" | node "$manifest_js" --pr-number 2>/dev/null)" || num=""
  fi
  if [ -z "$num" ]; then
    rc=0
    created="$(printf '%s\n' "$manifest" | "$gh" pr create --base dev/build --head "$branch" --title "train: $id" --body-file -)" || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "train: gh pr create failed for $branch." >&2
      exit 1
    fi
    num="$(printf '%s' "$created" | node "$manifest_js" --pr-number 2>/dev/null)" || num=""
    if [ -z "$num" ]; then
      num="${created##*/}"
      case "$num" in
        ''|*[!0-9]*) echo "train: gh pr create printed no pull request number: $created" >&2; exit 1 ;;
      esac
    fi
  fi
  if [ -n "$attestation" ]; then
    card="$(printf '%s' "$manifest" | node "$manifest_js" --card --stdin "$attestation" --pr "$num")"
  else
    card="$(printf '%s' "$manifest" | node "$manifest_js" --card --stdin --pr "$num")"
  fi
  printf '%s\n' "$card" | "$gh" pr comment "$num" --body-file - || { echo "train: gh pr comment failed for PR $num." >&2; exit 1; }
  issues="$(printf '%s' "$manifest" | node "$manifest_js" --issues --stdin)"
  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    printf '%s\n' "$card" | "$gh" issue comment "$issue" --body-file - || { echo "train: gh issue comment failed for #$issue." >&2; exit 1; }
  done <<<"$issues"
  if [ "$recommendation" = "MERGE-READY" ]; then
    "$gh" pr edit "$num" --add-label merge-ready || { echo "train: gh pr edit failed for PR $num." >&2; exit 1; }
  else
    "$gh" pr edit "$num" --remove-label merge-ready >/dev/null 2>&1 || true
    echo "train: the card is BLOCKED, so the PR gets no merge-ready label; read its fields before merging." >&2
  fi
}

cmd_drop() {
  hold drop
  [ $# -eq 1 ] && [ -n "$1" ] || usage
  require_clean
  local needle="$1" raw merge issue label tip rc=0
  raw="$(node "$manifest_js" --json | pick_lane "$needle")" || rc=$?
  if [ "$rc" -ne 0 ] || [ -z "$raw" ]; then
    echo "train: no lane matches '$needle' by issue number, name or head prefix. Fix: read 'train.sh manifest'." >&2
    exit 2
  fi
  read -r merge _ issue <<<"$raw"
  case "$issue" in
    ''|*[!0-9]*) label="$issue" ;;
    *) label="#$issue" ;;
  esac
  tip="$(git rev-parse HEAD)"
  if [ "$merge" != "$tip" ]; then
    echo "train: lane $label is not the last lane, and only the last lane can be dropped. Fix: drop lanes from the end, or rebuild the train." >&2
    exit 2
  fi
  git reset --hard HEAD^1 >/dev/null
  git rev-parse HEAD
}

cmd_bisect() {
  hold bisect
  [ $# -eq 0 ] || usage
  local branch id k=0 line merge issue name label manifest rows
  manifest="$(node "$manifest_js" --json)"
  rows="$(printf '%s' "$manifest" | lane_rows)"
  branch="$(printf '%s' "$manifest" | json_field branch)"
  id="${branch#integ/train-}"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    merge="${line%% *}"
    issue="${line##* }"
    case "$issue" in
      ''|*[!0-9]*) label="$issue" ;;
      *) label="#$issue" ;;
    esac
    k=$((k + 1))
    name="integ/train-$id-p$k"
    if git rev-parse --verify --quiet "refs/heads/$name" >/dev/null; then
      echo "train: branch $name already exists. Fix: delete it, or start a fresh train." >&2
      exit 2
    fi
    git branch "$name" "$merge"
    echo "$name $merge $label"
  done <<<"$rows"
}

cmd_close() {
  hold close
  local pr=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --pr) [ $# -ge 2 ] || usage; pr="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$pr" ] || usage
  local gh view merged manifest issues issue rc=0 mrc=0
  gh="${PARENTODO_TRAIN_GH:-gh}"
  if ! git fetch origin dev/build; then
    echo "train: git fetch origin dev/build failed, so the landed tree cannot be checked." >&2
    exit 1
  fi
  view="$("$gh" pr view "$pr" --json state,mergeCommit 2>/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "train: gh could not read PR $pr, so its merge cannot be verified. Fix: check the number and gh auth." >&2
    exit 3
  fi
  merged="$(printf '%s' "$view" | node "$manifest_js" --pr-merged)" || mrc=$?
  if [ "$mrc" -ne 0 ]; then
    echo "train: PR $pr is not merged yet. Fix: wait for the owner or the PR's designer to merge it." >&2
    exit 3
  fi
  if ! git rev-parse --verify --quiet "$merged^{commit}" >/dev/null; then
    echo "train: the merged commit $merged is not in this clone. Fix: git fetch origin dev/build, then rerun." >&2
    exit 1
  fi
  if ! git merge-base --is-ancestor "$merged" refs/remotes/origin/dev/build; then
    echo "train: the merged commit $merged is not an ancestor of origin/dev/build. Fix: check which branch landed." >&2
    exit 1
  fi
  # The merged tree must be the tree the gate stamped and the tip review covered, whatever the live worktree now holds.
  if ! node "$manifest_js" --close "$merged" >/dev/null; then
    exit 1
  fi
  manifest="$(node "$manifest_js" --json)"
  issues="$(printf '%s' "$manifest" | node "$manifest_js" --issues --stdin)"
  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    printf '%s\n' "$manifest" | "$gh" issue comment "$issue" --body-file - || { echo "train: gh issue comment failed for #$issue." >&2; exit 1; }
    "$gh" issue close "$issue" || { echo "train: gh issue close failed for #$issue." >&2; exit 1; }
  done <<<"$issues"
  echo "$merged"
}

command="${1:-}"
[ $# -gt 0 ] && shift
case "$command" in
  start) cmd_start "$@" ;;
  add) cmd_add "$@" ;;
  gate) cmd_gate "$@" ;;
  review) cmd_review "$@" ;;
  manifest) cmd_manifest "$@" ;;
  status) cmd_status "$@" ;;
  land) cmd_land "$@" ;;
  drop) cmd_drop "$@" ;;
  bisect) cmd_bisect "$@" ;;
  close) cmd_close "$@" ;;
  *) usage ;;
esac
