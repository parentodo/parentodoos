> 보관됨 (2026-11-22): 일정 규칙 카탈로그(간격 배지·기한 지남·연쇄 intent)로 대체. 현재 기준: [[policies/domain/schedule-shift-rules]]

# 데이터 모델 Round 5 구현 참조

> 코드 정적 확인: 2026-11-02, `53bec87`. 2026-07-18 리뷰의 의도와 이전 구현 완료 주장은 [보관 문서](../../../2026-11-02/policies/domain/data-model-round5-review-summary.md)에 있다.

## 확인한 구현

- `ScheduleIntervalEvaluator`는 Todo 자신의 `minIntervalFromPrevious`와 같은 구독의 이전 eligible Todo를 사용해 `satisfied`, `violated`, `unknown`을 계산한다. 대상 조건이 없으면 `satisfied`이고 이전 날짜 등을 구할 수 없으면 `unknown`이다. 파생 상태는 이 평가기에서 저장하지 않는다. 근거: `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift`.
- `FamilyDataStore.rescheduleItems`는 overdue pending Todo에 홈 필터를 적용한다. anchor 변경의 영향 대상이라는 이유만으로 모두 수집하지 않는다. 근거: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycle.swift`.
- baseline 계산 컨텍스트는 rule의 calendar를 사용한다. Guide Todo 생성 검증은 Gregorian만 허용하고, 일정 이동은 Gregorian을 사용한다. 근거: `ScheduleResolver+Resolution.swift`, `TodoCreateMutationValidator.swift`, `ScheduleShiftService.swift`, 모두 `parentodo-ios/Parentodo/Sources/Models/` 아래에 있다.
- 연쇄 이동은 기존 `unchanged`를 상대 이동으로 바꾸고 기존 상대 이동을 누적한다. 기존 `pinned`는 날짜를 이동한 `pinned`로 유지한다. 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`, `shiftChainIntent`.

## 확인 범위

이는 선택한 코드 경로의 정적 확인이다. 모든 UI 표시 경로, 쓰기 실패 조건, 서버 배포 상태와 Round 5의 나머지 결정은 확인하지 않았다. 코드의 현재 동작을 제품의 의도나 의료 안전 보장으로 해석하지 않는다. 사용자 경험의 확인 범위는 [[archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios]]에 있다.
