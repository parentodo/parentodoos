# 빌드 및 배포 (로컬 빌드 머신)

## 빌드·배포 명령

|명령|목적|
|---|---|
|`./scripts/local-build.sh`|빌드 슬롯을 자동 임대해 에뮬레이터 기반 iOS 빌드·전체 테스트 및 커버리지 검증. 배포하지 않음|
|`./scripts/release/tf-deploy.sh`|검증된 `dev/build`에서 테스트 반복 없이 dev Firebase 및 TestFlight 빌드·배포|
|`bundle exec fastlane release`|`prod/build`에서 TestFlight prod → App Store 수동 배포|

최초 설정: `make setup` / 상세: [[policies/operations/ios-distribution-pipeline]]

## Make 타깃

|명령|용도|
|---|---|
|`make setup`|도구 점검 + git hooks + 느린 캐시 준비 (1회, 다시 실행해도 안전). `INSTALL=1`은 빠진 brew 도구 설치. `FULL_GATE=1`은 full 머지 게이트를 돌리는 Mac 에서 Java 17+·tla2tools.jar(sha256 이 고정값과 같은지 포함) 도 필수로 점검|
|`make setup-ios-extras`|Fastlane 의존성 + xcode-build-server (릴리스·VSCode용, 선택)|

빌드·테스트와 배포는 명시적으로 분리한다. `local-build.sh`에서 TestFlight 또는 Firebase 원격 배포를 실행하지 않는다.

## 빌드 & 배포 규칙

- 코드 변경 후 커밋 전에 반드시 빌드를 실행하여 컴파일 에러를 조기에 잡는다.
- 현재 worktree 컨텍스트 밖의 파일을 수정하지 않는다.
- 빌드 실패 시 심층 디버깅 전에 DerivedData 캐시 만료 및 코드 서명 설정을 먼저 확인한다.
- **디스크 여유 10GB 이하**: 빌드·테스트를 시작하기 전에 `df -h /`로 확인한다. 여유가 10GB 이하면 불필요한 빌드 산출물(DerivedData, `/tmp/wt-*`, `*.xcresult`, 오래된 시뮬레이터 캐시)을 지워 공간을 확보한 뒤 작업을 계속한다. 실행 중인 빌드가 쓰는 경로는 건드리지 않는다. 무엇을 지워 얼마나 확보했는지(전/후 여유 공간)를 보고에 한 줄로 남긴다.

### dev/build 잠금과 push (push-std.sh)

한 Mac에서 머지 게이트와 모든 `git push`는 잠금 하나를 나눠 쓴다. 게이트가 도는 동안 push가 나가지 않고, push는 한 번에 하나만 나간다. 손으로 만들던 `/tmp/lead-push-lock`(mkdir)은 더 쓰지 않는다.

