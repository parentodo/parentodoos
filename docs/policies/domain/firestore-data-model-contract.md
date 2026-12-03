# Firestore 데이터 모델 계약 (2026-08 구현 기준)

> 범위: Phase 1 데이터 모델, iOS 클라이언트, Firestore Rules/Indexes, Cloud Functions lifecycle 자동화. Export 기능은 아직 구현하지 않고 이슈 아티팩트로 남긴다.
>
> 2026-11-02 `53bec87` 정적 확인은 Family purge 대상과 chain shift 실패 기록으로 한정한다. 나머지 Rules, indexes, 서버 배포 상태와 lifecycle은 전수 검증하지 않았다. 보안과 삭제 정책은 별도 수동 리뷰가 필요하다. [이전 원문](../../archive/superseded/2026-11-02/policies/domain/firestore-data-model-contract.md)은 역사 기록이다.
>
> **v1 보류 (2026-12-03):** Guide 스키마, Rules, 인덱스, 서버 콜러블은 v1에도 그대로 유지된다. v1 클라이언트에는 Guide 화면과 진입점이 없어 신규 Guide 쓰기에 도달할 경로가 없다. 이미 있는 legacy Guide Todo와 구독 문서는 계속 읽히고 서버 경로가 처리한다. 결정 기록은 [[figma-sync/decisions/D-37-guide-parked-v1]]에 있다.

## 컬렉션

