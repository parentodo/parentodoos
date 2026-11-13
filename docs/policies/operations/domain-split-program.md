# 도메인 분할 프로그램 마감 기록

작성 2026-11-06. `dev/build`의 병합 이력과 현재 트리에서 확인한 사실만 적는다. 수치는 병합 커밋 메시지와 현재 파일 크기를 근거로 하며, 확인하지 못한 항목은 그렇게 표시한다.

관련 문서: [[policies/operations/modularity-budget]] (예산 가드와 예외 6개), [[policies/operations/known-traps]] (함정 모음), [[policies/operations/ai-agent-rules]] (에이전트 작업 규칙).

## 1. 분할하고 병합한 것

여러 에이전트가 파일 단위로 작업을 나눌 수 있도록, 한 파일에 몰려 있던 책임을 도메인 단위로 분리했다. 모든 병합은 `dev/build` 기준이며 각 병합 앞에는 lint·테스트·가드 통과가 붙는다.

### 1.1 리소스와 화면

| 대상 | 이전 | 이후 | 병합 |
|---|---|---|---|
| 문자열 카탈로그 | 단일 `Localizable.xcstrings` 355키 (분할 후 삭제된 역사 파일) | 도메인별 8개 테이블(`Auth`, `Common`, `Family`, `Guides`, `Home`, `Onboarding`, `Settings`, `Todos`) + `AppStrings` 접근자 | `3e35bbd` (unit 3) |
| `TwoTrackReminderTests.swift` | 2107줄 단일 파일 | 12개 파일 2061줄: 도메인 11개 + `ReminderTestSupport.swift` 38줄 (병합 커밋 `e59ba52`) | unit 9 |
| `SettingView` / `HomeView` | 화면당 단일 파일 | `SettingView+Header`·`+Sections`·`+Rows`, `HomeView+Sections`·`+Selection` 확장 파일 | unit 4 (`daeda53`, `58ddd9e`) |
| `AppLayerCoverageTests` | 단일 파일 | 도메인별 파일 + `AppLayerTestSupport` (71개 테스트 보존) | `e06bc7d` |

문자열 분할은 키를 테이블로 옮기고 호출부를 `AppStrings.localized(테이블, 키, 기본값)`로 바꾸는 방식이다. 화면 분할은 선언을 그대로 옮기고 `private`만 교차 파일 호출이 필요한 곳에서 해제했다.

### 1.2 이후 테스트 파일 분할

`FamilyDataStoreShiftTests`를 시작으로 테스트 파일 분할이 7개 병합으로 이어졌다(`e211e6a`, `ced2ec4`, `bbb9f9e`, `24ad74b`, `f812b4e`, `4a89064` 등). 각 병합은 "파일당 하나", "헬퍼 먼저", "단언은 바이트 동일" 규칙을 지켰고, 공유 헬퍼는 `*TestSupport.swift`로 먼저 커밋한 뒤 스위트를 옮겼다.

### 1.3 Cloud Functions

| 대상 | 이전 | 이후 | 병합 |
|---|---|---|---|
| `functions/src/firestore-adapter.js` | 2874줄 | 171줄 진입점 + 도메인 모듈 (adapter-core, maintenance, invites, anchor-recalculation, members, chain-shift, custom-todos, subscriptions, todo-lifecycle, guide-upgrade 등) | `02a6aa1` |
| `functions/src/lifecycle.js` | 682줄 | `lifecycle.js` + `lifecycle-dates.js` + `lifecycle-retention.js` | `32cfc8b` |
| `functions/src/lifecycle.js` (shift planner) | 438줄 (가드 측정) | `lifecycle.js` 202 + `lifecycle-shift.js` 239 | Lane B (2026-11-07) |
| `functions/index.js` | 567줄 | 39줄 구성 파일 + `index-shared`·`index-invites`·`index-members`·`index-todos`·`index-notifications` | `2a6cf45` |

함수 모듈은 모두 400줄 예산 안에 들어왔고(2026-11-07 재측정 최대 348줄, `guide-upgrade-apply`), 초과했던 4개(anchor-recalculation 480, guide-upgrade 482, members 424, lifecycle 438)는 재분할로 해소했다. `firestore-adapter`는 이제 배럴(barrel) 역할만 한다.

### 1.4 스크립트

