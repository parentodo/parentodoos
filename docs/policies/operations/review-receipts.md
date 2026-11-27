# 리뷰 영수증 판정 규칙

명령과 순서 규칙은 `scripts/AGENTS.md`의 "리뷰 영수증" 항목에 있다. 이 문서는 `scripts/review/review-receipt.sh`, `scripts/review/lib/self-eligible.sh`, `scripts/review/check-review-receipts.sh`가 무엇을 어떻게 판정하는지 적는다. 테스트는 `scripts/review/review-receipt*.test.js`이다.

## 저장과 종류

- `review/review-receipt.sh`: 독립 리뷰 영수증 게이트. `record --range <base>..<head> --reviewer <id> --author <id> --verdict APPROVE|REQUEST_CHANGES --report <path> --evidence <lane report>`가 `<git-common-dir>/parentodo-review-receipts/<head-sha>.json`을 쓰고, `verify [--base <sha>] [<rev>]`와 `verify-merge`가 APPROVE 영수증이 범위를 덮는지 확인한다. 테스트는 `scripts/review/review-receipt*.test.js` 11개 파일(공용 헬퍼는 `review-receipt.fixture.js`)이다. 테스트마다 실제 git 저장소를 만들어 느리므로, 실패 시 다시 돌리는 preflight 의 파일당 120초 제한을 한 파일이 넘지 않도록 관심사별로 나눠 둔다.

- **self 영수증** (`review/review-receipt.sh record --self`): 독립 리뷰 없이 레인 자신의 리뷰로 머지할 수 있는 예외다. `--reviewer` 는 레인 이름, `--report` 는 레인 보고서 경로이고 나머지 인자(`--range`, `--verdict`, `--evidence`, `--allow-non-head`)는 같다. 영수증 JSON 에 `"kind": "independent" | "self"` 가 들어가며 `kind` 가 없는 레거시 영수증은 independent 로 본다. self 영수증은 `<head>.self.json` 에 저장되어 독립 영수증(`<head>.json`)을 덮어쓰지 못하고, 영수증을 고를 때는 독립 영수증이 항상 먼저다. 같은 head 에 독립 REQUEST_CHANGES 가 있으면 self APPROVE 로 우회할 수 없다.

## self 적격 범위

