#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=testflight-dev-smoke.sh
source "$SCRIPT_DIR/testflight-dev-smoke.sh"

TMP="$(mktemp -d)"
completed=false; trap 'exit_status=$?; rm -rf "$TMP"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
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
IPA_TUPLE=$'com.2pac.parentodo.dev\t1.0.0\t75'
[[ "$(extract_ipa_tuple "$TMP/Parentodo-dev.ipa" "$E")" == "$IPA_TUPLE" ]]

cat > "$E/inventory.json" <<'JSON'
{"result":{"apps":[{"bundleIdentifier":"com.2pac.parentodo.dev","shortVersionString":"1.0.0","version":"75"}]}}
JSON
# VER-007: the installed TestFlight build must exactly match the IPA tuple.
[[ "$(installed_tuple_from_inventory "$E/inventory.json")" == "$IPA_TUPLE" ]]
cat > "$E/mismatched-build-inventory.json" <<'JSON'
{"result":{"apps":[{"bundleIdentifier":"com.2pac.parentodo.dev","shortVersionString":"1.0.0","version":"76"}]}}
JSON
assert_fails test "$(installed_tuple_from_inventory "$E/mismatched-build-inventory.json")" = "$IPA_TUPLE"

cat > "$E/launch.json" <<'JSON'
{"result":{"process":{"processIdentifier":4321}}}
JSON
[[ "$(pid_from_launch_result "$E/launch.json")" == "4321" ]]
GUIDE_TERMINATE="$E/guide-terminate.json"
GUIDE_RELAUNCH="$E/guide-relaunch.json"
GUIDE_OPERATION="$E/guide-operation.json"
printf '{}\n' > "$GUIDE_TERMINATE"
printf '{}\n' > "$GUIDE_RELAUNCH"
printf 'offline projection\n' > "$E/offline-projection.json"
printf 'relaunch projection\n' > "$E/relaunch-projection.json"
printf 'acknowledged operation\n' > "$E/acknowledged-operation.json"

python3 - "$GUIDE_OPERATION" <<'PY'
import json
import sys

def operation(state):
    return {
        "id": "guide-operation-1",
        "family_id": "family-guide",
        "schema_version": 1,
        "type": "guideCreate",
        "actor_uid": "user-1",
        "actor_member_id": "member-1",
        "payload": {
            "guide_id": "guide-1",
            "guide_version": 1,
            "subject_member_id": "child-1",
            "anchor_date": "2026-07-13",
            "subscription_id": "subscription-1",
            "activity_id": "activity-1",
            "todo_creates": [{"todo_id": "todo-1"}, {"todo_id": "todo-2"}],
        },
        "created_at": "2026-07-13T00:00:00Z",
        "state": state,
        "attempt_count": 0,
        "last_error_code": None,
        "updated_at": "2026-07-13T00:00:00Z",
    }

def stage(state, network_state):
    value = operation(state)
    return {
        "operation": value,
        "projection": {
            "operation_id": value["id"],
            "subscription_id": value["payload"]["subscription_id"],
            "todo_ids": ["todo-1", "todo-2"],
            "todo_count": 2,
        },
        "network_state": network_state,
    }

