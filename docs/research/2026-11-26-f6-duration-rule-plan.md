# F-6 duration 규칙 수정 계획 (2026-11-26)
<!-- cites-at: ad0508e4e45f201f8d077997591544caf0aaa4d9 -->

상태: 조사·계획. 코드 변경 없음, 실행한 시험 없음. 기준 `lead/dev-build` (`ad0508e4`). 줄 번호는 모두 이 커밋 기준이다.
범위: anchor를 아는 Guide Todo가 **duration이 있는 규칙**으로 월·연 이동, 복원, 재계산될 때의 window 끝(F-6, CR-022·CR-043). duration이 없는 규칙의 iOS 문제는 `fix/ios-custom-month-shift`가 고치므로 여기서 다루지 않는다.
읽은 출처: [[policies/domain/schedule-shift-rules]] SR-023(기준 커밋 :241-243), 달력 oracle 브랜치 `origin/formal/calendar-oracle` (`7435bedf`, 아직 dev/build에 들어오지 않음)의 같은 문서 SR-023(:244-247), `scripts/tools/calendar-oracle/RULES.md` at 7435bedf, lines 29-30, `scripts/tools/calendar-oracle/rules.py` at 7435bedf, lines 267-278 (`anchored_window`), 두 ledger JSON.

## 0. 요약

- 결함: 서버 `resolveWindow`와 iOS `ScheduleShiftReplay.window`는 offset이 있으면 끝을 "(baseline 끝 + 1일) + offset - 1일"로 구한다. 결정(G36)은 "새 시작 + 규칙 duration의 포함 끝"이다. 월·연 offset이 길이가 다른 달을 지나면 일수가 달라진다.
- 일·주 offset은 이미 결정과 같다(소유자 2026-11-25, golden G47). 그래서 고칠 곳은 offset의 **연·월 성분**뿐이다.
- 신규 Guide 생성(offset 0)은 영향이 없다. 영향은 offset을 다시 적용하는 네 경로다: 이동 replay, 복원 재계산, 출생일 재계산, Guide 업그레이드.
- 서버가 이동을 계산하므로 옛 앱은 이동에서 안전하다. **옛 앱의 복원은 클라이언트 트랜잭션이 끝을 직접 쓰므로 옛 공식이 계속 쓰인다**(Rules는 값을 검사하지 않는다). 오너 질문 Q2.
- 저장된 window는 바꾸지 않는다(이주 없음). 다음에 재계산될 때만 새 끝이 된다.

## 1. 코드 위치와 호출 경로

### 1.1 서버 (`functions/src`)

| 위치 | 하는 일 | F-6에 걸리는가 |
|------|---------|---------------|
| `lifecycle-dates.js:111-144` `resolveWindow` | anchor + 규칙 + offset → window. duration이 객체면 `pastEnd = base + duration`을 offset만큼 옮기고 끝 = `pastEnd - 1일`(:131-137) | **결함 본체**. 월 구간(:121-132)은 SR-043대로 맞다 |
| `lifecycle-dates.js:249-264` `addCalendarComponents` | 연·월을 한 번에 더해 한 번만 clamp(SR-014)하고, 주·일을 더한다 | 맞다. 고칠 때 그대로 쓴다 |
| `lifecycle-dates.js:106-109` `shiftInclusiveEnd` | 저장 window 경로의 끝(SR-042) | 결정상 저장 경로 규칙이다. 바꾸지 않는다 |
| `lifecycle-shift.js:77-83` `replayGuideWindow` | 이동 replay(SR-023), pinned bridge 기준선 | 걸린다(월·연 이동) |
| `lifecycle-shift.js:261-275` (`commitChainShift` → `planChainShiftCommit` 안) | soloRelative·chain 이동의 replay | 위 호출로 걸린다 |
| `restore-window.js:25-32` `restoredGuideWindow` | 서버 복원(구성원 복원 cascade 등) 재계산(SR-095) | 걸린다(저장 offset에 월·연이 있으면) |
| `lifecycle.js:60` (`planMemberAnchorRecalculation`) | 출생일 변경 재계산(SR-024) | 걸린다 |
| `lifecycle.js:154` | Guide 업그레이드 재계획(SR-026) | 걸린다 |
| `subscriptions.js:32` `canonicalGuideTodo` | 구독 시 Guide Todo 생성(offset 0) | 안 걸린다 |
| `guide-window-end.js:16-31` `legacyComponentWindowEnd`, `anchoredEnds` | 배타 끝 분류(SR-027). 이동된 window는 옛 공식(배타)과 `resolveWindow`(포함)로 다시 구해 비교한다 | **간접**. `resolveWindow`가 바뀌면 옛 공식으로 저장된 이동 window가 어느 쪽과도 같지 않게 된다(4.4) |

