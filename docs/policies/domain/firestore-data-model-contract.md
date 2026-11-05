# Firestore 데이터 모델 계약 (2026-08 구현 기준)

> 범위: Phase 1 데이터 모델, iOS 클라이언트, Firestore Rules/Indexes, Cloud Functions lifecycle 자동화. Export 기능은 아직 구현하지 않고 이슈 아티팩트로 남긴다.
>
> 2026-11-02 `53bec87` 정적 확인은 Family purge 대상과 chain shift 실패 기록으로 한정한다. 나머지 Rules, indexes, 서버 배포 상태와 lifecycle은 전수 검증하지 않았다. 보안과 삭제 정책은 별도 수동 리뷰가 필요하다. [이전 원문](../../archive/superseded/2026-11-02/policies/domain/firestore-data-model-contract.md)은 역사 기록이다.

## 컬렉션

- `users/{userId}`: Auth UID 소유자만 읽기/쓰기.
- `family/{familyId}`: 가족 구성원만 읽을 수 있다. 직접 클라이언트 update는 `updated_at`만 바꾸는 안전한 갱신 또는 본인 Parent의 가족 탈퇴 전이로 제한된다. membership 배열과 가족 삭제 필드는 임의로 갱신할 수 없으며 `delete`는 금지한다.
- `family/{familyId}/members/{memberId}`: `role = parent | child | extended`. 일반 프로필 안전 갱신은 가족 구성원에게 허용되지만 archive/delete 계열 필드의 직접 클라이언트 갱신은 거부한다. Member 보관/복원은 `archiveMember`/`restoreMember` callable 또는 본인 Parent 탈퇴·서버 cascade 경로로 처리한다.
- `family/{familyId}/guideSubscriptions/{subscriptionId}`: `(Guide × Subject)` 구독 단위. `guide_id`, `guide_document_id`, `subject_kind`, `subject_member_id`, `anchor_ref`, `guide_version`, `subscribed_at`, `unsubscribed_at`, `pending_upgrade_to`, `approved_at`를 저장한다. Rules 기준 필수 필드는 `guide_id`, `subject_kind`, `subject_member_id`, `anchor_ref`, `guide_version`, `subscribed_at`, `unsubscribed_at`, `pending_upgrade_to`이며, `guide_document_id`와 `approved_at`는 허용 필드다.
- `family/{familyId}/todos/{todoId}`: Subject, ShiftIntent, cached window, lifecycle, audit actor 필드를 저장한다. 모든 쓰기에는 `updated_at` timestamp와 비어 있지 않은 `updated_by`가 필요하며, `status == done`이면 `completed_at` timestamp와 비어 있지 않은 `completed_by`가 함께 필요하다. 레거시 `assigned_member_id`, `user_delta_days`, `guide_item_id` 쓰기는 거부한다.
- `family/{familyId}/activities/{activityId}`: Todo Activity Log. 생성만 허용하고 update/delete는 금지한다.
- `family/{familyId}/operations/{operationId}`: 서버 경계가 필요한 intent의 내구 큐다. `schema_version = 1`, 닫힌 `type`, actor UID/Member ID, 타입별 `payload`, `state = queued | acknowledged | rejected`, retry 메타데이터를 저장한다. active parent이면서 해당 actor UID/Member인 사용자만 자기 queued 문서를 만들고 상태를 갱신할 수 있다. peer Parent의 acknowledge/reject는 허용하지 않으며, payload/actor는 불변이다.
- `family/{familyId}/invites/{token}`: 서버 전용 Invite 문서다. 클라이언트 read/create/update/delete는 Rules에서 거부한다.
- `inviteShortCodes/{shortCode}`: 서버가 6자리 코드와 Family/Invite token을 원자적으로 예약하는 top-level 보조 문서다. 클라이언트 접근은 거부한다.
- `inviteLookupRateLimits/{uid}`: `lookupFamilyInvite`의 UID별 조회 횟수 창을 저장하는 서버 전용 문서다. 클라이언트 접근은 거부한다.

## Rules / Swift 검증 분리

Swift/domain layer가 전체 스케줄 계산과 의료·간격 정책 판정을 계산한다. Round 5의 목표 계약에서 min-interval 판정은 write 거부 게이트가 아니라 read-time 파생 배지(satisfied/violated/unknown)용이다 (`data-model-decisions.md` §2.3 "Min-interval 검증 모델 (Round 5)").

