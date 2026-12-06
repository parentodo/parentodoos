# 오토파일럿 통합과 머지 정책

- 상태: 채택 (2026-12-04)
- 관련: 이슈 #146, `.agents/playbooks/parentodo-autopilot.md`, [[adr/0005-autopilot-integration-and-merge-actors]], [[policies/operations/review-receipts]], [[policies/operations/worktree-rules]]

## 목적

`ready-for-agent` 이슈와 팀원 PR을 같은 절차로 검증한다. 판정 카드를 PR과 이슈에 남기고, 오너 또는 그 PR을 쓴 디자이너가 `origin/dev/build`에 머지한다. 자동 머지 호출은 없다.

## 한 줄 모델

- `origin/dev/build`가 유일한 통합 줄이다.
- 로컬 `dev/build`는 `origin/dev/build`의 미러다.
- `main`은 릴리즈 포인터다([[adr/0004-branching-release]]).
- 직접 push는 릴리즈 때만, 오너 지시로 한다.
- 폴러는 imac의 프로세스 하나다. M4는 게이트 호스트다.

## 역할

| 역할 | 신원 | 호스트 | 하는 일 |
|---|---|---|---|
| 오너 | `maceopark` | M4 | 모든 PR 머지, 신뢰 경로, 릴리스, 배포 |
| 디자이너 | `enjay99` | 디자이너 Mac | 제품·UI PR 작성, 자기 PR 머지 |
| 리드 | 오너 토큰(로컬 프로세스 이름 `parentodo-autopilot`) | imac | 클레임, 검증, 게이트, 카드, 감사, 야간 |
| 독립 검증자 | `agent:<runtime>:<세션>` 또는 `human:<이름>` | opti·acer·andph·imac | 필수 테스트 실행, 각도 리뷰, 영수증 |
| 머저 | 오너 또는 디자이너 | GitHub | 카드와 사전 점검 뒤 머지 버튼 |

디자이너는 admin이다. 머지 권한은 이미 있다. 검증 세션은 작성자와 달라야 하고, Claude 서브에이전트 id는 거부된다.

## 판정 기준

이슈 #146의 기준 1부터 14가 정본이다. 요약은 이렇다.

1. 범위. 같은 저장소, base `dev/build`, draft·포크·`main` 아님. 머지 실행자는 오너 또는 그 PR의 디자이너 작성자.
2. 신뢰 경계. 신뢰 집합에 닿지 않는다.
3. 고정. base `D`, head `H`, PR ref.
4. 깨끗한 머지. `git merge-tree --write-tree D H`가 `T2`를 낸다.
5. 게이트. `T2`에서 돈다. 스탬프를 남긴다. skip 없음.
6. 독립 테스트. 작성자가 아닌 세션이 필수 테스트를 실행한다.
7. 독립 리뷰. 작성자가 아닌 세션이 APPROVE 영수증을 기록한다.
8. 실물 증명. 사용자에게 보이는 변경은 verify 스킬이나 시뮬레이터 드라이브 증거.
9. 정지 없음. `HOLD`, `owner-gate`, 게이트 금지 명령 없음.
10. 카드. `Card-Id`, `D`, `H`, `T2`, 스탬프, 테스트, 영수증, 각도, 실물 증명, follow-up, `Stale`.
11. 카드 만료. base가 움직이면 만료다.
12. 머지 뒤 감사. 상태, 트리, 조상.
13. 사전 점검. `preflight.sh`가 다시 계산하고, 머지를 호출하지 않는다.
14. 실행자 감사. 실행자와 preflight 댓글을 본다.

## 리뷰 층

리뷰의 양은 레인과 트레인 팁에서 다르다. 영수증 규칙의 세부는 [[policies/operations/review-receipts]]를 따르고, 어느 층이 필요한지는 이 절이 정본이다.