- push는 `scripts/build/push-std.sh <git push 인자>`로 한다(예: `scripts/build/push-std.sh -u origin HEAD`). 잠금을 잡고 `git push`를 실행한다. 게이트나 다른 push가 잠금을 쥐고 있으면 누가 쥐었는지 15초마다 출력하며 기다린다(`PARENTODO_DEV_LOCK_WAIT_SECONDS`, 기본 28800초).
- 맨 `git push`는 두 곳에서 막는다. 에이전트 명령 가드가 `git push`(`git -C`·`--git-dir`·`GIT_DIR=`·`git-push`·셸 `-c` 안 포함)와 push를 하는 alias(`git -c alias.p=push`, `git config alias.p push`)를 `RAW-GIT-PUSH`로 거절하고, `pre-push` 훅이 `PUSH-LOCK`으로 거절한다. 가드가 먼저 막는 이유: 잠금보다 오래된 `pre-push`를 가진 체크아웃(예: 스스로 갱신되지 않는 메인 저장소 디렉토리)에서는 훅이 잠금을 보지 않는다. 훅은 push가 잠금을 물려받아 쥐고 있는지 확인한다. `--no-verify`는 `push-std.sh`도 거절한다. `push-std.sh`는 이 클론의 설정 파일이 정한 훅 폴더(`git config --local --get core.hooksPath`)를 `git -c core.hooksPath=<그 값> push`로 고정한다. `-c`는 git이 마지막에 읽는 설정이라, 환경의 `GIT_CONFIG_COUNT`·`GIT_CONFIG_PARAMETERS`·`GIT_CONFIG_GLOBAL`·`GIT_CONFIG_SYSTEM`은 훅 폴더를 바꾸지 못한다(가드가 못 보는 `bash -k`나 부모 프로세스가 넣은 값도 같다). 설정 파일에 훅 폴더가 없는 클론은 잠금을 잡기 전에 exit 2로 거절한다(`scripts/install-git-hooks.sh`). 환경에 `GIT_DIR`·`GIT_WORK_TREE`·`GIT_COMMON_DIR`·`GIT_CONFIG`가 있어도 같은 자리에서 거절한다. 이 값들이 어느 저장소의 설정과 훅을 읽을지 정하기 때문이다. 훅을 거치지 않는 `git send-pack`은 에이전트 명령 가드가 막는다.
- 잠금은 `/tmp/parentodo-dev-build.lock`에 건 커널 flock이다(`scripts/build/lib/flock-unit.sh`). 잠금을 잡은 쪽이 시작한 `git push`가 살아 있는 동안 유지되고, 마지막 프로세스가 끝나면(SIGKILL 포함) 커널이 푼다. push를 시작한 도구 호출이 먼저 끝나도 push가 도는 동안은 잠금이 남는다.
- 파일 내용은 잡은 쪽의 기록이다(pid, kind, label, cwd, 잠금을 잡은 시각 since. kind는 `gate`·`push`·`gate-session`이다. lead의 push는 `lead=<커밋 id>` 줄이 더 붙는다. 멤버 잠금 파일의 kind는 `gate`·`push`, 세션을 푸는 동안은 `release`). 기록은 잡은 프로세스가 끝나도 남으므로, 잠겼는지는 기록이 아니라 flock으로 판단한다.
- 잠금 파일을 지우거나 옮기거나 덮어쓰지 않는다. flock은 경로가 아니라 파일에 걸린다. 파일을 지우면 잡고 있던 쪽은 경로 없는 파일을 쥔 채 남고, 그 뒤에 온 push는 새 파일을 바로 잡아 게이트 옆에서 나간다. 이미 기다리던 쪽은 잠금을 얻은 뒤 경로가 같은 파일인지 확인하고 아니면 새 파일을 다시 잡지만, 지운 뒤에 새로 온 쪽은 막을 수 없다. 에이전트 명령 가드는 이 파일(과 멤버 잠금 `.session`)의 이름이 든 명령을 읽기 전용 프로그램(`cat`·`ls`·`stat`·`test`·`[`·`head`·`tail`·`lsof`·`fuser`)일 때만 허용하고 나머지는 모두 막는다(`DEV-LOCK-TAMPER`). 지우는 프로그램 목록은 항상 하나가 빠지기 때문이다(`grm`·`trash`·`srm`·`shred`·`tar --remove-files`·`node -e`). 이 파일로 가는 리다이렉트는 프로그램과 상관없이 막는다. 이름을 적은 명령뿐 아니라 셸이 이 파일로 펼칠 수 있는 절대 경로 glob(`rm -f /tmp/*.lock`, `rm /tmp/parentodo-*`, `.`·`..`·`//`·`~`를 거치는 `rm /var/../tmp/*.lock`)도 같은 규칙으로 막는다. 그래서 `du -sh /tmp/*`, `grep parentodo-dev-build ...`, 잠금 파일 이름을 적은 `git commit -m`도 거절된다. glob은 더 좁게 쓰고(`/tmp/wt-*` 같은 정리 glob은 이 파일에 맞지 않으므로 그대로 된다), 이름이 든 글은 파일로 넘긴다(`git commit -F`).
- 기록의 pid가 이미 끝났는데 잠금이 남아 있는 것은 고장이 아니다. 그 프로세스가 시작한 프로세스가 아직 쥐고 있는 것이다. 예: `git push`를 SIGKILL로 죽이면 그 push의 `pre-push` 검사가 끝날 때까지 잠금이 남는다(실제 검사는 몇 분). 끝나면 커널이 푼다. 기다린다.
- `scripts/verify/run-merge-gate.sh`는 첫 행 전에 kind=gate로 잠금을 잡고 끝날 때까지 쥔다. 두 번째 게이트는 첫 게이트가 누구인지 출력하며 기다린다. `--push`는 게이트 기록(`refs/gates/...`)을 같은 잠금 아래에서 `push-std.sh`로 보낸다. `refs/gates/*`로 가는 push는 잠금이 kind=gate로 잡혀 있고, 보내는 객체가 게이트가 그 이름으로 기록한 태그일 때만 `pre-push`를 통과한다(`PUSH-STAMP`). 게이트 기록 ref는 커밋이 아니라 주석 태그를 가리킨다(`scripts/verify/lib/gate-stamp.js`). 태그 본문의 첫 줄은 `parentodo-gate-record 1`, 둘째 줄은 `ref=<그 ref의 전체 이름>`이고, 태그는 게이트가 돈 커밋을 가리킨다. `merge-gate.js`는 ref가 있는지만 보지 않고 이 태그인지 확인하므로, `git update-ref`·push·fetch refspec·`packed-refs` 줄로 만든 ref와 다른 이름으로 복사한 진짜 기록(design 기록을 full 이름으로)은 기록으로 치지 않고, MERGE-GATE 메시지가 "exists, but no merge gate recorded it"라고 알린다. 이 변경 전에 만든 기록(커밋을 가리키는 ref)도 같은 이유로 더는 통하지 않으니 게이트를 다시 돌린다. 태그는 서명이 아니다. 이 코드를 그대로 실행하면 누구나 만들 수 있으므로, git 명령으로 생기는 기록을 막는 장치다. 손으로 보내는 기록 push는 `push-std.sh`로도 거절된다. kind는 잠금을 잡은 쪽이 적은 값이라 게이트가 실제로 돌았다는 증명은 아니다. 기록 이름을 손으로 맞춘 push를 막는 장치다. 다른 Mac이 보낸 기록은 `scripts/verify/fetch-gate-stamps.sh`로 받는다. 머지 게이트 행(`MERGE_GATE=true`)은 어떤 기록도 믿지 않는다. 그 안에서는 `gate-stamp.js`가 모든 기록을 없는 것(`none`)으로 읽고, `merge-gate.js`는 기록을 세지 않으며, `fetch-gate-stamps.sh`는 거절한다. 기록 쓰기는 그대로다.
- 게이트 세션(`scripts/build/gate-hold.sh`): 랜딩 레인은 첫 게이트 실행 **전에** `scripts/build/gate-hold.sh start <label>`을 세션의 백그라운드 작업으로 띄우고(이 프로세스가 잠금을 kind=gate-session으로 쥔 채 끝나지 않는다. `nohup`이나 `&`로 숨기지 않는다), GATE DONE에서 통과면 `gate-hold.sh done <label>`, 포기면 `gate-hold.sh abandon <label>`로 푼다. 세션이 없으면 실패한 실행과 재실행 사이에 잠금이 비고 `gate-running.sh`가 "게이트 없음"이라고 답해, 그 틈에 레인이 push하고 빌드를 시작한다(2026-11-27 train C). 세션 동안 `gate-running.sh`는 게이트 실행이 하나도 없어도 exit 0과 holder pid를 낸다. 세션 안의 게이트는 `scripts/verify/run-merge-gate.sh --session <label>`, 랜딩 push는 `scripts/build/push-std.sh --session <label> ...`로 한다. 둘은 세션 holder의 자식이 아니라 그 잠금을 물려받을 수 없으므로 옆 파일 `/tmp/parentodo-dev-build.lock.session`(멤버 잠금)을 잡고, `pre-push`는 세션이 주 잠금을 쥐고 있고 holder가 살아 있을 때만 멤버 잠금을 인정한다. 세션 소속을 정하는 것은 `--session` 옵션과 물려받아 쥔 멤버 잠금뿐이다. 환경 변수(`PARENTODO_DEV_LOCK_SESSION`)는 읽지 않는다. `run-merge-gate.sh --session <label> --push`가 시작한 `push-std.sh`는 그 실행이 쥔 멤버 잠금을 물려받아 세션의 push가 된다. `--session` 없는 다른 게이트와 push는 holder를 출력하며 기다린다. 세션 안의 실행이 끝나도(통과·실패 모두) 세션은 잠금을 놓지 않는다. `done`·`abandon`은 세션의 게이트 실행이나 push가 아직 돌면 거절한다. 세션은 `start`를 실행한 worktree의 것이다. `start`는 그 worktree의 최상위 폴더를 기록(cwd)에 적고, `push-std.sh --session`·`run-merge-gate.sh --session`·`gate-hold.sh done`·`abandon`은 같은 worktree(하위 폴더·심볼릭 링크 경로 포함)에서 실행할 때만 받아들인다. 다른 worktree에서는 세션의 worktree를 알려 주며 거절한다. `pre-push`도 같은 확인을 한다. `start`는 git worktree 밖에서는 거절된다. label은 `/tmp`의 기록과 기다리는 쪽의 출력에서 누구나 읽을 수 있으므로, 이 확인은 다른 레인이 자기 worktree에서 label을 다시 쓰는 실수를 막는 장치이지 권한 증명이 아니다(랜딩 worktree로 `cd`한 레인은 막지 못한다). worktree는 명령이 서 있는 폴더로 정한다. `GIT_DIR`·`GIT_WORK_TREE`로 랜딩 worktree를 가리켜도 다른 worktree에서 온 명령은 거절된다. 잠금 라이브러리(`scripts/build/lib/flock-unit.sh`)를 손으로 `source`해 멤버 잠금을 직접 잡는 명령은 가드가 막는다(`DEV-LOCK-TAMPER`). holder(`scripts/build/lib/gate-hold-holder.pl`)는 SIGTERM·SIGHUP·SIGINT를 받아도 세션의 게이트 실행이나 push가 도는 동안은 잠금을 놓지 않고 "member running, not releasing"을 출력한다. 도는 것이 없을 때 받으면 세션을 끝낸다. SIGKILL은 막을 수 없다(알려진 한계): holder가 SIGKILL로 죽으면 게이트가 도는 중이어도 커널이 잠금을 바로 푼다. 에이전트 명령 가드는 holder를 멈출 수 있는 `kill <holder pid>`(모든 시그널, `builtin kill`·`command kill`·`env kill`·`/bin/kill` 포함), holder의 프로세스 이름(`perl`)이나 명령줄에 맞는 `pkill`·`killall` 패턴, `kill $(pgrep ...)`를 막는다(`DEV-LOCK-TAMPER`). 가드는 잠금 기록의 pid와 `ps`의 명령줄로 holder를 안다. 오래된 세션을 자동으로 풀지는 않고, `gate-hold.sh status`가 holder·label·경과 시간을 출력하며 `PARENTODO_GATE_HOLD_WARN_HOURS`(기본 12)시간을 넘으면 알린다. 기록에 시작 시각이 아직 없는 순간에는 "starting"이라고 답하고 exit 0이다.
- **`dev/build`와 `main` push는 lead만 한다.** `pre-push`는 원격 ref가 `refs/heads/dev/build` 또는 `refs/heads/main`인 push를 원격 이름과 refspec 형태에 상관없이 `PUSH-LEAD`로 거절한다(`HEAD:dev/build`, `+lane:refs/heads/dev/build`, 체크아웃한 `dev/build`에서의 `HEAD`, `--all`, 삭제 포함. git이 refspec을 풀어서 훅에 넘기므로 훅은 원격 ref만 본다). 레인은 자기 브랜치를 push하고 lead의 train에 넘긴다. lead의 push는 `tf-deploy.sh` 바로 앞 단계에서 `scripts/build/push-std.sh --lead-dev-build <커밋 id> origin dev/build`로 한다(게이트 세션 안에서는 `--session <label>`을 함께 쓴다). `<커밋 id>`는 로컬 `dev/build`의 40자리 id를 그대로 적은 값이고, 그 id·push되는 커밋·로컬 `dev/build` 끝이 모두 같을 때만 통과한다. 같은 조건이면 `main`으로 가는 push도 통과한다(`dev/build:main`. 에이전트 명령 가드는 `main` push를 계속 `DEPLOY-HUMAN-ONLY`로 막으므로 사람이 터미널에서 한다). 이 옵션은 실수를 막는 장치이지 권한 증명이 아니다. 누가 실행하는지는 확인하지 못한다. 환경 변수로는 대신할 수 없다. `push-std.sh`가 자기가 잡은 잠금의 기록에 `lead=<id>` 줄을 적고, `pre-push`는 그 push가 쥐고 있는 잠금의 기록에서만 id를 읽는다(`PARENTODO_DEV_LOCK_LEAD_PUSH`는 읽지 않는다). 다른 쪽이 잡은 잠금 아래에서 `--lead-dev-build`를 쓰면 exit 2다. `--mirror`는 `push-std.sh`가, mirror로 설정된 원격(`remote.<이름>.mirror`)은 `pre-push`가 거절한다. 에이전트 명령 가드는 `--lead-dev-build`와 40자리 id가 없는 `push-std.sh ... dev/build`와 `--mirror`를 `LEAD-PUSH-ONLY`로 먼저 막는다(`HEAD`나 `$(git rev-parse dev/build)`는 id로 치지 않는다. 대상 표기 `heads/dev/build`도 같은 브랜치로 본다). lead의 push는 로컬 `dev/build`가 가리키는 커밋을 보내므로, 가드는 로컬 `dev/build`·`main`을 손으로 옮기는 명령도 막는다(`LEAD-BRANCH-MOVE`: `git branch -f`·`-M`·`-D`, `git update-ref refs/heads/dev/build`, `git checkout -B`, 이 브랜치가 대상인 `fetch` refspec, 이 브랜치 위에서 앞으로 가는 `git reset`, `git symbolic-ref refs/heads/dev/build <다른 ref>`, 경로가 `refs/heads/dev/build`·`refs/heads/main`으로 끝나는 파일에 쓰는 리다이렉트와 `cp`·`tee`·`rm` 같은 프로그램). 랜딩의 `git merge`와 push 전 머지를 되돌리는 `git reset --keep HEAD^`는 그대로 된다. pre-push가 이 잠금보다 오래된 체크아웃에는 `PUSH-LEAD`도 없다(위의 오래된 훅 항목과 같다). 테스트는 자기 bare 저장소에 `dev/build`를 push해야 하므로, 원격 이름이 `fixture`이고 `PARENTODO_DEV_LOCK_PATH`가 설정된 push만 이 규칙에서 빠진다.
- **게이트가 잠금을 쥔 동안 무거운 작업은 시작하지 않는다(`GATE-HOLD`).** `build-slot.sh acquire`·`run`(= `buildslot`), `xcodebuild-test.sh`(`check`·`--help` 제외), `local-build.sh`, `run-checks.sh --all`, `check-formal-model.js`(TLC를 실제로 돌릴 때)는 시작 전에 `scripts/build/lib/gate-hold-check.sh`에 묻는다. 머지 게이트(kind=gate)나 게이트 세션(kind=gate-session)이 잠금을 쥐고 있으면 exit 3과 한 줄 `GATE-HOLD: a merge gate session <label> holds the M4 (holder <worktree>, since <시각>); wait for GATE DONE. Fix: rerun after scripts/build/gate-running.sh exits 1`을 내고 아무것도 시작하지 않는다. push(kind=push)가 쥔 잠금은 막지 않는다. 이미 돌고 있는 작업은 죽이지 않는다. 통과값(pass)은 없다. 변수도 파일도 통과를 주지 않는다(같은 사용자가 둘 다 쓸 수 있다). 게이트 옆에서 시작하는 것은 두 가지이고, 둘 다 커널이 가진 프로세스 표로 판단한다. 첫째는 아래의 "게이트가 시작한 것"이다. 둘째는 게이트보다 먼저 돌던 작업의 뒤 단계다(예: `local-build.sh` 안의 `build-slot.sh acquire`): 묻는 프로세스의 조상 가운데 진입점이 있고, 그 프로세스가 holder가 잠금을 잡기 전에 시작했을 때다. 진입점은 `bash`가 실행 중인 `scripts/build/build-slot.sh`·`local-build.sh`·`xcodebuild-test.sh`와 `scripts/verify/run-checks.sh`다. 명령줄에 그 이름이 적혀 있기만 한 프로세스(`bash -c '...' local-build.sh`)와 `scripts/build`·`scripts/verify` 폴더 밖의 같은 이름 파일은 진입점이 아니다. 그래서 에이전트 세션처럼 오래 사는 조상 프로세스는 작업으로 치지 않는다. 기준 시각은 잠금 기록의 `since`(holder가 잠금을 잡은 시각)다. 잠금을 기다리는 게이트는 아직 아무것도 쥐지 않았으므로, 그동안 시작한 작업은 돌고 있던 작업이고 뒤 단계가 통과한다. 잠금 파일을 고쳐 쓰면 `since`도 바뀐다. 그것을 막는 것은 Bash 가드의 `DEV-LOCK-TAMPER`뿐이다. 시작 시각은 초 단위라, 게이트가 잠금을 잡은 초에 시작한 작업의 뒤 단계는 막힌다. `bash -x local-build.sh`처럼 다른 형태로 시작한 진입점은 작업으로 치지 않으므로 그 뒤 단계도 게이트 옆에서 막힌다. 게이트가 시작한 것은 통과한다: 게이트의 행, 세션의 게이트 실행과 랜딩 push(그 `pre-push` 검사 포함). 환경 변수가 아니라 조상 프로세스로 판단한다(잠금 기록의 pid, 세션이면 멤버 잠금 기록의 pid가 호출자의 조상인지). 따라서 게이트 세션 중에 세션 worktree에서 손으로 시작한 빌드도 막힌다. `check-formal-model.js`는 커밋 훅에서도 돌므로, 게이트 중에 모델·trace 파일을 건드린 커밋은 `GATE-HOLD`로 막힌다(게이트가 끝난 뒤 커밋한다). 이 검사는 이 Mac의 잠금을 항상 묻는다. `PARENTODO_DEV_LOCK_PATH`는 테스트의 잠금을 질문에 더할 뿐이다. 그래서 진입점을 실제로 시작하는 테스트 파일(`build-slot`·`local-build`·`xcodebuild-test`·`run-checks`·`check-formal-model`·`run-merge-gate`·`gate-hold-check`의 `.test.js`)을 게이트 옆에서 손으로 돌리면 `GATE-HOLD`로 실패한다. 게이트의 행으로 돌 때는 통과한다. 테스트 전용 우회는 두지 않는다.
- 게이트가 도는지는 `scripts/build/gate-running.sh`로 확인한다. 잠금을 먼저 보고(kind=gate로 잡혀 있으면 exit 0), 아니면 프로세스 목록을 본다.
- 잠금은 Mac마다 따로다. 테스트는 `PARENTODO_DEV_LOCK_PATH`로 자기 잠금 파일을 **잡는다**. 실제 게이트는 스크립트 테스트를 돌리는 동안 진짜 잠금을 쥐고 있기 때문이다. 이 값은 이 Mac의 잠금을 대신하지 않는다. 묻는 쪽(`gate-hold-check.sh`, `gate-running.sh`, 잠금을 잡은 직후의 `run-merge-gate.sh`)은 이 Mac의 잠금을 항상 묻고 이 값의 잠금을 더해서 묻는다. 이 값이 설정된 push는 원격 URL이 이 Mac의 폴더이고 이 클론 자신이 아닐 때만(테스트의 bare 저장소) `pre-push`를 통과한다. 그런 push도 이 Mac의 잠금을 묻는다. `pre-push`가 `gate-hold-check.sh`를 그대로 실행하므로 규칙은 하나다. 게이트나 게이트 세션이 이 Mac의 잠금을 쥐고 있고 그 holder가 push의 조상이 아니면 `PUSH-LOCK`으로 거절한다. 그래서 테스트의 push는 게이트가 없을 때와 게이트의 행으로만 돈다. 스크립트 테스트 파일을 게이트 옆에서 손으로 돌리면 push 테스트가 실패한다. 받는 쪽 명령을 직접 정하는 push는 어떤 잠금 아래서도 거절한다(`PUSH-RECEIVER`). git은 `--receive-pack`·`--exec`·`remote.<name>.receivepack`의 값을 셸 명령으로 실행하고 push는 그 명령이 보내는 곳으로 가므로, 훅이 보는 URL은 아무것도 말해 주지 않는다. `pre-push`는 훅을 실행한 `git push` 프로세스의 명령줄(`ps`)과 git 설정을 보고, `push-std.sh`는 두 옵션을 잠금을 잡기 전에 거절한다. 잠금 기록은 한 줄에 한 필드다. `lock_take`는 kind·label·작업 폴더에 줄바꿈이 있으면 잠금을 열기 전에 거절하므로, `lead=` 줄은 `push-std.sh --lead-dev-build`가 쓴 것뿐이다. 잠금 변수는 어느 것도 권한을 주지 않는다. `PARENTODO_DEV_LOCK_HOLD_PASSED`·`PARENTODO_DEV_LOCK_SESSION`·`PARENTODO_DEV_LOCK_LEAD_PUSH`는 어디서도 읽지 않는다. 그래서 가드에는 이 변수 이름에 대한 규칙이 없다(이름 규칙은 네 번 `read`·`bash -k`·`node -e` 같은 설정 방법을 놓쳤다). 남은 바닥은 잠금 파일 자체다. 파일을 고쳐 쓰거나 옮기는 명령은 기록의 pid를 위조하거나 잠금을 비울 수 있고, 이를 막는 것은 위의 `DEV-LOCK-TAMPER` 경로 규칙뿐이다(인터프리터가 만든 경로는 이 규칙을 지나간다. 알려진 한계).

