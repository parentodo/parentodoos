# Parentodo Scripts

루트 운영/검증 스크립트. 앱 빌드 시스템이 아니라 로컬 개발, CI 보조, 데이터 모델 검증 도구다.

## 구조

작업 종류별 폴더로 나눈다: `build/`(빌드·슬롯·시뮬레이터), `verify/`(preflight와 check 계열), `review/`(리뷰 영수증 게이트), `dev/`(emulator·recorder), `release/`(배포·릴리스 검증), `tools/`(일회성 Node 도구). 테스트는 대상 스크립트 옆에 둔다.

문서에 적힌 진입점 6개는 루트에 3줄 shim으로 남는다: `local-build.sh`, `build-slot.sh`, `install-git-hooks.sh`, `local-dev.sh`, `preflight-doctor.sh`, `review-receipt.sh`. shim은 같은 argv로 구현을 exec하고 같은 exit code를 돌려준다. 새 호출자는 구현 경로를 직접 써도 된다.

- `build/local-build.sh`: iOS 빌드/테스트/커버리지/시뮬레이터 실행의 표준 구현. 진입점은 `scripts/local-build.sh`.
- `build/lib/phases.sh`: `local-build.sh --phase` 선택(`select_phases`, `phase_selected`)과 preflight 전 빠른 거절 검사(`fail_early_probes`: `emulator_probe`, 읽기 전용 viewer 검사, 실패 시 `prepare` 없이 exit 2). `build/lib/xcode-project.sh`는 xcodegen 재생성 판단, `build/lib/test-passes.sh`는 선택된 pass와 커버리지 게이트를 돌린다.
- `build/lib/render-skip.sh` + `build/render-suites.txt`: 유닛 pass 가 렌더·펠트 suite 를 입력이 바뀌었을 때만 돌리게 한다. 목록과 입력은 `render-suites.txt` 한 곳에 그룹별로 있다(`group <이름>` 아래에 `suite <이름>`, `input <pathspec>`. 디렉터리는 `/` 로 끝나고 `Felt*.swift` 같은 glob 도 된다). 그룹마다 키와 stamp(worktree git 디렉터리의 `parentodo-render-suites.<그룹>.stamp`)가 따로다.
  - `render` 그룹: 일본어 화면 캡처 suite 와 펠트 표면 렌더 suite 12개. 입력은 `parentodo-ios/Parentodo/`(앱 소스 전체와 폰트·에셋·String Catalog·가이드), `parentodo-ios/ParentodoTests/`(suite·헬퍼·mock), `project.yml`, `Parentodo.xctestplan` 이다. 캡처 suite 는 Store·Models·ViewModels·App 코드를 거쳐 실제 화면을 그리므로 DS·View 만 입력으로 두면 안 된다(M4 리뷰에서 `FamilyDataStore+Presentation.swift` 의 `displayTitle(for:)` 를 바꿔도 키가 그대로였다). 그래서 이 그룹은 `parentodo-ios/` 밖(스크립트·문서·functions)만 바뀐 실행에서만 건너뛴다.
  - `felt-scroll` 그룹: 화면에 펠트 표면을 띄워 스크롤 비용을 재는 `FeltSurfaceScrollPerfTests`(약 18초) 하나. 사용자 결정(2026-11-17)에 따라 펠트 코드가 바뀔 때만 돈다. 입력은 `DesignSystem/Components/Felt*.swift`(래스터라이저·타일 캐시·`FeltPrewarm` 포함), 펠트를 표면에 그리는 `DSSurface*.swift`(`DSSurface+Paint` → `FeltBackdrop`), 테스트 파일 자체, `project.yml`, `Parentodo.xctestplan` 이다. 테스트 화면이 그리는 다른 DS 컴포넌트(`DSCard`, `DSListRow`, `DSChip`, `DSButton`)는 이 결정에 따라 입력이 아니다. 펠트가 아닌 앱 수정은 이 테스트만 건너뛰고 나머지 12개는 돌린다.
  - 키는 그룹 입력 파일의 이름·내용·실행 비트, 매니페스트의 그 그룹 줄, 툴체인(`xcodebuild -version`, 시뮬레이터 런타임과 모델. UDID 는 빼서 슬롯마다 다른 같은 모델 기기에서도 맞는다)이다. 키가 stamp 와 같으면 그 그룹 suite 만 `-skip-testing:ParentodoTests/<이름>` 으로 빼고 `render suites skipped: inputs unchanged since <시각> (group <그룹>, …)` 을 출력한다. 다르거나 stamp 가 없으면 그 그룹을 돌리고, 유닛 pass 전체가 통과하고 실행 중 입력이 바뀌지 않았을 때만 그 그룹 stamp 를 쓴다. 건너뛴 그룹은 stamp 를 다시 쓰지 않는다(시각은 마지막으로 실제로 돈 시각).
  - 키를 못 구하면(파일을 읽을 수 없음, Xcode·시뮬레이터 조회 실패, 그룹 suite 가 `ParentodoTests` 에 없거나 그룹 입력 밖 파일에 선언됨) 그 그룹을 돌리고 stamp 를 쓰지 않는다. git 체크아웃이 아니면 아무것도 하지 않아 이전과 똑같이 돈다. `--no-skip` 또는 `PARENTODO_RENDER_NO_SKIP=1` 은 모든 그룹을 강제로 돌리며, 통과하면 stamp 를 쓴다.
  - M4 측정(그룹 분리 전, 13개 전부 건너뜀): 전체 365–370초, 건너뜀 246초, 커버리지 87.4% → 86.9%. 키 계산은 preflight 스크립트 테스트와 같은 `build/lib/input-digest.sh`(`input_digest`, `input_stamp_path`)를 쓴다. 테스트는 `scripts/build/local-build.test.js` 의 render 항목.