2026-08-06 Round 5 구현에서 iOS·Cloud Functions·Rules의 min-interval hard block을 제거했다. 완료 시 실제 발생일은 선택적 `occurred_on` civil date로 저장하고, iOS는 min-interval 상태를 `satisfied | violated | unknown` read-time 배지로만 투영한다. 일정 쓰기의 `stale_updated_at` 동시성 precondition 거부는 유지한다. Member 기준일 변경은 `lifecycleOperations`, `lifecycleOperationTargets`, `lifecycleMarkers`의 sealed manifest·chunk·marker 프로토콜로 재계산하며, 완료 후 하나의 요약 Activity를 기록한다.

Rules가 강제하는 항목:

1. 가족 membership 기반 접근 제어.
   - Family membership 배열과 Member destructive lifecycle 필드는 일반 클라이언트가 직접 변경할 수 없다. 본인 Parent 탈퇴를 제외한 membership/lifecycle 전이는 callable 또는 서버 트리거 경계를 사용한다.
2. `Todo.status` enum: `pending | done | skipped | archived`. Swift `TodoStatus`에는 `deleted` case가 정의되어 있으나, 현재 쓰기 검증에서 `"Deleted Todo status is superseded; archive with pending_purge_at instead."` 오류로 거부되며 Rules `allowedStatus`에도 포함되지 않는다.
3. Subject 일관성: `member`는 `subject_member_id` 필수, `family/undetermined`는 null.
4. 스케줄 source 일관성: `schedule_rule == null && anchor_offset == null`이면 `shift_intent.kind == pinned`.
5. DateComponents 허용 필드:
   - `allowedDateComponents` (`schedule_rule.distance`, `minIntervalFromPrevious`, `min_interval_from_previous`): `year/month/week_of_year/weekOfYear/day`
   - `allowedScheduleTargetComponents` (`schedule_rule.target`): `year/month/week_of_year/weekOfYear/week_of_month/weekOfMonth/day`
6. Activity append-only.
7. 모든 Todo 쓰기의 `updated_at`/`updated_by` audit metadata와, 완료 상태의 `completed_at`/`completed_by` pair.
8. `archived` Todo의 `pending_purge_at` timestamp 및 복원 가능한 `previous_status`; 클라이언트 Todo 문서에서는 `archived_at`, `archived_by`, `deleted_at`가 null이어야 한다.
9. operation ABI의 schema/type/payload, actor Member, queued retry 및 terminal 상태 전이를 검증하고 교차-Family intent를 거부한다.
10. Rules가 직접 받는 Todo 쓰기에서는 레거시 필드(`assigned_member_id`, `user_delta_days`, `guide_item_id`)와 `due_at`을 거부한다. `due_at`은 현재 `createCustomTodos` server callable이 커스텀 Todo에 선택적으로 저장하는 callable 전용 필드이며, iOS 매핑/내구 큐 계약도 이를 반영한다. 따라서 Rules 직접 쓰기와 server-authoritative callable 쓰기를 구분한다.
11. Rule 기반(구독 생성) Todo의 `source_guide_id`/`source_guide_item_id`: 비어 있지 않은 문자열 필수, `source_guide_id == guide_id`, 문서 ID `== subscription_id + '__' + source_guide_item_id` (Guide 버전 마이그레이션 join key, Round 5).

Rules가 하지 않는 항목:

- Calendar 기반 window 재계산.
- `minIntervalFromPrevious` 실제 날짜 비교.
- Guide 버전 diff/마이그레이션 계산.
- Cloud Functions 기반 lifecycle 작업 자체(예: hard delete 스케줄링, member anchor 재계산, chain shift callable 실행). Rules는 해당 작업이 쓰는 필드 계약만 검증한다.

## Cloud Functions lifecycle 자동화

`functions/index.js`와 `functions/src/firestore-adapter.js`는 named DB(`parentodo-dev`, `parentodo-prod`)를 대상으로 다음 lifecycle 작업을 제공한다.