### 1.2 iOS (`parentodo-ios/Parentodo/Sources`)

| 위치 | 하는 일 | F-6에 걸리는가 |
|------|---------|---------------|
| `Models/ScheduleShiftReplay.swift:39-75` `window(anchor:rule:offset:)` | 서버 `resolveWindow`의 UTC 복제. 끝은 :67의 `applyingAsSingleTodoOffset(toWindowEnd:shiftedStart:)` | **결함 본체**(서버와 같은 공식) |
| `Models/DataModelSchedulePolicy.swift:180-189` `applyingAsSingleTodoOffset(toWindowEnd:)` | "(끝+1)+offset-1, 시작 아래로는 시작"(SR-042) | 저장 경로에서는 맞다. replay에서 쓰는 것이 결함이다 |
| `Models/DataModelSchedulePolicy.swift:172-187` `applyingAsSingleTodoOffset(to:)` | 시작 = 연은 Foundation, 월은 `addingMonthsClampingDay`(:209), 일·주는 Foundation (calendar-oracle 7435bedf의 93ec4f6b가 바꿈: 월을 1일에서 옮기고 일을 직접 자른다. 연과 월은 여전히 따로 더한다) | 별도 결함 F-1(CS3, 연과 월을 따로 clamp)은 남는다: 2028-02-29 + {1년, 1개월} = 2029-03-28(규칙은 03-29). F-6과 함께 고치면 ledger 그룹 `anchored-end+f1-clamp`가 한 번에 빠진다 |
| `Models/DataModelSchedulePolicy.swift:217-234` `applyShiftWindow` → :272-279 `shiftWindowFromAnchor` | 이동 미리보기·낙관적 반영(`ScheduleShiftService.swift:133`, :211) | 걸린다. 서버 값이 리스너로 덮어쓴다 |
| `Models/ScheduleShiftReplay.swift:82-94` `restoredWindow` | 복원 재계산(Q-07) | 걸린다 |
| `Repositories/TodoRestoreWindow.swift:26-41` `fields` → `TodoRepositoryClientLifecycle.swift:220` | **복원 트랜잭션이 이 끝을 문서에 직접 쓴다**. Rules `restoredWindowRecompute`(`firestore.rules:489-497`)는 형식과 순서만 본다 | 걸린다. 옛 앱도 계속 쓴다(3절) |
| `Models/TodoStatusTransitionServiceTransitionFactory.swift:58`, :135 | 복원의 낙관적 전이 | 걸린다 |
| `Repositories/TodoRepositoryGuides.swift:230`, `Views/Contents/GuideDetailView.swift:90`, `Models/GuideCreationItems.swift:30` | Guide 생성·미리보기(`ScheduleResolver.resolve`, offset 0) | 안 걸린다 |
| `Models/ScheduleResolver.swift:60-90` `resolveWindow(todo:anchor:)` | 읽기 시점 투영(같은 옛 공식, :111-122) | 호출자가 없다(`FamilyDataStore+Presentation.swift:168`의 `windowResolution`을 부르는 곳 0건). 화면은 저장된 `window_start`·`window_end`를 쓴다. 고칠 때 지우거나 같은 함수로 맞춘다 |
| Siri 캡처(`FuzzyTodoCapture`) | Custom Todo만 만든다(`scheduleRule` 0건) | 안 걸린다 |

