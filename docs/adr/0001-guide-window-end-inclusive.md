# 0001. Guide `window_end`를 포함 끝(inclusive)으로 통일한다

- 상태: 승인(코드만). 배포와 저장 데이터 이전은 사용자 승인 전까지 실행하지 않는다.
- 날짜: 2026-11-15
- 관련: fuzzy date thermo review F7, F3 (`~/fuzzy-date-thermo-review-2026-11-15.md`)
- 현재 규칙: [[policies/domain/schedule-shift-rules]] SR-010, SR-027, SR-042, SR-064

## 맥락

`window_end`의 의미가 코드 안에서 둘로 갈린다.

- **배타 끝으로 계산하는 곳.** Guide 규칙의 `window_duration`이 날짜 성분(`{day: 7}`, `{month: 1}` 등)이면 끝을 `start + duration`으로 만든다. iOS `ScheduleResolver+Resolution.swift:67`, 서버 `functions/src/lifecycle-dates.js:91`, iOS 이동 재계산 `ScheduleShiftReplay.swift:22`이 그렇다. 그래서 `{day: 7}`인 "1주" Todo는 8일(2027-03-01..03-08)이 되고, `{month: 1}`인 "3월" Todo는 2027-03-01..04-01이 된다.
- **배타 끝을 전제로 표시하는 곳.** `WindowDisplayFormatter.deriveMonthPattern`은 끝이 다음 달 1일이면 "한 달 전체"로 읽는다. `derivePeriodPattern`은 `end − start`를 기간 길이로 쓰기 때문에 2025-04-01..04-15를 "2주"로 보여 준다.
- **포함 끝으로 읽는 곳.**
  - 기한 지남 판정: `OverduePendingTodoQuery.swift:13`의 `windowEnd < today`
  - Briefing 겹침: `BriefingScheduler.rangesOverlap`
  - 자동 승격: `PromotionEngine`, F3의 원인
  - 승격 알림의 마지막 발화: `PromotedTodoScheduler.fireDate`가 `windowEnd` 다음 날 09:00을 상한으로 둔다([[policies/domain/promoted-individual-reminders]]). 끝이 배타면 이 상한이 window 밖으로 하루 더 밀린다.
- **이미 포함 끝인 window.**
  - 사용자 Custom Todo(`DateSelection`, 서버 `lifecycle-selection.js`): 이번 주는 7일, 월 전체는 1일..말일
  - Guide의 월 구간(`"early"`는 10일까지, `"mid"`는 20일까지, `"late"`는 말일까지)
  - `data-model-decisions.md` §5는 `week`를 "정확히 7일"로 정의한다.

번들 Guide 163개 항목의 `window_duration`은 날짜 성분 127개, 월 구간 19개, 없음(하루) 17개다. 날짜 성분 127개만 배타 끝을 만든다.

결과는 이렇다.

- "3월" Todo가 4월 1일에도 진행 중으로 보이고 4월 2일에야 기한 지남이 된다.
- 승격 알림이 4월 2일 09:00에 울릴 수 있다.
- 21개 `calendarMonthAnchor` 항목의 마지막 주 자동 승격이 생일 1–22일에는 일어나지 않는다(F3).
- `functions/test/lifecycle.test.js:300-310`은 8일짜리 "week"(2026-05-28..06-04)를 고정하고 있다.

## 선택지

1. **포함 끝으로 통일(권장).** 날짜 성분 duration의 끝을 `start + duration − 1일`로 계산한다. 월 덧셈은 말일에서 잘리므로 시작일이 달라도 끝이 같을 수 있다. `{month: 1}`이면 2027-01-28·29·30·31 시작이 모두 2027-02-27에서 끝나고, 윤년인 2028년에는 01-29·30·31 시작이 모두 2028-02-28에서 끝난다. 끝은 2월 말일이 아니라 `2월의 같은 날 − 1일`이다. 표시 계산은 포함 끝 기준으로 바꾼다. 소비자 쪽(기한 지남, Briefing, 승격, 알림)은 그대로 둔다.
2. **Guide만 배타 끝 유지.** 소비자마다 `guide_id` 유무로 끝 의미를 갈라 읽는다. 한 필드에 두 의미가 남고, 모든 소비자가 분기를 알아야 한다.
3. **배타 끝으로 통일.** Custom Todo 계산(iOS, 서버), Rules, 기한 지남, Briefing, 승격, 알림, 표시를 모두 바꾸고 Custom Todo 저장 데이터도 옮긴다. 바뀌는 곳이 가장 많다.

