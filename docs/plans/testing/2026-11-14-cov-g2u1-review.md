# cov-g2u1 코드 리뷰 보고서 — Guide 구독 해제/재구독(U1)·업그레이드 승인/트리거(G2)

> 문서 분류: 독립 리뷰 보고서
> 작성일: 2026-11-14
> 리뷰 대상: `git diff $(git merge-base dev/build HEAD)..HEAD` @ `81622ba` (브랜치 `cov-g2u1`)
> 리뷰어: 독립 에이전트 (레인 저자와 다른 신원)
> 판정: **APPROVE** (codeQualityStatus: **WATCH**)

## 1. 검증 방법 (직접 확인한 것)

리뷰어는 레인 보고서와 작업 지시를 신뢰하지 않고 아래를 직접 확인했다.

- 전체 diff 재검독: 리뷰 중 head가 `75c239b` → `81622ba`로 이동해, 이동 후 diff를 다시 읽었다.
  최종 범위는 8파일, `+892/−184`.
- 제품 소스 변경 없음 확인: `parentodo-ios/Parentodo/Sources/`에는 diff가 전혀 없다.
  `functions/src` 변경은 `guideUpdatedHandler`의 `index-notifications.js` → `guide-upgrade-trigger.js`
  순수 이동(본문 바이트 동일)이고, dev/prod 등록 표면과 에뮬레이터 등록은 그대로다.
  두 실험적 store 수정(`3ceb393`, `377c8fc`)은 커밋 `b8c1f9f`, `1c856f5`로 정확히 revert됐다.
- 증거 로그 직접 열람:
  - `/tmp/cov-g2u1-x6-resubscribe.log`: `Test run with 3 tests in 1 suite passed after 3.869 seconds`
    확인. 로그 말미의 `EXIT=5`는 구버전 `xcodebuild-test.sh`가 Swift Testing 통과 뒤 마지막
    XCTest `Executed 0 tests` 요약을 카운트로 읽는 파서 버그다. coordinator가 dev/build
    `85c348d`에서 수정했음이 확인되며, 테스트 결과 자체는 통과다.
  - `/tmp/cov-g2u1-x7-g2.log`: 중간 실패 런으로, **폐기(superseded) 판정에 동의한다.**
    4개 이슈가 모두 테스트 측 결함이었다: 승인 테스트의 하드코딩 done-row window 기대값
    (2024-01-15 vs 관측 2024-01-14 — 구현 미러 상수), 같은 버전 재승인 시도에서 나온
    `.invalidPayload`, 실제 승인 없이 v1 구독만 merge한 가짜 stale seed. 이 세 가지는 모두
    `81622ba`의 테스트 측 수정(보존 행을 승인 전 상태와 비교, 진짜 승인으로 stale revision seed)
    으로 제거됐고, 이는 `git show 81622ba`로 실패 지점과 대조해 확인했다.
  - `/tmp/cov-g2u1-x8-g2.log` (19:14, `81622ba` 코드로 실행): 말미 `** TEST SUCCEEDED **`,
    `Test run with 12 tests in 3 suites passed after 5.344 seconds` — stale 재조회, 승인
    finalizer, 부분 실패, queued 재시도, Mock suite 전부 통과. G2의 최종 근거는 x8이다.
  - `/tmp/cov-g2u1-fn-trigger.log`: `tests 1, pass 1, fail 0, EXIT=0` 확인. 로그 본문에서
    비critical/동일/감소 버전 skip 3회, 적용 1회(`completedCount: 2`), 재호출 `results: []`까지 확인.
- 게이트 직접 실행 (head `81622ba`): `check-split-equivalence.js` → exit 0
  (1244 test name 전부 커버, 중복 suite 없음), `check-modularity.js` → exit 0.
- x7 → x8 인과: `81622ba` diff가 x7의 정확한 실패 원인 3개를 고치는 테스트 측 수정임을 대조 확인.

## 2. 계약 적합성 (U1 / G2)

### U1 (`TodoRepositoryGuideResubscribeIntegrationTests.swift`)

- 해제 상태를 patch로 만드는 기존 코드가 제거되고 실제 `repo.unsubscribeGuide`를
  `fetchGuides`로 얻은 `GuideRecord`로 실행한다. 서버 `unsubscribed_at`/`active == false`/
  `guide_version` 유지를 단언한다 (handoff 8-1 충족).
