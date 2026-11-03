# RescheduleCoordinator

**Kind:** App
**Source:** parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator.swift

## Responsibility

2-트랙 알림 시스템 전체를 조율한다. `TrackClassifier`로 할일을 Track 1/2로 분류하고, 각 스케줄러(HardLegalScheduler, DailyHabitScheduler, BriefingScheduler)에서 `NotificationDescriptor`를 생성한 후 `SlotAllocator`로 64슬롯 예산 안에서 할당한다. diff 기반 조정으로 변경된 알림만 추가/제거한다.

## Key relationships

- [[architecture/ScheduleShiftService]]
- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/FamilyDataStore]]

## Notes

- `scheduledIdentifiers`와 `processLaunchCleanupDone`은 `@MainActor static` 변수다. 인스턴스 교체(SwiftUI `@State` identity churn)가 발생해도 프로세스 전체에서 공유된다. 인스턴스별 `private var`로 선언하면 매 재생성 시 기존 알림 ID를 잃어 stale 알림을 제거하지 못한다.
- `habitStreaks`는 `Documents/habit_streaks.json`에 로컬 저장된다. Firestore에 저장되지 않는다.
- `schedulePendingReschedule`은 2초 디바운스를 적용해 Firestore batch shift 시 N번의 observer 호출을 한 번의 reschedule로 병합한다.
