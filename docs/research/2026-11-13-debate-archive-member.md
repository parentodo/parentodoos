# archiveMember 이동 설계 반론 검증

작성일 2026-11-13. 공격 대상: `docs/research/2026-11-13-callable-move-family.md` 의 2절 `archiveMember 이동 설계`. 기준 커밋은 `dev/build` 61157cd이고, 이 워크트리(`archmembers`)에서만 측정했다.

## 판정 기준

설계 소유자의 기준은 하나다. Cloud Functions는 도메인 로직을 리버스 엔지니어링에서 떼어 놓기 위해 존재하고, 모든 가족 앱이 갖는 평범한 기능만 클라이언트로 옮긴다. 이동이 보안 구멍을 만들거나 동작을 바꾸면 반박이다.

## 방법

설계 2.2의 rules diff를 프로덕션 규칙 사본에 그대로 적용하고, 같은 시드와 같은 클라이언트 쓰기 스크립트를 두 규칙셋에 각각 실행했다. 데이터와 스크립트가 같고 규칙 파일만 다르므로, 결과 차이는 규칙 변경 탓이다.

- diff 적용: `docs/research/probes/2026-11-13-archive-member/make-probe-rules.js` 가 `parentodo-ios/firestore.rules` 를 읽어 `validMember` 의 `revision` 추가, `isActiveParentActor`/`validClientMemberArchive` 추가, members update 분기 추가를 각각 정확히 한 번만 적용한다. 적용 지점이 사라지거나 중복되면 스크립트가 실패한다.
- 실행:
  - `bash docs/research/probes/2026-11-13-archive-member/run.sh 30 probe` (설계 규칙)
  - `bash docs/research/probes/2026-11-13-archive-member/run.sh 30 prod` (프로덕션 규칙, 대조군)
  - `bash docs/research/probes/2026-11-13-archive-member/run-extra.sh 30` (필드 패리티, 캐스케이드)
- 포트는 오프셋 30(8110)만 썼다. 오프셋 0 스택은 건드리지 않았다. Auth 에뮬레이터는 다른 레인과의 경합으로 기동이 멈춰서, Firestore 에뮬레이터가 서명을 검증하지 않는 점을 이용해 로컬 JWT를 만들었다. 권한 판정은 `request.auth.uid` 로만 하므로 결과에 영향이 없다.

## 요약

| # | 발견 | 종류 | 판정 |
|---|---|---|---|
| 1 | 새 update 분기가 정상 `departParent` 배치를 1000-expression 한도로 거부한다 | 동작 변화 | 반박 |
| 2 | `validMember` 확장이 멤버 생성에 임의 `revision`을 허용한다 | 보안/데이터 무결성 | 반박(낮음) |
| 3 | 재생(replay)의 권한 검사 순서가 서버와 다르다 | 동작 차이 | 기록 |
| 4 | `revision` 을 가진 멤버의 일반 편집이 거부에서 허용으로 바뀐다 | 동작 변화 | 기록 |

---

## 발견 1: 새 분기가 정상 `departParent` 배치를 거부한다

**증상.** 멤버 self-leave, 가족 배열 갱신, 사용자 링크 해제의 3-write 배치를 프로덕션 규칙은 허용하고, 설계 규칙은 403으로 거부한다.

**명령.**

```bash
bash docs/research/probes/2026-11-13-archive-member/run.sh 30 probe
bash docs/research/probes/2026-11-13-archive-member/run.sh 30 prod
```

**출력 (프로덕션 규칙, 대조군).**

```text
PASS [prod] legitimate departParent batch (member + family + user): expected allowed, got allowed
SUMMARY [prod] 16 pass, 0 fail
```

**출력 (설계 규칙).**

```text
FAIL [probe] legitimate departParent batch (member + family + user): expected allowed, got denied
body={"error":{"code":403,"message":"
evaluation error at L1395:26 for 'create' @ L1395, false for 'create' @ L1472,
Unable to evaluate the expression as the maximum of 1000 expressions to evaluate has been reached.
for 'update' @ L1403, Unable to evaluate the expression as the maximum of 1000 expressions to evaluate has been reached.
..."}}
SUMMARY [probe] 20 pass, 1 fail
```

