> 보관됨 (2026-11-22): 설계 결정은 [[adr/0002-civil-guide-anchor-on-subscription]]과 일정 규칙 카탈로그로 대체. 이 문서의 anchor 실패 규칙(RULING 2)은 더 이상 맞지 않는다. 현재 기준: [[policies/domain/schedule-shift-rules]]

# Guide 이동 의도/윈도 재현 설계 (2026-11-14)

## 목적

Guide Todo를 step별로 이동하면 라이브 윈도(`window_start`/`window_end`)는 매번 delta만큼 움직이지만, `shift_intent.offset`은 누적 offset 하나를 저장한다. 윈도를 baseline + `shift_intent.offset`으로 다시 계산하는 두 경로가 있다.

- `functions/src/lifecycle.js` `planMemberAnchorRecalculation` (Member anchor 수정)
- `functions/src/lifecycle.js` `planCriticalGuideUpgrade` (Guide 업그레이드, `pending_generation`)

불변식: **pending이고 pinned가 아닌 모든 Guide Todo에서 `resolveWindow(anchor, schedule_rule, shift_intent.offset)`이 라이브 윈도와 같아야 한다.**

## 재현 (node, 실제 functions/src)

`planChainShiftCommit` + `resolveWindow`로 7개 결함을 모두 재현했다. 아래는 현재 코드의 출력이다.

| # | 시나리오 | 라이브 윈도 | 저장 intent | 재현 윈도 |
|---|----------|-------------|-------------|-----------|
| 1 | 03-01 → soloPinned +10 → soloRelative +2 | 03-13 | `{day:2}` | 03-03 |
| 2a | 01-31 → +1M → +1M | 03-28 | `{month:2}` | 03-31 |
| 2b | 01-30 → +1d → +1M | 02-28 | `{month:1, day:1}` | 03-01 |
| 3 | 01-31 → +1M → -1M | 01-28 | `{0,0,0,0}` | 01-31 |
| 4 | late Feb 02-21..02-28 → +1M | 03-21..03-28 | `{month:1}` | 03-21..03-28 |
| 5 | chain 동률 정렬 | - | - | 서버 `localeCompare`, 클라이언트 codepoint |
| 6 | chain scope | - | - | 서버는 `subject_member_id` 필터, 클라이언트는 없음 |
| 7 | pinned chain target | 03-13 (pinned) | pinned | 이전 `anchor_offset` 유지 |

## 선택지

각 선택지는 "월 이동 뒤 anchor를 수정하면 어떻게 되는가"로 비교한다. 예: anchor가 02-01에서 03-01로 바뀌고 저장 intent가 `{month:1}`인 경우.

### (a) 재해석한 baseline에서 새 윈도까지의 offset을 저장

- 윈도는 지금처럼 **순차 적용**으로 계산한다(`현재 윈도 + delta`).
- intent는 `새 baseline → 새 윈도`의 차이로 다시 계산한다. 서버 transaction에서 `schedule_rule`과 Member anchor를 읽어 baseline을 구한다.
- 장점: 재현이 정의상 윈도와 같다. 순차 이동의 단계별 결과(01-31 +1M = 02-28, +1M = 03-28)를 그대로 유지한다.
- 단점: 시작/끝의 차이가 다른 윈도(monthPortion)는 단일 offset으로 표현되지 않는다. monthPortion late Feb(+1M)는 `03-21..03-28`이 되어 "late는 21일~말일"이라는 portion 의미를 잃는다. 01-31 → +1M → -1M도 01-28로 남는다.
- anchor 수정 뒤: 새 anchor의 baseline에 저장 offset을 더한다. offset이 day라면 일수만 유지되고 "같은 월/같은 날" 의미는 사라진다.

### (b) 저장 offset을 일수로 정규화

