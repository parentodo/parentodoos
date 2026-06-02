# Issue: Cloud Functions 삭제 수명주기 구현

## 배경

앱은 Member/Family/Todo 삭제를 즉시 hard delete하지 않고 `archived_at`, `deleted_at`, `scheduled_hard_delete_at`, `pending_purge_at`로 상태를 기록한다. 실제 시간 기반 전환과 Auth 삭제 cascade는 Cloud Functions 후속 구현이 필요하다.

## 범위

- Auth `onDelete` 트리거:
  - 마지막 active Parent 삭제: `family.deleted_at`, `family.scheduled_hard_delete_at` 설정.
  - 마지막이 아닌 Parent 삭제: 해당 Parent Member soft archive, Activity/알림 계약 생성.
- `archived_at + 30일` 이후 pre-purge 또는 hard delete 전환 정책.
- `pending_purge_at + undo window` 이후 Todo hard delete.
- dev/prod 배포 분리와 dry-run 로그.

## Acceptance Criteria

- 같은 가족에 active Parent가 남아 있으면 가족 데이터는 삭제되지 않는다.
- 마지막 active Parent 삭제 시 family pending deletion만 설정하고 즉시 hard delete하지 않는다.
- Todo hard delete 전 Activity snapshot 또는 export 가능 상태가 보존된다.
- Emulator + dev Functions 테스트가 있고 prod 배포 전 수동 리뷰를 통과한다.
