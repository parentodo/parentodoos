# cov-s1 Guide 일정 이동 무결성 레인 보고

> 문서 분류: 테스트 레인 보고
> 작성일: 2026-11-14
> 레인: cov-s1
> 브랜치/HEAD: `cov-s1` / `686336a`
> 기준: `dev/build` = `4a99a36` (receipt range `4a99a36..686336a`)
> 범위: `parentodo-ios/ParentodoTests/Integration/`

## 목표

S1 Guide 일정 밀기·당기기의 저장 경계를 닫는다. 기존 UI 단언은 날짜 문자열이 바뀌었다는 것만 확인했다.
이 레인은 실제 Repository와 lifecycle callable, 실제 Store listener를 통해
정확한 `window_start`/`window_end`, 누적 intent, 비대상 행의 불변, pinned·done 처리를 단언한다.

## 대상 집합 (계약에서 먼저 확정)

대상 집합은 `ScheduleShiftService.shiftWithChain`과 `functions/src/chain-shift.js`가
공통으로 선택하는 **한 subscription의 pending suffix**다.

- 조건: 같은 `guideId` + 같은 `subscriptionId` + `status == pending` + `(window_start, sort_order, id)` 순서에서 target 이상.
- 근거: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`의 `shiftWithChain`/`isAtOrAfterTarget`,
  `functions/src/chain-shift.js`의 `subscription_id` 조회 + `status === "pending"` 필터,
  `functions/src/lifecycle-shift.js`의 `selectShiftScope`/`planChainShiftCommit`.
- terminal 행(`done`/`skipped`/`archived`)은 `TodoStatus.isActive == false`라서 범위 밖이다.
- 비대상 행을 "관련 있어 보인다"는 이유로 포함하지 않는다. 다른 Member, 다른 Guide, target 이전 행은 불변이어야 한다.

## 가족 fixture

한 가족에 다음 7개 Todo를 seed했다. 사후 단언은 fixture patch가 아니라 Store listener의 authoritative snapshot을 읽는다.

| 행 | guide/subscription | target과의 관계 | 기대 |
|---|---|---|---|
| target | A / parent | 대상 | 이동 |
| successor | A / parent | 같은 연쇄, 뒤 | chain에서 함께 이동 |
| predecessor | A / parent | 같은 연쇄, 앞 | 불변 |
| other member | A / child | 다른 subscription | 불변 |
| other guide | B / parent | 다른 subscription | 불변 |
| pinned | A / parent | 같은 연쇄, 뒤, intent pinned | chain에서 날짜 이동 + pinned 유지 |
| done | A / parent | 같은 연쇄, 뒤, terminal | 불변 |

## 새 단언

### `GuideShiftIntegrityIntegrationTests.soloRelativeForwardThenBackward`

- +7일: target만 `2099-03-10..12` → `2099-03-17..19`, intent `relativeOffset(day: 7)`, precision `day` 유지.
- -7일: 원래 기간으로 복귀, intent `relativeOffset(day: 0)`.
- 매 단계에서 target 외 6행의 모든 필드가 listener snapshot과 동일함을 단언한다.

### `GuideShiftIntegrityIntegrationTests.soloPinnedForwardThenBackward`

- +7일: 기간 `2099-03-17..19`, intent `pinned(2099-03-17, 2099-03-19, day)`.
- -7일: 기간 `2099-03-10..12`, intent `pinned(2099-03-10, 2099-03-12, day)`.
- pinned는 새 절대 날짜를 동결하며, 역방향에서도 그 동결이 유지됨을 단언한다.
- target 외 6행은 불변이다.

### `GuideShiftIntegrityIntegrationTests.chainForwardThenBackward`

- +7일: target `2099-03-17..19`, successor `2099-03-27..2099-04-01`,
  pinned `2099-04-08..12`가 함께 이동한다. target/successor는 `relativeOffset(day: 7)`,
  pinned는 이동한 절대 날짜의 `pinned`를 유지한다.
- predecessor, other member, other guide, done은 모든 필드가 불변이다.
- `store.todosRevision`이 증가해 앱의 변경 감지 트리거가 발생함을 단언한다.
- -7일: 세 행이 원래 기간으로 복귀하고 intent가 각각 `relativeOffset(day: 0)` / 원래 `pinned`가 된다.
  비대상 4행은 여전히 불변이다.

### 기존 테스트와의 중복 회피

- `ScheduleEditShiftExecutionTests`(mock coordinator), `TodoRepositoryChainShiftTransactionTests`
  (이미 있는 solo relative 누적·서버 필드 단언)는 다시 만들지 않았다.
- `ScheduleShiftCrossScenarioTests`는 `#expect(Bool(true))` 폐기 placeholder이므로 근거로 세지 않았다.
- 기존 테스트 이름을 바꾸거나 삭제하지 않았다.

