#!/usr/bin/env bash
# run-checks: tree
# run-checks: toolchain yq --version || ruby --version
# run-checks: track A
# XcodeGen config sanity for parentodo-ios/project.yml.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

yml=parentodo-ios/project.yml
case "${1:-}" in
  --staged) source scripts/verify/lib/select.sh; select_staged PROJECT-YML -- "$yml" ;;
  --all) ;;
  *) echo "usage: 12-project-yml.sh --staged|--all" >&2; exit 2 ;;
esac

# The number of the first line of the file that matches, or nothing. grep exit 1 is "no match"; 2 or more means grep
# could not read the file, which must not read as "no match".
first_line() {
  local out rc=0
  out="$(grep -n -- "$1" "$yml")" || rc=$?
  if [ "$rc" -gt 1 ]; then
    echo "PROJECT-YML: the file could not be searched (grep ended with exit $rc), so nothing in it was judged, at $yml:1. Fix: run grep -n '$1' $yml in Terminal and repair the error it prints (a missing or unreadable file)." >&2
    return 1
  fi
  out="${out%%$'\n'*}"
  printf '%s' "${out%%:*}"
}

status=0
line="$(first_line 'bundleIdPrefix')" || exit 1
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
  echo "PROJECT-YML: neither yq nor ruby is installed, so the file cannot be read as YAML, at $yml:1. Fix: brew install yq, or run: make setup INSTALL=1"
  exit 1
fi
if ! error="$("${parse[@]}" 2>&1 >/dev/null)"; then
  line="$(printf '%s' "$error" | grep -oE 'line [0-9]+' | sed -n 1p | cut -d' ' -f2 || true)"  # green-ok: only the line number for the finding below, which is printed with or without it
  echo "PROJECT-YML: the file is not valid YAML ($(printf '%s' "$error" | sed -n 1p)) at $yml:${line:-1}. Fix: repair the indentation or quoting on that line."
  exit 1
fi

# The phase that arms the git hooks of a fresh clone must stay, and must run on every build. A key typed on the end of
# a comment line is part of the comment, so the keys are read from the parsed file, not from the text.
if [ "${parse[0]}" = yq ]; then
  json=(yq -o=json eval . "$yml")
else
  json=(ruby -ryaml -rjson -e 'puts JSON.generate(YAML.load_file(ARGV[0]))' "$yml")
fi
if ! command -v node >/dev/null 2>&1; then
  echo "PROJECT-YML: node is not installed, so the [Hooks] Arm git hooks phase cannot be read, at $yml:1. Fix: brew install node, or run: make setup INSTALL=1"
  exit 1
fi
if ! arm="$("${json[@]}" | node -e '
  const doc = JSON.parse(require("fs").readFileSync(0, "utf8")) || {};
  const phases = [...Object.values(doc.targets || {}), ...Object.values(doc.targetTemplates || {})].flatMap((t) => [...((t && t.preBuildScripts) || []), ...((t && t.postBuildScripts) || [])]);
  const arm = phases.filter((p) => p && p.name === "[Hooks] Arm git hooks");
  console.log(arm.length === 0 ? "missing" : arm.every((p) => p.basedOnDependencyAnalysis === false) ? "ok" : "analysis");
')"; then
  echo "PROJECT-YML: the build phase \"[Hooks] Arm git hooks\" could not be read, because ${json[0]} (YAML to JSON) or node failed with the error above, at $yml:1. Fix: run \"${json[0]} --version\" and \"node --version\" in Terminal and reinstall the one that fails (brew reinstall ${json[0]} or brew reinstall node)."
  exit 1
fi
line="$(first_line 'name: "\[Hooks\] Arm git hooks"')" || exit 1
case "$arm" in
  ok) ;;
  missing)
    echo "PROJECT-YML: no target has the build phase \"[Hooks] Arm git hooks\", so a fresh clone that only builds the app runs no git hook, at $yml:1. Fix: restore that phase as the first preBuildScripts entry of the app target template (git show dev/build:$yml)."
    status=1 ;;
  analysis)
    echo "PROJECT-YML: the build phase \"[Hooks] Arm git hooks\" does not set basedOnDependencyAnalysis: false (a key at the end of a comment line is part of the comment), at $yml:${line:-1}. Fix: put basedOnDependencyAnalysis: false on its own line under that phase, indented like its script: key."
    status=1 ;;
  *)
    echo "PROJECT-YML: reading the build phase \"[Hooks] Arm git hooks\" gave \"$arm\", not a known result, at $yml:1. Fix: run \"bash scripts/verify/checks.d/12-project-yml.sh --all\" in Terminal and repair the node script in that check."
    status=1 ;;
esac
exit "$status"
