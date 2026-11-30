# Parentodo Scripts

루트 운영/검증 스크립트. 앱 빌드 시스템이 아니라 로컬 개발, CI 보조, 데이터 모델 검증 도구다.

## 구조

작업 종류별 폴더로 나눈다: `build/`(빌드·슬롯·시뮬레이터), `verify/`(preflight와 check 계열), `review/`(리뷰 영수증 게이트), `dev/`(emulator·recorder), `release/`(배포·릴리스 검증), `tools/`(일회성 Node 도구). 테스트는 대상 스크립트 옆에 둔다.

문서에 적힌 진입점 6개는 루트에 3줄 shim으로 남는다: `local-build.sh`, `build-slot.sh`, `install-git-hooks.sh`, `local-dev.sh`, `preflight-doctor.sh`, `review-receipt.sh`. shim은 같은 argv로 구현을 exec하고 같은 exit code를 돌려준다. 새 호출자는 구현 경로를 직접 써도 된다.

## 주요 스크립트

- `build/local-build.sh`: iOS 빌드/테스트/커버리지/시뮬레이터 실행의 표준 구현(`--phase`로 단계 선택).
- `build/render-suites.txt`: unit pass가 입력이 바뀔 때만 돌리는 렌더·펠트 suite 목록과 입력(형식은 파일 머리말). `render` 그룹 입력에서 `parentodo-ios/Parentodo/`·`ParentodoTests/`를 좁히지 않는다. 캡처 suite는 Store·Models·ViewModels·App 코드까지 거쳐 그린다. `--no-skip` 또는 `PARENTODO_RENDER_NO_SKIP=1`은 `render` 그룹을 강제로 돌린다. `felt-scroll` 그룹(`FeltSurfaceScrollPerfTests`)은 소유자 결정(2026-11-22)으로 기본 꺼짐이다(테스트 코드는 그대로, 범위 축소이지 수정이 아님). 켜려면 `PARENTODO_FELT_SCROLL=1`, stamp가 맞아도 강제로 돌리려면 `--no-skip`을 같이 쓴다.
- `verify/verify-arch.sh`: 아키텍처 룰 테스트, 소스 검사, SwiftLint, DS 카탈로그 검사(`check-ds-catalog.sh`)를 한 번에 실행한다.
- `verify/check-localization-tables.js`: 지역화 키·테이블·VoiceOver 검사(실패 조건은 파일 머리말). 부모에게 보이지 않는 내부 문구는 `INTERNAL_LITERALS`에 이유와 함께, 키를 계산해서 넘기는 기본 문구는 `KEYED_FALLBACKS`에 키와 함께 등록한다. 검사를 피하려고 다른 방법을 쓰지 않는다.
- `dev/local-dev.sh`: Firebase emulator와 앱 실행. `dev/seed-emulator-data.js`(`--seed`)는 사용자 토큰으로 **규칙을 통과해서** 쓰므로, 필드·문서 ID·부트스트랩 순서가 계약과 어긋나면 403으로 실패한다.
- `dev/emulator-lib.sh`: emulator 시작·재사용(`start_or_reuse_emulators`). Rules가 로드됐는지(비인증 쓰기 403) 확인하고 아니면 거절한다. `firebase emulators:start`를 `firebase.json`으로 직접 띄우지 않는다 → [[policies/operations/firebase-emulator-testing]].
- `build/build-slot.sh`, `build/build-paths.sh`: 병렬 빌드 슬롯과 스크래치 경로의 단일 출처 → [[policies/operations/local-build-deploy]]. `run`은 다른 레인이 쥔 시뮬레이터를 도착 순서대로 최대 `BUILD_SLOT_WAIT_SECONDS`(기본 18000초) 기다린다. 슬롯이 모두 차 있어도 같은 시간 동안 기다린다. `run --ui`는 슬롯이 모두 차 있으면 기다리지 않고 바로 종료 코드 2로 끝난다. 슬롯 수는 Mac 전체 상한이며, `PARENTODO_BUILD_SLOTS`로는 2를 넘지 못하고 `--slots N`만 넘긴다. 기다리지 않으려면 `run --no-wait`(바로 종료 코드 2).
- `build/lib/m4-simulator.sh`·`.js`: M4(`Jasons-MacBook-Air`)는 iPhone Duo 시뮬레이터만 쓴다. 시뮬레이터를 고르거나 부팅하거나 `-destination`으로 삼는 스크립트는 셸에서 `m4_simulator <label> <udid>`(빈 UDID는 M4에서 Duo가 된다)나 `m4_destination <label> <destination>`, node에서 `m4Simulator`·`m4Destination`을 직접 부른다. 빠뜨리면 `verify/checks.d/75-simulator-guard.sh`가 커밋을 막는다 → [[policies/operations/simulator-operating-rules]] 규칙 8.
- `build/lib/proc-start.sh`: 임대·잠금·대기 표·UI 실행 기록·부팅 스탬프의 주인 시작 시각을 `proc_start`(`LC_ALL=C TZ=UTC0 ps -o lstart=`)로 기록하고 `proc_same_start`로 비교한다. `ps -o lstart=`를 직접 비교하지 않는다. 로케일이나 시간대가 다른 셸이 살아 있는 주인을 죽은 것으로 본다 → [[policies/operations/simulator-operating-rules]] 규칙 9.
- `tools/validate-*.js`, `tools/extract-*.js`: 문서/데이터 모델 검증용 Node 스크립트. 같은 이름의 `*.test.js`와 함께 유지한다.
- `tools/generate-tokens.js`: `tokens/tokens.json`에서 `DSColor`/`DSFont`/`DSDimension`을 생성한다. 생성 파일을 손으로 고치지 않는다(preflight가 `--check`로 거부).
- `verify/check-split-equivalence.js`: base에 있던 테스트 이름이 head에서 사라지면 실패한다(이름 기준, 파일 간 이동은 허용). 이름은 개수로 센다: base 에 두 파일로 두 번 있는 이름은 head 에도 두 번 있어야 하며, 한 사본만 지워도 실패다. 의도한 이름 변경은 `verify/split-equivalence-renames.json`에 {file, from, to, reason, commit} 항목으로만 허용하며(와일드카드 없음, `to`가 head의 같은 파일에 있어야 하고 `from`이 그 파일에 남아 있으면 실패). 이 범위의 항목(`from`이 base 의 그 파일에 있고, `commit`이 base 이후·head 의 조상이며 자기 변경에서 그 파일의 `from` 사본을 줄인 커밋인 항목. 다른 항목은 이전 변경의 기록이라 아무것도 면제하지 않고 검사도 받지 않는다)마다 그 파일에서만 `from` 한 사본이 면제되고(한 (file, from)의 항목 수는 그 파일이 잃는 사본 수를 넘을 수 없고, 모든 필드가 같은 항목 두 번은 실패), head 의 `to` 개수는 base 의 `to` 개수에 그 `to`로 들어오는 항목 수를 더한 값 이상이어야 한다(이름 변경이 사라진 테스트를 숨기지 못하게). 기능을 지우면서 함께 지운 테스트는 {file, from, removed: true, reason, commit} 항목으로만 허용한다: `reason`이 있어야 하고, 두 항목 모두 `commit`은 16진 7-40자 sha 다(`HEAD` 같은 이름은 안 됨). 커밋은 자기 sha 를 담을 수 없으므로 바꾸는 커밋에는 `"commit": "0000000"`을 쓰고 실제 sha 는 다음 커밋에서 채운다. `0000000`은 `--staged`(아직 sha 가 없다)에서, 그 항목이 HEAD 의 목록에 없이 새로 staged 된 경우에만 이 범위의 항목이고, `--all`·CLI 는 실제 sha 를 요구한다. 이 항목을 쓰는 범위는 self 영수증을 받을 수 없다(`self-eligible.sh`가 `--self`로 돌린다). 항목 추가는 사유와 독립 영수증이 필요하다. 루트에서 실행한다. 훅 `checks.d/63-test-renames.sh`(`TEST_RENAME`)가 같은 검사를 한다: pre-commit(`--staged`)은 테스트 파일이나 이름 변경 목록이 staged 일 때 staged 트리를 HEAD와 비교하고, pre-push(`--all`)는 HEAD를 dev/build 와 origin/dev/build 중 있는 것과의 모든 merge-base(`git merge-base --all`, 두 ref 가 갈라져 레인이 두 끝을 다 가지면 기준이 둘이며 어느 기준에서든 사라진 테스트는 실패. dev/build 로의 push 는 push 의 원격 쪽(`PARENTODO_PUSH_BASE`)을 쓴다. 레인 ref 로의 push(`PARENTODO_PUSH_REF` 가 dev/build·main·prod/build 가 아님)에서 HEAD 가 로컬 dev/build 끝이면 HEAD 는 이미 로컬에 착지한 내용이라 HEAD 자신이 기준이다(새로 판정할 범위가 없다. 그 내용은 dev/build 를 원격에 push 할 때 원격 쪽 기준으로 판정된다). HEAD 와 같은 ref 중 기준으로 남는 것은 로컬 `refs/heads/dev/build` 뿐이다(`PARENTODO_RATCHET_BASE=HEAD` 는 기준이 되지 않는다). 두 ref 는 전체 이름(`refs/heads/dev/build`, `refs/remotes/origin/dev/build`)으로 읽으므로 같은 이름의 태그나 다른 ref 가 대신하지 못한다. 그 밖(손으로, CI, main·prod/build push)에서 HEAD 가 로컬 dev/build 끝이면 origin/dev/build 를 쓰고 HEAD 자신은 기준이 되지 않는다. `verify/lib/landing-base.js`, `check-arch-ratchet-raise.js`·`check-pinned-test-values.js`·`check-doc-line-cites.js` 도 같은 함수를 쓴다)와 비교하고, 둘 다 없거나 merge-base 가 없으면 실패한다(기준을 모르면 통과시키지 않는다). 그래서 항목 없는 이름 변경은 착지가 아니라 커밋 때 막힌다. 모든 테스트 파일을 `git cat-file --batch` 한 번으로 읽어 전체 비교가 M4에서 약 1초다.

