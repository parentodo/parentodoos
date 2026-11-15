# Issue tracker: GitHub

이 레포의 이슈와 스펙은 GitHub Issues(`parentodo/parentodoos`)에 둔다. 모든 작업은 `gh` CLI로 한다.

## 규칙

- **이슈 생성**: `gh issue create --title "..." --body "..."`. 여러 줄 본문은 heredoc을 쓴다.
- **이슈 읽기**: `gh issue view <number> --json number,title,body,labels,comments`.
- **이슈 목록**: `gh issue list --state open --json number,title,body,labels,comments --jq '[.[] | {number, title, body, labels: [.labels[].name], comments: [.comments[].body]}]'`에 `--label`, `--state` 필터를 붙인다.
- **부모 이슈의 하위 이슈로 만들기**: `gh issue create --parent <parent> ...` 또는 생성 후 `gh issue edit <parent> --add-sub-issue <child>` (`gh` 2.94+). 구버전 `gh`: `gh api --method POST repos/<owner>/<repo>/issues/<parent>/sub_issues -F sub_issue_id=<child-db-id>` (database id, 아래 **Blocking** 참고). sub-issue를 쓸 수 없으면 하위 이슈 본문 맨 위에 `Part of #<parent>`를 쓴다.
- **Blocking**: GitHub **native issue dependencies**가 기준이다(UI에 보이는 표현). `gh issue create --blocked-by <n>,<n> ...` 또는 `gh issue edit <child> --add-blocked-by <blocker>` (`gh` 2.94+)로 추가한다. 구버전 `gh`: `gh api --method POST repos/<owner>/<repo>/issues/<child>/dependencies/blocked_by -F issue_id=<blocker-db-id>`. `<blocker-db-id>`는 blocker의 숫자 **database id**다(`gh api repos/<owner>/<repo>/issues/<n> --jq .id`, `#number`나 `node_id`가 _아니다_). dependencies를 쓸 수 없으면 하위 이슈 본문 맨 위에 `Blocked by: #<n>, #<n>` 줄을 쓴다. 모든 blocker가 닫히면 unblocked다.
- **열린 blocker 수 세기**: `gh api repos/<owner>/<repo>/issues/<n> --jq .issue_dependencies_summary.blocked_by` (열린 blocker만 센다. 0이면 시작 가능). `gh issue view <n> --json blockedBy`는 닫힌 blocker도 포함하므로 `--jq '[.blockedBy.nodes[] | select(.state == "OPEN")] | length'`로 거른다.
- **댓글**: `gh issue comment <number> --body "..."`
- **라벨 추가/제거**: `gh issue edit <number> --add-label "..."` / `--remove-label "..."`
- **닫기**: 먼저 `gh issue comment <number> --body "..."`로 사유를 남기고 `gh issue close <number>`. 이미 닫힌 이슈에 `gh issue close --comment`를 쓰면 댓글이 버려지고도 exit 0이 나온다.

레포는 `git remote -v`에서 추론한다. 클론 안에서 실행하면 `gh`가 자동으로 처리한다.

이슈는 `parentodo/parentodoos`에만 등록한다. 세션에서 처음 `gh issue create`를 하기 전에 `gh repo view --json nameWithOwner`로 대상을 확인하고, `parentodo/parentodoos`가 아니면 사용자에게 확인한다.

## Pull requests as a triage surface

**PRs as a request surface: no.** _(외부 PR을 기능 요청으로 다루려면 `yes`로 바꾼다. `/triage`가 이 플래그를 읽는다.)_

`yes`이면 PR도 이슈와 같은 라벨·상태를 거치며 `gh pr` 명령을 쓴다:

- **PR 읽기**: `gh pr view <number>`, 이어서 `gh pr view <number> --comments` (TTY가 아니면 `--comments`는 본문 없이 댓글만 출력), diff는 `gh pr diff <number>`.
- **triage할 외부 PR 목록**: `gh api --paginate 'repos/{owner}/{repo}/pulls?state=open' --jq '.[] | select(.author_association | IN("OWNER","MEMBER","COLLABORATOR") | not) | {number, title, author: .user.login, author_association, labels: [.labels[].name]}'`.
- **댓글 / 라벨 / 닫기**: `gh pr comment`, `gh pr edit --add-label`/`--remove-label`, `gh pr close`.

GitHub은 이슈와 PR이 번호 공간을 공유하므로 `#42`는 둘 중 하나일 수 있다. `gh pr view 42`로 확인하고 실패하면 `gh issue view 42`를 쓴다.

## 스킬이 "publish to the issue tracker"라고 할 때

GitHub 이슈를 만든다.

## 스킬이 "fetch the relevant ticket"이라고 할 때

위 **이슈 읽기** 방식으로 읽는다.

## Wayfinding operations

`/wayfinder`가 사용한다. **map**은 하나의 이슈이고 **child** 이슈가 티켓이다.

- **Map**: `wayfinder:map` 라벨이 붙은 단일 이슈. 본문에 Notes / Decisions-so-far / Fog를 둔다. `gh issue create --label wayfinder:map`.
- **Child ticket**: map에 GitHub sub-issue로 연결된 이슈(**부모 이슈의 하위 이슈로 만들기** 참고). sub-issue를 쓸 수 없으면 map 본문 task list에 추가하고 child 본문 맨 위에 `Part of #<map>`을 쓴다. 라벨: `wayfinder:<type>` (`research`/`prototype`/`grilling`/`task`). claim하면 작업하는 개발자에게 assign한다.
- **Blocking**: 규칙의 **Blocking** 참고.
- **Frontier query**: map의 열린 child를 나열하고(`gh issue list --state open`, map의 sub-issue / task list로 범위 제한), 열린 blocker가 있거나(**열린 blocker 수 세기** 또는 `Blocked by` 줄의 열린 이슈) assignee가 있는 것을 뺀다. map 순서상 첫 번째가 선택된다.
- **Claim**: `gh issue edit <n> --add-assignee @me`. 세션의 첫 쓰기 작업이다.
- **Resolve**: `gh issue comment <n> --body "<answer>"`, 그다음 `gh issue close <n>`, 그다음 map의 Decisions-so-far에 요지와 링크를 덧붙인다.
