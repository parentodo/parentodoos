# 자율 오토파일럿과 머지 트레인 설계

상태: 폐기 (2026-12-04). 현행은 이슈 #146, [[policies/operations/autopilot-train]], `.agents/playbooks/parentodo-autopilot.md`다. 이 문서는 로컬 착지 모델의 역사 기록이다. 설계 기준은 m4/dev/build `76c4bdec4`였다.

## 결정 요약

- **이슈**=작업 단위, **레인**=리뷰 단위, **트레인**=랜딩 단위다. 리드는 `ready-for-agent` 이슈로 레인을 띄우고, 독립 리뷰 영수증이 있는 레인만 `integ/` 트레인에 `--no-ff`로 병합한다. 트레인은 결합 트리에서 한 번 게이트하고, 트레인 tip 독립 리뷰 영수증 하나를 받은 뒤 `dev/build`에 `--no-ff` 착지 머지 하나로 들어간다.
- 오너에게는 배포·자격증명·돈·프로덕션 데이터·파괴적 호출과 제품 결정(옵션/비용 포함)만 묻는다.

## A. 머지 트레인

### 수명주기

1. `git fetch origin` 뒤 `dev/build` tip `D0`에서 `integ/train-<YYYYMMDD>-<k>`와 전용 worktree를 만든다(`train.sh start`).
2. 리뷰가 끝난 레인 `A1..An`을 순서대로 `git merge --no-ff` 한다. 메시지에 `Issue: #<n>` trailer를 남기고, `pre-merge-commit`의 `verify-merge`·`verify-report`가 그 레인의 APPROVE 영수증을 확인한다. 충돌하면 `train.sh add`가 merge를 abort하고 그 레인에 트레인 tip을 머지해 충돌을 풀고 재게이트·재영수증 후 다시 add하라고 지시한다. 트레인은 손으로 충돌을 해결하지 않는다(첫 머지만 `merge_own_paths` 검사를 받고 나머지는 first-parent 재검사가 없으므로, 트레인 쪽 해결은 검증되지 않는다).
3. 배치가 닫히면(최대 K개 또는 마지막 병합 뒤 30분 조용) 트레인 worktree에서 gate session(`gate-hold.sh start`를 리드 세션의 백그라운드 작업으로, no nohup)을 열고 `run-merge-gate.sh --base D0 --session <label>`로 결합 트리를 **한 번** 게이트한다. 통과하면 `gate-hold.sh done <label>`로 세션을 즉시 끝내 M4를 놓는다(실패하면 세션을 유지해 수정·재게이트, 포기하면 abandon). 트레인 리뷰는 게이트 뒤에 오므로 세션을 리뷰까지 끌지 않는다.
4. tip `T`를 고정하고 독립 리뷰 세션에 `D0..T` 디프와 트레인 보고서를 보낸다. 리뷰어가 `record --range D0..T --report <리뷰 보고서> --evidence <트레인 보고서>`로 `RT`를 기록·export하고 리드가 import한다. docs/tests만인 트레인은 self 적격이면 리드가 `--self`로 `RT`를 기록한다.
5. `train.sh land`가 깨끗한 `dev/build` worktree에서 `D0`가 `T`의 조상이고 `git merge-tree --write-tree D0 T`가 `T2`인지(깨끗한 머지) 확인하고, `dev/build` tip이 `D0`와 다르면 exit 2로 멈춘다. `PARENTODO_LANDING=1 git merge --no-ff -m 'chore(train): land <id>' T`로 `L`을 만들고, `pre-merge-commit`이 `T2` 스탬프와 `RT`를 확인한다. 착지는 로컬 `dev/build`까지다.
6. 매니페스트의 이슈에 `L`·트레인·영수증·스탬프와 "로컬 착지, 원격 미push"를 댓글로 남기고 닫는다. 원격 push는 릴리스 단계(제품 결정 9)다.

### 왜 이 모양인가

