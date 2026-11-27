# legacy Guide 구독 해지 스크립트

v1은 Guide 없이 출시한다. Firestore에 이미 있는 Guide 구독(legacy)을 한 번에 해지하는 관리 스크립트 `scripts/tools/unsubscribe-legacy-guides.js`의 사용 순서와 위험을 적는다. 설계 근거는 `docs/plans/`가 아니라 레인 설계서(`guide-park-design.md` 4.1절)에 있다.

## 하는 일

- 모든 `family/*/guideSubscriptions`를 해지한다. 쓰는 내용은 서버 콜러블 `unsubscribeGuide`와 같다. 둘 다 `functions/src/guide-unsubscribe-plan.js`의 `planGuideUnsubscribe`를 쓴다. 구독 문서(`active:false`, `unsubscribed_by:"system"`, 대기 필드 null, revision+1), 단계(stage)에 걸린 Todo(숨은 추가는 삭제, 나머지는 단계 해제), 진행 중인 업그레이드 operation(`superseded`)이다.
- pending, done, archived Todo는 바꾸지 않는다. 앱이 비활성 구독의 Todo를 숨긴다.
- Custom Todo는 읽지도 쓰지도 않는다. Todo는 `where("subscription_id", "==", 구독 id)`로만 읽는다.
- 구독 하나가 트랜잭션 하나다. 그 트랜잭션 안에서 원장(ledger)도 쓴다.

## 인자

| 인자 | 뜻 |
|------|----|
| `--dry-run` | 기본값. 읽기만 하고 수를 센다 |
| `--apply` | 해지를 쓴다 |
| `--verify <runId>` | 읽기 전용 검증 |
| `--project ID` | 필수. 기본값이 없다. 없으면 Firestore 클라이언트를 만들지 않고 거절한다 |
| `--database NAME` | 기본 `parentodo-dev` |
| `--emulator[=HOST:PORT]` | 에뮬레이터 대상. 기본 `127.0.0.1:8080` |
| `--owner-order ID` | `parentodo-4e4c6`+`parentodo-dev` 밖(다른 프로젝트, `parentodo-prod`, 알 수 없는 이름)을 대상으로 할 때 모든 모드에서 필요한 오너 지시 id. 지시는 `origin/dev/build`의 `scripts/tools/owner-orders/ID.txt`다 |
| `--family ID` | 이 가족만 대상으로 한다(반복 가능). 첫 실행 리허설과 에뮬레이터 테스트용 |
| `--snapshot-out FILE` | dry-run 전용. 모든 Todo 경로와 `updateTime`을 파일에 쓴다. 빈 projection(`.select()`)으로 읽어 Custom Todo 내용을 가져오지 않는다 |
| `--snapshot FILE` | verify 전용. 위 파일과 지금을 비교한다 |

출력 첫 줄은 `DRY RUN`, `APPLY`, `VERIFY`이고 둘째 줄은 실제 대상(`project=… database=…` 또는 `emulator=HOST:PORT project=…`)이다. 대상 판정은 Firestore 클라이언트를 만들기 전에 한다.

