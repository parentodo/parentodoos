# Fuzzy date 일정 계산

> 문서 분류: 현재 구현 참조. 기준 코드 `2cbe538`, 확인일 2026-11-07. 소스 관찰과 실행 검증을 구분한다.

## 날짜 대신 실행 가능한 기간을 저장한다

Parentodo의 일정 계산 결과는 `ResolvedWindow`다. `windowStart`와 `windowEnd`는 날짜 문자열이며, `precision`은 사용자가 선택한 시간 단위를 표현한다. `dueAt`은 day 정밀도에서만 채워진다. 기간을 단일 마감일로 바꾸지 않아 월·주·상중하순의 의도를 보존할 수 있다.

`ScheduleRule.swift`의 `Precision`은 `day`, `week`, `period`, `month`, `monthPortion`, `year`를 정의한다. 이 모델은 예측 AI가 아니라 입력과 달력 규칙으로 결과를 계산하는 결정론적 표현이다. 다만 오늘·이번 주 입력 helper는 내부에서 `Date()`를 읽으므로 같은 입력 인자만으로 결과가 고정되는 순수 함수라고 부르면 안 된다.

## 사용자 날짜 선택

선택 종류별 기간·정밀도, 주 시작(`firstWeekday`), 월 칩 범위는 [[policies/domain/schedule-shift-rules]] SR-030, SR-031, SR-032를 따른다. 월말은 다음 달 1일에서 하루를 빼서 계산한다. 날짜 직렬화의 로컬 시간대와 달력 차이는 경계 테스트 대상이다.

소스는 `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift`, `DateSelection+MonthResolution.swift`다.

## Custom Todo의 서버 window 계산

Custom Todo의 확정 window는 인증된 `resolveCustomTodoWindow` callable이 계산한다. iOS의 `DateSelection.resolve` 결과는 입력 화면의 미리보기이며, 저장 작업에는 선택 원본 `selection`, 로컬 civil date `today`("YYYY-MM-DD"), `Calendar.firstWeekday` 값(1=일요일, 2=월요일, ..., 7=토요일)이 함께 기록된다. 작업 큐가 배출될 때 클라이언트는 아직 유효한 서버 영수증이 있으면 이를 재사용하고, 없으면 resolver를 호출한다. 서버는 계산 결과를 `customTodoReceipts/{todoId}`에 기록하며, 새 클라이언트 경로의 Todo 문서는 클라이언트 트랜잭션이 이 영수증을 사용해 Firestore Rules 아래에서 쓴다. 영수증 유효기간은 7일이다.

현행 저장 흐름은 다음과 같다.

1. iOS가 custom Todo 작업을 내구 큐에 넣는다. 선택 정보와 함께 화면용 window도 기록하지만, 서버가 선택 원본을 검증해 최종 window를 정한다.
2. 작업 배출 시 미만료 영수증을 찾지 못하면 `resolveCustomTodoWindow`를 호출한다. 요청에는 `operationId`, 대상별 Todo ID/Member ID, `selection`, `today`, `firstWeekday`, 선택적 `dueAt`이 포함된다.
3. 서버는 활성 Parent와 대상 Member를 검증하고 window를 계산한 뒤, 행위자·대상·window·만료 시각을 묶은 영수증을 쓴다. 이 새 경로에서 resolver는 Todo 문서를 직접 쓰지 않는다.
4. 클라이언트 트랜잭션은 영수증과 일치하는 window로 Todo 문서를 Rules 아래에서 생성한다. 영수증이 없거나 만료되면 서버 재계산을 요청한다.

현재 클라이언트가 `selection` 없이 큐에 남은 예전 Custom Todo 생성 작업을 배출하면 `resolveCustomTodoWindow`는 `invalid_selection`으로 거부한다(`functions/test/custom-todos.test.js`). 이 오류는 재시도하지 않으므로 작업은 거부 상태가 되고 홈 오류 알림으로 보고되며, Todo는 만들어지지 않는다. 이런 작업은 `selection` 도입 이전(2026-11-06 이전)의 `dev/build` TestFlight 빌드에서만 생길 수 있다. 서버가 window를 소유한다는 계약을 지키기 위해 클라이언트 window로 selection을 추정하지 않는다.