## 결정(제안)

선택지 1을 택한다. 이미 포함 끝인 쪽(Custom Todo, 월 구간 Guide, 모든 소비자)이 다수이고, 바꿔야 하는 계산 지점은 세 곳(iOS resolver, 서버 `resolveWindow`, iOS 이동 재계산)과 표시 두 함수뿐이다.

## 영향과 구현 순서(승인 후)

1. 실패 테스트를 먼저 넣는다. iOS `ScheduleResolver`, 서버 `resolveWindow`, `ScheduleShiftReplay`가 `{day: 7}`이면 7일, `{month: 1}`이면 말일에서 끝나는지 확인한다. `WindowDisplayFormatter`가 포함 끝 window를 "2주", "3월"로 표시하는지도 확인한다.
2. iOS·서버 계산을 바꾸고, `lifecycle.test.js:300-310`의 8일 기대값을 7일로 고친다(커밋 메시지에 명시).
3. `WindowDisplayFormatter.derivePeriodPattern`은 `end − start + 1`로 길이를 세고, `deriveMonthPattern`의 "다음 달 1일" 예외는 지운다.
4. F3: `PromotionEngine`의 대상 월을 `windowStart`의 달로 계산한다. 포함 끝이 되면 `windowEnd`의 달과 같아지지만, 시작 달 기준이 어느 끝 의미에서도 맞다.
5. 달력 단위 이동(`{month: 1}` 등)은 포함 끝을 그대로 옮기지 않는다. 끝 다음 날을 옮긴 뒤 하루를 뺀다. 그렇지 않으면 2월 전체 window를 한 달 미룰 때 3월 28일에서 끝난다. iOS(단독·연쇄 이동, 표시 재계산)와 서버(`resolveWindow`의 delta, 연쇄 이동)에 모두 적용한다. 연쇄 이동에서 `pinned` Todo의 `shift_intent.end`도 같은 규칙으로 옮긴다. 그래야 `window_end`와 어긋나지 않는다(양쪽 공통 벡터: `functions/test/fixtures/pinned-chain-shift.json`).

## 저장 데이터 이전 계획(별도 승인 필요, 아직 실행하지 않음)

이미 저장된 Guide Todo의 `window_end`는 배타 끝이다. 계산만 바꾸면 기존 Todo와 새 Todo가 섞인다.

- **대상:** `family/{familyId}/todos/{todoId}` 중 `guide_id`가 있고, `schedule_rule.window_duration`이 날짜 성분이며, 전체 길이가 0보다 긴 문서. 월 구간과 하루짜리, Custom Todo는 대상이 아니다.
- **상태 범위:** 완료·삭제·보관 Todo도 끝 의미를 맞추기 위해 포함한다. 화면에 다시 보일 수 있다.
- **변경:** `window_end`를 새 계산의 포함 끝으로 바꾼다(civil 날짜 문자열). `relativeOffset`은 끝을 따로 저장하지 않으므로 그대로 둔다. `pinned` Todo는 쓰지 않는다(아래 판별 참고).
- **판별(표식 없음):** 새 필드를 쓰지 않는다. 표식을 쓰면 `resolveWindow`를 쓰는 서버 경로 네 곳이 모두 표식을 남겨야 하고 Rules `hasOnlyTodoFields`도 바꿔야 한다. 하나라도 빠지면 이전 스크립트가 같은 문서를 두 번 당긴다. 판별은 `shift_intent`에 따라 다르다.
  - **이동 없음**(`shift_intent`가 없거나 `none`, 또는 모든 성분이 0인 `relativeOffset`): 내용으로 판별한다. `window_end == window_start + duration`이면 배타 끝, 그보다 하루 이르면 포함 끝이다. 길이가 0보다 긴 window에서 둘은 겹치지 않는다.
  - **`relativeOffset` 이동:** 내용 판별은 쓸 수 없다. 이동이 시작일을 길이가 다른 달로 옮기면 `start + duration`이 옛 끝과 달라진다. 예를 들어 `{distance: {month: 2}, window_duration: {month: 1}}`, 생일 2026-01-30, `{day: 1}` 이동이면 새 window 2026-03-31..04-30이 내용 판별로는 배타 끝으로 읽혀 04-29로 한 번 더 당겨진다. 그래서 구성원 anchor(`anchor_ref`, `resolveMemberAnchorDate`)와 규칙, offset으로 window를 옛 계산(800c134의 `resolveWindow`)과 새 계산으로 다시 구한다. 저장된 시작이 다시 구한 시작과 같고, 끝이 새 끝과 같으면 포함 끝, 옛 끝과 같으면 배타 끝이다. anchor를 찾지 못하거나 어느 쪽과도 맞지 않으면 건드리지 않고 보고만 한다.
  - **`pinned`:** anchor로 다시 구할 공식이 없으므로 쓰지 않고 `pinned` 수와 표본만 보고한다. 옛 배타 끝을 가진 `pinned` Guide Todo는 수동으로 처리한다.
  - 번들 Guide 163개 규칙 × 2024-01-01..2027-12-31 anchor × offset 8종(1,905,144행)에서 옛 window는 모두 배타 끝으로, 새 window는 모두 포함 끝으로 판별됐다(오판 0, 미일치 0). iOS와 서버의 기존 계산 차이(target 정렬, 2월 29일 anchor) 때문에 iOS가 쓴 이동 window 일부는 미일치로 남을 수 있다. 적용 전 dry-run의 `unmatched` 수를 확인한다.
