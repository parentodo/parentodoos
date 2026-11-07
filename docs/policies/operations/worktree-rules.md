# Worktree 규칙

피처 브랜치는 반드시 `dev/build`에서 생성한다. **절대 `main`에서 분기하지 않는다.** 코드 변경 시 항상 해당 worktree 디렉토리 안에서 작업하고, 메인 레포 디렉토리에서 직접 수정하지 않는다.

## 병렬 세션 / 에이전트 격리

- 같은 작업 디렉토리에서 **백그라운드 에이전트(Ouroboros, parallel worker 등)와 인터랙티브 세션을 동시에 돌리지 않는다.** 각 에이전트는 독립된 worktree에서 작업한다 (uncommitted 변경이 서로 덮어쓰여 작업 유실 사례 다수).
- 작업 시작 전 `git status`와 `git worktree list`로 다른 세션의 진행 중인 변경이 있는지 확인. uncommitted 변경이 있으면 **무엇이 진행 중인지 사용자에게 묻고** 임의로 stash/discard 하지 않는다.
- worktree에서 빌드/테스트할 때는 `-derivedDataPath /tmp/wt-<name>`로 DerivedData를 격리한다. 메인 레포 세션의 `xcodebuild`와 build.db 락 경합 (`database is locked`) 을 회피.
- 편집 전에 항상 현재 디렉토리가 의도한 worktree인지(`pwd`) 확인.