- `users/{userId}`: Auth UID 소유자만 읽기/쓰기.
- `family/{familyId}`: 가족 구성원만 읽을 수 있다. 직접 클라이언트 update는 `updated_at`만 바꾸는 안전한 갱신 또는 본인 Parent의 가족 탈퇴 전이로 제한된다. membership 배열과 가족 삭제 필드는 임의로 갱신할 수 없으며 `delete`는 금지한다.
- `family/{familyId}/members/{memberId}`: `role = parent | child | extended`. 일반 프로필 안전 갱신은 가족 구성원에게 허용되지만 archive/delete 계열 필드의 직접 클라이언트 갱신은 거부한다. Member 보관/복원은 `archiveMember`/`restoreMember` callable 또는 본인 Parent 탈퇴·서버 cascade 경로로 처리한다.
- `family/{familyId}/guideSubscriptions/{subscriptionId}`: `(Guide × Subject)` 구독 단위. v1에도 이 스키마와 Rules는 유지되지만, v1 클라이언트는 새 구독 문서를 쓸 수 없다. `guide_id`, `guide_document_id`, `subject_kind`, `subject_member_id`, `anchor_ref`, `guide_version`, `subscribed_at`, `unsubscribed_at`, `pending_upgrade_to`, `approved_at`를 저장한다. Rules 기준 필수 필드는 `guide_id`, `subject_kind`, `subject_member_id`, `anchor_ref`, `guide_version`, `subscribed_at`, `unsubscribed_at`, `pending_upgrade_to`이며, `guide_document_id`와 `approved_at`는 허용 필드다. 서버 해지는 `active = false`와 `unsubscribed_at`을 기록하고, 재구독은 같은 문서에서 `unsubscribed_at = null`과 `active = true`를 되돌린다. Rules는 재구독 갱신에서 `active`, `unsubscribed_at`, `updated_at`만 허용한다.
- `family/{familyId}/todos/{todoId}`: Subject, ShiftIntent, cached window, lifecycle, audit actor 필드를 저장한다. 모든 쓰기에는 `updated_at` timestamp와 비어 있지 않은 `updated_by`가 필요하며, `status == done`이면 `completed_at` timestamp와 비어 있지 않은 `completed_by`가 함께 필요하다. 레거시 `assigned_member_id`, `user_delta_days`, `guide_item_id` 쓰기는 거부한다.
- `family/{familyId}/customTodoReceipts/{todoId}`: `resolveCustomTodoWindow`가 서버에서 만든 Custom Todo window 영수증이다. 행위자 Member, subject, `window_start`/`window_end`/`precision`, `due_at`, 생성·만료 시각을 묶는다. 가족 구성원은 읽을 수 있지만 클라이언트 쓰기는 거부되며, 새 클라이언트의 Todo 생성 Rules가 영수증과 값을 대조한다. 영수증 만료는 7일이다.
- `family/{familyId}/activities/{activityId}`: 2026-11-06 제거됐다(D-22). 서버도 클라이언트도 이 컬렉션에 쓰지 않는다.
- `family/{familyId}/operations/{operationId}`: 서버 경계가 필요한 intent의 내구 큐다. `schema_version = 1`, 닫힌 `type`, actor UID/Member ID, 타입별 `payload`, `state = queued | acknowledged | rejected`, retry 메타데이터를 저장한다. active parent이면서 해당 actor UID/Member인 사용자만 자기 queued 문서를 만들고 상태를 갱신할 수 있다. peer Parent의 acknowledge/reject는 허용하지 않으며, payload/actor는 불변이다. 읽기는 가족 구성원에게 허용한다. 가족을 떠난 Parent는 자기 `actor_uid` 문서의 단건 get만 할 수 있고(LC5), list와 쓰기는 거부한다.
- `family/{familyId}/invites/{token}`: 서버 전용 Invite 문서다. 클라이언트 read/create/update/delete는 Rules에서 거부한다.
- `inviteShortCodes/{shortCode}`: 서버가 6자리 코드와 Family/Invite token을 원자적으로 예약하는 top-level 보조 문서다. 클라이언트 접근은 거부한다.
- `inviteLookupRateLimits/{uid}`: `lookupFamilyInvite`의 UID별 조회 횟수 창을 저장하는 서버 전용 문서다. 클라이언트 접근은 거부한다.
- `accountDeletionRequests/{uid}`: 계정 삭제 큐이자 감사 기록이다. 빌드와 상관없이 `parentodo-prod`에만 있다. `next_attempt_at` 하나가 큐 키이자 lease이고, 완료되면 9999-12-31 sentinel이 된다. `family_cases`에는 Family ID 없이 `shared | lastParent | formerMember`만 남기며, `purge_after`(완료 후 30일)에 sweeper가 지운다. 클라이언트 접근은 거부한다.
- `accountDeletions/{uid}`: 각 DB의 계정 삭제 fence다. `families` 맵(Family ID별 `member_ids`, `case`, `purged`)과 `database_done`을 담고, 완료 시 `families`는 `{}`가 된다. 본인만 `get`할 수 있고 list와 쓰기는 거부한다. fence가 있으면 Rules는 `users/{uid}` create·update와 Family create를 거부한다.
- `purgedFamilies/{familyId}`: 퍼지된 Family ID의 영구 tombstone이다(`purged_at`). 모든 퍼지(계정 삭제 5단계와 매일 퍼지)가 첫 삭제 전에 쓰고 지우지 않는다. Rules는 tombstone이 있는 ID의 Family create를 거부하므로, 퍼지 뒤에 남은 sweep이 다시 만든 Family를 지우거나 퍼지 잔여물이 다시 읽히는 일이 없다. 매일 퍼지는 `recheck_after`(하루 뒤)도 쓰고, re-check는 경로를 다시 지운 뒤 이 필드만 지운다. 서버 전용이며 클라이언트 접근은 거부한다.
- 계정 삭제가 남기는 필드: 다른 Parent가 남은 Family에서 삭제된 Parent의 Member는 `name: ""`, `user_id: null`, `archived_by: "system"`, `deletion_reason: "accountDeleted"`가 되고, Rules는 이 Member의 update를 거부한다. Family의 `created_by`는 null일 수 있다.

## Custom Todo

Guide에 연결되지 않은 사용자 직접 생성 Todo의 계약이다. 2026-11-21 현재 코드 기준이며, 삭제된 이전 iOS AGENTS.md 규칙(`d0acf38e:parentodo-ios/AGENTS.md` "Custom Todo 데이터 계약")을 코드와 대조해 옮겼다.

필드 규칙 (생성 시 문서 값은 `parentodo-ios/Parentodo/Sources/Models/CustomTodoDocument.swift`의 `CustomTodoDocumentPlan.values`가 쓴다):

