#!/usr/bin/env bash
# Sourced by review-receipt.sh: the report copies in the receipt store, receipt export and import between clones, and
# the rule that the running tool is dev/build's. Uses fail, field, is_ancestor, PROG, RECEIPTS_DIR, SCRIPT_DIR and the
# rules of report-rules.sh from the caller.
#
# record copies the review report and the lane report to <store>/reports/<sha256>.md and writes their hashes as
# reportSha256 and laneReportSha256. verify-report reads only that copy and hashes it again, so a report edited, moved
# or missing at its path after the review changes nothing, and a changed or missing copy fails. A receipt with no
# reportSha256 was recorded before the copies; it keeps reading its paths only when its head is an ancestor of
# LEGACY_BEFORE, the dev/build head that landed the last receipts recorded without copies. The pin is a commit, never
# "in dev/build now": post-merge, pre-push and check-review-receipts run after a landing has moved dev/build, so that
# test would let every new landing through. A clone that lacks the pin commit reads no path. dev/build is always
# refs/heads/dev/build here: git would read a tag of that name first.
LEGACY_BEFORE=8756773e4aedfe7bb932609a7c5a6a8b857223b9

REPORT_SHA='^[0-9a-f]{64}$'

sha256_of() { { sha256sum < "$1" 2>/dev/null || shasum -a 256 < "$1"; } | cut -d' ' -f1; }

# Copies a report into the store under its sha256; STORED_SHA holds the hash. The copy is hashed, not the source, so
# the name always matches the bytes kept.
store_report() {
  local tmp
  mkdir -p "$RECEIPTS_DIR/reports"
  tmp="$RECEIPTS_DIR/reports/.in.$$"
  cat < "$1" > "$tmp"
  STORED_SHA="$(sha256_of "$tmp")"
  [[ "$STORED_SHA" =~ $REPORT_SHA ]] || { rm -f "$tmp"; fail "cannot hash $1"; }
  mv "$tmp" "$RECEIPTS_DIR/reports/$STORED_SHA.md"
}

# The file verify-report reads for one report of a receipt: the store copy named by <key>, or, for a receipt recorded
# before the copies whose head is in local dev/build, the path. STORED_FILE holds it; on failure RULE_REASON says why.
stored_report() {
  local receipt="$1" key="$2" path="$3" label="$4" kind="$5" sum head copy
  STORED_FILE=""
  sum="$(field "$key" "$receipt")"
  if [ -z "$sum" ]; then
    head="$(field headSha "$receipt")"
    if [ -z "$(field reportSha256 "$receipt")" ] && [ -n "$head" ] && git cat-file -e "$LEGACY_BEFORE^{commit}" 2>/dev/null \
      && is_ancestor "$head" "$LEGACY_BEFORE"; then
      STORED_FILE="$path"
      [ -f "$path" ] && return 0
      RULE_REASON="the receipt names $label$path but that file does not exist; the $kind evidence is gone"
      return 1
    fi
    RULE_REASON="REPORT-COPY: $receipt has no $key, so nothing shows that $label$path is what was reviewed, and its head ${head:0:12} is not in the history of LEGACY_BEFORE ${LEGACY_BEFORE:0:12} (the last landing recorded without copies), at $receipt:1. Fix: record the receipt again with dev/build's review-receipt.sh, which keeps a copy of each report in the receipt store."
    return 1
  fi
  if ! [[ "$sum" =~ $REPORT_SHA ]]; then
    RULE_REASON="REPORT-COPY: $receipt names $key \"${sum:0:80}\", which is not a sha256, at $receipt:1. Fix: record the receipt again."
    return 1
  fi
  copy="$RECEIPTS_DIR/reports/$sum.md"
  if [ ! -f "$copy" ]; then
    RULE_REASON="REPORT-COPY: the receipt store has no copy of $label$path ($copy), so nothing shows what was reviewed, at $receipt:1. Fix: on the clone that recorded it run review-receipt.sh export <base>..<head> --out <file>, then review-receipt.sh import <file> here; or record the receipt again."
    return 1
  fi
  if [ "$(sha256_of "$copy")" != "$sum" ]; then
    RULE_REASON="REPORT-COPY: the store copy $copy of $label$path no longer has sha256 $sum, so it changed after the review, at $receipt:1. Fix: record the receipt again from the review's own report."
    return 1
  fi
  STORED_FILE="$copy"
}

