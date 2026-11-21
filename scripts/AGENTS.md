# Parentodo Scripts

루트 운영/검증 스크립트. 앱 빌드 시스템이 아니라 로컬 개발, CI 보조, 데이터 모델 검증 도구다.

## 구조

작업 종류별 폴더로 나눈다: `build/`(빌드·슬롯·시뮬레이터), `verify/`(preflight와 check 계열), `review/`(리뷰 영수증 게이트), `dev/`(emulator·recorder), `release/`(배포·릴리스 검증), `tools/`(일회성 Node 도구). 테스트는 대상 스크립트 옆에 둔다.

문서에 적힌 진입점 6개는 루트에 3줄 shim으로 남는다: `local-build.sh`, `build-slot.sh`, `install-git-hooks.sh`, `local-dev.sh`, `preflight-doctor.sh`, `review-receipt.sh`. shim은 같은 argv로 구현을 exec하고 같은 exit code를 돌려준다. 새 호출자는 구현 경로를 직접 써도 된다.

## 주요 스크립트

- `build/local-build.sh`: iOS 빌드/테스트/커버리지/시뮬레이터 실행의 표준 구현(`--phase`로 단계 선택).
- `build/render-suites.txt`: unit pass가 입력이 바뀔 때만 돌리는 렌더·펠트 suite 목록과 입력(형식은 파일 머리말). `render` 그룹 입력에서 `parentodo-ios/Parentodo/`·`ParentodoTests/`를 좁히지 않는다. 캡처 suite는 Store·Models·ViewModels·App 코드까지 거쳐 그린다. `--no-skip` 또는 `PARENTODO_RENDER_NO_SKIP=1`은 모든 그룹을 강제로 돌린다.
- `verify/verify-arch.sh`: 아키텍처 룰 테스트, 소스 검사, SwiftLint, DS 카탈로그 검사(`check-ds-catalog.sh`)를 한 번에 실행한다.
- `verify/check-localization-tables.js`: 지역화 키·테이블·VoiceOver 검사(실패 조건은 파일 머리말). 부모에게 보이지 않는 내부 문구는 `INTERNAL_LITERALS`에 이유와 함께, 키를 계산해서 넘기는 기본 문구는 `KEYED_FALLBACKS`에 키와 함께 등록한다. 검사를 피하려고 다른 방법을 쓰지 않는다.
- `dev/local-dev.sh`: Firebase emulator와 앱 실행. `dev/seed-emulator-data.js`(`--seed`)는 사용자 토큰으로 **규칙을 통과해서** 쓰므로, 필드·문서 ID·부트스트랩 순서가 계약과 어긋나면 403으로 실패한다.
- `dev/emulator-lib.sh`: emulator 시작·재사용(`start_or_reuse_emulators`). Rules가 로드됐는지(비인증 쓰기 403) 확인하고 아니면 거절한다. `firebase emulators:start`를 `firebase.json`으로 직접 띄우지 않는다 → [[policies/operations/firebase-emulator-testing]].
- `build/build-slot.sh`, `build/build-paths.sh`: 병렬 빌드 슬롯과 스크래치 경로의 단일 출처 → [[policies/operations/local-build-deploy]].
- `tools/validate-*.js`, `tools/extract-*.js`: 문서/데이터 모델 검증용 Node 스크립트. 같은 이름의 `*.test.js`와 함께 유지한다.
- `tools/generate-tokens.js`: `tokens/tokens.json`에서 `DSColor`/`DSFont`/`DSDimension`을 생성한다. 생성 파일을 손으로 고치지 않는다(preflight가 `--check`로 거부).
- `verify/check-split-equivalence.js`: base에 있던 테스트 이름이 head에서 사라지면 실패한다(이름 기준, 파일 간 이동은 허용). 루트에서 실행한다.

## 저장소 가드 (`verify/checks.d/`, 진입점은 `verify/run-checks.sh`)

- 형식: `checks.d/<NN>-<이름>.sh`가 `--staged`(pre-commit, 스테이징된 파일) 또는 `--all`(pre-push·CI)로 실행된다. exit 1 = 위반이고 메시지는 `<ID>: <무엇이> at <file:line>. Fix: <고치는 법>.`이다. 경고는 없다. 목록: `FORMAL_SYNC`(40, `check-formal-sync.js`), 토큰 신선도·대비(41, `tools/generate-tokens.js --check`, `tools/check-token-contrast.js`), `GLOSSARY`(42, `check-glossary.js`), `FN_OTEL_PIN`·`EMULATOR_PORT_LITERAL`·`DISPLAY_NAME`·`FONT_REGISTERED`·`TOOL_WORDS`·`TEST_REFERENCE`(50, `check-repo-guards.js`).
- 기존 위반은 래칫 baseline JSON(파일별 count + reason)이다: `verify/formal-sync-baseline.json`, `verify/glossary-baseline.json`, `tools/token-contrast-baseline.json`. 숫자는 줄어들 때만 바뀌고, 늘면 실패하며, 줄었는데 안 낮추면 실패한다. 인라인 억제는 없다. Apple·GitHub API 이름은 `check-glossary.js`의 `ALLOW`에 이유와 함께 적는다.
- 공식 형식 모델(`.agents/skills/formal-*`)은 `coverage.txt`(`sync <sha>` + 덮는 파일)를 가진다. 덮는 파일이 sync 이후 바뀌면 `FORMAL_SYNC`가 실패한다. 고치는 법: `/maintain-formal-verification-skill` 후 sync 줄을 옮긴다.
- Xcode Cloud: `parentodo-ios/ci_scripts/ci_pre_xcodebuild.sh`가 repo 체크, 스크립트 테스트, functions 테스트를 돌린다. 로컬 에이전트가 건너뛸 수 없는 유일한 벽이다.

