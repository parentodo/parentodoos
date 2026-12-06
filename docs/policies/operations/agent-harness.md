# 에이전트 하니스: 런타임 중립 가드

Claude Code, pi, prime-agent 세 런타임이 같은 규칙으로 커밋·푸시·잠금·영수증을 지킨다. 규칙은 한 곳에 있고, 런타임마다 얇은 어댑터가 그 규칙을 부른다. 이슈 #164.

## 규칙이 있는 곳

- 규칙 본문: `scripts/verify/agent-command-policy.js`와 그것이 읽는 `agent-command-*.js`.
- 중립 진입점: `scripts/agent/guard.js`. 정규화 이벤트 `{"tool", "command", "cwd", "commit_refusal"}` 한 개를 stdin으로 받는다. exit 0은 허용, exit 2는 거부이고 이유는 stderr다. 읽을 수 없는 이벤트도 거부한다.
- 옮긴 규칙: `DEV-LOCK-TAMPER`, `LEAD-BRANCH-MOVE`, `RAW-GIT-PUSH`, `LEAD-PUSH-ONLY`, `DEPLOY-HUMAN-ONLY`, `GATE-HOLD`과 그 밖의 Bash 규칙 전부.
- 어댑터는 payload를 이벤트로 바꾸고, guard의 exit 2와 stderr를 자기 거부로 바꾼다. 규칙을 담지 않는다.
- `scripts/agent/adapters.test.js`가 고정된 명령마다 세 어댑터의 답(exit 코드와 stderr)이 `guard.js`의 답과 같은지 본다.

## 런타임 어댑터

| 런타임 | 어댑터 | 걸리는 곳 | 설정 |
|---|---|---|---|
| Claude Code | `.claude/hooks/bash-guard.sh` + `scripts/agent/claude-code.js` | `PreToolUse` Bash | `.claude/settings.json` (그대로 유지) |
| pi | `scripts/agent/pi.js` | `tool_call` 이벤트, `{ block: true, reason }` | `~/.pi/agent/settings.json`의 `extensions` |
| prime-agent | `scripts/agent/prime-agent.sh` + `scripts/agent/prime-agent.js` | 셸 명령 prefix (`bash()` 마다 같은 `bash -c` 안에서 명령보다 먼저 실행) | `~/.prime/agent/settings.json`의 `shellCommandPrefix` |

pi `~/.pi/agent/settings.json`에 더할 항목(클론 경로는 이 Mac 기준):

```
"extensions": ["/Users/jpark/parentodoos/scripts/agent/pi.js"]
```

- 저장소에 `.pi/` 폴더를 두지 않는다. 새 최상위 폴더는 오너 전용이고 트랙 핀(`scripts/verify/track.test.js`)이 막는다.
- 클론 밖(git common dir가 이 클론이 아님)에서는 아무것도 하지 않는다.

prime-agent `shellCommandPrefix` 값(클론 경로는 이 Mac 기준):

```
[ ! -x /Users/jpark/parentodoos/scripts/agent/prime-agent.sh ] || /Users/jpark/parentodoos/scripts/agent/prime-agent.sh "$BASH_EXECUTION_STRING" || exit 2 # parentodo-guard
```

- 줄 끝 `# parentodo-guard`는 표지다. `prime-agent.js`가 이 줄 다음부터 prime-agent의 완료 울타리(`}` 줄 뒤 `__prime_status=$?`) 전까지를 명령으로 잘라 판정한다.
- 클론 밖(git common dir가 이 클론이 아님)에서는 아무것도 하지 않는다. 그래서 전역 설정이어도 다른 저장소에는 영향이 없다.
- 클론의 dev/build 체크아웃에 파일이 없으면 `[ ! -x ]`로 건너뛴다.

## git 수준

- `scripts/build/git-hooks/reference-transaction`: 로컬 `refs/heads/dev/build`와 `refs/heads/main`의 이동을 랜딩 도구 밖에서 거부한다. `LEAD-BRANCH-MOVE`의 git 쪽 판이라 런타임과 무관하게 돈다.
- 통과: `PARENTODO_LANDING=1`(`scripts/verify/land-ff.sh`가 자기 `git merge --ff-only`에만 붙인다), 생성, 원격 동기화(`git pull --ff-only`, fetch refspec), 되돌리기(`git reset --keep HEAD^`), `git pack-refs`·`git gc`의 정리.
- 거부: 손으로 한 `git merge --ff-only <레인>`, `branch -f`, 앞으로 가는 `update-ref`, `reset --hard <레인>`, 랜딩 도구 밖의 삭제. 코드 이름은 에이전트 가드와 같은 `LEAD-BRANCH-MOVE`다.
- 판정 표와 git의 두 사정(old를 적지 않은 `update-ref`, `pack-refs`의 삭제 줄)은 `scripts/AGENTS.md`의 land-ff 항목과 훅 머리말에 있다. 테스트는 `scripts/build/reference-transaction.test.js`다.
- 로컬 `main`을 옮기는 스크립트는 아직 없다. 릴리즈 때 로컬 `main`을 옮기는 명령은 `PARENTODO_LANDING=1`을 붙인다.
- 기존 `pre-commit`, `commit-msg`, `pre-merge-commit`, `pre-push`, `post-merge`는 그대로다. 원격으로 가는 막음은 여전히 `pre-push`가 확실한 쪽이다.