- `purgeExpiredArchivedTodos`: 24시간마다 실행되어 `status == archived && pending_purge_at <= now`인 Todo와 해당 Todo를 참조하는 Activity를 batch 삭제한다.
- `purgeExpiredTerminalOperations`: 24시간마다 실행되어 `updated_at`이 7일보다 오래된 `acknowledged`/`rejected` operation만 청크 삭제하고 `queued` operation은 보존한다.
- `purgeExpiredDeletedFamilies`: 24시간마다 실행되어 `scheduled_hard_delete_at <= now`이고 `deleted_at`이 있는 Family를 검사한다. `active_parent_user_ids`가 남아 있으면 eligible로 판정하지 않는다. 서버는 eligible Family의 사용자 링크를 해제하고 `members`, `todos`, `activities`, `guideSubscriptions`, `invites`, `operations`, `guides`, `lifecycleOperations`, `lifecycleMarkers`를 청크 단위로 삭제한다. 중첩 `lifecycleOperationTargets`의 `items`와 부모 문서도 별도로 정리한다. 지정된 대상에 잔여 문서가 없으면 Family 문서를 삭제한다. 근거: `functions/src/lifecycle.js`의 `FAMILY_HARD_DELETE_SUBCOLLECTIONS`, `functions/src/firestore-adapter.js`의 `deleteFamilySubcollectionChunk`.
- `onMemberUpdatedParentodoDev` / `onMemberUpdatedParentodoProd`: Member의 anchor 변경 시 pending Todo window를 재계산하고, `deleted_at` 설정 시 member hard-delete cascade, `archived_at` 설정 시 member archive cascade를 실행한다.
- `onMemberDeletedParentodoDev` / `onMemberDeletedParentodoProd`: Member 문서 삭제 이벤트에서 관련 Todo archive 및 Guide subscription 삭제 cascade를 실행한다.
- `onGuideUpdatedParentodoDev` / `onGuideUpdatedParentodoProd`: `guides/{guideId}` 문서가 업데이트될 때 `update_policy == "critical"`이고 버전이 증가한 경우, `guide_id`/`guide_version`으로 대상 구독을 찾고 서버 batch로 구독 버전과 대상 Todo window를 갱신한다.
- `commitChainShift`: 인증된 callable 함수로 chain shift를 서버 transaction에서 처리한다. 계획 단계의 `stale_updated_at` 충돌 결과는 Activity에 기록한다. 인증 오류 등 모든 실패에 Activity가 남는 것은 아니다. 근거: `functions/src/firestore-adapter.js`의 `commitChainShift`, `functions/src/lifecycle.js`의 `chainShiftConflictResult`.
- `createCustomTodos`: 인증된 callable 함수로 커스텀 Todo 생성을 서버 경계에서 처리하며, operation ID로 idempotency를 보장한다.
- `transitionTodoStatus`: 인증된 callable 함수로 Todo 상태 전환을 서버 경계에서 처리하며, operation ID와 최신 `updated_at` precondition을 사용한다.
- `archiveTodo`, `restoreTodo`, `hardDeleteExpiredTodo`: 인증된 Todo lifecycle callable 함수다. operation ID와 최신 `updated_at` precondition을 받아 archive·restore·보존 기간이 지난 Todo의 hard delete를 서버에서 처리한다.
- `restoreMember`, `upgradeGuide`, `unsubscribeGuide`: 인증된 callable 함수다. 각각 Member 및 선택적 Todo 복원, Guide 버전 승격, Guide 구독 해지를 서버에서 처리한다.
- `acceptJoinFamily`: 인증된 callable 함수로 초대 수락을 서버 트랜잭션에서 처리한다. 삭제 대기 Family, 만료/사용된 invite, 이미 가족에 속한 사용자, `request.auth.uid != userId`는 거부한다.
- `createFamilyInvite`: 인증된 active parent 전용 callable 함수다. 서버가 token과 충돌 없는 6자리 short code를 `inviteShortCodes` 예약 문서와 함께 생성하고 7일 만료 Invite를 작성한다. 클라이언트의 Invite create/read/update/delete는 Rules에서 거부하며 `acceptJoinFamily`만 Invite를 갱신한다.
- `lookupFamilyInvite`: 인증 사용자 전용 callable 함수다. token 또는 shortCode 중 하나만 받아 Invite를 투영한다. 프로덕션에서는 App Check를 강제하고 UID별 10분당 20회 조회 한도를 적용한다.
- `archiveMember`: 인증된 active parent가 같은 Family의 child/extended Member를 서버 트랜잭션으로 보관한다. 이미 보관된 요청은 멱등 replay로 반환하며 Parent Member 보관은 거부한다.

