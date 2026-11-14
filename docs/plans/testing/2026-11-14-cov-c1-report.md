# cov-c1 두 아이 대상 Custom Todo 흐름 검증 보고서

- 작성일: 2026-11-14
- 브랜치: cov-c1
- 기준 브랜치: dev/build (`4a99a36` 병합 후 HEAD `a8e8d64`)
- 검증 대상: `parentodo-ios/ParentodoTests/Integration/CustomTodoTwoChildEmulatorTests.swift`

## 목표

C1의 기존 근거는 `NewEditPersistenceTests.saveBatchesMultipleChildren`이 자녀 두 ID를 Mock 저장 호출 인자로 확인한 것뿐이었다. 이 레인은 인증된 에뮬레이터 가족과 아이 2명으로 실제 경로
`NewEditViewModel → FamilyDataStore → TodoRepositoryCustomTodoCreation → drain`을 실행하고,
서버 문서 2개·재처리 멱등성·완료 독립성을 증명한다.

## 새 단언이 닫는 것

| 단언 | 닫는 공백 |
|---|---|
| `NewEditViewModel.validateAndSave()`가 operation을 enqueue하고 drain이 acknowledged 된다 | Mock 인자 확인만으로는 실제 저장 경로와 서버 완료를 몰랐다 |
| 서버 Todo가 정확히 2개이고 ID가 `CustomTodoDocumentBuilder.todoId`의 결정적 값과 같다 | 두 문서가 실제로 저장되는지 몰랐다 |
| 각 문서의 `subject_member_id`가 자기 자녀와 일치하고 `subject_kind=member`다 | 두 자녀 대상이 뒤섞이지 않는지 몰랐다 |
| 두 문서의 title·window_start·window_end·precision이 같다 | 같은 폼 값이 두 문서에 동일하게 적용되는지 몰랐다 |
| `guide_id`, `source_guide_id`, `source_guide_item_id`, `subscription_id`, `guide_version`, `anchor_ref`, `schedule_rule`이 비어 있다 | Custom Todo가 Guide 소유권을 주장하지 않는지 서버에서 확인하지 않았다 |
| 같은 operation을 queued 상태로 다시 넣어 drain해도 2개, 같은 두 ID다 | 재처리 시 중복 문서가 생기지 않는지 몰랐다 |
| Store의 authoritative Todos가 같은 두 ID다 | listener를 거친 앱 상태 반영을 몰랐다 |
| 한 자녀의 Todo 완료 뒤 다른 자녀는 pending이고 occurred_on 상태가 그대로다 | 한 자녀 완료가 다른 자녀를 건드리지 않는지 몰랐다 |
| `selection`, `today`, `first_weekday`를 실제 encoder가 쓴 operation 문서에서 읽는다 | 테스트가 payload 키를 손으로 재조립하지 않는다 |

### 두 문서를 덮는 단언

`assertTwoChildTodos`가 첫 acknowledgement 뒤와 replay 뒤에 각각 실행된다.
Todo 정확히 2개, 두 결정적 ID 집합 일치, 자녀별 `subject_member_id` 일치,
`subject_kind=member`, title·window·precision 동일, Guide 소유 필드 7개 비어 있음,
status pending을 확인한다. 한 문서만 저장되거나 자녀 대상이 뒤바뀌면 실패한다.

### 재처리 멱등성을 덮는 단언

`verifyReplay`가 첫 drain이 끝난 뒤 같은 operation을 서버에서 queued로 되돌리고
`drainOperations`를 다시 실행한다. 그 뒤에도 서버 Todo가 2개이고 ID 집합이 같으며,
위 `assertTwoChildTodos`를 다시 통과해야 한다. Store의 authoritative Todo ID 집합도 같은 두 ID여야 한다.
첫 drain이 끝나기 전에 replay를 시작하던 경쟁 조건은 `operationDrainFamilies`가 비워질 때까지
기다리는 단언으로 제거했다. 중복 문서나 새 ID가 생기면 실패한다.

### 완료 독립성을 덮는 단언

`verifyIndependentCompletion`이 완료 전 다른 자녀의 `occurred_on` 상태를 기록하고,
Store의 `toggleTodo`로 한 자녀만 완료한다. 서버에서 완료한 문서는 `status=done`이고
`occurred_on`이 encoder의 `today`여야 한다. 다른 자녀 문서는 `status=pending`이고
`occurred_on` 상태가 완료 전과 같으며 `completed_at`·`completed_by`가 비어 있어야 한다.

### 실제 encoder를 쓰는 단언

`assertEncodedRequest`는 폼이 만든 payload의 `selection.kind`, `today`,
`first_weekday`를 검사한다. operation 문서의 `payload.selection.kind`,
`payload.today`, `payload.first_weekday`도 원문과 대조한다. 테스트는 이 키를 직접 만들지 않는다.

## 변경 파일

