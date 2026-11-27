# 스킬 라우팅 (명시 호출)

스킬은 자동으로 발동하지 않는다. 아래 작업을 시작하기 전에 해당 스킬을 명시적으로 로드한다. 위임할 때는 **브리프 첫머리에 스킬 이름을 적는다.** 이름을 적지 않으면 워커 세션은 즉석에서 흉내내고, 그 사실은 어디에도 남지 않는다.

| 작업 | 먼저 로드할 스킬 |
|------|------------------|
| 화면·시각·레이아웃·인증 흐름의 디자인 결정 | `axiom-design` |
| 접근성 판정 (VoiceOver, Dynamic Type, 대비, 터치 타깃) | `axiom-accessibility` |
| SwiftUI 뷰 구현·수정·디버깅 | `axiom-swiftui` |
| UIKit 브리징·Auto Layout·Combine | `axiom-uikit` |
| async/await, actor, `@MainActor`, 동시성 오류 | `axiom-concurrency` |
| Swift 언어·툴체인·비copyable 타입 | `axiom-swift` |
| 저장소·마이그레이션·SwiftData/Core Data/GRDB·직렬화 | `axiom-data` |
| 테스트 작성·flake·Swift Testing vs XCTest | `axiom-testing` |
| 빌드 실패·크래시 로그·시뮬레이터 문제 | `axiom-build` |
| 느린 앱·메모리 증가·배터리·프로파일링 | `axiom-performance` |
| 네트워크·URLSession·소켓 | `axiom-networking` |
| 키체인·서명·자격 증명·프롬프트 인젝션 | `axiom-security` |
| 위젯·Live Activity·Siri·App Intent·인앱 결제 | `axiom-integration` |
| 카메라·사진·오디오·햅틱 | `axiom-media` |
| 위치·지도·지오펜스 | `axiom-location` |
| HealthKit·워크아웃 | `axiom-health` |
| Apple 공식 문서나 컴파일러 진단의 근거 | `axiom-apple-docs` |
| Xcode를 MCP로 제어 | `axiom-xcode-mcp` |
| **코드 리뷰** (diff·PR 검토, 아키텍처 판정) | 변경 성격에 맞는 auditor — SwiftUI 구조/상태 소유권은 `axiom-swiftui`(`skills/swiftui-architecture-auditor.md`), 접근성은 `axiom-accessibility`, 테스트는 `axiom-testing`, 빌드·툴링은 `axiom-build`, UIKit 브리징은 `axiom-uikit` |
| 출시·심사·TestFlight 대응 | `axiom-shipping` |
| 온디바이스 AI·Core ML·MLX·llama.cpp 런타임 선택, 모델 변환·양자화 | `apple-on-device-ai` (Foundation Models/Core ML 선택표 + `references/`) |
| Apple Intelligence 연동 (Foundation Models API, 툴콜링) | `axiom-ai` 우선, 런타임 비교가 필요하면 `apple-on-device-ai` 병행 |
| iPhone Duo 대응 (폴딩·arrangement·reserved region·양쪽 바·카메라) | `apple-iphone-duo` (`references/api-catalog.md`로 API 확인) |