### commitChainShift 성공 영수증 바인딩

이 계약은 로컬 구현 기준이며 배포·기존 데이터 마이그레이션을 뜻하지 않는다. `functions/test/chain-shift-receipt.test.js`는 실제 adapter와 callable을 실행하되 Firestore는 메모리 대역으로 검증한다. 수동 보안 리뷰와 독립 보안 재리뷰는 별도 게이트다.

- 새 성공 Activity의 서버 전용 `request_binding`은 `{ version: 1, canonical_request: string }`이다. 서버가 만든 canonical JSON은 `database_id`, `family_id`, `operation_id`, `actor_uid`, `actor_member_id`, `target_todo_id`, `chain_intent`, `expected_updated_at_by_todo_id`를 담는다. 클라이언트 fingerprint는 사용하지 않는다.
- `chain_intent`는 `pinned`의 `window_start`·`window_end` 또는 `relativeOffset`의 모든 지원 달력 성분을 담는다. 상대 offset은 생략한 성분을 0으로 채우고 주 성분 별칭을 snake case로 정규화한다. 두 별칭을 함께 보내면 값이 같아야 하며, 값이 다르면 모호한 intent로 거부한다. revision 키는 정렬하고 timestamp는 기존 revision 비교 정밀도인 밀리초 UTC ISO 문자열로 정규화한다.
- 현재 Family·active Parent·UID와 Member 연결 검증 뒤 요청을 검증하고 영수증을 읽는다. canonical 요청이 정확히 일치할 때만 이전 성공을 반환한다. 이 경로에서는 현재 Todo를 읽거나 쓰지 않으므로 원래 Todo의 완료·삭제 뒤에도 같은 요청을 복구할 수 있다.
- 바인딩이 없거나 지원하지 않는 형태인 과거 영수증은 `invalid_idempotency_receipt`로 거부한다. 다른 요청은 `idempotency_request_mismatch`로 거부한다. callable은 두 오류를 `failed-precondition`으로 반환한다. 기존 snapshot 효과로 원 intent를 추정하거나 기존 문서를 보정하지 않는다.
- 성공 영수증이 없는 첫 실행에서 같은 ID의 durable operation이 있으면 `schema_version`, `type`, actor UID·Member, payload actor·시작 Todo·affected IDs·offset·revision map을 요청과 비교한다. 불일치는 `operation_request_mismatch`로 거부한다. 기존 durable `scheduleShift` ABI는 relative offset만 표현하므로 등록된 relative 요청을 pinned 요청으로 추정하지 않는다. 등록 없는 기존 pinned·relative callable 경로는 유지한다.
- 새 바인딩은 기존 Todo update와 성공 Activity create transaction에만 추가한다. 별도 Todo 쓰기나 과거 데이터 재작성은 없다. Activity 클라이언트 create의 `validActivity` 허용 키에는 `request_binding`이 없고 update·delete도 금지되어 있다. Rules 정적 확인과 실제 emulator 검증을 구분해야 한다.

### commitChainShift Activity 크기 사전 검사

