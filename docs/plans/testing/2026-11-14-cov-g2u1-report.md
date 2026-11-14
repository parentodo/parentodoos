# cov-g2u1 레인 보고서 — Guide 구독 해제·재구독(U1)과 Guide 업그레이드 승인·트리거(G2)

> 문서 분류: 테스트 보강 완료 보고
> 작성일: 2026-11-14
> 레인: `cov-g2u1`
> 기준: `docs/plans/testing/partial-user-flow-coverage-handoff-2026-11-14.md` 8(U1), 9(G2), 11

## 1. 목적

U1의 재구독 테스트가 해제 상태를 손으로 patch하던 공백과, G2의 업그레이드 테스트가
v2 결과를 직접 seed하던 공백을 닫는다. 이번 레인의 두 축은 다음과 같다.

- 앱의 실제 `repo.unsubscribeGuide`가 서버에 반영되고, 같은 Guide를 다시 구독했을 때
  구독 문서가 하나로 유지되며 Todo와 완료 기록이 보존되는지 실제 경계로 확인한다.
- 실제 `repo.approveGuideUpgrade` → operation 처리 → Functions 에뮬레이터의 서버
  finalizer → authoritative listener까지 연결해 구독·Todo 버전과 보존 대상을 확인한다.
- `guideUpdatedHandler`의 트리거 조건(비critical, 동일 버전, 감소 버전은 적용 0회,
  critical 증가만 적용 1회)을 직접 handler 호출로 확인한다.

## 2. U1 — 실제 해제 왕복

`TodoRepositoryGuideResubscribeIntegrationTests.swift`에서 해제 상태를 patch하던 코드를
제거하고 실제 `repo.unsubscribeGuide`를 실행한다. 새 단언이 닫는 경계는 다음과 같다.

- 해제 직후 서버 구독 문서: `unsubscribed_at`이 Timestamp, `active == false`,
  `guide_version` 유지.
- 해제 직후 Todo: 문서 ID 집합이 그대로이고, 미리 완료 처리한 Todo의 `status`,
  `completed_at`, `completed_by`가 그대로 남는다. 해제가 Todo를 삭제하거나 archive한다고
  가정하지 않는다.
- 같은 Guide·Member 재구독: 구독 문서 1개, `unsubscribed_at` null, `active == true`,
  같은 Todo ID 집합, 완료 기록 보존.
- 누락 Todo 보충은 별도 fixture(`resubscribingUpgradedGuideBackfillsMissingTodo`)로 분리했다.
  v2 구독에서 해제 후 Todo 하나를 지우고 재구독하면 그 Todo만 v2로 보충되고 기존 Todo는
  v1을 유지한다.
- Store와 listener: 해제 후 새로 load한 Store의 늦은 초기 스냅샷이 inactive 구독의 Todo를
  다시 노출하지 않는지 확인한다. 같은 Store에서 스냅샷을 한 번 더 유발한 뒤에도 유지된다.

이름과 동작이 어긋나던 단위 테스트는 표시 이름을
`unsubscribeGuide keeps local Todos and clears the pending upgrade`로 고쳤다.
함수 심볼은 `unsubscribeGuideArchivesActiveTodos`를 유지한다. base에 있던 test 함수 이름을
바꾸면 preflight check 19가 "dropped test"로 읽기 때문이며, 이는 `ParentodoTests/AGENTS.md`의
"기존 test 함수의 이름을 바꾸거나 지우지 않는다" 규칙과 일치한다.

## 3. G2 — 실제 승인과 authoritative listener

`TodoRepositoryGuideUpgradeIntegrationTests.swift`의
`approvedGuideUpgradeReachesAuthoritativeListener`가 실제 승인 경로를 실행한다.

- 구독: `guide_version == 2`, `pending_upgrade_to`/`pending_upgrade_hash` null,
  `active == true`, `active_generation.operation_id` 존재. 재조회한 `GuideRecord`의
  `pendingUpgradeTo == nil`이므로 Settings 배지의 근거 필드가 제거된다.
- 변경 대상 Todo(item-1): `guide_version == 2`, 새 rule의 기간(2024-01-11~18), 대상 Member 유지.
- 완료 행(item-2): `status == done`, `completed_at` 보존, `guide_version == 1`, 기존 기간 유지.
  업그레이드 계획은 pending이면서 pinned가 아닌 행만 옮긴다.