- `checkPush`는 `dev/build` first-parent 줄의 착지 머지 `L` 하나만 본다. 트레인 내부 머지 `M1..Mn`은 `L`의 둘째 부모 쪽이라 그 줄에 없어, `T2`의 게이트 스탬프 하나로 충분하다.
- `merge-gate.js --staged`는 `first parent..L`을 `T2`에서 판정하고 트레인 스탬프를 찾는다. `check-review-receipts.sh D0..L`은 `L`을 `line`으로 보고 병합 부모 `T`의 `RT`를 찾으며, `verify-report`는 commit 시점에는 GITHEAD의 병합 부모 `T`의 `RT`를, 범위 검사에서는 `landed_lane_head(L)=T`로 `RT`의 보고서와 `Lane-Status`를 검사한다.
- 여러 트레인이 한 push에 쌓여도 first-parent에는 각 `L`이 있고 각자 스탬프·영수증을 가진다. 매니페스트 타일링이 필요 없다.
- 게이트·영수증·훅 판정 코드는 바뀌지 않는다. 비용은 트레인마다 독립 리뷰 `RT` 한 장이다. 이미 레인을 리뷰한 세션이 결합 디프를 한 번 더 보므로, 반복이 아니라 교차 레인 상호작용 리뷰다.
- first-parent는 "게이트된 트리의 연속"으로 남는다. fast-forward로 트레인 전체를 올리면 게이트되지 않은 중간 머지가 first-parent에 들어간다.

### 비교 (아키텍트 아레나)

- **(i) fast-forward + 매니페스트 `checkPush`/`land-ff`**: 트레인 리뷰는 없지만 동결된 `merge-gate.js`에 새 신뢰 입력과 빠른 길을 넣고, 중간 first-parent 트리가 게이트되지 않는다. 기각.
- **(ii) 선택: `--no-ff` 착지 + 트레인 tip 영수증**: 게이트·영수증·훅 무변경, first-parent 불변식 유지, 비용은 리뷰 한 장. 채택.
- **(iii) 머지마다 게이트**: 코드 0이지만 full 게이트 N회. 기각. octopus는 `review-receipt.sh`가 거부하고, 저장 매니페스트 JSON은 두 번째 상태라 기각.
- 교차 심사(opus, 5기준): 후보 1(이 모양) 22/25, 후보 2((i)) 18/25.

### 실패와 이분

게이트 실패는 행·로그로 경로를 귀속한다. 모호하면 `train.sh bisect`가 접두 브랜치 `integ/train-<id>-p<k>`를 접두 머지 `Mk`에서 만들어 같은 base로 게이트하고, 통과한 접두는 머지 SHA·보고서 출처를 보존한다. 지목된 레인은 한 번 재시도하고 두 번째 실패면 빼서 `ready-for-human`으로 둔다. 각각은 통과하지만 함께 실패하면 뒤 레인을 빼고 랜딩한다. 인프라로 보이는 실패는 같은 트리에서 한 번만 재실행하고, 같은 행이 다시 실패하면 block한다. 조용한 skip은 없다.

### 증거 사슬 (2레인)

| label | 역할 |
|---|---|
| `D0` | `dev/build` base |
| `A1`, `A2` | 레인 head. 영수증 `R1`(`D0..A1`), `R2`(`D0..A2`) |
| `M1`, `M2` | `merge --no-ff A1`, `merge --no-ff A2`. `R1`, `R2` 검증. `M2`=tip `T` |
| `T2` | `T`의 tree |
| `L` | `--no-ff` 착지 머지(부모 `D0`, `T`) |