- 완료 기록 보존: 해제 전 `status/completed_at/completed_by`를 merge로 심고, 해제 직후와
  재구독 직후 두 번 모두 동일 값 유지를 단언한다. 재구독 뒤 구독 문서 1개, 같은 Todo ID 집합.
- 누락 Todo 보충은 별도 fixture 테스트(`resubscribingUpgradedGuideBackfillsMissingTodo`)로
  분리됐고, 기존 Todo는 v1 유지 + 보충 Todo만 v2인 기존 계약을 유지한다 (handoff 8-2).
- 늦은 스냅샷 테스트(`lateSnapshotKeepsUnsubscribedTodosHidden`)는 조정자 계약 노트대로
  **구독 행** 기준이다: 해제 후 `store.activeGuides`의 해당 레코드 `unsubscribedAt != nil`,
  마커 Todo 제목 변경 + 구독 `updated_at` 변경으로 늦은 스냅샷을 유발한 뒤에도 유지,
  완전히 새로운 `lateStore` 초기 로드에서도 유지. 서버 Todo는 Set 일치로 **보존**만 단언하고
  부재를 단언하지 않는다 (handoff 8의 "모든 Todo가 사라졌다 재등장을 기대하지 않음" 준수).
  대기는 100ms 폴링 + 15/30초 상한의 실제 상태 술어 대기라 fixed-sleep이 아니다.
- 알려진 잔여 동작(acknowledged guide-create projection이 store.todos에 Todo를 잠시 재합침)은
  레인 보고서 §4.1에 후속 후보로 정직하게 기록돼 있고, 이번 계약은 위반하지 않는다.

### G2

- `approvedGuideUpgradeReachesAuthoritativeListener`: 실제 `repo.approveGuideUpgrade` →
  operation 처리 → 서버 finalizer → `listenToTodos` authoritative listener까지 연결.
  구독 v2/pending null/active_generation 존재, 이동 행 v2+새 기간, 완료 행 보존(status,
  completed_at, v1 기간 — 승인 전 상태와 비교), pinned 행 보존(shift_intent) 단언은
  handoff 9-2 계약과 일치한다.
- 실패 경로 3종(부분 실패, stale 재조회, queued 재시도)이 별도 suite에서 실제 경계
  (에뮬레이터) + fake API로 분리돼 있다. 재시도 커버리지는 queued-retry 테스트의 실제 서버
  재제출과 functions 테스트의 replay 단언이 담당한다 (handoff 9-2).
- `guideUpdatedHandler` 트리거 매트릭스: 비critical/동일/감소 → skip, critical 증가 → 적용 1회,
  `version`/`guide_version` 두 shape, 재호출 idempotent. handoff 9-3 충족. 새 emulator trigger
  등록 없음 (handoff 9-4의 "등록 추가 시 구분 리뷰" 요건상 추가하지 않은 선택이 옳다).
- 실제 이벤트 전달 미검증은 레인 보고서 §9에 남겨뒀다 — handoff 9-4가 허용한 처리다.

## 3. 발견 사항

### CRITICAL

없음.

### HIGH

없음.

### MEDIUM

- **M1 — 레인 보고서 §3의 재시도 서술이 HEAD와 불일치.** 보고서는
  `approvedGuideUpgradeReachesAuthoritativeListener`가 "같은 요청 재시도: 서버 idempotent
  replay로 Todo 집합과 버전이 그대로다"라고 쓰지만, 해당 재시도 블록은 `81622ba`에서
  이 테스트에서 제거됐다 (파일에 `approveGuideUpgrade` 호출은 1회만 남음, 77행).
  재시도 커버리지 자체는 실패 suite의 queued-retry 테스트와 functions replay 단언으로
  남아 있어 커버리지 공백은 아니지만, 보고서가 HEAD에 없는 단언을 근거로 서술한다.
  보고서 갱신 필요 (본 리뷰는 보고서를 수정하지 않는 범위 제한이 있어 지적만 한다).
- **M2 — base 단언 2개가 재작성에서 삭제됨.** `approvedGuideUpgradeProjectionIsReadable`
  재작성에서 base의 `#expect(todo.guideId == guideId)`와
  `try todo.persistenceContract.validatePersistence()`(base 85, 96행)가 빠졌다.
  suite의 다른 테스트가 실제 디코딩을 listener로 검증해 완화되지만, persistence 계약 검증이
  이 경로에서 사라진 것은 손실이다. 후속으로 되살릴 것을 권한다.