- 환경 변수 `FIRESTORE_EMULATOR_HOST`가 있는데 `--emulator`가 없으면 거절한다. Admin SDK가 조용히 에뮬레이터에 쓰면서 보고서는 `parentodo-dev`라고 말하게 되기 때문이다. `--emulator`의 호스트와 환경 변수가 다르면 거절한다.
- 대상이 정확히 `project=parentodo-4e4c6`, `database=parentodo-dev`가 아니면(에뮬레이터 제외) dry-run, apply, verify 모두 `--owner-order ID`가 있어야 한다. 지시는 오너가 `scripts/tools/owner-orders/ID.txt`로 써서 `origin/dev/build`에 머지한 파일이다. `scripts/**`이므로 훅과 독립 리뷰 영수증을 거친다. 스크립트는 체크아웃에서 `origin`의 URL만 읽고, 그 URL이 `parentodo/parentodoos`인지 확인한다. 그 뒤 `ls-remote`, fetch, `cat-file`은 임시로 새로 만든 bare 저장소에서 URL로 직접 한다. `/usr/bin/git`을 `--no-replace-objects`로, 허용 목록의 환경 변수만 넘겨 쓴다(`TMPDIR`, `SSH_AUTH_SOCK`, `LANG`, `USER`, `LC_*`, gh 자격 증명용 `GH_TOKEN`·`GITHUB_TOKEN`. `PATH`는 시스템 경로로 고정, `HOME`은 환경 변수가 아니라 계정의 홈, 시스템 설정은 읽지 않음 `GIT_CONFIG_NOSYSTEM=1`). 그래서 `GIT_*`, `XDG_CONFIG_HOME`, 가짜 `HOME`, `DEVELOPER_DIR`(`/usr/bin/git`은 xcrun shim이다)로 다른 설정이나 다른 git을 쓰게 할 수 없다. `git ls-remote --get-url`과 `ls-remote`는 저장소 밖에서(`cwd /`, `GIT_CEILING_DIRECTORIES=/`) 돌려서, 다른 프로세스가 도중에 임시 저장소 설정을 바꿔도 커밋을 고를 수 없다. `--get-url`이 origin URL을 바꾸면 거절한다(`url.*.insteadOf`만 잡는다). fetch는 임시 저장소에서 하지만, 스크립트가 커밋부터 지시 파일까지 각 객체를 한 번씩 읽어 그 바이트를 직접 해시로 확인하고, 다음 객체의 id는 확인한 바이트(커밋의 tree 줄, 트리의 항목)에서만 얻는다. 경로 조회(`rev-parse <커밋>:<경로>`)는 쓰지 않는다. `ls-remote` 결과에서 이름이 정확히 `refs/heads/dev/build`인 줄의 커밋만 받는다(`a/refs/heads/dev/build` 같은 가지는 안 된다). 체크아웃의 worktree, index, 로컬 커밋, 객체 저장소(심은 loose 객체 포함), replace 객체, 저장소 설정(`remote.origin.uploadpack`, `core.sshCommand` 등)은 쓰지 않는다. 임시 저장소는 빈 템플릿으로 만들고(`init.templateDir` 무시), `objects/info/alternates`가 생기면 거절하며, 커밋부터 지시 파일까지 경로의 모든 객체를 해시로 다시 확인한다. fetch는 `--depth=1`이고, 같은 실행 안에서 성공한 읽기는 한 번만 한다. 파일에는 `id=`, `project=`, `database=`, `mode=<dry-run|apply|verify>`, `expires=<ISO 8601 시각>`이 각각 정확히 한 줄씩 있어야 하고(키는 대소문자를 가리지 않고 센다), 실행과 맞아야 하며, 만료 전이어야 한다. `expires`는 `Z`나 시차(`+09:00`)가 붙은 시각이어야 하고 지금부터 7일 안이어야 한다. apply는 `migrations/guide-park-unsubscribe/orders/{id}`를 `create()`로 차지하므로 apply 지시는 한 번만 쓸 수 있다(동시에 두 apply가 같은 지시를 써도 하나만 통과한다. `ALREADY_EXISTS`가 아닌 오류는 그대로 보고한다). dry-run과 verify 지시는 쓰기가 없으므로 차지하지 않고 `expires`로만 막는다. 짧게 잡는다. 통과한 지시 본문, id, 커밋은 run 문서의 `owner_order`, `owner_order_id`, `owner_order_commit`에 남는다.
- 남는 한계. 레포 쓰기 권한이 있는 에이전트는 `origin`을 바꾸거나, 사용자 수준 설정(`~/.gitconfig`와 `~/.config/git/config`의 `core.sshCommand`·`http.*`·`url.*`·credential helper, `~/.ssh/config`)을 바꾸거나, 이 계정이 쓸 수 있는 git 자체(`/usr/bin/git`이 가리키는 Xcode 안의 git, 그 선택을 기억하는 사용자 임시 폴더의 `xcrun_db`)를 바꾸거나, 이 스크립트를 고치거나, firebase-admin을 직접 열 수 있다. 그래서 오너 지시는 실수를 막는 장치이지 의도를 막는 장치가 아니다. 실제 통제는 prod 자격 증명이 오너 터미널 밖에 없다는 것이다([[policies/operations/skill-routing]]).
- Firestore 클라이언트는 CLI의 `main()`만 만든다. 클라이언트를 여는 함수와 모드 함수(dry-run, apply, verify)는 내보내지 않는다. 여는 함수는 대상 판정을 스스로 다시 한다. `run()`은 주입된 db(`deps.db`)가 없으면 거절한다. 테스트는 `main()`에 가짜 firebase-admin(`deps.resolve`)을, `run()`에 가짜 db를 주입한다. `main()`의 다른 테스트 이음새(`orderSource`, `now`, `random`)는 가짜 `resolve`와 함께일 때만 받는다. 2026-11-27에 리뷰 에이전트가 db 없이 `run()`을 불러 실제 prod에 닿은 사고가 있었다.
- `--family`로 고른 가족이 없으면(문서도 구독도 Todo도 없으면) dry-run, apply, verify 모두 오류다. 오타가 초록으로 끝나지 않는다.
- 종료 코드: 0 문제 없음, 1 실패·거절, 2 verify는 통과했지만 원장 밖 Todo가 바뀌었거나 사라져 사람이 판단해야 함(`JUDGE:` 줄. 실패가 있으면 나오지 않는다).
- verify는 `--family`가 없으면 run 문서의 `families` 범위를 쓴다. run 범위 밖의 가족을 `--family`로 주면 실패한다. 스냅숏에는 대상(`project`, `database` 또는 에뮬레이터), `--family` 범위, 찍은 시각(`taken_at`)이 기록된다. 다른 대상의 스냅숏, 대상이 없는 스냅숏, run이 시작된 뒤에 찍은 스냅숏, verify 범위를 덮지 않는 가족 범위의 스냅숏으로 verify하면 실패한다. Todo가 하나도 없는 스냅숏은 실패가 아니라 사람이 판단할 항목이다(`empty` 줄, 종료 코드 2). 같은 `--family`를 두 번 줘도 한 번으로 센다.
- `main()`을 다른 코드에서 불러도(in-process) 가짜 `resolve` 없이는 클라이언트를 만들지 않는다. 진짜 firebase-admin은 이 파일이 main 모듈일 때만 쓴다. 다른 코드가 이 파일을 main 모듈로 불러오면(`require("module")._load(file, null, true)`) 그것은 CLI를 실행하는 것과 같다. 그때도 대상 판정은 그대로 돈다.