- 결합 게이트: `refs/gates/full/<T2>` 주석 태그(`parentodo-gate-record 1` + `ref=`).
- `RT`: `<common>/parentodo-review-receipts/<T>.json`, `baseSha=D0`, `headSha=T`, `kind=independent`. 트레인 보고서 마지막 줄은 `Lane-Status: DONE-VERIFIED head=T executed=<N>`, N>0.
- `L`: `merge-gate.js --staged`가 `D0..L`/`T2`의 스탬프를, `verify-merge`가 `RT`를, `verify-report`가 `RT` 보고서를 확인한다.
- push 시: `checkPush`가 `L` 하나를 판정하고, `check-review-receipts.sh D0..L`이 `L`을 `line`으로 보고 `RT`를 찾으며, `lead_only`가 `L`·`--lead-dev-build`·로컬 `dev/build`를 묶는다.
- `post-merge`가 같은 범위를 재검사한다. 매니페스트는 저장하지 않고 `train.sh manifest`가 first-parent·`Issue:` trailer·영수증·`gatePassed`로 유도한다.

### 현재 하네스 조각과의 관계

- **변경 없음**: `merge-gate.js`, `gate-runner.js`, `run-merge-gate.sh`, `gate-stamp.js`, `risk-tier.js`, `diff-risk.js`, `land-ff.sh`, `pre-push`(check 74), `pre-merge-commit`, `post-merge`, `check-review-receipts.sh`, `review-receipt.sh`, `verify-report.sh`, `self-eligible.sh`, `merge-shape.sh`, `receipt-chain.sh`, `report-store.sh`, `push-std.sh`, `gate-hold.sh`, `flock-unit.sh`, `gate-running.sh`, `check-stamps.js`, `branch-policy.sh`. 이유는 `L`이 유일한 first-parent 착지이고 `RT`가 보통의 독립 영수증이라는 것뿐이다. 76c4의 `scripts/verify/lib/harness-suite.sh`·`checks-scripts` closure 변경은 스크립트 테스트 선택에만 닿고 트레인의 판정 조각이 아니다.
- **추가**: `scripts/verify/train.sh`(`start`/`add`/`gate`/`review`/`manifest`/`land`/`status`/`drop`/`bisect`), `scripts/verify/lib/train-manifest.js`, `scripts/autopilot/{autopilot.js,lib/backlog.js,lib/next.js}`, `.agents/skills/autopilot-lead/SKILL.md`+`.claude/skills` 링크, `scripts/verify/train.test.js`, `scripts/autopilot/autopilot.test.js`. 게이트 도구가 새 모듈을 require할 때만 `run-merge-gate.fixture.js`의 `SCRIPTS`·`untracked-module-shadow.test.js`의 `ENTRIES`에 넣는다(`train-manifest.js`는 `train.sh`만 require한다). 스킬은 `checks.d/70-skill-references.sh`·`71-skill-links.sh`의 핀을 따른다.
- **갱신**: `scripts/AGENTS.md`, `.agents/playbooks/parentodo-lane.md`(보고 형식의 `Issue: #<n>` 한 줄), `docs/policies/operations/{review-receipts,local-build-deploy,autopilot-train}.md`, `docs/agents/{issue-tracker,triage-labels}.md`. 게이트·영수증·훅 코드에 닿는 레인(`risk-tier.js`의 `gate` 행: `^scripts/|^\.githooks/|^functions/tools/`)은 `train.sh add`가 거부하고 단독 착지한다(`isHarness`는 이 범위를 다 덮지 않는다). `train.sh`는 raw push 없이 `push-std.sh`만 호출한다.
- 두 트랙 설계가 착지하면 혼합 트레인은 B→A 순서로 병합해 트랙별 게이트를 두 번 받는다.

### 릴리즈

랜딩은 릴리스가 아니다. 릴리스는 오너 지시가 있을 때만 `L`을 고정하고 그 커밋에 full gate를 다시 돌린 뒤 아티팩트 태그와 함께 `main`을 `PARENTODO_RELEASE=1`로 push한다(ADR 0004). push 전에 `git fetch origin`하고, 원격 `dev/build`가 앞서 있으면 그 tip 위에 트레인을 다시 만들고 재게이트한다(충돌 해결은 레인에서). 트레인 게이트가 full이고 트리가 그대로면 스탬프를 재사용할 수 있지만 릴리스 시점에 트리를 다시 확인한다. 오토파일럿은 랜딩에서 멈춘다.