## 2. 결정된 규칙

### 2.1 한 문장

anchor를 아는 Guide Todo의 window를 anchor + 규칙 + offset `o`로 다시 구할 때(이동 replay, 복원, 출생일 재계산, 업그레이드), duration이 객체인 규칙이면 시작 `s = baseline 시작 + (o의 연·월)`(SR-014 단일 clamp), 끝 `e = s + duration - 1일`(duration이 0일이면 `s`)로 정하고, 그다음 `o`의 주(7일)·일 성분 `k`를 양끝에 더해 `[s + k, e + k]`로 한다.

- 근거: SR-023 결정(2026-11-22, G36)과 소유자 결정(2026-11-25, G47). oracle `scripts/tools/calendar-oracle/rules.py` at 7435bedf, lines 275-278이 이 순서로 계산한다.
- 월 구간 duration(`early`·`mid`·`late`)은 SR-043이고 이미 맞다. duration이 없으면 하루짜리이고 서버는 이미 맞다.
- 연·월과 일·주가 섞인 offset의 순서(연·월 먼저)는 문서가 "oracle의 기술 판단"이라고 적는다(oracle 브랜치 SR-023 :246). 소유자 말이 아니다(Q1).

### 2.2 예시 6개

값은 oracle `anchored_window`(`origin/formal/calendar-oracle`)와 서버 `resolveWindow`(이 기준 커밋)를 직접 돌려 얻었다(순수 함수, 시험 묶음 아님). **iOS 값은 실행하지 않고 코드 읽기로 낸 것이다**(이 기기에 Swift가 없다).

| # | 규칙 duration, baseline | offset | 결정(oracle) | 서버 지금 | iOS 지금 |
|---|------|--------|-------------|----------|---------|
| 1 월말 | `{month: 1}`, 2027-01-30..02-27 | +2개월 | **2027-03-30..04-29** | 03-30..04-27 | 03-30..04-27 |
| 2 윤일 | `{day: 7}`, 2028-02-29..03-06 | +{1년, 1개월} | **2029-03-29..04-04** | 03-29..04-06 | 03-28..04-06(F-1 시작 포함) |
| 3 하루짜리 | duration 없음, 2027-02-28 | +1개월 | **2027-03-28..03-28** | 03-28..03-28(맞음) | 03-28..03-31(`fix/ios-custom-month-shift` 몫) |
| 4 여러 날 | `{day: 14}`, 2028-01-29..02-11 | +1개월 | **2028-02-29..03-13** | 02-29..03-11 | 02-29..03-11 |
| 5 일·주 이동 | `{month: 1}`, 2027-01-30..02-27 | +1일(G47) | **2027-01-31..02-28** | 같음 | 같음 |
|   |  `{day: 14}`, 2028-01-29..02-11 | +1주 | **2028-02-05..02-18** | 같음 | 같음 |
| 6 연 이동 | `{month: 1}`, 2027-01-30..02-27 | +1년 | **2028-01-30..02-28** | 01-30..02-27 | 01-30..02-27 |

- 문서와의 대조: 예시 3은 SR-023의 "2027-02-28 하루짜리 + 1개월 → 2027-03-28..03-28"과 같다. 예시 5는 G47과 같다. 나머지는 SR-023의 공식("시작에 규칙의 window_duration을 적용한 포함 끝")을 그대로 적용한 값이다.
- 번들의 duration 분포(`parentodo-ios/Parentodo/Resources/guides/*.json` 집계): `{month: 1}` 51, `{day: 14}` 36, `{day: 21}` 21, 없음 17, `{day: 7}` 11, 월 구간 19, `{day: 5}` 5, `{day: 10}` 2, `{day: 20}` 1. 그래서 사용자가 가장 자주 만나는 경우는 예시 1·6(한 달 duration)이다. 14일·21일 규칙은 2월을 지날 때 1-3일 차이가 난다.
- 섞인 offset 예(Q1): `{month: 1}`, 2027-01-30..02-27, +{2개월, 1일} → oracle 2027-03-31..04-30, 서버 지금 03-31..04-28.

