# 리뷰 영수증 판정 규칙

명령과 순서 규칙은 `scripts/AGENTS.md`의 "리뷰 영수증" 항목에 있다. 이 문서는 `scripts/review/review-receipt.sh`, `scripts/review/lib/self-eligible.sh`, `scripts/review/check-review-receipts.sh`가 무엇을 어떻게 판정하는지 적는다. 테스트는 `scripts/review/review-receipt*.test.js`이다.

## 저장과 종류

- `review/review-receipt.sh`: 독립 리뷰 영수증 게이트. `record --range <base>..<head> --reviewer <id> --author <id> --verdict APPROVE|REQUEST_CHANGES --report <path> --evidence <lane report>`가 `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`을 쓰고, `verify [--base <sha>] [<rev>]`와 `verify-merge`가 APPROVE 영수증이 범위를 덮는지 확인한다. 테스트는 `scripts/review/review-receipt*.test.js` 8개 파일(공용 헬퍼는 `review-receipt.fixture.js`)이다. 테스트마다 실제 git 저장소를 만들어 느리므로, 실패 시 다시 돌리는 preflight 의 파일당 120초 제한을 한 파일이 넘지 않도록 관심사별로 나눠 둔다.

- **self 영수증** (`review/review-receipt.sh record --self`): 독립 리뷰 없이 레인 자신의 리뷰로 머지할 수 있는 예외다. `--reviewer` 는 레인 이름, `--report` 는 레인 보고서 경로이고 나머지 인자(`--range`, `--verdict`, `--evidence`, `--allow-non-head`)는 같다. 영수증 JSON 에 `"kind": "independent" | "self"` 가 들어가며 `kind` 가 없는 레거시 영수증은 independent 로 본다. self 영수증은 `<head>.self.json` 에 저장되어 독립 영수증(`<head>.json`)을 덮어쓰지 못하고, 영수증을 고를 때는 독립 영수증이 항상 먼저다. 같은 head 에 독립 REQUEST_CHANGES 가 있으면 self APPROVE 로 우회할 수 없다.

## self 적격 범위

- **적격 범위**: 머지로 실제 들어가는 범위의 모든 변경 경로가 허용 목록 안이어야 한다. 이미 만들어진 머지 커밋을 검사할 때(`verify <merge>`, 곧 `check-review-receipts.sh`)는 첫 부모`..`머지 커밋, 즉 머지가 dev/build 에 실제로 들인 변경을 본다. merge-base`..`병합되는 부모로 보면 레인 쪽 파일을 골라(`git checkout lane -- <file>`) dev/build 코드를 되돌리는 머지나, git 이 되돌림을 가리는 merge-base 를 고르는 criss-cross 머지를 놓친다. 머지가 아닌 커밋은 `--base`(없으면 영수증 base)`..<rev>` 를 본다. 훅(`verify-merge`)은 머지 중이면 먼저 merge-base(HEAD, 대상)`..`대상으로 레인 영수증을 확인하고, dev/build 쪽 머지면 이어서 인덱스로 만든 임시 머지 커밋(자체 내용 검사와 같은 커밋)을 `verify --base HEAD` 로 다시 검사해 HEAD`..`머지, 즉 커밋이 실제로 들일 변경으로 self 적격을 본다. 그래서 위 두 되돌림 머지는 `git merge` 든 `git merge --no-commit` 뒤의 `git commit` 이든 커밋 시점에 거부된다. 두 번째 검사는 거부만 더하며, 독립 영수증과 정직한 docs/테스트 self 머지는 그대로 통과한다. 옥토퍼스 머지는 범위 모드처럼 거부된다. `verify-report` 는 `verify-merge` 뒤에 돌며 merge-base(HEAD, 대상)`..`대상(머지 중이 아니면 영수증 base`..`대상)을 본다. 대상을 직접 이름 붙인 영수증이 없고, 대상이 dev/build 위에서 만든 부모 둘인 머지이며 자체 내용이 없으면(`verify` 가 병합 부모의 영수증으로 받아 주는 바로 그 경우), 병합 부모의 영수증과 보고서를 같은 규칙으로 검사한다(self 영수증은 첫 부모`..`머지로 판정). 그래서 레인이 dev/build 를 머지할 때 `--no-verify` 가 필요 없다. 허용 목록은 (1) 테스트 폴더 `parentodo-ios/ParentodoTests/**`, `parentodo-ios/ParentodoUITests/**`, `functions/test/**`, `scripts/**/*.test.js` (안의 파일은 모두 허용하되 이름이 `AGENTS.md`/`CLAUDE.md` 인 파일은 제외), (2) `docs/**` 다. `docs/**` 에서도 `docs/.obsidian/**`, `docs/agents/**`(CLAUDE.md 가 가리키는 에이전트 스킬 설정), 경로 세그먼트에 `skills/`, `hooks/`, `.claude/`, `.agents/` 가 든 파일, 어느 깊이의 `AGENTS.md`/`CLAUDE.md` 는 제외하며, 모드 160000(서브모듈 gitlink)이 old/new 어느 쪽에든 있으면 거부한다(`git diff --raw -z --no-renames`). 루트·하위 `AGENTS.md`, `CLAUDE.md`, `README.md`, `GLOSSARY.md`, `.agents/**`, `.claude/**`, 훅, 스킬은 정책·설정이라 독립 영수증이 필요하다. 그 밖의 경로(앱·서버 코드, 다른 스크립트, rules, `project.yml`, 설정, `.github`)가 하나라도 있거나 diff 가 비면 독립 영수증이 필요하다. 경로는 `-z` 로 읽으므로 한글 파일명이 되고, 코드 파일을 docs 로 옮기면 코드 경로 삭제로 보인다.

