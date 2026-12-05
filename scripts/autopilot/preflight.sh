#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'usage: preflight.sh <pr> --as <login>\n' >&2
  printf '       preflight.sh --pr <pr> --as <login>\n' >&2
}

usage_error() {
  printf 'preflight: usage error: %s\n' "$1"
  usage
  exit 3
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

valid_hex() {
  local value="$1" length="$2"
  case "$value" in
    ""|*[!0-9a-fA-F]*) return 1 ;;
  esac
  [ "${#value}" -eq "$length" ]
}

pr=""
as=""
have_pr=0
have_as=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)
      if [ "$#" -lt 2 ]; then usage_error "--pr requires a value"; fi
      if [ "$have_pr" -eq 1 ]; then usage_error "--pr specified more than once"; fi
      pr="$2"
      have_pr=1
      shift 2
      ;;
    --pr=*)
      if [ "$have_pr" -eq 1 ]; then usage_error "--pr specified more than once"; fi
      pr="${1#--pr=}"
      have_pr=1
      shift
      ;;
    --as)
      if [ "$#" -lt 2 ]; then usage_error "--as requires a login"; fi
      if [ "$have_as" -eq 1 ]; then usage_error "--as specified more than once"; fi
      as="$2"
      have_as=1
      shift 2
      ;;
    --as=*)
      if [ "$have_as" -eq 1 ]; then usage_error "--as specified more than once"; fi
      as="${1#--as=}"
      have_as=1
      shift
      ;;
    -h|--help)
      usage
      exit 3
      ;;
    -*)
      usage_error "unknown option: $1"
      ;;
    *)
      if [ "$have_pr" -eq 1 ]; then
        usage_error "unexpected argument: $1"
      fi
      pr="$1"
      have_pr=1
      shift
      ;;
  esac
done

if [ -z "$as" ]; then
  usage_error "--as <login> is required"
fi
case "$as" in
  -*) usage_error "--as must not start with a dash: $as" ;;
  *-) usage_error "--as must not end with a dash: $as" ;;
  *[!A-Za-z0-9-]*) usage_error "--as contains invalid characters: $as" ;;
esac
if [ -z "$pr" ]; then
  usage_error "PR number is required"
fi
case "$pr" in
  *[!0-9]*) usage_error "PR number must be numeric: $pr" ;;
esac

script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
guard="$script_dir/merge-guard.js"

if [ ! -f "$guard" ]; then
  printf 'preflight: NOT-BUILT\n'
  printf 'merge-guard.js not built at %s\n' "$guard"
  exit 3
fi

status=0
out="$(node "$guard" --pr "$pr" --as "$as")" || status=$?

if [ "$status" -ne 0 ]; then
  verdict=""
  while IFS= read -r guard_line; do
    case "$guard_line" in
      BLOCKED|UNKNOWN|OWNER-GATE) verdict="$guard_line" ;;
    esac
  done <<< "$out"
  if [ -z "$verdict" ]; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: guard exited %s with no readable verdict\n' "$status"
    while IFS= read -r guard_line; do
      case "$guard_line" in
        "- "*|"Reason: "*) printf '%s\n' "$guard_line" ;;
      esac
    done <<< "$out"
    exit 3
  fi
  printf 'preflight: %s\n' "$verdict"
  while IFS= read -r guard_line; do
    case "$guard_line" in
      "- "*) printf '%s\n' "$guard_line" ;;
    esac
  done <<< "$out"
  exit 3
fi

recommendation=""
stale=""
hold=""
have_hold=0
card_id=""
base=""
head=""
t2=""

recommendation_lines=0
stale_lines=0
hold_lines=0
card_id_lines=0
base_lines=0
head_lines=0
t2_lines=0
reason_lines=0

while IFS= read -r line; do
  case "$line" in
    "Recommendation: "*)
      recommendation="$(trim "${line#Recommendation: }")"
      recommendation_lines=$((recommendation_lines + 1))
      ;;
    "Stale: "*)
      stale="$(trim "${line#Stale: }")"
      stale_lines=$((stale_lines + 1))
      ;;
    "Hold: "*)
      hold="$(trim "${line#Hold: }")"
      have_hold=1
      hold_lines=$((hold_lines + 1))
      ;;
    "Card-Id: "*)
      card_id="$(trim "${line#Card-Id: }")"
      card_id_lines=$((card_id_lines + 1))
      ;;
    "Base D: "*)
      base="$(trim "${line#Base D: }")"
      base_lines=$((base_lines + 1))
      ;;
    "Head H: "*)
      head="$(trim "${line#Head H: }")"
      head_lines=$((head_lines + 1))
      ;;
    "Merge tree T2: "*)
      t2="$(trim "${line#Merge tree T2: }")"
      t2_lines=$((t2_lines + 1))
      ;;
    "Reason: "*)
      reason_lines=$((reason_lines + 1))
      ;;
  esac