## 3. 출시 순서와 옛 앱

### 3.1 서버가 먼저 나가야 하는 이유

- Guide Todo의 이동은 늘 서버가 쓴다. 앱이 클라이언트 트랜잭션으로 처리하는 작업은 보관, 삭제, 복원, 상태 전이뿐이다(`TodoRepositoryClientLifecycle.swift:36-66` `clientLifecycleRequest`). Rules가 앱의 window 직접 수정을 허용하는 것은 `custom-` id의 Todo뿐이다(`firestore.rules:733-751` `validTodoDetailsUpdate`).
- 이동 요청은 offset과 `expected_updated_at_by_todo_id`만 보낸다(`chain-shift.js:46` `chainShiftRequestFields`, 수정 번호 확인 `lifecycle-shift.js:180`). window 값을 보내지 않으므로 서버가 바뀌어도 옛 앱의 요청은 거부되지 않는다.
- 옛 앱이 보는 것: 화면은 저장된 window를 쓴다(1.2의 마지막 줄). 이동 시트의 미리보기와 낙관적 반영은 옛 공식(`applyShiftWindow`)이라 잠깐 옛 끝을 보였다가, 서버 쓰기가 리스너로 오면 새 끝으로 바뀐다. 차이는 한 달 duration에서 하루에서 사흘이다(예시 1·6). 데이터는 서버 값이 이긴다.
- **거부 판정이 뒤집힐 수 있다.** 새 끝은 옛 끝보다 늦기도 하고(예시 1·4·6) 이르기도 하다(예시 2). 옛 앱은 "이동 결과가 오늘보다 앞에서 끝나는가"를 옛 공식으로 판단해 버튼을 켜고 끈다(`ScheduleEditViewModel+Feasibility.swift:30-38` `canApply`, :40-53 `shiftedRows`).
  - 옛 앱이 허용했는데 새 서버가 `past_window`로 거부하면, 앱은 서버 거부를 오류로 보인다. 데이터는 바뀌지 않는다.
  - 옛 앱이 막았는데 새 서버라면 허용했을 이동은, 옛 앱에서 할 수 없다. 끝이 오늘 근처인 Todo에서만 생긴다.
  - 둘 다 끝이 오늘과 하루에서 사흘 차이일 때만 생긴다. formal-anchor-replay의 "G36 outcome:ok>past_window"와 "past_window>ok" 고정(4.3)이 이 간선을 센다.
- iOS만 먼저 나가면 거꾸로 된다. 미리보기는 새 끝인데 서버가 옛 끝을 쓴다. 그래서 서버를 먼저, 같은 레인의 iOS를 다음 앱 빌드로 낸다.

### 3.2 옛 앱의 복원은 옛 공식을 쓴다 (Q2)

- 앱의 Todo 복원은 큐 drain의 클라이언트 트랜잭션이다. 끝을 앱이 계산해 쓴다(`TodoRepositoryClientLifecycle.swift:220`, `TodoRestoreWindow.swift:26-41`).
- Rules는 값을 다시 계산하지 않는다(`firestore.rules:489-497`). 그래서 서버가 바뀐 뒤에도 옛 앱의 복원은 옛 끝을 쓴다. 해당 조건: 보관된 Guide Todo, anchor를 앎, pinned 아님, 저장 offset에 연·월이 있음, duration이 객체.
- 선택지(Q2): (a) 받아들인다. 드물고, 그 Todo를 다음에 이동하면 서버가 새 끝으로 다시 계산한다. (b) 최소 버전 게이트([[plans/data-model/2026-11-26-min-version-gate-design]])의 `writeLevel`을 올린다. 그 설계는 drain이 쓰는 Todo 문서의 필수화만 막을 수 있는데, 복원이 바로 drain 쓰기라서 적용된다. (c) 서버 트리거가 복원 뒤 끝을 고친다. 새 쓰기 경로가 생긴다.
- 추천 (a). 일수 1-3일의 차이이고, 다음 재계산에서 맞춰진다. 게이트가 생긴 뒤의 다음 모양 변경과 묶을 수 있다.