evidence = {
    "result": "passed",
    "installed_tuple": {
        "bundle_id": "com.2pac.parentodo.dev",
        "version": "1.0.0",
        "build": "75",
    },
    "family_id": "family-guide",
    "actor_member_id": "member-1",
    "guide_id": "guide-1",
    "subject_member_id": "child-1",
    "offline_add": stage("queued", "offline"),
    "relaunch": stage("queued", "offline"),
    "restore": stage("acknowledged", "restored"),
    "server_acknowledgement": {
        "database": "parentodo-dev",
        "family_id": "family-guide",
        "operation_id": "guide-operation-1",
        "state": "acknowledged",
        "updated_at": "2026-07-13T00:00:01Z",
    },
    "process_artifacts": {
        "termination": "guide-terminate.json",
        "relaunch": "guide-relaunch.json",
    },
    "artifact_refs": {
        "offline_projection": "offline-projection.json",
        "relaunch_projection": "relaunch-projection.json",
        "acknowledged_operation": "acknowledged-operation.json",
    },
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(evidence, handle)
PY

# REQ-004/REQ-006: a local-first Guide operation remains queued across termination
# and relaunch, projects exactly its Todos, then restores as acknowledged.
validate_guide_operation_evidence "$GUIDE_OPERATION" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

python3 - "$GUIDE_OPERATION" "$E" <<'PY'
import copy
import json
import sys

source, evidence_dir = sys.argv[1:]
with open(source, encoding="utf-8") as handle:
    evidence = json.load(handle)

def write(name, mutate):
    value = copy.deepcopy(evidence)
    mutate(value)
    with open(f"{evidence_dir}/{name}", "w", encoding="utf-8") as handle:
        json.dump(value, handle)

write("missing-local-first-evidence.json", lambda value: value.pop("offline_add"))
write("missing-local-artifact.json", lambda value: value["artifact_refs"].pop("offline_projection"))
write(
    "wrong-process-artifact.json",
    lambda value: value["process_artifacts"].update({"termination": "other-terminate.json"}),
)

def restarted_after_relaunch(value):
    value["relaunch"]["operation"]["id"] = "guide-operation-2"
    value["relaunch"]["projection"]["operation_id"] = "guide-operation-2"
write("restarted-after-relaunch.json", restarted_after_relaunch)

write(
    "restore-not-acknowledged.json",
    lambda value: value["restore"]["operation"].update({"state": "queued"}),
)
write(
    "server-not-acknowledged.json",
    lambda value: value["server_acknowledgement"].update({"state": "queued"}),
)
write(
    "wrong-todo-count.json",
    lambda value: value["offline_add"]["projection"].update({"todo_count": 1}),
)
write(
    "changed-todo-set.json",
    lambda value: value["relaunch"]["projection"].update({"todo_ids": ["todo-1", "todo-3"]}),
)
write(
    "duplicate-operation-todos.json",
    lambda value: value["offline_add"]["operation"]["payload"]["todo_creates"][1].update({"todo_id": "todo-1"}),
)
write(
    "duplicate-projection-todos.json",
    lambda value: value["offline_add"]["projection"].update({"todo_ids": ["todo-1", "todo-1"]}),
)
write(
    "queued-operation-error.json",
    lambda value: value["offline_add"]["operation"].update({"last_error_code": "offline-error"}),
)
write(
    "acknowledged-operation-error.json",
    lambda value: value["restore"]["operation"].update({"last_error_code": "restore-error"}),
)
PY

# REQ-006: all local-first stages and their local evidence artifacts are required.
assert_fails validate_guide_operation_evidence "$E/missing-local-first-evidence.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/missing-local-artifact.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/wrong-process-artifact.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

# VER-007: the operation evidence must identify the same exact installed build.
assert_fails validate_guide_operation_evidence "$GUIDE_OPERATION" $'com.2pac.parentodo.dev\t1.0.0\t76' "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

# REQ-007: the durable queued operation and its exact Todo set survive relaunch.
assert_fails validate_guide_operation_evidence "$E/restarted-after-relaunch.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/wrong-todo-count.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/changed-todo-set.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

# REQ-009: restore and the server acknowledgement must be acknowledged without errors.
assert_fails validate_guide_operation_evidence "$E/restore-not-acknowledged.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/server-not-acknowledged.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/queued-operation-error.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/acknowledged-operation-error.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

# REQ-007: duplicate Todo IDs are rejected in both the operation and projection.
assert_fails validate_guide_operation_evidence "$E/duplicate-operation-todos.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"
assert_fails validate_guide_operation_evidence "$E/duplicate-projection-todos.json" "$IPA_TUPLE" "$GUIDE_TERMINATE" "$GUIDE_RELAUNCH"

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
assert value["guide_operation"] is None
PY

printf 'testflight-dev-smoke tests passed\n'
completed=true