- `guide_id`: 항상 `null`. Custom Todo는 Guide에 연결할 수 없다. `parentodo-ios/Parentodo/Sources/ViewModels/NewEditViewModel+Saving.swift`가 `guideId: nil`을 보내고, `parentodo-ios/Parentodo/Sources/Models/TodoCreateMutationValidator.swift`의 `validateCustomTodoIntent`가 `guideId != nil` 요청을 `customTodoLinkedToGuide` 오류로 거부한다.
- `source_guide_id`, `source_guide_item_id`, `subscription_id`, `guide_version`: `null`. 번들 GuideItem에서 만든 Todo가 아니다. 레거시 `guide_item_id`는 쓰지 않는다(Rules가 거부).
- `schedule_rule`, `anchor_ref`, `anchor_offset`: `null`. anchor 기반 재계산이 없다. intent 규칙은 [[policies/domain/schedule-shift-rules]] SR-070.
- `task_type`: `null`. 미분류이므로 Track 2로 간다.
- `due_at`: `precision == day`일 때만 값을 가질 수 있다(`dueDateNeedsSingleDay`).

생성 경로:

- `NewEditView` → `NewEditViewModel` → `FamilyDataStore.createCustomTodos` → `TodoRepository.createCustomTodos` 한 경로만 쓴다(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreCustomTodoCreation.swift`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoCreation.swift`).
- `parentodo-ios/Parentodo/Sources/Views/NewEdit/NewEditView.swift`는 `FamilyDataStore`를 `init(store:)`로 받아 ViewModel에 주입한다. `Views/NewEdit/`의 View는 `@Environment`로 데이터 store를 읽지 않는다. `@Environment`는 `dismiss`에만 쓴다.
- Repository는 `customTodoCreate` operation을 큐에 넣는다. drain은 `resolveCustomTodoWindow` 영수증(`customTodoReceipts/{todoId}`)의 window를 쓴다.
- 여러 Member(아이)를 고르면 Member마다 Todo 1개를 만든다. 모든 Todo 생성과 operation acknowledge는 **하나의 Firestore transaction**(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift`의 `makeCustomTodoOperationTransactionBlock`)에서 원자적으로 쓴다. 일부 Member의 Todo만 생기는 상태는 없어야 한다.
- 문서 ID는 `CustomTodoDocumentBuilder.todoId(operationId:subjectMemberId:)`로 정한다(`functions/src/custom-todos.js`와 같은 공식). 이미 있는 문서는 다시 쓰지 않으므로 재시도해도 중복이 생기지 않는다.

수정 경로:

- 편집 화면의 저장은 `FamilyDataStore.updateTodoDetails`를 거쳐 `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift`의 transaction으로 제목, 메모, window, subject를 바꾼다. window를 바꿀 때의 pin·`due_at` 규칙은 SR-072.

Track 라우팅:

- `parentodo-ios/Parentodo/Sources/Models/TrackClassifier.swift`의 `classify(todo:)`는 `guideId == nil`이면 Track 2(Briefing)로 보낸다. `taskType == nil`도 Track 2다. 자세한 정책은 [[policies/domain/two-track-reminder-strategy]]를 따른다.

일정 이동:

- 이동 대상과 방식(Custom Todo 제외 여부, 같은 일수 이동, 연쇄 후보 조건)은 [[policies/domain/schedule-shift-rules]] SR-060, SR-067, SR-070, SR-071을 따른다. iOS `shiftSolo`는 `guideId == nil`이면 빈 배열을 돌려주지만 서버는 받는다. iOS `shiftWithChain`은 서버처럼 그 Custom Todo 하나를 pinned로 옮긴다(C-09).
- 일정 이동 화면에서 Custom Todo 날짜를 바꿀 때는 `ScheduleShiftService.shiftCustomTodo`를 쓴다.
- Guide Todo의 anchor 재생은 `scheduleRule`을 읽는다(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift`의 `ScheduleShiftService` extension).

## Rules / Swift 검증 분리

Swift/domain layer가 전체 스케줄 계산과 의료·간격 정책 판정을 계산한다. Round 5의 목표 계약에서 min-interval 판정은 write 거부 게이트가 아니라 read-time 파생 배지(satisfied/violated/unknown)용이다 (`data-model-decisions.md` §2.3 "Min-interval 검증 모델 (Round 5)").

