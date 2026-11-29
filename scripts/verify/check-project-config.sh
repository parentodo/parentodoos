#!/bin/bash
# Project settings that keep the app in Swift 6 mode and in its product scope.
#
#   CONFIG:SWIFT6_REQUIRED  every SWIFT_VERSION is 6 or newer, no SWIFT_STRICT_CONCURRENCY below
#                           complete, no -swift-version / -language-mode / -strict-concurrency flag.
#   CONFIG:PRODUCT_SCOPE    TARGETED_DEVICE_FAMILY is "1" (iPhone only), no upside-down orientation.
#
# Usage: check-project-config.sh --all | --staged
#   --all     reads parentodo-ios/project*.yml in the work tree; inside an Xcode build phase it also
#             reads the resolved SWIFT_VERSION and TARGETED_DEVICE_FAMILY build settings.
#   --staged  reads the staged copy of each staged parentodo-ios/project*.yml.
# PROJECT_CONFIG_ROOT overrides the repo root (tests).

set -euo pipefail

ROOT="${PROJECT_CONFIG_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
MODE="${1:---all}"
PREFIX=""
[ -n "${XCODE_VERSION_ACTUAL:-}" ] && PREFIX="error: "
FAILED=0

report() {
  echo "${PREFIX}$1" >&2
  FAILED=1
}

check_text() {
  local name="$1" text="$2" line_no=0 line key value
  local saw_swift_version=0
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1))
    line="${line%%#*}"
    if [[ "$line" =~ ^[[:space:]]*\"?([A-Z_]+)(\[[^]]*\])?\"?:[[:space:]]*(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      value="${BASH_REMATCH[3]}"
      value="${value//\"/}"
      value="${value//\'/}"
      value="${value%"${value##*[![:space:]]}"}"
      case "$key" in
        SWIFT_VERSION)
          saw_swift_version=1
          if ! [[ "$value" =~ ^([0-9]+) ]] || [ "${BASH_REMATCH[1]}" -lt 6 ]; then
            report "CONFIG:SWIFT6_REQUIRED: SWIFT_VERSION is ${value:-empty} at $name:$line_no. Fix: set SWIFT_VERSION: \"6.0\" and fix the isolation error the compiler names. Do not lower the language mode."
          fi
          ;;
        SWIFT_STRICT_CONCURRENCY)
          if [ "$value" != "complete" ]; then
            report "CONFIG:SWIFT6_REQUIRED: SWIFT_STRICT_CONCURRENCY is ${value:-empty} at $name:$line_no. Fix: delete the line. Swift 6 mode already checks concurrency in full."
          fi
          ;;
        TARGETED_DEVICE_FAMILY)
          if [ "$value" != "1" ]; then
            report "CONFIG:PRODUCT_SCOPE: TARGETED_DEVICE_FAMILY is ${value:-empty} at $name:$line_no. Fix: set TARGETED_DEVICE_FAMILY: \"1\". Parentodo ships on iPhone only."
          fi
          ;;
      esac
    fi
    if [[ "$line" =~ -swift-version|-language-mode|-strict-concurrency ]]; then
      report "CONFIG:SWIFT6_REQUIRED: a compiler flag sets the Swift language mode at $name:$line_no. Fix: remove the flag. SWIFT_VERSION \"6.0\" is the only language-mode setting."
    fi
    if [[ "$line" == *PortraitUpsideDown* ]]; then
      report "CONFIG:PRODUCT_SCOPE: the upside-down orientation is listed at $name:$line_no. Fix: remove UIInterfaceOrientationPortraitUpsideDown. The app supports portrait and both landscapes only."
    fi
  done <<< "$text"
  if [ "$name" = "parentodo-ios/project.yml" ] && [ "$saw_swift_version" -eq 0 ]; then
    report "CONFIG:SWIFT6_REQUIRED: no SWIFT_VERSION at $name:1. Fix: add SWIFT_VERSION: \"6.0\" under settings.base. Without it XcodeGen picks Swift 5."
  fi
}

check_build_settings() {
  if [ -n "${SWIFT_VERSION:-}" ]; then
    if ! [[ "$SWIFT_VERSION" =~ ^([0-9]+) ]] || [ "${BASH_REMATCH[1]}" -lt 6 ]; then
      report "CONFIG:SWIFT6_REQUIRED: the build runs with SWIFT_VERSION=$SWIFT_VERSION at build setting SWIFT_VERSION. Fix: remove the override from the xcodebuild command or the scheme; the project sets 6.0."
    fi
  fi
  if [ -n "${TARGETED_DEVICE_FAMILY:-}" ] && [ "$TARGETED_DEVICE_FAMILY" != "1" ]; then
    report "CONFIG:PRODUCT_SCOPE: the build runs with TARGETED_DEVICE_FAMILY=$TARGETED_DEVICE_FAMILY at build setting TARGETED_DEVICE_FAMILY. Fix: remove the override; the project sets 1 (iPhone only)."
  fi
}

case "$MODE" in
  --all)
    shopt -s nullglob
    for path in "$ROOT"/parentodo-ios/project*.yml; do
      check_text "parentodo-ios/$(basename "$path")" "$(cat "$path")"
    done
    if [ -n "${XCODE_VERSION_ACTUAL:-}" ]; then check_build_settings; fi
    ;;
  --staged)
    # Through a variable, so a failure to list stops the check instead of reading as "nothing staged".
    staged="$(cd "$ROOT" && node "$(dirname "${BASH_SOURCE[0]}")/lib/changed-paths.js" --staged --present -- 'parentodo-ios/project*.yml')"
    while IFS= read -r rel; do
      [ -z "$rel" ] || check_text "$rel" "$(git -C "$ROOT" show ":$rel")"
    done <<<"$staged"
    ;;
  *)
    echo "usage: check-project-config.sh --all | --staged" >&2
    exit 2
    ;;
esac

exit "$FAILED"
