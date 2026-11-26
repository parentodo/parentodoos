# 도메인 예산(modularity budget) 가드

`scripts/verify/check-modularity.js`는 파일 하나가 도메인별 상한을 넘지 않게 지키는 가드다. preflight check 16(`check_modularity_budgets`)이 이 스크립트를 호출하므로, 여기서 실패하면 `local-build.sh`도 진행하지 않는다.

## 무엇을 강제하나

`scripts/verify/modularity-budgets.json`이 두 부분을 정의한다.

- `rules`: 도메인별 상한. glob과 `maxLines`(또는 카탈로그용 `maxKeys`), `ignoreCommentOnlyLines`를 가진다. 테스트·UI 테스트 400, `functions/**/*.js` 400, `scripts/*.sh` 500, `scripts/*.js` 600, `*.xcstrings` 120 keys.
- `baseline`: 상한을 넘는 파일의 **명시적 예외** 목록. `{ "lines": N, "reason": "..." }` 형식이다.

한 파일이 여러 rule에 걸리면 가장 큰 상한이 적용된다. 예외가 있는 파일도 기록된 줄 수를 넘으면 실패한다. 예외는 "지금 크기를 동결"하는 것이지 "무제한 허용"이 아니다.

## 실패 방향 세 가지

1. **예산 초과** — 상한도 baseline도 넘겼다. 이런 줄이 출력된다: `MODULARITY: scripts/verify/<file>.js has 736 lines, over the 600-line budget of rule scripts-js at scripts/verify/<file>.js:1. Fix: split the file by domain into smaller files (parsing, rules, CLI, ...) that each fit the budget; do not raise the budget.` 기본 해법은 **파일을 쪼개는 것**이다. baseline 항목을 추가하는 것이 아니다. baseline에 이미 항목이 있는 파일이 기록된 줄 수를 넘으면 `more than the N its baseline entry accepts ... Fix: bring it back to N lines or fewer, or split the file ...`이 출력된다. 이때도 숫자를 올리지 않고 줄이거나 쪼갠다.
2. **이유 없음** — baseline 항목에 `reason`이 없거나 공백뿐이다. `baseline entry needs a reason (why this file is allowed to stay over budget)`이 출력된다. 이 실패는 측정을 멈추지 않으므로, 같은 실행의 다른 발견(예산 초과, 오래된 예외)과 함께 한 번에 출력되고 exit 1로 끝난다.
3. **오래된 예외** — baseline에 있는데 이미 예산 안으로 들어왔거나(`39 is inside the 400 budget`) 더 이상 측정되지 않는다(`no longer measured (file moved or deleted)`). 이 방향이 없으면 예외 목록이 실제보다 커지고, 이유 문장은 사실이 아니게 된다.

## 예외 추가하기

baseline 항목은 **쪼개면 오히려 구조가 깨지는 기존 파일**에만 허용한다. 예: 단일 suite와 suite 스코프 fixture를 쪼갤 수 없는 테스트 파일, 하나의 table-driven 하네스, 생성 파일. 새로 만든 파일, 또는 에이전트의 변경으로 예산을 넘은 파일은 항목을 추가하지 말고 도메인별로 쪼갠다(`Fix:` 문구가 그렇게 안내한다). 항목을 추가한다면 `reason`에 왜 쪼개지 않는지를 사실로 적는다. 아래 명령은 그 드문 경우에만 쓴다.

```bash
node scripts/verify/check-modularity.js --update-baseline
```

이 명령은 **예산을 넘는 파일만** 다시 기록하고, 기존 항목의 `reason`은 보존한다. 새 항목은 `reason`이 빈 문자열로 들어오므로 같은 실행이 곧바로 exit 1로 끝나며 채워야 할 파일을 알려준다. `reason`을 한 줄로 채우고 다시 실행해 exit 0을 확인한다.

**이유가 필수인 이유.** 이유가 없으면 예외는 왜 존재하는지 아무도 모르는 채로 남는다. 6개월 뒤 그 파일을 읽는 사람은 그것이 의도된 예외인지 잊힌 부채인지 판단할 수 없고, 결국 손대지 않는다. 한 줄 이유는 그 판단을 가능하게 만든다. 무엇인지(단일 suite 통합 테스트, table-driven 하네스, 생성 파일, 벤더 스크립트)와 왜 쪼개지 않는지를 사실만 적는다.

## 예외 없애기

파일을 도메인별로 쪼갰으면 그 항목도 같이 지운다. 지우지 않으면 3번 방향(오래된 예외)으로 가드가 실패한다. `--update-baseline`은 예산을 넘는 파일만 남기므로, 쪼갠 뒤 한 번 돌리면 정리가 끝난다.