### 3.3 저장된 window

- **바꾸지 않는다.** 이주는 소유자 지시가 있을 때만 한다. 이미 월·연으로 옮겨진 Todo는 옛 끝을 그대로 갖는다.
- 그 Todo가 다음에 재계산되면(이동, 복원, 출생일 변경, Guide 업그레이드) 끝이 새 규칙으로 바뀐다. 사용자가 그 Todo를 건드리지 않았는데 업그레이드나 출생일 변경으로 끝이 하루에서 사흘 바뀔 수 있다(Q3).
- 대상 규모는 측정하지 않았다. 레인이 운영 데이터에서 "`shift_intent.kind == relativeOffset`이고 offset에 연·월이 있고 규칙 duration이 객체인 pending Guide Todo" 수를 읽기 전용으로 세는 것을 제안한다.

### 3.4 배타 끝 분류 (`guide-window-end.js`)

- `anchoredEnds`(:26-31)는 이동된 window를 옛 배타 공식(`legacyComponentWindowEnd`)과 `resolveWindow` 끝으로 다시 구해 저장 끝과 비교한다. `resolveWindow`를 고치면, 옛 포함 공식으로 저장된 이동 window는 둘 다와 다르게 된다.
- 이 트리거는 생성 때만 돌고, 이동된 window는 건드리지 않는다(SR-027, F15). 생성 때 offset은 0이라 영향은 작다. 그래도 레인은 옛 포함 공식을 `guide-window-end.js` 안의 이름 있는 함수로 남겨 분류를 바꾸지 않아야 한다. 아니면 `functions/test/guide-window-end.test.js`가 그것을 보여 줘야 한다.

## 4. 증명 계획

### 4.1 oracle ledger에서 빠져야 하는 키

`origin/formal/calendar-oracle` (`7435bedf`)의 ledger를 그룹별로 셌다.

| ledger | 그룹 | 키 | 수정 뒤 |
|--------|------|----|--------|
| Node `functions/test/calendar-oracle-known.json` | `chunks:anchored-end` (O8, O9) | 712 | 모두 빠진다 |
| Node | `wire:anchored-end` | 36 | 모두 빠진다 |
| iOS `ParentodoTests/Fixtures/CalendarOracle/ios-known.json` | `chunks:anchored-end` | 623 | 빠진다. 단 이 그룹에는 duration 없는 규칙의 iOS 키도 들어 있다(그룹 `why`). 그 몫은 `fix/ios-custom-month-shift`가 뺀다 |
| iOS | `chunks:anchored-end+f1-clamp` | 182 | F-6만 고치면 `chunks:f1-clamp`(CR-014)로 옮겨 다시 고정한다. CS3를 함께 고치면 빠진다 |
| iOS | `goldens:anchored-end+f1-clamp` (G36) | 1 | 위와 같다 |
| iOS | `wire:anchored-end` | 36 | 빠진다 |

- 합계: Node 748, iOS 842(그중 183은 F-1과 겹친다). 브리프의 781은 이 커밋의 어느 합과도 맞지 않는다. 다른 시점의 수로 보인다. 레인이 수정 전에 다시 센다.
- ledger의 규칙: 고정된 값이 oracle과 같아지면 그 커밋에서 키를 지운다. 다른 값이 되면 새 차이로 실패한다(ledger `about`).

### 4.2 값을 고정하는 golden

