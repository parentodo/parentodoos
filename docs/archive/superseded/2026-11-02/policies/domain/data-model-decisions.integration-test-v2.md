# Parentodo 데이터 모델 의사결정 로그 — Integration Test 우선 v2

> 작성일: 2026-06-01
> 기준 문서: [`review-integration-test-scenarios.md`](../../plans/testing/review-integration-test-scenarios.md)
> 이전 문서: [`data-model-decisions.md`](../../data-model-decisions.md)
> 목적: Phase 1 Integration Test 시나리오(H1-H10, C1-C5)를 우선순위로 삼아 데이터 모델 결정을 재정렬한다.

---

## 0. 문서 권위 계층

이 문서는 `data-model-decisions.md`의 **Integration Test 우선 v2**이다.

권위 순서:

1. `review-integration-test-scenarios.md` — Phase 1 구현 검증 기준
2. 이 문서 — 테스트 기준을 반영한 데이터 모델 결정 v2
3. `data-model-decisions.md` — 원본 논의 로그. 이 문서와 충돌하는 부분은 superseded
4. 기타 인접 문서 및 seed 파일

`data-model-decisions.md`가 스스로 canonical이라고 선언한 부분은 이 v2에서 superseded 된다. Phase 1 구현자는 **테스트 시나리오와 이 문서의 결정을 우선**한다.

> **2026-08-06 Round 5 구현 보정:** 아래의 초기 C1 hard block 서술은 현재 구현 계약으로 superseded 된다. `min_interval_from_previous`는 iOS의 read-time `satisfied`/`violated`/`unknown` 파생 상태와 UI 배지로만 표시하며, 해당 위반을 이유로 클라이언트·Cloud Functions·Rules가 쓰기를 거부하지 않는다. `commitChainShift`는 `expected_updated_at_by_todo_id` 동시성 precondition과 payload 계약만 검증한다.

---

## 1. v2 핵심 변경 요약

| 영역 | v1 원문 방향 | Integration Test 우선 v2 결정 |
|---|---|---|
| Guide unsubscribe | pending Todo archive 후 resubscribe restore | **pending Todo 유지**. `unsubscribed_at`만 토글하고 gap Todo만 생성 |
| Archive purge field | `archived_at + 30d` 중심 | **Todo purge 기준은 `pending_purge_at = now + 30d`** |
| 완료 Undo | 10초 Undo 제거, confirmation 중심 | **완료 직후 10초 Undo 필수** |
| Activity action | `.todoCompleted`, `.todoShiftedSolo`, `.todoShiftedChain`, `.guideMigrationApplied` | **`.todoDone`, `.todoShifted`, `.guideUpgradeApplied`** |
| Activity actor field | `actor_member_id` | **`created_by`** |
| Phase 1 AnchorKind | 실사용 `.birthDate`, `schoolEntryDate`는 Phase 2 성격 | **`birthDate`와 `schoolEntryDate` 모두 Phase 1 테스트 대상** |
| Member hard delete | subscription soft-delete/이력 유지 | **subscription hard delete + orphan cleanup** |
| Offline | 일반 offline/LWW 서술 | **SQLite local cache + 2-5초 deferred sync + Firestore sync queue** |

---

## 2. Phase 1 Canonical 데이터 계약

### 2.1 Status와 Todo lifecycle

```swift
enum Status: String, Codable {
    case pending
    case done
    case skipped
    case archived
}
```

Phase 1 테스트 기준 상태 전이:

| From | To | Trigger | 필수 부수효과 |
|---|---|---|---|
| pending | done | Todo 완료 | `completed_at`, `completed_by`, Activity `.todoDone` |
| done | pending | 완료 후 10초 내 Undo | `completed_at = nil`, `completed_by = nil`, Activity 복원 정보 유지 |
| pending/done/skipped | archived | Todo archive 또는 Member cascade | `pending_purge_at = now + 30d` |
| archived | hard delete | `pending_purge_at <= now` Cloud Function | Todo와 관련 Activity 동시 정리 |

Canonical purge field:

```swift
struct Todo {
    var status: Status
    var pending_purge_at: Timestamp?  // status == .archived일 때 30일 hard-delete 예정 시각
    var completed_at: Timestamp?
    var completed_by: String?
    var updated_at: Timestamp
    var updated_by: String
}
```

결정:

- Todo archive의 30일 purge 기준은 `pending_purge_at`이다.
- `archived_at`은 원본 문서의 legacy field로 취급한다. Phase 1 integration test 구현에서는 `pending_purge_at`을 사용한다.
- `status == .archived`이면 `pending_purge_at != nil`이어야 한다.
- 완료 직후 10초 Undo는 Phase 1 필수 UX/데이터 동작이다.
- 10초 Undo는 archive가 아니라 완료 취소이므로 `pending_purge_at`은 null/nil 상태를 유지한다.

### 2.2 Activity Log 계약

Canonical Activity wire fields:

```swift
struct Activity {
    let activity_id: String
    let family_id: String
    let action: ActivityAction
    let created_by: String          // memberId 또는 parent actor id
    let created_at: Timestamp
    let target_todo_ids: [String]
    let target_member_id: String?
    let target_subscription_id: String?
    let previous_status: Status?
    let before_snapshot: [TodoSnapshot]
    let after_snapshot: [TodoSnapshot]
}
```

Canonical Phase 1 action names:

```swift
enum ActivityAction: String, Codable {
    case todoCreated = ".todoCreated"
    case todoDone = ".todoDone"
    case todoUndone = ".todoUndone"
    case todoSkipped = ".todoSkipped"
    case todoShifted = ".todoShifted"
    case todoArchived = ".todoArchived"
    case todoRestored = ".todoRestored"
    case todoHardDeleted = ".todoHardDeleted"
    case memberArchived = ".memberArchived"
    case memberDeleted = ".memberDeleted"
    case memberRestored = ".memberRestored"
    case subscriptionSubscribed = ".subscriptionSubscribed"
    case subscriptionUnsubscribed = ".subscriptionUnsubscribed"
    case guideUpgradeApplied = ".guideUpgradeApplied"
    case chainShiftConflict = ".chainShiftConflict"
}
```

결정:

- `created_by`가 canonical actor field다.
- `actor_member_id`는 legacy alias로만 본다. 새 테스트와 새 구현은 `created_by`를 검증한다.
- Todo 완료 Activity는 `.todoDone`이고 `previous_status = "pending"`을 기록한다.
- Chain shift 성공 Activity는 범위가 단일/복수 여부와 관계없이 `.todoShifted`이다.
- Guide critical upgrade Activity는 `.guideUpgradeApplied`이다.
- Activity 목록 조회는 `created_at` range filter + Firestore 자동 단일 필드 `created_at DESC` 인덱스를 기준으로 한다. 별도의 `activities(created_at DESC)` 복합 인덱스는 정의하지 않는다.

### 2.3 GuideSubscription lifecycle

Canonical subscription id:

```swift
subscription_id = "${guide_id}__${member_id}"
```

Canonical structure:

```swift
struct GuideSubscription {
    let subscription_id: String
    let guide_id: String
    let anchor_ref: AnchorRef
    var subject_kind: SubjectKind
    var subject_member_id: String?
    var guide_version: Int
    let subscribed_at: Timestamp
    var unsubscribed_at: Timestamp?  // nil/null 또는 missing이면 active
    let subscribed_by: String
}
```

결정:

- Unsubscribe는 `subscription.unsubscribed_at = now`만 설정한다.
- Unsubscribe 시 기존 pending Todo는 **archive하지 않는다**.
- Done/skipped Todo도 그대로 유지한다.
- Resubscribe는 같은 deterministic document id를 재사용한다.
- Resubscribe는 `unsubscribed_at = nil`로 active 복구한다.
- Resubscribe 시 기존 pending Todo(T1/T2/T3)는 유지하고, 해지 기간 동안 누락된 missing Todo만 batch create 한다.
- 중복 생성을 막기 위해 `(subscription_id, guide_rule_id 또는 sort_order, anchor_ref)` 기반 idempotency check가 필요하다.

Superseded:

- 원본 `data-model-decisions.md`의 “구독 종료 시 pending Todo archived” 결정은 폐기한다.
- 원본의 “resubscribe 시 archived pending restore” 흐름은 폐기한다. v2에서는 pending이 archive되지 않으므로 restore 대상이 아니다.

### 2.4 AnchorKind와 재계산 trigger

```swift
enum AnchorKind: String, Codable {
    case birthDate
    case dueDate
    case schoolEntryDate
    case weddingDate
}
```

Phase 1 테스트 대상:

- `birthDate`
- `schoolEntryDate`

결정:

- Phase 1에서 `birthDate`와 `schoolEntryDate`는 모두 실사용 anchor다.
- `Member.birthDate`가 null에서 valid date로 바뀌면 Cloud Function `onUpdate`가 pending Todo의 resolved window를 재계산한다.
- `Member.schoolEntryDate` 변경도 같은 trigger 대상이다.
- Cascade 범위는 `anchor_ref.owner_member_id == changed_member_id`인 Todo에 한정한다.
- 형제/다른 member의 Todo는 변경하지 않는다.