| 대상 | 이전 | 이후 | 병합 |
|---|---|---|---|
| `scripts/verify/test-firestore-rules.js` | 2252줄 | 71줄 진입점 + 하네스 1개 + 도메인 블록 5개 | `fa77550` |
| `scripts/local-build.sh` | 841줄 | 362줄 + `scripts/build/lib/test-passes.sh` 487줄 | `90f3d56` |
| `scripts/preflight-doctor.sh` | 689줄 | 292줄 + `scripts/verify/preflight/checks.sh` 460줄 | `40106a9` |

규칙 테스트는 규칙 도메인(패밀리, 멤버·초대, Todo, 라이프사이클, 레거시·이탈)별 모듈로 나뉘었고, 실행 진입점과 문서화된 명령은 그대로다. 스크립트 분할은 소싱(`source`) 구조를 유지해 호출 측 변수·트랩 계약을 보존했다.

## 2. 지금 이를 지키는 preflight 검사

`scripts/preflight-doctor.sh`는 분할이 되돌아가지 않도록 다음 5개 검사를 매 실행마다 돌린다(구현은 `scripts/verify/preflight/checks.sh`).

| # | id | 검사 내용 | 실패 시 |
|---|---|---|---|
| 16 | `modularity` | 모든 파일이 도메인 예산 안에 있는지. 예외는 `scripts/verify/modularity-budgets.json` baseline에만 기록되고, baseline 항목의 파일이 예산 안으로 들어오면 "stale entry"로 실패한다 | refuse |
| 17 | `localization` | 소스의 모든 호출부가 해당 도메인 테이블에 실제로 존재하는지 | refuse |
| 18 | `script_tests` | 스크립트 자신의 node 테스트가 통과하는지 | refuse |
| 19 | `split_equivalence` | 분할된 스크립트·모듈이 원본과 동치인지(분할에서 테스트가 사라지지 않았는지) | refuse |
| 20 | `scheme_declarations` | `project.yml`이 선언한 스킴이 실제로 생성됐는지, 필요한 스킴이 빠지지 않았는지 | refuse |
| 21 | `tls_trust` | `SSL_CERT_FILE`/`CURL_CA_BUNDLE`이 실제 PEM 번들을 가리키는지 | refuse |
| 22 | `functions_runtime` | `functions/package.json`의 `engines.node`가 배포 런타임과 맞는지, `firebase.json`이 다른 런타임을 선언하지 않는지 | refuse |

이 7개가 생기기 전에는 분할이 조용히 되돌아갈 수 있었다. 특히 19번은 "브랜치에서 초록이던 검증기가 전역 손실을 못 보는" 문제를 막고, 20번은 아래 스킴 함정을 막는다. 21·22번은 같은 세션에서 실제로 빌드를 막았던 두 환경 실패(깨진 CA 번들, 배포 런타임 불일치)를 검사로 옮긴 것이다.

## 3. 문서화된 예외 4개

`scripts/verify/modularity-budgets.json`의 baseline에 남은 4개다. 각 항목은 "왜 아직 초과인지"와 "시도했지만 거부한 절단"을 함께 기록한다.

| 파일 | 줄 수 | 예산 | 수용 이유(요약) |
|---|---|---|---|
| `ParentodoTests/FamilyDataStoreCreateValidationTests.swift` | 480 | 400 | 단일 스위트. 3개 픽스처가 44줄뿐이라 헬퍼를 빼도 436줄이 남고, create 종류별 분할은 `makeStore`/`makeGuide` 사본을 만든다 |
| `ParentodoTests/FamilyDataStoreMutationOwnershipTests.swift` | 427 | 400 | 단일 스위트. 소유권 불변식이 세션 재설정과 편집기 스냅샷을 함께 읽어야 성립한다 |
| `ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift` | 555 | 400 | 단일 스위트. 39줄 픽스처를 빼도 543줄이고, 시나리오별 분할은 같은 패밀리를 에뮬레이터에 다시 시드한다 |
| `ParentodoTests/Integration/GuideShiftNotificationEmulatorTests.swift` | 483 | 400 | 단일 스위트의 E2E 3건. 헬퍼가 3줄뿐이고, 테스트별 분할은 공유 시드를 매번 다시 만든다 |

예외는 늘리는 방향이 아니라 줄이는 방향으로 관리한다. 2026-11-06에 `FamilyDataStoreChainShiftTransactionTests`(401→389줄)와 `GuideShiftNotificationTests`(454→334줄)를 예산 안으로 줄여 두 항목을 삭제했고, 이때 baseline에 항목이 남아 있으면 `stale baseline entry`로 가드가 실패하는 것을 먼저 확인한 뒤 삭제했다.

## 4. 가장 많은 시간을 잡아먹은 함정