## 순서

1. `--dry-run --snapshot-out <파일>`. 수를 기록한다(`families`, `subscriptions`, `alreadyUnsubscribed`, `unsubscribed`, `stagedTodosDeleted`, `todosReleased`, `operationsSuperseded`, `errors`).
2. `--apply`. 출력의 `runId`를 적는다. 수가 dry-run과 같아야 한다. 오류가 있으면 종료 코드 1이고 오류 목록(경로와 메시지)이 출력된다. 실행은 계속되고 run 문서의 `state`는 `failed`가 된다.
3. `--verify <runId> --snapshot <파일>`. 모든 구독이 `active:false`와 `unsubscribed_at`을 갖고, 대기 필드 세 개가 null이고, 그 구독의 Todo에 `pending_generation`이 없고, 원장의 삭제 대상이 사라졌고, 원장의 갱신 대상이 (이전 값 + 쓴 값)과 같고(`updated_at`은 run의 시각), operation이 `superseded`와 `subscription_unsubscribed`인지 본다. 원장에 없는 Todo의 `updateTime`이 바뀌었으면 경로, 옛 값과 새 값, `custom-` id 여부를 출력한다. 다른 레인이나 배포된 트리거가 같은 데이터베이스에 동시에 쓸 수 있으므로 바뀐 항목은 하나씩 판단한다. 비교한 개수도 출력한다. 하나라도 실패하면 종료 코드 1이다.
   verify는 run 문서의 `state`가 `completed`가 아니거나, 원장 항목 수가 run의 수(unsubscribed + stagedTodosDeleted + todosReleased + operationsSuperseded)와 다르거나, 원장이 단계(`pending_generation`) 없는 Todo를 썼거나 status 있는 Todo를 지웠거나면 실패한다. 스냅숏에 있던 Todo가 원장 삭제 없이 사라졌으면 `gone` 줄로 출력한다(실패가 아니다. 사용자와 서버도 Todo를 지운다). `--snapshot` 없이 돌리면 원장 밖 Todo를 비교하지 않았다고 출력한다.
   apply가 일부 실패해 다시 돌릴 때는 다시 돌리기 전에 새 dry-run 스냅숏을 만들고 그 run을 그 스냅숏으로 확인한다. 첫 run은 `failed` 상태라 verify가 실패한다.
