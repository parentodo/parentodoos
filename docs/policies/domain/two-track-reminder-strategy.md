# 일정 알림의 현행 동작

> 문서 분류: 현재 구현 참조. 2026-11-03 감사 수정 소스와 사용자가 승인한 일회성 브리핑 정책을 반영한다. 실행 검증 결과와 정책을 구분한다.
> 기존 설계 원문은 [[archive/superseded/2026-11-02/policies/domain/two-track-reminder-strategy]]에 보존한다.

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

| 범위 | 배정 조건과 우선순위 | 다음 예약의 기본 시간 |
|---|---|---|
| Today | Todo 기간이 오늘을 포함 | 다음 08:00 |
| This Week | 위 조건이 아니며 이번 월요일부터 일요일과 겹침 | 월요일 09:00 |
| Next Week | 위 조건이 아니며 다음 월요일부터 일요일과 겹침 | 금요일 18:00 |
| Within a Month | 위 조건이 아니며 오늘부터 30일 뒤까지와 겹침 | 일요일 20:00 |

`BriefingScheduler+Windowing`은 양끝을 포함한 겹침을 비교하고 첫 일치 범위 하나를 선택한다. `BriefingScheduler+Trigger`는 현재 시각보다 뒤인 다음 설정 시각을 구한다. Today는 다음 시·분, 나머지는 다음 요일·시·분을 사용한다. Next Week도 콘텐츠 범위를 뜻하며, 다음 금요일이 이번 주라면 그날 예약한다. 지난 발화 날짜를 일회성 요청으로 다시 넣지 않는다.

각 범위에는 `hour`, `minute`, `weekday`, `enabled`가 있다. 발화 시각을 구하기 전에 `clampToQuietHours()`로 시를 7~21로 자르고 21시의 분을 0으로 만든다. 기존 설계의 30분 충돌 이동과 주간 알람 요일 제한은 구현하지 않는다.

## 노출 날짜와 일회성 요청

`BriefingScheduler.exposureDates`는 시작일과 종료일의 달력상 일수 차이를 사용한다. 양끝을 포함해 센 날짜 개수가 아니다.

| 일수 차이 | 반환 날짜 |
|---|---|
| 7 이하 | 시작 |
| 8~14 | 시작, 끝 |
| 15 이상 | 시작, 정수 나눗셈으로 계산한 중간, 끝 |

실제 `exposedTodos`는 반환 날짜가 3개 이상인 Todo만 당일 노출 날짜로 필터링한다. 1개나 2개인 Todo는 이 필터를 통과한다. 따라서 위 표를 실제 발송 횟수 1·2·3회의 보장으로 쓰면 안 된다.

사용자 승인 정책은 **최신 본문은 한 번만 예약**이다. Todo 미리보기가 있는 브리핑은 범위별 다음 한 건만 `NotificationCadence.once`로 예약한다. OS에 같은 본문의 일간·주간 반복을 맡기지 않는다. 앱에서 재계산할 기회가 생기면 최신 본문과 다음 발화 날짜로 같은 식별자의 요청을 교체한다. 기존 식별자의 `_repeating` 접미사는 교체·제거의 안정성을 위해 유지하지만 실제 cadence는 일회성이다.

필수 SwiftSyntax pre-build 규칙 `BRIEFING_ONCE`는 실제 `BriefingScheduler+Descriptors.swift`의 `NotificationDescriptor` 생성자에 `.once`를 명시하도록 검사한다. `.daily`, `.weekly`, 이전 요일별 분기를 넣으면 테스트를 생략한 빌드도 실패한다. 모든 Swift 파일의 키워드를 금지하는 규칙은 아니다.

앱을 다시 열지 않고 OS가 백그라운드 실행 기회도 주지 않으면, 이미 예약된 한 건 이후 브리핑은 없다. 사용자가 승인한 절충이다. 일회성 예약도 다음 재계산 전의 Todo 변경을 저절로 반영하지는 않는다. 서버 push나 무기한 최신 브리핑 전달은 제공하지 않는다.

기본 push 미리보기는 3개 항목이고 나머지는 개수로 표시한다. 범위가 비활성화됐거나 노출 대상이 없으면 descriptor를 만들지 않는다. helper에는 모두 완료된 경우 축하 문구를 만드는 경로가 있지만, 실제 조정기는 활성 Todo만 전달한다. 앱이 완료된 Todo를 모아 축하 브리핑을 발송한다고 보장하지 않는다. 아이별 정렬, 최대 5개, 항목별 두 동작, WHY·WHAT·HOW 문구 전환은 원 설계의 요구이며 이 descriptor 경로의 구현 보장이 아니다.

## 개별 알림

`HardLegalScheduler`는 `hardLegalDeadline`만 처리한다. `windowEnd`에서 7일·3일 전 09:00, 1일 전·당일 08:00을 계산하고 현재 시각보다 미래인 요청만 반환한다. 생성이 늦었다고 즉시 보충 알림을 만드는 경로는 없다. 중요도는 1일 전과 당일이 critical, 나머지가 high다. 이 값은 앱 내부 우선순위이며 OS 전달 성공을 보장하지 않는다.

`DailyHabitScheduler`는 `dailyRecurringHabit`만 처리한다. 기본 초기 시간은 09:00, 후속은 초기 시각 3시간 뒤와 19:30이다. 활성 습관이 3개 이상이면 초기 요청을 묶는다. 후속 요청과 streak 상태는 별도로 계산한다. 법정 요청의 실제 문구는 일반적인 준비 안내이며, Guide별 서류·기관·지원 자원을 자동 생성한다는 보장은 없다.

