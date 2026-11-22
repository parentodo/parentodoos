# ScheduleEditViewModel

**Kind:** ViewModel
**Source:** parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel.swift

## Responsibility

일정 수정 시트의 멀티스텝 상태(stepperSelect → datePicker → shiftModeSelect)를 관리한다. stepper 누적값 또는 DatePicker 날짜를 delta로 계산하고, Guide 할일은 `soloRelative`/`soloPinned`/`withChain` 모드 선택 후 `FamilyDataStore`에 shift를 위임한다.

## Key relationships

- [[architecture/ScheduleShiftService]]
- [[architecture/FamilyDataStore]]
- [[policies/domain/two-track-reminder-strategy]]

## Notes

- stepper delta는 항상 원본 `windowStart` 기준으로 계산한다. 중간 값 누적이 아닌 원본 기반 재계산으로 월 경계 비가역성을 방지한다.
- `executeShift`는 live store snapshot의 `windowStart`에 delta를 재적용한다. 시트가 열린 동안 Firestore 업데이트가 발생해도 이중 shift를 방지한다.
- `isGuideTodo`(guideId != nil)일 때만 shiftModeSelect 단계가 표시된다. 커스텀 할일은 바로 `applyCustomShift`가 실행된다.
- 모드별 결과(intent, window, 과거 일정 거부)는 [[policies/domain/schedule-shift-rules]] SR-051~SR-053, SR-063, SR-071, SR-080, SR-081을 따른다.