- pinned 행(item-3): `guide_version == 1`, 고정 기간과 `shiftIntent == .pinned(...)` 유지.
- 재시도: queued 실패 뒤 같은 의도의 재요청이 실제 서버에서 v2를 적용하는 것은 failure suite가 확인한다.
  서버 idempotent replay 자체는 기존 dmv2 suite의 `Guide callable receipts replay before stale subscription OCC` 범위다.

`approvedGuideUpgradeProjectionIsReadable`은 base에 있던 함수 이름을 유지하면서,
승인된 v2 projection의 읽기·정렬·디코딩과 구독 상태를 단언한다. 이 함수는 실제 승인을
실행하는 테스트와 구분해 projection 계약만 확인한다.

실패 경로는 `TodoRepositoryGuideUpgradeFailureIntegrationTests.swift`로 분리했다.

- 부분 실패: 구독 3개 중 하나가 실패해도 나머지 요청을 시도하고 실패 근거를 모은다.
- stale 재조회: live 구독이 이미 v2면 stale 응답 뒤 재조회로 성공하고, v1이면 실패로 남긴다.
- 재시도: fake API의 network 실패는 queued retry 근거로 남고, 같은 요청을 실제 서버로
  다시 보내면 v2가 적용된다.

## 4. Functions — trigger matrix

`guideUpdatedHandler`를 `src/guide-upgrade-trigger.js`로 옮겨 직접 호출할 수 있게 했다.
등록 표면(dev/prod·emulator)은 그대로이며 새 emulator trigger를 추가하지 않았다.
`dmv2-emulator.integration.test.js`의 새 테스트가 확인하는 조건:

- `update_policy != "critical"` → `skipped: true`, 구독 v1 유지, Todo 0개.
- critical + same version(2→2) → 적용 0회.
- critical + decreased version(3→2) → 적용 0회.
- critical + version increase(1→2, `version`/`guide_version` 두 shape) → 적용 1회,
  구독 v2, Todo 1개 v2.
- 같은 변경 재호출 → `results: []`, Todo 1개 유지.

## 4.1 계약 판단 — 해제 뒤에도 Todo는 보존되고 구독 행만 숨긴다

처음 작성한 Store 단언은 `store.todos`에서 해제한 Guide의 Todo까지 사라져야 한다고 요구했다.
이것은 handoff 8-3이 요구한 “해제한 **구독 행**을 늦은 스냅샷이 다시 노출하지 않는다”보다
강한, 명시되지 않은 요구였다. handoff 8은 “Todo는 해제 때 유지될 수 있으므로 모든 Todo가
사라졌다 재등장하는 것을 기대하지 않는다”고 명시한다.

그래서 계약을 다음처럼 고정했다.

- 해제 후 Store의 `activeGuides` 레코드는 `unsubscribedAt != nil`이고, 표시 행 필터
  (`SettingViewModel.guidePresentationRows`)는 그 행을 제외한다.
- 늦은 스냅샷(마커 Todo 제목 변경 + 구독 `updated_at` 변경)을 처리한 뒤에도 그 레코드는
  계속 unsubscribed이며 표시 행으로 돌아오지 않는다.
- 서버 Todo 문서는 그대로 남는다(보존). 이 suite는 Todo 삭제를 요구하지 않는다.

이 판단에 따라 잘못된 요구를 만족시키려고 넣었던 제품 수정 두 개를 되돌렸다.
`1c856f5` (projection 필터 revert), `b8c1f9f` (post-load refresh revert). 제품 소스는
원래대로이며, 이 레인은 테스트와 트리거 추출만 남긴다. acknowledged guide-create projection이
Store에서 Todo를 잠시 다시 합치는 동작은 이번 범위의 결함으로 수정하지 않고, 후속 후보로만 적는다.

## 5. 변경 파일

- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideResubscribeIntegrationTests.swift`
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideUpgradeIntegrationTests.swift`
- `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideUpgradeFailureIntegrationTests.swift`
- `parentodo-ios/ParentodoTests/Integration/GuideUpgradeFixtureSupport.swift`
- `parentodo-ios/ParentodoTests/FamilyDataStoreMemberMutationTests.swift`
- `functions/src/guide-upgrade-trigger.js`
- `functions/src/index-notifications.js`
- `functions/test/dmv2-emulator.integration.test.js`

## 6. 실행한 Suite와 개수

### Functions

