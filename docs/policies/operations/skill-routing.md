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
- git 훅을 건너뛰는 명령은 막는다(`GIT-HOOK-SKIP`): 읽기 전용(`log`·`show`·`diff`·`grep`·`status` 등) 이 아닌 모든 git 명령의 `--no-verify`(줄임 `--no-ver` 포함, `git ci` 같은 alias 포함. `git log --grep --no-verify` 는 값이라 허용), `git commit -n`, `git -c core.hooksPath=...`·`--config-env core.hooksPath=...`, `GIT_CONFIG_COUNT`·`GIT_CONFIG_KEY_<n>`·`GIT_CONFIG_VALUE_<n>`·`GIT_CONFIG_PARAMETERS` 환경 변수, `git config` 로 `core.hooksPath` 를 바꾸거나 지우는 것. 저장소에는 CI 가 없어서 훅이 dev/build 앞의 유일한 검사다. 훅이 실패하면 메시지의 `Fix:` 를 적용하고 같은 명령을 다시 돌린다. `core.hooksPath` 가 틀렸으면 `scripts/install-git-hooks.sh`. 훅을 끄는 환경 변수(HUSKY 같은)는 이 저장소 훅에 없다. 그래서 운영(prod) 안전은 이 가드에 기대지 않는다. 에이전트 세션이 쓰는 계정과 머신에 prod 배포 권한이 없어야 한다(요구 사항이다. 이 문서는 그 상태를 확인하지 않았다).
- 검사 통과 기록을 손으로 쓰는 명령은 막는다(`CHECK-PASS-FORGED`): `check-stamps.js record`(직접, `node`, 셸 `-c` 안), 스크립트에 `check-stamps` 가 든 `node -e`, `refs/parentodo-checks` 를 쓰는 git 명령(`update-ref`·`-d`·`fetch`·`push` 등)과 모든 `git update-ref --stdin`, `<git dir>/parentodo-gate-rows`·`parentodo-checked-trees` 로의 리다이렉트와 `cp`·`tee`·`rm`·`python3` 같은 쓰기. 손으로 쓴 통과는 빨간 검사를 pre-commit·pre-push·머지 게이트에서 "already passed" 로 건너뛰게 한다(check-dedupe 리뷰 d2198e78, 결함 1). 통과는 `run-checks.sh`·`gate-runner.js` 만 검사가 통과한 뒤 자기 프로세스에서 기록한다. 읽기(`cat`·`ls`·`git for-each-ref`)와 `check-stamps.js lookup` 은 허용한다. 다시 돌리려면 `PARENTODO_GATE_NO_CACHE=1`.
- raw `xcodebuild` 빌드·테스트는 막는다(`RAW-XCODEBUILD`). `scripts/build/xcodebuild-test.sh`, `xcodebuild-isolated.sh`, `local-build.sh` 를 `~/.local/bin/buildslot` 아래에서 쓴다. 저장소 안 스크립트·스킬의 raw 호출은 `scripts/verify/checks.d/73-raw-xcodebuild.sh` 가 막고, 아직 남은 곳은 `scripts/verify/raw-xcodebuild-baseline.json` 에 개수와 이유가 있다(늘면 실패, 줄면 숫자를 내리라고 실패).
- `.claude/hooks/poteto-playbook-gate.sh` (poteto 플레이북 게이트): Skill 도구로 `pstack:poteto-mode` 를 로드한 에이전트(세션, 그리고 그 세션의 서브에이전트 각각)는 라우팅된 번들 플레이북(`skills/poteto-mode/playbooks/<이름>.md`)과 프로젝트 플레이북 `.agents/playbooks/parentodo-lane.md` 를 둘 다 Read 도구로 전체 읽기 전에는, 이 게이트가 있는 체크아웃의 파일을 수정(Write·Edit·MultiEdit·NotebookEdit)하거나 `git commit` 처럼 커밋을 만들 수 있는 git 명령을 실행할 수 없다. 커밋을 만들지 않는다고 목록(`agent-command-rules.js` 의 `NO_COMMIT_GIT`: `status`·`log`·`diff`·`show`·`fetch`·`add`·`checkout`·`push` 등)에 적은 동사만 통과하고 나머지는 모두 막는다(`subtree`·`replay`·`fast-import`·`filter-branch`·alias·`$(echo commit)` 처럼 글자로 적히지 않은 동사 포함). `merge`·`rebase`·`cherry-pick`·`am`·`revert` 바로 뒤에 오는 `--abort`·`--quit` 만 예외다. 컨텍스트 압축(SessionStart compact)은 두 읽기를 무효로 하므로 다시 읽어야 한다. `cat`·`grep`·Code Mode 의 `file().text()`·offset 이나 limit 을 준 Read 는 읽기로 세지 않는다. SKILL.md 만 읽은 에이전트는 로드한 것이 아니어서 게이트 대상이 아니다. 그래서 레인·서브에이전트 브리프는 "Skill 도구로 pstack:poteto-mode 를 로드하라"로 시작한다. 이 커밋 명령은 `bash-guard.sh` 가 게이트에 묻고(`--commit-verdict`) 그 답을 정책에 넘겨 막는다(`PLAYBOOK-NOT-READ`). push 금지·`GIT-HOOK-SKIP` 같은 기존 거절이 먼저다. 끄는 스위치는 없다. 검사를 못 돌리면(jq 없음, session_id 없음, 상태 폴더에 쓸 수 없음) 수정을 막고, 커밋 쪽은 커밋 명령만 막는다. 그 상태에서는 poteto-mode 를 로드하지 않은 세션의 Agent·Task·SendMessage 호출도 막는다. 상태 폴더·규칙·거절 문구는 이 스크립트 하나만 가진다. `.omo/extensions/poteto-playbook-gate.ts` 는 같은 스크립트를 실행하는 어댑터다. omo 어댑터는 `/skill:poteto-mode` 입력으로 켜지고 압축 때 읽기를 무효로 하며, Write·Edit 를 막는다. omo 의 bash 도구는 이 게이트에 연결되지 않아 커밋과 셸 쓰기는 막지 않는다. 이 게이트도 실수를 잡는 가드다. Write·Edit 도구 밖의 모든 파일 쓰기(셸 리다이렉트, `sed -i`, `git checkout -- <file>`, `git apply`; 커밋 규칙이 마지막 방어선이다), Monitor 로 실행한 커밋은 보지 못한다. git alias 는 보인다: alias 동사는 목록에 없으므로 막힌다. 알려진 구멍은 다음과 같다. (1) omo bash 도구의 커밋은 막지 않는다. (2) 경로는 글자만 본다. 체크아웃 안을 가리키는 symlink 는 통과하고 `..` 로 체크아웃 밖을 가리키면 막는다. (3) 플레이북 이름을 흉내 낸 파일(`.../skills/poteto-mode/playbooks/**` 또는 다른 체크아웃의 낡은 `.agents/playbooks/parentodo-lane.md`)을 읽어도 읽은 것으로 센다. (4) 상태 폴더에 쓸 수 없으면 poteto-mode 를 로드하지 않은 세션도 막는다(의도한 fail-closed). (5) 닫힌 구멍: Code Mode 의 `tools.Skill`·`tools.Read` 는 훅을 일으킨다(cb139744 에서 리드가 4/4 실제 시험으로 확인). (6) 동사 말고 다른 곳에서 커밋이 나는 열린 부류: F1 프로그램 단어를 보지 않는다(`$g commit`, `git-commit` 경로 실행, `xargs git commit`, alias 를 `eval` 로 푸는 경우). F2 중괄호 확장이 명령을 둘로 쪼갠다(`git {-P,commit} -m x`). F3 git 이 설정·환경 변수·플래그에서 명령을 실행한다(`diff.external`, `core.fsmonitor`, `GIT_EXTERNAL_DIFF`, `GIT_EDITOR`, `--upload-pack`). (7) 손 넘기기를 막는 곳은 정확히 셋이다. 읽지 않은 채 무장한 에이전트의 Agent·Task·SendMessage 호출(이미 있는 서브에이전트에게 새 일을 시키는 것 포함)은 PreToolUse 훅이 거절하고(`poteto-playbook-gate.sh`), 같은 에이전트의 Bash 로 새 에이전트 세션을 여는 명령(`claude`·`codex`·`hc run`·`hc spawn`)은 `bash-guard.sh` 가 같은 `--commit-verdict` 답으로 거절한다(`hc send`·`hc list` 등 읽기·전달은 허용). 무장하지 않은 에이전트는 자유롭게 띄운다. Code Mode 의 `tools.Agent` 가 이 훅을 일으키는지는 리드의 시험 전까지 증명되지 않았다(열림). 에이전트 팀원이나 다른 세션에 보내는 교차 세션 메시지도 SendMessage 로 보이는 만큼만 막힌다. omo 어댑터는 서브에이전트 도구 이벤트를 쓰지 않으므로 이 규칙이 없다. `git stash create`·`git stash store` 는 커밋을 만들므로 막고, `stash`·`stash list`·`stash pop` 은 허용한다. 열림: 평범한 `git stash` 도 stash 커밋을 쓰므로 `git stash push && git reset --soft stash@{0}` 같은 조합은 커밋 없이 브랜치에 커밋을 올린다(레인이 stash 를 쓰므로 허용 유지). 읽기 전용 동사(`version`·`cherry`·`show-branch`·`check-attr`·`check-ref-format`·`verify-commit`·`fsck`)는 `NO_COMMIT_GIT` 에 있어 통과한다. `verify-tag`(gpg.program 실행)와 `format-patch`(`--output` 으로 파일 덮어쓰기)는 목록에서 빠져 막힌다.
- 커밋된 `.claude/settings.json` 은 모든 사람의 세션에 적용된다. `scripts/verify/checks.d/72-claude-settings.sh` (`CLAUDE-SETTINGS`)가 위험한 allow(인라인 코드 실행, `gh pr`, git 쓰기, raw xcodebuild, 배포 도구, 개인 홈 경로), 저장소 밖 `additionalDirectories`, 빠진 훅 연결(Bash 가드, axiom 게이트, poteto 플레이북 게이트의 다섯 연결(PostToolUse Skill·Read, PreToolUse Write|Edit|MultiEdit|NotebookEdit, PreToolUse Agent|Task|SendMessage, SessionStart compact), SessionStart 의 `scripts/install-git-hooks.sh --ensure`), 플레이북 게이트가 읽으라고 하는 `.agents/playbooks/` 파일이 없는 것, 실행할 수 없는 훅, 훅의 끄는 스위치, 모든 훅을 끄는 `disableAllHooks`, 묻지 않고 모두 실행하는 `permissions.defaultMode: bypassPermissions` 를 막는다. 개인 allow 는 `.claude/settings.local.json` 에 둔다.
- 배포 위험 등급:
  - 낮음(에이전트 실행 가능): release gate 를 통과한 트리에서 `scripts/release/tf-deploy.sh` 로 하는 dev TestFlight 업로드와 dev Functions·`parentodo-dev` Rules 배포. TestFlight 만 주문받았으면 `--app-only`, 백엔드만이면 `--backend-only`, 확인만은 `--dry-run`.
  - 경유 필요(`DEPLOY-USE-WRAPPER`): raw `firebase deploy --only functions|firestore:parentodo-dev`, `fastlane dev`, `local-build.sh --deploy dev` 는 release gate 를 확인하지 않으므로 tf-deploy.sh 로 돌린다.
  - 높음(`DEPLOY-HUMAN-ONLY`, 사람이 자기 터미널에서): prod 관련 전부(`fastlane release`, `--deploy prod`, `parentodo-prod`·`(default)` DB, hosting, `main`·`prod/build` push), `--only` 없는 `firebase deploy`, `--force`(인덱스·필드 삭제), `firebase`·`gcloud`·`gsutil` 삭제·import, 에뮬레이터 밖 `--apply` 데이터 마이그레이션. 배포 프롬프트에 답을 파이프로 넣는 것도 막는다(`DEPLOY-PROMPT-ANSWERED`).