- `verify/verify-arch.sh`: 아키텍처 룰 테스트, 소스 검사, SwiftLint, DS 카탈로그 검사(`check-ds-catalog.sh`)를 한 번에 실행한다.
- `verify/check-localization-tables.js`: 코드가 쓰는 키(`AppStrings.*`, `ScheduleEditStrings.*`, `String(localized:table:)`, `LocalizedStringResource(_:table:)`, `SiriDialog.text/dialog`, `Summary(_:table:)` — 매개변수는 `${name}` 으로 읽는다)가 해당 테이블(String Catalog 또는 `<lang>.lproj/Siri.strings`)에 없거나, `table:` 없이 Localizable 을 읽거나(`shortTitle:` 에 문자열 리터럴을 넘기는 경우 포함), 카탈로그의 `sourceLanguage` 가 개발 언어 `en` 이 아니거나, 카탈로그 항목에 en·ja·ko 값 중 하나라도 없거나, `AppShortcut` 의 `phrases:` 문구(`\(.applicationName)` 은 `${applicationName}` 으로 읽는다)가 `AppShortcuts.xcstrings` 에 없거나, `.strings` 키가 한 언어에서 빠졌거나, 번역의 서식 인자 개수가 en 과 다르면 실패한다. 알림·오류·Siri 문구를 만드는 파일(`USER_TEXT_FILES`)에서는 지역화 호출 밖의 영어 문장 리터럴도 실패로 본다. 부모에게 보이지 않는 내부 문구는 `INTERNAL_LITERALS` 에 이유와 함께 등록한다. 키를 계산해서 넘기느라 기본 문구가 따로 떨어진 경우는 `KEYED_FALLBACKS` 에 키와 함께 등록하고, 검사기가 그 키의 en 값과 리터럴이 같은지 확인한다. 같은 검사기는 VoiceOver 가 영어 심벌 이름을 읽지 않도록, `Image(systemName:)`·이름으로 만든 `Image(...)` 의 수식어 체인에 `.accessibilityHidden` 이나 `.accessibilityLabel` 이 없거나 `ContentUnavailableView` 에 `systemImage:` 문자열을 넘기면 실패한다(`Image(decorative:)`, `Image(uiImage:)` 는 제외). preflight `check_localization_tables` 가 호출한다. 키 이름을 변수로 넘기는 호출은 정적으로 볼 수 없으므로 카탈로그 전체의 ja 검사로 대신한다.
- `verify/check-doc-source-paths.sh`: 문서에 적힌 `parentodo-ios/Parentodo/Sources/*.swift` 경로가 실제로 존재하는지 검사한다. pre-commit hook이 호출한다.
- `verify/check-ds-catalog.sh`: `DesignSystem/Components` 의 파일 최상위 `struct DS…: View` 가 모두 `DSCatalog*.swift` 의 specimen 으로 그려지는지 검사한다. 카탈로그가 프리뷰·렌더 테스트·캡처의 단일 목록이라, 빠진 컴포넌트는 세 가지를 모두 잃는다.
- `dev/local-dev.sh`: Firebase emulator와 앱 실행 구현. 진입점은 `scripts/local-dev.sh`.
- `dev/seed-emulator-data.js`: `local-dev.sh --seed`가 호출하는 에뮬레이터 시드. 사용자 토큰으로 **규칙을 통과해서** 쓰므로, 필드·문서 ID·부트스트랩 순서가 계약과 어긋나면 403으로 실패한다.
- `dev/emulator-lib.sh`: Auth/Firestore emulator 시작/재사용 공통 로직. `firebase.json`은 Firestore DB 3개를 배열로 선언하고, firebase-tools는 다중 DB 설정에서 Rules를 로드하지 않는다. 그래서 오프셋 0을 포함한 모든 suite를 `(default)` DB만 남긴 `.firebase-emulators.<scope>.json`으로 띄운다. 시작 직후와 재사용 전에 `emulator_rules_enforced`가 비인증 쓰기가 403인지 확인한다. 설정 생성(`_emu_write_config`)과 이 확인은 `dev/emulator-rules.sh`에 있고 `emulator-lib.sh`가 source한다. 200이면 Rules가 로드되지 않은 것이므로 시작·재사용을 거절하고, 응답이 없으면 blocked로 보고한다. `dev/emulator-probe.sh`의 `emulator_probe`는 `start_or_reuse_emulators`의 거절 조건을 잠금·상태 쓰기 없이 미리 본다. scope를 고정하므로 subshell에서 부른다.
- `verify/run-functions-emulator-suite.sh [--port-offset N] [test files]`: `functions`의 `npm run test:emulator`가 호출한다. 단일 DB 설정인 `firebase.rules-test.json`으로 Auth/Firestore/Functions 에뮬레이터를 직접 띄워 Rules를 적용한 채 에뮬레이터 suite를 돌린다. 각 suite는 시작 전에 비인증 쓰기가 403인지 확인하고, 아니면 원인을 적은 메시지로 전부 실패한다.
- `build/build-slot.sh`: 병렬 빌드 슬롯 임대. acquire가 슬롯 번호, 에뮬레이터 포트 오프셋, 시뮬레이터, DerivedData 경로를 환경변수로 출력하고 release가 반납한다. lease가 끝나도(`run` 종료 포함) 시뮬레이터는 부팅된 채로 둔다. acquire는 다른 슬롯이 잡지 않았고 살아 있는 xcodebuild의 목적지도 아닌 iPhone 중 부팅된 기기를 먼저 고른다. 포트 표는 `dev/emulator-ports.sh`에 있다. 상세: [[policies/operations/local-build-deploy]].
- `build/build-paths.sh`: 빌드 스크래치 경로의 단일 출처. `derived-data-root`는 `/Volumes/Build/DerivedData`(볼륨 없으면 `/tmp`), `worktree-root`는 `/Volumes/Build/Worktrees`(볼륨 없으면 `~/parentodo-wt`)를 출력한다. `PARENTODO_BUILD_VOLUME_ROOT`로 볼륨 경로를 바꾼다.
- `tools/validate-*.js`, `tools/extract-*.js`: 문서/데이터 모델 검증용 Node 스크립트. 같은 이름의 `*.test.js`와 함께 유지한다.
- `tools/generate-tokens.js`: `tokens/tokens.json`에서 `DSColor`/`DSFont`/`DSDimension`을 생성한다. `--check`는 checked-in 출력이 소스와 어긋나면 실패하며, preflight가 이를 호출한다.
- `verify/check-split-equivalence.js`: base/head 두 ref를 비교해 base에 있던 테스트 이름이 head에서 사라졌거나 suite struct가 두 파일(ParentodoTests)에 중복 선언되면 실패한다. 테스트 이름은 Swift(`ParentodoTests`, `ParentodoUITests`)의 함수명과 JS(`scripts/**/*.test.js`, `functions/test/**`)의 `test("…")`/`it("…")` 제목이며(JS 는 `js: ` 접두), 이름 기준이라 파일 간 이동은 허용한다. 저장소는 실행 디렉터리의 git toplevel 이므로 루트에서 실행한다(preflight 가 이미 그렇게 한다). preflight check 19가 merge base와 HEAD로 호출한다.
- `review/review-receipt.sh`: 독립 리뷰 영수증 게이트. `record --range <base>..<head> --reviewer <name> --verdict APPROVE|REQUEST_CHANGES --report <path>`가 `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`을 쓰고, `verify [--base <sha>] [<rev>]`와 `verify-merge`가 APPROVE 영수증이 범위를 덮는지 확인한다. 테스트는 `scripts/review/review-receipt*.test.js` 8개 파일(공용 헬퍼는 `review-receipt.fixture.js`)이다. 테스트마다 실제 git 저장소를 만들어 느리므로, 실패 시 다시 돌리는 preflight 의 파일당 120초 제한을 한 파일이 넘지 않도록 관심사별로 나눠 둔다.
- **self 영수증** (`review/review-receipt.sh record --self`): 독립 리뷰 없이 레인 자신의 리뷰로 머지할 수 있는 예외다. `--reviewer` 는 레인 이름, `--report` 는 레인 보고서 경로이고 나머지 인자(`--range`, `--verdict`, `--evidence`, `--allow-non-head`)는 같다. 영수증 JSON 에 `"kind": "independent" | "self"` 가 들어가며 `kind` 가 없는 레거시 영수증은 independent 로 본다. self 영수증은 `<head>.self.json` 에 저장되어 독립 영수증(`<head>.json`)을 덮어쓰지 못하고, 영수증을 고를 때는 독립 영수증이 항상 먼저다. 같은 head 에 독립 REQUEST_CHANGES 가 있으면 self APPROVE 로 우회할 수 없다.
  - **적격 범위**: 머지로 실제 들어가는 범위의 모든 변경 경로가 허용 목록 안이어야 한다. 이미 만들어진 머지 커밋을 검사할 때(`verify <merge>`, 곧 `check-review-receipts.sh`)는 첫 부모`..`머지 커밋, 즉 머지가 dev/build 에 실제로 들인 변경을 본다. merge-base`..`병합되는 부모로 보면 레인 쪽 파일을 골라(`git checkout lane -- <file>`) dev/build 코드를 되돌리는 머지나, git 이 되돌림을 가리는 merge-base 를 고르는 criss-cross 머지를 놓친다. 머지가 아닌 커밋은 `--base`(없으면 영수증 base)`..<rev>` 를 본다. 훅(`verify-merge`)은 머지 중이면 먼저 merge-base(HEAD, 대상)`..`대상으로 레인 영수증을 확인하고, dev/build 쪽 머지면 이어서 인덱스로 만든 임시 머지 커밋(자체 내용 검사와 같은 커밋)을 `verify --base HEAD` 로 다시 검사해 HEAD`..`머지, 즉 커밋이 실제로 들일 변경으로 self 적격을 본다. 그래서 위 두 되돌림 머지는 `git merge` 든 `git merge --no-commit` 뒤의 `git commit` 이든 커밋 시점에 거부된다. 두 번째 검사는 거부만 더하며, 독립 영수증과 정직한 docs/테스트 self 머지는 그대로 통과한다. 옥토퍼스 머지는 범위 모드처럼 거부된다. `verify-report` 는 `verify-merge` 뒤에 돌며 merge-base(HEAD, 대상)`..`대상(머지 중이 아니면 영수증 base`..`대상)을 본다. 허용 목록은 (1) 테스트 폴더 `parentodo-ios/ParentodoTests/**`, `parentodo-ios/ParentodoUITests/**`, `functions/test/**`, `scripts/**/*.test.js` (안의 파일은 모두 허용하되 이름이 `AGENTS.md`/`CLAUDE.md` 인 파일은 제외), (2) `docs/**` 다. `docs/**` 에서도 `docs/.obsidian/**`, `docs/agents/**`(CLAUDE.md 가 가리키는 에이전트 스킬 설정), 경로 세그먼트에 `skills/`, `hooks/`, `.claude/`, `.agents/` 가 든 파일, 어느 깊이의 `AGENTS.md`/`CLAUDE.md` 는 제외하며, 모드 160000(서브모듈 gitlink)이 old/new 어느 쪽에든 있으면 거부한다(`git diff --raw -z --no-renames`). 루트·하위 `AGENTS.md`, `CLAUDE.md`, `README.md`, `GLOSSARY.md`, `.agents/**`, `.claude/**`, 훅, 스킬은 정책·설정이라 독립 영수증이 필요하다. 그 밖의 경로(앱·서버 코드, 다른 스크립트, rules, `project.yml`, 설정, `.github`)가 하나라도 있거나 diff 가 비면 독립 영수증이 필요하다. 경로는 `-z` 로 읽으므로 한글 파일명이 되고, 코드 파일을 docs 로 옮기면 코드 경로 삭제로 보인다.
  - **테스트 제거 검사**: 변경 경로에 테스트 경로가 있으면 `verify/check-split-equivalence.js <from> <to>` 도 통과해야 한다. 테스트 삭제·이름 변경은 거부된다. 이 검사보다 먼저, 테스트 경로 패턴에 맞는 파일 자체를 삭제하거나 이름을 바꾸면(`git mv` 포함, `--no-renames` 라 삭제+추가로 보인다) `test()` 제목이 없는 plain assert 파일이나 헬퍼라도 내용과 무관하게 독립 영수증이 필요하다(#96). 추가·수정은 그대로 적격이다. 비활성화도 삭제로 센다: 블록 주석(`/* */`, Swift 는 중첩 포함)과 Swift `#if false` 영역은 제거한 뒤 이름을 뽑고, JS 의 `test.skip`/`it.skip`/`*.todo`, 옵션 객체의 `skip`/`todo`, `describe.skip`/`suite.skip`/`*.todo` 호출 범위 안의 제목, Swift 의 `@Test(... .disabled ...)`(같은 줄의 `@Test func name()` 형태와 중첩 타입 안의 테스트 포함), `.disabled` 트레잇이 붙은 `@Suite` 안의 모든 테스트, 본문이 `throw XCTSkip(`/`try XCTSkipIf(true`/`try XCTSkipUnless(false` 로 시작하는 함수는 테스트로 세지 않는다. 이미 skip 인 테스트가 양쪽에 그대로 있으면 문제 없고, 제목 글자에 "skip" 이 들어간 테스트는 영향이 없다. 본문을 비우는 것, `@Test(.enabled(if: false))`, `#if false` 가 아닌 거짓 조건(`#if NEVER` 등), JS 의 `if (false) { test(...) }` 는 잡지 못한다(self 리뷰의 남은 위험으로 수용).
  - `record --self` 는 적격하지 않은 범위를 기록 시점에 거부하며(파일을 쓰지 않는다), 오류 메시지에 문제 경로나 사라진 테스트가 나온다. `verify`/`verify-report` 도 같은 판정을 다시 한다. `verify-report` 는 self 영수증에도 보고서 존재·5줄 이상·APPROVE 를 보지만 테스트 개수는 요구하지 않는다(`--evidence` 가 있으면 파일 존재만 본다).
  - **Docs Bot 절차**: Docs Bot 이 origin 에 직접 push 한 커밋(예: `docs/newsletter/`)은 영수증이 없으므로, pull 하는 쪽이 `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 로 self 영수증을 남긴 뒤 머지한다. 영수증 없이 통과시키지 않고, 봇 커밋 밑에 리뷰 안 된 코드 커밋이 있으면 범위에 코드가 들어가므로 거부된다. `fix/receipt-newsletter-exempt`(`ea99c70`, newsletter 전용 면제)는 이 규칙으로 대체되어 머지하지 않는다.
- `build/git-hooks/pre-merge-commit`: 리뷰 영수증 없이는 merge commit을 만들지 못하게 막는다. `scripts/install-git-hooks.sh`가 `core.hooksPath=scripts/build/git-hooks`를 설정하며 재실행해도 안전하다.
- `build/git-hooks/pre-commit`: 머지가 진행 중(`MERGE_HEAD` 존재, 브랜치 무관)이면 pre-merge-commit 과 같은 `verify-merge` + `verify-report` 를 돌리고 그 결과로 종료한다. 거부된 `git merge` 는 머지를 진행 중인 채로 두므로, 이 검사가 없으면 맨 `git commit` 으로 영수증 없이 끝낼 수 있었다. 머지가 아닐 때는 dev/build 에 `docs/` 밖 파일을 직접 커밋하는 것을 막는다.
- **머지 자체의 내용 규칙**: dev/build 쪽(HEAD 가 dev/build 의 조상이거나 dev/build ref 가 없음)에서 만든 머지는 자체 내용이 없어야 통과한다. 머지 커밋의 `git diff-tree -p --cc` 에서 부모 수 N 만큼의 `+` 또는 `-` 로 시작하는 줄, 바이너리, 훅이 없는 모드 변경이 자체 내용이다. 충돌 해결에서 양쪽 줄만 남기면 `+ `/` +` 줄만 나오므로 통과하고, 새 줄을 쓰면 거부된다. 커밋된 머지(`verify`, CI)는 이 경우 merged-parent 단축 경로가 적용되지 않고 오류가 자체 내용 경로와 "레인에 dev/build 를 머지해 해결하고 그 결과를 영수증으로 받으라" 는 안내를 낸다. 진행 중인 머지(`verify-merge`)는 `git write-tree` + `git commit-tree` 로 임시(dangling) 머지 커밋을 만들어 같은 검사를 한다. 레인이 dev/build 를 자기 쪽으로 머지하는 반대 방향은 그대로이며, 그 내용은 레인의 다음 영수증 범위에서 net diff 로 판단한다.
- 영수증 불일치 오류는 해당 rev 와 관련된 영수증만 사유로 든다: rev 를 덮는데 base 가 줄 밖이면 `wrong base`, rev 이전에서 끝나면 `does not cover`, 둘 다 아닌 다른 레인의 영수증은 무시하고 `no receipt for` 로 떨어진다. 보고 순서는 verdict, self, 자체 내용, base, cover, none 이다.
- `review/check-review-receipts.sh <base>..<head>`: 훅을 쓸 수 없는 CI/`--no-verify` 경로에서 같은 검증을 수행한다. 리뷰 영수증을 다른 체크아웃에서 가져올 때는 `PARENTODO_REVIEW_RECEIPTS_DIR`을 쓴다. 범위 끝만 보지 않고 범위의 first-parent 커밋(`git rev-list --first-parent <base>..<head>`)을 오래된 것부터 하나씩 각자의 첫 부모를 `--base` 로 `verify` 하므로, 범위 안의 모든 착지를 검사한다. 머지와 코드 착지에는 영수증이 있어야 한다. 실패한 커밋은 첫 번째만이 아니라 모두 보고한다. 머지 아래의 레인 커밋은 그 머지의 영수증이 덮으므로 따로 보지 않는다. 영수증은 머지와 origin 에서 pull 한 Docs Bot 커밋에만 요구한다는 서면 규칙(CLAUDE.md)을 그대로 따른다. 그래서 dev/build 에 직접 올린 커밋(부모 하나) 중 부모`..`커밋이 self 적격(허용 목록 안, 테스트 삭제·이름 변경·비활성화 없음, `AGENTS.md`/`CLAUDE.md`·`.claude`/`.agents`·훅·스킬·gitlink 없음)이고 Docs Bot 커밋이 아니면 영수증 없이 통과한다(`review-receipt.sh direct-exempt <rev>`). pre-commit 이 허용하는 직접 docs 커밋과 같은 범위다. Docs Bot 커밋(작성자 이름에 `Docs Bot` 이 들어가거나 이메일이 `bot@parentodo.local`)은 위 Docs Bot 절차대로 self 영수증(`record --self --allow-non-head --range <부모>..<봇 커밋>`)이 있어야 하고, 코드가 든 직접 커밋은 영수증이 있어야 한다. 면제되지 않은 직접 커밋은 오류에 면제되지 않은 사유도 함께 나온다. 빈 범위는 통과한다. `verify` 는 rev 를 덮을 수 있는 영수증(head 가 rev 의 병합 부모를 포함하고 base 가 rev 의 이력 안에 있는 것)만 먼저 시도하고, 그것으로 안 될 때만 전체 영수증을 다시 훑어 정확한 사유를 낸다. 영수증 중 하나라도 비었거나 읽을 수 없거나 baseSha/headSha 가 없거나 닫히지 않은 문자열이 있으면 빠른 경로는 후보를 내지 않고 전체 검사가 판정한다(전체 검사는 그런 영수증을 malformed 로 거부하므로, 빠른 경로가 그것을 건너뛰어 통과시키면 안 된다). Termux(SD 카드)에서 모든 착지가 영수증으로 덮인 착지 200개·영수증 200개 범위가 약 65초다. 덮이지 않은 착지가 있는 경우(착지마다 전체 영수증을 다시 훑는다)는 여기서 측정하지 않았다.
- `review/review-receipt.sh record --evidence <lane report>`: 영수증에 레인 보고서 경로(`laneReportPath`)를 함께 저장한다. `verify-report` 는 리뷰 보고서에 APPROVE 가 있는지 보는 데 더해, `laneReportPath` 가 있으면 그 보고서의 `DONE-VERIFIED` 와 `Executed N>0` 까지 확인한다(필드가 없는 레거시 영수증은 경고만).
- **영수증 순서 규칙**: 영수증의 base 는 그 레인 head 의 **조상**이어야 검증을 통과한다. 그러므로 `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD` 순서를 지킨다. 병합 전에 기록하면 형식은 맞지만 존재하지 않는 diff 범위를 주장해 훅이 거부한다(2026-11-12 `birth` 레인에서 실제 발생). dev/build 가 여러 번 움직이는 병렬 라운드에서 이 순서를 어기기 쉽다.
- `build/xcodebuild-test.sh`: 지정 테스트 실행의 유일한 통로. `-only-testing:Target/Suite` 의 Suite 를 `parentodo-ios/ParentodoTests` 의 실제 struct/class 이름과 대조해 매칭이 없으면 exit 4 로 멈추고 가까운 이름을 제시한다. 같은 DerivedData 를 쓰는 살아있는 xcodebuild 가 있으면 exit 3, 로그에 실행 개수가 없거나 0이면 exit 5. 성공하면 `EXECUTED=<n> RESULT=pass|fail` 을 출력한다. 테스트는 `scripts/build/xcodebuild-test.test.js`.
  - **한 번 빌드, 여러 번 테스트.** 인텔 빌드 Mac에서는 컴파일이 CPU를 차지하므로, 같은 소스로 여러 suite를 돌릴 때는 두 단계로 나눈다.
    ```
    ~/.local/bin/buildslot scripts/build/xcodebuild-test.sh build -derivedDataPath <dd> -destination 'platform=iOS Simulator,id=<udid>' [-scheme ParentodoUITests]
    ~/.local/bin/buildslot ~/.local/bin/simpool scripts/build/xcodebuild-test.sh test -derivedDataPath <dd> -destination 'platform=iOS Simulator,id={SIM}' -only-testing:ParentodoTests/<Suite>
    ```
    `build` 는 `build-for-testing` 을 실행하고 `<dd>/build-once/<Scheme>.record` 에 worktree, HEAD, 소스 digest(`git diff HEAD` + `parentodo-ios/` 아래 untracked 파일), 빌드 인자 digest(목적지는 `platform=` 만 반영)와 `.xctestrun` 이름을 남긴다. 같은 소스와 같은 빌드 인자로 다시 부르면 `BUILD=reused` 를 출력하고 xcodebuild 를 부르지 않는다. 빌드 설정(`-- KEY=VALUE`)이 바뀌면 다시 빌드한다. 두 스킴은 같은 `Debug-iphonesimulator/Parentodo.app` 을 쓰므로, xcodebuild 를 부르는 `build` 는 그 DerivedData 의 모든 스킴 기록을 먼저 지운다. 그래서 두 스킴을 번갈아 테스트하려면 스킴마다 `<dd>` 를 따로 쓴다(같은 `<dd>` 면 나중 `build` 가 앞 스킴의 기록을 지워 그 스킴의 `test` 가 exit 6 이 된다). 빌드 중에 소스가 바뀌면 기록하지 않는다.
  - `test` 는 그 `.xctestrun` 으로 `test-without-building` 을 실행한다. 기록이 없거나, worktree·HEAD·소스 digest 가 다르거나, 실행 중에 빌드가 바뀌면 **exit 6** (`STALE=<항목>`)으로 멈춘다. 오래된 빌드로 초록이 나오지 않게 하기 위한 거절이다. 같은 DerivedData 에 살아 있는 빌드가 있으면 exit 3, 다른 `test` 실행과는 함께 돈다.
  - `test` 실행마다 `RUN_DIR`(로그 `xcodebuild.log`, `Result.xcresult`)과 `.xctestrun` 복사본을 따로 만든다. `PARENTODO_EMULATOR_PORT_OFFSET`(build-slot 이 준 값)은 이 복사본의 환경 변수로 들어가므로 동시 실행이 서로의 에뮬레이터를 부르지 않는다. `KEY=VALUE` 빌드 설정은 테스트 시점에 효과가 없으므로 `test` 가 exit 2 로 거절한다. 빌드 설정은 `build` 에 준다.
  - 단계 없는 기존 호출(빌드+테스트 한 번)은 그대로 동작하고, 같은 DerivedData 의 build-once 기록을 지운다.
  - `check -only-testing:...` 은 빌드·목적지·기기 없이 선택자만 검사한다(`SELECTORS=ok`). `simpool`/`buildslot` 이 기기나 슬롯을 기다리기 전에 부른다. 공백이 든 선택자(zsh 에서 `$sel` 을 한 단어로 넘긴 목록)는 모든 모드에서 exit 4 로 거절하고 배열 사용법을 보여 준다: `sel=(-only-testing:ParentodoTests/A -only-testing:ParentodoTests/B)` 후 `"${sel[@]}"`.
  - UI 테스트(`-scheme ParentodoUITests` 로 build)는 iPhone 12 타입 기기 어느 쪽에서든, 그리고 UDID로 지정한 iPhone Duo 에서 돈다(`PARENTODO_SIMULATOR_ID=<Duo UDID>`). 그 밖의 기기 타입은 거절한다. 동시 UI 실행 수는 Mac마다 `~/.config/parentodo/ui-test-max-concurrent`(기본 1, opti 는 1)로 정하고, 넘는 실행은 차례를 기다린다(기본 3600초 뒤 exit 2). UI 실행은 `build-slot.sh run --ui` 로 감싸며, 이 대기는 슬롯·기기·에뮬레이터를 잡기 전에 아무것도 쥐지 않고 한다. 빌드 슬롯 해제는 기기를 내리지 않는다. `build-slot.sh run --ui`(대기열, 오프셋·iPhone 12 임대) + `start_or_reuse_emulators` 로 감싼다. `xcodebuild-test.sh` 는 에뮬레이터를 띄우지 않는다. 명령과 이유는 [[policies/operations/simulator-operating-rules]] 의 "UI 실행 절차".

## 스크립트 테스트

- 테스트는 대상 스크립트 옆에 둔다(`scripts/**/<name>.test.js`). 전체는 `node --test scripts/*.test.js scripts/**/*.test.js` 로 돌린다.
- 남길 가치가 있는 테스트는 “깨지면 조용히 잘못된 초록이 나오는 규칙” 을 고정하는 것뿐이다: `review-receipt`, `xcodebuild-test`, `check-modularity`, `check-split-equivalence`. 죽은 도구의 테스트는 도구와 함께 지운다.
- 프리플라이트의 스크립트 테스트 검사(`check_script_tests`)는 `scripts/**/*.test.js`와 `parentodo-ios/scripts/**/*.test.js`를 전부 한 번의 병렬 `node --test` 호출로 돌린다. 호출 전체에 600초 제한이 있다. 호출이 실패하면 파일을 하나씩(파일마다 120초 제한) 다시 돌려 실패한 파일 이름과 함께 refuse한다. 각 파일은 혼자 통과하는데 함께 돌릴 때만 실패하면 그렇게 적고 refuse한다. 통과하면 체크아웃 digest(`build/lib/input-digest.sh` 의 `input_digest`, 렌더 suite 건너뛰기와 공용)를 worktree의 git 디렉터리(`parentodo-script-tests.stamp`, `PARENTODO_SCRIPT_TESTS_STAMP`로 바꿀 수 있음)에 남기고, 다음 실행은 digest가 같으면 건너뛴다. digest는 node 버전과, iOS 앱 소스와 테스트 트리(`parentodo-ios/Parentodo/Sources/`, `parentodo-ios/ParentodoTests/`, `parentodo-ios/ParentodoUITests/`)를 뺀 모든 추적·미추적 파일의 이름과 내용을 덮는다. 스크립트 테스트나 그 테스트가 부르는 스크립트가 실제 체크아웃에서 읽는 이 트리의 파일은 `checks-scripts.sh`의 `SCRIPT_TESTS_DIGEST_REINCLUDE`에 적는다. 테스트가 그런 파일을 이름으로 읽는데 목록에 없으면 `preflight-doctor.test.js`가 실패한다. 새 테스트는 목록 등록 없이 자동으로 돈다. 실제 인프라(빌드 슬롯 임대, 시뮬레이터 부팅, 에뮬레이터 기동)가 필요한 suite만 `scripts/verify/preflight/checks-scripts.sh`에서 이유와 함께 제외한다.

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
