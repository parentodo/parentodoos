# Parentodo Scripts

루트 운영/검증 스크립트. 앱 빌드 시스템이 아니라 로컬 개발, CI 보조, 데이터 모델 검증 도구다.

## 구조

작업 종류별 폴더로 나눈다: `build/`(빌드·슬롯·시뮬레이터), `verify/`(preflight와 check 계열), `review/`(리뷰 영수증 게이트), `dev/`(emulator·recorder), `release/`(배포·릴리스 검증), `tools/`(일회성 Node 도구). 테스트는 대상 스크립트 옆에 둔다.

문서에 적힌 진입점 6개는 루트에 3줄 shim으로 남는다: `local-build.sh`, `build-slot.sh`, `install-git-hooks.sh`, `local-dev.sh`, `preflight-doctor.sh`, `review-receipt.sh`. shim은 같은 argv로 구현을 exec하고 같은 exit code를 돌려준다. 새 호출자는 구현 경로를 직접 써도 된다.

- `build/local-build.sh`: iOS 빌드/테스트/커버리지/시뮬레이터 실행의 표준 구현. 진입점은 `scripts/local-build.sh`.
- `verify/verify-arch.sh`: 아키텍처 룰 테스트, 소스 검사, SwiftLint를 한 번에 실행한다.
- `verify/check-localization-tables.js`: 코드가 쓰는 String Catalog 키(`AppStrings.*`, `ScheduleEditStrings.*`)가 해당 테이블에 없거나, 카탈로그 항목에 ja 값이 없거나, 번역의 서식 인자 개수가 en 과 다르면 실패한다. preflight `check_localization_tables` 가 호출한다. 키 이름을 변수로 넘기는 호출은 정적으로 볼 수 없으므로 카탈로그 전체의 ja 검사로 대신한다.
- `verify/check-doc-source-paths.sh`: 문서에 적힌 `parentodo-ios/Parentodo/Sources/*.swift` 경로가 실제로 존재하는지 검사한다. pre-commit hook이 호출한다.
- `dev/local-dev.sh`: Firebase emulator와 앱 실행 구현. 진입점은 `scripts/local-dev.sh`.
- `dev/seed-emulator-data.js`: `local-dev.sh --seed`가 호출하는 에뮬레이터 시드. 사용자 토큰으로 **규칙을 통과해서** 쓰므로, 필드·문서 ID·부트스트랩 순서가 계약과 어긋나면 403으로 실패한다.
- `dev/emulator-lib.sh`: Auth/Firestore emulator 시작/재사용 공통 로직.
- `build/build-slot.sh`: 병렬 빌드 슬롯 임대. acquire가 슬롯 번호, 에뮬레이터 포트 오프셋, 시뮬레이터, DerivedData 경로를 환경변수로 출력하고 release가 반납한다. lease가 끝나면(`run` 종료 포함) 그 슬롯의 시뮬레이터를 `sim-guard.sh shutdown`으로 내린다. 살아 있는 xcodebuild가 쓰는 기기는 유지한다. 상세: [[policies/operations/local-build-deploy]].
- `build/build-paths.sh`: 빌드 스크래치 경로의 단일 출처. `derived-data-root`는 `/Volumes/Build/DerivedData`(볼륨 없으면 `/tmp`), `worktree-root`는 `/Volumes/Build/Worktrees`(볼륨 없으면 `~/parentodo-wt`)를 출력한다. `PARENTODO_BUILD_VOLUME_ROOT`로 볼륨 경로를 바꾼다.
- `tools/validate-*.js`, `tools/extract-*.js`: 문서/데이터 모델 검증용 Node 스크립트. 같은 이름의 `*.test.js`와 함께 유지한다.
- `tools/generate-tokens.js`: `tokens/tokens.json`에서 `DSColor`/`DSFont`/`DSDimension`을 생성한다. `--check`는 checked-in 출력이 소스와 어긋나면 실패하며, preflight가 이를 호출한다.
- `verify/check-split-equivalence.js`: base/head 두 ref를 비교해 base에 있던 테스트 이름이 head에서 사라졌거나 suite struct가 두 파일(ParentodoTests)에 중복 선언되면 실패한다. 테스트 이름은 Swift(`ParentodoTests`, `ParentodoUITests`)의 함수명과 JS(`scripts/**/*.test.js`, `functions/test/**`)의 `test("…")`/`it("…")` 제목이며(JS 는 `js: ` 접두), 이름 기준이라 파일 간 이동은 허용한다. 저장소는 실행 디렉터리의 git toplevel 이므로 루트에서 실행한다(preflight 가 이미 그렇게 한다). preflight check 19가 merge base와 HEAD로 호출한다.
- `review/review-receipt.sh`: 독립 리뷰 영수증 게이트. `record --range <base>..<head> --reviewer <name> --verdict APPROVE|REQUEST_CHANGES --report <path>`가 `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`을 쓰고, `verify [--base <sha>] [<rev>]`와 `verify-merge`가 APPROVE 영수증이 범위를 덮는지 확인한다. 테스트는 `scripts/review/review-receipt.test.js`.
- **self 영수증** (`review/review-receipt.sh record --self`): 독립 리뷰 없이 레인 자신의 리뷰로 머지할 수 있는 예외다. `--reviewer` 는 레인 이름, `--report` 는 레인 보고서 경로이고 나머지 인자(`--range`, `--verdict`, `--evidence`, `--allow-non-head`)는 같다. 영수증 JSON 에 `"kind": "independent" | "self"` 가 들어가며 `kind` 가 없는 레거시 영수증은 independent 로 본다. self 영수증은 `<head>.self.json` 에 저장되어 독립 영수증(`<head>.json`)을 덮어쓰지 못하고, 영수증을 고를 때는 독립 영수증이 항상 먼저다. 같은 head 에 독립 REQUEST_CHANGES 가 있으면 self APPROVE 로 우회할 수 없다.
  - **적격 범위**: 머지로 실제 들어가는 범위(`verify` 는 `--base`(없으면 영수증 base)`..<rev>` 또는 병합되는 부모, `verify-report` 는 머지 중이면 merge-base(HEAD, 대상) 아니면 영수증 base`..`대상)의 모든 변경 경로가 `docs/**`, `*.md`(단 `parentodo-ios/Parentodo/**`·`parentodo-web/public/**` 제외), `parentodo-ios/ParentodoTests/**`, `parentodo-ios/ParentodoUITests/**`, `scripts/**/*.test.js`, `functions/test/**` 중 하나여야 한다. 그 밖의 경로(앱·서버 코드, 다른 스크립트, rules, `project.yml`, 설정, `.github`, 훅)가 하나라도 있거나 diff 가 비면 독립 영수증이 필요하다. 경로는 `git diff --no-renames --name-only -z` 로 읽으므로 한글 파일명이 되고, 코드 파일을 docs 로 옮기면 코드 경로 삭제로 보인다.
  - **테스트 제거 검사**: 변경 경로에 테스트 경로가 있으면 `verify/check-split-equivalence.js <from> <to>` 도 통과해야 한다. 테스트 삭제·이름 변경은 거부된다.
  - `record --self` 는 적격하지 않은 범위를 기록 시점에 거부하며(파일을 쓰지 않는다), 오류 메시지에 문제 경로나 사라진 테스트가 나온다. `verify`/`verify-report` 도 같은 판정을 다시 한다. `verify-report` 는 self 영수증에도 보고서 존재·5줄 이상·APPROVE 를 보지만 테스트 개수는 요구하지 않는다(`--evidence` 가 있으면 파일 존재만 본다).
  - **Docs Bot 절차**: Docs Bot 이 origin 에 직접 push 한 커밋(예: `docs/newsletter/`)은 영수증이 없으므로, pull 하는 쪽이 `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 로 self 영수증을 남긴 뒤 머지한다. 영수증 없이 통과시키지 않고, 봇 커밋 밑에 리뷰 안 된 코드 커밋이 있으면 범위에 코드가 들어가므로 거부된다. `fix/receipt-newsletter-exempt`(`ea99c70`, newsletter 전용 면제)는 이 규칙으로 대체되어 머지하지 않는다.
- `build/git-hooks/pre-merge-commit`: 리뷰 영수증 없이는 merge commit을 만들지 못하게 막는다. `scripts/install-git-hooks.sh`가 `core.hooksPath=scripts/build/git-hooks`를 설정하며 재실행해도 안전하다.
- `review/check-review-receipts.sh <base>..<head>`: 훅을 쓸 수 없는 CI/`--no-verify` 경로에서 같은 검증을 수행한다. 리뷰 영수증을 다른 체크아웃에서 가져올 때는 `PARENTODO_REVIEW_RECEIPTS_DIR`을 쓴다.
- `review/review-receipt.sh record --evidence <lane report>`: 영수증에 레인 보고서 경로(`laneReportPath`)를 함께 저장한다. `verify-report` 는 리뷰 보고서에 APPROVE 가 있는지 보는 데 더해, `laneReportPath` 가 있으면 그 보고서의 `DONE-VERIFIED` 와 `Executed N>0` 까지 확인한다(필드가 없는 레거시 영수증은 경고만).
- **영수증 순서 규칙**: 영수증의 base 는 그 레인 head 의 **조상**이어야 검증을 통과한다. 그러므로 `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD` 순서를 지킨다. 병합 전에 기록하면 형식은 맞지만 존재하지 않는 diff 범위를 주장해 훅이 거부한다(2026-11-12 `birth` 레인에서 실제 발생). dev/build 가 여러 번 움직이는 병렬 라운드에서 이 순서를 어기기 쉽다.
- `build/xcodebuild-test.sh`: 지정 테스트 실행의 유일한 통로. `-only-testing:Target/Suite` 의 Suite 를 `parentodo-ios/ParentodoTests` 의 실제 struct/class 이름과 대조해 매칭이 없으면 exit 4 로 멈추고 가까운 이름을 제시한다. 같은 DerivedData 를 쓰는 살아있는 xcodebuild 가 있으면 exit 3, 로그에 실행 개수가 없거나 0이면 exit 5. 성공하면 `EXECUTED=<n> RESULT=pass|fail` 을 출력한다. 테스트는 `scripts/build/xcodebuild-test.test.js`.

## 스크립트 테스트

- 테스트는 대상 스크립트 옆에 둔다(`scripts/**/<name>.test.js`). 전체는 `node --test scripts/*.test.js scripts/**/*.test.js` 로 돌린다.
- 남길 가치가 있는 테스트는 “깨지면 조용히 잘못된 초록이 나오는 규칙” 을 고정하는 것뿐이다: `review-receipt`, `xcodebuild-test`, `check-modularity`, `check-split-equivalence`. 죽은 도구의 테스트는 도구와 함께 지운다.
- 프리플라이트의 스크립트 테스트 검사(`check_script_tests`)는 `scripts/**/*.test.js`와 `parentodo-ios/scripts/**/*.test.js`를 전부 돌린다. 파일마다 120초 제한이 있고, 실패하면 파일 이름과 함께 refuse한다. 새 테스트는 목록 등록 없이 자동으로 돈다. 실제 인프라(빌드 슬롯 임대, 시뮬레이터 부팅, 에뮬레이터 기동)가 필요한 suite만 `scripts/verify/preflight/checks-scripts.sh`에서 이유와 함께 제외한다.

## 규칙

- 쉘 스크립트는 `set -euo pipefail`을 기본으로 유지한다. `emulator-lib.sh`처럼 sourcing 전제인 파일은 호출자가 strict mode를 제어한다.
- 스크립트에서 iOS 테스트를 직접 쪼갤 때도 `local-build.sh`의 세 pass 구조(Unit, Integration, UI)를 보존한다.
- Integration pass의 `-parallel-testing-enabled NO`는 제거하지 않는다.
- Firebase emulator 연결 실패를 테스트 실패로 둔갑시키지 않는다. blocked로 분류한다.
- DerivedData 선택은 `find | head -1`이 아니라 최신 경로 기준(`ls -td | head -1`)을 쓴다.
- 실기기 설치는 `xcodebuild-isolated.sh build … -destination 'platform=iOS,id=<UDID>'` 로 돌리고, 빌드 로그에 `[Firebase] Copied` 가 있는지 확인한다. 새 워크트리에는 gitignore 된 `GoogleService-Info-dev.plist` 가 없어서 복사 단계가 `skipping plist copy` 로 조용히 넘어가고 앱이 실행 즉시 죽는다.

## 도메인 예산(modularity budget)

`scripts/verify/modularity-budgets.json`의 `rules`는 도메인별 파일 길이 상한이고, `baseline`은 예산을 넘는 파일의 **명시적 예외**다. preflight check 16(`check_modularity_budgets`)이 `scripts/verify/check-modularity.js`를 호출한다.

항목 형식:

```json
"parentodo-ios/ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift": {
  "lines": 555,
  "reason": "single-suite emulator file; its E2E tests share one seeded family"
}
```

**이유는 필수다.** `reason`이 없거나 비어 있으면 `check-modularity.js`가 exit 1로 실패하고 빌드가 멈춘다. 이유가 없으면 예외는 왜 존재하는지 아무도 모르는 채 영원히 남고, 다음 사람은 그것을 지워도 되는지 판단할 수 없다.

예외 추가 절차:

1. 파일을 도메인별로 쪼갤 수 있는지 먼저 확인한다. suite 단위 이동은 `[[skills/swift-test-file-domain-split]]` 방식(span 이동 + 컴파일)으로 한다.
2. 쪼갤 수 없을 때만 `node scripts/verify/check-modularity.js --update-baseline`을 실행한다. 새 항목은 `reason`이 빈 문자열로 들어오고, 같은 실행이 곧바로 실패하면서 채워야 할 파일을 알려준다.
3. `reason`을 한 줄로 채운다. 무엇인지(단일 suite 통합 테스트, table-driven 하네스, 생성 파일, 벤더 스크립트)와 왜 쪼개지 않는지를 적는다. 추측이 아니라 사실을 적는다.
4. 다시 `node scripts/verify/check-modularity.js`를 실행해 exit 0을 확인한다.

파일을 쪼개거나 삭제했으면 그 `baseline` 항목도 같이 지운다. 존재하지 않는 파일의 항목은 아무 효과가 없고, 남겨두면 예외 목록이 실제보다 커 보인다.

**오래된 예외도 실패한다.** 이미 예산 안으로 들어온 파일의 항목이나 더 이상 측정되지 않는(삭제·이동된) 파일의 항목이 `baseline`에 남아 있으면 `check-modularity.js`가 exit 1로 실패한다. 그래서 `--update-baseline`은 예산을 넘는 파일만 다시 기록하므로, 쪼개고 나면 자동으로 정리된다. 예외가 실제로 필요한 것만 남는다.

가드의 전체 설명(세 가지 실패 방향, 절차, 현재 예외 4개와 이유): `docs/policies/operations/modularity-budget.md`

## Node 스크립트

- CommonJS를 사용한다. 새 JS 파일은 인접한 `*.test.js`를 추가하거나 기존 테스트에 케이스를 보강한다.
- 테스트는 `node --test scripts/*.test.js scripts/**/*.test.js` 또는 대상 파일 단위로 실행한다.
- 검증 스크립트는 실패 원인이 사람이 바로 고칠 수 있게 구체적인 파일/항목 id를 출력한다.

## 보안

- `.env`, 인증서, API 키를 출력하거나 기록하지 않는다.
- Firebase 운영 프로젝트에 쓰는 명령은 `--project parentodo-4e4c6` 또는 현재 `firebase use` 상태 확인을 요구한다.