## B. 오토파일럿 (리드 루프)

### 백로그와 선택

- 백로그는 `parentodo/parentodoos`의 GitHub Issues다. 이슈 본문에 `Area:`(work-areas.txt 이름), `Type:`, `Slug:`, `Acceptance:`가 있어야 하고, 없으면 클레임하지 않고 `ready-for-agent`를 떼고 `needs-info` 댓글을 남긴다.
- `gh issue list --state open --label ready-for-agent`에서 닫힌 이슈·열린 blocker·assignee·`agent:running`·claim marker가 있는 이슈를 뺀다. 순서는 제품 결정 2를 따르고, 머신 용량(`hc-capacity`)이 되는 첫 이슈를 잡는다.
- 클레임은 durable marker 댓글(`<!-- autopilot:claim issue=<n> lane=<l> machine=<m> retry=<k> -->`)을 먼저 남기고 `--add-label agent:running --add-assignee @me`를 한다. 재실행은 marker를 찾으면 no-op이고, 남의 `agent:running`이면 건너뛴다. 리드가 죽어 `agent:running`이 남으면 `AUTOPILOT_CLAIM_TTL`(기본 6시간) 뒤 새 커밋·열린 리뷰 요청이 없을 때 회수 댓글을 남기고 다시 잡는다. `work.sh start`가 실패하면(더러운 source, 잘못된 `Area:`) 실패를 댓글로 남기고 `ready-for-agent`를 떼어 `ready-for-human`/`needs-info`로 보낸다. GitHub에는 compare-and-swap이 없으므로 리드 한 명만 claim한다는 규율이 전제다.

### 머신과 디스패치

- 리드·트레인·착지는 M4에서 돈다. 게이트의 app 행이 xcodebuild를 쓰고, 게이트 세션과 push 락이 M4에 있다. M4의 빌드는 buildslot이 직렬화한다. iOS/앱 레인은 M4, 무거운 Node/TLC는 `opti-run`, 리뷰는 opti 세션이다.
- 게이트가 M4에서 도는 동안(`gate-running.sh` exit 0) M4의 xcodebuild, multi-file `node --test`, TLC, `npm ci`, push를 시작하지 않는다. opti 작업은 계속한다.
- 레인은 **리드+로컬 `poteto-agent`**가 기본이다. 레인 시작은 `scripts/work.sh start <area> <what> --type <type> --base D0`이고, 브랜치·worktree·보고서가 이미 있으면 재사용한다. 레인 보고 첫머리에 `Issue: #<n>`을 적는다(`.agents/playbooks/parentodo-lane.md`의 보고 형식에 한 줄 추가). 무거운 Node/TLC는 `opti-run`, iOS 빌드·게이트는 M4의 buildslot이 맡는다. 리뷰는 별도 세션(opti)이 `git bundle`(D0 포함)과 base·head를 받아 `record`로 독립 APPROVE를 기록·export하고 리드가 `import`한다(`--range`는 리드가 보낸 base..head를 그대로 쓰고, `--report <리뷰 보고서>`(reviewer id·head)와 `--evidence <트레인 보고서>`를 함께 넘긴다. `--author`는 리드 세션 id; 리뷰어 클론의 `scripts/review`가 리드의 D0와 같거나 dev/build가 없어야 한다(`TOOL-STALE`)). 서브에이전트 리뷰는 pre-review 공격으로만 쓴다. docs/tests self 적격 레인은 리드가 self 영수증을 기록한다. 리드는 이슈에 레인 head와 `APPROVE <reviewer> <range>`를 댓글한다.

### 상태 기계