# "<path> <blob>" for every file of the tool in rev, or of the running tool's directory, sorted by path.
tool_tree_lines() { git ls-tree -r "$1:scripts/review" 2>/dev/null | LC_ALL=C awk -F'\t' '{ split($1, m, " "); print $2 " " m[3] }' | LC_ALL=C sort; }
tool_dir_lines() {
  local names
  names="$(cd "$SCRIPT_DIR" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)"
  paste -d' ' <(printf '%s\n' "$names") \
    <(printf '%s\n' "$names" | while IFS= read -r name; do printf '%s/%s\n' "$SCRIPT_DIR" "$name"; done | git hash-object --no-filters --stdin-paths)
}

# record and import run only as local dev/build's tool, or as the tool of a lane that changes it and already holds
# every change dev/build made to it. An older copy in a lane worktree misses rules dev/build has, and the merge hook
# then refuses the receipt only at merge time. Without a dev/build that has scripts/review there is nothing to compare.
tool_current_rule() {
  local integ ref mine base
  integ="$(git rev-parse --verify --quiet 'refs/heads/dev/build^{commit}')" || return 0
  ref="$(tool_tree_lines "$integ")"
  [ -n "$ref" ] || return 0
  mine="$(tool_dir_lines)"
  [ "$mine" != "$ref" ] || return 0
  base="$(git merge-base HEAD "$integ" 2>/dev/null || true)"
  if [ -n "$base" ] && [ "$mine" = "$(tool_tree_lines HEAD)" ] && git diff --quiet "$base" "$integ" -- scripts/review; then return 0; fi
  RULE_REASON="TOOL-STALE: $SCRIPT_DIR is not local dev/build's scripts/review (${integ:0:12}), and dev/build changed scripts/review after this HEAD${base:+ branched at ${base:0:12}}, so this copy may miss a rule dev/build has, at $SCRIPT_DIR/review-receipt.sh:1. Fix: merge dev/build into the lane, or run dev/build's copy from here: d=\$(mktemp -d); git archive refs/heads/dev/build scripts | tar -x -C \"\$d\"; bash \"\$d/scripts/review/review-receipt.sh\" <same arguments>."
  return 1
}

# export <base>..<head> --out <file>: a tar of every receipt whose head is in the range, with its report copies.
cmd_export() {
  local range="" out="" base head heads file name sum key tmp count=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) [ $# -ge 2 ] || fail "--out needs a value"; out="$2"; shift 2 ;;
      -*) fail "unknown argument: $1" ;;
      *) range="$1"; shift ;;
    esac
  done
  case "$range" in *...*|"") fail "export needs <base>..<head>" ;; *..*) ;; *) fail "export needs <base>..<head>" ;; esac
  [ -n "$out" ] || fail "export needs --out <file>"
  base="$(resolve_commit "${range%%..*}")"
  head="$(resolve_commit "${range#*..}")"
  heads="$(git rev-list "$base..$head")"
  tmp="$(mktemp -d)"
  mkdir "$tmp/reports"
  local -a names=()
  receipt_files
  for file in ${RECEIPT_FILES[@]+"${RECEIPT_FILES[@]}"}; do
    name="${file##*/}"
    grep -qxF -- "$(field headSha "$file")" <<<"$heads" || continue
    for key in reportSha256 laneReportSha256 attackProofSha256; do
      sum="$(field "$key" "$file")"
      if [ -z "$sum" ]; then
        [ "$key" = attackProofSha256 ] && continue
        [ "$key" = laneReportSha256 ] && [ -z "$(field laneReportPath "$file")" ] && continue
        rm -rf "$tmp"; fail "EXPORT: $file has no $key, so another clone could not check its report. Fix: record the receipt again with dev/build's review-receipt.sh."
      fi
      stored_report "$file" "$key" "$(field reportPath "$file")" "" review || { rm -rf "$tmp"; fail "$RULE_REASON"; }
      cp "$STORED_FILE" "$tmp/reports/$sum.md"
    done
    cp "$file" "$tmp/$name"
    names+=("$name")
    count=$((count + 1))
  done
  [ "$count" -gt 0 ] || { rm -rf "$tmp"; fail "EXPORT: no receipt in $RECEIPTS_DIR names a commit in $range"; }
  # No extended attributes: macOS tags files (com.apple.provenance) and bsdtar would carry the tags as pax headers.
  (cd "$tmp" && COPYFILE_DISABLE=1 tar --no-xattrs -cf - -- "${names[@]}" reports) > "$out"
  rm -rf "$tmp"
  printf '%s: exported %s receipts for %s to %s\n' "$PROG" "$count" "$range" "$out"
}

