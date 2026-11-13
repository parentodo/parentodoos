# Parentodo Scripts

루트 운영/검증 스크립트. 앱 빌드 시스템이 아니라 로컬 개발, CI 보조, 데이터 모델 검증 도구다.

## 구조

작업 종류별 폴더로 나눈다: `build/`(빌드·슬롯·시뮬레이터), `verify/`(preflight와 check 계열), `review/`(리뷰 영수증 게이트), `dev/`(emulator·recorder), `release/`(배포·릴리스 검증), `tools/`(일회성 Node 도구). 테스트는 대상 스크립트 옆에 둔다.

문서에 적힌 진입점 6개는 루트에 3줄 shim으로 남는다: `local-build.sh`, `build-slot.sh`, `install-git-hooks.sh`, `local-dev.sh`, `preflight-doctor.sh`, `review-receipt.sh`. shim은 같은 argv로 구현을 exec하고 같은 exit code를 돌려준다. 새 호출자는 구현 경로를 직접 써도 된다.

- `build/local-build.sh`: iOS 빌드/테스트/커버리지/시뮬레이터 실행의 표준 구현. 진입점은 `scripts/local-build.sh`.
- `verify/verify-arch.sh`: 아키텍처 룰 테스트, 소스 검사, SwiftLint를 한 번에 실행한다.
- `verify/check-doc-source-paths.sh`: 문서에 적힌 `parentodo-ios/Parentodo/Sources/*.swift` 경로가 실제로 존재하는지 검사한다. pre-commit hook이 호출한다.
- `dev/local-dev.sh`: Firebase emulator와 앱 실행 구현. 진입점은 `scripts/local-dev.sh`.
- `dev/seed-emulator-data.js`: `local-dev.sh --seed`가 호출하는 에뮬레이터 시드. 사용자 토큰으로 **규칙을 통과해서** 쓰므로, 필드·문서 ID·부트스트랩 순서가 계약과 어긋나면 403으로 실패한다.
- `dev/emulator-lib.sh`: Auth/Firestore emulator 시작/재사용 공통 로직.
- `build/build-slot.sh`: 병렬 빌드 슬롯 임대. acquire가 슬롯 번호, 에뮬레이터 포트 오프셋, 시뮬레이터, DerivedData 경로를 환경변수로 출력하고 release가 반납한다. 상세: [[policies/operations/local-build-deploy]].
- `build/build-paths.sh`: 빌드 스크래치 경로의 단일 출처. `derived-data-root`는 `/Volumes/Build/DerivedData`(볼륨 없으면 `/tmp`), `worktree-root`는 `/Volumes/Build/Worktrees`(볼륨 없으면 `~/parentodo-wt`)를 출력한다. `PARENTODO_BUILD_VOLUME_ROOT`로 볼륨 경로를 바꾼다.
- `tools/validate-*.js`, `tools/extract-*.js`: 문서/데이터 모델 검증용 Node 스크립트. 같은 이름의 `*.test.js`와 함께 유지한다.
- `tools/generate-tokens.js`: `tokens/tokens.json`에서 `DSColor`/`DSFont`/`DSDimension`을 생성한다. `--check`는 checked-in 출력이 소스와 어긋나면 실패하며, preflight가 이를 호출한다.
- `verify/check-split-equivalence.js`: base/head 두 ref를 비교해 base에 있던 테스트 이름이 head에서 사라졌거나 suite struct가 두 파일에 중복 선언되면 실패한다. preflight check 19가 merge base와 HEAD로 호출한다.
- `review/review-receipt.sh`: 독립 리뷰 영수증 게이트. `record --range <base>..<head> --reviewer <name> --verdict APPROVE|REQUEST_CHANGES --report <path>`가 `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`을 쓰고, `verify [--base <sha>] [<rev>]`와 `verify-merge`가 APPROVE 영수증이 범위를 덮는지 확인한다. 테스트는 `scripts/review/review-receipt.test.js`.
- `build/git-hooks/pre-merge-commit`: 리뷰 영수증 없이는 merge commit을 만들지 못하게 막는다. `scripts/install-git-hooks.sh`가 `core.hooksPath=scripts/build/git-hooks`를 설정하며 재실행해도 안전하다.
- `review/check-review-receipts.sh <base>..<head>`: 훅을 쓸 수 없는 CI/`--no-verify` 경로에서 같은 검증을 수행한다. 리뷰 영수증을 다른 체크아웃에서 가져올 때는 `PARENTODO_REVIEW_RECEIPTS_DIR`을 쓴다.
- **레인 마커 계약**: `.omo/lanes/<lane>.ready` 의 최소 요구는 `handle`·`start_sha`·`started_at` 세 줄이다. 런처는 선택 필드 `incarnation_id`·`task_id`·`dispatch_id`·`proof` 도 함께 쓴다. 이 리포의 스크립트는 마커를 읽지도 쓰지도 않고, 마커 형식이 계약의 전부이므로 어떤 런처든 같은 형식을 쓰면 된다.
- `review/review-receipt.sh record --evidence <lane report>`: 영수증에 레인 보고서 경로(`laneReportPath`)를 함께 저장한다. `verify-report` 는 리뷰 보고서에 APPROVE 가 있는지 보는 데 더해, `laneReportPath` 가 있으면 그 보고서의 `DONE-VERIFIED` 와 `Executed N>0` 까지 확인한다(필드가 없는 레거시 영수증은 경고만).
- **영수증 순서 규칙**: 영수증의 base 는 그 레인 head 의 **조상**이어야 검증을 통과한다. 그러므로 `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD` 순서를 지킨다. 병합 전에 기록하면 형식은 맞지만 존재하지 않는 diff 범위를 주장해 훅이 거부한다(2026-11-12 `birth` 레인에서 실제 발생). dev/build 가 여러 번 움직이는 병렬 라운드에서 이 순서를 어기기 쉽다.
- `build/xcodebuild-test.sh`: 지정 테스트 실행의 유일한 통로. `-only-testing:Target/Suite` 의 Suite 를 `parentodo-ios/ParentodoTests` 의 실제 struct/class 이름과 대조해 매칭이 없으면 exit 4 로 멈추고 가까운 이름을 제시한다. 같은 DerivedData 를 쓰는 살아있는 xcodebuild 가 있으면 exit 3, 로그에 실행 개수가 없거나 0이면 exit 5. 성공하면 `EXECUTED=<n> RESULT=pass|fail` 을 출력한다. 테스트는 `scripts/build/xcodebuild-test.test.js`.