전체 본문은 `docs/research/probes/2026-11-13-archive-member/run-probe.log` 24행에 있다. `L1403` 은 members update 규칙이고, 그 규칙에 설계의 새 분기 `(isActiveParentActor(familyId) && validClientMemberArchive())` 가 들어간다.

**왜 claim을 깨는가.** 앱의 유일한 self-leave 경로가 이 배치다. `FamilyDataStore.departParent` → `FamilyMembership.departParent` → `makeDepartParentTransactionBlock` → family/member/user 3-write transaction (`parentodo-ios/Parentodo/Sources/Repositories/FamilyDeletionLifecycle+Feature.swift:52-66`). 규칙을 먼저 배포하면 이 경로가 전부 실패한다. 설계 5.1의 "규칙은 먼저 나가도 무해하다"는 가정이 반증됐다. 이동 자체가 아니라 규칙 변경이 동작을 바꾼 경우이므로, 설계의 "동작 보존" 주장에 대한 반박이다.

**원인.** Firestore 규칙 평가에는 요청당 1,000개 식 한도가 있다. 새 분기는 member update 규칙에 `get()` 3회와 비교/키 집합 검사를 더한다. 배치의 각 쓰기가 같은 규칙 트리를 평가하면서 한도를 넘고, Firestore는 깔끔한 거부 대신 evaluation error를 돌려준다. 정상 쓰기가 거부되는 것이 핵심이다.

**최소 수정.** 새 분기를 별도 `match` 나 별도 update 경로로 분리해 기존 규칙의 식 예산을 늘리지 않는다. 또는 `isActiveParentActor` 의 `get()` 을 줄인다. 어느 쪽이든 같은 3-write 배치가 프로덕션 규칙에서 통과하는 것을 핀으로 고정해야 한다.

## 발견 2: `validMember` 확장이 생성 시 임의 `revision` 을 허용한다

**명령.** 위와 같다.

**출력.**

```text
PASS [probe] create child with client-chosen revision 500: expected allowed, got allowed
PASS [prod] production rules: create child with client-chosen revision 500: expected denied, got denied
```

**왜 claim을 깨는가.** 설계 2.3은 "클라이언트가 서버와 다르게 쓸 수 있는 필드는 없다"고 주장한다. 그러나 `validMember` 에 `revision` 을 넣으면 members 블록의 기존 create 분기(`isActiveParent(familyId) && validMember(request.resource.data)`, `parentodo-ios/firestore.rules:1450-1456`)가 그대로 `revision` 을 받는다. 서버는 멤버 생성 경로가 없고, `revision` 은 archive/restore 에서만 `현재값+1` 로 쓰인다. 즉 클라이언트가 서버가 만들 수 없는 값을 만들 수 있다.