- `parentodo-ios/ParentodoTests/Integration/CustomTodoTwoChildEmulatorTests.swift` (신규 suite, 375줄)
- `docs/plans/testing/2026-11-14-cov-c1-review.md` (독립 리뷰 보고서)
- `docs/plans/testing/2026-11-14-cov-c1-report.md` (이 보고서)

`Parentodo.xcodeproj`는 생성 산출물이라 git에 남지 않는다. 신규 파일은 `xcodegen generate`로 테스트 타깃에 등록했다.

## 실행 증거

- Suite: `ParentodoTests/CustomTodoTwoChildEmulatorTests`
- 명령: `./scripts/build/xcodebuild-test.sh -destination "platform=iOS Simulator,id=2CE37C3E-84A9-4D78-BDDD-1DB249192B50" -derivedDataPath /Volumes/Build/DerivedData/wt-cov-c1-slot2 -only-testing:ParentodoTests/CustomTodoTwoChildEmulatorTests -- "PARENTODO_EMULATOR_PORT_OFFSET=10" CODE_SIGN_IDENTITY=-`
- 판정 로그: `/tmp/cov-c1-final-run.log`
- xcresult: `/Volumes/Build/DerivedData/wt-cov-c1-slot2/Logs/Test/Test-Parentodo-2026.11.13_18-59-03--0800.xcresult`
- xcodebuild 원문 count 줄: `✔ Test run with 1 test in 1 suite passed after 8.331 seconds.`
- runner 요약: `EXECUTED=1 RESULT=pass` (exit 0)
- xcresult 요약: `passedTests: 1`, `failedTests: 0`, `result: Passed`
- 기존 custom-todo rules 테스트: `node --test test/custom-todos.test.js` → 7 pass, 0 fail
- modularity: `node scripts/verify/check-modularity.js` → every file is inside its domain budget
- split equivalence: `node scripts/verify/check-split-equivalence.js $(git merge-base dev/build HEAD) HEAD` → exit 0

### red → green 기록

- 첫 실행은 새 파일이 `xcodegen generate` 이후에 생겨 테스트 타깃에 없었고, `Executed 0 tests`로 끝났다. 코드 결함이 아니라 프로젝트 생성 누락이었다. 재생성 뒤 1 test가 실행됐다.
- 두 번째 실행(`/tmp/cov-c1-run1.log`)은 `occurred_on is NSNull` 단언 2건에서 실패했다. Custom Todo 생성 문서에는 `occurred_on` 키 자체가 없으므로 테스트 단언을 "완료 전/후 상태 동일"로 고쳤다. 제품 결함 아님.
- 병합 트리 실행(`/tmp/cov-c1-merged-run.log`)은 replay 뒤 acknowledgement 대기에서 시간 초과했다. Functions 에뮬레이터 로그에서 `resolveCustomTodoWindow`가 두 subject로 성공한 것을 확인했고, 첫 drain이 `operationDrainFamilies`를 쥔 채 replay drain이 일찍 반환하는 테스트 경쟁 조건을 `c434dee`에서 제거했다.
- 최종 실행은 `EXECUTED=1 RESULT=pass`다.

## 독립 리뷰

- 리뷰어: `omo-native-code-reviewer` (저자와 다른 에이전트, 모델 계열 비공개 라우팅)
- 판정: **APPROVE** (`97bea95`, `c434dee` 확인. blocking 없음, MEDIUM 1건은 `payload.today` 사용으로 수정)
- 보고서: `docs/plans/testing/2026-11-14-cov-c1-review.md`
- 리뷰 범위: `git diff dev/build..HEAD`의 테스트 파일만. 제품 코드 변경 없음.

## UI 레인이 확인할 것

이 레인은 UI 테스트를 다루지 않는다. UI 레인은 두 자녀 선택 컨트롤을 accessibilityIdentifier로
조작해 저장하고, Home에 자녀별 행 2개와 Member 필터별 행 1개를 확인해야 한다.
한 행을 완료했을 때 다른 행이 pending으로 남는 표시도 UI에서 확인해야 한다.

## 남은 미검증

- Home/필터의 실제 2행 표시와 완료 표시는 UI 레인 몫이다. 이 레인은 서버 문서와 Store 상태까지만 증명했다.
- 실기기와 배포 백엔드(dev/prod) 검증은 하지 않았다. 에뮬레이터 통과를 실기기 통과로 쓰지 않는다.
- xcodebuild 로그에는 테스트 종료 뒤 Firestore shutdown 재시도 세션이 남는다. 병합된 runner 수정(`85c348d`)이 Swift Testing 요약을 세므로 최종 `EXECUTED=1`이 정확히 출력됐다.
- 리뷰어는 이 커밋의 테스트를 직접 실행하지 않았다. 실행 증거는 이 레인의 에뮬레이터 실행이다.

DONE-VERIFIED
