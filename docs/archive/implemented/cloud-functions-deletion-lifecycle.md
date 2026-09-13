> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# Issue: Cloud Functions 삭제 수명주기 구현

> **상태: 구현 완료 / 운영 확인 필요 (2026-06-13)**
>
> Source of truth 기준으로 iOS Parent 탈퇴 트랜잭션, Family/Todo purge 스케줄러, Member 삭제 cascade 트리거가 구현되어 있다. 이 문서는 배포·운영 확인 항목을 추적하는 이슈 아티팩트로 유지한다.

## 배경

앱은 Member/Family/Todo 삭제를 즉시 hard delete하지 않고 `archived_at`, `deleted_at`, `scheduled_hard_delete_at`, `pending_purge_at`로 상태를 기록한다. 현재 구현은 iOS 트랜잭션과 Cloud Functions 스케줄러/트리거가 나눠 맡는다.

## 현재 구현 근거

- iOS `FamilyRepository.departParent...` 트랜잭션은 Parent가 가족을 떠날 때 `user_ids`, `active_parent_user_ids`, `archived_parent_user_ids`를 갱신한다. 마지막 active Parent이면 `family.deleted_at`, `family.scheduled_hard_delete_at = now + 30일`, `deletion_requested_by`를 설정하고, 해당 Parent Member는 `archived_at`, `archived_by`, `deletion_reason = selfLeft`로 보관 상태가 된다.
- `purgeExpiredDeletedFamilies` Cloud Function은 24시간마다 `parentodo-dev`, `parentodo-prod`를 순회하며 `scheduled_hard_delete_at <= now`인 Family를 검사한다. `deleted_at`이 없으면 건너뛰고, eligible Family는 사용자 링크를 해제한 뒤 `members`, `todos`, `activities`, `guideSubscriptions`, `invites`, `guides` 하위 컬렉션을 청크 삭제하고 남은 문서가 없으면 Family 문서를 삭제한다.
- `purgeExpiredArchivedTodos` Cloud Function은 `status == archived && pending_purge_at <= now`인 Todo와 해당 Todo를 참조하는 Activity를 삭제한다.
- `onMemberUpdatedParentodoDev/Prod`는 Member의 `deleted_at`이 새로 설정되면 해당 Member의 Todo를 archive하고 Guide 구독을 삭제하는 cascade를 실행한다. `onMemberDeletedParentodoDev/Prod`는 Member 문서 hard delete 이벤트에서도 동일한 cascade를 실행한다.

## 범위

- ✅ Parent의 가족 탈퇴 경로: iOS 트랜잭션에서 마지막 active Parent 여부에 따라 Family pending deletion 또는 Parent Member archive를 기록한다.
- ✅ Family hard delete 스케줄러: `scheduled_hard_delete_at` 경과 후 사용자 링크 및 Family 하위 컬렉션을 정리한다.
- ✅ Todo archive purge 스케줄러: `pending_purge_at` 경과 archived Todo와 관련 Activity를 정리한다.
- ✅ Member 삭제 cascade 트리거: named database별 `onDocumentUpdated`/`onDocumentDeleted` 함수가 Member hard delete 또는 `deleted_at` 설정에 반응한다.
- 확인 필요: Firebase Auth `onDelete` 트리거가 별도로 필요한지, 현재 설정/계정 삭제 UI가 모두 `departParent` 경로를 타는지.
- 확인 필요: Member `archived_at + 30일` 기반 hard delete 스케줄러는 source에서 별도 구현 근거를 찾지 못했다. 현재 member 삭제 cascade는 `deleted_at` 변경 또는 member 문서 삭제 이벤트에 반응한다.
- 확인 필요: prod 배포 전 dry-run 로그/수동 리뷰 절차 문서화.

## Acceptance Criteria

- 같은 가족에 active Parent가 남아 있으면 가족 데이터는 삭제되지 않는다.
- 마지막 active Parent 삭제 시 family pending deletion만 설정하고 즉시 hard delete하지 않는다.
- Todo hard delete 전 Activity snapshot 또는 export 가능 상태가 보존된다.
- Emulator + dev Functions 테스트가 있고 prod 배포 전 수동 리뷰를 통과한다.