- **적격 범위**: 머지로 실제 들어가는 범위의 모든 변경 경로가 허용 목록 안이어야 한다. 이미 만들어진 머지 커밋을 검사할 때(`verify <merge>`, 곧 `check-review-receipts.sh`)는 첫 부모`..`머지 커밋, 즉 머지가 dev/build 에 실제로 들인 변경을 본다. merge-base`..`병합되는 부모로 보면 레인 쪽 파일을 골라(`git checkout lane -- <file>`) dev/build 코드를 되돌리는 머지나, git 이 되돌림을 가리는 merge-base 를 고르는 criss-cross 머지를 놓친다. 머지가 아닌 커밋은 `--base`(없으면 영수증 base)`..<rev>` 를 본다. 훅(`verify-merge`)은 머지 중이면 먼저 merge-base(HEAD, 대상)`..`대상으로 레인 영수증을 확인하고, dev/build 쪽 머지면 이어서 인덱스로 만든 임시 머지 커밋(자체 내용 검사와 같은 커밋)을 `verify --base HEAD` 로 다시 검사해 HEAD`..`머지, 즉 커밋이 실제로 들일 변경으로 self 적격을 본다. 그래서 위 두 되돌림 머지는 `git merge` 든 `git merge --no-commit` 뒤의 `git commit` 이든 커밋 시점에 거부된다. 두 번째 검사는 거부만 더하며, 독립 영수증과 정직한 docs/테스트 self 머지는 그대로 통과한다. 옥토퍼스 머지는 범위 모드처럼 거부된다. `verify-report` 는 `verify-merge` 뒤에 돌며 merge-base(HEAD, 대상)`..`대상(머지 중이 아니면 영수증 base`..`대상)을 본다. 대상을 직접 이름 붙인 영수증이 없고, 대상이 dev/build 위에서 만든 부모 둘인 머지이며 자체 내용이 없으면(`verify` 가 병합 부모의 영수증으로 받아 주는 바로 그 경우), 병합 부모의 영수증과 보고서를 같은 규칙으로 검사한다(self 영수증은 첫 부모`..`머지로 판정). 그래서 레인이 dev/build 를 머지할 때 `--no-verify` 가 필요 없다. 허용 목록은 (1) 테스트 폴더 `parentodo-ios/ParentodoTests/**`, `parentodo-ios/ParentodoUITests/**`, `functions/test/**`, `scripts/**/*.test.js` (안의 파일은 모두 허용하되 이름이 `AGENTS.md`/`CLAUDE.md` 인 파일은 제외), (2) `docs/**` 다. `docs/**` 에서도 `docs/.obsidian/**`, `docs/agents/**`(CLAUDE.md 가 가리키는 에이전트 스킬 설정), 경로 세그먼트에 `skills/`, `hooks/`, `.claude/`, `.agents/` 가 든 파일, 어느 깊이의 `AGENTS.md`/`CLAUDE.md` 는 제외하며, 모드 160000(서브모듈 gitlink)이 old/new 어느 쪽에든 있으면 거부한다(`git diff --raw -z --no-renames`). 루트·하위 `AGENTS.md`, `CLAUDE.md`, `README.md`, `GLOSSARY.md`, `.agents/**`, `.claude/**`, 훅, 스킬은 정책·설정이라 독립 영수증이 필요하다. 그 밖의 경로(앱·서버 코드, 다른 스크립트, rules, `project.yml`, 설정, `.github`)가 하나라도 있거나 diff 가 비면 독립 영수증이 필요하다. 경로는 `-z` 로 읽으므로 한글 파일명이 되고, 코드 파일을 docs 로 옮기면 코드 경로 삭제로 보인다.

## 테스트 제거 검사