### 2.5 Schedule / ResolvedWindow / ShiftIntent

기본 결정은 원본 문서의 `ShiftIntent` 모델을 유지하되 테스트 action 이름과 precondition을 v2 기준으로 정렬한다.

```swift
enum ShiftIntent: Codable, Equatable {
    case none
    case relativeOffset(DateComponentsWrapper)
    case pinned(start: String, end: String, precision: Precision)
}
```

결정:

- ResolvedWindow는 `anchor + schedule_rule + anchor_offset + shift_intent`로 계산한다.
- Home list는 `status == .pending`만 표시한다.
- Member filter는 `subject_member_id` 또는 `anchor_ref.owner_member_id` 기준으로 해당 member의 Todo만 표시한다.
- 개별 shift와 chain shift 모두 성공 Activity는 `.todoShifted`이다.
- Chain shift는 local compute 후 batch/transaction으로 all-or-nothing 적용한다.
- `min_interval_from_previous` 위반은 write를 hard block하지 않는다. iOS가 동일 구독의 Rule Todo pair를 read-time에 평가해 `satisfied`/`violated`/`unknown` 배지를 파생하고, `commitChainShift`는 `stale_updated_at` 동시성 precondition만 거부한다.

### 2.6 Conflict / LWW / 동시성

결정:

- 일반 동시 편집은 Firestore LWW를 사용한다.
- LWW 결과는 Activity Log로 추적한다.
- Chain shift는 단순 LWW가 아니라 `updated_at` precondition을 사용한다.
- Chain 대상 Todo 중 하나라도 `updated_at` mismatch가 발생하면 전체 transaction은 실패한다.
- 실패 시 Activity `.chainShiftConflict`를 기록하고 client local cache를 원복한다.
- UI는 “다른 기기에서 수정됨” 배너를 표시한다.

### 2.7 Offline 동작

Phase 1 offline 계약:

- Local cache는 SQLite를 사용한다.
- Offline 상태의 Todo 완료/shift는 optimistic update로 즉시 UI 반영한다.
- Online 복구 후 2-5초 내 deferred sync를 시작한다.
- Firestore sync queue는 local operation order를 보존한다.
- Offline 완료가 sync되면 `.todoDone` Activity를 생성한다.
- Offline 완료 후 10초 Undo가 발생하면 sync queue의 완료 operation을 취소하거나 보상 operation으로 정렬해야 한다.

### 2.8 Member hard delete cascade

Integration Test C3 기준 결정:

- Member hard delete trigger는 Cloud Function transaction으로 처리한다.
- 대상 member의 pending Todo는 `status = .archived`, `pending_purge_at = now + 30d`로 변경한다.
- 대상 member의 GuideSubscription은 hard delete 한다.
- Subscription hard delete 후 orphan Todo/Activity 참조가 남지 않도록 정리한다.
- 30일 경과 후 Todo와 관련 Activity를 함께 hard delete 한다.
- Activity hard delete는 Todo hard delete와 referential integrity를 유지해야 한다.

원본 문서의 “subscription soft delete/이력 유지” 결정은 C3 기준에서 superseded 된다.

### 2.9 Guide upgrade

Guide metadata:

```json
{
  "guide_id": "newborn_vaccination",
  "version": "2.0",
  "update_policy": "critical"
}
```

결정:

- `update_policy = "critical"`인 Guide v2 배포는 Cloud Function trigger 대상이다.
- 기존 pending Todo의 `schedule_rule`을 v1에서 v2로 batch update 한다.
- ResolvedWindow를 재계산한다.
- UI는 “새로운 정보 적용됨” 알림을 표시한다.
- Activity는 `.guideUpgradeApplied`를 기록한다.
- Flexible guide는 사용자 선택 UI를 사용한다.

---

## 3. Integration Test Coverage Matrix

