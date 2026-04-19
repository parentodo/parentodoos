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

## 다국어 지원 (i18n)

- [ ] 앱 전체 텍스트 다국어 지원 (한국어 → 영어, 일본어 등)
  - QuickDateOption.displayText: "오늘", "내일", "이번 주" 등 → LocalizedStringKey
  - ScheduleEditSheet: "일시", "상세 지정", "달력 & 시간", "취소", "확인" 등
  - ShiftModeSelectionView: "이 일정만", "이후 일정도 같이" 등
  - shiftConfirmText 패턴: "[todo이름]을 [기간] 미룹니다/앞당깁니다..." → 조사 처리 포함
  - HomeView: "All Todos", 시간 카테고리 헤더 등
  - 기타 모든 사용자 노출 텍스트

**Added on:** 2026-04-05