- 모든 shift를 실제 적용된 일수로 환산해 누적한다. 윈도는 `baseline + 누적일수`로 계산한다.
- 장점: `day` 산술은 역연산이 가능하므로 재현과 윈도가 항상 정확히 같다. 서버가 anchor를 읽지 않아도 현재 윈도에서 baseline을 역산할 수 있다(`현재 윈도 - 현재 offset`).
- 단점: 월 단위 의미가 사라진다. 01-31 +1M은 28일로 저장되고, -1M로 되돌려도 01-28이 유지된다. monthPortion도 `03-21..03-28`로 남는다. 즉 이 레인이 요구한 #3, #4의 기대 동작을 만족하지 못한다.
- anchor 수정 뒤: 새 baseline에 누적 일수를 더한다. 월 의미가 없으므로 anchor가 월말 경계를 넘으면 결과가 사용자가 기대한 "같은 날"과 달라진다.

### (c) 윈도를 baseline + 누적 offset으로 계산 (채택)

- 윈도를 `current window + delta`가 아니라 `resolveWindow(anchor, schedule_rule, 누적 offset)`으로 계산한다.
- 장점: 재현과 윈도가 같은 함수에서 나오므로 불변식이 구성적으로 성립한다. 월 의미가 보존된다(01-31 +2M = 03-31, +1M -1M = 01-31). monthPortion은 delta의 연/월 성분을 기준 월에 먼저 적용한 뒤 portion을 다시 구해 `03-21..03-31`을 유지한다.
- 비용: 서버 transaction에서 `anchor_ref` Member 문서를 읽어야 한다. 클라이언트 optimistic mirror도 같은 baseline이 필요하므로 anchor 날짜를 전달해야 한다.
- anchor 수정 뒤: 새 anchor로 baseline을 다시 구하고 같은 누적 성분을 적용한다. "같은 월/같은 날/같은 portion" 의미가 유지된다.
- 부작용(사용자에게 보이는 변화): 01-31 +1M을 두 번 누르면 03-28이 아니라 03-31이 된다. 01-30 +1d +1M은 02-28이 아니라 03-01이 된다. 01-31 +1M -1M은 01-28이 아니라 01-31로 돌아온다. 이는 "스테퍼의 의도(누적 offset)가 진실"이라는 이 레인의 결함 정의와 일치한다.

## 채택안

(c)를 채택하고, 다음 두 가지를 결합한다.

1. **pinned → relative 전환은 (a)의 baseline 브리지 사용**: 현재 pinned 윈도에 delta를 순차 적용한 뒤, baseline에서 그 시작일까지의 일수를 relativeOffset으로 저장한다. 그러면 윈도는 그 offset의 재현 결과로 다시 계산되어 불변식이 성립한다.
2. **monthPortion은 월 성분을 먼저 적용**: `resolveWindow`에서 portion 윈도는 `(base + year/month 성분)`의 month에서 portion을 다시 구하고, day/week 성분만 일수로 더한다. `resolveWindow`의 다른 duration 경로는 바꾸지 않는다.