- 머지 게이트(`checks.d/74-merge-gate.sh`, `MERGE-GATE`): `scripts/verify/diff-risk.js` 가 diff 를 docs·design·full 로 나눈다. design 은 화면(Views)·DesignSystem·tokens·xcstrings·Assets·렌더/DS 지표 테스트·`docs/figma-*` 뿐이고, 정책 파일(AGENTS.md·CLAUDE.md·skills·hooks)과 나머지는 full 이다. dev/build 로의 머지는 그 트리에서 해당 등급 게이트가 통과한 기록(`refs/gates/<tier>/<tree>`)이 있어야 한다. 레인에서 `git merge dev/build` 뒤 `scripts/verify/run-merge-gate.sh` 를 돌리면 기록된다. 막는 곳은 두 군데다. dev/build 에서 `git merge` 를 하면 `pre-merge-commit` 훅(충돌 뒤 `git commit` 으로 끝내면 `pre-commit` 훅)이 `merge-gate.js --staged` 로 막는다. 원격 dev/build 로 가는 push 는 어느 worktree·브랜치·detached HEAD 에서 하든(`git push origin HEAD:dev/build`, `lane:dev/build` 포함) `pre-push` 가 대상 ref 와 원격 sha 를 `PARENTODO_PUSH_REF`·`PARENTODO_PUSH_BASE` 로 넘기고, `checks.d/74-merge-gate.sh` 가 원격에 없던 머지(octopus 머지는 첫 부모 뒤의 모든 부모)와 머지 없이 들어온 커밋(fast-forward 포함)을 다시 검사한다. 원격 dev/build 나 origin 에 이미 있는 커밋을 들인 머지(pull)는 검사하지 않는다. 단 그 머지 커밋 안에서 고친 파일(충돌 해결, 머지에 덧붙인 수정)은 HEAD 트리 기준으로 검사한다. push 가 바꾸는 파일 중 HEAD 내용이 검사받은 커밋·예외 커밋·원격 커밋의 내용과 다른 것이 그 대상이다. 원격 dev/build 의 위치를 모르면(upstream 도 `origin/dev/build` 도 없음) `git fetch origin` 을 하라며 막는다. 다른 Mac 에서 돌렸으면 거기서 `--push`, 머지하는 Mac 에서 `git fetch origin 'refs/gates/*:refs/gates/*'`.
- 일정 시프트 형식 모델(`.agents/skills/formal-date-scheduler`)은 두 곳에서 검사한다. 커밋·push 훅은 `checks.d/43-formal-model.sh` (`FORMAL_TRACES`)가 변경이 `coverage.txt` 의 파일, 스킬 폴더, `parentodo-ios/ParentodoTests/Fixtures/FormalTraces/` 를 건드릴 때만 `check-traces-current.sh`(한가한 M4 에서 약 5초, 부하가 크면 23~27초 측정)를 돌린다. push 는 커밋마다 첫 부모와 비교한다. 전체 모델 검사 `check.sh` 는 M4 에서 약 22초라 훅 예산을 넘으므로 full 머지 게이트만 경로와 상관없이 돌린다(모델 입력은 모두 full 등급이라 design 게이트는 돌리지 않는다). 같은 게이트 단계가 `check-traces-current.sh` 도 돌리므로 `--no-verify` 로 들어온 낡은 trace 도 게이트에서 막히고, 게이트 로그에 `FORMAL_MODEL: PASS, ...`·`FORMAL_TRACES: ...` 두 줄을 남긴다. Java 나 tla2tools.jar 가 없거나 jar 의 sha256 이 `export-traces.sh` 의 `PINNED_JAR_SHA256` 과 다르면 통과시키지 않고 막는다. 고치는 법은 Java 17 이상 설치와, GitHub 릴리스 v1.7.4 의 `tla2tools.jar`(TLC 2.19, 최신 릴리스가 아님)를 `~/.local/share/tla/tla2tools.jar` 에 두는 것이다(또는 `JAVA`·`TLA2TOOLS` 지정). 불변식 위반 줄 없이 TLC 가 끝나지 못한 실패는 `FORMAL_MODEL: BLOCKED` 로 보고하고 코드를 고치라고 하지 않는다. full 게이트를 돌리는 Mac 은 `make setup FULL_GATE=1` 로 둘을 점검한다(jar 의 sha256 포함). 덮는 파일을 바꾸고 `coverage.txt` 의 sync 줄을 옮기지 않은 커밋은 이미 `FORMAL_SYNC`(`checks.d/40-formal-sync.sh`)가 막는다. Node·Swift 재생 테스트(`functions/test/formal-trace-replay.test.js`, `ParentodoTests/FormalTraceReplayTests`)는 full 게이트의 `npm test`·unit pass 가 이미 돌린다.