- 테스트 파일 분할은 suite 단위 span 이동 + 컴파일 게이트로 한다. [[skills/swift-test-file-domain-split]] 절차를 따른다.
- 파일을 삭제·이동했을 때도 같은 규칙이다. baseline에 경로가 남아 있으면 측정되지 않는 항목이 되어 실패한다. `git mv`로 옮긴 커밋도 옛 경로를 삭제로 보고 같은 오래된 예외를 보고한다(`MODULARITY: the baseline entry for <옛 경로> is stale ... Fix: delete that entry`). 새 경로가 예산을 넘으면 항목을 새 경로로 옮기지 말고 쪼갠다.

## 현재 예외 7개

2026-11-07에 `functions/src/lifecycle.js`(438줄)를 `lifecycle.js`(202) + `lifecycle-shift.js`(239)로 분할해 함수 예외를 삭제했다. 같은 날 `ArchitectureVisitor.swift`를 `TraversalContext.swift` + `Rules/*Rules.swift`로, `LayerConfig.swift`를 `LayerRule.swift` + 계층 표 파일(`LayerConfig+Presentation.swift`, `LayerConfig+Data.swift`)로 분할해 아키텍처 예외 2개를 삭제했다. `LayerRule` enum 선언은 Swift에서 확장으로 case를 추가할 수 없어 한 파일에 남는다. 2026-11-22에 `scripts/verify/preflight-doctor.test.js`(765줄)의 하네스를 `preflight-doctor.fixture.js`로 옮기고 빌드 입력 행(functions 의존성, 생성된 Xcode 프로젝트) 테스트를 `preflight-doctor-build-inputs.test.js`로 분리해 그 예외를 삭제했다. 남은 7개는 `ParentodoTests` Swift 파일 5개와 `scripts/verify` JS 파일 2개이며, 줄 수는 `node scripts/verify/check-modularity.js --list` 출력과 일치한다.

| 파일 | 줄 수 | 이유 |
|------|------|------|
| `ParentodoTests/FamilyDataStoreCreateValidationTests.swift` | 480 | 단일 suite이고 fixture가 suite 스코프라 쪼개면 suite 정체성이 깨짐 |
| `ParentodoTests/FamilyDataStoreMutationOwnershipTests.swift` | 540 | 단일 suite가 mutation 소유권 규칙을 고정 |
| `ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift` | 555 | 단일 suite 에뮬레이터 파일이고 E2E 테스트가 family 하나를 공유 시드 |
| `ParentodoTests/Integration/GuideShiftNotificationEmulatorTests.swift` | 483 | 긴 E2E 테스트 3개가 에뮬레이터 fixture 하나를 공유해 쪼개도 격리가 늘지 않음 |
| `ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` | 473 | 8개 에뮬레이터 왕복 테스트가 family·guide 하나를 공유해 쪼개면 케이스마다 다시 시드 |
| `scripts/verify/check-localization-tables.js` | 794 | 검사기 하나. `scripts-js` glob이 `scripts/*.js`일 때는 아무 파일도 못 잡아(ab0e2bdd 이후) 예산이 없었고, `scripts/**/*.js`로 고치며 처음 측정됨. 아직 쪼개지 않음 |
| `scripts/verify/rules-test-lifecycle-operations.js` | 616 | 공유 ctx(owner, outsider, familyUser)를 쓰는 `run(ctx)` 하나. 같은 이유로 처음 측정됨 |

## 확인 명령

```bash
node scripts/verify/check-modularity.js        # 가드 실행 (exit 0이면 통과)
node scripts/verify/check-modularity.js --list # 파일별 측정값과 적용 상한
node scripts/verify/check-modularity.js --coverage  # 확장자·최상위 디렉터리별로 어떤 규칙이 측정하는지
./scripts/preflight-doctor.sh --no-fix  # check 16 포함
node --test scripts/verify/check-modularity.test.js
```

## 커버리지 확인 (--coverage)

새 규칙을 추가하기 전에, 또는 측정되지 않는 영역이 의심될 때 `--coverage`를 돌린다. 출력은 확장자별·최상위 디렉터리별로 `measured`(규칙이 측정하는 파일 수), `unmeasured`(어떤 규칙도 측정하지 않는 파일 수), `largest`(측정된 최대 크기), 그리고 측정되지 않는 파일 예시 2개를 보여준다. 정렬이 고정되어 있어 그대로 문서에 붙일 수 있다.

이 모드로 찾은 실제 사례가 `ArchitectureRules/`다. 아키텍처 검사기를 만드는 Swift 파일들이 어떤 규칙에도 걸리지 않아, 레이어를 강제하는 코드가 유일하게 강제되지 않는 코드였다. 지금은 `swift-arch` 규칙이 덮는다.