done <<< "$out"

duplicates=""
if [ "$recommendation_lines" -gt 1 ]; then duplicates="${duplicates} Recommendation"; fi
if [ "$stale_lines" -gt 1 ]; then duplicates="${duplicates} Stale"; fi
if [ "$hold_lines" -gt 1 ]; then duplicates="${duplicates} Hold"; fi
if [ "$card_id_lines" -gt 1 ]; then duplicates="${duplicates} Card-Id"; fi
if [ "$base_lines" -gt 1 ]; then duplicates="${duplicates} Base-D"; fi
if [ "$head_lines" -gt 1 ]; then duplicates="${duplicates} Head-H"; fi
if [ "$t2_lines" -gt 1 ]; then duplicates="${duplicates} Merge-tree-T2"; fi
if [ -n "$duplicates" ]; then
  printf 'preflight: UNKNOWN\n'
  printf 'Reason: duplicate field line(s):%s\n' "$duplicates"
  exit 3
fi

print_reasons() {
  while IFS= read -r reason_line; do
    case "$reason_line" in
      "Reason: "*) printf '%s\n' "$reason_line" ;;
    esac
  done <<< "$out"
}

if [ "$have_hold" -eq 1 ] && [ "$hold" != "none" ]; then
  printf 'preflight: HOLD\n'
  printf 'Reason: %s\n' "$hold"
  print_reasons
  exit 3
fi

if [ "$recommendation" = "MERGE-READY" ]; then
  missing=""
  if [ -z "$stale" ]; then missing="${missing} Stale"; fi
  if [ "$have_hold" -eq 0 ]; then missing="${missing} Hold"; fi
  if [ -z "$card_id" ]; then missing="${missing} Card-Id"; fi
  if [ -z "$base" ]; then missing="${missing} Base-D"; fi
  if [ -z "$head" ]; then missing="${missing} Head-H"; fi
  if [ -z "$t2" ]; then missing="${missing} Merge-tree-T2"; fi
  if [ -n "$missing" ]; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: missing required field(s):%s\n' "$missing"
    exit 3
  fi
  if ! valid_hex "$card_id" 16; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: malformed Card-Id: %s\n' "$card_id"
    exit 3
  fi
  if ! valid_hex "$base" 40; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: malformed Base D: %s\n' "$base"
    exit 3
  fi
  if ! valid_hex "$head" 40; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: malformed Head H: %s\n' "$head"
    exit 3
  fi
  if ! valid_hex "$t2" 40; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: malformed Merge tree T2: %s\n' "$t2"
    exit 3
  fi
  if [ "$stale" != "no" ] && [ "$stale" != "none" ]; then
    printf 'preflight: BLOCKED\n'
    printf 'Reason: stale: %s\n' "$stale"
    exit 2
  fi
  printf '%s\n' "$out"
  printf 'preflight: MERGE-READY\n'
  exit 0
fi

if [ "$recommendation" = "BLOCKED" ]; then
  printf 'preflight: BLOCKED\n'
  if [ -n "$stale" ] && [ "$stale" != "no" ] && [ "$stale" != "none" ]; then
    printf 'Reason: stale: %s\n' "$stale"
  fi
  print_reasons
  exit 2
fi

if [ "$recommendation" = "OWNER-GATE" ]; then
  printf 'preflight: OWNER-GATE\n'
  print_reasons
  if [ "$reason_lines" -eq 0 ]; then
    printf 'Reason: owner gate: the owner merges this PR\n'
  fi
  exit 3
fi

printf 'preflight: UNKNOWN\n'
if [ -z "$recommendation" ]; then
  printf 'Reason: guard card has no Recommendation line\n'
else
  printf 'Reason: unrecognized recommendation: %s\n' "$recommendation"
fi
exit 3
