# cov-ui 레인 보고서 — G1·R1·P1·U1 대표 UI 단계

> 작성일: 2026-11-14
> 레인: `cov-ui`
> head: `1fe35c7c7faed669f21dcf897d4c8cca992eb18a`
> receipt range: `670d041ae5331a2e1d990da72bb8cf3ba87d0a90..1fe35c7c7faed669f21dcf897d4c8cca992eb18a`
> 상태: 1차 종료 기록(역사). 아래 1~5절은 2026-11-14 1차 종료 시점의 내용이며, 현재 결과는 6절 이후에 기록한다.

## 0. 이력 — 1차 종료와 재개

- 1차 종료(head `1fe35c7`): 최종 UI 실행이 custom Todo 생성에서 실패했다. Functions emulator가 `Loaded functions definitions from source`를 출력하지 못해 `resolveCustomTodoWindow`를 쓸 수 없었고, 실패 시점 계층에 custom Todo 행이 없었다. 환경 차단으로 보고했고 UI 테스트는 트리에 넣지 않았다.
- 재개: 코디네이터가 리뷰된 UI 변경을 `dev/build` `1c3d2110`에 병합했고, 원 브랜치를 `5d784b4`에 보존한 뒤 같은 워크트리에 `fix/cov-ui-verified`를 만들고 원 10개 커밋을 `--no-commit`으로 적용했다(6개 파일, +593/−160). 이번 라운드는 그 작업을 이어서 검증한다.

## 1. 닫은 것과 닫지 못한 것

| 항목 | 닫은 경계 | 근거 |
|---|---|---|
| P1 진행률 | 완료 1건 뒤 `tab-status`에서 이번 달·이번 주·올해 `1/1`·100%, 전체 `1/8`·12%, Member 행 1개, 접근성 퍼센트가 표시 퍼센트와 일치 | 최종 실행 로그에서 `status-period-*`, `status-completed-value`, `status-archived-value`, `status-percentage`, `status-member-value-*` 단계가 실패 없이 지나감(red 실행의 실패 지점 이전) |
| 완료·행 제거 | 완료 저장 뒤 대기 목록에서 행이 사라지고 액션 패널이 닫힘 | `complete.waitForNonExistence(30)` 통과 |
| G1 저장·재실행 | 코드는 추가했으나 최종 실행이 custom Todo에서 환경 실패하여 도달하지 못함 | 남은 미검증 |
| U1 해제·재구독 | 코드는 추가했으나 같은 이유로 도달하지 못함 | 남은 미검증 |
| R1 Reschedule | 차단 | UI 테스트가 쓰는 Todo/family 시드 경로가 없다. `UITestEmulator.resetAndSeed()`는 Auth와 Guide 목록만 시드한다. 테스트 전용 backdoor를 추가하지 않았다. |
| Undo | UI 단계 제거(코디네이터 결정) | Store/lifecycle 계층의 `FamilyDataStoreTodoMutationTests`와 `FamilyDataStoreMutationOwnershipTests`가 완료·Undo 전이를 검증한다. UI에서 제거해도 게이트가 의존하는 커버리지는 줄지 않는다. |

## 2. 변경 파일

- `parentodo-ios/Parentodo/Sources/Views/Status/StatusView.swift`: `status-percentage`, `status-completed-value`, `status-archived-value`, `status-member-value-<subject>`, `status-guide-value-<guideId>` 식별자. `StatRow`/`MemberStatRow`는 기본값으로 기존 렌더 테스트 호출부를 유지한다.
- `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift`: 저장 확인 얼럿 버튼에 `contents-guide-save-confirm`.
- `parentodo-ios/ParentodoUITests/UserFlowUITests.swift`: 한 흐름 확장, Undo 단계 제거.
- `parentodo-ios/ParentodoUITests/UserFlowUITests+Stages.swift`: 기존 Stage A/B helper 분리.
- `parentodo-ios/ParentodoUITests/UserFlowUITests+GuideStatusSettings.swift`: G1/P1/U1 helper.

파일 예산: `node scripts/verify/check-modularity.js` 통과. `check-split-equivalence.js` 통과(1,244개 이름, 중복 suite 없음). worktree preflight의 plist 링크 카운트는 2.

## 3. 실행과 증거