pinned 결과는 `anchor_offset`을 `null`로 쓴다(#7). pinned 윈도는 `shift_intent`가 완전히 결정하며 anchor 재계산 대상이 아니므로, 이전 offset을 남기면 UI의 `hasEdits` 판정만 오염된다.

## 서버/클라이언트 대응

| 계산 | 서버 | 클라이언트 |
|------|------|-----------|
| baseline | `resolveWindow(anchor, rule, {})` | `ScheduleShiftReplay.baselineWindow(anchor:rule:)` (UTC mirror) |
| 누적 offset | `addShiftOffsets` | `addingTodoSchedulingFields` |
| 윈도 재계산 | `resolveWindow(anchor, rule, offset)` | baseline에 offset 적용 + portion 규칙 |
| anchor 입력 | transaction에서 `anchor_ref` Member 읽기 | `FamilyDataStore`의 `members`에서 조회 |
| 동률 정렬 | codepoint 비교 | codepoint `<` (이미 일치) |
| chain scope | `subject_member_id` 동일 | 같게 필터 추가 |

클라이언트의 `ScheduleResolver.resolveWindow`는 production `Sources`에서 호출자가 없다(`FamilyDataStore.windowResolution`만 정의되어 있고 사용처 없음). 이 레인의 허용 파일에 없으므로 수정하지 않는다. 표시 경로는 저장된 `windowStart`/`windowEnd`를 쓰고, shift 결과는 서버 authoritative row로 덮인다.

## 검증 계획

- 서버: `functions/test/lifecycle.test.js`의 pin 7개를 red → green.
- 서버: `cd functions && npm test` 전체 + emulator 통합 테스트.
- 클라이언트: `ScheduleShift*Tests` (pin 포함) red → green.
- 회귀: `node scripts/verify/check-modularity.js`.

## 프로토타입 검증 (설계 적용 전)

선택안 (c)를 repo 밖(/tmp)에서 프로토타입으로 구현해 pin 시나리오와 경계값에 돌린 결과다. 실제 모듈의 `addCalendarComponents`, `resolveMonthPortion`을 그대로 사용했다.

| 케이스 | 결과 | 재현 일치 |
|--------|------|-----------|
| 03-01 → soloPinned +10 → soloRelative +2 | 03-13, `{day:12}` | O |
| 01-31 → +1M → +1M | 03-31, `{month:2}` | O |
| 01-30 → +1d → +1M | 03-01, `{month:1, day:1}` | O |
| 01-31 → +1M → -1M | 01-31, `{0,0,0,0}` | O |
| late Feb → +1M | 03-21..03-31, `{month:1}` | O |
| 2024-01-31 → +1M | 2024-02-29 | O |
| 2024-02-29 → +1y | 2025-02-28 | O |
| 2026-12-31 → +1M | 2027-01-31 | O |
| late 2026 → +1y | 2027-02-21..2027-02-28 | O |

## 적대적 검토 ruling

적대 검토 보고서: [[archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary]]. 결론은 "설계가 깨진다"였고, 원인은 채택안의 핀 브리지 조건이었다.

### RULING: 핀 브리지가 `none` intent에도 적용되어 월 의미가 일수로 바뀐다

- 재현: baseline 2026-01-31, intent `{kind:"none"}`, `soloRelative +1M` → 2026-02-28(`{day:28}`), `-1M` → 2026-01-29(기대 2026-01-31).
- 원인: `pinnedBridge` 조건이 `shift_intent?.kind !== "relativeOffset"`이라 `none`/missing까지 포함했다. 클라이언트도 같은 조건이었다.
- 수정: 브리지를 `kind === "pinned"`에만 적용한다. 서버 `lifecycle-shift.js`, 클라이언트 `DataModelSchedulePolicy.swift` 동시 수정.
- 증거: 새 pin이 현재 코드에서 red(1 fail), 수정 후 green.

### RULING 2: 해석할 수 없는 anchor는 조용히 건너뛰지 않는다

- 서버 `commitChainShift`는 scope의 Guide Todo에 `anchor_ref`+`schedule_rule`이 있는데 anchor를 해석할 수 없으면 `incomplete_guide_anchor`로 실패한다.
- 클라이언트 `FamilyDataStoreScheduleShift`는 같은 조건을 `missingAnchorTodoIds`로 검사해 optimistic 갱신 전에 `lastError`로 막는다.

### 남은 한계 (이 레인에서 고치지 않음)

1. **school_entry_date 기준 불일치 (차단, 레인 밖)**: 온보딩은 Guide의 school system으로 앵커를 계산하지만 서버 `resolveMemberAnchorDate`는 `birthYear+7` 3월 1일, 클라이언트 shift mirror는 한국 기본값을 쓴다. 서버와 mirror는 서로 일치하므로 이동 재현 불변식은 유지되지만, US CA Guide에서 1일 이동이 초기 윈도 대비 6개월+1년 점프한다. 앵커 정책과 온보딩을 함께 고쳐야 하며 이 레인의 허용 파일 밖이다.
2. **pinned→relative 종료일 드리프트**: day 브리지는 시작일만 보존한다. pinned 기간과 baseline 기간이 다르면 종료일이 최대 2일 움직인다. 불변식은 유지된다.
3. **day 브리지 후 anchor 수정**: 브리지가 만든 day offset은 anchor 수정 후 월/portion 의미를 유지하지 못한다.
4. **클라이언트 baseline 해석**: `ScheduleResolver.resolve`는 device timezone과 `alignedStart`를 쓰므로 서버와 baseline이 갈릴 수 있다(Guide 생성·상세 표시 경로에서 사용 중). 이 레인에서 shift 경로는 `ScheduleShiftReplay`(UTC, `alignTarget` 동등)로 바꿔 해결했다. 표시 경로는 기존 resolver를 유지한다.
