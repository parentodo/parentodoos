#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=testflight-dev-smoke.sh
source "$SCRIPT_DIR/testflight-dev-smoke.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
E="$TMP/evidence"
mkdir -m 700 "$E"

assert_fails() {
  if "$@" >/dev/null 2>&1; then
    printf 'expected failure: %s\n' "$*" >&2
    exit 1
  fi
}

require_evidence_dir "$E"
chmod 755 "$E"
assert_fails require_evidence_dir "$E"
chmod 700 "$E"
assert_fails require_absolute_regular_file "relative"

mkdir -p "$TMP/Payload/Parentodo.app"
cat > "$TMP/Info.json" <<'JSON'
{"CFBundleIdentifier":"com.2pac.parentodo.dev","CFBundleShortVersionString":"1.0.0","CFBundleVersion":"75"}
JSON
plutil -convert binary1 -o "$TMP/Payload/Parentodo.app/Info.plist" "$TMP/Info.json"
(
  cd "$TMP"
  zip -q -r Parentodo-dev.ipa Payload
)
[[ "$(extract_ipa_tuple "$TMP/Parentodo-dev.ipa" "$E")" == $'com.2pac.parentodo.dev\t1.0.0\t75' ]]

cat > "$E/inventory.json" <<'JSON'
{"result":{"apps":[{"bundleIdentifier":"com.2pac.parentodo.dev","shortVersionString":"1.0.0","version":"75"}]}}
JSON
[[ "$(installed_tuple_from_inventory "$E/inventory.json")" == $'com.2pac.parentodo.dev\t1.0.0\t75' ]]

cat > "$E/launch.json" <<'JSON'
{"result":{"process":{"processIdentifier":4321}}}
JSON
[[ "$(pid_from_launch_result "$E/launch.json")" == "4321" ]]

cat > "$E/zero.json" <<'JSON'
{"account_id":"u1","family_id":"f1","parent_member_id":"u1","result":"passed","screenshots":["01.png"]}
JSON
validate_flow_evidence "$E/zero.json" zero_child

cat > "$E/two.json" <<'JSON'
{"account_id":"u2","family_id":"f2","parent_member_id":"u2","child_member_ids":["c1","c2"],"result":"passed","screenshots":["02.png"]}
JSON
validate_flow_evidence "$E/two.json" two_child

cat > "$E/existing.json" <<'JSON'
{"family_id":"f3","invite_id":"i1","result":"passed","screenshots":["03.png"]}
JSON
validate_flow_evidence "$E/existing.json" existing_family

cat > "$E/bad-two.json" <<'JSON'
{"account_id":"u2","family_id":"f2","parent_member_id":"u2","child_member_ids":["c1","c1"],"result":"passed","screenshots":["02.png"]}
JSON
assert_fails validate_flow_evidence "$E/bad-two.json" two_child

write_blocked_result "$E/blocked.json" "not installed" "inventory.json"
python3 - "$E/blocked.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
assert value["state"] == "UPLOAD_COMPLETE_SMOKE_BLOCKED"
assert value["installed_tuple"] is None
PY

printf 'testflight-dev-smoke tests passed\n'