4. `--apply`를 한 번 더. `unsubscribed 0`이고 데이터 문서 쓰기가 0이어야 한다(run 문서만 새로 생긴다).

## 원장 위치

- `migrations/guide-park-unsubscribe/runs/{runId}`: `state`(`running`, `completed`, `failed`), `database`, `project`, `owner_order`, `owner_order_id`, `owner_order_commit`, `families`(`--family` 범위), `started_at`, `finished_at`, 수, 오류 목록, 스크립트 버전. 오류가 나도 `finally`에서 갱신한다.
- `runs/{runId}/writes/{해시}__{NNNN}`(해시는 `familyId/subscriptionId`의 sha256 앞 24자. id에 `__`가 들어가도 겹치지 않는다): `{ family_id, subscription_id, entries: [{ path, op, before, after }] }`. 한 문서에 200개까지. `before`는 트랜잭션에서 읽은 문서 전체, `after`는 쓴 필드(삭제는 null)다. 구독의 트랜잭션과 같이 커밋되므로 중간에 죽어도 커밋된 쓰기의 이전 값은 남는다.

`runId`는 UTC 시각과 임의 4바이트 hex다.

## prod

`parentodo-prod`는 `origin/dev/build`에 머지된 오너 지시 없이 어떤 모드로도 실행할 수 없다. 이 문서의 순서를 prod에 돌리려면 단계마다 지시가 필요하다(dry-run, apply, verify, 그리고 4단계의 두 번째 apply). prod 자격 증명은 오너 터미널에만 있다. apply 즉시 옛 빌드 사용자에게도 Guide Todo가 숨으므로 v1 출시 직전에 실행하는 것을 권한다.

## 남는 위험

- 옛 TestFlight 빌드에 쌓인 `guideCreate`가 해지 뒤에 배출되면 구독이 다시 살아난다. 옛 빌드에는 Guide UI도 있어서 사용자가 다시 추가할 수 있고 Rules가 허용한다. 막을 수단은 최소 버전 게이트뿐이다. 이 계획에는 게이트가 없으므로 게이트가 옛 빌드를 끝낸 뒤 스크립트를 한 번 더 돌린다. 이 재실행도 prod 쓰기이므로 오너 지시가 필요하다.
- `onMemberUpdated`는 `active`를 보지 않는다. 출생일을 고치면 비활성 구독의 `anchor`와 숨은 pending Todo를 계속 다시 계획한다. Todo는 숨어 있어 사용자에게는 보이지 않는다.
- 계획과 쓰기 사이에 다른 쓰기가 끼어들면 트랜잭션이 다시 시도하고(수는 커밋된 시도로만 센다), 다시 시도해도 맞지 않으면 그 구독만 오류로 남는다.
- 스크립트는 Admin SDK를 `functions/node_modules`에서 가져온다. `functions/`의 의존성이 설치된 worktree에서 실행한다. 인증은 Application Default Credentials(`gcloud auth application-default login`)다.

## parentodo-dev 실행 기록(2026-11-27, 커밋 7e5af663)

| 단계 | 결과 |
|------|------|
| dry-run | families 2, subscriptions 4, unsubscribed 4, 나머지 0. 스냅숏 Todo 78개 |
| apply | runId `20261127T095250333Z-f0ad51e2`. 수가 dry-run과 같다. 원장 문서 4개(구독 갱신 4건) |
| verify | 문서 54개 확인, 실패 0. 스냅숏과 비교한 Todo 78개 중 바뀐 것 0 |
| 두 번째 apply | runId `20261127T095257537Z-5ec0da03`. alreadyUnsubscribed 4, unsubscribed 0, 원장 문서 0 |

이 기록은 커밋 7e5af663의 스크립트로 돌린 것이다. 그 뒤 대상 판정과 verify를 강화한 커밋은 dev에서 다시 돌리지 않았다(이 Mac의 ADC 자격 증명이 사고 뒤 제거되었다). dev에는 단계(stage)에 걸린 Todo와 진행 중인 업그레이드 operation이 없었다. 그 경로(숨은 추가 삭제, 단계 해제, `superseded`)는 에뮬레이터 테스트 `functions/test/unsubscribe-legacy-guides.integration.test.js`만 확인한다. collection group 조회로 본 구독도 4개였다. 가족 목록에서 빠진 구독은 없다.