### 빌드 슬롯 (build-slot.sh)

병렬 빌드 lane이 DerivedData 경로, 에뮬레이터 포트, 시뮬레이터를 서로 점유하지 않게 슬롯을 임대한다.

빌드 스크래치 경로의 단일 출처는 `scripts/build/build-paths.sh`다. `derived-data-root`는 Build 볼륨의 `/Volumes/Build/DerivedData`(볼륨이 없거나 쓰기 불가면 `/tmp`), `worktree-root`는 `/Volumes/Build/Worktrees`(폴백 `~/parentodo-wt`)를 출력하며, `PARENTODO_BUILD_VOLUME_ROOT`로 볼륨 경로를 바꾼다. 슬롯 상태 기록은 `/tmp/parentodo-build-slots`를 그대로 쓴다.

`local-build.sh`는 기본으로 슬롯을 잡고, 슬롯이 시뮬레이터(`PARENTODO_SIMULATOR_ID`)와 DerivedData 경로(`XCODEBUILD_DERIVED_DATA_PATH`)를 제공한다. 슬롯 실행은 DerivedData를 남겨 다음 빌드가 재사용한다. `--help`는 슬롯을 잡지 않는다. 슬롯 없이 실행하려면 `PARENTODO_BUILD_NO_SLOT=1 ./scripts/local-build.sh`를 쓴다. 호출자가 `PARENTODO_SIMULATOR_ID`나 `XCODEBUILD_DERIVED_DATA_PATH`를 이미 지정했다면 그 값이 우선한다.