```
issue: ready-for-agent ─claim─▶ running ─lane DONE-VERIFIED─▶ review
       review ─REQUEST_CHANGES─▶ retry(1) ─fail─▶ ready-for-human
       review ─APPROVE─▶ reviewed ─train add─▶ in-train ─gate+RT+land─▶ landed ─close─▶ closed
       any ─spec gap/2nd fail─▶ ready-for-human
train: collecting ─(K lanes or 30m quiet)─▶ gated ─▶ reviewed ─▶ landed ─(owner order)─▶ pushed
       gated ─fail─▶ bisecting ─(drop|retry 1)─▶ collecting;  dev/build moved ─▶ re-merge/re-gate
loop:  scan ─▶ claim ─▶ dispatch ─▶ monitor ─▶ review ─▶ train ─▶ land ─▶ close ─▶ scan
       escalation list ─▶ stop and ask owner;  blocked lane ─▶ ready-for-human + comment
```

### 재시도·차단·이어하기

- 리드는 10분마다 상태를 파생하고 다음 행동 하나를 실행한다. 배치 창(마지막 병합 뒤 30분 또는 K개)이 닫히면 게이트한다.
- 레인 실패(자기 게이트, REQUEST_CHANGES, 이분 지목)는 한 번 재시도한다. 새 서브에이전트에 원 이슈+이전 보고서+실패 로그를 준다. 두 번째 실패는 `ready-for-human`+실패 단계·로그·head 댓글, `agent:running`과 `ready-for-agent` 제거. 재시도 횟수는 claim marker의 `retry=N`으로 durable하게 남겨 리드가 재시작해도 1회를 넘기지 않는다.
- 재시작은 `agent:running` 이슈와 트레인 그래프를 스캔해 재조정한다(브랜치 없음→해제, DONE-VERIFIED→리뷰, 레인 영수증→add, tip 영수증→land, `dev/build` 포함→close(push 없음)). 진행 카운터를 저장하지 않는다.
- `train.sh land`는 `dev/build` tip이 `D0`와 다르면 exit 2. 착지 커밋 뒤 크래시해도 `dev/build`가 `T`를 포함하는지 보고 넘어간다.

### 에스컬레이션 (오너에게)

- 배포·릴리스(main, 태그, Firebase, App Store), 자격증명·시크릿·클라우드 인증, 돈·구매, 프로덕션 데이터 읽기/쓰기, 파괴적 호출(force-push, 히스토리 재작성, 브랜치/데이터 삭제, 다른 세션 worktree 삭제, 게이트/세션 kill).
- 권한·신뢰 프롬프트는 답하지 않고 멈춰 묻는다. 제품 결정은 멈추지 않고 옵션/비용과 함께 질문한다(다른 레인은 계속).

## 제품 결정 (질문·옵션·비용)

1. 이슈 본문 필드: (A) `Area`/`Type`/`Slug`/`Acceptance` 강제. 비용: 트리아지 1회. (B) 라벨에서 유도. 비용: 어휘 증가·오분류. (C) triage 댓글. 비용: 사람 손. 권장 A.
2. 선택 순서: (A) 오래된 것. 비용: 큰 이슈가 앞을 막음. (B) `size:small`. 비용: 오래된 이슈 굶음. (C) `priority:*` 우선, 동률이면 오래된 것. 비용: 라벨 관리. 권장 A(v1), 크기 라벨이 생기면 B.
3. `agent:running` 라벨: (A) 신설(+선택 `agent:blocked`). 비용: 라벨 어휘. (B) assignee+marker만. 비용: 가시성. (C) `ready-for-agent` 제거만. 비용: 진행/미시작 구분 불가. 권장 A.
4. 트레인 크기: (A) 3~5개. 비용: 실패 시 재게이트. (B) 1개. 비용: 게이트 N회. (C) 2시간 상자. 비용: 시계 의존. 권장 A.
5. 트레인 게이트 등급: (A) `risk-tier.js`가 결합 범위로. 비용: 합이 full이면 비쌈. (B) 항상 full. 비용: t0/t1 이점 상실. 권장 A, 릴리스는 별도 full.
6. 트레인 리뷰 공급(`RT` 필수, docs/tests만이면 self 가능): (A) opti 지정 세션이 레인+트레인 모두. 비용: 병목. (B) 트레인마다 새 세션. 비용: ferry. (C) 사람. 비용: 무인 깨짐. 권장 A, 없으면 `BLOCKED`.
7. 릴리스 gate 재사용: (A) full이고 트리가 같으면 스탬프 재사용. 비용: 트리 확인. (B) 항상 다시. 비용: 시간. 권장 B.
8. 교차 실패: (A) 원인 레인만 빼고 계속. 비용: 재게이트·재리뷰. (B) 트레인 전체 폐기. 비용: 재리뷰. (C) 앞부터 재시도. 권장 A.
9. 원격 `dev/build` push: (A) 트레인마다. 비용: 원격 계속 이동·ADR 0004와 혼동. (B) 로컬 착지만, push는 릴리스 때(ADR 0004 유지). 비용: 원격 낡음. (C) 오너 지시 때만. 비용: 개입. 권장 B.