2026-08-06 Round 5 구현에서 iOS·Cloud Functions·Rules의 min-interval hard block을 제거했다. min-interval 배지, `occurred_on`, `stale_updated_at` 전제 조건 규칙은 [[policies/domain/schedule-shift-rules]] SR-046, SR-047, SR-090, SR-093, SR-094를 따른다. Member 기준일 변경은 `lifecycleOperations`, `lifecycleOperationTargets`, `lifecycleMarkers`의 sealed manifest·chunk·marker 프로토콜로 재계산한다.

Rules가 강제하는 항목:

1. 가족 membership 기반 접근 제어.
   - Family membership 배열과 Member destructive lifecycle 필드는 일반 클라이언트가 직접 변경할 수 없다. 본인 Parent 탈퇴를 제외한 membership/lifecycle 전이는 callable 또는 서버 트리거 경계를 사용한다.
2. `Todo.status` enum: `pending | done | skipped | archived`. Swift `TodoStatus`에는 `deleted` case가 정의되어 있으나, 현재 쓰기 검증에서 `"Deleted Todo status is superseded; archive with pending_purge_at instead."` 오류로 거부되며 Rules `allowedStatus`에도 포함되지 않는다.
3. Subject 일관성: `member`는 `subject_member_id` 필수, `family/undetermined`는 null.
4. 스케줄 source 일관성: `schedule_rule == null && anchor_offset == null`이면 `shift_intent.kind == pinned`.
5. DateComponents 허용 필드:
   - `allowedDateComponents` (`schedule_rule.distance`, `minIntervalFromPrevious`, `min_interval_from_previous`): `year/month/week_of_year/weekOfYear/day`
   - `allowedScheduleTargetComponents` (`schedule_rule.target`): `year/month/week_of_year/weekOfYear/week_of_month/weekOfMonth/day`
6. Activity 문서를 쓰지 않는다. Activity 피드는 2026-11-06 제거됐다(D-22).
7. 모든 Todo 쓰기의 `updated_at`/`updated_by` audit metadata와, 완료 상태의 `completed_at`/`completed_by` pair.
8. `archived` Todo의 `pending_purge_at` timestamp 및 복원 가능한 `previous_status`; 클라이언트 Todo 문서에서는 `archived_at`, `archived_by`, `deleted_at`가 null이어야 한다.
9. operation ABI의 schema/type/payload, actor Member, queued retry 및 terminal 상태 전이를 검증하고 교차-Family intent를 거부한다.
10. Rules가 직접 받는 Todo 쓰기에서는 레거시 필드(`assigned_member_id`, `user_delta_days`, `guide_item_id`)를 거부한다. `due_at`은 예약/가이드 생성 Todo에서 거부되지만, 커스텀 Todo는 `resolveCustomTodoWindow`가 남긴 영수증(`customTodoReceipts/{todoId}`)과 값이 일치할 때만 Rules 직접 쓰기로 허용된다(2026-11-07). 구버전 `createCustomTodos` callable은 삭제됐고(2026-11-13), 클라이언트는 resolver 호출 뒤 Rules 경로로 todo를 쓴다.
11. Rule 기반(구독 생성) Todo의 `source_guide_id`/`source_guide_item_id`: 비어 있지 않은 문자열 필수, `source_guide_id == guide_id`, 문서 ID `== subscription_id + '__' + source_guide_item_id` (Guide 버전 마이그레이션 join key, Round 5).

Rules가 하지 않는 항목:

- Calendar 기반 window 재계산.
- `minIntervalFromPrevious` 실제 날짜 비교.
- Guide 버전 diff/마이그레이션 계산.
- Cloud Functions 기반 lifecycle 작업 자체(예: hard delete 스케줄링, member anchor 재계산, chain shift callable 실행). Rules는 해당 작업이 쓰는 필드 계약만 검증한다.

## Cloud Functions lifecycle 자동화

> **v1 보류 (2026-12-03):** Guide를 다루는 콜러블과 lifecycle 함수는 v1에도 배포된 채로 남는다. v1 클라이언트에서는 도달할 수 없고, 최소 버전 게이트를 설계할 때까지 유지한다.

`functions/index.js`와 `functions/src/firestore-adapter.js`는 named DB(`parentodo-dev`, `parentodo-prod`)를 대상으로 다음 lifecycle 작업을 제공한다.