```
./scripts/local-build.sh                    # 슬롯 자동 임대, 끝나면 반납 (슬롯 DerivedData 유지)
./scripts/build-slot.sh run --keep-derived-data -- ./scripts/local-build.sh   # 같은 일을 직접 실행
./scripts/build-slot.sh run -- ./scripts/local-build.sh   # 슬롯 반납 + 슬롯 DerivedData 삭제
eval "$(./scripts/build-slot.sh acquire)"   # 수동 모드: 슬롯 임대, 아래 네 변수 출력
./scripts/build-slot.sh release             # 반납 + 슬롯 DerivedData 삭제
```

acquire가 설정하는 변수: `BUILD_SLOT`, `PARENTODO_EMULATOR_PORT_OFFSET`, `PARENTODO_SIMULATOR_ID`, `XCODEBUILD_DERIVED_DATA_PATH`. 슬롯 상태는 `/tmp/parentodo-build-slots`에 기록되고 소유자 pid가 죽으면 다음 acquire가 회수하지만, 수동 모드는 반드시 `release`로 끝낸다. 시작한 셸이 살아 있는 동안 슬롯은 임대 상태로 남는다. DerivedData 루트(`build-paths.sh derived-data-root`)의 여유가 `PARENTODO_BUILD_SLOT_MIN_FREE_GB`(기본 12)GB 미만이면 acquire가 실패한다.