## 저장소 가드 (`verify/checks.d/`, 진입점은 `verify/run-checks.sh`)

- 형식: `checks.d/<NN>-<이름>.sh`가 `--staged`(pre-commit, 스테이징된 파일) 또는 `--all`(pre-push·CI)로 실행된다. exit 1 = 위반이고 메시지는 `<ID>: <무엇이> at <file:line>. Fix: <고치는 법>.`이다. 경고는 없다. 목록: `FORMAL_SYNC`(40, `check-formal-sync.js`), 토큰 신선도·대비(41, `tools/generate-tokens.js --check`, `tools/check-token-contrast.js`), `GLOSSARY`(42, `check-glossary.js`), `FORMAL_TRACES`(43, `check-formal-model.js`), `FN_OTEL_PIN`·`EMULATOR_PORT_LITERAL`·`DISPLAY_NAME`·`FONT_REGISTERED`·`TOOL_WORDS`·`TEST_REFERENCE`(55, `check-repo-guards.js`), `DOC_LINE_EOF`·`DOC_LINE_PATH`·`DOC_LINE_AMBIGUOUS`·`DOC_LINE_PIN`·`DOC_LINE_DRIFT`(14, `check-doc-line-cites.js`). 문서(`docs/**/*.md`, `.agents/**/coverage.txt`, 역사 기록 제외)의 `경로:줄`·`경로:a-b`·`경로:a,b-c` 인용은 파일 끝 안에서 끝나야 한다(`DOC_LINE_EOF`). 확장자에 글자가 있고 `/` 로 시작하지 않는 경로가 인용이며(비율 `4.5:1`·호스트 `127.0.0.1:8080`·절대 경로는 아님, 앞의 `./`·`../` 는 뗀다), 추적 파일이 없으면(이 변경이 지우거나 옮긴 파일 포함) 실패한다(`DOC_LINE_PATH`). 파일 이름만 쓴 인용이 둘 이상의 파일에 맞으면 후보 전체 경로를 보여 주며 실패한다(`DOC_LINE_AMBIGUOUS`). 코드를 바꾸는 커밋은 그 파일을 가리키는 인용의 부모 리비전 줄 내용을 다시 찾아, 부모와 새 파일에서 각각 한 곳뿐인데 줄이 달라졌으면 새 번호를 주며 실패한다(`DOC_LINE_DRIFT`, `--staged` 는 HEAD 대비, `--all` 은 HEAD^ 대비, 머지 커밋은 건너뜀). 내용이 사라진 인용은 실패시키지 않고 터미널(디스크립터 3)에 알린다. 같은 커밋에서 그 인용의 번호를 고쳤으면 통과한다(번호를 그대로 두고 줄만 고친 경우는 검사한다). 한 리비전의 코드를 기록한 날짜 있는 스냅샷 문서(파일 이름에 YYYY-MM-DD 가 있는 `docs/research/**`, 또는 `docs/figma-sync/baseline-<날짜>*.md`, 목록은 검사 머리말의 `PIN_DOCS` 하나)만 첫 10줄 안에 `<!-- cites-at: <커밋> -->` 한 줄(이 형식 하나만)로 그 리비전을 밝힐 수 있다. 커밋은 있어야 하고 HEAD 의 조상이어야 한다(`DOC_LINE_PIN`). 그러면 인용은 그 커밋의 파일로 판정하고(`git show <커밋>:<경로>`), DRIFT 는 그 문서를 건너뛴다. 표시를 추가·변경하면 훅·푸시(디스크립터 3)와 게이트(`gate-runner.js` 가 `--policy <base>` 출력)에 `DOC_LINE_POLICY` 줄이 나온다. 예: `docs/figma-sync/baseline-2026-11-15.md`(800c134d).
- 기존 위반은 래칫 baseline JSON(파일별 count + reason)이다: `verify/glossary-baseline.json`, `tools/token-contrast-baseline.json`. 숫자는 줄어들 때만 바뀌고, 늘면 실패하며, 줄었는데 안 낮추면 실패한다. `verify/formal-sync-baseline.json` 은 숫자 없이 reason 만 둔다: FORMAL_SYNC 검사가 트리에 없던 커밋의 지연만 허용하고, 검사가 있는 커밋의 drift 는 항상 실패한다. 인라인 억제는 없다. Apple·GitHub API 이름은 `check-glossary.js`의 `ALLOW`에 이유와 함께 적는다.
- 공식 형식 모델(`.agents/skills/formal-*`)은 `coverage.txt`(`sync <sha>` + 덮는 파일)를 가진다. 덮는 파일이 sync 이후 바뀌면 `FORMAL_SYNC`가 실패한다. 고치는 법: `/maintain-formal-verification-skill` 후 sync 줄을 옮긴다.
- `formal-date-scheduler`의 거부와 고치는 법. `FORMAL_TRACES`(훅): `coverage.txt` 파일·스킬 폴더·`FormalTraces/`를 건드린 변경에서 커밋된 TLC trace가 모델과 다르다. `check.sh` 다음 `export-traces.sh`를 돌리고 다시 만든 trace를 모델 변경과 함께 커밋한다. `FORMAL_MODEL`(checks.d 검사가 아니라 full 머지 게이트 단계 `check-formal-model.js --gate`, 경로 필터 없음, 같은 단계에서 `FORMAL_TRACES`도 돌린다): `Error: Invariant ... is violated` 가 있으면 불변식 위반이다. 반례의 마지막 상태를 읽고 코드나 모델 규칙을 고친 뒤 `check.sh`가 0으로 끝날 때까지 돌린다. 그 줄이 없는 실패(JVM 시작 실패, 파싱 오류, 메모리 부족)는 `FORMAL_MODEL: BLOCKED` 와 로그 끝부분을 보이고, 코드를 고치라고 하지 않는다. 둘 다 Java 17+·`tla2tools.jar`가 없거나, jar 의 sha256 이 `export-traces.sh` 의 `PINNED_JAR_SHA256` 과 다르면 막는다. 고정된 jar 는 GitHub 릴리스 v1.7.4 의 `tla2tools.jar`(TLC 2.19)이고 최신 릴리스가 아니다. Fix 문구가 내려받기·`shasum -a 256` 확인 명령과, `TLA2TOOLS` 가 다른 jar 를 가리킬 때 그것을 지우는 법을 알려 준다. `make setup FULL_GATE=1`이 같은 점검(sha256 포함)을 한다(`JAVA`·`TLA2TOOLS`로 지정 가능).

