# TODOS

## Security: Tighten Firestore Rules Before Public Launch

**What:** Replace the catch-all Firestore security rule (`match /{document=**} { allow read, write: if request.auth != null; }`) with per-collection rules that restrict access to family members only.

**Why:** Currently any authenticated user can read/write any family's data. The catch-all was acceptable for early development but is a security hole for production. Todo data (schedules, child birth dates) is sensitive family information.

**Pros:** Prevents unauthorized cross-family data access. Required for App Store security review. Follows the same member-check pattern already used conceptually for invites.

**Cons:** Minimal. ~30 minutes of work. Rules need testing against Firestore emulator.

**Context:** The current rules file is at `parentodo-ios/firestore.rules`. The pattern should match family membership: `allow read, write: if request.auth.uid in get(/databases/$(database)/documents/family/$(familyId)).data.user_ids`. Apply to `todoSets/{setId}` and `todos/{todoId}` subcollections under `family/{familyId}`.

**Depends on / blocked by:** Track 1 completion (todoSets/todos collections must exist first). Deploy via `firebase deploy --only firestore:parentodo-dev` (named DB requires explicit target per known trap).

**Added by:** /plan-eng-review on 2026-04-04

**Added on:** 2026-04-04