- 빌드 슬롯 수는 Mac 전체의 동시 실행 상한이다. 살아 있는 lease 수가 상한에 닿으면 슬롯 번호와 관계없이 새 lease를 주지 않는다. 상한은 `--slots N`(`acquire`, `run`), 없으면 `PARENTODO_BUILD_SLOTS`, 둘 다 없으면 2다. 환경 변수 값은 2를 넘지 못한다. 넘는 값은 2로 줄이고 stderr에 `capped at 2` 안내를 남긴다. 2를 넘기려면 `--slots N`을 명시한다. 2026-11-27 M4에서 xcodebuild 5개가 동시에 돌아 load average 86이 된 일이 있어서다.
- `run`은 슬롯이 모두 차 있으면 쥔 lease들을 출력하며(`waiting for a build slot`) 같은 `BUILD_SLOT_WAIT_SECONDS` 안에서 기다린다. `acquire`와 `run --no-wait`는 바로 종료 코드 2로 끝난다. `run --ui`도 슬롯이 모두 차 있으면 바로 종료 코드 2로 끝난다. UI 실행 표를 쥔 채 슬롯을 기다리면, 슬롯을 쥔 실행의 UI 단계가 그 표 때문에 UI 실행 상한에 막히기 때문이다. 시뮬레이터는 전처럼 기다린다.
- `run`은 쓰려는 시뮬레이터를 다른 레인이 쥐고 있으면 누가 쥐었는지 출력하며 최대 `BUILD_SLOT_WAIT_SECONDS`(기본 18000초) 동안 기다린다. 기다리는 동안 명령은 시작하지 않는다. 기다리지 않으려면 `run --no-wait`(바로 종료 코드 2)를 쓴다. 대기 순서·임대 주인·잠금 시간 → [[simulator-operating-rules]] 규칙 9.
- lease가 끝나도(`run` 종료 포함) 시뮬레이터는 부팅된 채로 둔다. acquire는 다른 슬롯이 잡지 않았고 살아 있는 xcodebuild의 목적지도 아닌 iPhone 중 부팅된 기기를 먼저 고른다. 포트 표는 `scripts/dev/emulator-ports.sh`에 있다.

