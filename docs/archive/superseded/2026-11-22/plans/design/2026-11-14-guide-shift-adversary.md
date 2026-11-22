> 보관됨 (2026-11-22): 끝난 적대 검토 기록. 지적한 결함은 현재 코드와 [[adr/0002-civil-guide-anchor-on-subscription]]으로 해소. 현재 기준: [[policies/domain/schedule-shift-rules]]

# Guide 이동 재현 설계 적대적 검토 (2026-11-14)

- 대상: `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-replay-design.md` + 현재 worktree 구현 (uncommitted).
- 스냅샷 sha256(앞 8자): lifecycle-shift `07ca5f24`, lifecycle-dates `7d23baeb`, chain-shift `6fb95721`, ScheduleShiftService `6ac6aa48`, DataModelSchedulePolicy `83593488`, FamilyDataStoreScheduleShift `3a95c019`.
- 재현: `/tmp/guide-shift-adv/{actual.js,suite2.js,extra.js,client.swift,order.swift}`. 서버 케이스는 실제 `functions/src` 함수를 require했다.
- 환경: node 25.2.1, Swift 6.4.2, macOS arm64.

## 1. 서버 불변식: 통과 (앵커가 해석되는 모든 케이스)

`node /tmp/guide-shift-adv/suite2.js`, `actual.js`의 출력. `intent`는 `shift_intent.offset`이고, 표는 0이 아닌 성분만 표시한다.

| 케이스 | live | intent | replay |
|---|---|---|---|
| late 2024-02-29 +1y | 2025-02-21..28 | `{year:1}` | 2025-02-21..28 OK |
| late 2024-02-29 -1M | 2024-01-21..31 | `{month:-1}` | 2024-01-21..31 OK |
| late 2024-01-31 +1M +1M | 2024-03-21..31 | `{month:2}` | 2024-03-21..31 OK |
| early 2024-01-31 +1M -1M | 2024-01-01..10 | `{month:0}` | 2024-01-01..10 OK |
| mid 2024-12-31 +1M | 2025-01-11..20 | `{month:1}` | 2025-01-11..20 OK |
| late 2024-12-31 +1M -1M | 2024-12-21..31 | `{month:0}` | 2024-12-21..31 OK |
| day6 2024-01-30 +1d +1M | 2024-03-01..06 | `{month:1,day:1}` | 2024-03-01..06 OK |
| day6 2024-01-31 +1M +1M | 2024-03-31..04-06 | `{month:2}` | 2024-03-31..04-06 OK |
| late 2024-01-31 +2w | 2024-02-04..14 | `{week_of_year:2}` | 2024-02-04..14 OK |
| day0 2024-03-31 -1M -1M | 2024-01-31 | `{month:-2}` | 2024-01-31 OK |

- 랜덤 5,000 시퀀스(rule/anchor/delta/anchor 수정): failures 0 (`fuzz.js`).
- `cd functions && node --test test/lifecycle.test.js`: 44 pass, 0 fail.
- 혼합 chain(pinned target + relative successor, +1M): pinned은 pinned 유지, relative는 2024-03-21..31로 replay OK.

## 2. 차단 결함 1: soloRelative가 `none` intent에도 핀 브리지를 적용

`node /tmp/guide-shift-adv/actual.js` (A):

```
baseline                       live=2024-01-31..2024-01-31 intent={"kind":"none"} replay=2024-01-31..2024-01-31 OK
soloRelative +1M               live=2024-02-29..2024-02-29 intent={"kind":"relativeOffset","offset":{"year":0,"month":0,"week_of_year":0,"day":29}} replay=2024-02-29..2024-02-29 OK
soloRelative +1M again         live=2024-03-29..2024-03-29 intent={"kind":"relativeOffset","offset":{"year":0,"month":1,"week_of_year":0,"day":29}} replay=2024-03-29..2024-03-29 OK
+1M then -1M                   live=2024-01-29..2024-01-29 intent={"kind":"relativeOffset","offset":{"year":0,"month":-1,"week_of_year":0,"day":29}} replay=2024-01-29..2024-01-29 OK
+1y then -1y                   live=2024-02-01..2024-02-01 intent={"kind":"relativeOffset","offset":{"year":-1,"month":0,"week_of_year":0,"day":366}} replay=2024-02-01..2024-02-01 OK
chain +1M twice                live=2024-03-31..2024-03-31 intent={"kind":"relativeOffset","offset":{"year":0,"month":2,"week_of_year":0,"day":0}} replay=2024-03-31..2024-03-31 OK
```

연/월 성분이 일수로 바뀌면 되돌림이 어긋난다. +1M -1M은 2024-01-29, +1y -1y는 2024-02-01이 된다.

- 원인: `lifecycle-shift.js`의 `pinnedBridge` 조건이 `todo.shift_intent?.kind !== "relativeOffset"`. `{kind:"none"}`도 포함된다. 설계는 pinned→relative에만 브리지를 쓰라고 했다.
- 클라이언트도 같은 조건이다(`DataModelSchedulePolicy.swift`의 `shiftSoloIntent`). 한쪽만 고치면 서버/클라이언트 intent가 갈라진다.
- 재현 경로: `ScheduleEditViewModel.stepperShiftOffset`(month/day/week) → `applyShiftSolo(.relative)`. 사용자가 월 스테퍼를 누르는 정상 경로다.
- 영향: 불변식은 유지되지만 설계의 "01-31 +1M -1M = 01-31" 계약이 깨진다. 월 의미가 영구히 일수로 바뀐다. 차단.

## 3. 차단 결함 2: school_entry_date 앵커 기준이 세 곳에서 다르다

