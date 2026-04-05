# TODOS

## Security: Tighten Firestore Rules Before Public Launch

**What:** Replace the catch-all Firestore security rule (`match /{document=**} { allow read, write: if request.auth != null; }`) with per-collection rules that restrict access to family members only.

**Why:** Currently any authenticated user can read/write any family's data. The catch-all was acceptable for early development but is a security hole for production. Todo data (schedules, child birth dates) is sensitive family information.

**Pros:** Prevents unauthorized cross-family data access. Required for App Store security review. Follows the same member-check pattern already used conceptually for invites.

**Cons:** Minimal. ~30 minutes of work. Rules need testing against Firestore emulator.

**Context:** The current rules file is at `parentodo-ios/firestore.rules`. The pattern should match family membership: `allow read, write: if request.auth.uid in get(/databases/$(database)/documents/family/$(familyId)).data.user_ids`. Apply to `todoSets/{setId}` and `todos/{todoId}` subcollections under `family/{familyId}`.

**Depends on / blocked by:** Track 1 completion (todoSets/todos collections must exist first). Deploy via `firebase deploy --only firestore:parentodo-dev` (named DB requires explicit target per known trap).

**Added by:** /plan-eng-review on 2026-04-04

## Tech Debt: ScheduleResolver 학년도(Academic Year) 지원

**What:** `ScheduleResolver.resolve()`에 학년도 경계 인식 로직 추가. 현재 `nextDate(after:forward)` 방식은 school_entry_date anchor에서 entry_month 이전 달(예: US 9월 시작인데 8월 이벤트)을 다음 해로 잘못 resolve함.

**현재 hack:** `us_ca_grade_8.json`의 "First day of school" 아이템만 `offset: 7`, 나머지는 `offset: 8`. 같은 학년 이벤트가 서로 다른 offset을 갖는 것은 데이터 모델의 의미가 깨짐.

**왜 hack이 필요했나:**
- `nextDate(after: base-1day, forward)`: Sep 1 base에서 Aug 15 target → 다음 해 Aug로 wrap (잘못됨)
- backward search 시도 → 한국 학년도(3월→2월)에서 Feb target이 이전 해로 resolve되는 역문제 발생
- forward/backward 모두 단일 전략으로는 US(Sep시작)와 KR(Mar시작) 학년도를 동시 해결 불가

**제안 해결:**
- `school_entry_date` anchor일 때 `entry_month`를 기준으로 학년도 경계 판단
- target month < entry_month → 같은 학년도 다음 해 (spring semester)
- target month >= entry_month - 1 → 같은 학년도 같은 해 (fall semester + prep month)
- 이렇게 하면 모든 아이템이 동일 offset으로 동작

**영향 범위:** `ScheduleResolver.swift`, `us_ca_grade_8.json` (offset 통일), `ScheduleResolverTests.swift`

**Added on:** 2026-04-04