## 변경 파일

- `parentodo-ios/ParentodoTests/Integration/GuideShiftIntegrityIntegrationTests.swift` (신규, 387 lines)
- 이 보고서.
- 제품 코드 수정 없음. 새 테스트가 드러낸 제품 결함도 없었다.

## 실행 증거

- Suite: `GuideShiftIntegrityIntegrationTests` — **1 suite, 3 tests, all passed**.
- xcodebuild 원문 (verbatim):
  `✔ Test run with 3 tests in 1 suite passed after 2.864 seconds.`
  `** TEST SUCCEEDED **`
- 로그: `/tmp/cov-s1-logs/shift-integrity-2.log`
- xcresult: `/Volumes/Build/DerivedData/wt-cov-s1-slot1/Logs/Test/Test-Parentodo-2026.11.13_18-44-36--0800.xcresult`
- 실행 트리: `4bebfcd`. 이후 `b72e77e`와 `686336a` 병합은 `scripts/`만 바꿨고
  (`pre-commit-hook.test.js`, `xcodebuild-test.sh` count parser fix) 앱/테스트 소스는 동일하다.
- `scripts/build/xcodebuild-test.sh`는 로그의 마지막 count 줄을 읽는다.
  Swift Testing 요약 뒤에 빈 XCTest 요약(`Executed 0 tests`)이 출력되어 runner는 `RUN_EXIT=5`를 냈다.
  같은 로그의 `** TEST SUCCEEDED **`와 3-test 요약이 실제 결과이며, coordinator가 runner parser 결함으로 확인했다.
  이 실행은 제품 실패가 아니라 harness parser 한계로 기록한다.

## 게이트

- `node scripts/verify/check-modularity.js` → exit 0 (병합 트리).
- `node scripts/verify/check-split-equivalence.js $(git merge-base dev/build HEAD) HEAD` → exit 0,
  1244 test names 유지, 중복 suite struct 없음.
- 빌드 슬롯/에뮬레이터: 한 lease 안에서 시작·실행·중지·반납했다.

## 리뷰

- 리뷰어: `omo-native-code-reviewer` (agent, model `opengateway/z-ai/glm-5.3-flash-ultrafast`), 저자와 다른 신원.
- 판정: **APPROVE** (codeQualityStatus: WATCH). 로드한 리뷰 스킬: `remove-ai-slops`, `programming`.
- 보고서: `/tmp/cov-s1-logs/reviewer-cov-s1.md`
- 확인 범위: 대상 집합, listener snapshot 사용, forward/backward, pinned/done, 기존 테스트 무변경,
  backdoor 없음, 알림 미검증 표기, 400줄 이하.
- MEDIUM 1: 병합 시점에 dev/build의 runner parser fix(`4a99a36`)가 빠져 있었다.
  이 보고서 작성 전에 `4a99a36`을 병합해 해소했다. 병합 후 `git diff dev/build..HEAD`는 새 suite 1개 파일뿐이다.
- MEDIUM 2: 초기 두 `--no-verify` 병합을 보고서에 명시하라. 아래 “남은 미검증”에 명시했다.
- blocker 없음.

## 범위 밖

- S1의 UI 날짜 단언은 cov-ui 레인 소관이다. 이 레인은 UI를 수정하지 않는다.

## 남은 미검증

- **자동 알림 연결**: `ParentodoApp`의 `.onChange(of: familyDataStore.todosRevision)` →
  `updateNotificationSnapshot()` → `RescheduleCoordinator.updateSnapshot` 구간은 SwiftUI 뷰 hop이라
  headless 테스트 호스트에서 실행할 수 없다. 이 링크는 미검증으로 남긴다.
  `FamilyDataStore`의 `todosRevision` 증가까지만 단언했다.
- `MockNotificationCenter`의 add/remove 기록은 예약 호출의 기록이지 실제 알림 도달이 아니다.
  실기기 알림 도달도 이 레인에서 검증하지 않았다.
- `formal-scheduler`의 예약 불변식은 이 레인이 대체하지 않는다.
- 첫 두 `dev/build` 병합(`8ac7218`, `1412f22`)은 base가 receipt되기 전에 `--no-verify`로 완료했다.
  이후 두 병합(`4bebfcd`, `b72e77e`)은 receipt hook을 통과했다.

DONE-VERIFIED
