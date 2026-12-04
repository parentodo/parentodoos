> 보관됨 (2026-11-22): 일정 규칙 카탈로그(간격 배지·기한 지남·연쇄 intent)로 대체. 현재 기준: [[policies/domain/schedule-shift-rules]]

# Round 5 사용자 시나리오의 구현 참조

> 코드 정적 확인: 2026-11-02, `53bec87`. 2026-07-18에 작성한 사용자 시나리오와 당시 의도는 [보관 문서](../../../2026-11-02/policies/domain/data-model-round5-user-scenarios.md)에 있다. 예전 시나리오는 현재 UX 보장이 아니다.

## 확인한 범위

- 간격 상태는 각 Todo를 기준으로 계산한다. 자신의 `minIntervalFromPrevious`가 있는 eligible Todo는 같은 구독에서 `sortOrder`와 ID 순서로 앞선 eligible Todo와 비교한다. 뒤 Todo의 위반이 앞 Todo에도 표시된다는 보장은 없다. 근거: `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift`.
- Rescheduling의 데이터는 overdue pending Todo에 홈 필터를 적용한 결과다. 기준일 변경의 영향을 받았다는 이유만으로 모든 Todo가 이 목록에 들어가지는 않는다. 근거: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycle.swift`.
- Guide Todo 생성 검증은 비 Gregorian calendar를 거부한다. 일정 이동은 Gregorian을 사용한다. 음력 Guide의 생성과 이동을 현재 지원 경험으로 보장하지 않는다. 근거: `parentodo-ios/Parentodo/Sources/Models/TodoCreateMutationValidator.swift`, `ScheduleShiftService.swift`.
- 연쇄 이동에서 기존 `pinned` intent는 날짜가 이동된 `pinned`로 유지된다. 항상 상대 이동으로 바뀌지는 않는다. 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`, `shiftChainIntent`.

## 확인하지 않은 사항

실제 화면의 배지 노출 범위, 모든 저장 경로의 간격 검증, 동기화와 저장 성공은 실행하지 않았다. `FirestoreSyncRecoveryPolicy`의 2초 지연 네트워크 활성화 시도는 저장 또는 전송 성공을 보장하지 않는다. 인증, Rules 거부와 네트워크 오류도 별도 확인이 필요하다. 이 문서는 의료 안전성을 보장하지 않는다. 평가기 상세는 [[archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary]]를 참조한다.
