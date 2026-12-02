# Worktree 규칙

피처 브랜치는 반드시 `dev/build`에서 생성한다. **절대 `main`에서 분기하지 않는다.** 코드 변경 시 항상 해당 worktree 디렉토리 안에서 작업하고, 메인 레포 디렉토리에서 직접 수정하지 않는다.

## 병렬 세션 / 에이전트 격리

- 같은 작업 디렉토리에서 **백그라운드 에이전트(Ouroboros, parallel worker 등)와 인터랙티브 세션을 동시에 돌리지 않는다.** 각 에이전트는 독립된 worktree에서 작업한다 (uncommitted 변경이 서로 덮어쓰여 작업 유실 사례 다수).
- 작업 시작 전 `git status`와 `git worktree list`로 다른 세션의 진행 중인 변경이 있는지 확인. uncommitted 변경이 있으면 **무엇이 진행 중인지 사용자에게 묻고** 임의로 stash/discard 하지 않는다.
- worktree에서 빌드/테스트할 때는 `-derivedDataPath /Volumes/Build/DerivedData/wt-<name>`로 DerivedData를 격리한다. Build 볼륨(`/Volumes/Build`)이 없거나 쓰기 불가면 `/tmp/wt-<name>`으로 떨어진다. 메인 레포 세션의 `xcodebuild`와 build.db 락 경합 (`database is locked`) 을 회피.
- 편집 전에 항상 현재 디렉토리가 의도한 worktree인지(`pwd`) 확인.

## Worktree 위치

- worktree는 `/Volumes/Build/Worktrees/<name>`에 만든다. Build 볼륨이 없거나 쓰기 불가면 `~/parentodo-wt/<name>`으로 떨어진다.
- 경로를 손으로 쓰지 않고 `./scripts/build/build-paths.sh worktree-root`가 출력하는 위치를 쓴다. DerivedData 기본 위치는 `./scripts/build/build-paths.sh derived-data-root`가 출력한다.
- 레인은 `scripts/work.sh start <area> <what> [--type feat|fix|docs|chore|design] [--base <ref>]`로 만든다. 브랜치는 `<type>/<area>-<what>`, worktree는 위 worktree root, 보고서는 `~/lane-<area>-<what>.md`다. 소스는 깨끗해야 하고 베이스는 로컬 `dev/build`이며, 영역 이름은 `scripts/dev/work-areas.txt`에 있다. 커밋 뒤 `scripts/work.sh check`가 그 레인의 머지 게이트 등급과 단계를 출력한다(기본 베이스는 `check`를 돌리는 체크아웃의 로컬 `dev/build`, 없으면 `origin/dev/build`, `--base`로 바꾼다).
- 메인 체크아웃의 기본 DerivedData는 에디터 인덱스 스토어 때문에 `parentodo-ios/.derivedData`로 남는다(`.vscode/settings.json`, `parentodo-ios/buildServer.json`).