| Scenario | v2 결정 반영 |
|---|---|
| H1. 매일 아침 Todo List 확인 | `status == pending` 필터, member filter, ResolvedWindow 계산 |
| H2. Todo 완료 표시 | pending → done, `.todoDone`, `previous_status`, `completed_at`, optional `occurred_on` |
| H3. 일정 미루기 | 개별/chain shift, `.relativeOffset`, `.todoShifted`, `commitChainShift` server transaction |
| H4. 예정된 일정 확인 | schedule_rule snapshot, window/precision 계산 |
| H5. 가족 공유 | Firestore listener, LWW, Activity `created_by` |
| H6. Archive/Restore | 10초 Undo, `pending_purge_at`, 30일 hard delete, todo+activity integrity |
| H7. Guide 구독/해지 | deterministic subscription id, `unsubscribed_at` toggle, pending Todo 유지, missing Todo 생성 |
| H8. 회고 조회 | Activity `created_at` range query, `created_at DESC` index, todo reference resolve |
| H9. 다중 자녀 | `schoolEntryDate` Phase 1, member별 anchor 분리, 변경 member만 cascade |
| H10. Offline 사용 | SQLite cache, optimistic update, 2-5초 deferred sync, Firestore sync queue |
| C1. Min-interval read-time 상태 | iOS pair evaluator + UI 배지, 파생 결과 미저장, write hard block 없음 |
| C2. birthDate Trigger | null anchor → valid anchor Cloud Function 재계산 |
| C3. Member 삭제 Cascade | Todo archive with `pending_purge_at`, subscription hard delete, 30일 purge |
| C4. Guide 업그레이드 | `update_policy = critical`, pending batch update, `.guideUpgradeApplied` |
| C5. Chain Shift 동시성 | `updated_at` precondition, transaction atomicity, `.chainShiftConflict`, UI banner |

---

## 4. Superseded 원본 결정 목록

| 원본 위치 | Superseded 내용 | v2 대체 결정 |
|---|---|---|
| §0-bis | `data-model-decisions.md`가 canonical | Integration test 문서가 최우선 |
| §2.5 | 10초 Undo 제거 | 10초 Undo 필수 |
| §2.5 | Todo purge 기준 `archived_at + 30d` | `pending_purge_at = now + 30d` |
| §2.5 | Hard delete 즉시 confirmation 중심 | Archive 후 30일 Cloud Function purge가 테스트 기준 |
| §2.6 | Unsubscribe 시 pending Todo archive | Unsubscribe 시 pending Todo 유지 |
| §2.6 | Resubscribe 시 archived pending restore | Existing pending 유지 + missing Todo 생성 |
| §2.7-bis | `.todoCompleted`, `.todoShiftedSolo`, `.todoShiftedChain`, `.guideMigrationApplied` | `.todoDone`, `.todoShifted`, `.guideUpgradeApplied` |
| §2.7-bis | `actor_member_id` | `created_by` |
| §5 snapshot | `schoolEntryDate` Phase 2 | `schoolEntryDate` Phase 1 test 대상 |
| §5 snapshot | Todo `archived_at` invariant | Todo `pending_purge_at` invariant |

---

## 5. Implementation Acceptance Checklist

Phase 1 구현 완료 판정은 아래를 모두 만족해야 한다.

표기:
- `[x]` 이 브랜치에서 구현 및 local build 검증 완료.
- `[ ]` 아직 미구현이거나 이 저장소 밖 Cloud Function/server 작업이 필요.

### Firestore / Cloud Function

- [x] Todo archive writes `pending_purge_at = now + 30d` (`TodoStatusTransitionService` + repository/rules/tests).
- [x] Scheduled purge deletes expired archived Todo and related Activity together (`functions.purgeExpiredArchivedTodos` + lifecycle planner tests).
- [x] Member birthDate/schoolEntryDate update trigger recalculates only affected member pending Todo (`onMemberUpdatedParentodoDev/Prod` + planner tests).
- [x] Critical Guide upgrade app path batch-updates pending Todo and records `.guideUpgradeApplied` (`approveGuideUpgrade` integration test).
- [x] Chain shift는 일반 앱 실행에서 `commitChainShift` callable server boundary를 사용해 `updated_at` precondition을 검증하고 실패 시 `.chainShiftConflict`를 기록한다. 로컬 XCTest/failure-injection 경로는 같은 repository entry point에서 Firestore `runTransaction` fallback으로 검증한다.
- [x] Member hard delete cascade archives recoverable Todo and hard-deletes member guide subscriptions (`onMemberDeleted*` / deletion request update trigger + planner tests).

### Firestore Rules

- [x] `min_interval_from_previous` 위반은 서버 chain-shift 경계에서 거부하지 않고 read-time 상태로 표시한다. Firestore Rules는 DateComponents 형식과 필드 계약만 검증하며, `commitChainShift` callable은 `stale_updated_at` precondition 충돌만 `.chainShiftConflict`로 거부한다.
- [x] Chain shift writes have a server boundary with `updated_at` preconditions (`commitChainShift` callable). 앱 repository는 XCTest 밖 일반 실행에서 이 server boundary를 호출하고, 로컬 테스트/failure-injection coverage용으로만 transaction fallback을 유지한다.
- [x] Subscription id must equal `${guide_id}__${member_id}`.
- [x] Unsubscribe/resubscribe only toggles `unsubscribed_at`; it must not mutate pending Todo status.