- 성공과 충돌 Activity 모두 전체 payload를 만든 뒤 첫 transaction write 전에 크기를 검사한다. 성공 영수증의 `request_binding.canonical_request`, actor 필드, 모든 before/after snapshot을 포함한다. 기존 영수증 replay는 새 쓰기가 없으므로 재검사하지 않는다.
- `functions/src/activity-size.js`는 [공식 저장 크기 계산](https://firebase.google.com/docs/firestore/storage-size)의 UTF-8 문자열·필드명·문서 경로와 타입별 크기를 사용한다. 문서 metadata 32 bytes를 포함하며, map·array에는 추가 여유를 계산한다. 각 필드·값에는 protobuf tag·길이 여유 16 bytes, 전체 문서에는 [문서 이름 한도](https://firebase.google.com/docs/firestore/quotas) 6 KiB를 추가한다. 정확한 wire 크기가 아니라 보수적 상한이므로 한도에 가까운 일부 요청도 거절할 수 있다. Todo 개수 50 같은 별도 수량 제한은 없다.
- Date·Timestamp·serverTimestamp는 저장될 timestamp 크기로 계산한다. 지원하지 않는 값, 순환 구조, 과도한 중첩은 fail-closed로 거부한다. 데이터·감사 기록을 자르거나 분리하지 않으며 기존 문서 마이그레이션도 없다.
- 상한이 1 MiB를 넘으면 callable은 `failed-precondition`과 `activity_size_exceeded`를 반환한다. Todo·Activity·operation을 쓰지 않는다. iOS는 이를 typed `activityTooLarge`로 분류하고 기존 terminal `invalid_request` taxonomy로 operation을 거절한다. 일반 quota `RESOURCE_EXHAUSTED`를 이 정책 오류로 오인하지 않는다.
- 편집 화면은 닫히지 않으며 한국어 메시지는 "전체 변경 기록을 저장하기에는 변경 범위가 너무 큽니다. 변경 범위를 나누세요."다. 영어·일본어도 String Catalog에 보관한다. 로컬 transaction write 이전 검사와 emulator 불변성 검증은 독립 보안 리뷰·배포 승인을 대신하지 않는다.

## Indexes

`firestore.indexes.json`은 여러 필드 조건이나 필터·정렬 조합이 필요한 쿼리 목적을 포함한다. 단일 필드 정렬은 Firestore가 자동으로 제공하는 단일 필드 인덱스를 사용하므로 별도 복합 인덱스를 정의하지 않는다.

- invite lookup: `token + used`, `short_code + used`.
- Rescheduling/Home: `todos(status ASC, window_end ASC)`.
- subscription-scoped guide/todo 조회: `todos(guide_id ASC, subscription_id ASC, window_start ASC)`.
- Guide lifecycle 조회: `guideSubscriptions(guide_document_id ASC, unsubscribed_at ASC)`.
- 전체 critical Guide 업데이트 대상 구독 조회: collection-group `guideSubscriptions(guide_id ASC, guide_version ASC)`.
- Family 범위 critical Guide 업데이트 대상 구독 조회: collection-scope `guideSubscriptions(guide_id ASC, guide_version ASC)`.
- operation cleanup: `operations(state ASC, updated_at ASC)`.
- anchor 재계산 재시도 탐색: collection-group `lifecycleOperations(type ASC, state ASC, next_retry_at ASC)`.
- anchor 재계산 terminal 정리: collection-group `lifecycleOperations(type ASC, state ASC, sealed ASC, updated_at ASC)`.
- anchor 재계산 marker 완료/정리 조회: collection-group `lifecycleMarkers(operation_id ASC, status ASC)`.
- Activity feed: `activities`를 `created_at DESC`로 정렬한다. 기본 family feed는 `todo_id`로 필터링하지 않으며, Todo ID는 Activity의 snapshot/target payload에 들어간다. 이 정렬은 Firestore 자동 단일 필드 인덱스로 처리되며, `activities(created_at DESC)` 복합 인덱스를 생성하지 않는다.

## Emulator seed

`scripts/seed-emulator-data.js`는 Auth + Firestore emulator에 다음을 생성한다.

- 테스트 사용자 1명.
- 가족 문서와 parent/child Member.
- `guideSubscriptions` 1개.
- policy-aligned Todo 1개.

에뮬레이터는 named database를 지원하지 않으므로 seed는 `(default)` DB를 사용한다. 실제 배포 대상은 `parentodo-dev` / `parentodo-prod` named DB이다.

## 배포

개발 Rules/Indexes 검증은 아래 명령만 사용한다.

```bash
firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6
```

`firestore:rules`는 default DB만 배포하므로 사용하지 않는다. `prod` 배포는 이 리팩토링 검증 범위에서 제외한다.

## Export 범위 조정

`docs/data-model-decisions.md` §2.5에는 Export가 Phase 1 후보로 남아 있지만, 2026-05-30 consensus plan에서는 Export를 구현 제외로 확정했다. 현재 실행 범위는 Export prompt/API 구현이 아니라 `docs/plans/data-model/export-feature.md` 이슈 아티팩트 작성까지다.