`selection` 형식, 선택별 기간, 검증 규칙(`invalid_today`, `invalid_first_weekday`, `invalid_selection_window`, `dueAt`)은 [[policies/domain/schedule-shift-rules]] SR-030, SR-033, SR-034를 따른다.

소스는 `functions/src/lifecycle-selection.js`, `functions/src/custom-todos.js`, `functions/src/index-todos.js`, `functions/test/custom-todos.test.js`, iOS 배출 경로 `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift`, callable 계약 `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIClientRepository.swift`, payload 경로 `parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation+Persistence.swift`다. `DateSelection.resolve`는 입력 화면과 Siri 캡처의 미리보기에만 사용된다. 작업 큐 배출 경로는 이를 호출하지 않는다.

## Guide 규칙 계산

`ScheduleResolver.resolve`의 입력은 anchor 날짜, `ScheduleRule`, 추가 일수 이동량, 첫 요일이다. 알고리즘은 다음 순서로 계산한다.

1. 규칙이 지정한 달력을 만든다.
2. anchor에 `distance` 날짜 성분을 더한다.
3. `target`이 있으면 일치하는 날짜로 정렬한다.
4. `windowDuration`의 날짜 성분 또는 월 구간으로 양끝을 계산한다.
5. 추가 `deltaDays`를 양끝에 적용한다.
6. 기간과 정밀도를 `ResolvedWindow`로 반환한다.

duration과 precision, target 정렬, 월 덧셈의 말일 보정 규칙은 [[policies/domain/schedule-shift-rules]] SR-012, SR-013, SR-014를 따른다. 번들 규칙의 target·duration 형식은 SR-016, 지원 날짜 범위(1900–2100)는 SR-008을 따른다. 2026-11-22 결정으로 바뀐 점(`weekOfMonth`가 base 날이 든 주를 쓰는 것, 연·월 덧셈의 한 번 자르기)은 코드에 아직 반영되지 않았고, 각 규칙의 "코드 미반영"에 경로가 있다.

소스는 `ScheduleResolver.swift`, `ScheduleResolver+Resolution.swift`, `ScheduleRule.swift`다.

## 사용자 변경과 수행 기록

intent별 결과(`unchanged`·`relativeOffset`·`pinned`), `occurredOn`이 일정 계산의 입력이 아니라는 점, 표시용 window의 fallback은 [[policies/domain/schedule-shift-rules]] SR-093, SR-096을 따른다.

소스는 `DataModelSchedulePolicy.swift`, `ScheduleResolver.swift`, `ScheduleShiftService.swift`다.

## 사용자 가치와 보장 범위

사용자는 정하지 못한 날짜를 억지로 고르지 않고 자신이 아는 기간만 입력할 수 있다. 엔지니어는 기간과 정밀도를 공통 타입으로 받아 조회·표시·이동·알림에 연결할 수 있다. 이는 현행 데이터 구조에서 설명할 수 있는 강점이며, 전환율·유지율·의료 결과 개선을 측정했다는 주장은 아니다.

알림은 이 기간을 소비하는 별도 시스템이다. 기간 계산이 맞아도 알림 연결·권한·OS 예약이 실패할 수 있다. 현행 트랙 분류, 네 브리핑 범위, 승격 개별 예약과 남은 제약은 [[policies/domain/two-track-reminder-strategy]]에 기록한다. 원 설계의 1·2·3회 발송이나 영구 승격 보장은 현재 구현 보장으로 홍보하지 않는다.

## 검증 기준

`DateSelectionTests`, `ScheduleResolverTests`, `DataModelSchedulePolicyTests`, `ScheduleShiftServiceTests`가 기존 검증 자산이다. 후속 실행은 [[plans/testing/fuzzy-date-verification]]에 기록한다. 경계표와 유한 생성 검사는 실제 Swift 계산을 호출해야 하며, 검사한 연도·달력·시간대 범위만 보장한다. UI 캡처, mock 요청, 실제 기기 전달은 서로 다른 증거다.