# The receipt as record would have written it: its name, kind and fields, and its reports by the rules record runs.
# Report copies are read from the bundle dir ($2) or this store.
import_rule() {
  local receipt="$1" dir="$2" name="${1##*/}" head verdict kind reviewer sum key file review_copy="" lane_copy="" proof_copy="" base
  head="$(field headSha "$receipt")"
  verdict="$(field verdict "$receipt")"
  reviewer="$(field reviewer "$receipt")"
  receipt_kind "$receipt" || return 1
  kind="$RECEIPT_KIND"
  # record always writes the kind, so an import takes no receipt without one.
  if [ "$name" != "$head$(receipt_suffix "$kind")" ] || [ "$(field kind "$receipt")" != "$kind" ]; then
    RULE_REASON="IMPORT: $name names head \"${head:0:40}\" and kind \"$(field kind "$receipt")\", which do not match its file name"
    return 1
  fi
  [[ "$(field baseSha "$receipt")" =~ ^[0-9a-f]{40}$ ]] || { RULE_REASON="IMPORT: $name has no baseSha"; return 1; }
  case "$verdict" in APPROVE|REQUEST_CHANGES) ;; *) RULE_REASON="IMPORT: $name has verdict \"$verdict\""; return 1 ;; esac
  for key in reportSha256 laneReportSha256 attackProofSha256; do
    sum="$(field "$key" "$receipt")"
    if [ -z "$sum" ]; then
      # attack_receipt_rule names a missing proof or lane report of an attack receipt itself.
      [ "$key" = attackProofSha256 ] && continue
      [ "$key" = laneReportSha256 ] && [ "$kind" = attack ] && continue
      [ "$key" = laneReportSha256 ] && { [ "$kind" = self ] || [ "$verdict" != APPROVE ]; } && [ -z "$(field laneReportPath "$receipt")" ] && continue
      RULE_REASON="IMPORT: $name has no $key, so its report cannot be checked here. Fix: record it again with dev/build's review-receipt.sh on the clone that has the report, then export again."
      return 1
    fi
    [[ "$sum" =~ $REPORT_SHA ]] || { RULE_REASON="IMPORT: $name names $key \"${sum:0:80}\", which is not a sha256"; return 1; }
    file="$dir/reports/$sum.md"
    [ -f "$file" ] || file="$RECEIPTS_DIR/reports/$sum.md"
    [ -f "$file" ] && [ "$(sha256_of "$file")" = "$sum" ] || { RULE_REASON="IMPORT: $name names $key $sum, and neither the bundle nor this store has that copy"; return 1; }
    case "$key" in reportSha256) review_copy="$file" ;; laneReportSha256) lane_copy="$file" ;; *) proof_copy="$file" ;; esac
  done
  if [ "$kind" = attack ]; then
    attack_receipt_rule "$receipt" "$review_copy" "$lane_copy" "$proof_copy" || return 1
    file="$RECEIPTS_DIR/$name"
    if [ "$verdict" = APPROVE ] && [ -f "$file" ] && [ "$(field verdict "$file")" != APPROVE ]; then
      RULE_REASON="ATTACK-REJECTED: $file holds the verdict $(field verdict "$file") for $head, and an attack APPROVE does not replace a rejection at the same head, with --replace or without. Fix: fix what was found, commit, and attack the new head"
      return 1
    fi
    # A landing is judged at verify. When this clone holds the range, an APPROVE the base tool would refuse is not
    # imported at all.
    base="$(field baseSha "$receipt")"
    if [ "$verdict" = APPROVE ] && git cat-file -e "$base^{commit}" 2>/dev/null && git cat-file -e "$head^{commit}" 2>/dev/null; then
      judge_at "$base" "$base" "$head" || { RULE_REASON="$JUDGE_REASON"; return 1; }
    fi
    return 0
  fi
  if [ "$kind" = self ]; then
    report_rule "$review_copy" "$head" "$verdict" || return 1
    import_prereview_rule "$receipt" "$review_copy" "$head" "$verdict" || return 1
    return 0
  fi
  identity_rule "$reviewer" "$(field author "$receipt")" || return 1
  case "$reviewer" in human:*)
    if recorder_is_agent; then
      RULE_REASON="REVIEWER-ID: an agent session cannot record a review by a person ($reviewer), and import is no way around that. Fix: the person runs this import in their own terminal."
      return 1
    fi ;;
  esac
  report_rule "$review_copy" "$head" "$verdict" "$reviewer" || return 1
  [ "$verdict" = APPROVE ] || return 0
  lane_status_line_rule "$lane_copy" "$head" || return 1
  [ "$(field laneStatus "$receipt")" = "Lane-Status: DONE-VERIFIED head=$head executed=$LANE_EXECUTED" ] \
    || { RULE_REASON="IMPORT: $name has a laneStatus that its lane report copy does not end with"; return 1; }
  import_prereview_rule "$receipt" "$lane_copy" "$head" "$verdict"
}

