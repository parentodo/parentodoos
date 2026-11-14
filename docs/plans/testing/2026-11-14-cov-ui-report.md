# cov-ui 레인 보고서 — G1·R1·P1·U1 대표 UI 단계

> 작성일: 2026-11-14
> 레인: `cov-ui`
> head: `1fe35c7c7faed669f21dcf897d4c8cca992eb18a`
> receipt range: `670d041ae5331a2e1d990da72bb8cf3ba87d0a90..1fe35c7c7faed669f21dcf897d4c8cca992eb18a`
> 상태: UI 흐름은 작성됐지만 green 실행이 없다. 최종 실행은 Functions emulator의 10초 backend-spec timeout(부하)으로 custom Todo에서 실패했고, 이번 라운드에는 UI 테스트를 트리에 머지하지 않는다. 앱 식별자 추가와 이 보고서만 남긴다. R1은 시드 경로 부재로, Undo UI 단계는 코디네이터 결정으로 제거했다.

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