- oracle `goldens.py`: G36(:188, CR-022, 2028-02-29 하루짜리 + {1년, 1개월} → 2029-03-29..03-29), G47(:190, 일 이동), G32(:180, 저장 경로 SR-042, 바뀌지 않아야 함).
- 새 golden 제안: 2.2의 예시 1, 2, 4, 6과 섞인 offset 예(Q1 답 뒤). duration이 있는 규칙의 월·연 이동을 직접 고정하는 golden이 지금 없다(G36은 하루짜리 규칙이다).
- Node 단위: `functions/test/anchored-guide-shift.test.js`, `civil-guide-anchor.test.js`, `lifecycle.test.js` "pin: two month shifts keep the summed offset…"(SR-023 출처). 기대값이 옛 공식이면 바꾼다.
- Swift 단위: `ScheduleShiftReplayPinTests`, `GuideCivilAnchorTests`(SR-023 출처).

### 4.3 replay

- **`formal-anchor-replay`가 이 규칙을 덮는다. `formal-date-scheduler`는 덮지 않는다.** 날짜 스케줄러 모델에는 규칙 재계산 경로가 없다(SR-023 "TLA 모델: no").
- `formal-anchor-replay` 모델은 이미 결정대로 계산한다(`AnchorReplay.tla:14-15`, :86, :128, `.agents/skills/formal-anchor-replay/SKILL.md:58`). 코드와의 차이는 known difference "G36"으로 고정돼 있다.
  - Node `functions/test/formal-anchor-graph-replay.test.js:20-46`: shift 그래프 172 + 155 + 33,690 간선, shapes 120 + 2,714 + 96, recalc 10,734 + 723 + 723 (fix/anchor-replay-daycount 이전, 573bf71c의 값이다). 규칙 정의는 `formal-anchor-graph.js:117`.
  - Swift `ParentodoTests/Fixtures/FormalAnchorGraph/swift-known-differences.txt`: 273줄 중 257줄이 G36을 담는다. `FormalAnchorGraphReplayTests.swift:43-51`, :145.
- 수정 뒤에는 G36 고정이 모두 비어야 한다. 규칙과 그 고정을 지우고, 다른 간선이 하나도 바뀌지 않는지 본다. `G36+AR-08`, `G36+LC-PROV` 고정은 AR-08·LC-PROV 고정으로 다시 세운다.
- `formal-date-scheduler`의 Node·Swift 상태 그래프 replay는 회귀 확인으로만 돌린다. 변화가 없어야 한다.
- 옛 앱과 새 서버의 거부 뒤집힘(3.1)은 위 "G36 outcome" 고정이 증명한다. 수정 전 고정의 간선이 "옛 앱(Swift 수정 전) 판정 ≠ 새 서버 판정"인 간선이다. 레인 보고서에 그 수를 적는다.

## 5. 오너 질문

**Q1. 연·월과 일·주가 섞인 offset은 연·월을 먼저 적용할까?**
- 예: `{month: 1}` 규칙, baseline 2027-01-31..02-27, offset {1개월, 1일}.
- (a) 연·월로 G36 재계산(02-28..03-27) 뒤 양끝에 1일을 더한다 → **03-01..03-28**. oracle과 월 구간 SR-043이 이 순서다.
- (b) 시작을 offset 전체로 먼저 정하고(03-01) 그 시작에서 duration을 잰다 → **03-01..03-31**.
- 서버 지금: 03-01..03-28로 (a)와 같다(직접 실행).
- 2.2의 섞인 예(01-30 시작, +{2개월, 1일})에서도 갈린다. (a) 03-31..04-30, (b) 03-31..04-29(둘 다 직접 실행). 서버 지금은 03-31..04-28이다.
- 추천 (a). 섞인 offset은 pinned bridge 뒤 월 이동에서 생긴다(SR-051, SR-024).

**Q2. 옛 앱의 복원이 옛 끝을 쓰는 것을 받아들일까?** 3.2. 추천 (a) 받아들인다.

**Q3. 이미 옮겨진 Todo의 끝이 업그레이드·출생일 변경 때 하루에서 사흘 바뀌어도 될까?** 3.3. 이주는 하지 않는다. 추천: 받아들인다. 그 경로들은 지금도 window를 다시 쓰고, 새 값이 결정된 규칙이다.

## 6. 결정 (2026-11-26)