### 단계 선택과 빠른 거절 (2026-11-16)

`--phase <이름>[,<이름>]`은 지정한 단계만 돌린다. 단계는 `rules`(Firestore Rules suite), `functions`(Cloud Functions 테스트), `unit`, `integration`, `ui`(세 xcodebuild pass), `app`(시뮬레이터 또는 `--device` 빌드·설치·실행·접근성 검사)이다. 지정하지 않으면 전부 돈다. `--skip-tests`는 `--phase app`과 같고, 둘을 함께 주면 거절한다. 모르는 이름은 슬롯을 잡기 전에 exit 1로 거절한다. `unit`과 `integration`을 둘 다 고르지 않은 실행은 커버리지 게이트를 건너뛰었다고 출력한다. 여섯 단계를 모두 고르지 않은 실행(`--skip-tests`, `--phase app`, `--phase rules,functions` 포함)은 단계 선택 직후 이전 실행이 남긴 `coverage-summary.json`을 지우고, 게이트를 통과해도 새 파일을 남기지 않는다. `scripts/release/run-release-verification.rb`가 `status: passed`인 이 파일을 로컬 빌드 전체의 증거로 받기 때문이다.

`--gate`는 full 머지 게이트(`scripts/verify/diff-risk.js` 의 full 단계)용이다. 테스트 프로세스에 `PARENTODO_FULL_GRAPH_REPLAY=1`(`TEST_RUNNER_` 접두로 전달)을 넘겨, 샤딩된 그래프 리플레이(`FormalAnchorGraphReplayTests`)가 모든 샤드를 돌게 한다. 이 플래그가 없는 unit pass는 그래프마다 16번째 샤드만 돈다(오너 계층 규칙, reminder 그래프 리플레이와 같음).