## 스킬과 지시

- 스킬 원본은 `.agents/skills/`다. `scripts/agent/link-skills.sh <claude|pi|prime-agent|all> [--check]`가 각 런타임이 읽는 경로를 맞춘다.
- `claude`는 `.claude/skills/<name>` → `../../.agents/skills/<name>` 상대 링크를 맞춘다. 링크는 커밋되어 있다.
- pi는 작업 폴더에서 저장소 루트까지의 `.agents/skills`를 직접 읽고, prime-agent도 `.agents/skills`를 읽는다. 두 모드는 확인만 한다.
- `--check`는 아무것도 바꾸지 않고, 빠지거나 낡은 링크를 나열하며 exit 1로 끝난다.
- `AGENTS.md`가 중립 지시이고 `CLAUDE.md`는 그 심링크다.

## 리뷰어 신원

- 형태: `agent:claude:<세션 UUID>`, `agent:pi:<PI_SESSION_ID>`, `agent:prime-agent:<RLM_SESSION_ID>`, `agent:codex:<thread id>`, `human:<이름>`. 판정은 `scripts/review/lib/report-rules.sh`.
- pi는 bash 도구에 `PI_SESSION_ID`(UUID)를 주고 자식 프로세스에 `AI_AGENT=pi`, `PI_CODING_AGENT=true`를 둔다. 세션 안 서브에이전트가 없어, 다른 pi 세션은 자기 UUID를 가진다.
- prime-agent는 커널과 `bash()`에 `RLM_SESSION_ID`(UUIDv7)를 준다. `rlm.spawn`의 자식도 별도 세션이라 자기 `RLM_SESSION_ID`를 가진다. 자식의 핸들 id(`sub-<hex>`)는 세션이 아니므로 거부한다.
- 위 세 변수 중 하나라도 있으면 기록하는 쪽을 에이전트로 보아 `human:` 리뷰를 거부한다. 영수증의 `recordedBy`는 `pi/<id>`, `prime-agent/<id>`가 된다.
- 같은 부모가 낳은 prime-agent 자식이 부모의 작업을 리뷰하는 것은 세션 id로는 막지 못한다. 독립성은 리뷰 보고서와 리뷰가 지킨다.

## 한계

- 어느 어댑터든 에이전트가 끌 수 있다. prime-agent는 커널의 `os.environ`에서 prefix를 지우거나 Python `subprocess`로 셸을 돌리면 prefix를 거치지 않는다. pi는 `--no-extensions`로 띄우거나 설정에서 항목을 지우면 확장이 없다. 막음의 마지막 줄은 git 훅(`reference-transaction`, `pre-push`)과 리뷰다.
- prime-agent prefix는 커널의 현재 폴더에서 돈다. 커널이 클론 밖에 있으면서 명령 안에서 `cd <클론>`하면 판정하지 않는다.
- `reference-transaction` 훅은 새 tip이 `refs/remotes/origin/<브랜치>`이거나 그 조상이면 원격 동기화로 본다. 그래서 원격 추적 ref를 먼저 손으로 레인에 옮긴 뒤(`git update-ref refs/remotes/origin/dev/build <레인>`) 브랜치를 옮기면 훅은 통과시킨다. 새 tip이 origin에 있는 그 브랜치의 tip이어도 통과시키는데, 훅은 이것을 `git ls-remote origin`으로 묻는다. `git -c`·`GIT_CONFIG_COUNT`의 설정은 이 물음에 닿지 않지만, `git remote set-url origin`이나 저장소 설정의 `url.<x>.insteadOf`로 origin을 다른 저장소로 돌리면 그 저장소의 tip을 믿는다. 원격으로 가는 막음은 `pre-push`다.
- `git branch -m`·`-M`·`-c`·`-C`(이름 바꾸기·복사)의 대상 ref는 git이 트랜잭션 밖에서 쓴다. 그래서 `git branch -C <레인> main`이나 packed `main`에 대한 `git branch -M <레인> Main`은 훅이 돌지 않고 `main`을 옮긴다(git 2.54에서 확인). 에이전트 가드는 이 명령을 `LEAD-BRANCH-MOVE`로 막고, 원격으로 가는 것은 `pre-push`가 막는다.
- 훅은 ref 이름의 대소문자를 무시하고 `dev/build`·`main`으로 읽는다. APFS는 대소문자를 구분하지 않아 `refs/heads/Main`이 `main`의 파일이기 때문이다.
- pi는 `tool_call`의 `event.input`을 나중 확장이 고칠 수 있다. `scripts/agent/pi.js`보다 뒤에 로드된 확장이 bash 명령을 다시 쓰면 판정한 명령과 실행되는 명령이 다르다.
- `poteto-playbook-gate`의 "플레이북을 읽었는가" 상태는 Claude Code 훅만 안다. pi와 prime-agent의 이벤트에는 `commit_refusal`이 없고, 그 몫은 각 런타임의 브리프·스킬과 리뷰가 진다.
- `axiom-routing-gate`(Read/Write 라우팅)는 Claude Code 전용으로 남는다.
- 훅이 없으면 `DEV-LOCK-TAMPER`는 약해진다. SIGKILL은 어떤 훅도 막지 못한다.