## 승격 경계와 구현 공백

| 유형 | 현재 판정 |
|---|---|
| `preEventCountdown` | 남은 일수가 전체 일수 차이의 20% 이하 |
| `trueFuzzyWindow` | 남은 일수가 7 이하 |
| `calendarMonthAnchor` | Todo의 대상 window 안이며 대상 종료 월말까지 7일 이하. 종료 다음 날 09:00 전까지 유예 |

`PromotionEngine`은 남은 일수를 최소 0으로 자르며 결과 객체만 반환한다. 월 기준은 Todo의 `windowEnd`가 속한 Gregorian 월이다. 미래 월 Todo는 다른 달의 월말이라는 이유로 승격하지 않는다. 4월 30일 종료 Todo는 5월 1일 08:00 재예약에서도 09:00 요청을 유지하고, 09:00부터 제외한다. 기준 코드 `53bec87`에서 재현된 개별 요청 누락은 수정됐다. 조정기가 Todo와 승격 결과를 함께 보존하고 `PromotedTodoScheduler`에 전달해, 원래 유형을 바꾸지 않고 미래 개별 요청을 만든다. 브리핑 중복 제외와 기존 실패 테스트의 통과를 실제 요청 경계에서 확인했다. 다음 로컬 오전 9시의 단일 요청과 종료 다음 날 오전 9시 상한은 [[policies/domain/promoted-individual-reminders]], 실행 결과와 남은 한계는 [[plans/testing/promoted-notification-fix-verification]]를 참조한다. 실제 OS 전달을 검증한 결과는 아니다.

원 설계는 영구적인 단방향 승격과 즉시 개별 예약을 요구했다. 현재 경로에는 승격 상태의 저장·재조회가 확인되지 않으므로, 일정 변경·재시작 이후 영구 유지와 수동 승격 UI 연결을 보장하지 않는다. 이 차이는 archive의 의도와 함께 추적하며, 정상 제품 정책으로 승인하지 않는다.

## 슬롯 배분과 재예약

`SlotAllocator`는 fixed 예약을 먼저 넣고, 남은 슬롯에 dynamic 예약을 중요도 내림차순·날짜 오름차순으로 채운다. fixed는 습관 초기 요청과 범위별 다음 브리핑이다. 브리핑의 일회성 전환은 기존 예약 우선권을 바꾸지 않는다. dynamic은 습관 후속·법정 기한·승격 요청이다. 총 상한은 64다. 실제 생성 모드의 fixed 상한은 습관 2개와 브리핑 4개다. 임의 입력으로 fixed가 64개 이상이면 그 앞부분만 반환한다. 원 설계의 법정 기한 알림 무조건 예외 처리는 보장하지 않는다.

첫 재예약은 프로세스 단위로 pending queue를 비운다. 이후 identifier와 내용·trigger 등의 동일성을 비교해 제거·추가한다. 성공한 추가 요청만 프로세스 캐시에 반영한다. 이 캐시와 최초 정리 플래그는 coordinator 인스턴스 사이에 공유된다. 실패·겹친 재예약·재시작의 모든 순서가 안전하다는 형식 증명은 없다.

Todo 변화는 debounce 재예약을 호출한다. `MainTabView`와 `BackgroundTaskRegistrar`에도 재예약 호출이 있다. 백그라운드 실행 기회는 OS가 결정한다. 앱을 장기간 열지 않아도 모든 내용과 승격이 갱신된다는 zero-config 전달 보장은 검증되지 않았다. `permissionDenied` 상태는 존재하지만 원 설계의 동일한 홈 브리핑 카드 fallback을 이 변수만으로 보장하지 않는다.

## 알림 동작과 저장 준비

정책 확정 전에는 Snooze와 Skip Today를 숨긴다. 지원하는 Open과 Done 응답은 사용자·가족 범위가 있는 inbox를 거쳐 인증·가족 로드·Home 화면 준비를 기다린다. Open은 Home 탭에서 필터를 풀고 대상 Todo를 펼쳐 스크롤한다. Done은 기존 수행일 선택 시트를 열며, 날짜 저장 전에는 완료로 변경하지 않는다. 화면 전달 후 응답을 소비하고 같은 프로세스의 중복을 제거한다. inbox는 메모리 전용이므로 프로세스 종료를 넘는 전달·중복 제거는 보장하지 않는다.

Guide 생성으로 먼저 표시된 Todo는 authoritative revision이 확인될 때까지 변경 동작을 비활성화하고 저장 중 표시를 보여준다. 저장 준비가 안 된 Todo를 내구 의존 큐로 연결하지 않는다. 사용할 수 없는 Todo의 일정 시트는 사유를 표시하며 Cancel로 닫을 수 있다.

## 검증과 미확인 항목

현재 참조 테스트는 `TwoTrackReminderTests`, `AppLayerCoverageTests`, `GuideShiftNotificationTests`, `Integration/GuideShiftNotificationEmulatorTests`다. 테스트 파일의 존재나 helper 성공은 실제 OS 수신 증거가 아니다.

후속 실행 계획과 수정 전 기록은 [[plans/testing/fuzzy-date-verification]]에 남긴다. 승격 후 요청 연결은 [[plans/testing/promoted-notification-fix-verification]]에서 수정 후 통과를 확인했다. 저장·재시작, slot 포화와 실제 OS 전달은 별도의 검증 단계로 유지한다.
