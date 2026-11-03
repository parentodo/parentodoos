# RescheduleCoordinator

**Kind:** App
**Source:** parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator.swift

## Responsibility

2-트랙 로컬 알림을 조율한다. `RescheduleCoordinator+Scheduling.swift`는 활성 Todo를 선택한 뒤 `TrackClassifier`와 `PromotionEngine` 결과로 트랙을 분배한다. 각 스케줄러의 `NotificationDescriptor`를 `SlotAllocator`에 전달하고 diff 기반으로 알림센터 요청을 추가·제거한다.

기준 코드 `53bec87`에서 승격된 fuzzy Todo의 개별 요청 누락을 재현한 뒤 연결을 수정했다. 분류 단계가 Todo와 승격 결과를 함께 보존하고 `PromotedTodoScheduler`를 기존 dynamic descriptor·allocator·reconciliation 경로에 연결한다. 원래 taskType과 승격 임계값은 유지한다. 기존 회귀와 추가 수명주기 테스트의 통과는 [[plans/testing/promoted-notification-fix-verification]], 예약 기본값과 남은 제약은 [[policies/domain/promoted-individual-reminders]]를 참조한다. [이전 원문](../archive/superseded/2026-11-02/architecture/RescheduleCoordinator.md)은 보존한다.

## Key relationships

- [[architecture/ScheduleShiftService]]
- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/FamilyDataStore]]

## Notes

- `scheduledIdentifiers`, `scheduledSignatures`, `processLaunchCleanupDone`은 `@MainActor static` 변수다. `RescheduleCoordinator+Reconciliation.swift`의 요청 동일성 캐시도 프로세스 단위다. 인스턴스 교체(SwiftUI `@State` identity churn)가 발생해도 프로세스 전체에서 공유된다. 인스턴스별 `private var`로 선언하면 매 재생성 시 기존 알림 ID를 잃어 stale 알림을 제거하지 못한다.
- `habitStreaks`는 `Documents/habit_streaks.json`에 로컬 저장된다. Firestore에 저장되지 않는다.
- `schedulePendingReschedule`은 2초 디바운스를 적용해 Firestore batch shift 시 N번의 observer 호출을 한 번의 reschedule로 병합한다.
