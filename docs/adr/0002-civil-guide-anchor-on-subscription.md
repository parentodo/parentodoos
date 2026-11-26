# 0002. Guide anchor를 civil 날짜로 Guide 구독에 저장한다

- 상태: 승인(코드만). 선택지 1(구독에 civil anchor), A(Member `birth_civil_date`), 공유 fixture를 채택한다. 배포와 backfill 실행은 사용자 승인 전까지 하지 않는다. ADR 0001(포함 끝) 위에서 구현한다.
- 날짜: 2026-11-15
- 관련: fuzzy date thermo review F1, F12 (`~/fuzzy-date-thermo-review-2026-11-15.md`)
- 현재 규칙: [[policies/domain/schedule-shift-rules]] SR-013, SR-020~SR-026
- 갱신(2026-11-26): 이 결정은 구현됐다. 아래 「맥락」은 결정 당시(2026-11-15) 상태이며 고치지 않는다. 특히 "Member·구독·Todo 어디에도 남지 않는다"는 지금은 맞지 않는다. `d8d29196`(2026-11-16)부터 앱은 Guide를 추가할 때 구독 문서에 `anchor`를 쓴다(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuidesOperation+Feature.swift:243`, 타입 `Models/GuideAnchor.swift`). Member에는 `birth_civil_date`를 쓴다. 서버의 이동과 업그레이드는 구독 `anchor`를 읽는다(`functions/src/lifecycle-shift.js:94-98`, SR-026). 이 ADR을 대체하는 ADR은 없다(0003은 다른 주제다).

## 맥락

Guide Todo의 window는 anchor 날짜와 규칙으로 계산한다. 지금 anchor는 세 곳에서 서로 다르게 정해진다.

- **처음 만들 때(iOS).**
  - 기기 시간대로 계산한다.
  - 출생일 Guide는 picker가 돌려준 `Date`를 그대로 쓴다.
  - 입학일 Guide는 Guide의 `school_system`(미국 9/1, 일본 4/1, 한국 3/1)과 사용자가 고른 입학 연도 보정(`GuideDetailView.entryYearAdjust`)으로 정한다.
  - 이 anchor는 큐 작업 payload의 `anchor_date`에만 기록되고(`TodoRepositoryGuides.swift` at a4866e5a, line 253), Member·구독·Todo 어디에도 남지 않는다.
- **출생일 수정 후 재계산(서버, F1).**
  - `onMemberUpdated`가 `resolveMemberAnchorDate`(`functions/src/lifecycle-dates.js:111-124`)로 anchor를 다시 만든다.
  - `birth_date` Timestamp의 **UTC 날짜**를 쓰므로, 서울(UTC+9)에서는 하루 이르고 LA에서는 하루 늦다.
  - 입학일은 Guide와 무관하게 "출생 연도 + 7년, 3월 1일"(한국 기준)로 둔다.
  - 번들 163개 중 서울·LA 153개, UTC 100개 Todo의 window가 바뀐다.
- **이동 재계산(iOS·서버, F12).**
  - iOS `FamilyDataStoreScheduleAnchor.scheduleAnchorDate`와 서버 `chain-shift.js:177-191`가 같은 대체 규칙을 쓴다.
  - 그래서 미국 유치원 Todo를 하루 미루면 2031-01-01에서 2031-07-02로 간다.
  - 서울에서는 출생일 Todo를 하루 미뤄도 그대로다.

같은 Todo가 어디서 계산하느냐에 따라 다른 window가 된다. 원인은 두 가지다. anchor가 시간대 없는 instant로 저장된다. 입학일 anchor는 아예 저장되지 않는다.

## 선택지

### 입학일 anchor와 school system을 어디에 둘까

1. **Guide 구독 문서에 저장(권장).**
   - `guideSubscriptions/{guide_id}__{member_id}`에 `anchor: { kind, date: "YYYY-MM-DD", school_system?, entry_year?: Int }`를 둔다.
   - 구독은 Guide와 자녀 한 쌍마다 하나이므로, 미국 유치원과 일본 고등학교처럼 학제가 다른 Guide도 각자 anchor를 가진다.
   - 출생일이 바뀌면 서버가 구독마다 anchor를 다시 계산한다. 입학일 Guide는 새 출생 연도 + `school_system` 기준 연차 + 사용자 보정(저장된 `entry_year`와 기준 연도의 차이)으로 계산한다.
2. **Member 문서에 `school_entry_date` 하나를 저장.** 자녀당 하나라서 학제가 다른 Guide를 함께 구독하면 맞지 않는다.
3. **서버가 `guides` 문서의 `school_system`을 읽어 계산.** 구독 저장은 필요 없다. 하지만 사용자의 입학 연도 보정이 사라진다. 이건 지금도 사라지고 있다.

### 출생일을 어떻게 저장할까

- **A(권장).** Member에 `birth_civil_date: "YYYY-MM-DD"`를 추가한다. 기존 `birth_date` Timestamp는 호환을 위해 남기고, 앞으로는 선택한 날의 UTC 정오로 쓴다. 서버와 iOS 재계산은 civil 문자열만 읽는다.
- **B.** `birth_date`를 문자열로 바꾼다. 기존 클라이언트, Rules와 모든 읽기 경로가 한 번에 깨진다.

### 계산 구현

iOS와 서버의 규칙 계산(`ScheduleResolver`, `ScheduleShiftReplay`, `lifecycle-dates.js`)은 `weekOfMonth` 해석부터 다르다(F1c). 같은 (규칙, civil anchor) → window 표를 공유 fixture로 두고 양쪽 테스트가 모두 통과하게 한다. `weekOfMonth`의 의미는 iOS 생성 경로(그 주의 월요일)를 기준으로 맞춘다.

## 결정(제안)

입학일 anchor는 선택지 1, 출생일은 A를 택하고, 공유 fixture를 둔다. 재계산과 이동은 모두 구독의 civil anchor에서 시작한다.

Member 쪽 anchor는 civil 출생일(`birth_civil_date`) 하나뿐이고 `due_date`도 iOS처럼 이 값에서 정해지므로, `is_born`이나 Member `anchors` 목록이 바뀌어도 재계산하지 않는다. 재계산은 `birth_civil_date`가 바뀔 때만 한다.

## 영향과 구현 순서(승인 후)

1. 공유 fixture와 실패 테스트를 넣는다. 서버 재계산과 이동이 iOS 생성 window와 같은지 본다. 대상은 출생일(서울·LA 시간), 미국·일본 입학일, `weekOfMonth`다. `functions/test/lifecycle.test.js:313`의 한국식 기본값 기대는 바꾼다(커밋 메시지에 명시).
2. iOS:
   - Guide 구독 생성 시 `anchor`를 쓴다(`TodoRepositoryGuides`).
   - Member 생성·수정 시 `birth_civil_date`를 쓴다(`FamilyRepository`, `FamilyCreation`).
   - `scheduleAnchorDate`와 `ScheduleShiftReplay`는 구독 anchor를 읽는다.
   - View 파일은 바꾸지 않는다. `GuideDetailView`가 이미 넘기는 `anchorDate`와 입학 연도만 저장한다.
3. 서버: `resolveMemberAnchorDate`의 UTC 날짜와 한국식 기본값을 지우고 구독 anchor와 `birth_civil_date`를 읽는다. 대상은 재계산, `chain-shift.js`, Guide 업그레이드(`subscriptions.js`)다.
4. Rules: 구독 `anchor`와 Member `birth_civil_date` 필드를 허용·검증한다.
5. 서버의 날짜 target 정렬은 iOS 생성 경로를 따른다. base 당일을 포함해 그 뒤의 첫 일치일을 고른다(일·월 target, `weekOfMonth`). 이전 서버는 base 달의 해당 날짜로 바로 옮겨 base보다 앞설 수 있었다. 목적은 생성 경로와 같은 window이며, 번들 Guide 데이터는 바뀌지 않는다(공유 fixture 221행으로 확인).

## 저장 데이터 이전 계획(별도 승인 필요, 아직 실행하지 않음)

기존 데이터에는 civil 출생일도 입학일 anchor도 없다. 기존 Timestamp만으로는 civil 날짜를 정확히 알 수 없다. 만든 기기의 시간대가 저장되지 않았기 때문이다.

- **출생일 backfill.**
  - 앱이 다음 실행 때 자기 시간대로 `birth_date`의 civil 날짜를 계산해 `birth_civil_date`가 없는 Member에 쓴다. 처음 만든 기기와 시간대가 같으면 원래 선택한 날과 같다.
  - 서버는 `birth_civil_date`가 없으면 지금처럼 동작하되 재계산을 건너뛰고 경고 로그를 남긴다. 잘못 덮어쓰는 것보다 그대로 두는 편이 안전하다.
- **입학일 anchor backfill.**
  - 각 school-entry 구독에 대해, 그 구독의 미완료 Todo 하나의 `window_start`와 규칙으로 anchor를 역산한다. 역산 후 다시 계산한 window가 모든 Todo와 일치할 때만 `anchor`를 쓴다.
  - 일치하지 않으면 구독에 `anchor_backfill: "conflict"`를 남기고 재계산·이동 대상에서 뺀다. 사용자 확인 화면은 별도 결정이다.
- **anchor를 아직 모르는 Todo의 이동.** 구독에 `anchor`가 없거나 Member에 `birth_civil_date`가 없는 Guide Todo는 이동을 거부하지 않는다. 지금처럼 저장된 window를 요청한 만큼 옮기고 `relativeOffset`에 더한다. iOS와 서버가 같은 규칙을 쓰고, 공유 fixture `functions/test/fixtures/anchored-guide-shift.json`이 이를 고정한다. 이동을 거부하는 것은 `anchor_backfill: "conflict"` 구독뿐이다.
- **멱등성:** 필드가 있으면 건너뛴다. 실행 기록은 `migrations/{id}`에 남긴다.
- **순서:**
  1. Rules와 Functions를 배포한다. 새 필드를 허용하고, 필드가 없을 때는 재계산을 건너뛴다.
  2. 이 배포만으로도 F1의 잘못된 덮어쓰기가 멈춘다.
  3. iOS 빌드(backfill 포함)를 배포한다.
  4. dev에서 dry-run 결과(대상 수, conflict 수)를 확인한다.
  5. prod는 dev 검증 후 같은 순서로 진행한다.
- **되돌리기:** 새 필드는 추가만 하므로 Functions를 되돌리면 이전 동작으로 돌아간다. 이미 잘못 재계산된 window를 복구하는 것은 이 계획의 범위 밖이다. 출생일을 수정한 가족의 영향 조사가 필요하다.

## 미결정

- conflict 구독을 사용자에게 어떻게 보여 줄지(UI 변경이 필요할 수 있다)
- 이미 F1로 잘못 덮어쓴 window의 조사와 복구 여부
