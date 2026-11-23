> 보관됨 (2026-11-22): 끝난 리뷰 기록. blocker 2건은 [[adr/0002-civil-guide-anchor-on-subscription]]과 현재 코드로 해소. 현재 기준: [[policies/domain/schedule-shift-rules]]

# Guide 이동 재현 리뷰 (2026-11-14)

## 범위

- worktree `shiftfix-api`, 범위 `d74b6e3c..HEAD` (커밋 15개, 파일 13개). 전체 diff를 읽었다.
- 리뷰어는 저자가 아니다. 서버 pin, 클라이언트 pin, 교차 언어 재현을 직접 실행했다.

## 실행한 명령과 출력

1. `cd functions && node --test test/lifecycle.test.js` → tests 46, pass 46, fail 0.
2. `cd functions && npm test` → tests 87, pass 87, fail 0.
3. `node scripts/verify/check-modularity.js` → `[modularity] every file is inside its domain budget`, exit 0.
4. red 확인(서버): base `d74b6e3c`의 `functions`를 `/tmp/shiftfix-old`에 풀고 새 `test/lifecycle.test.js`로 실행 → tests 46, pass 37, fail 9. pin 테스트 9개가 전부 실패했다.
5. 서버 불변식 fuzz: 실제 `planChainShiftCommit`/`resolveWindow`로 4,000 시퀀스 실행(portion·week·target·pinned bridge 포함). 재현 검사 10,199회, `failures=0`.
6. Swift pin suite: `./scripts/build/build-slot.sh run --keep-derived-data -- ... -only-testing:ParentodoTests/ScheduleShiftReplayPinTests` → `EXECUTED=9 RESULT=pass` (Executed 9 tests, 0 failures). 사용한 시뮬레이터 `01B3A6E4`는 `xcrun simctl shutdown`으로 종료했다.
7. `swiftlint lint` 변경한 Sources 4개 파일 → 0 violations. 파일 길이 348/306줄은 주석 제외 기준으로 예산 안이다.
8. 교차 언어 재현: 실제 Swift 모델 소스(`ScheduleResolver*`, `ScheduleShiftService`, `DataModelSchedulePolicy`, `TodoRecords` 등)를 `/tmp`에서 컴파일하고, 실제 `functions/src`를 같은 입력으로 실행했다.

## 발견

1. BLOCKER — target rule에서 클라이언트 미러 baseline이 서버와 한 달 다르다.
   - 입력: anchor `2016-06-15T12:00Z`, rule `{distance:{year:8}, target:{day:10}, window_duration:{day:14}}` (번들 `us_ca_g8_02`와 같은 모양).
   - 클라이언트 `ScheduleResolver.resolve`(`alignedStart`, next matching day): base `2024-07-10..07-24`, +1M `2024-08-10..08-24`.
   - 서버 `resolveWindow`(`alignTarget`, 같은 달 day 지정): base `2024-06-10..06-24`, +1M `2024-07-10..07-24`.
   - 번들에 target rule이 22개 있다. base day(생일 day)가 target day보다 크면 생긴다. 설계 노트의 "현재 번들 target rule은 base day 1"은 생일 1일 케이스만 본 것이다.
   - 불변식의 "미러가 서버와 같은 윈도" 조항 위반. Swift pin에 target rule 케이스가 없다.

2. BLOCKER — 앵커 날짜를 기기 시간대로 해석한다.
   - 같은 instant `2026-01-31T15:00Z` + day0: 클라이언트 `TZ=Asia/Seoul` base `2026-02-01`, +1M `2026-03-01`. 서버 base `2026-01-31`, +1M `2026-02-28`.
   - 온보딩 `OnboardingFlowViewModel.dateFormatter`에 timeZone이 없고 `Timestamp(date:)`로 저장한다. 한국 사용자의 생년월일은 로컬 자정 = 전날 `15:00Z`다. `ScheduleResolver`는 device calendar, 서버 `addCalendarComponents`는 UTC getter를 쓴다.
   - day 브리지(pinned→relative)의 day 수도 같이 갈린다. 서버 row가 덮어써 데이터는 서버 값으로 남지만 미러 계약은 깨진다.

3. NIT — `incomplete_guide_anchor`가 `commitChainShiftCallable`의 error mapping에 없다. `internal`로 떨어져 사유가 사라진다(fail-closed 자체는 동작).

4. NIT — `commitChainShift`의 anchor lookup은 `owner_member_id`/`member_id`가 없는 `anchor_ref`를 조용히 건너뛴다(`.filter(Boolean)`). 그 Todo는 순차 이동 + 누적 intent로 남는다. subscriptions.js가 항상 owner를 써서 현재는 잠재 구멍이다. 또 pinned Todo의 앵커 실패도 전체 shift를 막는다(불필요한 거부).

5. NIT — 서버 pin은 단일 Todo만 본다. chain 후속 Todo의 replay와 `commitChainShift`의 `incomplete_guide_anchor` 트랜잭션 경로는 실행 검증이 없다. `shiftOnce`는 존재하지 않는 `anchorRulesByTodoId` 인자를 넘긴다.

6. NIT — 클라이언트 `scheduleAnchorDate`는 서버의 `member.school_entry_date` fallback을 반영하지 않는다(iOS 모델에 필드 없음). 현재 쓰기 경로가 없어 잠재.

7. NIT — `ScheduleEditViewModel+Execution.swift:199`는 anchorDates 없이 `shiftSolo`를 호출한다. 결과를 버리는 검증 경로여서 사용자 영향은 없고, 레인 보고서에 기재되어 있다.

8. NIT — 문서: `2026-11-14-guide-shift-replay-design.md`의 "target rule은 base day 1" 문장은 1번처럼 틀렸다. 1번 수정과 함께 고쳐야 한다.

## 실행하지 못한 것

- Firebase emulator 통합 테스트(`npm run test:emulator`): 실행하지 않았다. 에뮬레이터 인프라가 필요하고 레인 보고서도 미실행으로 남겼다.
- 이전 클라이언트 코드에서 Swift pin red: 실행하지 않았다. 리포 파일을 수정하지 않는 조건이라 클라이언트 코드를 revert할 수 없었다. 서버 pin red는 4번에서 실행 확인했다.
- `verify-arch.sh` 전체: 실행하지 않았다. SwiftLint와 modularity만 돌렸다.

VERDICT: REQUEST_CHANGES