## 레인 운영

병렬 레인은 Orca 스킬이 갖고 있는 런처로 연다: `PARENTODO_LANE_AGENT=omo ~/.agents/skills/orca-omo-dispatch/scripts/dispatch-lane.sh <lane> --spec /tmp/spec-<lane>.txt`. 이 스크립트가 `dev/build` 분기, 패인 생성, 준비 증명(`incarnationId` 일치·`agentIdentity` 비어 있지 않음·화면이 OmO TUI), `/poteto-mode` 활성화 확인, `task-create`·`dispatch`, preamble 1회 전송 후 턴 시작 확인, `.omo/lanes/<lane>.ready` 기록을 한 번에 처리한다. 스크립트 사본은 이 리포에 없고 스킬 경로만 참조한다. 패인이 시작 화면에 멈춘 채 스펙을 받지 못한 사고(2026-11-12, 45분 손실)를 막는 것이 이 순서의 목적이다.

**레인 스펙은 `/poteto-mode` 한 줄로 시작한다.** 새 워커를 열 때마다 빠지면 안 되는 첫 지시다 — 플레이북을 안 읽은 워커는 근거 없이 커밋을 보고하고 자기 리뷰 단계를 건너뛴다.

**모델은 절대 고르지 않는다.** 워커와 워커가 띄우는 모든 자식(자기 리뷰어 포함)은 `omo.jsonc` 가 정한 라우트로만 돌린다. `model` 인자, `--model` 플래그, 제공자·계열 교체, 브리프에 적힌 "다른 모델 계열" 같은 문구로 바꾸지 않는다. 브리프는 "리뷰어를 설정된 라우트로 띄운다"고만 적는다. `chatgpt-subscription` 은 어떤 경로로도 쓰지 않는다. 그 이름이 적힌 영수증은 무효이고, 허용된 라우트로 다시 리뷰해 영수증을 교체한 뒤에만 머지한다. 코디네이터는 머지 전에 영수증의 `reviewer` 필드를 읽고 라우트 밖 이름이면 멈춘다.

레인 마감 순서: `git merge dev/build` → 병합된 트리에서 green(`Test run with N tests`, N>0) → 자기 리뷰어가 `git diff dev/build..HEAD` 판정 → `review-receipt.sh record --range $(git merge-base dev/build HEAD)..HEAD --evidence /tmp/<lane>-report.md ...` → `/tmp/<lane>-report.md` 에 DONE-VERIFIED. 머지는 코디네이터만 한다.

기기(실기기) 설치는 `xcodebuild-isolated.sh build … -destination 'platform=iOS,id=<UDID>'` 로 돌리고, 빌드 로그에 `[Firebase] Copied` 가 있는지 확인한다. 새 워크트리에는 gitignore 된 `GoogleService-Info-dev.plist` 가 없어서 복사 단계가 `skipping plist copy` 로 조용히 넘어가고 앱이 실행 즉시 죽는다.

## 스크립트 테스트

- 테스트는 대상 스크립트 옆에 둔다(`scripts/**/<name>.test.js`). 전체는 `node --test scripts/*.test.js scripts/**/*.test.js` 로 돌린다.
- 남길 가치가 있는 테스트는 “깨지면 조용히 잘못된 초록이 나오는 규칙” 을 고정하는 것뿐이다: `review-receipt`, `xcodebuild-test`, `check-modularity`, `check-split-equivalence`. 레인 런처/게이트 테스트는 Orca 스킬 쪽에 있다. 죽은 도구의 테스트는 도구와 함께 지운다.
- 프리플라이트의 스크립트 테스트 검사(`check_script_tests`)는 `scripts/**/*.test.js`와 `parentodo-ios/scripts/**/*.test.js`를 전부 돌린다. 파일마다 120초 제한이 있고, 실패하면 파일 이름과 함께 refuse한다. 새 테스트는 목록 등록 없이 자동으로 돈다. 실제 인프라(빌드 슬롯 임대, 시뮬레이터 부팅, 에뮬레이터 기동)가 필요한 suite만 `scripts/verify/preflight/checks-scripts.sh`에서 이유와 함께 제외한다.

## 규칙

- 쉘 스크립트는 `set -euo pipefail`을 기본으로 유지한다. `emulator-lib.sh`처럼 sourcing 전제인 파일은 호출자가 strict mode를 제어한다.
- 스크립트에서 iOS 테스트를 직접 쪼갤 때도 `local-build.sh`의 세 pass 구조(Unit, Integration, UI)를 보존한다.
- Integration pass의 `-parallel-testing-enabled NO`는 제거하지 않는다.
- Firebase emulator 연결 실패를 테스트 실패로 둔갑시키지 않는다. blocked로 분류한다.
- DerivedData 선택은 `find | head -1`이 아니라 최신 경로 기준(`ls -td | head -1`)을 쓴다.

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