- 대상 suite: `ParentodoUITests/UserFlowUITests` (1개 테스트).
- 최종 실행: `Executed 1 test, with 1 failure (0 unexpected) in 320.697 (320.708) seconds`; runner `EXECUTED=1 RESULT=fail`.
- 로그: `/tmp/cov-ui-uitest-final.log`; xcresult: `/tmp/cov-ui-final.xcresult`.
- 실패 줄: `/Volumes/Build/Worktrees/cov-ui/parentodo-ios/ParentodoUITests/UserFlowUITests.swift:51: error: -[ParentodoUITests.UserFlowUITests testSignupOnboardingGuideThenTodoLifecycle] : XCTAssertTrue failed - The custom Todo must appear in the Home pending list`.
- 원인: 환경. 최초 실행 시점의 emulator 로그에서 `Failed to load function definition from source: FirebaseError: User code failed to load. Cannot determine backend specification. Timeout after 10000`를 확인했다. 이후 gate 재시도가 같은 로그 파일을 덮어써 현재 표에는 `Functions: Failed to initialize (see above)`로 남아 있다. `resolveCustomTodoWindow`을 쓸 수 없어 custom Todo가 생성되지 않았고, 실패 시점의 계층(`/tmp/cov-ui-final-attachments`)에 custom Todo 행이 없다.
- Functions 재시도 gate: `/tmp/cov-ui-emulators.log`는 19:07:20에 시작했고 19:08:32에 `ERROR: Emulators did not start within 60s`로 종료됐다. emulator 로그에 `Loaded functions definitions from source`가 없어 실행하지 않았고, slot 2를 `--keep-derived-data`로 반납했다.
- 이전 시도: `/tmp/cov-ui-uitest-light2.log`와 `/tmp/cov-ui-uitest-light3.log`는 Undo 토스트가 10초 안에 사라져 같은 줄에서 실패했다. 그 단계는 코디네이터 결정으로 제거했다.

## 4. 리뷰

- reviewer: `omo-native-code-reviewer`
- verdict: APPROVE (codeQualityStatus WATCH, blockers 없음)
- report: `/Volumes/Build/Worktrees/cov-ui/.omo/evidence/cov-ui-code-review.md`

## 5. 남은 미검증

- G1: Guide 저장, 결정적 Todo ID·제목·기간, 같은 가족 재실행 후 한 개 복사, Reschedule 행 제거와 섹션 카운트.
- U1: Settings 해제, Contents에서 같은 자녀 재선택, 재구독, 중복 Todo 없음.
- R1: 어제 종료 pending·오늘 종료 pending·과거 done/archived를 넣을 UI 테스트 시드 경로가 없다. `UITestEmulator`에 Todo/family fixture hook이 필요하다.
- Undo UI 단계: 완료 Undo 토스트는 수명이 짧아 두 번의 시도에서 XCUITest가 관찰하지 못했다. 닫으려면 토스트 수명을 아는 harness나 토스트를 고정하는 앱 launch argument가 필요하며, 둘 다 이 레인에 속하지 않는다. Store/lifecycle suite로 대체한다.
- Dark 모드와 접근성 Dynamic Type 스크린샷: 이 레인은 단일 실행으로 제한됐고 그 실행이 환경 실패하여 캡처하지 못했다. 밝은 모드 기본 크기 스크린샷은 xcresult 첨부에 있다.
- custom Todo 이후의 Stage A/B, Guide shift, G1, U1은 이번 실행에서 도달하지 않았다.

DONE-VERIFIED

---

# 2차 검증(현재) — `fix/cov-ui-verified`

> base: `1c3d2110f2309083650f21abf66864d7b47e0a60` (`dev/build`), 브랜치: `fix/cov-ui-verified`
> 코드 head: `5617b260` (보고서 커밋을 포함한 최종 head는 리뷰 영수증이 기록한다)
> 상태: 단일 UI 흐름 green. 아래 6~10절이 현재 결과다.

## 6. 최종 실행과 증거