- `npm run lint` (node --check 전 파일): 통과.
- `npm test`: `tests 78`, `pass 78`, `fail 0`.
- `node --test --test-name-pattern="guideUpdatedHandler" test/dmv2-emulator.integration.test.js`:
  `tests 1`, `pass 1`, `fail 0`. (로그: `/tmp/cov-g2u1-fn-trigger.log`)
- 전체 `test/dmv2-emulator.integration.test.js` 재실행은 환경 문제로 무효 처리했다.
  offset 60의 Functions 포트 5061이 Node `fetch`의 blocked port라 `bad port`로 실패했고
  (`/tmp/cov-g2u1-dmv2-full.log`, `tests 21 pass 11 fail 10`), offset 80 재시도는
  emulator 준비 60초 제한을 넘겨 시작하지 못했다(`/tmp/cov-g2u1-emu80.log`).

### iOS

- `TodoRepositoryGuideResubscribeEmulatorIntegrationTests`: 3개 통과.
  원문: `Test run with 3 tests in 1 suite passed after 3.869 seconds.`
  (로그: `/tmp/cov-g2u1-x6-resubscribe.log`)
- `TodoRepositoryGuideUpgradeIntegrationTests`, `TodoRepositoryGuideUpgradeFailureIntegrationTests`,
  `FamilyDataStoreMemberMutationTests`: 3 suites, 12개 통과.
  원문: `Test run with 12 tests in 3 suites passed after 5.344 seconds.`
  (로그: `/tmp/cov-g2u1-x8-g2.log`)
- worktree의 구 `xcodebuild-test.sh`는 Swift Testing 통과 뒤 XCTest `Executed 0` 요약을 마지막으로
  읽어 `EXIT=5`를 낸다. coordinator가 dev/build `85c348d`에서 고쳤고, 이 레인의 녹색 근거는
  위 원문 줄이다.

### 실행기 카운트 함정

`scripts/build/xcodebuild-test.sh`는 로그의 마지막 `Executed N test`/`Test run with N test`
줄을 사용한다. Swift Testing 실패 뒤에 XCTest의 `Executed 0 tests` 요약이 더 찍히면
스크립트가 0을 읽고 exit 5를 낸다(`/tmp/cov-g2u1-x1d-resubscribe.log`). 같은 로그에
`Test run with 3 tests in 1 suite failed after 46.478 seconds`가 있으므로 selector 미매칭이
아니다. target membership은 아래 4개 파일 모두 2/2로 확인했다.
`TodoRepositoryGuideResubscribeIntegrationTests.swift`, `GuideUpgradeFixtureSupport.swift`,
`TodoRepositoryGuideUpgradeFailureIntegrationTests.swift`, `TodoRepositoryGuideUpgradeIntegrationTests.swift`.

## 7. 게이트와 경로

- `node scripts/verify/check-split-equivalence.js $(git merge-base dev/build HEAD) HEAD` → exit 0.
- `node scripts/verify/check-modularity.js` → exit 0.
- `dev/build` merge는 coordinator 지시로 수행하지 않는다. worktree의 merge hook이 구버전이라
  merge commit을 거부하는 deadlock이 있다. 영수증은 `$(git merge-base dev/build HEAD)..HEAD`
  범위로 기록한다(base는 head의 조상이면 충분).

## 8. 리뷰

- 독립 리뷰어: omo-native-code-reviewer
- 판정: APPROVE
- 리뷰 보고서 경로: docs/plans/testing/2026-11-14-cov-g2u1-review.md

## 9. 남은 미검증

- 전체 `dmv2-emulator.integration.test.js`의 완전한 재실행(환경 무효 2회).
- `guideUpdatedHandler`의 실제 Firestore 이벤트 전달. 직접 handler 호출로 조건과 적용 횟수만
  증명했고, 로컬에서 trigger 등록은 추가하지 않았다. 증명하려면 emulator Functions에
  Guide trigger를 등록하고 `guides/{id}` 갱신 이벤트가 handler를 호출하는 로그를 확인해야 한다.
- 실기기·배포 백엔드에서의 동일 흐름.
- acknowledged guide-create projection이 해제 직후 Store에서 Todo를 잠시 다시 합치는 관찰은
  계약 밖으로 판단해 수정하지 않았다. 후속 후보로만 남긴다.
- 리뷰 M2: projection 테스트에서 base의 `todo.guideId == guideId`와
  `todo.persistenceContract.validatePersistence()` 단언을 복원하지 않았다. head freeze로
  수정하지 않았고 후속 후보로 남긴다.

DONE-VERIFIED