오너 답변(리드 전달), 2026-11-26:
- Q1 (a): 연·월과 일·주가 섞인 offset은 연·월로 G36 재계산을 먼저 하고, 그다음 일·주를 양끝에 더한다. 예: `{month: 1}` 규칙, 2027-01-31..02-27 + {1개월, 1일} → 2027-03-01..03-28.
- Q2 (a): 옛 앱의 복원이 옛 끝을 쓰는 것을 받아들인다. 게이트나 서버 보정 트리거를 만들지 않는다.
- Q3: 이미 옮겨진 Todo의 끝이 다음 재계산(이동, 복원, 출생일 변경, Guide 업그레이드)에서 바뀌는 것을 받아들인다. 저장 window 이주는 하지 않는다.

2.1의 규칙 문장이 이제 오너 결정이다(섞인 offset의 순서 포함).

## 부록 A. 레인 브리프 초안

```
# F-6 duration rule end (server + iOS, one lane)
Base: dev/build AFTER formal/calendar-oracle has landed (its goldens, both ledger JSON files and the 2026-11-25 SR-023
text exist only on origin/formal/calendar-oracle, 7435bedf, not in dev/build ad0508e4). If it has not landed, base on
it and say so. Land after fix/ios-custom-month-shift (it also changes ScheduleShiftReplay.window); merge it first and
rebase the iOS commit on it. Read docs/research/2026-11-26-f6-duration-rule-plan.md in full first. The owner answers
to Q1-Q3 are in section 6 (2026-11-26): mixed offsets apply year/month first, then day/week; old app
restores keep the old end (accepted, no gate, no trigger); no migration of stored windows.
Goal: for an anchored Guide Todo whose rule has an object window_duration, a replay/restore/recompute with offset o
writes start = baseline start + (o.year, o.month) with one clamp, end = start + duration - 1 day, then adds
7*o.week_of_year + o.day to both ends (SR-023, G36; G47). Day and week offsets stay as they are.
Order of commits:
1. Goldens first: add the plan's examples 1, 2, 4, 6 and the Q1 mixed offset (2027-01-31..02-27 + {1 month, 1 day}
   -> 2027-03-01..03-28) to the oracle goldens and to
   Node and Swift unit tests, expecting the decided values; they fail.
2. Server: functions/src/lifecycle-dates.js resolveWindow (:131-137) only. Keep shiftInclusiveEnd (SR-042) as it is.
   Keep the old inclusive formula as a named function in guide-window-end.js so the exclusive-end classifier
   (anchoredEnds, :26-31) classifies stored windows as before; prove it with guide-window-end.test.js.
3. iOS: ScheduleShiftReplay.window (:64-74) to the same rule; fix the start with the single clamp (CS3, F-1) in the same
   change, since ledger group anchored-end+f1-clamp needs both. Delete or align ScheduleResolver.resolveWindow(todo:)
   (:60-90, no callers).
4. Ledgers: remove the Node keys chunks:anchored-end (712) and wire:anchored-end (36), and the iOS keys of
   anchored-end, anchored-end+f1-clamp, goldens G36, wire:anchored-end that now equal the oracle; recount first.
5. formal-anchor-replay: delete the G36 rule and its pins (Node formal-anchor-graph-replay.test.js:20-46,
   formal-anchor-graph.js:117; Swift swift-known-differences.txt, FormalAnchorGraphReplayTests.swift:43-51, :145);
   re-pin G36+AR-08 and G36+LC-PROV as AR-08 and LC-PROV. formal-date-scheduler replays must not change.
6. Docs: schedule-shift-rules.md SR-023 "코드 미반영" line becomes the code reference.
Rollout: deploy functions first (old apps are safe for shifts: they send offsets, not windows); ship the iOS build next.
No migration of stored windows (owner Q3). Count (read only) affected pending Todos in prod before the deploy and report
it. Do not add a min-version gate step or a restore-correcting trigger for old app restores (owner Q2).
Not in scope: no-duration iOS end (fix/ios-custom-month-shift), month portions (SR-043, already right), the stored
path SR-042.
```