- `purgeExpiredArchivedTodos`: 24시간마다 실행되어 `status == archived && pending_purge_at <= now`인 Todo를 batch 삭제한다.
- `purgeExpiredTerminalOperations`: 24시간마다 실행되어 `updated_at`이 7일보다 오래된 `acknowledged`/`rejected` operation만 청크 삭제하고 `queued` operation은 보존한다.
- `purgeExpiredDeletedFamilies`: 24시간마다 실행되어 `scheduled_hard_delete_at <= now`이고 `deleted_at`이 있는 Family를 검사한다. `active_parent_user_ids`가 남아 있으면 eligible로 판정하지 않는다. 서버는 eligible Family의 사용자 링크를 해제하고 Invite short code를 지우지 않고 `reusable_after`로 격리한 뒤(#140), Family의 모든 하위 컬렉션을 400개씩 지우고 마지막에 `recursiveDelete`로 Family 문서까지 지운다. 목록이 없으므로 `customTodoReceipts`와 `operationReceipts`도 함께 지워진다. Family 하나의 실패가 다른 Family나 다른 DB를 막지 않는다. 지운 Family마다 첫 삭제 전에 `purgedFamilies/{familyId}` tombstone을 `recheck_after`와 함께 남기고, 하루 뒤 실행에서 경로를 다시 지운 뒤 `recheck_after`만 지운다(tombstone은 남는다). 근거: `functions/src/family-purge.js`의 `purgeFamily`, `recheckPurgedFamilies`.
- `purgeExpiredInvites`: 24시간마다 실행되어 `created_at`이 37일(Invite 유효기간 7일 + 코드 격리 30일)보다 오래된 `inviteShortCodes` 문서를 `created_at` 순으로 훑는다. 코드가 가리키는 Invite의 `expires_at <= now - 30일`이면 사용 여부와 상관없이 Invite와 코드를 한 batch로 지운다. 만료 뒤 30일 동안 코드는 격리되어 남는다. 그동안 `createFamilyInvite`는 그 코드를 다른 Family에 주지 않고, 그 코드로 조회하거나 수락하면 거부된다(대개 `invite_expired`, 이미 사용된 Invite는 조회 `invite_not_found`, 수락 `invite_already_used`). Invite가 없는 코드는 코드만 지우고, `expires_at`이 없는 Invite는 남긴다. 계정 삭제 3단계와 `purgeFamily`는 Invite를 지우되 코드 문서는 남기고 `reusable_after = 서버 시각 + 30일`을 적는다(#140). 이 표시가 있는 코드는 그 시각이 지날 때까지 purge가 남기고, 코드로 조회하면 `invite_expired`가 난다. 근거: `functions/src/maintenance.js`의 `purgeExpiredInvitesInDb`, `functions/src/family-purge.js`의 `quarantineInviteShortCodes`.
- Member cascade 가드: `cascadeMemberArchive`와 `cascadeMemberHardDelete`는 Family가 없거나 `scheduled_hard_delete_at <= now`이면 아무것도 쓰지 않는다. 30일 대기 중인 Family에서는 그대로 실행된다. 근거: `functions/src/member-cascade.js`.
- `deleteAccount`: 인증된 callable 함수다. 기록이 없으면 `auth_time`이 300초보다 오래된 요청을 `failed-precondition` `reauth_required`로 거부한다. `parentodo-prod`에 요청 기록을 만들고, 모든 DB에 fence를 만든 뒤 refresh token을 폐기하고, 45초 동안 삭제를 직접 진행한다. 결과는 `{ state: "completed" | "inProgress", family_cases }`다. 근거: `functions/src/account-deletion.js`, `functions/src/account-deletion-steps.js`.
- `sweepAccountDeletions`: 5분마다 `next_attempt_at <= now`인 요청을 이어서 진행하고, `purge_after <= now`인 기록과 fence를 지운다. `acceptJoinFamily`와 `lookupFamilyInvite`는 fence가 있는 UID를 `account_deletion_requested`로, `restoreMember`는 계정 삭제된 Member를 `member_account_deleted`로 거부한다.
- `onMemberUpdatedParentodoDev` / `onMemberUpdatedParentodoProd`: Member의 anchor 변경 시 pending Todo window를 재계산하고(SR-024: pinned 제외, 사용자 이동량 유지), `deleted_at` 설정 시 member hard-delete cascade, `archived_at` 설정 시 member archive cascade를 실행한다.
- `onMemberDeletedParentodoDev` / `onMemberDeletedParentodoProd`: Member 문서 삭제 이벤트에서 관련 Todo archive 및 Guide subscription 삭제 cascade를 실행한다.
- `onGuideUpdatedParentodoDev` / `onGuideUpdatedParentodoProd`: `guides/{guideId}` 문서가 업데이트될 때 `update_policy == "critical"`이고 버전이 증가한 경우, `guide_id`/`guide_version`으로 대상 구독을 찾고 서버 batch로 구독 버전과 대상 Todo window를 갱신한다.
- `commitChainShift`: 인증된 callable 함수로 chain shift를 서버 transaction에서 처리한다. 계획 단계의 `stale_updated_at` 충돌은 `conflictTodoIds`와 함께 `failed-precondition`으로 반환하고 아무것도 쓰지 않는다. 근거: `functions/src/chain-shift.js`의 `commitChainShift`, `functions/src/lifecycle-shift.js`의 `chainShiftConflictResult`, `sortChainCandidates`, `planChainShiftCommit`.
- `resolveCustomTodoWindow`: 새 경로의 인증 callable. `resolveCustomWindow`로 윈도만 계산해 `family/{familyId}/customTodoReceipts/{todoId}`에 영수증을 남기고, todo 문서는 클라이언트가 Rules 바인딩으로 쓴다(2026-11-07).
- `archiveTodo`, `restoreTodo`, `hardDeleteExpiredTodo`: 인증된 Todo lifecycle callable 함수다. operation ID와 최신 `updated_at` precondition을 받아 archive·restore·보존 기간이 지난 Todo의 hard delete를 서버에서 처리한다.
- `restoreMember`, `upgradeGuide`, `unsubscribeGuide`: 인증된 callable 함수다. 각각 Member 및 선택적 Todo 복원, Guide 버전 승격, Guide 구독 해지를 서버에서 처리한다.
- Todo의 `member_archive_provenance` (`{member_id, operation_id}`): member archive cascade가 보관한 Todo에만 쓰는 표시다. `restoreMember`는 이 표시가 있는 Todo만 되살리고 표시를 지운다. 사용자가 Todo 하나를 손으로 보관하거나 복원하면 표시를 지운다(owner 결정 2026-11-24, #103 LC-PROV). 서버 `archiveTodo`/`restoreTodo`와 iOS client archive/restore(`TodoRepository.clientLifecycleFields`)가 같고, 표시가 있을 때만 이 키를 쓴다. Rules는 client가 이 필드를 지우는 것만 허용한다. 그래서 member restore는 cascade가 보관한 Todo만 되살린다.
- `acceptJoinFamily`: 인증된 callable 함수로 초대 수락을 서버 트랜잭션에서 처리한다. 삭제 대기 Family, 만료/사용된 invite, 이미 가족에 속한 사용자, `request.auth.uid != userId`는 거부한다.
- `createFamilyInvite`: 인증된 active parent 전용 callable 함수다. 서버가 token과 충돌 없는 6자리 short code를 `inviteShortCodes` 예약 문서와 함께 생성하고 7일 만료 Invite를 작성한다. 클라이언트의 Invite create/read/update/delete는 Rules에서 거부하며 `acceptJoinFamily`만 Invite를 갱신한다.
- `lookupFamilyInvite`: 인증 사용자 전용 callable 함수다. token 또는 shortCode 중 하나만 받아 Invite를 투영한다. 프로덕션에서는 App Check를 강제하고 UID별 10분당 20회 조회 한도를 적용한다.
- `archiveMember`: 인증된 active parent가 같은 Family의 child/extended Member를 서버 트랜잭션으로 보관한다. 이미 보관된 요청은 멱등 replay로 반환하며 Parent Member 보관은 거부한다.

### commitChainShift 재시도

- 성공 결과를 별도 영수증 문서로 저장하지 않는다. Todo update와 성공 응답이 전부다.
- 재시도, `stale` 분류, durable operation 비교 규칙은 [[policies/domain/schedule-shift-rules]] SR-046, SR-100을 따른다.
- 성공 영수증이 없는 첫 실행에서 같은 ID의 durable operation이 있으면 `schema_version`, `type`, actor UID·Member, payload actor·시작 Todo·affected IDs·offset·revision map을 요청과 비교한다(`functions/src/chain-shift.js`의 `assertChainShiftRegistration`). 불일치는 `operation_request_mismatch`로 거부한다. 기존 durable `scheduleShift` ABI는 relative offset만 표현하므로 등록된 relative 요청을 pinned 요청으로 추정하지 않는다. 등록 없는 pinned callable 경로는 단독 이동(`mode: "soloPinned"`)에만 남아 있다. 소유자 결정 Q-05로 pinned 연쇄 요청은 `invalid_chain_intent`로 거부한다(SR-065, `functions/src/chain-shift.js:53`).
- 크기 사전 검사(`functions/src/activity-size.js`)는 제거됐다. 1 MiB 상한과 `activity_size_exceeded` 오류 코드는 더 이상 발생하지 않는다.


## Indexes

> **v1 보류 (2026-12-03):** 아래 Guide 인덱스는 v1에도 유지한다. 남아 있는 legacy Guide Todo와 구독 문서를 읽는 경로가 계속 쓰기 때문이다.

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

## Emulator seed

`scripts/dev/seed-emulator-data.js`는 Auth + Firestore emulator에 다음을 생성한다.

- 테스트 사용자 1명(`onboarded: true`, `family_id`/`member_id`는 가족 부트스트랩에서 채운다).
- 가족 문서와 parent Member(`id` = 사용자 uid), 자녀 Member(`child-1`).
- `guideSubscriptions` 1개: `us_ca_baby_first_year__child-1`.
- Todo 1개: `us_ca_baby_first_year__child-1__us_ca_bfy_01`.

시드는 **에뮬레이터 규칙을 끄지 않는다.** 사용자의 ID 토큰으로 쓰고, 규칙이 거절하면 스크립트가 실패한다. 그래서 필드명·문서 ID·부트스트랩 순서가 계약과 어긋나면 조용히 잘못된 데이터를 만드는 대신 즉시 드러난다.

규칙이 강제하는 두 가지 제약 때문에 쓰기가 두 번의 원자적 커밋으로 나뉜다.

- 가족 문서·부모 Member·User의 `family_id`/`member_id`는 `getAfter` 검사로 서로를 확인하므로 한 커밋에 들어가야 한다.
- Todo 생성은 같은 커밋의 가이드 구독을 확인한다.

문서 ID는 임의가 아니다. 구독 ID는 `guide_id + '__' + subject_member_id`, Todo ID는 `subscription_id + '__' + source_guide_item_id`다. Todo의 항목 ID·제목·`schedule_rule`·`task_type`은 번들 가이드 JSON의 첫 항목에서 읽는다. `schedule_rule`은 저장 시 camelCase(`windowDuration`)로 정규화한다.

에뮬레이터는 named database를 지원하지 않으므로 seed는 `(default)` DB를 사용한다. 실제 배포 대상은 `parentodo-dev` / `parentodo-prod` named DB이다.

번들 가이드 목록은 기기 지역(`Locale.current.region`)으로 걸러지므로, US가 아닌 기기에서는 이 시드가 만든 구독의 가이드 카드가 온보딩 목록에 보이지 않는다. Todo 행 자체는 Firestore 문서에서 오므로 표시된다.

## 배포

개발 Rules/Indexes 검증은 아래 명령만 사용한다.

```bash
firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6
```

`firestore:rules`는 default DB만 배포하므로 사용하지 않는다. `prod` 배포는 이 리팩토링 검증 범위에서 제외한다.

## Export 범위 조정

`docs/data-model-decisions.md` §2.5에는 Export가 Phase 1 후보로 남아 있지만, 2026-05-30 consensus plan에서는 Export를 구현 제외로 확정했다. 현재 실행 범위는 Export prompt/API 구현이 아니라 `docs/plans/data-model/export-feature.md` 이슈 아티팩트 작성까지다.
