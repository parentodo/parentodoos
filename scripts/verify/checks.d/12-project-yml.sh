#!/usr/bin/env bash
# XcodeGen config sanity for parentodo-ios/project.yml.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

yml=parentodo-ios/project.yml
case "${1:-}" in
  --staged) git diff --cached --quiet -- "$yml" && exit 0 ;;
  --all) ;;
  *) echo "usage: 12-project-yml.sh --staged|--all" >&2; exit 2 ;;
esac

status=0
line="$(grep -n 'bundleIdPrefix' "$yml" | head -n 1 | cut -d: -f1 || true)"
if [ -n "$line" ]; then
  echo "PROJECT-YML: bundleIdPrefix makes the bundle id depend on a default that tools strip silently at $yml:$line. Fix: delete that line and keep the explicit PRODUCT_BUNDLE_IDENTIFIER in the base settings."
  status=1
fi
if ! grep -qE '^ +PRODUCT_BUNDLE_IDENTIFIER: +[A-Za-z0-9.]+ *$' "$yml"; then
  echo "PROJECT-YML: no target sets an explicit PRODUCT_BUNDLE_IDENTIFIER at $yml:1. Fix: restore the PRODUCT_BUNDLE_IDENTIFIER lines of the app targets (see git diff dev/build -- $yml)."
  status=1
fi
if command -v yq >/dev/null 2>&1; then
  parse=(yq eval . "$yml")
elif command -v ruby >/dev/null 2>&1; then
  parse=(ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$yml")
else
  echo "PROJECT-YML: neither yq nor ruby is installed, so the file cannot be read as YAML, at $yml:1. Fix: brew install yq"
  exit 1
fi
if ! error="$("${parse[@]}" 2>&1 >/dev/null)"; then
  line="$(printf '%s' "$error" | grep -oE 'line [0-9]+' | head -n 1 | cut -d' ' -f2 || true)"
  echo "PROJECT-YML: the file is not valid YAML ($(printf '%s' "$error" | head -n 1)) at $yml:${line:-1}. Fix: repair the indentation or quoting on that line."
  status=1
fi
exit "$status"
