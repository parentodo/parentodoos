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

pr=""
as=""
have_pr=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)
      if [ "$#" -lt 2 ]; then usage_error "--pr requires a value"; fi
      pr="$2"
      have_pr=1
      shift 2
      ;;
    --pr=*)
      pr="${1#--pr=}"
      have_pr=1
      shift
      ;;
    --as)
      if [ "$#" -lt 2 ]; then usage_error "--as requires a login"; fi
      as="$2"
      shift 2
      ;;
    --as=*)
      as="${1#--as=}"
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
out="$(node "$guard" --pr "$pr" --as "$as" 2>&1)" || status=$?

if [ "$status" -ne 0 ]; then
  printf 'preflight: ERROR\n'
  printf 'Reason: guard exited %s\n' "$status"
  printf '%s\n' "$out"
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

while IFS= read -r line; do
  case "$line" in
    "Recommendation: "*) recommendation="${line#Recommendation: }" ;;
    "Stale: "*) stale="${line#Stale: }" ;;
    "Hold: "*) hold="${line#Hold: }"; have_hold=1 ;;
    "Card-Id: "*) card_id="${line#Card-Id: }" ;;
    "Base D: "*) base="${line#Base D: }" ;;
    "Head H: "*) head="${line#Head H: }" ;;
    "Merge tree T2: "*) t2="${line#Merge tree T2: }" ;;
  esac
done <<< "$out"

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
  exit 3
fi

if [ "$recommendation" = "MERGE-READY" ]; then
  missing=""
  if [ -z "$stale" ]; then missing="${missing} Stale"; fi
  if [ -z "$card_id" ]; then missing="${missing} Card-Id"; fi
  if [ -z "$base" ]; then missing="${missing} Base-D"; fi
  if [ -z "$head" ]; then missing="${missing} Head-H"; fi
  if [ -z "$t2" ]; then missing="${missing} Merge-tree-T2"; fi
  if [ -n "$missing" ]; then
    printf 'preflight: UNKNOWN\n'
    printf 'Reason: missing required field(s):%s\n' "$missing"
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
  exit 3
fi

printf 'preflight: UNKNOWN\n'
if [ -z "$recommendation" ]; then
  printf 'Reason: guard card has no Recommendation line\n'
else
  printf 'Reason: unrecognized recommendation: %s\n' "$recommendation"
fi
exit 3