### iOS / Local cache

- [x] Home shows only active pending buckets for Todo list display.
- [x] Todo completion shows 10-second Undo toast.
- [x] Undo restores `pending` and clears completion metadata.
- [x] Offline operations are persisted through Firestore `PersistentCacheSettings` local cache (SDK persistent cache / SQLite-backed storage).
- [x] Online recovery starts sync in 2-5 seconds and preserves operation order (`FirestoreSyncRecoveryPolicy` schedules a 2s `enableNetwork()` nudge; Firestore persistent queue preserves write order).
- [x] Activity UI filters by `created_at` range and displays `.todoDone` (`ActivityFeedView` + repository date-range query + render test).

### Activity assertions

- [x] Todo done creates `.todoDone` with `previous_status = "pending"` and `created_by`.
- [x] Shift creates `.todoShifted`.
- [x] Critical guide upgrade creates `.guideUpgradeApplied`.
- [x] Chain conflict creates `.chainShiftConflict`.
- [x] 30-day purge keeps referential integrity between Todo and Activity (`planExpiredTodoPurge` / scheduled Function deletes both).

---

## 5.1 Server Function Implementation Notes

이 브랜치에서 Phase 1 서버 gap을 `functions/`로 구현했다. Firebase 문서 기준으로 Firestore v2 trigger는 `onDocumentUpdated` / `onDocumentDeleted`의 `DocumentOptions`(`document`, optional `database`) 형태를 사용하고, 예약 실행은 `onSchedule`로 정의한다. Callable 경계는 Apple SDK에서도 호출 가능한 v2 `onCall` 형식을 사용한다.

핵심 구현 함수 경계:

- `purgeExpiredArchivedTodos`: 매일 실행. `parentodo-dev`, `parentodo-prod`의 expired archived Todo를 찾고 해당 Todo를 참조하는 Activity와 같은 batch에서 삭제한다.
- `onMemberUpdatedParentodoDev` / `onMemberUpdatedParentodoProd`: `birth_date`, `is_born`, `anchors` 변경 시 해당 member의 `pending` Todo만 window 재계산한다. `deleted_at` 설정은 hard-delete cascade, `archived_at` 설정은 archive cascade도 수행한다.
- `onMemberDeletedParentodoDev` / `onMemberDeletedParentodoProd`: member document hard delete 이벤트에서 해당 member Todo archive + guide subscription hard delete를 수행한다.
- `commitChainShift`: callable server boundary. `expected_updated_at_by_todo_id` precondition과 chain payload를 검증하고 stale 충돌 시 `.chainShiftConflict` Activity를 남긴다. `minIntervalFromPrevious` / `min_interval_from_previous` 위반은 이 경계에서 거부하지 않는다.
- `lookupFamilyInvite`: 인증 사용자 전용 callable. token 또는 shortCode 중 하나로 Invite를 조회하며, 프로덕션에서는 App Check와 UID별 10분당 20회 조회 한도를 적용한다.
- `archiveMember`: 인증된 active parent가 같은 Family의 child/extended Member를 서버 트랜잭션으로 보관한다. Parent Member 보관은 거부하고 이미 보관된 요청은 멱등적으로 재생한다.

서버 로직은 `functions/src/lifecycle.js`의 순수 planner에 먼저 고정되어 있어 emulator/deploy 없이 `node --test functions/test/*.test.js`로 시나리오 핵심 조건을 검증할 수 있다.

---

## 6. Open Questions

현재 테스트 문서 우선 기준으로는 구현 방향이 결정되지만, 아래는 후속 PRD/테스트에서 명시하면 좋다.

1. `unsubscribed_at` active 표현을 Firestore에서 `null`로 저장할지, field deletion으로 저장하고 Swift에서 nil로 decode할지.
2. `pending_purge_at`과 legacy `archived_at` 동시 존재 데이터의 migration 정책.
3. Member hard delete 시 `deletion_reason = "archived"` 문자열을 enum으로 그대로 둘지, `archived`/`hardDeleted`를 분리할지.
4. Offline 10초 Undo가 이미 sync 시작된 operation과 race 될 때의 exact compensation Activity 이름.
