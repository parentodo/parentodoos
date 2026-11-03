# FZ-001: 승격된 fuzzy Todo의 개별 알림 요청 누락

> 상태: 요청 생성 누락 수정 및 기존 회귀 테스트 통과. 2026-11-03. 아래 재현은 기준 코드 `53bec87`의 수정 전 기록이다. 실기기 전달 검증은 아니다.

## 수정 전 사용자 영향

마감 임박으로 fuzzy Todo가 individual 그룹에 배정되면 브리핑에서는 빠지지만 개별 요청도 생성되지 않는다. 검증한 단일 Todo 시나리오에서는 해당 Todo ID가 연결된 요청이 없었고, briefing category 요청도 없었다. fake의 전체 요청 배열이 비었다는 단언은 하지 않았다. 다른 유형과 모든 상황에 동일하게 발생한다고 확대하지 않는다.

## 재현과 관측

`ParentodoTests/FuzzyNotificationVerificationTests.swift`의 `promotedFuzzyTodoProducesIndividualRequest()`는 Guide에 연결된 pending `trueFuzzyWindow` Todo를 평가일 30일 전부터 5일 뒤까지로 만든다. `PromotionEngine` 결과를 확인하고 실제 `RescheduleCoordinator.performReschedule()`을 호출한다. 테스트 경계는 전체 `NotificationSchedulingRequest`를 기록하는 fake다.

실패는 Todo ID에 연결된 개별 요청을 찾는 `#require`다.

```text
Expectation failed: recorder.requests.first { $0.userInfo[NotificationUserInfoKey.todoId] == todo.id }
A promoted fuzzy Todo must produce an individual notification request linked to the Todo
```

승격 결과와 브리핑 부재에 앞선 실패는 기록되지 않았다. `#require` 이후의 미래 trigger 검사는 실행되지 않았다. annual event 브리핑 양성 대조군과 완료 fuzzy 무알림 음성 대조군은 통과했다.

## 수정 전 코드 경로

`App/RescheduleCoordinator+Scheduling.swift`는 승격 결과가 있으면 Todo를 individual 그룹에 넣는다. 해당 그룹의 descriptor 생성은 `dailyRecurringHabit`과 `hardLegalDeadline`만 처리한다. 승격된 `trueFuzzyWindow`의 요청을 생성하는 경로는 없다. `SlotAllocator`나 OS 전달 전에 발생하는 연결 공백이다.

원래 제품 의도는 승격 후 개별 요청 생성과 브리핑 제외다. 원 설계는 [[archive/superseded/2026-11-02/policies/domain/two-track-reminder-strategy]], 현행 경로는 [[policies/domain/two-track-reminder-strategy]]를 참조한다.

## 실행 증거

- 환경 복구는 `xcodebuild -runFirstLaunch`로 Xcode 번들 구성요소를 설치하는 방식이었다. CoreSimulator는 1174.21로 복구됐다.
- 표준 `local-build.sh` 실행은 unit 실패로 종료 코드 1을 반환했다.
- xcresult 최상위 집계는 1,153개 중 통과 1,152개, 실패 1개다. 파라미터별 기기 집계와 혼합하지 않는다.
- 전체 기록은 `.audit/verification-r2.md`, summary는 `.audit/evidence/unit-r2-summary.json`이다.
- 원 실행의 xcresult 경로는 `/Users/jpark/parentodoos-wt-fuzzy-tests/parentodo-ios/build/test_output/Parentodo-unit.xcresult`이며, 후속 표준 실행에서 재사용될 수 있다. 당시 개별 결과와 96개 월 사례를 담은 테스트 트리는 `.audit/evidence/unit-r2-test-tree.json`에 별도 보존했다. 현재 xcresult 경로를 불변 증거로 취급하지 않는다.

## 후속 수정의 완료 기준

원래 task type을 법정 기한으로 바꾸거나 테스트만 약화하는 우회는 하지 않는다. 승격된 유형의 개별 예약 정책을 정의하고 실제 요청 생성 경로에 연결한다. 해당 Todo에 미래 요청이 존재하고 브리핑과 중복되지 않는지, 완료·이동·재시작에서 제거·갱신되는지 검증한다. 승격 상태의 영속성과 대상 월 판정은 별도 항목 FZ-002 및 정책 차이로 추적한다.

## 수정 후 검증

조정기가 Todo와 승격 결과를 함께 보존하고 비법정 `PromotedTodoScheduler`를 연결했다. 원본 회귀 테스트를 변경하지 않고 통과했다. Unit 1,162개, Integration 70개와 UI 1개가 실제 실행에서 통과했으며 동일 80% 커버리지 gate 블록의 별도 실행은 81.5%로 통과했다. 전체 표준 runner 실행과는 구분한다.

예약 기본값은 [[policies/domain/promoted-individual-reminders]], 실행 결과와 OS 전달·slot 경합·영구 승격 등 남은 범위는 [[plans/testing/promoted-notification-fix-verification]]에 기록한다. 원래 RED 기록은 수정 후 결과로 덮어쓰지 않는다.
