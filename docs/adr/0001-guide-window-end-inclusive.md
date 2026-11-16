# 0001. Guide `window_end`를 포함 끝(inclusive)으로 통일한다

- 상태: 승인(코드만). 배포와 저장 데이터 이전은 사용자 승인 전까지 실행하지 않는다.
- 날짜: 2026-11-15
- 관련: fuzzy date thermo review F7, F3 (`~/fuzzy-date-thermo-review-2026-11-15.md`)

## 맥락

`window_end`의 의미가 코드 안에서 둘로 갈린다.

- **배타 끝으로 계산하는 곳.** Guide 규칙의 `window_duration`이 날짜 성분(`{day: 7}`, `{month: 1}` 등)이면 끝을 `start + duration`으로 만든다. iOS `ScheduleResolver+Resolution.swift:67`, 서버 `functions/src/lifecycle-dates.js:91`, iOS 이동 재계산 `ScheduleShiftReplay.swift:22`이 그렇다. 그래서 `{day: 7}`인 "1주" Todo는 8일(2027-03-01..03-08)이 되고, `{month: 1}`인 "3월" Todo는 2027-03-01..04-01이 된다.
- **배타 끝을 전제로 표시하는 곳.** `WindowDisplayFormatter.deriveMonthPattern`은 끝이 다음 달 1일이면 "한 달 전체"로 읽는다. `derivePeriodPattern`은 `end − start`를 기간 길이로 쓰기 때문에 2025-04-01..04-15를 "2주"로 보여 준다.
- **포함 끝으로 읽는 곳.**
  - 기한 지남 판정: `OverduePendingTodoQuery.swift:13`의 `windowEnd < today`
  - Briefing 겹침: `BriefingScheduler.rangesOverlap`
  - 자동 승격: `PromotionEngine`, F3의 원인
  - 승격 알림의 마지막 발화: `PromotedTodoScheduler.swift:47-58`의 `windowEnd` 당일 09:00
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

1. **포함 끝으로 통일(권장).** 날짜 성분 duration의 끝을 `start + duration − 1일`로 계산한다. 표시 계산은 포함 끝 기준으로 바꾼다. 소비자 쪽(기한 지남, Briefing, 승격, 알림)은 그대로 둔다.
2. **Guide만 배타 끝 유지.** 소비자마다 `guide_id` 유무로 끝 의미를 갈라 읽는다. 한 필드에 두 의미가 남고, 모든 소비자가 분기를 알아야 한다.
3. **배타 끝으로 통일.** Custom Todo 계산(iOS, 서버), Rules, 기한 지남, Briefing, 승격, 알림, 표시를 모두 바꾸고 Custom Todo 저장 데이터도 옮긴다. 바뀌는 곳이 가장 많다.

## 결정(제안)

선택지 1을 택한다. 이미 포함 끝인 쪽(Custom Todo, 월 구간 Guide, 모든 소비자)이 다수이고, 바꿔야 하는 계산 지점은 세 곳(iOS resolver, 서버 `resolveWindow`, iOS 이동 재계산)과 표시 두 함수뿐이다.

## 영향과 구현 순서(승인 후)

1. 실패 테스트를 먼저 넣는다. iOS `ScheduleResolver`, 서버 `resolveWindow`, `ScheduleShiftReplay`가 `{day: 7}`이면 7일, `{month: 1}`이면 말일에서 끝나는지 확인한다. `WindowDisplayFormatter`가 포함 끝 window를 "2주", "3월"로 표시하는지도 확인한다.
2. iOS·서버 계산을 바꾸고, `lifecycle.test.js:300-310`의 8일 기대값을 7일로 고친다(커밋 메시지에 명시).
3. `WindowDisplayFormatter.derivePeriodPattern`은 `end − start + 1`로 길이를 세고, `deriveMonthPattern`의 "다음 달 1일" 예외는 지운다.
4. F3: `PromotionEngine`의 대상 월을 `windowStart`의 달로 계산한다. 포함 끝이 되면 `windowEnd`의 달과 같아지지만, 시작 달 기준이 어느 끝 의미에서도 맞다.

## 저장 데이터 이전 계획(별도 승인 필요, 아직 실행하지 않음)

이미 저장된 Guide Todo의 `window_end`는 배타 끝이다. 계산만 바꾸면 기존 Todo와 새 Todo가 섞인다.

- **대상:** `family/{familyId}/todos/{todoId}` 중 `guide_id`가 있고, `schedule_rule.window_duration`이 날짜 성분이며, 전체 길이가 0보다 긴 문서. 월 구간과 하루짜리, Custom Todo는 대상이 아니다.
- **상태 범위:** 완료·삭제·보관 Todo도 끝 의미를 맞추기 위해 포함한다. 화면에 다시 보일 수 있다.
- **변경:** `window_end ← window_end − 1일`(civil 날짜 문자열). `pinned` `shift_intent`의 `end`도 같은 규칙으로 1일 당긴다. `relativeOffset`은 끝을 따로 저장하지 않으므로 그대로 둔다.
- **멱등성:** 문서에 `window_end_semantics: "inclusive"` 표식을 같은 트랜잭션에서 쓰고, 표식이 있으면 건너뛴다. 실행 전체 기록은 `migrations/{id}` 문서에 남긴다.
- **순서:**
  1. 서버(Functions·Rules) 배포. Rules에서 새 표식 필드를 허용한다.
  2. 이전 스크립트를 dev Firestore에서 dry-run해 대상 수와 표본 diff를 확인한다.
  3. dev에서 실행한다.
  4. iOS 빌드를 배포한다.
  5. prod는 dev 검증 후 같은 순서로 진행한다.
- **과도기:** 구형 iOS는 계속 배타 끝으로 Guide Todo를 만든다. Rules로 거절하지 않고, 서버가 Guide Todo 생성 시 규칙으로 window를 다시 계산해 포함 끝으로 정규화한다. 구형 클라이언트도 계속 동작한다.
- **되돌리기:** 표식이 있는 문서만 `window_end + 1일`로 복원하고 표식을 지운다.
