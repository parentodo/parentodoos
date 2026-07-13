#!/usr/bin/env bash
set -euo pipefail

DEV_BUNDLE_ID="com.2pac.parentodo.dev"

fail() {
  printf 'testflight-dev-smoke: %s\n' "$*" >&2
  return 1
}

require_absolute_regular_file() {
  local path="$1"
  [[ "$path" = /* ]] || { fail "path must be absolute: $path"; return 1; }
  [[ -f "$path" ]] || { fail "missing regular file: $path"; return 1; }
  [[ ! -L "$path" ]] || { fail "symlink is not allowed: $path"; return 1; }
}

require_evidence_dir() {
  local path="$1"
  [[ "$path" = /* && -d "$path" && ! -L "$path" ]] || { fail "invalid RELEASE_EVIDENCE_DIR"; return 1; }
  local mode
  mode="$(stat -f '%Lp' "$path")"
  [[ "$mode" == "700" ]] || { fail "RELEASE_EVIDENCE_DIR must have mode 0700"; return 1; }
}

sha256_file() {
  shasum -a 256 "$1" | cut -d ' ' -f 1
}

extract_ipa_tuple() {
  local ipa="$1" output_dir="$2"
  local plist_entry plist_path
  plist_entry="$(unzip -Z1 "$ipa" | python3 -c 'import re,sys; print("".join(line for line in sys.stdin if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist\n", line)), end="")')"
  [[ -n "$plist_entry" && "$plist_entry" != *$'\n'* ]] || { fail "IPA must contain exactly one Payload/*.app/Info.plist"; return 1; }
  plist_path="$output_dir/embedded-Info.plist"
  unzip -p "$ipa" "$plist_entry" > "$plist_path"
  local bundle version build
  bundle="$(plutil -extract CFBundleIdentifier raw -o - "$plist_path")"
  version="$(plutil -extract CFBundleShortVersionString raw -o - "$plist_path")"
  build="$(plutil -extract CFBundleVersion raw -o - "$plist_path")"
  [[ "$bundle" == "$DEV_BUNDLE_ID" && -n "$version" && -n "$build" ]] || { fail "embedded IPA tuple is invalid"; return 1; }
  printf '%s\t%s\t%s\n' "$bundle" "$version" "$build"
}

write_blocked_result() {
  local output="$1" reason="$2" inventory_ref="$3"
  python3 - "$output" "$reason" "$inventory_ref" <<'PY'
import json, sys
path, reason, inventory = sys.argv[1:]
payload = {
  "schema_version": 1,
  "state": "UPLOAD_COMPLETE_SMOKE_BLOCKED",
  "reason": reason,
  "device_inventory_ref": inventory,
  "installed_tuple": None,
  "guide_operation": None,
  "zero_child": None,
  "two_child": None,
  "existing_family": None,
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, sort_keys=True, indent=2)
    handle.write("\n")
PY
}

installed_tuple_from_inventory() {
  local inventory="$1"
  python3 - "$inventory" "$DEV_BUNDLE_ID" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    root = json.load(handle)
bundle_id = sys.argv[2]

def walk(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk(child)

matches = []
for item in walk(root):
    bundle = item.get("bundleIdentifier") or item.get("bundle_id")
    if bundle == bundle_id:
        version = item.get("shortVersionString") or item.get("bundleShortVersionString") or item.get("versionString")
        build = item.get("version") or item.get("bundleVersion") or item.get("buildVersion")
        if version is not None and build is not None:
            matches.append((str(bundle), str(version), str(build)))
if len(matches) != 1:
    raise SystemExit(2)
print("\t".join(matches[0]))
PY
}

pid_from_launch_result() {
  local path="$1"
  python3 - "$path" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    root = json.load(handle)

def walk(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk(child)

pids = []
for item in walk(root):
    for key in ("processIdentifier", "pid"):
        value = item.get(key)
        if isinstance(value, int) and value > 0:
            pids.append(value)
if len(set(pids)) != 1:
    raise SystemExit(2)
print(pids[0])
PY
}

validate_flow_evidence() {
  local path="$1" kind="$2"
  require_absolute_regular_file "$path"
  python3 - "$path" "$kind" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
kind = sys.argv[2]
required = {
  "zero_child": ["account_id", "family_id", "parent_member_id", "result", "screenshots"],
  "two_child": ["account_id", "family_id", "parent_member_id", "child_member_ids", "result", "screenshots"],
  "existing_family": ["family_id", "invite_id", "result", "screenshots"],
}[kind]
if any(key not in value for key in required) or value.get("result") != "passed":
    raise SystemExit(2)
if kind == "zero_child" and value["account_id"] != value["parent_member_id"]:
    raise SystemExit(2)
if kind == "two_child":
    children = value["child_member_ids"]
    if len(children) != 2 or len(set(children)) != 2 or value["account_id"] != value["parent_member_id"] or value["account_id"] in children:
        raise SystemExit(2)
if not value.get("screenshots"):
    raise SystemExit(2)
PY
}
validate_guide_operation_evidence() {
  local path="$1" tuple_text="$2" terminate_result="$3" relaunch_result="$4"
  require_absolute_regular_file "$path"
  python3 - "$path" "$tuple_text" "$terminate_result" "$relaunch_result" <<'PY'
import json
import os
import sys

path, tuple_text, terminate_path, relaunch_path = sys.argv[1:]
bundle, version, build = tuple_text.split("\t")
evidence_dir = os.path.dirname(path)

def load(value_path):
    with open(value_path, encoding="utf-8") as handle:
        return json.load(handle)

def object_at(value, name):
    if not isinstance(value, dict):
        raise SystemExit(f"{name} must be an object")
    return value

def text(value, name):
    if not isinstance(value, str) or not value:
        raise SystemExit(f"{name} must be a non-empty string")
    return value

def integer(value, name):
    if isinstance(value, bool) or not isinstance(value, int):
        raise SystemExit(f"{name} must be an integer")
    return value

def fields(value, names, name):
    object_at(value, name)
    missing = [key for key in names if key not in value]
    if missing:
        raise SystemExit(f"{name} is missing {', '.join(missing)}")

def local_artifact(reference, name):
    text(reference, name)
    root = os.path.realpath(evidence_dir)
    candidate = os.path.realpath(os.path.join(root, reference))
    if os.path.commonpath([root, candidate]) != root or not os.path.isfile(candidate):
        raise SystemExit(f"{name} must reference a regular artifact inside RELEASE_EVIDENCE_DIR")

evidence = object_at(load(path), "guide operation evidence")
fields(evidence, [
    "result", "installed_tuple", "family_id", "actor_member_id", "guide_id",
    "subject_member_id", "offline_add", "relaunch", "restore",
    "server_acknowledgement", "process_artifacts", "artifact_refs"
], "guide operation evidence")
if evidence["result"] != "passed":
    raise SystemExit("guide operation evidence result must be passed")
if evidence["installed_tuple"] != {"bundle_id": bundle, "version": version, "build": build}:
    raise SystemExit("guide operation evidence tuple does not match the installed IPA")
for key in ("family_id", "actor_member_id", "guide_id", "subject_member_id"):
    text(evidence[key], key)

if not isinstance(load(terminate_path), dict) or not isinstance(load(relaunch_path), dict):
    raise SystemExit("termination and relaunch results must be JSON objects")
if evidence["process_artifacts"] != {
    "termination": os.path.basename(terminate_path),
    "relaunch": os.path.basename(relaunch_path),
}:
    raise SystemExit("guide operation evidence must reference this run's termination and relaunch artifacts")

artifacts = object_at(evidence["artifact_refs"], "artifact_refs")
fields(artifacts, ["offline_projection", "relaunch_projection", "acknowledged_operation"], "artifact_refs")
for key in ("offline_projection", "relaunch_projection", "acknowledged_operation"):
    local_artifact(artifacts[key], f"artifact_refs.{key}")

operation_id = None
subscription_id = None
todo_ids = None

def stage(name, expected_state, expected_network_state):
    global operation_id, subscription_id, todo_ids
    value = object_at(evidence[name], name)
    fields(value, ["operation", "projection", "network_state"], name)
    if value["network_state"] != expected_network_state:
        raise SystemExit(f"{name} must record network_state={expected_network_state}")
    operation = object_at(value["operation"], f"{name}.operation")
    fields(operation, [
        "id", "family_id", "schema_version", "type", "actor_uid", "actor_member_id",
        "payload", "created_at", "state", "attempt_count", "last_error_code", "updated_at"
    ], f"{name}.operation")
    for key in ("id", "family_id", "actor_uid", "actor_member_id", "created_at", "updated_at"):
        text(operation[key], f"{name}.operation.{key}")
    if operation["family_id"] != evidence["family_id"] or operation["actor_member_id"] != evidence["actor_member_id"]:
        raise SystemExit(f"{name} operation family or actor does not match the evidence root")
    if integer(operation["schema_version"], f"{name}.operation.schema_version") != 1:
        raise SystemExit(f"{name} operation schema_version must be 1")
    if integer(operation["attempt_count"], f"{name}.operation.attempt_count") < 0:
        raise SystemExit(f"{name} operation attempt_count must be non-negative")
    if operation["type"] != "guideCreate" or operation["state"] != expected_state:
        raise SystemExit(f"{name} must record a {expected_state} guideCreate operation")

    payload = object_at(operation["payload"], f"{name}.operation.payload")
    fields(
        payload,
        ["guide_id", "guide_version", "subject_member_id", "anchor_date", "subscription_id", "activity_id", "todo_creates"],
        f"{name}.operation.payload"
    )
    if payload["guide_id"] != evidence["guide_id"] or payload["subject_member_id"] != evidence["subject_member_id"]:
        raise SystemExit(f"{name} payload Guide or Member does not match the evidence root")
    if integer(payload["guide_version"], f"{name}.operation.payload.guide_version") < 1:
        raise SystemExit(f"{name} operation payload guide_version must be positive")
    text(payload["anchor_date"], f"{name}.operation.payload.anchor_date")
    candidate_subscription_id = text(payload["subscription_id"], f"{name}.operation.payload.subscription_id")
    text(payload["activity_id"], f"{name}.operation.payload.activity_id")
    creates = payload["todo_creates"]
    if not isinstance(creates, list) or not creates:
        raise SystemExit(f"{name} operation payload must include created Todos")
    candidate_ids = []
    for index, create in enumerate(creates):
        object_at(create, f"{name}.operation.payload.todo_creates[{index}]")
        candidate_ids.append(
            text(
                create.get("todo_id", create.get("id")),
                f"{name}.operation.payload.todo_creates[{index}].todo_id"
            )
        )
    if len(candidate_ids) != len(set(candidate_ids)):
        raise SystemExit(f"{name} operation payload contains duplicate Todo IDs")

    projection = object_at(value["projection"], f"{name}.projection")
    fields(projection, ["operation_id", "subscription_id", "todo_ids", "todo_count"], f"{name}.projection")
    visible_ids = projection["todo_ids"]
    if projection["operation_id"] != operation["id"] or projection["subscription_id"] != candidate_subscription_id:
        raise SystemExit(f"{name} projection is not tied to its operation")
    if not isinstance(visible_ids, list) or any(not isinstance(item, str) or not item for item in visible_ids):
        raise SystemExit(f"{name} projection Todo IDs are invalid")
    if len(visible_ids) != len(set(visible_ids)) or integer(projection["todo_count"], f"{name}.projection.todo_count") != len(visible_ids):
        raise SystemExit(f"{name} projection has duplicate Todo IDs or an invalid count")
    if set(visible_ids) != set(candidate_ids):
        raise SystemExit(f"{name} projection does not contain exactly the operation Todos")

    if operation_id is None:
        operation_id, subscription_id, todo_ids = operation["id"], candidate_subscription_id, candidate_ids
    elif operation["id"] != operation_id or candidate_subscription_id != subscription_id or set(candidate_ids) != set(todo_ids):
        raise SystemExit(f"{name} does not preserve the original queued Guide operation")
    return operation

offline = stage("offline_add", "queued", "offline")
relaunch = stage("relaunch", "queued", "offline")
restore = stage("restore", "acknowledged", "restored")
if offline["last_error_code"] is not None or relaunch["last_error_code"] is not None:
    raise SystemExit("queued Guide operation evidence must not hide a terminal error")
if restore["last_error_code"] is not None:
    raise SystemExit("acknowledged Guide operation evidence must not retain an error code")

acknowledgement = object_at(evidence["server_acknowledgement"], "server_acknowledgement")
fields(acknowledgement, ["database", "family_id", "operation_id", "state", "updated_at"], "server_acknowledgement")
if acknowledgement["database"] != "parentodo-dev" or acknowledgement["state"] != "acknowledged":
    raise SystemExit("server acknowledgement must be acknowledged in parentodo-dev")
if acknowledgement["family_id"] != evidence["family_id"] or acknowledgement["operation_id"] != operation_id:
    raise SystemExit("server acknowledgement does not match the durable Guide operation")
text(acknowledgement["updated_at"], "server_acknowledgement.updated_at")
PY
}

main() {
  : "${RELEASE_EVIDENCE_DIR:?RELEASE_EVIDENCE_DIR is required}"
  : "${TEST_DEVICE_UDID:?TEST_DEVICE_UDID is required}"
  : "${IPA_PATH:?IPA_PATH is required}"
  : "${APP_STORE_CONNECT_RECEIPT:?APP_STORE_CONNECT_RECEIPT is required}"
  require_evidence_dir "$RELEASE_EVIDENCE_DIR"
  require_absolute_regular_file "$IPA_PATH"
  require_absolute_regular_file "$APP_STORE_CONNECT_RECEIPT"

  local copied_ipa="$RELEASE_EVIDENCE_DIR/Parentodo-dev.ipa"
  if [[ -e "$copied_ipa" ]]; then
    [[ "$(sha256_file "$copied_ipa")" == "$(sha256_file "$IPA_PATH")" ]] || { fail "existing IPA evidence differs"; return 1; }
  else
    cp -p "$IPA_PATH" "$copied_ipa"
    chmod 600 "$copied_ipa"
  fi
  local ipa_sha
  ipa_sha="$(sha256_file "$copied_ipa")"
  printf '%s  Parentodo-dev.ipa\n' "$ipa_sha" > "$RELEASE_EVIDENCE_DIR/Parentodo-dev.ipa.sha256"

  local ipa_tuple receipt_tuple
  ipa_tuple="$(extract_ipa_tuple "$copied_ipa" "$RELEASE_EVIDENCE_DIR")"
  receipt_tuple="$(python3 - "$APP_STORE_CONNECT_RECEIPT" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
print("\t".join(str(value[key]) for key in ("bundle_id", "version", "build")))
PY
)"
  [[ "$ipa_tuple" == "$receipt_tuple" ]] || { fail "IPA tuple does not match ASC receipt"; return 1; }

  local inventory="$RELEASE_EVIDENCE_DIR/device-apps.json"
  xcrun devicectl device info apps --device "$TEST_DEVICE_UDID" --bundle-id "$DEV_BUNDLE_ID" --json-output "$inventory"
  local installed_tuple
  if ! installed_tuple="$(installed_tuple_from_inventory "$inventory")" || [[ "$installed_tuple" != "$ipa_tuple" ]]; then
    write_blocked_result "$RELEASE_EVIDENCE_DIR/new-build-smoke.json" "Exact TestFlight build is not installed on the designated device" "device-apps.json"
    return 2
  fi

  local launch_result="$RELEASE_EVIDENCE_DIR/01-launch.json"
  local terminate_result="$RELEASE_EVIDENCE_DIR/02-terminate.json"
  local relaunch_result="$RELEASE_EVIDENCE_DIR/03-relaunch.json"
  xcrun devicectl device process launch --device "$TEST_DEVICE_UDID" --json-output "$launch_result" "$DEV_BUNDLE_ID"
  local launched_pid
  launched_pid="$(pid_from_launch_result "$launch_result")"
  xcrun devicectl device process terminate --device "$TEST_DEVICE_UDID" --pid "$launched_pid" --json-output "$terminate_result"
  xcrun devicectl device process launch --device "$TEST_DEVICE_UDID" --json-output "$relaunch_result" "$DEV_BUNDLE_ID"
  local guide_operation="$RELEASE_EVIDENCE_DIR/smoke-guide-offline-relaunch.json"
  validate_guide_operation_evidence "$guide_operation" "$ipa_tuple" "$terminate_result" "$relaunch_result"

  local zero="$RELEASE_EVIDENCE_DIR/smoke-zero-child.json"
  local two="$RELEASE_EVIDENCE_DIR/smoke-two-child.json"
  local existing="$RELEASE_EVIDENCE_DIR/smoke-existing-family.json"
  validate_flow_evidence "$zero" zero_child
  validate_flow_evidence "$two" two_child
  validate_flow_evidence "$existing" existing_family

  python3 - "$RELEASE_EVIDENCE_DIR/new-build-smoke.json" "$ipa_sha" "$ipa_tuple" "$APP_STORE_CONNECT_RECEIPT" "$inventory" "$guide_operation" "$zero" "$two" "$existing" <<'PY'
import json, sys
output, ipa_sha, tuple_text, receipt, inventory, guide_operation, zero, two, existing = sys.argv[1:]
bundle, version, build = tuple_text.split("\t")
def load(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)
payload = {
  "schema_version": 1,
  "state": "RELEASE_ACCEPTED",
  "ipa_sha256": ipa_sha,
  "installed_tuple": {"bundle_id": bundle, "version": version, "build": build},
  "app_store_connect_receipt_ref": receipt,
  "device_inventory_ref": inventory,
  "guide_operation": load(guide_operation),
  "zero_child": load(zero),
  "two_child": load(two),
  "existing_family": load(existing),
  "failures": [],
}
with open(output, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, sort_keys=True, indent=2)
    handle.write("\n")
PY
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
