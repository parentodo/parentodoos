# 자동 승격된 Todo의 개별 알림

이 문서는 `PromotedTodoScheduler`와 조정기의 연결 동작을 설명한다. 승격 조건은 `PromotionEngine`이 계속 소유한다. 기존 [[policies/domain/two-track-reminder-strategy]]의 승격 설명에 구체적인 예약 기본값과 구현 한계를 덧붙인다. 이 기본값은 이번 누락 수정에서 추가한 선택이며, 기존에 정해져 있던 발송 규칙으로 취급하지 않는다.

## 승격 판단을 요청 생성으로 연결한다

조정기는 활성 Todo의 자동 승격 결과를 Todo와 함께 보존한다. 승격된 Todo는 브리핑 대상에서 제외하고 전용 생성기로 전달한다. 원래 `taskType`은 변경하지 않는다. 법정 기한이나 반복 습관 생성기를 대신 호출하지 않는다.

전용 생성기는 `preEventCountdown`, `trueFuzzyWindow`, `calendarMonthAnchor`의 자동 승격 결과를 받는다. Todo ID와 승격 방향이 일치하고 Todo가 활성 상태여야 한다. 날짜가 잘못됐거나 기간이 역전되면 요청을 생성하지 않는다.

## 다음 로컬 오전 9시의 단일 요청을 예약한다

평가 시각보다 엄격히 미래인 다음 로컬 오전 9시를 선택한다. 창이 아직 열리지 않았다면 시작일 오전 9시보다 앞에 예약하지 않는다. 종료일 오후의 승격도 요청을 얻을 수 있도록 종료 다음 날 오전 9시까지 후속 확인을 한 번 허용한다. 이 상한을 넘으면 요청을 생성하지 않는다.

| 평가 상황 | 예약 결과 |
|---|---|
| 기간 안에서 오전 9시 전 | 당일 오전 9시 |
| 기간 안에서 오전 9시 정각 또는 이후 | 다음 날 오전 9시 |
| 종료일 오후 | 종료 다음 날 오전 9시 |
| 종료 다음 날 오전 9시 전 | 당일 오전 9시 |
| 종료 다음 날 오전 9시 정각 또는 이후 | 없음 |
| 시작일이 미래 | 시작일 오전 9시보다 이르지 않은 후보 |

종료 다음 날의 확인 알림은 의료·법정 마감이나 Todo의 기간을 연장하지 않는다. 알림 문구는 마감 준수나 마지막 기회를 주장하지 않는다.

요청은 비반복이며 Todo당 다음 요청 하나만 생성한다. 평가할 때마다 현재 시각에 짧은 지연을 더하지 않는다. 같은 발송 날짜를 선택하는 재계산은 같은 식별자와 시각을 사용한다. 앱을 다시 열지 않아도 매일 후속 알림이 발생한다고 보장하지 않는다.

저장된 `yyyy-MM-dd`와 식별자의 날짜 키는 그레고리력으로 해석한다. 파싱은 현재 예약 시간대를 사용하고, 날짜 이동과 로컬 오전 9시 계산은 전달받은 calendar를 사용한다. DST를 다루기 위해 고정된 24시간 초 단위 연산으로 다음 날을 계산하지 않는다.

## 비법정 category와 기존 예약 수명주기를 사용한다

category는 `promotedIndividualCategory`이며 기존 Open 동작으로 Todo ID를 담은 앱 내부 딥링크 알림을 전달한다. 원래 Todo ID, taskType, 개별 알림 트랙과 `promoted` alertType을 요청에 담는다. 우선순위 `high`는 현재 adapter에서 `active`로 변환된다. `timeSensitive`는 사용하지 않는다.

descriptor는 기존 64슬롯 배정의 dynamic pool로 들어간다. 다른 요청과 슬롯을 경쟁하므로 descriptor 생성이 모든 상황의 예약이나 OS 전달을 보장하지 않는다. 완료·삭제·기간 변경·유형 변경·제목 변경에 따른 제거와 교체는 기존 reconciliation이 처리한다.

## 검증 범위와 남은 한계

`FuzzyNotificationVerificationTests`는 조정기의 Todo 연결 요청과 브리핑 제외를 확인한다. `PromotedNotificationLifecycleTests.swift`의 테스트는 같은 직렬화 suite에서 반복 호출, 완료, 삭제, 날짜 이동과 제목 변경을 확인한다. `PromotedTodoSchedulerTests`는 시각 경계, 유예 상한, DST, 불교력 환경에서의 그레고리력 파싱과 원래 metadata를 확인한다.

2026-11-03 수정 후 실행에서 원래 회귀 테스트를 포함한 unit 1,162개, Integration 70개와 UI 1개가 통과했다. 구체적인 실행 방식과 커버리지 검사 범위는 [[plans/testing/promoted-notification-fix-verification]]에 기록한다.

이 테스트들이 다루는 경계는 요청 생성이다. 실제 기기 권한과 OS 전달, 장기간 앱 미실행, 영구 승격 상태의 저장을 검증하는 것은 아니다. 기존 현재 월말 기반 승격 조건과 수동 승격 UI도 이번 수정에서 바꾸지 않는다. 테스트 작성 자체를 실행 통과의 증거로 삼지 않으며 실제 빌드·테스트 결과는 별도로 기록한다.

## 구현 위치

- `parentodo-ios/Parentodo/Sources/Models/PromotedTodoScheduler.swift`가 예약 기본값과 descriptor를 만든다.
- `parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Scheduling.swift`가 승격 결과를 보존하고 생성기를 연결한다.
- `parentodo-ios/Parentodo/Sources/App/NotificationDelegate.swift`가 category와 Open action을 등록한다.