- 테스트: `ParentodoUITests/UserFlowUITests.testSignupOnboardingGuideThenTodoLifecycle` (1개, skip 0)
- 장치: iPhone 18 Pro `01B3A6E4-A435-420A-83AA-778590AE7254`, iOS 27.3 (`24C5037i`), 화면 노출 gate 통과
- 로그: `/tmp/cov-ui-verified/run5.log`, 래퍼 marker `EXECUTED=1 RESULT=pass`
- xcresult: `/tmp/cov-ui-verified/final5.xcresult` — summary `passedTests 1`, `failedTests 0`, `skippedTests 0`, `result Passed`
- 실행 시간: `Executed 1 test, with 0 failures (0 unexpected) in 447.688 (447.696) seconds`
- 스크린샷 첨부: `/tmp/cov-ui-verified/attachments-run5` — `flow-status-completed`, `flow-custom-todo-created/edited/shifted`, `flow-guide-todo-shifted`, `flow-guide-assignment`, `flow-guide-saved`, `flow-guide-relaunched`, `flow-guide-unsubscribed`, `flow-guide-resubscribed`, `flow-reschedule-overdue`, `flow-reschedule-cleared`
- 증명한 단계: onboarding→Home, Guide Todo 완료 후 P1(이번 달·주·해 1/1·100%, 전체 1/8·12%, Member 행, 접근성 퍼센트), Stage A/B(custom Todo 생성·편집·+1일+1주+1개월 shift), Guide Todo 주간 shift, Contents preview 경계, G1 저장(6건)·결정적 ID/제목/기간·같은 가족 재실행 1건·Settings 해제·Todo 보존·재구독 무중복, R1 overdue Todo가 Reschedule 섹션에 1건만 표시되고 완료 후 섹션이 사라짐.
- R1 음성 증거: 오늘 종료 pending Todo는 Home `Today` 섹션에 남고, Reschedule 헤더 count는 1을 유지한다(`flow-reschedule-overdue`).

## 7. 이번 라운드에서 고친 결함 3건

| # | 증상 | 원인(증거) | 수정 |
|---|---|---|---|
| 1 | `contents-guide-save-confirm` tap이 "Multiple matching elements"로 실패(run1, run2) | 저장 성공 alert의 action 하나가 XCUITest 트리에 `Button(id) > Button(id)`로 미러링된다. 두 노드의 frame이 `{{57,461},{288,48}}`로 동일하다. `.accessibilityElement(children: .ignore)`를 넣은 run2도 트리가 동일해 SwiftUI modifier로는 제거되지 않았다. | identifier로 매칭한 버튼 쿼리의 `children(matching: .button)` 중 같은 identifier를 선택하고 `count == 1`을 단언한 뒤 tap한다(코디네이터 ruling A). |
| 2 | Settings 해제 단계에서 `setting-guide-remove-us_ca_back_to_school__<memberId>`가 없다(run3) | 앱은 `SettingSections.swift:207`에서 `setting-guide-remove-<guideRecordId>`를 노출한다(저장된 트리: `setting-guide-remove-us_ca_back_to_school`, `setting-guide-remove-us_ca_kindergarten_launch`). 테스트가 구독 id를 기대했다. | 테스트 상수를 guide record id로 고쳤다. 앱 수정 없음. |
| 3 | R1 경계 `XCTAssertFalse`가 오늘 종료 Todo에서 실패(run4) | 단언이 앱 전체에서 행 존재를 검사했다. 오늘 종료 pending Todo는 Home `Today` 섹션에 정상 표시되며, 이는 Reschedule 소속 증거가 아니다. 앱 predicate는 올바르다(count 1). | Reschedule 헤더 count(앱의 필터 결과) + overdue 행 존재 + 오늘 종료 행의 Home 존재로 경계를 표현하고, 전역 부재 단언을 제거했다. |

red 산출물: `/tmp/cov-ui-verified/run1.log`·`final.xcresult`·`attachments-run1`, `run2.log`·`final2.xcresult`·`attachments-run2`, `run3.log`·`final3.xcresult`·`attachments-run3`, `run4.log`·`final4.xcresult`·`attachments-run4`, 각 emulator 로그 `emulators-run1..5.log`.

## 8. 스크립트 검증

- `node scripts/verify/check-modularity.js` exit 0
- `node scripts/verify/check-split-equivalence.js 1c3d2110 HEAD` exit 0 (1244개 이름, 중복 suite 없음)
- `git diff --check` exit 0

## 9. 남은 미검증 / 범위 밖

- Undo UI: 이전 코디네이터 결정을 유지한다(10초 토스트). Store/lifecycle suite가 완료·Undo 전이를 소유한다.
- Dark 모드·큰 Dynamic Type 스크린샷: 이번 라운드의 앱 변경은 접근성 식별자뿐이고 단일 실행 제약이 있어 캡처하지 않았다.
- 영상 기록: `sim-guard`가 `xcodebuild` 실행 중 기록을 거절하므로 만들지 않았다. 증거는 xcresult 첨부 스크린샷이다.
- R1의 done/archived 시드는 섹션 count로 필터를 증명하고 개별 행 부재는 단언하지 않는다.

## 10. 리뷰

- reviewer: `omo-native-code-reviewer` (독립, 저자와 다른 신원)
- report: `/Volumes/Build/Worktrees/cov-ui/.omo/evidence/cov-ui-code-review-verified.md`
- receipt: `git-common-dir`의 `parentodo-review-receipts/<head>.json` (base `1c3d2110`)

DONE-VERIFIED

Executed 1 test