- 서버 `resolveMemberAnchorDate`: `birthYear+7`, 3월 1일 고정.
- 온보딩 `ScheduleResolver.resolveAnchorDate`: guide의 `schoolSystem` 사용 (US CA = `birthYear+6`, 9월 1일).
- shift mirror `FamilyDataStore.scheduleAnchorDate`: `resolveSchoolEntryDate(birthDate:)` 기본값 = 한국(3월 1일).

실행 (`us_ca_g8_02`: distance `{year:8}`, target day 10, duration 14일, birth 2016-06-01):

```
server anchor                 2023-03-01
server/mirror window          2031-03-10..2031-03-24
onboarding (us_ca) window     2030-09-10..2030-09-24
+1d chain 후 live             2031-03-11..2031-03-25
```

- 1일 chain 이동이 6개월+1년 점프한다. 초기 윈도는 온보딩 계산, 이동 후 윈도는 서버 계산이기 때문이다. (soloRelative는 `none` 브리지가 이 점프를 가린다.)
- 설계의 서버/클라이언트 대응표에 school system이 없다. 앵커 해석을 한 곳으로 모으지 않으면 해결되지 않는다. 차단.

## 4. 불변식 구멍: 앵커를 해석할 수 없을 때 조용히 건너뛴다

`node actual.js` (C):

```
second +1M without anchor      live=2024-03-21..2024-03-29 intent={"kind":"relativeOffset","offset":{"year":0,"month":2,"week_of_year":0,"day":0}} replay=2024-03-21..2024-03-31 FAIL
```

- `replayGuideWindow`가 null이면 `commitChainShift`는 `anchorDates` 항목을 만들지 않고, `planChainShiftCommit`은 `current + delta`를 남긴다.
- 발생 조건: member 문서 없음, `birth_date` 없음, `wedding_date`에 명시 앵커 없음.
- 불변식 위반을 조용히 저장한다. 최소한 `invalid_guide_anchor`로 실패해야 한다.

## 5. 잔여 한계: pinned→relative 종료일 드리프트

`node actual.js` (B):

```
soloPinned +1M                 live=2024-02-21..2024-02-29 intent={"kind":"pinned","start":"2024-02-21","end":"2024-02-29","precision":"day"} replay=pinned pinned(skip)
soloRelative +1d               live=2024-02-22..2024-03-03 intent={"kind":"relativeOffset","offset":{"year":0,"month":0,"week_of_year":0,"day":32}} replay=2024-02-22..2024-03-03 OK   (pinned +1d 기대값 02-22..03-01)
soloRelative +1M               live=2024-03-21..2024-03-31 intent={"kind":"relativeOffset","offset":{"year":0,"month":0,"week_of_year":0,"day":60}} replay=2024-03-21..2024-03-31 OK   (pinned +1M 기대값 03-21..03-29)
```

- day 브리지는 시작일만 보존한다. pinned 기간(9일)과 baseline 기간(11일)이 다르면 종료일이 +2일 움직인다.
- 불변식은 유지된다. 사용자가 보는 윈도가 바뀌는 것이 한계다. 설계 문구("현재 pinned 윈도에 delta 적용")와 실제 결과가 다르다.

## 6. 잔여 한계: day 브리지 후 anchor 수정

`node actual.js` (E):

```
anchor 2024-02-29              live=2024-03-24..2024-04-01 intent={"kind":"relativeOffset","offset":{"year":0,"month":0,"week_of_year":0,"day":32}} replay=2024-03-24..2024-04-01 OK
```

- month/year offset은 anchor 수정 후에도 portion 의미를 유지한다. day 브리지는 잃는다.
- `{day:32}`는 새 baseline에 그대로 더해져 late March가 아니라 03-24..04-01이 된다.

## 7. 클라이언트 재현 한계 (`ScheduleResolver.swift`는 수정 금지)

`swift /tmp/guide-shift-adv/client.swift` (앵커는 Firestore Timestamp instant):

- `TZ=Pacific/Auckland`, anchor `2024-01-31T12:00Z`: client late = `2024-02-21..02-29`, server = `2024-01-21..01-31`.
- `TZ=America/Los_Angeles`, anchor `2024-01-31T00:00Z`: client day6 = `2024-01-30..02-05`, server = `2024-01-31..02-06`.
- 원인: `ScheduleResolver`는 device timezone `Calendar`, 서버는 UTC getter를 쓴다. baseline이 먼저 갈라진다.
- target `{day:20}`, distance +3M, anchor 2024-01-31: client `2024-05-20..05-26`, server `2024-04-20..04-26`. `alignedStart`(nextDate)와 `alignTarget`(같은 달 day 지정)이 다르다. 현재 번들의 target rule은 base day 1이라 이 불일치는 미발생, 새 rule에서 발생한다.
- `ScheduleResolver.resolveWindow`(표시 경로)는 여전히 끝점에 offset을 적용한다: late Feb +1M = `03-21..03-29`, 서버 설계는 `03-21..03-31`. production 호출자는 없고 테스트만 호출한다.
- DateComponents 합성 순서는 6/6 케이스에서 서버와 일치했다(`order.swift`). 이 부분은 위험 없음.

## 8. 판정

서버 불변식은 앵커가 해석되는 케이스에서 성립한다. 그러나 구현은 `none` intent에 핀 브리지를 적용해 월 의미를 잃고, school_entry_date 앵커 기준이 경로마다 달라 1일 이동이 6개월 점프를 만든다. 앵커가 없으면 불변식을 조용히 깨뜨린다.

RULING: design breaks at soloRelative month shift on an unshifted Guide Todo (intent none): 2024-01-31 +1M → 2024-02-29, then -1M → 2024-01-29 (expected 2024-01-31).