# After the pin, an APPROVE receipt's report carries the pre-review attack section and the receipt an
# attackerTranscripts entry for each of its attackers.
import_prereview_rule() {
  [ "$4" = APPROVE ] && prereview_applies "$3" || return 0
  prereview_rule "$2" "$3" "$(field author "$1")" "$(field reviewer "$1")" || return 1
  playbook_rule "$2" "" 0 || return 1
  prereview_entries_rule "$(field attackerTranscripts "$1")" 1 || return 1
  playbook_entry_rule "$1" 1
}

# import <file> [--replace]: checks every member, copy and receipt of an export before it writes anything, and writes
# only <store>/<head sha><a suffix of the kind table> and <store>/reports/<sha256>.md. A different receipt already at a name is kept
# unless --replace.
cmd_import() {
  local bundle="" replace=0 tmp name file target bad="" added=0 same=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --replace) replace=1; shift ;;
      -*) fail "unknown argument: $1" ;;
      *) bundle="$1"; shift ;;
    esac
  done
  [ -n "$bundle" ] && [ -f "$bundle" ] || fail "import needs the file review-receipt.sh export wrote"
  tool_current_rule || fail "$RULE_REASON"
  bad="$(tar -tvf - < "$bundle" 2>/dev/null | cut -c1 | grep -v '^[-d]$' | sed -n 1p || true)"
  [ -z "$bad" ] || fail "IMPORT: $bundle holds a link or special file; an export holds regular files only"
  tar -tf - < "$bundle" > /dev/null 2>&1 || fail "IMPORT: $bundle is not a tar file"
  while IFS= read -r name; do
    name="${name#./}"
    case "$name" in ""|reports|reports/) continue ;; esac
    { [[ "$name" != */* ]] && receipt_name_kind "$name"; } || [[ "$name" =~ ^reports/[0-9a-f]{64}\.md$ ]] || fail "IMPORT: $bundle holds \"${name:0:120}\", which is no receipt or report copy name; nothing was imported"
  done < <(tar -tf - < "$bundle")
  mkdir -p "$RECEIPTS_DIR"
  tmp="$(mktemp -d "$RECEIPTS_DIR/.import.XXXXXX")"
  (cd "$tmp" && tar -xf -) < "$bundle" || { rm -rf "$tmp"; fail "IMPORT: cannot unpack $bundle"; }
  bad="$(find "$tmp" -mindepth 1 ! -type f ! -type d | sed -n 1p)"
  [ -z "$bad" ] || { rm -rf "$tmp"; fail "IMPORT: $bundle unpacked a link or special file; nothing was imported"; }
  for file in "$tmp"/reports/*.md; do
    [ -f "$file" ] || continue
    name="${file##*/}"
    [ "$(sha256_of "$file")" = "${name%.md}" ] || { rm -rf "$tmp"; fail "IMPORT: the copy reports/$name does not have that sha256; nothing was imported"; }
  done
  receipt_files "$tmp"
  for file in ${RECEIPT_FILES[@]+"${RECEIPT_FILES[@]}"}; do
    import_rule "$file" "$tmp" || { rm -rf "$tmp"; fail "$RULE_REASON; nothing was imported"; }
    target="$RECEIPTS_DIR/${file##*/}"
    if [ -f "$target" ] && ! cmp -s "$file" "$target" && [ "$replace" -eq 0 ]; then
      rm -rf "$tmp"; fail "IMPORT: $target already holds a different receipt; nothing was imported. Fix: compare the two, and pass --replace to take the imported one."
    fi
  done
  mkdir -p "$RECEIPTS_DIR/reports"
  for file in "$tmp"/reports/*.md; do
    [ -f "$file" ] || continue
    target="$RECEIPTS_DIR/reports/${file##*/}"
    [ -f "$target" ] || { cp "$file" "$target.tmp.$$" && mv "$target.tmp.$$" "$target"; }
  done
  for file in ${RECEIPT_FILES[@]+"${RECEIPT_FILES[@]}"}; do
    target="$RECEIPTS_DIR/${file##*/}"
    if cmp -s "$file" "$target" 2>/dev/null; then same=$((same + 1)); continue; fi
    cp "$file" "$target.tmp.$$" && mv "$target.tmp.$$" "$target"
    added=$((added + 1))
  done
  rm -rf "$tmp"
  printf '%s: imported %s receipts into %s (%s already there)\n' "$PROG" "$added" "$RECEIPTS_DIR" "$same"
}