- **테스트 제거 검사**: 변경 경로에 테스트 경로가 있으면 `verify/check-split-equivalence.js --self <from> <to>` 도 통과해야 한다. 테스트 삭제·이름 변경은 거부된다. 이름은 개수로 세므로 두 파일에 있던 같은 이름의 한 사본을 지워도 거부된다. 기능 제거 항목(`removed: true`)을 쓰는 범위는 `--self` 가 거부하므로 항상 독립 영수증이 필요하다. 이름 변경·기능 제거 항목은 자기 `commit`(16진 sha)이 그 범위 안에서 그 테스트를 줄인 커밋일 때만 면제하며, 이전 범위에서 착지한 항목은 기록일 뿐 아무것도 면제하지 않는다. 이 검사보다 먼저, 테스트 경로 패턴에 맞는 파일 자체를 삭제하거나 이름을 바꾸면(`git mv` 포함, `--no-renames` 라 삭제+추가로 보인다) `test()` 제목이 없는 plain assert 파일이나 헬퍼라도 내용과 무관하게 독립 영수증이 필요하다(#96). 추가·수정은 그대로 적격이다. 비활성화도 삭제로 센다: 블록 주석(`/* */`, Swift 는 중첩 포함)과 Swift `#if false` 영역은 제거한 뒤 이름을 뽑고, JS 의 `test.skip`/`it.skip`/`*.todo`, 옵션 객체의 `skip`/`todo`, `describe.skip`/`suite.skip`/`*.todo` 호출 범위 안의 제목, Swift 의 `@Test(... .disabled ...)`(같은 줄의 `@Test func name()` 형태와 중첩 타입 안의 테스트 포함), `.disabled` 트레잇이 붙은 `@Suite` 안의 모든 테스트, 본문이 `throw XCTSkip(`/`try XCTSkipIf(true`/`try XCTSkipUnless(false` 로 시작하는 함수는 테스트로 세지 않는다. 이미 skip 인 테스트가 양쪽에 그대로 있으면 문제 없고, 제목 글자에 "skip" 이 들어간 테스트는 영향이 없다. 본문을 비우는 것, `@Test(.enabled(if: false))`, `#if false` 가 아닌 거짓 조건(`#if NEVER` 등), JS 의 `if (false) { test(...) }` 는 잡지 못한다(self 리뷰의 남은 위험으로 수용).

- `record --self` 는 적격하지 않은 범위를 기록 시점에 거부하며(파일을 쓰지 않는다), 오류 메시지에 문제 경로나 사라진 테스트가 나온다. `verify`/`verify-report` 도 같은 판정을 다시 한다. `verify-report` 는 self 영수증에도 보고서 존재·5줄 이상·APPROVE 를 보지만 테스트 개수는 요구하지 않는다(`--evidence` 가 있으면 파일 존재만 본다).

## Docs Bot 커밋

- **Docs Bot 절차**: Docs Bot 이 origin 에 직접 push 한 커밋(예: `docs/newsletter/`)은 영수증이 없으므로, pull 하는 쪽이 `record --self --allow-non-head --range <merge-base>..<bot head> --reviewer <lane> --report <레인 보고서>` 로 self 영수증을 남긴 뒤 머지한다. 영수증 없이 통과시키지 않고, 봇 커밋 밑에 리뷰 안 된 코드 커밋이 있으면 범위에 코드가 들어가므로 거부된다. `fix/receipt-newsletter-exempt`(`ea99c70`, newsletter 전용 면제)는 이 규칙으로 대체되어 머지하지 않는다.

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

- `review/review-receipt.sh record --evidence <lane report>`: 영수증에 레인 보고서 경로(`laneReportPath`)를 함께 저장한다. 독립 APPROVE 를 기록할 때 레인 보고서의 **비어 있지 않은 마지막 줄 하나만** 읽으며, 그 줄은 정확히 `Lane-Status: DONE-VERIFIED head=<40자 head SHA> executed=<N>` 이어야 한다(N>0, `head` 는 기록하는 head 와 같아야 한다). 다른 마지막 줄은 모두 거부한다. 레인 보고서는 UTF-8 텍스트여야 하고, 탭과 LF 줄 끝 외의 제어 바이트(NUL, CR 포함)나 UTF-8 이 아닌 바이트가 있으면 줄을 숨길 수 있으므로 거부한다(`lane_report_text_rule`). 코드 블록·인용·HTML 주석·들여쓰기·뒤 라운드 같은 마크다운은 해석하지 않는다. 그래서 뒤 라운드가 이 줄로 끝나지 않으면 앞 라운드의 줄이 있어도 실패하고, 테스트 수도 이 줄의 `executed` 에서만 읽는다. 통과하면 영수증에 그 줄을 `laneStatus` 로 저장하고, `verify-report` 는 머지 때 레인 보고서의 마지막 줄을 같은 규칙과 영수증의 `headSha` 로 다시 본다(`LANE-STATUS`, `review/lib/report-rules.sh` 의 `lane_status_line_rule`). 실패 메시지의 Fix 줄이 정확한 형식을 보여 준다. 마크다운에서 상태를 찾는 규칙은 두 번의 리뷰에서 모두 우회되어(2026-11-25, `fix/receipt-status-line` 1·2 라운드) 이 고정된 줄로 바꿨다. `laneStatus` 가 없는 영수증은 이 규칙 전에 기록된 것인지 옛 스크립트가 새로 쓴 것인지 영수증만으로 구분할 수 없다. 그래서 `scripts/review/legacy-receipts.txt` 에 동결한 영수증(파일 이름과 sha256)만 기록 당시 검사(`DONE-VERIFIED` 포함, `Executed N>0`)를 받고, `laneReportPath` 가 없는 레거시 영수증의 경고도 그 목록 안에서만 통과한다. 목록은 동결 시점의 dev/build 끝 커밋(`freeze-pin` 줄, 지금은 `468a8b4e`)에 이미 들어간 head 의 독립 영수증만 담는다(197개). 아직 착지하지 않은 head 는 기록 당시 검사로 머지될 수 있으므로 빼며, 그중에는 사고 head `b6d16cb2` 도 있었다(2026-11-25 4 라운드 리뷰). `verify-report` 도 영수증의 `headSha` 가 `freeze-pin` 의 이력 안에 있는지 다시 본다. 목록에 없거나, 바이트가 바뀌었거나, head 가 `freeze-pin` 이력 밖인 영수증은 `RECEIPT-LEGACY` 로 거부하며, 고치는 법은 현재 스크립트로 다시 기록하는 것이다. 목록은 손으로 고치지 않고 `scripts/review/freeze-legacy-receipts.sh <dev/build 커밋>` 으로만 다시 만든다(`legacy_lane_report_rule`). 스크립트가 읽는 모든 파일(레인 보고서, 리뷰 보고서, 증거, 영수증)은 `grep`·`awk`·`sed`·`od`·`head` 등의 피연산자로 넘기지 않고 `< "$path"` 로만 읽는다. `awk` 는 `x=y.md` 같은 피연산자를 변수 대입으로, `grep` 은 `-v` 같은 피연산자를 옵션으로 읽고 표준 입력을 대신 읽기 때문이다(4·5 라운드 리뷰). `scripts/review/review-receipt-operands.test.js` 가 `scripts/review` 의 모든 셸 파일에서 변수 파일 피연산자를 찾으면 실패한다. 예외는 `covering-candidates.sh` 의 `awk "$@"` 하나로, `FILENAME` 이 필요해서이며 절대 경로가 아닌 피연산자가 있으면 awk 전에 실패한다.

## 보고서 사본과 머신 간 이동 (2026-11-27)

- **보고서 사본**: `record` 는 리뷰 보고서와 레인 보고서를 영수증 저장소의 `reports/<sha256>.md` 로 복사하고, 영수증에 `reportSha256`·`laneReportSha256` 을 쓴다(`review/lib/report-store.sh`). `verify-report` 는 그 사본만 읽고 sha256 을 다시 계산한다. 그래서 기록 뒤에 원래 경로의 보고서를 고치거나 지우거나, 그 경로가 없는 머신(imac 에는 `/Volumes/Build` 가 없다)에서 검증해도 결과가 같다. 사본이 없거나 바이트가 바뀌었거나 해시 필드가 64자 16진이 아니면 `REPORT-COPY` 로 거부하며, 경로로 되돌아가 읽지 않는다. 오류와 출력에는 원래 경로를 이름으로 쓴다.
- **사본이 없는 영수증**: 이 규칙 전에 기록된 영수증은 `reportSha256` 이 없다. 그런 영수증은 head 가 `review/lib/report-store.sh` 의 `LEGACY_BEFORE`(사본 없이 기록된 마지막 영수증들을 착지시킨 dev/build head, 지금은 `8756773e`) 의 조상일 때만 예전처럼 경로를 읽는다. 그 밖의 head 는 dev/build 의 도구로 다시 기록해야 한다(`REPORT-COPY: ... has no reportSha256`). 판별 기준은 필드도 "지금 dev/build 에 있는가" 도 아닌 고정 커밋이다. post-merge·pre-push·`check-review-receipts.sh` 는 착지가 dev/build 를 옮긴 뒤에 돌므로, "dev/build 에 있다" 를 기준으로 하면 fast-forward 나 `--no-verify` 머지로 들어온 모든 새 착지가 고친 보고서 경로로 통과했다(2026-11-27 리뷰 r3). pin 커밋이 없는 clone 은 경로를 읽지 않는다. `reportSha256` 은 있는데 `laneReportSha256` 만 없는 영수증도 경로로 되돌아가지 않는다. `LEGACY_BEFORE` 는 이 변경이 착지하는 train 직전에 그 앞 train 이 착지한 dev/build head 로 한 줄 고치며, 그 train 의 리뷰가 그 값을 확인한다.
- **export/import**: `export <base>..<head> --out <file>` 은 head 가 범위 안에 있는 모든 영수증과 그 사본을 tar 하나로 쓴다. 사본이 없는 영수증이 범위에 있으면 거부한다. `import <file> [--replace]` 는 아무것도 쓰기 전에 모두 검사한다: tar 항목은 `<40자 head>.json`, `<40자 head>.self.json`, `reports/<64자 sha256>.md` 이름의 일반 파일만(링크·특수 파일·다른 이름은 거부), 사본은 이름과 sha256 이 같아야 하고, 영수증은 파일 이름과 `headSha`·`kind` 가 맞아야 하며 `record` 가 돌리는 규칙(리뷰어 신원, 보고서 head·리뷰어·placeholder·Unproven, 독립 APPROVE 의 레인 보고서 마지막 줄과 `laneStatus`)을 받는 머신의 도구로 사본에 다시 돌린다. 같은 이름에 다른 영수증이 있으면 `--replace` 없이는 거부한다. 풀기는 저장소 안의 임시 폴더에서 하고, 쓰는 곳은 저장소의 `<head>[.self].json` 과 `reports/<sha256>.md` 뿐이다.
- **도구 버전**: `record` 와 `import` 는 실행 중인 `scripts/review` 폴더의 파일(이름과 blob)이 로컬 dev/build 의 `scripts/review` 와 같아야 실행된다. 다르면 그 폴더가 HEAD 의 `scripts/review` 와 같고 dev/build 가 merge-base(HEAD, dev/build) 뒤로 `scripts/review` 를 바꾸지 않았을 때만 통과한다(도구를 바꾸는 레인). 그 밖은 `TOOL-STALE` 로 거부한다. 레인 worktree 의 옛 도구로 기록한 영수증이 머지 때에야 거부되던 일(2026-11-26 train 3, 영수증 4개 재기록)을 기록 시점에 막는다. 단 이 규칙이 dev/build 에 들어간 뒤 그 dev/build 를 가진 레인부터다. 그 전에 분기한 레인의 도구에는 이 검사가 없으므로, 그 도구로 기록한 영수증은 사본이 없고 머지 때 `REPORT-COPY` 로 거부된다(dev/build 의 도구로 다시 기록한다). dev/build 가 없거나 dev/build 에 `scripts/review` 가 없으면 비교하지 않는다(테스트 저장소, CI 체크아웃).
- **훅 없이 들어온 착지**: fast-forward(pre-merge-commit 이 돌지 않는다, post-merge·pre-push 가 `check-review-receipts.sh` 를 돌린다)와 `--no-verify` 머지도 사본을 읽는다. `check-review-receipts.sh` 는 착지마다 `verify --report` 를 부르고, 이것은 그 착지를 덮은 영수증의 head 에 대해 `verify-report` 와 같은 검사(사본, 해시, 보고서 규칙, 레인 보고서 마지막 줄)를 한다. 그래서 영수증을 받아들이는 모든 경로(pre-merge-commit, 머지 중 pre-commit, post-merge, pre-push, CI)가 사본을 읽는다(2026-11-27 리뷰 r2). 예외는 이 규칙의 base 인 dev/build `573bf71c`(`check-review-receipts.sh` 의 `REPORT_SINCE`)의 조상인 착지다. 그 착지는 착지할 때 받은 검사(`verify`)만 다시 받는다. 그 영수증은 사본이 없고 일부는 Lane-Status 줄보다 오래되어, `verify-report` 가 그 전 25 착지 중 3 개(`468a8b4e`, `17aa71c5`, `e85b7071`)를 `RECEIPT-LEGACY` 로 거부한다. 판별은 영수증 필드가 아니라 커밋 조상 관계이고, pin 커밋이 없는 clone 은 모든 착지를 검사한다.
- 테스트: `scripts/review/review-receipt-store.test.js`.

## 사전 공격 증거 (Pre-review attack)

- **규칙**: DONE-VERIFIED 보고 전에 diff 를 쓰지 않은 새 서브에이전트가 표준 브리프(`review/prereview-brief.md`)로 공격한다. 저자 본인의 공격은 세지 않는다. 브리프는 `review-receipt.sh prereview-brief --head <sha>` 가 출력한다(첫 줄 `prereview-brief: <브리프 sha256>`, 브리프 본문, 마지막 줄 `Head: <sha>`). 저자는 그 출력을 공격자 프롬프트 맨 앞에 붙이고, 범위 설명은 그 뒤에만 덧붙인다.
- **레인 보고서 절**: 마지막 `## Pre-review attack` 절이 다음 `## ` 제목이나 `Lane-Status:` 줄 앞에서 끝나며 아래 모양이다. 독립 영수증은 `--evidence` 보고서, self 영수증은 `--report` 보고서를 본다.
  ```
  ## Pre-review attack
  Head: <공격한 40자 head sha>
  Attacker: agent:claude:<agentId> (model <모델>)
  Tried: <시도한 것>
  Proved: <증명한 것, 없으면 none>
  ```
  공격자 id 는 `--author`·`--reviewer` 와 달라야 하고 Head 는 기록하는 head 와 같아야 한다. 거부 사유는 `REPORT-PREREVIEW`.
- **transcript 증거**: Claude Code 서브에이전트는 `<CLAUDE_CONFIG_DIR 또는 ~/.claude>/projects/<cwd-slug>/<부모 세션>/subagents/agent-<id>.jsonl` 에 기록을 남긴다. `record` 는 그 파일이 서브에이전트(isSidechain)의 것이고 첫 프롬프트에 브리프 digest 줄·본문·head 가 있음을 확인한 뒤 `attackerTranscripts`(`<id> <sha256> <bytes> <model>` 을 `;` 로 연결)를 영수증에 쓴다. 다른 런타임이나 다른 위치는 `--attacker-transcript <id>=<경로>` 로 지정한다. `import` 는 항목이 없으면 거부하고, 이 머신에 transcript 가 있으면 앞 `<bytes>` 바이트의 해시를 다시 본다(없으면 경고만). `verify-report` 는 있는 transcript 만 같은 방식으로 본다.
- **한계**: transcript 는 그 id 의 서브에이전트가 표준 브리프를 받았음을 증명한다. 저자가 브리프 뒤에 붙인 유도 문구가 없었음은 증명하지 못한다.
- **Playbook 증거**: 레인 보고서에 `Playbook: <poteto-mode playbooks/*.md 절대 경로> ...` 줄이 있어야 한다(`REPORT-PLAYBOOK`). 저자가 `agent:claude:<세션 id>` 이면 `record` 가 그 메인 세션 transcript(`projects/<cwd-slug>/<세션 id>.jsonl`)에서 그 경로의 `Read` tool_use 를 찾고, 영수증에 `playbook: "<경로> <파일 sha256>"` 을 쓴다. 다른 런타임은 줄만 필요하다. `import` 는 항목을 요구하고, `verify-report` 와 `import` 는 파일과 transcript 가 이 머신에 있을 때만 해시와 Read 를 다시 본다.
- **적용 범위**: head 가 `LEGACY_BEFORE` 의 조상이 아닌 영수증(또는 그 커밋이 없는 clone)만 `record`·`import` 에서 검사한다. `verify-report`(post-merge·pre-push·`check-review-receipts.sh` 포함)는 여기에 더해 착지(merge 면 그 merge 커밋, 아니면 그 revision)가 `lib/prereview-rules.sh` 의 `PREREVIEW_SINCE`(이 규칙을 넣은 커밋 `90262057`)의 후손일 때만 검사하고, 후손이 아닌 옛 착지는 착지 당시의 검사를 유지하며 pin 커밋이 없는 clone 은 검사한다. 이 규칙 전에 기록된 영수증은 `import` 할 수 없으니 다시 `record` 한다.
- 테스트: `scripts/review/review-receipt-prereview.test.js`.

## 순서 규칙의 배경

- **영수증 순서 규칙**: 영수증의 base 는 그 레인 head 의 **조상**이어야 검증을 통과한다. 그러므로 `git merge dev/build` → 병합된 트리에서 green → `record --range dev/build..HEAD` 순서를 지킨다. 병합 전에 기록하면 형식은 맞지만 존재하지 않는 diff 범위를 주장해 훅이 거부한다(2026-11-12 `birth` 레인에서 실제 발생). dev/build 가 여러 번 움직이는 병렬 라운드에서 이 순서를 어기기 쉽다.

## 영수증 강화 규칙 (2026-11-21)

- **리뷰어 신원**: 독립 영수증의 `--reviewer` 와 `--author` 는 `agent:<runtime>:<세션·에이전트 id>` 또는 `human:<이름>` 형식이어야 한다. 자유 문자열은 거부되고, 둘이 같으면 거부된다. 에이전트 환경 변수(`AI_AGENT`, `CLAUDE_CODE_SESSION_ID`, `CODEX_THREAD_ID` 등)가 있는 세션은 `human:` 리뷰를 기록할 수 없다. 영수증에는 `author` 와 기록한 세션(`recordedBy`)이 남는다. 이 규칙은 위조를 불가능하게 만들지 못한다. 위조하려면 형식에 맞는 거짓 id 를 보고서와 영수증 양쪽에 적어야 하므로 흔적이 남게 할 뿐이다.
- **보고서 내용**: 리뷰 보고서(self 는 레인 보고서)에 head SHA(앞 7자 이상)가 있어야 하고, 독립 보고서에는 리뷰어 id 가 있어야 한다. APPROVE 보고서에 `(filled)` 같은 템플릿 판정 줄이 남았거나 "Unproven" 목록에 항목이 있으면 거부된다(`Unproven: none`, `없음` 은 빈 목록이다). "Unproven" 은 리뷰가 기대지만 증명하지 못한 주장이고, 이 변경 밖이거나 신뢰에 필요 없는 항목은 글머리표가 아닌 `Out of scope:` 줄 아래 목록에 `- <항목> — <이유>` 한 줄로 적는다(`- Out of scope: ...` 처럼 글머리표로 쓰면 목록이 열리지 않는다). 이유가 있는 Out of scope 항목은 APPROVE 를 막지 않고, 이유가 없으면 `REPORT-OUT-OF-SCOPE` 로 거부된다. "Unproven" 줄이 없는 보고서는 지금처럼 빈 목록으로 본다.
- **레인 보고서**: 독립 APPROVE 는 `--evidence <lane report>` 가 필수다. 없으면 `record` 와 `verify-report` 가 거부한다.
- **깨끗한 worktree**: `record` 는 미커밋·untracked 파일이 있으면 거부한다(`--allow-non-head` 는 다른 head 를 기록하므로 제외).
- **이전 영수증**: head 가 `scripts/review/lib/report-rules.sh` 의 `HARDENED_SINCE`(지금은 `62706b85`, 이 규칙이 머지되는 dev/build head)의 조상인 영수증은 기록된 그대로 `verify-report` 를 통과한다. 판별 기준은 영수증 필드가 아니라 커밋 조상 관계다. 그 뒤의 영수증은 새 규칙으로 다시 기록해야 한다.
- **범위 출력**: `review-receipt.sh range [<base>]` 가 `<merge-base>..<HEAD>` 를 고정 SHA 로 출력한다.
- **pre-push**: 원격 `dev/build`·`main`·`prod/build` 로 가는 push 는 `check-review-receipts.sh <원격 sha>..<push sha>` 를 통과해야 한다. `main`·`prod/build` 는 이미 원격 `dev/build` 에 있는 커밋도 받는다(그 커밋은 dev/build 로 갈 때 이 검사를 통과했고, 두 브랜치의 예전 history 에는 영수증이 없다). fast-forward 머지는 pre-merge-commit 을 거치지 않으므로 이 훅이 잡는다. 삭제와 history 재작성은 거부된다. `post-merge` 는 보호 브랜치에 방금 들어온 범위를 같은 방법으로 검사해 되돌리는 명령을 출력한다(git 이 종료 코드를 무시하므로 막지는 못한다).
- **직접 커밋**: `pre-commit` 은 메인 체크아웃과 보호 브랜치에서 `direct-exempt --staged` 로 판정한다. `check-review-receipts.sh` 의 직접 커밋 면제와 같은 규칙이므로 `docs/agents/**` 같은 경로는 커밋 시점에 거부된다.
