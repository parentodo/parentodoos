# Fuzzy date 일정 계산

> 문서 분류: 현재 구현 참조. 기준 코드 `2cbe538`, 확인일 2026-11-07. 소스 관찰과 실행 검증을 구분한다.

## 날짜 대신 실행 가능한 기간을 저장한다

Parentodo의 일정 계산 결과는 `ResolvedWindow`다. `windowStart`와 `windowEnd`는 날짜 문자열이며, `precision`은 사용자가 선택한 시간 단위를 표현한다. `dueAt`은 day 정밀도에서만 채워진다. 기간을 단일 마감일로 바꾸지 않아 월·주·상중하순의 의도를 보존할 수 있다.

`ScheduleRule.swift`의 `Precision`은 `day`, `week`, `period`, `month`, `monthPortion`, `year`를 정의한다. 이 모델은 예측 AI가 아니라 입력과 달력 규칙으로 결과를 계산하는 결정론적 표현이다. 다만 오늘·이번 주 입력 helper는 내부에서 `Date()`를 읽으므로 같은 입력 인자만으로 결과가 고정되는 순수 함수라고 부르면 안 된다.

## 사용자 날짜 선택

`DateSelection.resolve`는 Today, Tomorrow, This Week, Next Week 또는 특정 연월과 월 구간 선택을 받는다.

| 선택 | 계산되는 기간 | 정밀도 |
|---|---|---|
| 특정 날짜 | 해당 날짜부터 같은 날짜 | day |
| 이번 주·다음 주 | 달력의 주 시작부터 6일 뒤 | week |
| 월 전체 | 1일부터 실제 월말 | month |
| 상순 | 1~10일 | monthPortion |
| 중순 | 11~20일 | monthPortion |
| 하순 | 21일부터 실제 월말 | monthPortion |

특정 날짜 선택에 날짜 값이 없으면 월 전체로 처리된다. 월말은 다음 달 1일에서 하루를 빼서 계산한다. 월 칩은 기본적으로 현재 달부터 11개월 뒤까지 생성하며, Guide의 최대 `windowEnd`가 있으면 그 달을 끝으로 사용한다.

사용자 주 선택은 전달된 달력의 주 규칙을 사용한다. 브리핑은 월요일·일요일을 별도로 지정하므로 두 경로의 주 시작이 언제나 같다고 가정하지 않는다. 날짜 직렬화의 로컬 시간대와 달력 차이는 경계 테스트 대상이다.

소스는 `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift`, `DateSelection+MonthResolution.swift`다.

## Custom Todo의 서버 window 계산 (Lane A)

Custom Todo 생성은 이제 서버가 window를 계산한다. `createCustomTodos` payload는 `selection`, `today`, `firstWeekday`를 받는다. `selection`은 `{ kind: today | tomorrow | thisWeek | nextWeek | month, year?, month?, portion?: all | early | mid | late | date, day? }`다. `today`는 클라이언트의 로컬 civil date 문자열("YYYY-MM-DD")이고, `firstWeekday`는 `Calendar.firstWeekday` 값이다(1=일요일, 2=월요일, ..., 7=토요일). 서버는 이 입력으로 `window_start`, `window_end`, `precision`을 도출한다.

| selection | 계산되는 기간 | precision |
|---|---|---|
| today | 같은 날 | day |
| tomorrow | +1일 | day |
| thisWeek | 주 시작부터 +6일 | week |
| nextWeek | +7일부터 +13일 | week |
| month all | 1일부터 월말 | month |
| month early | 1~10일 | monthPortion |
| month mid | 11~20일 | monthPortion |
| month late | 21일부터 월말 | monthPortion |
| month date | 해당 날짜 | day |

검증 규칙은 다음과 같다.

- `today`는 서버 UTC 날짜 기준 ±2일 이내의 strict civil date여야 한다. 아니면 `invalid_today`를 반환한다.
- `firstWeekday`가 1~7 범위의 정수가 아니면 `invalid_first_weekday`를 반환한다.
- `selection`과 `windowStart`/`windowEnd`/`precision`을 함께 보내면 값이 일치해야 한다. 아니면 `invalid_selection_window`를 반환한다.
- `dueAt`은 day 정밀도에서만 허용된다.

`windowStart`/`windowEnd`만 보내는 예전 payload는 deprecated 경로로 이번 라운드에서 계속 동작하며, 신규 클라이언트는 `selection`을 보낸다. 이 경로는 다음 라운드에서 제거 예정이다. 제거 시점과 방식은 계획 표시일 뿐 현재 구현 보장이 아니다.

