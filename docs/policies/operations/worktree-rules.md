# Worktree 규칙

피처 브랜치는 반드시 `dev/build`에서 생성한다. **절대 `main`에서 분기하지 않는다.** 코드 변경 시 항상 해당 worktree 디렉토리 안에서 작업하고, 메인 레포 디렉토리에서 직접 수정하지 않는다.

## 병렬 세션 / 에이전트 격리

- 같은 작업 디렉토리에서 **백그라운드 에이전트(Ouroboros, parallel worker 등)와 인터랙티브 세션을 동시에 돌리지 않는다.** 각 에이전트는 독립된 worktree에서 작업한다 (uncommitted 변경이 서로 덮어쓰여 작업 유실 사례 다수).
- 작업 시작 전 `git status`와 `git worktree list`로 다른 세션의 진행 중인 변경이 있는지 확인. uncommitted 변경이 있으면 **무엇이 진행 중인지 사용자에게 묻고** 임의로 stash/discard 하지 않는다.
- worktree에서 빌드/테스트할 때는 `-derivedDataPath /Volumes/Build/DerivedData/wt-<name>`로 DerivedData를 격리한다. Build 볼륨(`/Volumes/Build`)이 없거나 쓰기 불가면 `/tmp/wt-<name>`으로 떨어진다. 메인 레포 세션의 `xcodebuild`와 build.db 락 경합 (`database is locked`) 을 회피.
- 편집 전에 항상 현재 디렉토리가 의도한 worktree인지(`pwd`) 확인.

## 세션 시작 폴더 (lane-home)

- 새 레인(에이전트 세션)은 착지한 `dev/build`에 맞춘 lane-home worktree에서 시작한다. M4는 `/Volumes/Build/Worktrees/lane-home`, imac은 `~/lane-home`이다. 착지 레인이 매 착지 뒤 이 worktree를 갱신하고, 실행 중인 레인은 다음 슬라이스 경계에서 옮긴다. 메인 폴더는 건드리지 않는다.
- 세션이 시작되면 `scripts/verify/check-session-home.sh`(SessionStart 훅)가 그 폴더에서 훅이 불러오는 파일 전체를 로컬 `refs/heads/dev/build`와 비교한다. 비교 목록은 `scripts/verify/session-home-loads.txt`이고, `node scripts/verify/lib/hook-loads.js --write`가 훅 그래프를 따라가 만든다. 시작점은 `.claude/settings.json`의 훅 명령, `.claude/hooks/`와 `scripts/build/git-hooks/`의 모든 파일, 설치 shim이다. 간선은 상대 `require`, `source`/`.`, 셸·node·명령어 자리가 실행하는 스크립트, node가 spawn하는 스크립트, `path.join(__dirname, ...)`이 가리키는 파일, 반복문이 도는 폴더다(`scripts/verify/checks.d/`는 폴더 전체가 목록에 든다). `scripts/`나 `.claude/` 아래 파일을 전체 경로로 적은 데이터(기준선 JSON 등)는 비교하되 따라가지 않는다. 테스트 파일은 넣지 않는다. 걷기가 읽는 형태(위 간선)에서 정적으로 풀 수 없는 경로가 생기면 `scripts/verify/lib/hook-loads.test.js`가 실패하고, 이유를 적은 `SITES`/`BINDINGS` 표에 있을 때만 통과한다. `import` 문, heredoc 본문, `node -e` 본문, `readdirSync` 반복, 도구가 스스로 찾는 설정 파일(`.swiftlint.yml` 등)은 읽지 않는다. 목록이 그래프와 다르면 같은 테스트가 실패한다. 목록은 dev/build에서 읽으므로 오래된 폴더가 비교 대상을 줄일 수 없고, dev/build에 목록이 없으면 그 사실을 경고 한 줄로 알린다. `settings.json`의 훅 명령이 가리키는 파일도 실행할 때 더한다. 내용이나 실행 권한이 다른 파일, 폴더에만 있는 파일마다 `SESSION-HOME:` 경고를 한 줄씩 출력하고, `.claude/settings.local.json`이 훅을 끄거나(`disableAllHooks`가 JSON `false`가 아닌 모든 값) 훅이 실행되는 환경을 바꾸는 `env` 키(`BASH_ENV`, `ENV`, `ZDOTDIR`, `NODE_OPTIONS`, `PATH`, `GIT_DIR`, `GIT_CONFIG_*`, `CLAUDE_PROJECT_DIR`)를 두어도 경고한다. 그 밖의 `env` 키와 `hooks` 키는 경고하지 않는다(로컬 훅은 프로젝트 훅을 대체하지 않고 추가된다). 이 파일은 Claude Code가 읽는 위치 둘을 모두 본다. worktree에서는 메인 체크아웃 루트의 파일이 적용되므로 그 파일과 폴더 자신의 파일이다. `settings.json`이 레포 밖 경로(`..` 등)를 가리키면 그 경로만 경고 한 줄과 함께 건너뛴다. 경고만 하고 막지 않는다(항상 exit 0). Parentodo 체크아웃이 아닌 폴더와 git이 아닌 폴더에서는 아무것도 출력하지 않는다. 서브폴더에서 시작한 세션은 git 최상위 폴더를 비교하고, git이 무시하는 파일(`.DS_Store`, `*.orig` 등. `.gitignore`에 둘 다 있다)은 무시한다. 단 목록의 폴더 안에서 실행 권한이 있는 파일은 무시 규칙에 걸려도 경고한다. git과 러너는 그 파일을 그대로 실행하기 때문이다. 파일 이름의 제어 문자와 비ASCII 바이트는 `\xHH`로 바꿔 출력한다. 폴더의 레포에 로컬 `dev/build` 브랜치가 없으면 그 사실과 "착지 레인에게 dev/build 갱신을 요청"하라는 처방을 한 번 알린다(`origin/dev/build`는 오래돼서 가져오라고 하지 않는다). matcher는 Claude Code 문서의 SessionStart 시작 원인 전체(`startup|resume|clear|compact|fork`)다.
- **한계.** 이 변경보다 오래된 settings를 가진 폴더에는 이 훅이 없어서 경고가 뜨지 않는다. 그런 폴더에서도 경고를 받으려면, 이 변경이 `dev/build`에 착지한 뒤에만(그 전에는 모든 세션에서 "cannot read"가 출력된다) 사용자가 한 번만 `~/.claude/settings.json`에 사용자 수준 SessionStart 항목을 넣는다(`<repo>`는 메인 레포 경로).