## 리뷰 영수증 (`review/review-receipt.sh`)

- 독립: `record --range <base>..<head> --reviewer <id> --author <id> --verdict APPROVE|REQUEST_CHANGES --report <path> --evidence <lane report>`. `<id>`는 `agent:<runtime>:<세션·에이전트 id>` 또는 `human:<이름>`이고 자유 문자열은 거부된다. 리뷰어와 저자는 달라야 하고, 에이전트 세션은 `human:` 리뷰를 기록할 수 없다. 리뷰 보고서에는 리뷰어 id와 head SHA가 적혀 있어야 한다. 레인 보고서(`--evidence`)는 비어 있지 않은 마지막 줄이 정확히 `Lane-Status: DONE-VERIFIED head=<40자 head SHA> executed=<N>`(N>0)이어야 하고, 다른 마지막 줄은 거부된다. `--range` 값은 `review-receipt.sh range`가 고정 SHA로 출력한다.
- 리뷰어가 **다른 Claude Code 세션**일 때의 예. 세션 id는 각 세션에서 `echo "$CLAUDE_CODE_SESSION_ID"`로 본다(저자는 자기 id를 리뷰어에게 알려 준다). 같은 세션의 서브에이전트가 리뷰하면 Agent 도구 결과의 agentId를 쓴다. 리뷰어는 보고서 첫머리에 아래 네 줄을 적고, 레인 worktree에서 기록한다:
  ```
  Reviewed head: <레인 head의 40자 SHA>
  Reviewer: agent:claude:<리뷰어 세션 id>
  Unproven: none
  Out of scope: none
  ```
  ```
  R=$(scripts/review-receipt.sh range)
  scripts/review-receipt.sh record --range "$R" --reviewer agent:claude:<리뷰어 세션 id> --author agent:claude:<저자 세션 id> --verdict APPROVE --report <리뷰 보고서 경로> --evidence <레인 보고서 경로>
  ```
