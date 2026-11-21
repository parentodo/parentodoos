---
name: verify-custom-todo
description: "Prove end to end that creating and deleting a custom Todo works against parentodo-dev: the resolver runs and no create callable does, the Todo document lands with the canonical pinned intent, an orphan receipt fails the check, and delete/archive write the expected fields. Use after any deploy that touches the custom Todo path, before calling custom Todo creation verified, or for /skill:verify-custom-todo."
user-invocable: true
---

# Verify a custom Todo against parentodo-dev

This exists because a broken custom-Todo path shipped on 2026-11-07: every gate was green while every
save silently failed. The rules suite seeded operations by hand, the Swift integration test ran on an
emulator that does not enforce `firestore.rules`, and no step ever looked at what the app produced on
the real project. The checks below are the ones that were missing.

## What the path is supposed to do

1. `POST` the callable `resolveCustomTodoWindow` once. It computes the fuzzy window and writes
   `family/{familyId}/customTodoReceipts/{todoId}` (server-write only, 7-day expiry).
2. The client writes the Todo in a Firestore transaction. Rules accept it only if every trusted field
   equals the receipt (`window_start`, `window_end`, `precision`, `due_at`, `actor_member_id`,
   `subject_kind`, `subject_member_id`) and `expires_at > request.time`.
3. The queued `customTodoCreate` operation document is written by the client, so the rules predicate
   `validCustomTodoCreateOperationPayload` must accept its payload (it carries `selection`, `today`,
   `first_weekday`).

A run that produces a receipt but no Todo is the 2026-11-07 defect, not a slow save.

## Preconditions

- `familyId` and a signed-in simulator session on the dev build (`com.2pac.parentodo.dev`, simulator
  `$SIM`, the iPhone 12 simulator from `SIM=$(node scripts/build/ui-test-simulator.js select)`).
- `gcloud auth print-access-token` works and the Firebase CLI points at `parentodo-4e4c6`.
- Record `START=$(date -u +%Y-%m-%dT%H:%M:%SZ)` before the first tap; every check is scoped to it.

## Steps

```bash
START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
```

1. In the app: tap the add button of the target section (Today), type a unique title such as
   `verify-$(date +%H%M%S)`, leave Guide = None and Subject = Family, tap Save.
2. Assert the callables, in one query:

```bash
gcloud logging read "resource.type=\"cloud_run_revision\"
  AND resource.labels.service_name=(\"resolvecustomtodowindow\" OR \"createcustomtodos\" OR \"archivetodo\")
  AND httpRequest.latency!=\"\" AND timestamp>=\"$START\"" \
  --project parentodo-4e4c6 --limit 20 \
  --format='value(timestamp,resource.labels.service_name,httpRequest.latency,httpRequest.status)'
```

- create: exactly one `resolvecustomtodowindow` with status 200, and **zero** `createcustomtodos`.
- delete: `archivetodo` must stay at zero once the soft-delete move is deployed; before that it is
  expected to appear, which is itself the finding.

3. Assert the documents (Firestore REST, admin token):

```bash
TOKEN=$(gcloud auth print-access-token)
BASE="https://firestore.googleapis.com/v1/projects/parentodo-4e4c6/databases/parentodo-dev/documents/family/$FAMILY_ID"
curl -s -H "Authorization: Bearer $TOKEN" "$BASE/todos?pageSize=200" > /tmp/todos.json
curl -s -H "Authorization: Bearer $TOKEN" "$BASE/customTodoReceipts?pageSize=200" > /tmp/receipts.json
```

- the new title exists, `status` is `pending` (or `archived` after a delete), `subject_kind` is `family`
  or `member`, `guide_id` is null;
- `shift_intent` is `{kind: "pinned", start, end, precision}` — `start`/`end`, **never**
  `window_start`/`window_end` inside the intent, or the app cannot decode the document;
- `window_start`/`window_end`/`precision` equal the matching receipt's values.

4. The check that would have caught the shipped defect - orphan receipts:

```bash
python3 - "$START" <<'PY'
import json, sys
start = sys.argv[1]
todos = {d["name"].split("/")[-1] for d in json.load(open("/tmp/todos.json")).get("documents", [])}
created = lambda d: d["fields"].get("created_at", {}).get("timestampValue", "")
receipts = [d for d in json.load(open("/tmp/receipts.json")).get("documents", []) if created(d) >= start]
orphans = [d["name"].split("/")[-1] for d in receipts if d["name"].split("/")[-1] not in todos]
print("orphan receipts since START:", orphans)
raise SystemExit(1 if orphans else 0)
PY
```

Every receipt created during this run must have a Todo. Before the 2026-11-07 fix the receipts existed and
the Todos did not; receipts left over from earlier runs belong to history, so the check is scoped to START.

5. Read the client's own error, which no server gate can see:

```bash
xcrun simctl spawn "$SIM" log show --last 10m --style compact \
  --predicate 'eventMessage CONTAINS "PERMISSION_DENIED" OR eventMessage CONTAINS "Write at"'
```

Any `Write at family/.../operations/... failed: Missing or insufficient permissions.` means the rules
refused the queued operation and the save never happened.

## Verdict

All five steps must pass before the path is called verified. A pass in steps 2-4 plus a failure in step 5
is a failure: the app told the user nothing and the database stayed unchanged.

Report: the title used, the callable lines, the document id, the intent shape, the orphan count, and any
permission line from the device log. Name anything you could not check.