## 리뷰 영수증 (`review/review-receipt.sh`)

- 독립: `record --range <base>..<head> --reviewer <name> --verdict APPROVE|REQUEST_CHANGES --report <path> [--evidence <lane report>]`.
- self: 같은 인자에 `--self`, `--reviewer`는 레인 이름, `--report`는 레인 보고서. 적격하지 않은 범위는 기록 시점에 문제 경로와 함께 거부된다. 같은 head에 독립 REQUEST_CHANGES가 있으면 self APPROVE로 우회할 수 없다.
- **순서**: `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD`. 영수증 base는 레인 head의 조상이어야 한다. 병합 전에 기록하면 훅이 거부한다.
- Docs Bot 커밋 pull: `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 뒤 머지한다.
- 훅은 `scripts/install-git-hooks.sh`가 설치한다(재실행 안전). 훅 없이 검증할 때는 `review/check-review-receipts.sh <base>..<head>`, 다른 체크아웃의 영수증은 `PARENTODO_REVIEW_RECEIPTS_DIR`.
- 판정 규칙 세부(적격 범위 계산, 테스트 비활성화 판정, 머지 자체 내용 검사, 오류 사유 순서) → [[policies/operations/review-receipts]].

## 지정 테스트 실행 (`build/xcodebuild-test.sh`)

- 지정 테스트 실행의 유일한 통로다. 모드·exit code는 `--help`(usage)에 있다.
- 같은 소스로 여러 suite를 돌릴 때는 한 번 빌드, 여러 번 테스트로 나눈다:
  ```
  ~/.local/bin/buildslot scripts/build/xcodebuild-test.sh build -derivedDataPath <dd> -destination 'platform=iOS Simulator,id=<udid>' [-scheme ParentodoUITests]
  ~/.local/bin/buildslot ~/.local/bin/simpool scripts/build/xcodebuild-test.sh test -derivedDataPath <dd> -destination 'platform=iOS Simulator,id={SIM}' -only-testing:ParentodoTests/<Suite>
  ```
- 두 스킴(`Parentodo`, `ParentodoUITests`)을 번갈아 테스트하려면 스킴마다 `<dd>`를 따로 쓴다. 같은 `<dd>`면 나중 `build`가 앞 스킴의 기록을 지워 그 스킴의 `test`가 exit 6이 된다.
- 빌드 설정(`-- KEY=VALUE`)은 `build`에 준다. UI 테스트 기기·동시 실행 수·대기열 → [[policies/operations/simulator-operating-rules]]의 "UI 실행 절차".

## 스크립트 테스트

- 테스트는 대상 스크립트 옆에 둔다(`scripts/**/<name>.test.js`). 전체는 `node --test scripts/*.test.js scripts/**/*.test.js`. preflight `check_script_tests`가 새 테스트를 등록 없이 자동으로 돌린다.
- 남길 가치가 있는 테스트는 "깨지면 조용히 잘못된 초록이 나오는 규칙"을 고정하는 것뿐이다. 죽은 도구의 테스트는 도구와 함께 지운다.
- 실제 인프라(빌드 슬롯 임대, 시뮬레이터 부팅, 에뮬레이터 기동)가 필요한 suite만 `verify/preflight/checks-scripts.sh`에서 이유와 함께 제외한다. 테스트가 iOS 소스·테스트 트리의 파일을 이름으로 읽으면 같은 파일의 `SCRIPT_TESTS_DIGEST_REINCLUDE`에 적는다.

## 규칙

- 쉘 스크립트는 `set -euo pipefail`을 기본으로 유지한다. `emulator-lib.sh`처럼 sourcing 전제인 파일은 호출자가 strict mode를 제어한다.
- 스크립트에서 iOS 테스트를 직접 쪼갤 때도 `local-build.sh`의 세 pass 구조(Unit, Integration, UI)를 보존한다.
- `-parallel-testing-enabled NO`(unit·integration pass)는 제거하지 않는다 → `docs/policies/operations/build-traps.md`.
- Firebase emulator 연결 실패를 테스트 실패로 둔갑시키지 않는다. blocked로 분류한다.
- DerivedData 선택은 `find | head -1`이 아니라 최신 경로 기준(`ls -td | head -1`)을 쓴다.
- 실기기 설치는 `build/xcodebuild-isolated.sh build … -destination 'platform=iOS,id=<UDID>'`로 돌리고, 빌드 로그에 `[Firebase] Copied`가 있는지 확인한다(`skipping plist copy` 경고면 앱이 실행 즉시 죽는다).

## 도메인 예산 (modularity budget)

- `verify/modularity-budgets.json`의 `rules`는 도메인별 파일 길이 상한, `baseline`은 명시적 예외다. preflight `check_modularity_budgets`가 `verify/check-modularity.js`를 부른다.
- 예산을 넘으면 먼저 도메인별로 쪼갠다. 쪼갤 수 없을 때만 `node scripts/verify/check-modularity.js --update-baseline` 후 `reason`에 무엇인지와 왜 쪼개지 않는지를 사실로 한 줄 적는다. 절차·현재 예외: `docs/policies/operations/modularity-budget.md`.

## Node 스크립트

- CommonJS를 사용한다. 새 JS 파일은 인접한 `*.test.js`를 추가하거나 기존 테스트에 케이스를 보강한다.
- 검증 스크립트는 실패 원인이 사람이 바로 고칠 수 있게 구체적인 파일/항목 id를 출력한다.

## 보안

- `.env`, 인증서, API 키를 출력하거나 기록하지 않는다.
- Firebase 운영 프로젝트에 쓰는 명령은 `--project parentodo-4e4c6` 또는 현재 `firebase use` 상태 확인을 요구한다.