- 기록 시점에 worktree가 깨끗해야 한다(미커밋·untracked 파일이 있으면 거부). APPROVE 보고서에 "Unproven" 항목이 남아 있거나 판정 줄이 템플릿 그대로면 거부된다. 이 변경 밖이거나 신뢰에 필요 없는 항목은 `Out of scope:` 아래에 `- <항목> — <이유>` 한 줄로 적으며, 이유가 있으면 APPROVE를 막지 않고 이유가 없으면 거부된다.
- self: 같은 인자에 `--self`, `--reviewer`는 레인 이름, `--report`는 레인 보고서. 적격하지 않은 범위는 기록 시점에 문제 경로와 함께 거부된다. 같은 head에 독립 REQUEST_CHANGES가 있으면 self APPROVE로 우회할 수 없다.
- **순서**: `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD`. 영수증 base는 레인 head의 조상이어야 한다. 병합 전에 기록하면 훅이 거부한다.
- **짧은 머지 리뷰**: 이미 APPROVE 영수증이 있는 레인이 dev/build 를 머지했고 리뷰어가 그 머지의 해결만 다시 봤다면 `record --merge-only --range <병합된 dev/build 부모>..<머지 커밋>` 으로 기록한다(나머지 인자는 독립 영수증과 같다). 이 영수증은 머지의 첫 부모(머지 전 레인 head)에 자기 APPROVE 영수증이 있을 때만 통한다. 리뷰어가 범위 전체를 다시 읽었을 때만 `--merge-only` 없이 기록한다.
- Docs Bot 커밋 pull: `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 뒤 머지한다.
- 훅(`pre-commit`, `commit-msg`, `pre-merge-commit`, `pre-push`, `post-merge`)은 `scripts/install-git-hooks.sh`가 설치한다(재실행 안전, `make setup`(`scripts/setup.sh`)이 이것을 부르고 도구 점검과 느린 캐시 준비(`checks.d/*.sh --warm`)까지 한다. 새 clone은 첫 커밋 전에 `make setup`). `--check`는 설치 여부만 검사한다. `--ensure`는 설치되어 있지 않으면 설치하고, 되어 있으면 아무 말도 하지 않는다. Xcode 빌드의 첫 phase `[Hooks] Arm git hooks`(`parentodo-ios/project.yml`)가 이것을 부르므로 새 clone은 첫 빌드에서 무장된다. Claude Code SessionStart 훅도 같은 명령을 부르게 한다(`.claude/settings.json`). `pre-push`는 dev/build·main·prod/build로 가는 범위에 `check-review-receipts.sh`를 돌리고 영수증 없는 landing을 거부한다. 훅 없이 검증할 때는 `review/check-review-receipts.sh <base>..<head>`, 다른 체크아웃의 영수증은 `PARENTODO_REVIEW_RECEIPTS_DIR`.
- 다른 머신(clone)으로 영수증 옮기기: 기록한 clone에서 `scripts/review-receipt.sh export <base>..<head> --out /tmp/receipts.tar`, 받는 clone에서 `scripts/review-receipt.sh import /tmp/receipts.tar`(다른 영수증을 덮어쓸 때만 `--replace`). 영수증 저장소에 리뷰·레인 보고서 사본(`reports/<sha256>.md`)이 함께 가므로 받는 머신에 원래 보고서 경로가 없어도 머지할 수 있다. `record`·`import`는 로컬 dev/build의 `scripts/review`와 다른 옛 사본으로 실행하면 `TOOL-STALE`로 거부한다(오류의 Fix 줄이 dev/build 사본 실행법을 보여 준다).
- 이 도구 전에 승인되어 보고서 사본이 없는 영수증(`REPORT-COPY: ... has no reportSha256`): 그 영수증을 기록한 레인(세션)만 `scripts/review` 가 dev/build 의 것인 worktree 에서 `bash scripts/review/rerecord-copies.sh --as <레인 id> <head>` 로 다시 기록한다. 다른 세션은 필드가 같아도 다시 기록하지 않고 lead 를 통해 그 레인에 요청한다(`--as` 가 영수증의 author, self 는 reviewer 와 다르면 `RERECORD-OWNER`). 같은 보고서·레인 보고서·리뷰어로 `record` 를 다시 돌리며 새 리뷰가 아니다. `record` 는 지금 파일을 다시 읽으므로, 리뷰 뒤에 고친 보고서는 다시 기록하지 않고 새 리뷰를 받는다.
- 판정 규칙 세부(적격 범위 계산, 테스트 비활성화 판정, 머지 자체 내용 검사, 오류 사유 순서, 보고서 사본, export/import) → [[policies/operations/review-receipts]].

## git 훅 검사 (`verify/run-checks.sh`)

- `pre-commit`은 `run-checks.sh --staged`, `commit-msg`는 `run-checks.sh --commit-msg <file>`, `pre-push`는 먼저 push가 dev/build 잠금을 쥐고 있는지 본다(push는 `build/push-std.sh <git push 인자>`로 하며, 맨 `git push`는 에이전트 명령 가드가 `RAW-GIT-PUSH`로, 훅이 `PUSH-LOCK`으로 거절한다. `docs/policies/operations/local-build-deploy.md`의 "dev/build 잠금과 push"). 그 뒤 push하는 ref마다 한 번 돈다: 레인 ref는 `run-checks.sh --range <base> <sha>`(base는 원격 ref가 지금 가진 커밋, 새 ref면 원격 dev/build이고, 이 clone의 push가 그 트리를 검사해 `<git-common-dir>/parentodo-checked-trees`에 남겼을 때만 믿는다. 범위가 검사 하네스(`verify/lib/changed-paths.js`의 `isHarness`: 러너 `run-checks.sh`, 그 lister, 통과 기록 `check-stamps.js`, 훅과 훅 설치 스크립트, `.githooks`, 루트와 `scripts/` 아래 모든 package 파일) 파일을 하나라도 바꾸면 모든 검사를 전체 트리에 돌린다. 그 밖의 변경(`scripts/tools` 운영 도구, 검사 도우미 포함)은 범위 검사를 받는다. 이때 push-range 검사는 범위가 그 검사 파일이나 첫 10줄의 `# run-checks: runner <경로>` 목록 파일을 바꿀 때만 push한 커밋에 `--all`로 돌고, 아니면 `--staged`로 돈다. 작업 사본의 `scripts/verify`·`scripts/build/git-hooks`가 push하는 커밋과 다른 push도 전체 검사를 돌리고 기록하지 않는다. merge-base는 쓰지 않는다. base 트리와 다른 파일이 영향을 주는 검사만, `# run-checks: push-range`를 선언한 검사. base가 없거나 믿을 수 없으면 `--commit`. 한 커밋을 여러 ref로 push하면 가장 강한 검사를 한 번 돌린다), dev/build·main·prod/build는 `run-checks.sh --commit <sha>`(모든 검사를 전체 트리에). `50-functions-tests.sh`는 `verify/functions-test-deps.txt`(추적 실행으로 기록한 테스트별 읽기 목록)로 바뀐 파일을 읽는 테스트만 고르고, 선택 오류면 전체를 돌린다. 전체 functions 테스트와 replay는 머지 게이트(`run-merge-gate.sh`)가 돌리며, 목록이 낡으면 게이트가 실패한다. 손으로 돌릴 때와 CI는 `run-checks.sh --all`(디스크의 파일)이다. 검사는 `verify/checks.d/<NN>-<name>.sh` 파일이고 계약은 `verify/checks.d/README`에 있다. `checks.d`에는 README와 검사 파일만 둘 수 있고, 이름이 맞지 않는 파일은 실행 전체를 실패시킨다.
- 검사 대상은 작업 폴더가 아니라 **커밋·push되는 내용**이다. 러너가 index(또는 push하는 커밋)를 임시 git worktree로 꺼내 그 안의 검사를 거기서 돌리고, 그 경로를 `PARENTODO_CHECK_ROOT`로 넘긴다. stage하지 않은 수정이나 체크아웃된 다른 브랜치는 결과를 바꾸지 못한다.
- 커밋 메시지 규칙(Conventional Commits)은 `verify/checks.d/80-commit-subject.sh`에 있다. 메시지를 읽는 검사는 첫 10줄 안에 `# run-checks: commit-msg` 줄을 둔다.
- 느린 검사: `11-architecture.sh`는 ArchitectureRules 버전마다 첫 실행에서 검사기를 빌드한다(M4 약 5분, 이후 1초 미만). `50-functions-tests.sh`는 `functions/package-lock.json`마다 첫 실행에서 의존성을 설치한다(`npm ci --ignore-scripts`, 약 1분). 둘 다 시작할 때 터미널에 한 줄을 찍는다. 검사는 경고하지 않고 막으며, 메시지는 `<CHECK-ID>: <문제> at <file:line>. Fix: <고치는 법>.` 형식이다.
- 메인 체크아웃과 dev/build·main·prod/build 브랜치의 직접 커밋은 docs·테스트만 통과한다(`review-receipt.sh direct-exempt --staged`와 같은 판정). 그 밖의 작업은 worktree에서 커밋한다.
- 실행 권한이 있는 쉘 스크립트가 파이프를 쓰면 `pipefail`이 필요하다(`verify/check-shell-pipefail.js`).
- pipefail 아래에서 일찍 읽기를 멈추는 리더(`grep -q`·`-l`·`-m`, `head`, `sed q`, `awk ... exit`·`nextfile`)는 앞 명령을 SIGPIPE(141)로 죽여 글이 있어도 파이프라인을 거짓으로 만든다. `SHELL-EARLY-EXIT`는 셸 파일을 모두 읽는다: `.sh`·`.bash`·`.zsh`, 첫 줄 `#!`에 sh·bash·zsh·ksh·dash가 있는 파일(`env -S bash` 포함), `#!` 없는 실행 파일. `#!`가 부르는 프로그램(env면 그 첫 인자)이 python·node·ruby·perl·osascript·swift면 셸이 아니다. `SHELL-PIPEFAIL`도 같은 선택 함수로 실행 파일을 고른다(`#!` 없음, BOM 포함). 스크립트는 셸 파서(sh-syntax 0.8.7, mvdan/sh의 wasm 빌드, `verify/shell-parser/package-lock.json`으로 고정, lock마다 한 번 derived-data 캐시에 `npm ci`, 불러오는 파일마다 `verify/shell-parser/manifest.sha256`과 대조)로 읽고, 구문 트리에서 파이프(`|`, `|&`) 뒤의 모든 명령을 본다. 경로·`\`·대소문자·래퍼(`command`, `env`, `timeout`, `sudo`, `xargs`, `caffeinate` 등)를 벗긴 이름이 grep 계열(어느 단어든 `q`·`l`·`L`·`m`이 든 짧은 옵션 묶음이나 다섯 긴 옵션의 접두어. 앞 옵션이 값으로 먹을 수 있어도 본다. 옵션 자리의 확장), head, sed(어느 단어든 `q` 명령, `-e1q`·`--expression=1q` 포함, 확장, `-f`), awk(어느 단어든 `exit`·`nextfile`·`getline`·`@include`, 확장, 프로그램 파일 `-f`·`-E`·`-i`·`-W`)이면 거부한다. 리터럴 단어의 옵션 인자는 모델링하지 않는다. awk에 값을 넘길 때는 `name="$x" awk 'BEGIN { name = ENVIRON["name"] } ...'`로 쓴다. 파서가 못 읽는 파일도 거부한다. `tail`은 입력을 끝까지 읽으므로 대상이 아니다. 고치는 법: `cmd | grep x >/dev/null`, `cmd | sed -n 1p`, `grep -e "$p"`, `out="$(cmd)"; grep -q x <<<"$out"`. 예외는 리더가 끝나는 줄에서 리더 뒤에 오는 주석 `# early-exit-ok: <이유>` 하나뿐이다(사이에 다른 명령이 없어야 한다). 이름으로 닿는 리더(다른 곳의 함수, 다른 스크립트, alias), 변수에 담은 명령, `| read`·`| while read ... break`, 목록 밖 리더(`dd count=`, `xxd -l`, `perl`, `python`)와 래퍼, `bash -c`·`eval`·셸에 넘기는 heredoc 속 파이프라인은 이 검사가 보지 못한다. 파서 캐시가 `/tmp`에 있는 Mac은 재부팅 뒤 첫 셸 커밋·푸시에 네트워크가 한 번 필요하다(오프라인이면 빨간불).
- 머지 게이트가 도는지는 `build/gate-running.sh`로만 확인한다(돌면 exit 0과 pid, 아니면 1, 답을 모르면(ps·awk 실패, 빈 목록, 자기 프로세스가 없는 목록) 0과 stderr 메모). `run-merge-gate.sh`는 게이트 동안 dev/build 잠금(`build/lib/flock-unit.sh`)을 kind=gate로 쥐므로, 이 스크립트는 잠금을 먼저 보고 잠금이 게이트를 가리키지 않을 때만 프로세스 목록을 본다. 랜딩 레인이 `build/gate-hold.sh start <label>`로 연 게이트 세션(kind=gate-session)도 게이트로 답하므로, 실패한 실행과 재실행 사이에도 exit 0이다(`docs/policies/operations/local-build-deploy.md`의 "dev/build 잠금과 push"). 잠금이 생기기 전 체크아웃의 `run-merge-gate.sh`는 곧바로 `gate-runner.js`로 exec하므로 `ps ax | grep run-merge-gate.sh`는 그런 게이트를 놓친다. 기다릴 때는 exit 1에서만 멈춘다(스크립트를 못 찾는 127도 계속 기다린다): `until scripts/build/gate-running.sh >/dev/null; [ $? -eq 1 ]; do sleep 120; done`.
- dev/build 잠금 규칙 요약(세부: `docs/policies/operations/local-build-deploy.md`의 "dev/build 잠금과 push", 가드 목록: [[policies/operations/skill-routing]]):
  - `PUSH-LEAD`(pre-push)·`LEAD-PUSH-ONLY`(가드): `dev/build`·`main` push는 lead만 한다. lead의 형태는 `build/push-std.sh --lead-dev-build <로컬 dev/build의 40자리 id> <remote> dev/build` 하나다. 레인은 자기 브랜치만 push한다.
  - `LEAD-BRANCH-MOVE`(가드): 로컬 `dev/build`·`main`을 손으로 옮기지 않는다(`branch -f`, `update-ref`, `symbolic-ref`, `checkout -B`, fetch refspec, 앞으로 가는 `reset`, `refs/heads/dev/build` 파일 쓰기).
  - `GATE-HOLD`: 게이트나 게이트 세션이 이 Mac의 잠금을 쥔 동안 진입점(`build-slot.sh acquire`·`run`, `xcodebuild-test.sh`, `local-build.sh`, `run-checks.sh --all`, `check-formal-model.js`)은 시작하지 않는다. 통과값은 없다. 게이트가 시작한 것(조상이 holder)과 게이트보다 먼저 시작한 진입점의 뒤 단계만, 프로세스 표로 통과한다.
  - `DEV-LOCK-TAMPER`(가드): 잠금 파일과 잠금 내부(`build/lib/flock-unit.sh`, `lock_` 함수, `gate-hold-holder.pl`)를 손으로 건드리지 않는다. 잠금 변수 이름 규칙은 없다. 어떤 변수도 권한을 주지 않는다(`PARENTODO_DEV_LOCK_PATH`는 테스트의 잠금을 더할 뿐이고, 이 Mac의 잠금은 항상 묻는다).
  - `PUSH-RECEIVER`(pre-push): `--receive-pack`·`--exec`·`remote.<name>.receivepack`으로 받는 쪽 명령을 정한 push는 거절한다. `push-std.sh`도 두 옵션을 거절한다. `PARENTODO_DEV_LOCK_PATH`가 설정된 push는 `gate-hold-check.sh`로 이 Mac의 잠금을 묻고, 게이트 옆에서는 `PUSH-LOCK`으로 거절된다.
  - `push-std.sh`는 클론 설정 파일의 `core.hooksPath`를 `git -c`로 고정한다. 그 값이 없는 클론과 환경의 `GIT_DIR`·`GIT_WORK_TREE`·`GIT_COMMON_DIR`·`GIT_CONFIG`·`GIT_CONFIG_*`(`COUNT`·`KEY_<n>`·`VALUE_<n>`·`PARAMETERS`·`GLOBAL`·`SYSTEM`·`NOSYSTEM`, 빈 값 포함)는 거절한다.
  - 테스트의 push는 원격 이름 `fixture`, 자기 잠금 경로, 자기 bare 저장소로 한다. `sealedEnv`(`build/lib/test-env.js`)가 테스트 자식에게 빈 잠금 경로를 준다. 진입점을 시작하는 테스트 파일은 게이트 옆에서 손으로 돌리면 `GATE-HOLD`로 실패한다.
- dev/build 로의 fast-forward 착지는 dev/build 체크아웃에서 `verify/land-ff.sh <head>` 로 한다. git 은 fast-forward 를 막을 수 있는 훅을 돌리지 않으므로(`post-merge` 는 ref 가 움직인 뒤에 돈다) 이 스크립트가 그 게이트 검사다. 체크아웃의 `merge-gate.js --plan <base> <head>` 로 등급(TIER)을 얻고(base 는 원격 dev/build(`refs/remotes/origin/dev/build`)가 로컬 dev/build 의 조상이면 그것, 아니면 로컬 dev/build. `pre-push` 는 원격 이후의 모든 커밋을 push 하는 트리에서 함께 판정하므로, push 전의 두 번째 착지는 첫 착지까지 덮는 기록이 있어야 한다. 이 범위는 `pre-push` 보다 넓을 수는 있어도 좁지 않다. push 한 뒤에는 범위가 줄어든다), `merge-gate.js` 의 `gatePassed`(diff-risk.js RANK 로 그 등급 이상의 기록, docs 는 기록 불필요)로 `refs/gates/<등급>/<head 트리>` 를 확인한 뒤에야 `git merge --ff-only` 를 한다. 거부(exit 1, dev/build 그대로, `Fix:` 한 줄): dev/build 가 아닌 체크아웃, 미커밋·untracked 파일, 커밋이 아닌 head, dev/build 의 자손이 아닌 head, `--plan` 실패, 그 트리에 기록이 없거나 낮은 등급 기록만 있음. 게이트 스크립트(판정기)는 착지하는 head 도 체크아웃의 파일도 아닌, 로컬 dev/build tip 에 커밋된 `scripts/verify` 를 임시 폴더에 그대로(`git cat-file blob`) 꺼내 돌린다. 그래서 git 이 추적하지 않거나 보지 못하는 파일(untracked, ignored, assume-unchanged)은 판정기가 읽는 것을 바꾸지 못한다(node 는 `require("./diff-risk")` 를 `diff-risk.js` 보다 확장자 없는 `diff-risk` 로 먼저 푼다). git 이 나열하는 것을 바꾸는 설정은 명시 플래그가 이긴다. 깨끗함 검사는 `git status --porcelain --untracked-files=normal --ignored=no --ignore-submodules=none`, 판정기가 쓰는 `lib/changed-paths.js` 는 `--ignore-submodules=none --no-relative` 를 넘긴다. 그래서 `status.showUntrackedFiles`, `diff.ignoreSubmodules`, `.gitmodules` 의 `ignore`, `git -c` 어느 것도 gitlink 변경이나 untracked 파일을 숨기지 못한다(`pre-push` 도 같은 lister 를 쓴다). 등급 이름과 순위는 diff-risk.js 만 정하므로 등급이 늘어도 스크립트는 그대로다. `refs/heads/dev/build` 에 reference-transaction 훅은 아직 두지 않는다. 손으로 한 `git merge --ff-only` 는 로컬에서 막히지 않는다. 그런 훅은 만들 수 있다(되돌리기 `git reset --keep HEAD^` 는 새 tip 이 이전 tip 의 조상, 원격 동기화는 새 tip 이 원격 dev/build 의 조상이라 스위치 없이 구분된다). 그래도 두지 않는 이유: dev/build 의 모든 ref 갱신(직접 커밋, 이미 `pre-commit`·`pre-merge-commit` 이 판정한 머지 커밋 포함)에 기준이 다른 두 번째 판정을 더하는 정책 변경이라 owner 결정이 필요하다. 또 훅은 멈출 수 있으므로(훅 일시 중지) 확실한 보장도 아니다. 확실한 막음은 원격으로 갈 때다. 기록 없이 들어온 fast-forward 는 `pre-push` 의 `74-merge-gate.sh` 가 HEAD 트리 기준으로 막는다.

## 지정 테스트 실행 (`build/xcodebuild-test.sh`)

- 지정 테스트 실행의 유일한 통로다. 모드·exit code는 `--help`(usage)에 있다.
- 같은 소스로 여러 suite를 돌릴 때는 한 번 빌드, 여러 번 테스트로 나눈다:
  ```
  ~/.local/bin/buildslot scripts/build/xcodebuild-test.sh build -derivedDataPath <dd> -destination 'platform=iOS Simulator,id=<udid>' [-scheme ParentodoUITests]
  ~/.local/bin/buildslot ~/.local/bin/simpool scripts/build/xcodebuild-test.sh test -derivedDataPath <dd> -destination 'platform=iOS Simulator,id={SIM}' -only-testing:ParentodoTests/<Suite>
  ```
- `~/.local/bin/buildslot`의 원본은 `scripts/build/buildslot.sh`이며 리드가 `~/.local/bin/buildslot`에 설치한다. 기계 전체 동시 빌드 수는 `build-slot.sh`가 정하고(기본 2), 일부러 올릴 때만 `buildslot --slots N <command>`를 쓴다. 슬롯이 모두 차 있으면 `BUILDSLOT_RETRY_SECONDS`(기본 30초)마다 다시 시도한다.
- 두 스킴(`Parentodo`, `ParentodoUITests`)을 번갈아 테스트하려면 스킴마다 `<dd>`를 따로 쓴다. 같은 `<dd>`면 나중 `build`가 앞 스킴의 기록을 지워 그 스킴의 `test`가 exit 6이 된다.
- M4에서는 `-destination`이 iPhone Duo의 `id=`이거나 `generic/platform=...`이어야 한다(`build-slot.sh run -- xcodebuild ...`의 인자도 같다). 다른 기기나 `name=` 목적지는 종료 코드 2로 거절되고 Fix에 Duo UDID가 나온다.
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
