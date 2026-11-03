# 일정 알림의 현행 동작

> 문서 분류: 현재 구현 참조. 기준 코드 `53bec87`, 확인일 2026-11-02. 소스를 읽어 작성했으며 실행 검증 결과와 구분한다.
> 기존 설계 원문은 [[archive/superseded/2026-11-02/policies/domain/two-track-reminder-strategy]]에 보존한다. 이 문서는 구현 결함을 제품의 바람직한 정책으로 승인하지 않는다.

## 범위와 데이터 흐름

기간 계산은 [[policies/domain/fuzzy-date-algorithm]]을 따른다. 이 문서는 이미 계산된 Todo의 `windowStart`, `windowEnd`, `taskType`, `status`를 알림 요청으로 바꾸는 경로를 설명한다. 개별 알림과 브리핑은 원격 서버 push가 아니라 iOS 로컬 알림이다.

`RescheduleCoordinator.performReschedule`은 활성 Todo를 선택하고 유형 분류와 승격 판정을 수행한다. 각 스케줄러가 만든 `NotificationDescriptor`를 `SlotAllocator`에 전달한 뒤, `NotificationScheduling` 경계에서 추가·제거한다. 실제 OS 연결은 `LiveNotificationCenter`가 담당한다. descriptor 생성은 화면 표시나 잠금 화면 전달 성공과 같지 않다.

소스는 `parentodo-ios/Parentodo/Sources/` 기준이다.

- `App/RescheduleCoordinator+Scheduling.swift`는 활성 Todo 필터와 트랙 분배를 구현한다.
- `Models/TrackClassifier.swift`는 유형별 분류를 구현한다.
- `Models/PromotionEngine.swift`는 승격 결과를 반환한다.
- `App/RescheduleCoordinator+Reconciliation.swift`는 요청 차이를 계산하고 알림센터를 호출한다.
- `App/LiveNotificationCenter.swift`는 `UNCalendarNotificationTrigger`를 만든다.

## 유형 분류

| 입력 | 분류 결과 |
|---|---|
| `hardLegalDeadline` | Track 1 개별 알림 |
| `dailyRecurringHabit` | Track 1 개별 알림 |
| `trueFuzzyWindow`, `preEventCountdown`, `annualCalendarEvent`, `calendarMonthAnchor` | Track 2 브리핑 |
| `taskType == nil` | Track 2 브리핑 |
| `guideId == nil` | `classify(todo:)`에서 Track 2 브리핑 |

Custom Todo의 Track 2 분류는 `parentodo-ios/AGENTS.md`의 데이터 계약과 일치한다. `61b68d1` 변경에서 의도적으로 도입됐다. 원 설계의 unknown 기본 Track 1과 다르다. canonical 저장 데이터의 알 수 없는 `task_type` 문자열은 `TodoRepositoryMappingRepository`의 디코딩 검증 대상이다. 알 수 없는 문자열, 누락 값, 정상 Custom Todo를 동일한 입력으로 취급하지 않는다.

`canPromote`는 Track 2에서 Track 1으로의 전환만 허용한다. 이는 함수의 허용 조건이며, 영구 승격 상태가 실제로 저장된다는 증거는 아니다.

## 브리핑 범위와 기본 시간

`BriefingConfig.systemDefault`에는 네 범위가 있다. `withinAMonth`는 달마다 한 번 발송하는 월간 알림이 아니라 30일 내 일정을 보는 주간 알림이다.

| 범위 | 배정 조건과 우선순위 | 기본 반복 시간 |
|---|---|---|
| Today | Todo 기간이 오늘을 포함 | 매일 08:00 |
| This Week | 위 조건이 아니며 이번 월요일부터 일요일과 겹침 | 월요일 09:00 |
| Next Week | 위 조건이 아니며 다음 월요일부터 일요일과 겹침 | 금요일 18:00 |
| Within a Month | 위 조건이 아니며 오늘부터 30일 뒤까지와 겹침 | 일요일 20:00 |

`BriefingScheduler+Windowing`은 양끝을 포함한 겹침을 비교하고 첫 일치 범위 하나를 선택한다. `BriefingScheduler+Trigger`는 현재 달력으로 주 경계와 요일을 계산한다. `nextWeek` helper의 기준 날짜는 다음 주이며, 실제 반복 요청에는 요일·시·분만 남는다. 따라서 helper의 날짜를 일회성 발화 날짜로 해석하면 안 된다.

각 범위에는 `hour`, `minute`, `weekday`, `enabled`가 있다. `clampToQuietHours()`는 시를 7~21로 자르고 21시의 분을 0으로 만든다. 이 helper만으로 모든 호출 경로에서 시간 제한이 강제된다고 보장하지 않는다. 기존 설계의 30분 충돌 이동과 주간 알람 요일 제한은 이 계산 경로에 구현돼 있지 않다.

## 노출 날짜와 반복 요청

`BriefingScheduler.exposureDates`는 시작일과 종료일의 달력상 일수 차이를 사용한다. 양끝을 포함해 센 날짜 개수가 아니다.

| 일수 차이 | 반환 날짜 |
|---|---|
| 7 이하 | 시작 |
| 8~14 | 시작, 끝 |
| 15 이상 | 시작, 정수 나눗셈으로 계산한 중간, 끝 |