```json
{"hooks":{"SessionStart":[{"matcher":"startup|resume|clear|compact|fork","hooks":[{"type":"command","command":"s=$(git -C \"<repo>\" show refs/heads/dev/build:scripts/verify/check-session-home.sh 2>/dev/null) && printf '%s\\n' \"$s\" | bash -s -- \"$CLAUDE_PROJECT_DIR\" || echo \"SESSION-HOME: cannot read check-session-home.sh from <repo>, so this folder's hooks were not compared\""}]}]}}
```

- 서브폴더(예: `parentodo-ios`)에서 시작한 세션은 Claude Code가 프로젝트 훅을 읽지 않는다. 공유 `.claude/settings.json`은 세션의 시작 폴더에서만 읽기 때문이다. 그래서 `bash-guard.sh`도 이 검사도 돌지 않고 경고도 없다. 세션은 항상 레포 루트(lane-home)에서 시작한다. 코드로 막지 않고 이 문서로만 알린다.
- `check-session-home.sh`는 환경 변수로 끌 수 없다. 옵션 인자는 없고, `--`로 시작하는 인자는 경고 한 줄을 출력하고 exit 0으로 끝난다.
- 별도 클론은 그 클론의 로컬 `dev/build`와 비교한다. 그 브랜치가 오래됐으면 오래된 폴더도 일치로 보인다. 이 한계는 받아들이고, 클론은 착지 뒤 `dev/build`를 갱신한다.

## Worktree 위치

- worktree는 `/Volumes/Build/Worktrees/<name>`에 만든다. Build 볼륨이 없거나 쓰기 불가면 `~/parentodo-wt/<name>`으로 떨어진다.
- 경로를 손으로 쓰지 않고 `./scripts/build/build-paths.sh worktree-root`가 출력하는 위치를 쓴다. DerivedData 기본 위치는 `./scripts/build/build-paths.sh derived-data-root`가 출력한다.
- 메인 체크아웃의 기본 DerivedData는 에디터 인덱스 스토어 때문에 `parentodo-ios/.derivedData`로 남는다(`.vscode/settings.json`, `parentodo-ios/buildServer.json`).