- **M3 — 전체 `dmv2-emulator.integration.test.js` 재실행 무효 2회.** 포트 5061 blocked-port,
  에뮬레이터 60초 제한 초과로 환경 문제로 판정됐고 신규 테스트는 개별 실행으로 통과했지만,
  파일 전체 regression은 이 레인에서 증명되지 않았다. 보고서 §6/§9에 정직히 기록돼 있다.

### LOW

- **L1 — suite별 green 런이 1회씩.** 이전 실패(x1–x4)는 수정 전 과강한 단언(해제 Todo 부재
  강요)에 의한 결정적 실패, x5는 빌드 중 kill(EXIT=137)로 flake 증거는 없지만 반복 안정성
  증명은 없다.
- **L2 — projection 테스트의 seed-then-read 성격.** fixture를 심고 읽어 되돌려보는 구조라
  부분적으로 자기충족적이나, base에 있던 테스트의 이름/함수 유지 의무(ParentodoTests
  AGENTS.md) 때문에 의도적 유지다. 읽기/정렬/디코딩 계약 검증으로서 가치는 있다.
- **L3 — `customTodoFields` fixture 사전이 장황함.** REST patch로 Todo 문서를 만들기 위한
  최소 필요라 허용 범위.

## 4. 스킬 관점 점검 (remove-ai-slops / programming)

`remove-ai-slops` 및 `programming` 스킬 파일은 이 환경에서 로드 불가였다
(스킬 디렉터리에 해당 스킬이 없음). 대신 과적합/슬롭 기준을 지시서에 명시된 문서 기준으로
적용해 점검했다. 결과:

- 삭제 전용 테스트, "제거 요청만 검증"하는 테스트, 동어반복 테스트: 없음.
  모든 신규/수정 테스트는 실제 경계(에뮬레이터 Firestore, 실제 repository 연산)에 대한
  긍정적 동작을 단언한다.
- 구현 상수를 거울처럼 반복하는 테스트: 없음. 오히려 `81622ba`가 하드코딩 window 기대값을
  "승인 전 상태와의 비교"로 바꿔 보존 의미의 단언으로 강화했다 (x7 실패의 원인이었던
  구현-미러 상수를 제거한 올바른 수정).
- 목표에 불필요한 production 파싱/정규화 추가: 없음. functions 변경은 순수 이동이고
  새 파싱/검증 코드는 없다. 테스트 전용 backdoor(제품 코드에 테스트 분기 추가)도 없다.
- untyped escape hatch, 불필요한 추상화: 없음. fixture helper 1개 파일은 3개 suite의
  공통 준비 코드로 정당하다.

두 스킬 관점에서 위반 사항 없음.

## 5. 판정 근거 요약

- 계약(U1 구독 행 기준 늦은 스냅샷 + Todo 보존, G2 실제 승인 경계 + 트리거 매트릭스) 충족.
- 제품 소스 무변경, revert 완결, 게이트 2종 exit 0 (리뷰어 직접 실행).
- 최종 근거: iOS U1 x6 green, iOS G2 x8 green(12/12), functions trigger tests 1 pass 1.
- x7은 테스트 측 결함(구현-미러 상수, 가짜 stale seed)으로 폐기된 중간 런이며, `81622ba`의
  수정이 정확히 그 원인을 제거했음을 diff 대조로 확인했다.
- EXIT=5는 구버전 러너 카운트 파서 버그로 확인됐고 coordinator가 dev/build `85c348d`에서
  수정했다. 레인 보고서 §6은 x6/x8 원문 줄을 기록한다.

## 6. 승인 조건 (WATCH 유지 사유)

머지 전 필수는 아니지만 후속 처리 권고:

1. 레인 보고서 §3 재시도 문구를 HEAD에 맞게 갱신 (M1).
2. `persistenceContract.validatePersistence()`와 guideId 단언의 복원 검토 (M2).
3. `dmv2-emulator.integration.test.js` 파일 전체 재실행 (M3) — 포트 offset 문제 해결 후.
4. trigger의 실제 이벤트 전달 검증은 별도 과제로 유지 (보고서 §9 기록대로).