실제 `exposedTodos`는 반환 날짜가 3개 이상인 Todo만 당일 노출 날짜로 필터링한다. 1개나 2개인 Todo는 이 필터를 통과한다. 따라서 위 표를 실제 발송 횟수 1·2·3회의 보장으로 쓰면 안 된다. descriptor는 반복 요청이며, 앱이 다시 계산하지 않은 기간에는 예약 내용이 그대로 남을 수 있다.

기본 push 미리보기는 3개 항목이고 나머지는 개수로 표시한다. 범위가 비활성화됐거나 노출 대상이 없으면 descriptor를 만들지 않는다. helper에는 모두 완료된 경우 축하 문구를 만드는 경로가 있지만, 실제 조정기는 활성 Todo만 전달한다. 앱이 완료된 Todo를 모아 축하 브리핑을 발송한다고 보장하지 않는다. 아이별 정렬, 최대 5개, 항목별 두 동작, WHY·WHAT·HOW 문구 전환은 원 설계의 요구이며 이 descriptor 경로의 구현 보장이 아니다.

## 개별 알림

`HardLegalScheduler`는 `hardLegalDeadline`만 처리한다. `windowEnd`에서 7일·3일 전 09:00, 1일 전·당일 08:00을 계산하고 현재 시각보다 미래인 요청만 반환한다. 생성이 늦었다고 즉시 보충 알림을 만드는 경로는 없다. 중요도는 1일 전과 당일이 critical, 나머지가 high다. 이 값은 앱 내부 우선순위이며 OS 전달 성공을 보장하지 않는다.

`DailyHabitScheduler`는 `dailyRecurringHabit`만 처리한다. 기본 초기 시간은 09:00, 후속은 초기 시각 3시간 뒤와 19:30이다. 활성 습관이 3개 이상이면 초기 요청을 묶는다. 후속 요청과 streak 상태는 별도로 계산한다. 법정 요청의 실제 문구는 일반적인 준비 안내이며, Guide별 서류·기관·지원 자원을 자동 생성한다는 보장은 없다.

## 승격 경계와 구현 공백

| 유형 | 현재 판정 |
|---|---|
| `preEventCountdown` | 남은 일수가 전체 일수 차이의 20% 이하 |
| `trueFuzzyWindow` | 남은 일수가 7 이하 |
| `calendarMonthAnchor` | **평가하는 오늘의 월말**까지 7일 이하 |

`PromotionEngine`은 남은 일수를 최소 0으로 자르며 결과 객체만 반환한다. 대상 월 대신 현재 월말을 사용하는 부분은 검증할 위험이다. 기준 코드 `53bec87`에서 재현된 개별 요청 누락은 수정됐다. 조정기가 Todo와 승격 결과를 함께 보존하고 `PromotedTodoScheduler`에 전달해, 원래 유형을 바꾸지 않고 미래 개별 요청을 만든다. 브리핑 중복 제외와 기존 실패 테스트의 통과를 실제 요청 경계에서 확인했다. 다음 로컬 오전 9시의 단일 요청과 종료 다음 날 오전 9시 상한은 [[policies/domain/promoted-individual-reminders]], 실행 결과와 남은 한계는 [[plans/testing/promoted-notification-fix-verification]]를 참조한다. 실제 OS 전달을 검증한 결과는 아니다.

원 설계는 영구적인 단방향 승격과 즉시 개별 예약을 요구했다. 현재 경로에는 승격 상태의 저장·재조회가 확인되지 않으므로, 일정 변경·재시작 이후 영구 유지와 수동 승격 UI 연결을 보장하지 않는다. 이 차이는 archive의 의도와 함께 추적하며, 정상 제품 정책으로 승인하지 않는다.

## 슬롯 배분과 재예약

`SlotAllocator`는 반복 요청을 먼저 넣고, 남은 슬롯에 일회성 요청을 중요도 내림차순·날짜 오름차순으로 채운다. 총 상한은 64다. 반복 요청이 64개 이상이면 그 앞부분만 반환한다. 따라서 원 설계의 법정 기한 알림 무조건 예외 처리는 보장되지 않는다.

첫 재예약은 프로세스 단위로 pending queue를 비운다. 이후 identifier와 내용·trigger 등의 동일성을 비교해 제거·추가한다. 성공한 추가 요청만 프로세스 캐시에 반영한다. 이 캐시와 최초 정리 플래그는 coordinator 인스턴스 사이에 공유된다. 실패·겹친 재예약·재시작의 모든 순서가 안전하다는 형식 증명은 없다.

Todo 변화는 debounce 재예약을 호출한다. `MainTabView`와 `BackgroundTaskRegistrar`에도 재예약 호출이 있다. 백그라운드 실행 기회는 OS가 결정한다. 앱을 장기간 열지 않아도 모든 내용과 승격이 갱신된다는 zero-config 전달 보장은 검증되지 않았다. `permissionDenied` 상태는 존재하지만 원 설계의 동일한 홈 브리핑 카드 fallback을 이 변수만으로 보장하지 않는다.

## 검증과 미확인 항목

현재 참조 테스트는 `TwoTrackReminderTests`, `AppLayerCoverageTests`, `GuideShiftNotificationTests`, `Integration/GuideShiftNotificationEmulatorTests`다. 테스트 파일의 존재나 helper 성공은 실제 OS 수신 증거가 아니다.

후속 실행 계획과 수정 전 기록은 [[plans/testing/fuzzy-date-verification]]에 남긴다. 승격 후 요청 연결은 [[plans/testing/promoted-notification-fix-verification]]에서 수정 후 통과를 확인했다. 저장·재시작, slot 포화와 실제 OS 전달은 별도의 검증 단계로 유지한다.