## 레인 보고

- Playbook: figure-it-out + `.agents/playbooks/parentodo-lane.md`.
- 실행: `node --test scripts/verify/check-doc-line-cites.test.js` 35개 통과(76c4bdec4). `scripts/verify/run-checks.sh --staged`: 34개 통과, 11개는 staged 판정 대상 없음. 커밋 전 같은 명령을 다시 돌린다(훅 일시정지 기간).
- 커버: 문서 인용 파서·경로·모호성·EOF·드리프트·핀·정책·이력. 미커버: 제안한 `train.sh`/`autopilot.js`/트레인 랜딩 동작(코드 없음).
- Pre-review attack (fresh opus, read-only):
  - F1 세션이 트레인 리뷰까지 M4 락을 쥠 → 게이트 통과 즉시 `gate-hold.sh done`; land가 base를 재확인.
  - F2 트레인 충돌 해결이 검증되지 않음 → 충돌은 레인에서 풀고 재게이트·재영수증; 트레인에서 손으로 해결하지 않음.
  - F3 claim 뒤 dispatch 실패의 재클레임 루프 → `work.sh start` 실패를 댓글+`ready-for-human`/`needs-info`로 block.
  - F4 차단·needs-info 이슈가 다시 선택됨 → `ready-for-agent` 제거.
  - F5 재시도 1회의 durable 근거 없음 → claim marker `retry=N`.
  - F6 재개가 push할 수 있음 → 재개는 landed면 close만; push는 오너 지시.
  - F7 `isHarness`가 게이트·영수증 코드를 덮지 않음 → `risk-tier.js` gate 행(`scripts/**`, `.githooks/**`, `functions/tools/**`)을 `train.sh add`가 거부.
  - F8 RT 기록 전제(보고서·D0·TOOL-STALE) → `--report`+`--evidence`, bundle에 D0, 리뷰어 dev/build 조건 명시.
  - F9 산출물 경계(2쪽·커밋 경로·실제 head·base) → 커밋본은 `docs/plans/process/autopilot-merge-train-2026-12-03.md`, base 76c4bdec4, 아래 실제 head; pre-review는 중간 draft(157줄)를 봤다. 이 커밋본은 `formal-autopilot` 모델의 입력이라 내용을 바꾸지 않는다. 정책은 [[policies/operations/autopilot-train]]이고, 모델 재실행은 후속이다.
  - F10 `post-merge` checked-trees 단정 → 설계는 범위 재검사만 주장(조건부 기록은 주장하지 않음).
  - F11 `verify-report` 메커니즘 → commit 시 GITHEAD, 범위 검사 시 `landed_lane_head`.
  - F12 fixture 목록 과대 → 게이트 도구가 require할 때만 추가.
- 돌리지 않음: 빌드, 앱·functions 테스트, TLC, 에뮬레이터, 머지 게이트(오너 지시로 생략), deslop/no-comments(코드 없음). 배포 없음. 레인은 m4/dev/build `76c4bdec4`로 fast-forward했다(레인 커밋이 없어 merge가 필요 없었다).

Lane-Status: DONE-VERIFIED head=4eb6fd43954ee4d35e0573f9268d50b63bb2fa9e executed=35