소스는 `functions/src/lifecycle-selection.js`, `functions/src/custom-todos.js`, `functions/test/lifecycle-selection.test.js`, iOS payload 경로 `parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation+Persistence.swift`다. `DateSelection.resolve`는 이제 미리보기와 legacy queued payload 디코딩에만 쓰인다.

## Guide 규칙 계산

`ScheduleResolver.resolve`의 입력은 anchor 날짜, `ScheduleRule`, 추가 일수 이동량, 첫 요일이다. 알고리즘은 다음 순서로 계산한다.

1. 규칙이 지정한 달력을 만든다.
2. anchor에 `distance` 날짜 성분을 더한다.
3. `target`이 있으면 일치하는 날짜로 정렬한다.
4. `windowDuration`의 날짜 성분 또는 월 구간으로 양끝을 계산한다.
5. 추가 `deltaDays`를 양끝에 적용한다.
6. 기간과 정밀도를 `ResolvedWindow`로 반환한다.

이 구조는 생일·출산예정일·학교 입학 같은 기준일과 상대 기간을 같은 표현으로 다룬다. 달력의 월 더하기는 말일 보정을 포함할 수 있으므로, 한 달 더하고 한 달 빼면 반드시 원래 날짜가 된다는 역함수 성질은 계약이 아니다.

소스는 `ScheduleResolver.swift`, `ScheduleResolver+Resolution.swift`, `ScheduleRule.swift`다.

## 사용자 변경과 수행 기록

`resolveWindow(todo:anchor:)`는 규칙과 anchor가 있으면 일정을 다시 계산하고 `ShiftIntent`를 적용한다.

- `unchanged`는 계산 결과를 유지한다.
- `relativeOffset`은 계산 결과의 양끝을 상대적으로 이동한다.
- `pinned`는 유효한 사용자 지정 날짜와 정밀도를 유지한다.

`occurredOn`은 수행 이력이며 일정 계산의 입력이 아니다. 수행일을 바꿨다고 이후 계획이 자동으로 밀리지 않는다. 연쇄 이동은 `ScheduleShiftService`의 구독·Member·상태·선택 범위를 따르는 별도 동작이다. 최소 간격 경고와 실제 쓰기 허용 여부는 최신 데이터 계약을 따른다.

규칙이나 anchor가 없으면 canonical 캐시 기간으로 복구하면서 진단을 반환한다. 캐시도 손상됐으면 `1970-01-01`과 `malformedCachedWindow` 진단을 반환한다. 이 fallback은 정상적인 일정이나 정확한 예측이 아니라 오류 상태를 표현하는 복구 수단이다.

소스는 `DataModelSchedulePolicy.swift`, `ScheduleResolver.swift`, `ScheduleShiftService.swift`다. 상세 계약은 [[policies/domain/data-model-round5-review-summary]]와 [[policies/domain/data-model-round5-user-scenarios]]를 참조한다.

## 사용자 가치와 보장 범위

사용자는 정하지 못한 날짜를 억지로 고르지 않고 자신이 아는 기간만 입력할 수 있다. 엔지니어는 기간과 정밀도를 공통 타입으로 받아 조회·표시·이동·알림에 연결할 수 있다. 이는 현행 데이터 구조에서 설명할 수 있는 강점이며, 전환율·유지율·의료 결과 개선을 측정했다는 주장은 아니다.

알림은 이 기간을 소비하는 별도 시스템이다. 기간 계산이 맞아도 알림 연결·권한·OS 예약이 실패할 수 있다. 현행 트랙 분류, 네 브리핑 범위, 승격 개별 예약과 남은 제약은 [[policies/domain/two-track-reminder-strategy]]에 기록한다. 원 설계의 1·2·3회 발송이나 영구 승격 보장은 현재 구현 보장으로 홍보하지 않는다.

## 검증 기준

`DateSelectionTests`, `ScheduleResolverTests`, `DataModelSchedulePolicyTests`, `ScheduleShiftServiceTests`가 기존 검증 자산이다. 후속 실행은 [[plans/testing/fuzzy-date-verification]]에 기록한다. 경계표와 유한 생성 검사는 실제 Swift 계산을 호출해야 하며, 검사한 연도·달력·시간대 범위만 보장한다. UI 캡처, mock 요청, 실제 기기 전달은 서로 다른 증거다.