**영향.** `restoreMember` 의 stale gate는 현재 revision이 기대값 또는 기대값+1일 때만 통과한다 (`functions/src/members.js`의 `restoreMember`). 앱은 항상 기대값 0을 보낸다 (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift`의 `FamilyDataStore.restoreMember`, #126 이전). revision 500으로 만든 멤버는 아카이브 후 영구히 복원할 수 없다. 공격자 가족 내부로 한정되므로 심각도는 낮지만, 데이터 무결성 계약을 넓히는 변경이다. 설계 3.2의 rules 핀 8개에는 create 케이스가 없어 이 구멍을 잡지 못한다.

**최소 수정.** `validMember` 는 그대로 두고, 아카이브 update 분기 전용 검사에서만 `revision` 을 허용한다. 또는 create 분기에 `!('revision' in request.resource.data)` 를 둔다. 어느 쪽이든 "생성 시 revision 거부"를 핀으로 고정한다.

## 발견 3: 재생(replay)의 권한 검사 순서

**증상.** 서버는 authority 검사 후 `archived_at` 재생을 반환한다 (`functions/src/members.js:29-42`). 설계의 클라이언트 transaction은 `archived_at` 을 먼저 보고 쓰기 없이 반환한다(2.1 단계 2). 그래서 이미 아카이브된 멤버에 대해 권한 없는 호출자도 로컬 성공을 얻는다. 서버는 permission-denied를 낸다.

데이터 변화는 없고 앱 UI는 부모만 호출한다. 보안 영향은 없지만 동작 계약은 다르다. 클라이언트 transaction도 authority를 먼저 확인하거나, 이 차이를 설계에 명시해야 한다.

## 발견 4: `revision` 을 가진 멤버의 일반 편집이 허용으로 바뀐다

**출력.**

```text
PASS [probe] rename member that carries revision (widened by adding revision to validMember): expected allowed, got allowed
PASS [prod] production rules: rename member that carries revision: expected denied, got denied
```

`validMemberSafeUpdate` 는 `validMember(request.resource.data)` 를 부른다. 기존 목록에 `revision` 이 없어서, 서버가 아카이브/복원으로 `revision` 을 쓴 멤버는 이름조차 바꿀 수 없었다. 이는 알려진 선행 결함이다. 설계의 `revision` 추가는 그 결함을 고치는 부수 효과가 있다. 보안 손실은 아니지만, 설계 2.2가 이 효과를 적지 않았고 3.2 핀에도 없다.

## 실패한 공격들

아래는 모두 설계 규칙에서 의도대로 거부됐다(프로덕션 규칙에서도 동일).

- 다른 가족의 멤버 아카이브: `cross-family actor` 403.
- 활성 부모가 아닌 사용자(아카이브된 부모): 403.
- 아카이브/삭제된 가족: 403.
- 삭제된 멤버: 403.
- 부모 역할 멤버: 403.
- `revision` +2: 403.
- `archived_by` 를 다른 uid로: 403.
- 여섯 번째 키(`user_id`): 403.
- 빈 `deletion_reason`: 403.
- `archived_at` 누락: 403.
- 미인증 호출자: 403.
- 이미 아카이브된 멤버 재아카이브: 403. (문서 결과는 서버 재생과 같다. 차이는 발견 3의 오류 코드뿐이다.)

**family_scope 갭.** `user.family_id` 를 다른 가족으로 admin 시드하면 설계 규칙은 아카이브를 허용한다.

```text
PASS [probe] actor user.family_id points to another family (callable rejects family_scope_mismatch): expected allowed, got allowed
```

서버는 `context.familyId !== familyId` 를 `family_scope_mismatch` 로 거부하고 (`functions/src/index-members.js:49`), `assertTransactionAuthority` 도 `user.family_id !== familyId` 를 거부한다 (`functions/src/adapter-core.js:26`). 그러나 클라이언트 규칙으로 이 상태를 만들 수 없다. `validUserOrdinaryUpdate` 는 `family_id` 변경을 금지하고, `validUserDepartureUpdate` 는 null만 허용하며, `validUserBootstrapUpdate` 는 null에서 단일 멤버 가족만 허용한다 (`parentodo-ios/firestore.rules:1273-1292`). 도달 불가이므로 발견이 아니다. 다만 규칙이 서버보다 약한 지점이라는 사실은 남는다.

**클라이언트가 고른 `archived_at`.** 2099년 타임스탬프로 아카이브가 허용됐다.

```text
PASS [probe] client-chosen archived_at in 2099: expected allowed, got allowed
DOC ... "archived_at":"2099-01-01T00:00:00Z"
```

리더는 null 여부만 본다. `FamilyMemberInfo.isArchived` 는 `archivedAt != nil` (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift:54`), 서버의 `isTerminalMember` 도 `archived_at != null` 이다. 순서나 정확한 시각을 비교하는 소비자는 없어서 발견이 아니다.

## 필드 패리티

서버 경로(`functions/src/members.js` 의 `archiveMember`)와 클라이언트 경로(규칙을 통과하는 5필드 write)를 같은 에뮬레이터에서 각각 실행하고 문서를 비교한다.

```text
SERVER result: {"ok":true,"memberId":"c1","revision":1,"state":"completed","replayed":false}
SERVER doc: {"name":"child","role":"child","gender":"unknown","user_id":null,"deleted_at":null,"created_at":"<Timestamp>","archived_by":"probe-server","deletion_reason":"memberArchived","updated_at":"<Timestamp>","archived_at":"<Timestamp>","revision":1}
CLIENT doc: {"name":"child","role":"child","gender":"unknown","user_id":null,"deleted_at":null,"created_at":"<Timestamp>","archived_by":"probe-client","deletion_reason":"memberArchived","revision":1,"updated_at":"<Timestamp>","archived_at":"<Timestamp>"}
KEYS equal: true
FIELD archived_at: server=timestamp client=timestamp
FIELD archived_by: server=string client=string
FIELD deletion_reason: server=string client=string equalValue=true
FIELD revision: server=number client=number equalValue=true
FIELD updated_at: server=timestamp client=timestamp
```