- 레인. 자기 적격(self-eligible) 경로만 바꾼 레인은 self 영수증으로 끝난다. 그 밖의 경로를 바꾼 레인은 독립 리뷰 한 번을 받는다. 어느 경로가 self 적격인지는 범위 base의 `risk-tier.js`가 정한다.
- 트레인 팁. 기본은 통합 범위의 독립 리뷰 한 번이다. 머지 커밋, 레인 사이의 인터페이스, 착지 신뢰 사슬을 판정하고, 레인 내용은 레인 영수증을 신뢰한다.
- 인터로게이트 패널. 트레인이 게이트, 등급(tier), base, 훅, 신뢰 경로 중 하나에 닿을 때만 돌린다.
- 1-2줄 문서 레인. 레인 close의 pre-review attack을 건너뛴다.

`train.sh review`는 팁 리뷰의 kind와 scope를 기록한다(`interrogate` 또는 `independent`, scope는 `integration`). 트레인이 게이트·등급·base·훅·신뢰 경로에 닿는데 기록된 리뷰 kind가 `interrogate`가 아니면 `train.sh review`는 exit 3으로 거부한다. 기록은 게이트 스탬프와 base, 앵커가 모두 준비된 뒤에만 남는다.

트레인은 배치 단위라 앱 레인과 하네스 트랙(B) 레인이 한 트레인에 같이 타고, `train.sh gate`는 트레인 범위가 닿는 트랙에 따라 앱 게이트, 하네스 게이트 또는 둘 다를 기존 두 트랙 판정(`risk-tier.js`, `merge-gate.js`)으로 고르며(둘 다는 MIXED 한 번의 실행이고 그 하네스 스탬프가 두 행 묶음을 덮는다), 게이트를 base의 도구로 판정하는 점은 단독 하네스 착지와 같다.

하네스 게이트는 M4, imac, opti에서 돌 수 있고 한 Mac에는 한 번에 하나만 돈다. `run-merge-gate.sh --push`로 스탬프를 origin에 보내면, 머지하는 M4가 `scripts/verify/fetch-gate-stamps.sh`로 받아 착지한다. 앱 게이트와 제품 행이 붙는 계획(제품 행이 있는 MIXED 트레인, unit 빌드 행이 붙는 하네스 계획)은 M4에서만 돈다. 제품 경로가 제품 행을 더하지 않는 MIXED 범위는 M4 밖에서도 돈다. `gate-runner.js`가 다른 Mac에서는 거절한다. acer는 Swift 도구(`run-checks --all`의 10·11·46번 검사)가 없고 스크립트 테스트 다수가 macOS 전용 도구를 쓰므로 뺀다.

MIXED 트레인에서는 다른 레인의 앱 코드에 돌 제품 행을 트리의 `merge-gate.js`, `diff-risk.js`, `gate-runner.js` 사본이 정하고, 어느 Mac이 M4인지는 `scripts/build/lib/m4-simulator.sh`와 `m4-simulator.js` 사본이 정하므로, 팁 리뷰는 이 게이트 파일의 변경을 일부러 살핀다.

## 신뢰 집합

base 커밋에서 읽는다.

`scripts/**`, `parentodo-ios/scripts/**`, `functions/tools/**`, `.claude/**`, `.agents/**`, 어느 깊이의 `AGENTS.md`·`CLAUDE.md`, 루트 `README.md`·`GLOSSARY.md`, `.github/**`, `docs/policies/**`, `docs/adr/**`, `docs/agents/**`, 모든 `package.json`과 lockfile, `parentodo-ios/project.yml`, `Makefile`, 새 최상위 소스 폴더, 새 target.

- `.githooks/**`는 목록에 없다. 그 디렉터리는 없다. 훅은 `scripts/build/git-hooks/**`이고 `scripts/**`에 든다.
- 리드는 남의 브랜치를 고치지 않는다. 섞인 PR은 `owner-gate`를 달고 작성자가 쪼갠다.
- `risk-tier.js`는 영수증 하한을 정하는 별도 도구다. 이 신뢰 집합은 머지 권한을 정한다. 둘이 다르면 머지 권한에서 이슈 #146이 이기고, 등급 불일치는 follow-up이다.