- **멱등성:** 판별이 쓰는 값은 새 계산의 결과와 같으므로, 한 번 바뀐 문서와 새 계산(anchor 재계산, Guide 업그레이드, 연쇄 이동)이 쓴 문서는 다음 실행에서 포함 끝으로 판별되어 쓰지 않는다. 문서마다 `currentDocument.updateTime` 전제 조건을 건다. 그 사이 바뀌었거나 지워진 문서(HTTP 412, `FAILED_PRECONDITION`, 404)는 건너뛰고 보고한 뒤 계속 진행한다.
- **실행 기록:** `--apply` 실행마다 `migrations/adr-0001-inclusive-window-end/runs/{runId}`를 새로 만든다(이전 실행 기록을 덮어쓰지 않는다). `ran_at`, `database`, 분류 수, 건너뛴 경로, 오류를 남긴다. 실제로 쓴 문서는 `runs/{runId}/writes/{NNNN}`에 400건씩 나눠 경로, 이전 `window_end`, 새 `window_end`를 기록한다. 중간에 실패해도 기록은 남긴다.
- **도구:** `scripts/tools/migrate-inclusive-window-end.js`. 기본은 dry-run(분류 수와 표본만 출력, 아무것도 쓰지 않는다), `--apply`일 때만 쓴다.
- **순서:**
  1. Functions 배포(새 계산과 `onTodoCreated` 정규화). Rules 변경은 없다.
  2. 이전 스크립트를 dev Firestore에서 dry-run해 대상 수와 표본 diff를 확인한다.
  3. dev에서 실행한다.
  4. iOS 빌드를 배포한다. 새 표시 계산은 저장된 배타 끝을 잘못 읽으므로(3월 전체 window 03-01..04-01이 "3월~4월"로 보인다), 이 빌드는 이전이 끝난 뒤에만 배포한다.
  5. prod는 dev 검증 후 같은 순서로 진행한다.
- **과도기:** 구형 iOS는 계속 배타 끝으로 Guide Todo를 만든다. Rules로 거절하지 않고, `onTodoCreated` 트리거(`functions/src/guide-window-end.js`)가 이동 없는 window의 내용 판별로 배타 끝을 하루 당긴다. 생성 경로는 모두 이동 없이 쓴다. 트리거는 생성 스냅샷의 `updateTime`을 전제 조건으로 걸고 쓴다. 그 사이 다른 쓰기가 있어 전제 조건이 실패하면 문서를 다시 읽는다. window(`window_start`, `window_end`)가 생성 때와 같고 여전히 배타 끝이면, 상태가 바뀌었더라도(완료 등) 끝을 하루 당기고 그 쓰기 시각은 다시 읽은 시각(`readTime`)으로 둔다. 사용자가 window를 옮기거나 고정했으면 건드리지 않는다(F15, 소유자 결정 2026-11-23, `normalizeCreatedGuideTodo`, `functions/test/guide-window-end.test.js`의 "F15" 네 개). 구형 클라이언트도 계속 동작한다. 구형 iOS는 자기 화면에서는 계속 배타 끝으로 다시 계산해 보여 준다.
- **되돌리기:** 내용 판별을 반대로 적용하지 않는다. 실행 기록의 `writes`에 있는 문서만, 현재 `window_end`가 기록된 새 값과 같을 때 이전 값으로 되돌린다. 이 경우 Functions도 이전 버전으로 함께 되돌린다.