1. **`TEST_RUNNER_` 접두 환경변수는 hosted 앱과 UI 러너에 도달하지 않는다.** `xcodebuild`에 `TEST_RUNNER_PARENTODO_EMULATOR_PORT_OFFSET`을 줘도 hosted 테스트 호스트와 XCUITest 러너는 기본 포트(9099)로 붙어 `-1004`로 죽었다. 해결은 두 갈래였다. 앱은 `Info.plist`의 `ParentodoEmulatorPortOffset`(빌드 설정 치환)으로, UI 러너는 `ParentodoUITests` 스킴의 테스트 액션 환경변수로 오프셋을 받는다. 기본값은 0이라 일반 실행은 그대로다.
2. **공유 스킴을 추가하면 autocreated 스킴이 사라진다.** 스킴 파일 하나를 공유로 만들자 `xcodebuild`가 `Parentodo` 스킴을 더 이상 자동 생성하지 않아 `-scheme Parentodo`가 "does not contain a scheme"으로 실패했다. `project.yml`에 두 스킴(`Parentodo` = 테스트 플랜, `ParentodoUITests` = 오프셋 환경)을 모두 선언하는 것이 정답이다.
3. **브랜치 로컬 검증기는 전역 손실을 못 본다.** `local-build.test.js`는 `xcodebuild`를 스텁하므로 스킴이 사라진 회귀를 잡지 못했다. 그래서 19·20번 preflight 검사와 실제 `xcodebuild test -scheme … -testPlan …` 1회가 필요하다.
4. **`xcodegen`은 리소스를 스냅샷한다.** 새 worktree에서 `GoogleService-Info.plist`가 없을 때 `xcodegen generate`를 먼저 돌리면 pbxproj에 리소스 참조가 빠지고, 이후 어떤 빌드도 앱 번들에 plist를 넣지 못해 `FirebaseApp.configure()`에서 SIGABRT로 죽는다. 순서는 항상 plist 복사 → `xcodegen generate` → 빌드이며, 새 Swift 파일을 추가한 분할도 재생성이 필요하다.

## 5. 남은 일

- 예외 4개는 `ParentodoTests` 파일로, 테스트 분할 큐(peer B)에 속한다. 아키텍처 예외 2개는 2026-11-07 Lane B가 분할해 삭제했다(§3).
- 분할 이후 새 파일을 추가할 때는 같은 게이트(lint → 테스트 → 모듈성 가드 → 실제 스킴 실행)를 유지한다.
- 이 문서는 마감 기록이며, 현재 동작 계약은 [[policies/architecture/software-architecture]]와 코드·테스트가 기준이다.

## 6. 수치 감사 이력

2026-11-06에 이 문서의 모든 수치를 git log, git show, wc -l, node scripts/verify/check-modularity.js로 다시 유도했다. 그때 고친 값은 두 곳이다.

- TwoTrackReminderTests 분할 결과를 "도메인 11개"에서 "12개 파일(도메인 11 + ReminderTestSupport 38줄)"로 바로잡았다. 병합 통계가 12개 신규 파일을 보여 준다.
- 예외를 삭제한 두 스위트의 줄 수를 wc 기준으로 통일했다(401→389, 454→334). 예산 가드는 주석을 제외하고 세므로 같은 파일을 388과 290으로 더 작게 계산한다.

2026-11-07에 Lane B의 `lifecycle.js` shift planner 분리 뒤 다시 유도했다.

- 함수 모듈 최대 크기는 348줄(`guide-upgrade-apply.js`)이고 400줄 예산을 넘는 함수 파일은 0개다. `lifecycle.js`는 가드 측정 438줄에서 202줄로 줄었고, 이동한 `lifecycle-shift.js`는 239줄이다.
- baseline 예외는 7개에서 6개로 줄었다. `functions/src/lifecycle.js` 항목을 삭제했고, 남은 6개 줄 수(417/439/480/427/555/483)는 `check-modularity.js --list` 출력과 일치한다.
- 2026-11-07 Lane B의 아키텍처 규칙 분할 뒤 baseline 예외는 6개에서 4개로 줄었다. `ArchitectureVisitor.swift`는 `TraversalContext.swift` + `Rules/*Rules.swift`로, `LayerConfig.swift`는 `LayerRule.swift` + 계층 표 파일 2개로 나뉘었고 두 항목을 삭제했다. `LayerRule` enum 선언은 Swift 확장으로 case를 추가할 수 없어 한 파일에 남는다. 남은 4개 줄 수(480/427/555/483)는 `check-modularity.js --list` 출력과 일치한다.