```
./scripts/local-build.sh --phase ui                 # UI pass만 다시
./scripts/local-build.sh --phase unit,integration   # 커버리지 두 pass와 게이트
```

슬롯 재실행 직후, preflight와 모든 suite보다 먼저 빠른 거절 검사가 돈다(`scripts/build/lib/phases.sh`의 `fail_early_probes`). 숨겨진 Duo 창 때문에 약 10.7분씩 suite를 돈 뒤 두 번 거절된 일이 있어서다.

- 에뮬레이터를 쓰는 단계(`unit`, `integration`, `ui`)가 있으면 `emulator_probe`(`scripts/dev/emulator-probe.sh`)가 읽기만 하면서 `start_or_reuse_emulators`가 거절할 조건을 본다. 만료된 임대, 낯선 프로세스가 쥔 에뮬레이터 포트, 다른 worktree나 다른 오프셋의 살아 있는 suite, 살아 있는 프로세스가 90초 넘게 쥔 에뮬레이터 잠금이다.
- `ui` 단계가 있으면 `ui-test-simulator.js viewer <UDID>`가 읽기 전용 `check-ui-simulator-viewer.swift`를 한 번만 돌린다(imac 측정 약 1초). 실패하면 바로 exit 2로 거절하고 고칠 방법을 출력한다: DeviceHub 또는 Simulator에서 iPhone Duo 창을 현재 데스크톱에 연 뒤(숨김·최소화 해제) 다시 실행한다. 이 검사는 창을 열거나 옮기거나 기기를 재부팅하지 않는다. 창 복구는 사람이 한다.
- 검사 뒤에 창이 닫힐 수 있으므로 UI pass의 늦은 검사는 그대로 남는다.