**신규 스킬 주의**: `apple-on-device-ai`와 `apple-iphone-duo`는 외부 벤더 스킬이다. Apple 공식 문서로 확인되지 않은 API(예: Duo의 `isDuo`)는 코드에 쓰기 전에 [Apple Developer 문서](https://developer.apple.com/iphone-duo/prepare/)와 대조한다.

**코드 리뷰 규칙: 리뷰를 시작하면 먼저 리뷰 대상 파일의 성격을 판정하고, 위 표에서 해당하는 `.agents/skills/<skill>/skills/*-auditor.md` 를 **읽은 뒤** 그 절차대로 검토한다. auditor 파일을 로드하지 않은 리뷰는 리뷰로 인정하지 않는다. 리뷰 결과에는 어떤 스킬을 로드했는지 한 줄로 적는다.

프로젝트 전용 검증은 별도 규칙을 따른다.

| 작업 | 검증 스킬 |
|------|-----------|
| 온보딩 흐름 변경 | `verify-onboarding` (드라이브 + 증거) |
| Todo 완료·Home 목록 변경 | `verify-todo-lifecycle` (드라이브 + 서버 문서 증거. Undo는 UI 테스트가 없다) |
| 커스텀 Todo 저장 경로 확인 | `verify-custom-todo` (수동 런북, dev 배포 필요) |
| 알림 스케줄·재조정 로직 변경 | `formal-scheduler` (TLA+ 모델 체크) |
| 일정 이동·기간 계산(날짜 스케줄러) 변경 | `formal-date-scheduler` (TLA+ 모델 체크) |
| 빌드·테스트·커버리지 게이트 | `local-build` (preflight 포함) |
| 에뮬레이터와 앱 실행 | `local-dev` |

## 스킬 연결과 검사

- `.agents/skills/<name>` 마다 `.claude/skills/<name> -> ../../.agents/skills/<name>` 심볼릭 링크를 git 에 둔다. 새 worktree·새 clone 에서도 Claude 세션이 스킬을 읽는다. 빠지면 `scripts/verify/checks.d/71-skill-links.sh` (`SKILLS-LINKED`)가 막고 고칠 명령을 출력한다.
- `verify-*`·`formal-*`·`local-*` 스킬이 적은 테스트 id·경로·스크립트·시뮬레이터·UDID 는 실제로 있어야 한다. `checks.d/70-skill-references.sh` (`SKILL-REFS`)가 검사한다. UI 테스트 기기는 iPhone 12 또는 iPhone Duo 시뮬레이터뿐이다.

## 에이전트 명령 가드 (Claude Code 훅)

- `.claude/hooks/bash-guard.sh` (PreToolUse Bash)가 `scripts/verify/agent-command-policy.js` 규칙으로 명령을 막는다. 끄는 스위치는 없고, 검사를 못 돌리면(node 없음 등) 막는다.
- 이 가드는 실수를 잡는다(mistake guard). 의도를 막지는 못한다(intent guard 가 아니다). 셸 키워드(`if`·`then`·`do`·`!`·`coproc`) 뒤, wrapper(`timeout -s`·`env -u`·`env -S`·`sudo -u`·`xcrun --sdk`·`node -r`·`arch -x86_64`·`exec -a`·`watch`·`script -q <file>`·`script -qc`) 뒤, 패키지 실행기(`npx`·`npm exec`·`yarn`·`pnpm dlx|exec`·`bunx`·`node_modules/.bin`) 뒤, 원격 실행(`hc exec|run`·`ssh <host>`) 뒤, 명령 치환(`$(...)`·백틱, 큰따옴표 안의 `"$(...)"` 포함) 안의 명령은 읽는다. heredoc 본문(`<<'EOF' ... EOF`)은 글로 보고 건너뛴다. 단 같은 줄의 셸·`ssh`·`hc` 가 그 본문을 읽으면(`bash <<EOF`, `cat <<EOF | bash`) 본문을 명령으로 읽고, 구분자에 따옴표가 없으면 본문 안의 `$(...)`·백틱을 명령으로 읽는다. here-string(`bash <<< '...'`, `ssh mac <<< ...`)도 같다. 셸 `-c`·`eval`·`ssh <host>`·`hc run`·명령 자리에 쓴 `"$(cat <<'EOF' ... EOF)"` 는 그 출력이 스크립트가 되므로 안의 heredoc 본문을 명령으로 읽는다. 셸은 첫 `EOF` 줄에서 heredoc 을 끝내므로, 본문에 `EOF` 줄이 든 heredoc 은 셸이 실제로 실행하는 대로 판정한다. 끝 줄이 없는 `<<` 는 heredoc 으로 보지 않는다. 실행할 때 정해지는 프로그램은 보지 못한다. 변수로 만든 명령(`$F deploy`), `xargs`, `find -exec`, stdin 으로 받는 셸, `source`, python·perl 한 줄, 에이전트가 직접 쓴 스크립트, 현재 브랜치가 main 일 때의 맨 `git push`, `.git/config` 를 손으로 고치는 것, 변수에 담은 heredoc(`x=$(cat <<'EOF' ...); bash -c "$x"`), `python3 - <<'EOF'` 안의 `os.system`, `git -c alias.ci='commit --no-verify' ci`, `GIT_CONFIG_GLOBAL=<file>` 이 그 예다.
- git 훅을 건너뛰는 명령은 막는다(`GIT-HOOK-SKIP`): 읽기 전용(`log`·`show`·`diff`·`grep`·`status` 등) 이 아닌 모든 git 명령의 `--no-verify`(줄임 `--no-ver` 포함, `git ci` 같은 alias 포함. `git log --grep --no-verify` 는 값이라 허용), `git commit -n`, `git -c core.hooksPath=...`·`--config-env core.hooksPath=...`, `GIT_CONFIG_COUNT`·`GIT_CONFIG_KEY_<n>`·`GIT_CONFIG_VALUE_<n>`·`GIT_CONFIG_PARAMETERS` 환경 변수, `git config` 로 `core.hooksPath` 를 바꾸거나 지우는 것, pre-push 훅 없이 커밋을 보내는 `git send-pack`·`git receive-pack`·`git remote-<helper>`(`git-send-pack` 같은 붙여 쓴 이름 포함. push 는 `scripts/build/push-std.sh` 로 한다). 맨 `git push` 도 막는다(`RAW-GIT-PUSH`): `git push`·`git -C <dir> push`·`git --git-dir=... push`·`GIT_DIR=... git push`·`git-push`, push 를 하는 alias(`git -c alias.p=push p`, `git config alias.p push`). 로컬 경로로 가는 push 도 예외가 없다(가드는 remote 이름이 어디를 가리키는지 알 수 없다). `scripts/build/push-std.sh <git push 인자>` 만 dev/build 잠금을 쥐고 push 한다. `push-std.sh` 가 없는 오래된 체크아웃에서는 그 파일이 있는 worktree 의 `push-std.sh` 를 절대 경로로 부른다. 저장소에는 CI 가 없어서 훅이 dev/build 앞의 유일한 검사다. 훅이 실패하면 메시지의 `Fix:` 를 적용하고 같은 명령을 다시 돌린다. `core.hooksPath` 가 틀렸으면 `scripts/install-git-hooks.sh`. 훅을 끄는 환경 변수(HUSKY 같은)는 이 저장소 훅에 없다. 그래서 운영(prod) 안전은 이 가드에 기대지 않는다. 에이전트 세션이 쓰는 계정과 머신에 prod 배포 권한이 없어야 한다(요구 사항이다. 이 문서는 그 상태를 확인하지 않았다).
- 검사 통과 기록을 손으로 쓰는 명령은 막는다(`CHECK-PASS-FORGED`): `check-stamps.js record`(직접, `node`, 셸 `-c` 안), 스크립트에 `check-stamps` 가 든 `node -e`, `.git/packed-refs` 를 쓰는 명령, `git fast-import`·`git mktag`·`git hash-object -t tag`, 대상이 `refs/gates` 를 덮는 패턴인 refspec(`refs/*:refs/*`), 기록 태그의 첫 줄 `parentodo-gate-record` 를 적은 ref 쓰기 명령, `refs/parentodo-checks` 와 머지 게이트 기록 `refs/gates` 를 쓰는 git 명령(`config`·`remote` 포함, `update-ref`·`-d`·`fetch`·`push`·`branch`·`checkout -b`·`switch -c`·`worktree add -b` 등. 대소문자를 가리지 않는다. 이 Mac 의 볼륨은 `refs/Gates` 와 `refs/gates` 를 같은 파일로 본다)과 `scripts/build/push-std.sh` 로 `refs/gates` 에 보내는 push, `merge-gate.js --record`(`.js` 없이 `node scripts/verify/merge-gate --record`·`./scripts/verify/merge-gate --record` 로 불러도 같다. `check-stamps record` 도 같다), 모든 `git update-ref --stdin`, `<git dir>/parentodo-gate-rows`·`parentodo-checked-trees` 로의 리다이렉트와 `cp`·`tee`·`rm`·`python3` 같은 쓰기. 손으로 쓴 통과는 빨간 검사를 pre-commit·pre-push·머지 게이트에서 "already passed" 로 건너뛰게 한다(check-dedupe 리뷰 d2198e78, 결함 1). 통과는 `run-checks.sh`·`gate-runner.js` 만 검사가 통과한 뒤 자기 프로세스에서 기록한다. 읽기(`cat`·`ls`·`git for-each-ref`)와 `check-stamps.js lookup` 은 허용한다. 다시 돌리려면 `PARENTODO_GATE_NO_CACHE=1`. 다른 Mac 이 보낸 게이트 기록은 `scripts/verify/run-merge-gate.sh --fetch-stamps` 로 받는다.
- dev/build 잠금을 건드리는 명령은 막는다(`DEV-LOCK-TAMPER`): 잠금 파일 `/tmp/parentodo-dev-build.lock` 과 게이트 세션의 멤버 잠금 `/tmp/parentodo-dev-build.lock.session` 의 이름이 든 명령 가운데 읽기 전용 프로그램(`cat`·`ls`·`stat`·`test`·`[`·`head`·`tail`·`lsof`·`fuser`)이 아닌 것 전부(지우는 프로그램을 나열하지 않는다. `grm`·`trash`·`node -e` 처럼 목록에 없는 이름이 항상 있다)와 이 파일로 가는 리다이렉트. 이 파일로 펼쳐질 수 있는 절대 경로 glob `rm -f /tmp/*.lock`·`rm /tmp/parentodo-*` 도 이름으로 본다. glob 은 커널이 푸는 대로 `.`·`..`·`//` 를 정리하고 `~/` 를 홈 폴더로 바꿔서도 맞춰 본다. `*`·`?` 는 `/` 를 넘지 않게, `**/`·`{a,b}`·`[...]` 는 셸처럼 읽고, 모델링하지 않는 연산자 `^`·`#`·`~` 는 첫 경로 조각 뒤에서는 그 뒤가 무엇이든 맞는 것으로 본다(첫 조각 안에서는 글자다. `awk '/^[a-z]/'` 를 glob 으로 읽지 않기 위해서다). 절대 경로가 아닌 glob(`cd /tmp && rm *.lock`)과 따옴표 없는 `(a|b)` 는 보지 못한다. 게이트 세션의 holder 를 멈출 수 있는 `kill <holder pid>`, holder 의 이름(`perl`)이나 명령줄에 맞는 `pkill`·`killall` 패턴, `kill $(pgrep ...)` 도 막는다(`pgrep ... | xargs kill` 은 보지 못한다). 그리고 `PARENTODO_DEV_LOCK_*` 를 설정하는 명령(명령 앞의 `VAR=값`, `env`, `export`·`declare`). 파일을 지우면 잡고 있던 쪽은 경로가 없는 파일에 잠금을 쥔 채 남고, 다음 push 가 새 파일을 바로 잡아 게이트 옆에서 나간다. 잠금 경로를 옮긴 명령은 자기만의 잠금을 쓰므로 같은 일이 생긴다. 자세한 내용은 [[policies/operations/local-build-deploy]] 의 "dev/build 잠금과 push".
- raw `xcodebuild` 빌드·테스트는 막는다(`RAW-XCODEBUILD`). `scripts/build/xcodebuild-test.sh`, `xcodebuild-isolated.sh`, `local-build.sh` 를 `~/.local/bin/buildslot` 아래에서 쓴다. 저장소 안 스크립트·스킬의 raw 호출은 `scripts/verify/checks.d/73-raw-xcodebuild.sh` 가 막고, 아직 남은 곳은 `scripts/verify/raw-xcodebuild-baseline.json` 에 개수와 이유가 있다(늘면 실패, 줄면 숫자를 내리라고 실패).
- 커밋된 `.claude/settings.json` 은 모든 사람의 세션에 적용된다. `scripts/verify/checks.d/72-claude-settings.sh` (`CLAUDE-SETTINGS`)가 위험한 allow(인라인 코드 실행, `gh pr`, git 쓰기, raw xcodebuild, 배포 도구, 개인 홈 경로), 저장소 밖 `additionalDirectories`, 빠진 훅 연결(Bash 가드, axiom 게이트, SessionStart 의 `scripts/install-git-hooks.sh --ensure`), 실행할 수 없는 훅, 훅의 끄는 스위치, 모든 훅을 끄는 `disableAllHooks`, 묻지 않고 모두 실행하는 `permissions.defaultMode: bypassPermissions` 를 막는다. 개인 allow 는 `.claude/settings.local.json` 에 둔다.
- 배포 위험 등급:
  - 낮음(에이전트 실행 가능): release gate 를 통과한 트리에서 `scripts/release/tf-deploy.sh` 로 하는 dev TestFlight 업로드와 dev Functions·`parentodo-dev` Rules 배포. TestFlight 만 주문받았으면 `--app-only`, 백엔드만이면 `--backend-only`, 확인만은 `--dry-run`.
  - 경유 필요(`DEPLOY-USE-WRAPPER`): raw `firebase deploy --only functions|firestore:parentodo-dev`, `fastlane dev`, `local-build.sh --deploy dev` 는 release gate 를 확인하지 않으므로 tf-deploy.sh 로 돌린다.
  - 높음(`DEPLOY-HUMAN-ONLY`, 사람이 자기 터미널에서): prod 관련 전부(`fastlane release`, `--deploy prod`, `parentodo-prod`·`(default)` DB, hosting, `main`·`prod/build` push), `--only` 없는 `firebase deploy`, `--force`(인덱스·필드 삭제), `firebase`·`gcloud`·`gsutil` 삭제·import, 에뮬레이터 밖 `--apply` 데이터 마이그레이션. 배포 프롬프트에 답을 파이프로 넣는 것도 막는다(`DEPLOY-PROMPT-ANSWERED`).
- 머지 게이트(`checks.d/74-merge-gate.sh`, `MERGE-GATE`): `scripts/verify/diff-risk.js` 가 diff 를 docs·design·full 로 나눈다. design 은 화면(Views)·DesignSystem·tokens·xcstrings·Assets·렌더/DS 지표 테스트·`docs/figma-*` 뿐이고, 정책 파일(AGENTS.md·CLAUDE.md·skills·hooks)과 나머지는 full 이다. dev/build 로의 머지는 그 트리에서 해당 등급 게이트가 통과한 기록(`refs/gates/<tier>/<tree>`)이 있어야 한다. 레인에서 `git merge dev/build` 뒤 `scripts/verify/run-merge-gate.sh` 를 돌리면 기록된다. 막는 곳은 두 군데다. dev/build 에서 `git merge` 를 하면 `pre-merge-commit` 훅(충돌 뒤 `git commit` 으로 끝내면 `pre-commit` 훅)이 `merge-gate.js --staged` 로 막는다. 원격 dev/build 로 가는 push 는 어느 worktree·브랜치·detached HEAD 에서 하든(`git push origin HEAD:dev/build`, `lane:dev/build` 포함) `pre-push` 가 대상 ref 와 원격 sha 를 `PARENTODO_PUSH_REF`·`PARENTODO_PUSH_BASE` 로 넘기고, `checks.d/74-merge-gate.sh` 가 원격에 없던 머지(octopus 머지는 첫 부모 뒤의 모든 부모)와 머지 없이 들어온 커밋(fast-forward 포함)을 다시 검사한다. 원격 dev/build 나 origin 에 이미 있는 커밋을 들인 머지(pull)는 검사하지 않는다. 단 그 머지 커밋 안에서 고친 파일(충돌 해결, 머지에 덧붙인 수정)은 HEAD 트리 기준으로 검사한다. push 가 바꾸는 파일 중 HEAD 내용이 검사받은 커밋·예외 커밋·원격 커밋의 내용과 다른 것이 그 대상이다. 원격 dev/build 의 위치를 모르면(upstream 도 `origin/dev/build` 도 없음) `git fetch origin` 을 하라며 막는다. 다른 Mac 에서 돌렸으면 거기서 `--push`, 머지하는 Mac 에서 `scripts/verify/run-merge-gate.sh --fetch-stamps`. Bash 가드는 `refs/gates` 를 직접 쓰는 명령(`git update-ref`, `git fetch`·`git push` 에 `refs/gates` 를 적은 것, `merge-gate.js --record`)을 `CHECK-PASS-FORGED` 로 막는다. 손으로 만든 기록은 게이트를 돌지 않은 트리를 들이기 때문이다.
- 일정 시프트 형식 모델(`.agents/skills/formal-date-scheduler`)은 두 곳에서 검사한다. 커밋·push 훅은 `checks.d/43-formal-model.sh` (`FORMAL_TRACES`)가 변경이 `coverage.txt` 의 파일, 스킬 폴더, `parentodo-ios/ParentodoTests/Fixtures/FormalTraces/` 를 건드릴 때만 `check-traces-current.sh`(한가한 M4 에서 약 5초, 부하가 크면 23~27초 측정)를 돌린다. push 는 커밋마다 첫 부모와 비교한다. 전체 모델 검사 `check.sh` 는 M4 에서 약 22초라 훅 예산을 넘으므로 full 머지 게이트만 경로와 상관없이 돌린다(모델 입력은 모두 full 등급이라 design 게이트는 돌리지 않는다). 같은 게이트 단계가 `check-traces-current.sh` 도 돌리므로 `--no-verify` 로 들어온 낡은 trace 도 게이트에서 막히고, 게이트 로그에 `FORMAL_MODEL: PASS, ...`·`FORMAL_TRACES: ...` 두 줄을 남긴다. Java 나 tla2tools.jar 가 없거나 jar 의 sha256 이 `export-traces.sh` 의 `PINNED_JAR_SHA256` 과 다르면 통과시키지 않고 막는다. 고치는 법은 Java 17 이상 설치와, GitHub 릴리스 v1.7.4 의 `tla2tools.jar`(TLC 2.19, 최신 릴리스가 아님)를 `~/.local/share/tla/tla2tools.jar` 에 두는 것이다(또는 `JAVA`·`TLA2TOOLS` 지정). 불변식 위반 줄 없이 TLC 가 끝나지 못한 실패는 `FORMAL_MODEL: BLOCKED` 로 보고하고 코드를 고치라고 하지 않는다. full 게이트를 돌리는 Mac 은 `make setup FULL_GATE=1` 로 둘을 점검한다(jar 의 sha256 포함). 덮는 파일을 바꾸고 `coverage.txt` 의 sync 줄을 옮기지 않은 커밋은 이미 `FORMAL_SYNC`(`checks.d/40-formal-sync.sh`)가 막는다. Node·Swift 재생 테스트(`functions/test/formal-trace-replay.test.js`, `ParentodoTests/FormalTraceReplayTests`)는 full 게이트의 `npm test`·unit pass 가 이미 돌린다.