## 테스트 제거 검사

- **테스트 제거 검사**: 변경 경로에 테스트 경로가 있으면 `verify/check-split-equivalence.js <from> <to>` 도 통과해야 한다. 테스트 삭제·이름 변경은 거부된다. 이 검사보다 먼저, 테스트 경로 패턴에 맞는 파일 자체를 삭제하거나 이름을 바꾸면(`git mv` 포함, `--no-renames` 라 삭제+추가로 보인다) `test()` 제목이 없는 plain assert 파일이나 헬퍼라도 내용과 무관하게 독립 영수증이 필요하다(#96). 추가·수정은 그대로 적격이다. 비활성화도 삭제로 센다: 블록 주석(`/* */`, Swift 는 중첩 포함)과 Swift `#if false` 영역은 제거한 뒤 이름을 뽑고, JS 의 `test.skip`/`it.skip`/`*.todo`, 옵션 객체의 `skip`/`todo`, `describe.skip`/`suite.skip`/`*.todo` 호출 범위 안의 제목, Swift 의 `@Test(... .disabled ...)`(같은 줄의 `@Test func name()` 형태와 중첩 타입 안의 테스트 포함), `.disabled` 트레잇이 붙은 `@Suite` 안의 모든 테스트, 본문이 `throw XCTSkip(`/`try XCTSkipIf(true`/`try XCTSkipUnless(false` 로 시작하는 함수는 테스트로 세지 않는다. 이미 skip 인 테스트가 양쪽에 그대로 있으면 문제 없고, 제목 글자에 "skip" 이 들어간 테스트는 영향이 없다. 본문을 비우는 것, `@Test(.enabled(if: false))`, `#if false` 가 아닌 거짓 조건(`#if NEVER` 등), JS 의 `if (false) { test(...) }` 는 잡지 못한다(self 리뷰의 남은 위험으로 수용).

- `record --self` 는 적격하지 않은 범위를 기록 시점에 거부하며(파일을 쓰지 않는다), 오류 메시지에 문제 경로나 사라진 테스트가 나온다. `verify`/`verify-report` 도 같은 판정을 다시 한다. `verify-report` 는 self 영수증에도 보고서 존재·5줄 이상을 보고, `record --self` 와 같은 보고서 규칙(head SHA, 판정 줄, 레인 상태 줄)을 다시 본다. 테스트 개수는 요구하지 않는다(`--evidence` 가 있으면 파일 존재만 본다).
- **self 보고서**: self 영수증에는 보고서를 읽는 두 번째 사람이 없으므로, `--report` 의 레인 보고서가 유일한 증거다. 그래서 독립 APPROVE 보고서와 같은 판정 줄 규칙(아래 "보고서 내용")과, 독립 영수증의 `--evidence` 와 같은 레인 상태 줄 규칙(아래 "레인 상태 줄")을 모두 통과해야 한다. 곧 `Verdict: APPROVE` 줄과 `Status: DONE-VERIFIED` 줄이 있어야 한다. `Status: NOT DONE-VERIFIED` 인 보고서, 상태 줄이 없는 보고서, 문장 속에만 "approve" 가 있는 보고서는 `record --self` 가 기록하지 않고(`LANE-STATUS`, `REPORT-VERDICT`), 기록 뒤에 보고서를 바꾸면 `verify-report` 가 거부한다.

## Docs Bot 커밋

- **Docs Bot 절차**: Docs Bot 이 origin 에 직접 push 한 커밋(예: `docs/newsletter/`)은 영수증이 없으므로, pull 하는 쪽이 `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 로 self 영수증을 남긴 뒤 머지한다. 영수증 없이 통과시키지 않고, 봇 커밋 밑에 리뷰 안 된 코드 커밋이 있으면 범위에 코드가 들어가므로 거부된다. `fix/receipt-newsletter-exempt`(`ea99c70`, newsletter 전용 면제)는 이 규칙으로 대체되어 머지하지 않는다.
- **Docs Bot pull 보고서**: 이 self 영수증의 `--report` 도 self 보고서 규칙을 따른다. pull 하는 쪽은 봇 커밋의 diff 를 읽고 모든 파일이 `docs/**` 인지 확인한 뒤, 아래 형식으로 보고서를 쓴다(6줄이므로 `verify-report` 의 5줄 하한도 넘는다). `<...>` 를 실제 값으로 바꾸며, 마지막 두 줄은 그대로 쓴다. `scripts/review/review-receipt-range.test.js` 가 이 블록을 이 문서에서 그대로 읽어 기록·`verify-report`·범위 검사를 통과하는지, 상태 줄을 빼면 거부되는지 확인한다.

```
# Docs Bot pull: <bot head SHA>
Reviewed head: <bot head SHA>
Range: <merge-base SHA>..<bot head SHA>
Changed: <봇 커밋이 바꾼 docs 경로>
Verdict: APPROVE
Status: DONE-VERIFIED
```

## 훅

- `build/git-hooks/pre-merge-commit`: 리뷰 영수증 없이는 merge commit을 만들지 못하게 막는다. `scripts/install-git-hooks.sh`가 `core.hooksPath=scripts/build/git-hooks`를 설정하며 재실행해도 안전하다.
- `build/git-hooks/pre-commit`: 머지가 진행 중(`MERGE_HEAD` 존재, 브랜치 무관)이면 pre-merge-commit 과 같은 `verify-merge` + `verify-report` 를 돌리고 그 결과로 종료한다. 거부된 `git merge` 는 머지를 진행 중인 채로 두므로, 이 검사가 없으면 맨 `git commit` 으로 영수증 없이 끝낼 수 있었다. 머지가 아닐 때는 dev/build 에 `docs/` 밖 파일을 직접 커밋하는 것을 막는다.

## 머지 자체의 내용

- **머지 자체의 내용 규칙**: dev/build 쪽(HEAD 가 dev/build 의 조상이거나 dev/build ref 가 없음)에서 만든 머지는 자체 내용이 없어야 통과한다. 머지 커밋의 `git diff-tree -p --cc` 에서 부모 수 N 만큼의 `+` 또는 `-` 로 시작하는 줄, 바이너리, 훅이 없는 모드 변경이 자체 내용이다. 충돌 해결에서 양쪽 줄만 남기면 `+ `/` +` 줄만 나오므로 통과하고, 새 줄을 쓰면 거부된다. 커밋된 머지(`verify`, CI)는 이 경우 merged-parent 단축 경로가 적용되지 않고 오류가 자체 내용 경로와 "레인에 dev/build 를 머지해 해결하고 그 결과를 영수증으로 받으라" 는 안내를 낸다. 진행 중인 머지(`verify-merge`)는 `git write-tree` + `git commit-tree` 로 임시(dangling) 머지 커밋을 만들어 같은 검사를 한다. 레인이 dev/build 를 자기 쪽으로 머지하는 반대 방향은 그대로이며, 그 내용은 레인의 다음 영수증 범위에서 net diff 로 판단한다.

## 오류 사유

- 영수증 불일치 오류는 해당 rev 와 관련된 영수증만 사유로 든다: rev 를 덮는데 base 가 줄 밖이면 `wrong base`, rev 이전에서 끝나면 `does not cover`, 둘 다 아닌 다른 레인의 영수증은 무시하고 `no receipt for` 로 떨어진다. 보고 순서는 verdict, self, 자체 내용, base, cover, none 이다.

## 훅 없이 검증 (CI, --no-verify)

- `review/check-review-receipts.sh <base>..<head>`: 훅을 쓸 수 없는 CI/`--no-verify` 경로에서 같은 검증을 수행한다. 리뷰 영수증을 다른 체크아웃에서 가져올 때는 `PARENTODO_REVIEW_RECEIPTS_DIR`을 쓴다. 범위 끝만 보지 않고 범위의 first-parent 커밋(`git rev-list --first-parent <base>..<head>`)을 오래된 것부터 하나씩 각자의 첫 부모를 `--base` 로 `verify` 하므로, 범위 안의 모든 착지를 검사한다. 머지와 코드 착지에는 영수증이 있어야 한다. 실패한 커밋은 첫 번째만이 아니라 모두 보고한다. 머지 아래의 레인 커밋은 그 머지의 영수증이 덮으므로 따로 보지 않는다. 영수증은 머지와 origin 에서 pull 한 Docs Bot 커밋에만 요구한다는 서면 규칙(CLAUDE.md)을 그대로 따른다. 그래서 dev/build 에 직접 올린 커밋(부모 하나) 중 부모`..`커밋이 self 적격(허용 목록 안, 테스트 삭제·이름 변경·비활성화 없음, `AGENTS.md`/`CLAUDE.md`·`.claude`/`.agents`·훅·스킬·gitlink 없음)이고 Docs Bot 커밋이 아니면 영수증 없이 통과한다(`review-receipt.sh direct-exempt <rev>`). pre-commit 이 허용하는 직접 docs 커밋과 같은 범위다. Docs Bot 커밋(작성자 이름에 `Docs Bot` 이 들어가거나 이메일이 `bot@parentodo.local`)은 위 Docs Bot 절차대로 self 영수증(`record --self --allow-non-head --range <부모>..<봇 커밋>`)이 있어야 하고, 코드가 든 직접 커밋은 영수증이 있어야 한다. 면제되지 않은 직접 커밋은 오류에 면제되지 않은 사유도 함께 나온다. 빈 범위는 통과한다. `verify` 는 rev 를 덮을 수 있는 영수증(head 가 rev 의 병합 부모를 포함하고 base 가 rev 의 이력 안에 있는 것)만 먼저 시도하고, 그것으로 안 될 때만 전체 영수증을 다시 훑어 정확한 사유를 낸다. 영수증 중 하나라도 비었거나 읽을 수 없거나 baseSha/headSha 가 없거나 닫히지 않은 문자열이 있으면 빠른 경로는 후보를 내지 않고 전체 검사가 판정한다(전체 검사는 그런 영수증을 malformed 로 거부하므로, 빠른 경로가 그것을 건너뛰어 통과시키면 안 된다). Termux(SD 카드)에서 모든 착지가 영수증으로 덮인 착지 200개·영수증 200개 범위가 약 65초다. 덮이지 않은 착지가 있는 경우(착지마다 전체 영수증을 다시 훑는다)는 여기서 측정하지 않았다.

## 레인 보고서 증거

- `review/review-receipt.sh record --evidence <lane report>`: 영수증에 레인 보고서 경로(`laneReportPath`)를 함께 저장한다. `verify-report` 는 리뷰 보고서에 APPROVE 가 있는지 보는 데 더해, `laneReportPath` 가 있으면 그 보고서의 상태 줄과 `Executed N>0` 까지 확인한다(필드가 없는 레거시 영수증은 경고만). 독립 APPROVE 의 `record` 도 `--evidence` 로 받은 레인 보고서를 같은 규칙으로 검사한다.
- **레인 상태 줄**: 상태 줄은 상태 이름표 뒤에 값이 오는 줄이다. 이름표는 `Status`·`상태` 이고, 앞에 낱말 세 개까지(`Lane status`, `레인 상태`, `Final status`, `Round 2 status`, `최종 상태`)와 `Lane-status` 처럼 하이픈으로 붙은 낱말, 뒤에 괄호 메모(`Status (lane)`)가 올 수 있으며, 그 뒤에 `:`, `—`, `–`, `|`, ` - ` 가 온다. `Status NOT DONE-VERIFIED` 처럼 구분 기호 없이 NOT 이 이어지는 줄도 상태 줄이다. 다만 앞의 낱말이 이름표를 뒤집을 수 있으므로(`Previous status:`), 통과에는 기본 꼴만 쓴다: `Status`·`상태`(앞에 `Lane`·`레인`, 뒤에 괄호 메모가 올 수 있다) 뒤에 `:`, `—`, `–`, `|` 가 오는 줄. 앞에 낱말이 붙은 꼴, ` - `, NOT 이 바로 이어지는 꼴은 거부에만 쓴다. Markdown 표시(`#`, `>`, `*`, `_`, `-`, `|`, 백틱)와 목록 번호(`1.`)를 빼고 값이 `DONE-VERIFIED` 이면 그 줄은 완료를 말한다. 통과하는 예: `Status: DONE-VERIFIED`, `> 상태: DONE-VERIFIED`, `1. Status: DONE-VERIFIED`, 표 행 `| Status | DONE-VERIFIED |`. 단어 안에 표시를 끼운 것(`D*ONE-VERIFIE*D`)은 아니다. 이름표 붙은 줄은 `DONE-VERIFIED` 뒤에 `. ` 과 정해진 메모 하나만 이어 쓸 수 있다: `Head <sha>`·`헤드 <sha>`(7~40자), `Executed N tests`(N≥1), 날짜 `YYYY-MM-DD`. 예: `Status: DONE-VERIFIED. Head 522cd415.`. 그 밖의 메모(`UI 테스트는 실행 안 함.`, `20 errors.`, `213 tests, 28 checks.`)는 거부된다. 자유 메모는 어느 언어로든 단어를 뒤집을 수 있어 낱말 목록으로 막을 수 없기 때문이다. 다른 메모는 자기 줄에 따로 쓴다.
  - **마지막 차례**: 보고서는 차례(round)마다 아래에 덧붙인다. 레인의 상태는 마지막 차례, 곧 둘러싼 블록 밖의 마지막 `# Round N`·`## Round N` 제목 아래 부분이다(`### Round 2 acceptance`, `## Round 2b` 는 차례 제목이 아니다). 차례 제목이 없는 보고서는 전체가 한 차례다. 그 부분의 상태 줄은 **모두** 완료를 말해야 하고, 들여 쓰지 않은 상태 줄 하나는 있어야 한다. 이름표 없는 `## DONE-VERIFIED`·`**DONE-VERIFIED**` 줄은 상태 줄이 하나도 없는 차례에서만 통과에 쓴다. 지난 차례의 상태 줄과 첫 차례 제목 위의 글(인계 요약 등)은 기록이므로 보지 않는다. 첫 차례가 실패한 것은 정직한 보고서의 평범한 이력이다. 차례 제목만 새 부분을 연다: `## Q-11` 같은 다른 제목은 앞 부분에 이어진다. 그래서 차례 제목 없이 덧붙인 `## Q-11` 아래의 `Status: DONE-VERIFIED` 는 보고서 위쪽의 `Status: NOT DONE-VERIFIED` 를 덮지 못하고, `## Round 2: BLOCKED`, `**BLOCKED**`, 문장으로만 막혔다고 쓴 마지막 차례는 상태 줄이 없으므로 거부된다. 앞 차례만 완료를 말하고 마지막 차례에 상태 줄이 없어도 거부된다. 감수한 위험: 저자가 거짓 `## Round N` 제목과 완료 상태를 덧붙이면 이 규칙은 통과한다. 그것은 보고서 자체의 거짓말이고, 잡는 것은 독립 리뷰다.
  - **첫 차례 제목 위**: 차례 제목이 있는 보고서에서 첫 차례 제목 위(보고서 머리의 요약, 인계 메모)는 보지 않는다. 머리에 `Status: NOT DONE.` 이 남은 채 차례를 덧붙인 보고서(실제 decided-uncovered 레인 보고서)도 마지막 차례가 완료면 통과한다. 차례 제목이 없는 보고서는 전체가 한 부분이므로 머리의 `Status: NOT DONE-VERIFIED` 가 그대로 거부한다.
  - 거부되는 그 밖의 예: `Status: NOT DONE-VERIFIED — not pushed`, `Status - NOT DONE-VERIFIED`, `최종 상태: 미완료`, `NOT DONE-VERIFIED. ...`, `DONE-VERIFIED?`, 마침표 없이 이어 쓴 `DONE-VERIFIED Head ...`, 이름표 없는 `DONE-VERIFIED. ...`. 상태가 아닌 줄이 이름표로 시작하면(`CI status: green`) 이름표로 시작하지 않게 고쳐 쓴다.
  - 백틱 세 개나 `~~~` 로 둘러싼 블록, 그리고 목록 항목이 아니면서 공백 네 칸이나 탭으로 들여 쓴 줄은 예시나 코드일 수 있으므로 통과에는 쓰지 않지만, 다른 값을 말하면 거부한다(판정 줄도 같다). 닫히지 않은 블록은 그 뒤의 모든 줄을 가리므로, 블록을 연 줄에서 거부한다. 줄 끝 CR 과 파일 첫머리 BOM 은 무시한다. 파일을 읽을 수 없으면 거부한다.

## 순서 규칙의 배경

- **영수증 순서 규칙**: 영수증의 base 는 그 레인 head 의 **조상**이어야 검증을 통과한다. 그러므로 `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD` 순서를 지킨다. 병합 전에 기록하면 형식은 맞지만 존재하지 않는 diff 범위를 주장해 훅이 거부한다(2026-11-12 `birth` 레인에서 실제 발생). dev/build 가 여러 번 움직이는 병렬 라운드에서 이 순서를 어기기 쉽다.

## 영수증 강화 규칙 (2026-11-21)

- **리뷰어 신원**: 독립 영수증의 `--reviewer` 와 `--author` 는 `agent:<runtime>:<세션·에이전트 id>` 또는 `human:<이름>` 형식이어야 한다. 자유 문자열은 거부되고, 둘이 같으면 거부된다. 에이전트 환경 변수(`AI_AGENT`, `CLAUDE_CODE_SESSION_ID`, `CODEX_THREAD_ID` 등)가 있는 세션은 `human:` 리뷰를 기록할 수 없다. 영수증에는 `author` 와 기록한 세션(`recordedBy`)이 남는다. 이 규칙은 위조를 불가능하게 만들지 못한다. 위조하려면 형식에 맞는 거짓 id 를 보고서와 영수증 양쪽에 적어야 하므로 흔적이 남게 할 뿐이다.
- **보고서 내용**: 리뷰 보고서(self 는 레인 보고서)에 head SHA(앞 7자 이상)가 있어야 하고, 독립 보고서에는 리뷰어 id 가 있어야 한다. APPROVE 보고서(독립 리뷰 보고서와 self 보고서)에는 승인하는 판정 줄이 있어야 하고, 판정 줄(`Verdict`, `판정` 이름표 앞에 낱말 세 개까지 올 수 있다: `Final verdict:`, `Overall verdict:`. 뒤에 괄호 메모와 `:`, `—`, `–`, `|`, ` - ` 가 온다: `Verdict (round 1):`, `| Verdict | ... |`. 그리고 `Recommendation:`. 대소문자 무관)은 둘러싼 블록 안이든 밖이든 모두 승인해야 하고, 둘러싼 블록 안이나 들여 쓴 줄의 승인은 세지 않는다. 승인은 대문자 `APPROVE`·`APPROVED` 하나뿐이고 뒤에 메모를 쓸 수 없다. 메모가 승인을 조건부로 만들 수 있기 때문이다(`APPROVE (once B1 is fixed)`, `APPROVE - pending ...`, `APPROVE — no blockers` 도 거부). 앞에 낱말이 붙은 `Decision:`·`Recommendation:` 줄(`Final recommendation:`)은 판정 줄은 아니지만 `REQUEST_CHANGES` 를 말하면 거부된다. 닫히지 않은 둘러싼 블록도 거부된다. 앞에 낱말이 붙거나 이름표에 괄호 메모가 있는 꼴(`Final verdict:`, `Draft verdict:`, `Verdict (not final):`)과 `:` 밖의 구분 기호는 거부에만 쓰고 승인으로 세지 않는다. 승인으로 세는 이름표는 `Verdict:`, `Recommendation:`, `판정:` 뿐이다. 통과하는 예: `Verdict: APPROVE`, `- recommendation: **APPROVE**`, `판정: **APPROVE**`. 하나라도 승인하지 않거나 승인하는 줄이 없으면 `REPORT-VERDICT` 로 거부된다. 거부되는 예: `Verdict: NOT APPROVED`, `Verdict: REQUEST_CHANGES, would APPROVE ...`, `Verdict: APPROVE-pending ...`, `Verdict: approve? No.`, `Verdict: APPROVED WITH CHANGES REQUESTED`, `Verdict: REQUEST_CHANGES` 와 `Verdict: APPROVE` 가 함께 있는 보고서, `Verdict: REQUEST_CHANGES` 아래 지적 항목의 `- recommendation: approve once ...`, 코드 블록 안의 템플릿 `Verdict: APPROVE` 만 있는 보고서, 문장 속 "approve". 지적 하나에 대한 조언은 판정 이름표 없이 쓰고, 여러 차례 리뷰한 보고서는 차례마다 새 파일에 쓴다. APPROVE 보고서에 `(filled)` 같은 템플릿 판정 줄이 남았거나 "Unproven" 목록에 항목이 있으면 거부된다(`Unproven: none`, `없음` 은 빈 목록이다). "Unproven" 은 리뷰가 기대지만 증명하지 못한 주장이고, 이 변경 밖이거나 신뢰에 필요 없는 항목은 글머리표가 아닌 `Out of scope:` 줄 아래 목록에 `- <항목> — <이유>` 한 줄로 적는다(`- Out of scope: ...` 처럼 글머리표로 쓰면 목록이 열리지 않는다). 이유가 있는 Out of scope 항목은 APPROVE 를 막지 않고, 이유가 없으면 `REPORT-OUT-OF-SCOPE` 로 거부된다. "Unproven" 줄이 없는 보고서는 지금처럼 빈 목록으로 본다.
- **레인 보고서**: 독립 APPROVE 는 `--evidence <lane report>` 가 필수다. 없으면 `record` 와 `verify-report` 가 거부한다.
- **깨끗한 worktree**: `record` 는 미커밋·untracked 파일이 있으면 거부한다(`--allow-non-head` 는 다른 head 를 기록하므로 제외).
- **이전 영수증**: `record` 는 늘 `"format": "2"` 를 쓰고, 그런 영수증은 모든 규칙을 따른다. `"format"` 필드가 없는 영수증은 이 규칙이 생기기 전에 이미 있던 영수증만 센다. 그 목록은 `scripts/review/grandfathered-receipts.txt` 에 영수증 파일 이름(`<head>` 또는 `<head>.self`)과 파일의 sha256 으로 고정되어 있고, 닫힌 목록이라 늘리지 않는다. 목록에 없거나 내용이 바뀌어 digest 가 다른, 필드 없는 영수증(옛 도구의 `record` 가 쓴 것이든 손으로 쓴 것이든)과, 필드가 `"2"` 가 아닌 영수증(`""` 포함)은 `RECEIPT-FORMAT` 으로 거부된다. 고치는 법: 레인에 dev/build 를 머지해 지금의 `scripts/review` 를 받은 뒤 `record` 를 다시 돌린다. 목록에 있는 영수증은 기록될 때의 규칙으로 `verify-report` 를 통과한다.
  - 목록에 있고 head 가 `scripts/review/lib/report-rules.sh` 의 `HARDENED_SINCE`(`62706b85`)의 조상인 영수증: 리뷰어·보고서 규칙, 판정 줄 규칙, 레인 상태 줄 규칙을 보지 않고, 리뷰 보고서에 "approve" 가 있는지와 레인 보고서에 `DONE-VERIFIED` 가 있는지만 본다.
  - 목록에 있는 그 밖의 영수증: 리뷰어 신원 규칙과 보고서 규칙(head SHA, 리뷰어 id, 템플릿 판정, Unproven, Out of scope)은 그대로 보고, 판정 줄 규칙과 레인 상태 줄 규칙 대신 "approve" 와 `DONE-VERIFIED` 검색만 한다.
  - `"format": "2"` 영수증: 모든 규칙을 따른다. head 가 `HARDENED_SINCE` 이전이어도 같다.
  - 어느 단계든 `Executed N` 검사는 그대로다.
- **범위 출력**: `review-receipt.sh range [<base>]` 가 `<merge-base>..<HEAD>` 를 고정 SHA 로 출력한다.
- **pre-push**: 원격 `dev/build`·`main`·`prod/build` 로 가는 push 는 `check-review-receipts.sh <원격 sha>..<push sha>` 를 통과해야 한다. `main`·`prod/build` 는 이미 원격 `dev/build` 에 있는 커밋도 받는다(그 커밋은 dev/build 로 갈 때 이 검사를 통과했고, 두 브랜치의 예전 history 에는 영수증이 없다). fast-forward 머지는 pre-merge-commit 을 거치지 않으므로 이 훅이 잡는다. 삭제와 history 재작성은 거부된다. `post-merge` 는 보호 브랜치에 방금 들어온 범위를 같은 방법으로 검사해 되돌리는 명령을 출력한다(git 이 종료 코드를 무시하므로 막지는 못한다).
- **직접 커밋**: `pre-commit` 은 메인 체크아웃과 보호 브랜치에서 `direct-exempt --staged` 로 판정한다. `check-review-receipts.sh` 의 직접 커밋 면제와 같은 규칙이므로 `docs/agents/**` 같은 경로는 커밋 시점에 거부된다.