`archived_by` 값이 다른 것은 서버 경로와 클라이언트 경로를 서로 다른 가족(다른 uid)에서 실행했기 때문이다. 각 값은 자기 호출자의 uid와 같다.

키 집합과 타입은 같다. `archived_at`/`updated_at`은 각 커밋 시각의 Timestamp이고 두 실행이 약 1.4초 떨어져 있어 값 자체는 다르다. 앱과 함수 어디에도 멤버의 `archived_at`/`updated_at`을 정확히 비교하거나 정렬하는 소비자가 없다. `FamilyMemberInfo.isArchived` 는 null 여부이고(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift:54`), 서버의 `isTerminalMember` 도 null 여부다. `revision` 은 양쪽 모두 현재값+1이다. 필드 패리티는 성립한다.

주의: 비교 스크립트에서 Timestamp를 문자열화하면 둘 다 `[object Object]` 가 되므로, 원 로그의 `equalValue=true` 는 시각 값의 동등성을 뜻하지 않는다. 위 표는 타입만 비교한 것이다. `run-extra.log` 에 원문이 있다.

## 캐스케이드

Todo 아카이브 캐스케이드는 `onDocumentUpdated` 트리거의 상태 전이 조건으로만 발동한다 (`functions/src/index-notifications.js:105`: `before.archived_at == null && after.archived_at != null`). 클라이언트 write도 같은 전이를 만들므로 트리거 조건은 참이다. 실제 핸들러를 클라이언트 write가 만든 before/after 문서로 실행해 Todo가 아카이브되는지 확인한다.

```text
BEFORE archived_at: null
AFTER archived_at: [object Object] revision=1
TRIGGER predicate before.archived_at == null && after.archived_at != null: true
TRIGGER run result: {"recalc":{"state":"ignored"},"cascade":{"operationId":"operation-dfff...","affectedTodoIds":["t1","t2"],"state":"completed","restore":false}}
T1 after cascade: status=archived provenance={"member_id":"c1","operation_id":"operation-dfff..."}
T2 after cascade: status=archived provenance={"member_id":"c1","operation_id":"operation-dfff..."}
CASCADE PASS: true
```

클라이언트 write가 만든 실제 before/after 문서로 트리거 핸들러(`onMemberUpdatedEmulator.run`)를 실행했다. 두 pending Todo가 모두 `archived` 가 되고 `member_archive_provenance.member_id` 가 대상 멤버를 가리킨다. 트리거 조건은 문서 상태만 보므로 클라이언트 write로 우회할 수 없다. 규칙은 `archived_at` 을 timestamp로 강제하고 사전 상태가 null일 것을 요구하므로, 전이를 만들지 않는 아카이브는 불가능하다.

한계: Functions 에뮬레이터의 실제 이벤트 디스패치 대신 트리거 핸들러를 직접 호출했다. 디스패치 조건 자체는 `functions/src/index-notifications.js:105` 한 줄이고, 이 호출에 쓴 before/after는 에뮬레이터가 만든 실제 문서다.

## 판정

REFUTE MOVE

가장 강한 증거: 동일한 `departParent` 3-write 배치가 프로덕션 규칙에서 `allowed`, 설계 규칙에서 `denied` (`maximum of 1000 expressions to evaluate has been reached`). 규칙을 먼저 배포하면 부모의 가족 탈퇴 경로가 전부 실패한다.

## 스킵한 단계

- `how` 스킬의 explorer/explainer 위임: 이 워커는 서브에이전트를 쓸 수 없다(디스패치 지시). 직접 읽고 실행했다.
- Functions 에뮬레이터의 실제 트리거 디스패치: 에뮬레이터 기동 비용과 다른 레인 경합 때문에, 클라이언트 write가 만든 실제 before/after로 트리거 핸들러를 직접 실행했다. 트리거 조건 자체는 코드 한 줄로 고정되어 있다.