### 야간 검사 (nightly)

launchd가 매일 03:30에 `scripts/build/nightly-replays-job.sh`를 돌린다. 잡은 게이트가 없을 때까지 기다린 뒤 dev/build를 한 커밋으로 고정하고, `scripts/build/nightly-suites.txt`의 suite를 차례로(병렬 아님) 같은 커밋에서 돌린다. 첫 suite 뒤에는 suite마다 시작 전에 게이트를 다시 확인한다. suite를 더하려면 그 파일에 `<id> <루트 기준 명령>` 한 줄을 더한다.

| suite | 명령 | 무엇을 보는가 |
|---|---|---|
| `replays` | `scripts/verify/nightly-replays.sh` | 모든 replay suite(캐시 끔, 전체 단계)와 달력 oracle |
| `harness-sweep` | `scripts/build/nightly-harness-sweep.sh` | `run-checks.sh --all`과 모든 script test(stamp로 건너뛰지 않음). 게이트가 돌지 않는 변경의 안전망이다 |

- 표에 틀린 줄, 겹친 id, 없는 파일이나 빈 표가 있으면 suite를 하나도 돌리지 않고 그 밤이 `FAIL`이다.
- 잡이 도는 동안 게이트가 시작되면(30초마다 확인) 돌던 suite의 프로세스 그룹을 모두 멈추고 남은 suite를 돌리지 않는다. 앞서 빨간 suite가 없으면 결과는 `SKIPPED`이고 이슈는 없다. 앞서 빨간 suite가 있으면 결과는 `FAIL`이고 줄에 `<id> stopped by a gate`가 붙으며, 앞서 빨간 suite마다 이슈가 열린다. 락이 가리키는 게이트는 그 pid가 끝났어도 게이트다. 프로세스 목록에서만 찾은 것 중 돌던 suite 자신의 fixture 게이트와 이미 끝난 프로세스는 게이트로 치지 않는다.
- 결과는 `<Build 볼륨>/Work/lanes/nightly-replays/latest.txt`에 한 줄이다: `<날짜> PASS|FAIL|SKIPPED <sha> <초>s <suite별 결과> log=<경로>`. 모든 suite가 PASS여야 그 밤이 PASS다. suite별 로그는 `<Build 볼륨>/Work/nightly-replays/<id>.log`다.
- 빨간 밤은 다음 훅과 게이트에 `NIGHTLY-RED`로, 48시간 동안 판정이 없으면 `NIGHTLY-STALE`로 보인다(`scripts/verify/nightly-status.sh`). 다음 PASS가 `NIGHTLY-RED`를 지운다.
- 빨간 suite마다 GitHub 이슈 하나가 열린다(`scripts/build/nightly-issue.js`, 라벨 `nightly-red`, `needs-triage`). 그 suite의 열린 이슈가 이미 있으면 새로 열지 않고 댓글을 단다. 이슈는 사람이 닫을 때까지 열려 있다. 본문은 공개 저장소에 올라가므로 로그가 아니라 가린 요약이다: suite, 커밋, 날짜와 로그에서 고른 최대 30줄(줄당 200자: sweep 단계 줄, replays 결과 줄, 실패한 테스트 이름, preflight refuse/warn 줄). 로컬 경로, 호스트 이름, 토큰 모양은 가리고 전체 로그는 게이트 호스트의 nightly 폴더에 `<id>.log`로만 남는다. 이슈 단계가 실패해도 판정은 바뀌지 않고 잡 출력에 `NIGHTLY-ISSUE` 줄이 남는다.
- 설치와 제거는 `scripts/build/install-nightly-replays.sh [--uninstall]`이다. 남는 체크아웃(`/Users/jpark/parentodoos`)에서 실행한다. 곧 지울 레인 worktree에서 설치하지 않는다.

### 완료 보고 정확성

- "완료(done)"와 "환경 문제로 검증 차단(blocked)"을 명확히 구분한다. SPM/sandbox/시뮬레이터 lock 등으로 빌드/테스트 검증을 못 하면 **검증 안 됐다고 그대로 보고**하고 done으로 표시하지 않는다.
- Swift 리팩토링 시 `sed` (특히 word boundary 패턴) 금지 — 테스트 파일을 정규식으로 손상시킨 사례 있음. 항상 `Edit` 도구로 정확한 범위만 치환한다.
- Figma 데이터 필요 시 web URL fetch 대신 **Figma REST API + 설정된 토큰** 사용. URL 스크래핑은 인증 필요한 노드를 못 가져옴.