## 디자이너 머지

- `enjay99`는 자기 제품·UI PR을 머지한다.
- `scripts/autopilot/preflight.sh <n> --as enjay99`가 exit 0일 때만 머지 버튼을 누른다. 스크립트가 아직 없으면 이 경로는 꺼져 있다. `not built`로 보고하고 머지하지 않는다.
- 리드가 영수증을 export하고 디자이너 clone이 import한다. 게이트 스탬프는 `refs/gates`에서 fetch한다. 또는 preflight를 imac에서 돌리고 댓글을 남긴다.
- 카드가 MERGE-READY이고 신선해야 한다. 신뢰 경로가 없어야 한다.
- `parentodo-ios/Parentodo/Sources/**`의 새 Swift 파일은 허용된다. 폴더 소스라 `project.yml` 변경이 필요 없다.
- 새 target, 새 최상위 폴더, 신뢰 경로는 오너 전용이다.
- 트레인, `owner-gate`, 신뢰 경로 PR은 오너가 머지한다.

## 야간

- 리드는 imac의 launchd 틱(10분)과 하트비트 감시자로 돈다. M4는 게이트 호스트다. 리드는 하나다.
- 리뷰어는 opti, acer, andph에서 온다. 디스패치 전에 `hc-capacity`를 본다.
- 리뷰어가 없으면 카드는 `BLOCKED: independent review`다.
- 게이트는 Mac마다 한 번에 하나. 앱 게이트는 M4에서만 돈다. `gate-hold.sh`로 세션을 잡는다.
- base가 움직이면 새 `T2`에서 새 게이트를 돌린다. 이전 스탬프를 재사용하지 않는다.
- 아침 보고는 추적 이슈 한 댓글에 MERGE-READY, BLOCKED, 머지, 감사, `HOLD`, 오너 결정을 적는다.

## 강제력

무료 private 플랜은 GitHub branch protection과 rulesets가 없다. 기본은 가드, 사후 감사, `HOLD`다.

- 유료 Team을 켜면 `autopilot/verdict` 상태를 required check로 걸고, up-to-date와 force-push 차단을 켠다.
- required reviews는 켜지 않는다. 디자이너 self-approve가 막히고, 봇 승인은 금지다.
- 감사는 `origin/dev/build`의 모든 새 first-parent 커밋을 본다. 트리, 둘째 부모, 실행자, preflight 댓글. 불일치는 `AUDIT-MISMATCH`, `HOLD`, 보고. 되돌리지 않는다.

## 라벨과 작업 영역

- `agent:running`, `agent:blocked`, `owner-gate`, `merge-ready`, `HOLD`.
- `designer-ui`, `designer-product` in `scripts/dev/work-areas.txt`. 디자이너 레인도 `scripts/work.sh start designer-ui ...`를 쓴다.

## 정지와 실패

- `HOLD`는 새 클레임, 머지, 게이트, add, close, 카드 생성을 멈춘다. 레인은 현재 명령을 끝내고 `STOPPED head=<sha>`만 남긴다.
- 게이트 실패는 행과 로그를 남긴다. 인프라로 보이는 실패는 같은 트리에서 한 번만 재실행한다. 두 번째 실패는 block이다.
- 수정 라운드는 1회다.
- 카드 없는 머지, 만료 카드 머지, BLOCKED 머지는 사후 감사가 기록하고 오너에게 보고한다.

## 링크

- 이슈 #146
- `.agents/playbooks/parentodo-autopilot.md`
- [[adr/0005-autopilot-integration-and-merge-actors]]
- [[policies/operations/review-receipts]]
- [[policies/operations/worktree-rules]]
