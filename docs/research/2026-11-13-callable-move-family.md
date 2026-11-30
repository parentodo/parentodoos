# 가족·구성원·초대 callable 이동 검토

<!-- cites-at: e4752bcd537bb6360b6d17ca8b127ce7fee74f2d -->

작성일 2026-11-13. 기준 커밋은 `dev/build` 61157cd다. 이 문서는 설계 검토이며 동작 계약이 아니다.

## 목표와 판정 기준

Cloud Functions의 목적은 핵심 도메인 로직을 리버스 엔지니어링에서 떼어 놓는 것이다. 가족 앱이라면 누구나 갖는 평범한 기능은 앱이 Firestore 로컬 스냅샷으로 직접 쓰는 편이 낫다. 이 이동은 동작 보존 리팩터다. 기능, UI, 데이터 형태는 바뀌지 않는다.

판정 기준은 하나다. 그 callable이 클라이언트에게 맡기면 안 되는 불변식을 담고 있으면 서버에 남긴다. 불변식을 Firestore Rules로 표현할 수 없으면 서버에 남긴다. 표현할 수 있고, 바이너리를 읽는 사람이 얻을 것이 없으면 앱으로 옮긴다.

## 판정 요약

| callable | 판정 | 이유 |
|---|---|---|
| `createFamilyInvite` | KEEP | 6자리 short code는 모든 가족에 걸쳐 유일해야 하는데, Rules는 컬렉션 그룹 쿼리와 전역 `inviteShortCodes` 색인 쓰기를 검증할 수 없다. |
| `lookupFamilyInvite` | KEEP | 토큰 조회는 모든 가족의 invite를 가로지르는 collection-group 읽기다. 허용하면 로그인한 사용자가 모든 invite를 나열해 아무 가족에나 들어갈 수 있다. 10분 20회 쿼터도 Rules로 표현할 수 없다. |
| `acceptJoinFamily` | KEEP | invite 문서의 경로를 아는 쓰기는 invite 갱신 하나뿐이라, family/user/member 쓰기 규칙이 "초대를 소비했다"를 증명할 수 없다. 초대 없이 가족에 추가되는 구멍이 생긴다. |
| `archiveMember` | MOVE | 서버 로직은 member 문서 한 개에 다섯 필드를 쓰는 것뿐이다. Todo 아카이브 캐스케이드는 callable이 아니라 `onDocumentUpdated` 트리거가 한다. |
| `restoreMember` | KEEP | `restoreTodos: true` 경로는 chunked lifecycle operation으로 여러 Todo를 복원한다. 앱의 유일한 호출자는 항상 true를 넘긴다. Rules는 이 원자성과 재개 가능성을 표현할 수 없다. |

## 1. callable별 근거

### 1.1 `createFamilyInvite`: KEEP

서버 구현은 `functions/src/invites.js:13-68`이다.

- 토큰은 `crypto.randomBytes(32).toString("base64url")`로 만든다 (`functions/src/invites.js:5-7`).
- short code는 `crypto.randomInt(0, 1_000_000)`을 6자리로 채운다 (`functions/src/invites.js:9-11`).
- 충돌 검사는 invite 문서, 전역 `inviteShortCodes/{shortCode}` 문서, 모든 가족의 invite를 훑는 collection-group 쿼리를 함께 본다 (`functions/src/invites.js:28-37`).
- 충돌이면 최대 32번 다시 시도한다 (`functions/src/invites.js:20-64`).
- 쓰기는 `inviteShortCodes/{shortCode}` (`functions/src/invites.js:39-43`)와 `family/{familyId}/invites/{token}` (`functions/src/invites.js:44-54`) 두 곳이다.

Rules는 특정 경로의 `get`/`exists`만 볼 수 있고 쿼리를 실행할 수 없다. 전역 색인 컬렉션 `inviteShortCodes`는 현재 어떤 규칙도 없어서 마지막 deny-all에 걸린다 (``parentodo-ios/firestore.rules` at e4752bcd, line 1552-1553`). 클라이언트에 이 컬렉션의 create를 열면 다른 가족의 코드를 선점하거나 충돌시킬 수 있다. 컬렉션 그룹 유일성 검사는 더더욱 표현할 수 없다. 초대 링크의 short code가 다른 가족과 겹치면 `lookupFamilyInvite`는 색인 문서 하나만 찾으므로 한쪽 초대는 영원히 도달 불가능해진다. 이것은 데이터 정합성 손실이고, Rules로 막을 수 없다.

### 1.2 `lookupFamilyInvite`: KEEP

서버 구현은 `functions/src/invites.js:107-135`이다.

- 토큰 조회는 `db.collectionGroup("invites").where("token", "==", token)`이다 (`functions/src/invites.js:114`).
- short code 조회는 전역 `inviteShortCodes/{shortCode}` 문서를 읽는다 (`functions/src/invites.js:118-124`).
- `used !== false`이거나 만료면 찾지 못한 것으로 답한다 (`functions/src/invites.js:130-132`).
- 호출 전에 사용자별 쿼터를 소비한다 (`functions/src/invites.js:88-105`). 창은 10분, 한도는 20회다.

Rules로 토큰 조회를 허용하려면 `/databases/{db}/documents/{path=**}/invites/{inviteId}`에 `list`를 열어야 한다. 그러면 로그인한 사용자가 `collectionGroup("invites")`를 필터 없이 질의해 모든 가족의 토큰과 short code를 읽을 수 있다. 그 값으로 아무 가족에나 들어갈 수 있으므로 이는 권한 상승이다. 컬렉션 그룹 규칙은 쿼리 필터를 강제할 수 없다. short code 색인을 읽게 하는 것도 같은 문제다. 쿼터는 읽기 요청에서 다른 문서를 트랜잭션으로 갱신하는 동작이라 Rules로 옮길 수 없다.

### 1.3 `acceptJoinFamily`: KEEP

서버 구현은 `functions/src/invites.js:138-210`이다. 한 트랜잭션에서 다음을 검사하고 쓴다.

- 요청자와 `userId`가 같아야 한다 (`functions/src/invites.js:147`).
- 가족이 존재하고 삭제되지 않았어야 한다 (`functions/src/invites.js:154-156`).
- invite가 미사용이고 만료 전이어야 한다 (`functions/src/invites.js:157-161`).
- 사용자에게 `family_id`가 없어야 한다 (`functions/src/invites.js:162-163`).
- 가족 배열 세 개를 갱신하고 (`functions/src/invites.js:165-170`), 부모 member와 자식 member들을 만들고 (`functions/src/invites.js:171-192`), 사용자 문서를 연결하고 (`functions/src/invites.js:193-197`), invite를 소비한다 (`functions/src/invites.js:198-202`).

이 동작은 원자적이고 일회용이다. 문제는 Rules의 참조 방향이다. Firestore Rules에서 한 쓰기의 규칙은 경로로 알 수 있는 문서만 `get`/`getAfter`로 검사할 수 있다.

- invite 갱신 쓰기의 경로에는 `familyId`와 `inviteToken`이 있다. 그래서 이 규칙은 `getAfter`로 사용자, 가족, 부모 member의 상태를 검사할 수 있다.
- 반대로 family, user, member 쓰기의 경로에는 invite id가 없다. 데이터 형태에도 invite id를 담는 필드가 없다. 그래서 이 쓰기들의 규칙은 "어떤 invite가 소비됐다"를 증명할 수 없다.

family와 member에 새 join 분기를 열면, 그 분기는 invite를 전혀 건드리지 않고도 만족된다. 수정된 클라이언트가 아는 familyId에 자기 자신을 추가할 수 있다. 이것은 초대 없이 가족에 들어가는 권한 상승이다. Rules로 이 구멍을 막으려면 invite id를 user나 family 문서에 복제해야 하는데, 그것은 데이터 형태 변경이다.

일회용 경쟁 자체는 표현할 수 있다. invite 갱신 규칙에서 `resource.data.used == false`를 요구하면 동시 수락 두 건 중 하나만 커밋된다. 하지만 위의 경로 문제 때문에 전체 흐름은 표현할 수 없다.

### 1.4 `archiveMember`: MOVE

서버 구현은 `functions/src/members.js:24-59`이다.

- 트랜잭션에서 권한을 확인하고 (`functions/src/members.js:30`), member를 읽는다 (`functions/src/members.js:30`).
- 없으면 `member_not_found`, 부모면 `member_not_archivable`이다 (`functions/src/members.js:31-33`).
- 이미 아카이브됐으면 쓰기 없이 성공을 돌려준다 (`functions/src/members.js:34-42`).
- `revision`을 1 올리고 (`functions/src/members.js:43`), 다섯 필드를 쓴다 (`functions/src/members.js:44-50`).

Todo 아카이브 캐스케이드는 이 callable에 없다. `functions/src/index-notifications.js:112-119`의 `onDocumentUpdated` 트리거가 `archived_at`이 null에서 timestamp로 바뀌는 것을 보고 `cascadeMemberArchive`를 호출한다 (`functions/src/member-triggers.js:22-24`). 따라서 member 문서 쓰기만 앱으로 옮겨도 캐스케이드는 그대로 동작한다.

이 쓰기는 문서 하나, 필드 다섯 개다. Rules의 `isActiveParent` 게이트와 `hasOnly` 목록으로 충분히 표현된다. 바이너리를 읽는 사람이 얻는 로직은 revision 증가뿐이고, 그 규칙은 Rules에 그대로 적힌다.

### 1.5 `restoreMember`: KEEP

서버 구현은 `functions/src/members.js:60-234`이다.

- `restoreTodos: false` 분기는 member 문서만 되돌린다 (`functions/src/members.js:73-117`).
- `restoreTodos: true` 분기는 operation 재생을 확인하고 (`functions/src/members.js:122-137`), member revision을 검사하고 (`functions/src/members.js:144-150`), provenance가 맞는 Todo를 모아 (`functions/src/members.js:152-156`), lifecycle operation을 만들고 (`functions/src/members.js:157-165`), 청크 단위로 Todo를 복원하고 (`functions/src/members.js:167-222`), 마지막에 member를 되돌린다 (`functions/src/members.js:199-219`).

`lifecycleOperations` 컬렉션은 클라이언트 쓰기가 금지되어 있다 (`parentodo-ios/firestore.rules:1507-1510`). 이 컬렉션이 재개 가능성과 멱등성을 담당한다. 클라이언트 배치는 500 쓰기 한도에 걸리고 중간 실패를 재개할 수 없다. 앱의 유일한 호출자는 항상 `restoreTodos: true`를 넘긴다 (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift`의 `FamilyDataStore.restoreMember`, `parentodo-ios/Parentodo/Sources/Views/Setting/SettingView+Rows.swift:19`). false 분기만 옮기면 사용자 이득이 없는 분기 API가 생긴다.

## 2. `archiveMember` 이동 설계

### 2.1 클라이언트 쓰기 경로

저장소는 `FamilyRepository`다. 프로토콜 시그니처는 그대로 둔다 (`parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift:70`). 구현은 `parentodo-ios/Parentodo/Sources/Repositories/FamilyMembership.swift:21-38`의 HTTP 본문을 아래 트랜잭션으로 바꾼다.

- 경로: `family/{familyId}/members/{memberId}`.
- 방식: `db.runTransaction`. 같은 파일의 `departParent`가 이미 이 패턴을 쓴다 (`parentodo-ios/Parentodo/Sources/Repositories/FamilyMembership.swift:64-79`).
- 단계:
  1. `transaction.getDocument(memberRef)`로 현재 member를 읽는다.
  2. `archived_at`이 이미 Timestamp이면 쓰기 없이 반환한다. 서버의 재생 경로와 같다 (`functions/src/members.js:34-42`).
  3. `revision`은 읽은 값에 1을 더한다. 값이 없으면 1이다.
  4. 다섯 필드를 `transaction.updateData`로 쓴다.
- 다른 문서는 쓰지 않는다. Todo 캐스케이드는 기존 트리거가 맡는다.

| 필드 | 값 | 서버 근거 |
|---|---|---|
| `archived_at` | `FieldValue.serverTimestamp()` | `functions/src/members.js:45` |
| `archived_by` | 호출자 uid | `functions/src/members.js:46` |
| `deletion_reason` | 화면이 넘긴 reason | `functions/src/members.js:47` |
| `revision` | 현재 값 + 1 | `functions/src/members.js:43,48` |
| `updated_at` | `FieldValue.serverTimestamp()` | `functions/src/members.js:49` |

`FamilyDataStore.archiveMember`는 바뀌지 않는다 (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift:30-48`). 저장소 호출 뒤에 `members`와 `todos`를 낙관적으로 갱신하는 기존 코드가 그대로 동작한다.

### 2.2 Rules 허용 목록

변경 대상은 `parentodo-ios/firestore.rules`의 members 블록과 member 검증 함수다. invites 블록 (`parentodo-ios/firestore.rules:1536-1540`)과 family 블록 (`parentodo-ios/firestore.rules:1452-1459`)은 바뀌지 않는다.

먼저 `validMember`의 `hasOnly` 목록에 `revision`을 넣는다 (`parentodo-ios/firestore.rules:1103-1115`). 서버가 이미 이 필드를 쓰지만 Admin SDK는 규칙을 우회하므로 지금 목록에 없다. 클라이언트 쓰기에는 필요하다.

```diff
 function validMember(data) {
   return data.keys().hasOnly([
       'name', 'role', 'gender', 'birth_date', 'is_born', 'anchors', 'user_id',
       'archived_at', 'archived_by', 'deletion_reason',
+      'revision',
       'deleted_at', 'scheduled_hard_delete_at',
       'created_at', 'updated_at'
     ])
```

`validMemberSafeUpdate`의 diff 목록에는 `revision`을 넣지 않는다 (`parentodo-ios/firestore.rules:1060-1065`). 그래야 일반 member 편집이 revision을 건드리지 못한다.

새 헬퍼 두 개를 member 검증 함수 옆에 둔다.

```text
function isActiveParentActor(familyId) {
  return isActiveParent(familyId)
    && isAuthenticatedMemberWriter(familyId, currentUserMemberId())
    && get(memberPath(familyId, currentUserMemberId())).data.role == 'parent'
    && get(memberPath(familyId, currentUserMemberId())).data.get('archived_at', null) == null
    && get(memberPath(familyId, currentUserMemberId())).data.get('deleted_at', null) == null;
}

function validClientMemberArchive() {
  return validMember(request.resource.data)
    && resource.data.role != 'parent'
    && resource.data.get('deleted_at', null) == null
    && resource.data.get('archived_at', null) == null
    && request.resource.data.archived_at is timestamp
    && request.resource.data.archived_by == request.auth.uid
    && request.resource.data.deletion_reason is string
    && request.resource.data.deletion_reason.size() > 0
    && request.resource.data.revision == resource.data.get('revision', 0) + 1
    && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
      'archived_at', 'archived_by', 'deletion_reason', 'revision', 'updated_at'
    ]);
}
```

`isActiveParentActor`는 서버의 권한 검사와 맞춘다. `assertTransactionAuthority`는 활성 부모 목록, 사용자와 actor member의 연결, actor의 parent 역할과 미아카이브 상태를 본다 (`functions/src/adapter-core.js:24-29`). `isActiveParent`만 쓰면 이 중 일부가 빠진다. 기존 member 편집 규칙은 `isActiveParent`만 쓰지만, 이번 새 분기는 서버와 같은 강도로 맞춘다.

members의 update 허용 목록은 다음과 같이 된다 (`parentodo-ios/firestore.rules:1472-1479`).

```diff
         allow update: if (
             isActiveParent(familyId)
             && validMemberSafeUpdate()
           )
+          || (isActiveParentActor(familyId) && validClientMemberArchive())
           || validSelfParentDepartureMemberUpdate(familyId, memberId);
```

새 분기가 허용하는 `hasOnly` 키는 정확히 다섯 개다. `archived_at`, `archived_by`, `deletion_reason`, `revision`, `updated_at`. 다른 필드는 `validClientMemberArchive`의 diff 검사가 거부한다.

### 2.3 서버 필드와의 동등성

클라이언트가 서버와 다르게 쓸 수 있는 필드는 없다.

- 쓰는 필드 집합은 위 다섯 개로 고정된다. diff `hasOnly`가 다른 필드를 막는다.
- `archived_by`는 `request.auth.uid`만 허용된다. 화면이 다른 uid를 넘겨도 규칙이 거부한다.
- `revision`은 현재 값 + 1만 허용된다. 클라이언트가 임의 값을 넣을 수 없다.
- `role`, `deleted_at`, `archived_at`의 사전 상태를 검사한다. 부모 아카이브와 중복 아카이브를 막는다.
- `archived_at`과 `updated_at`은 서버의 callable 시각 대신 커밋 시각이 된다. 둘 다 Timestamp이고, 이 값을 정확히 비교하는 소비자는 없다. `revision`은 이 시각에 의존하지 않는다. 클라이언트가 `FieldValue.serverTimestamp()`를 쓰므로 기기 시계 오차도 들어오지 않는다.

### 2.4 얻는 것과 기존 리스너

`archiveMember`는 설정 화면의 구성원 행에서 호출된다 (`parentodo-ios/Parentodo/Sources/Views/Setting/SettingView+Sections.swift:25`, `parentodo-ios/Parentodo/Sources/Views/Setting/SettingView+Rows.swift:4-10`). 지금은 Cloud Functions 왕복이 필요하다. 이동하면 Firestore SDK 쓰기가 되므로 함수 콜드 스타트와 callable 전송이 사라진다. 로컬 캐시에도 즉시 반영된다.

새 읽기나 리스너는 없다. member 목록은 `FamilyDataStore.loadFamilyData`가 한 번 가져오고 (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Listeners.swift:33-49`), 저장소의 `fetchMembers`가 그 경로다 (`parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift:181-208`). 실시간 표면은 Todo 리스너 하나다 (`startTodosListener`). 아카이브로 바뀌는 Todo는 기존 서버 트리거가 만들어 내고, 그 변경은 이 리스너로 온다. 저장소는 이미 `members`와 `todos`를 낙관적으로 갱신하므로 추가 읽기도 없다.

## 3. 행동 핀

이동 전에 두 개의 핀이 필요하다. 둘 다 지금 서버 동작을 고정하고, 이동 후에도 같은 문서 형태를 요구한다.

### 3.1 저장소 통합 핀

파일은 `parentodo-ios/ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift`다. 기존 invite/join 테스트와 같은 에뮬레이터 픽스처를 쓴다 (`parentodo-ios/ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift:194-339`).

테스트 이름은 `archiveMemberWritesServerShape`로 둔다. 단언은 다음과 같다.

- 가족과 자식 member를 만든 뒤 `repo.archiveMember(familyId:memberId:userId:reason: "memberArchived")`를 호출한다.
- member 문서를 다시 읽어 추가된 키 집합이 정확히 `archived_at`, `archived_by`, `deletion_reason`, `revision`, `updated_at`임을 확인한다.
- `archived_at`은 Timestamp, `updated_at`은 Timestamp, `archived_by == uid`, `deletion_reason == "memberArchived"`, `revision == 1`을 확인한다.
- 기존 `name`, `role`, `birth_date`가 그대로임을 확인한다.

이 테스트는 지금 callable에 대해 통과한다. 이동 후 같은 테스트가 새 쓰기 경로에 대해 통과해야 한다. 필드 집합이나 값이 달라지면 실패한다.

### 3.2 Rules 핀

파일은 `scripts/verify/rules-test-families.js`다. 하네스는 `scripts/verify/rules-test-harness.js`의 `commit`, `expectAllowed`, `expectDenied`, `seedAdmin`, `readAdmin`을 쓴다.

추가할 케이스는 다음과 같다.

- 허용: 활성 부모가 자식 member에 정확히 다섯 필드를 쓰고 `revision`을 현재 값 + 1로 올린다. `expectAllowed` 뒤 `readAdmin`으로 키 집합과 값을 확인한다.
- 거부: `revision`을 2 올린다.
- 거부: `archived_by`를 다른 uid로 쓴다.
- 거부: `deletion_reason`이 빈 문자열이다.
- 거부: 여섯 번째 키를 함께 쓴다. 예를 들어 `user_id`.
- 거부: `role`이 parent인 member를 아카이브한다.
- 거부: 활성 부모가 아닌 사용자가 쓴다.
- 거부: 이미 아카이브된 member를 다시 아카이브한다.

이 핀은 규칙이 느슨해지거나 새 분기가 깨지면 실패한다.

이 레인에서는 두 핀을 작성하지 않는다. Rules 핀은 규칙 변경 전에는 실패하고, 통합 핀은 빌드 슬롯과 에뮬레이터가 필요하다. 이 레인은 프로덕션 코드를 바꾸지 않으므로 실패하는 테스트를 남기지 않는다. 구현 레인은 규칙 변경과 같은 커밋에서 3.2를, 클라이언트 교체 전에 3.1을 넣는다.

## 4. 메커니즘 후보와 선택

| 후보 | 구조 | 장점 | 단점 |
|---|---|---|---|
| A. store 소유 쓰기 | `FamilyDataStore.archiveMember`가 직접 트랜잭션을 만들고 필드를 쓴다. | 호출 지점이 한 곳이고 UI 상태 갱신과 쓰기가 한 함수에 모인다. | Store가 Firebase를 알게 되어 현재 계층이 깨진다. Store는 Foundation만 쓴다. 테스트 더블로 고정하기 어렵다. |
| B. repository 통과 쓰기 | `FamilyRepository.archiveMember`의 HTTP 본문만 트랜잭션으로 바꾼다. | 호출자 변경이 0이다. Firebase 경계가 저장소에 남는다. 기존 `departParent`와 `createFamily`가 같은 패턴이다. 통합 핀이 저장소를 직접 겨냥한다. | 서버 필드 형태를 저장소에 복제한다. callable을 지울 때까지 두 곳에 같은 모양이 있다. |

선택은 B다. 가장 작은 diff이고, Firebase 의존을 저장소에 가두며, 호출자와 UI를 건드리지 않는다. 서버 필드 복제는 callable을 제거할 때 함께 사라진다. 그때까지는 이 문서의 필드 표가 두 구현의 계약이다.

## 5. 위험과 순서

1. Rules가 먼저다. 새 분기는 추가적이므로 앱이 아직 callable을 써도 동작이 바뀌지 않는다. Rules를 배포한 뒤 클라이언트를 바꾼다.
2. 클라이언트 변경은 저장소 메서드 하나다. 통합 핀을 먼저 넣고, 교체 후 같은 핀이 통과하는지 본다.
3. `validMember`에 `revision`을 넣지 않으면 새 아카이브 쓰기는 전부 permission-denied가 된다. 규칙 변경과 핀을 같은 커밋에 둔다.
4. callable은 당분간 배포 상태로 둔다. 최소 지원 앱 버전이 새 경로를 쓰기 전에 `archiveMember`를 지우면 구버전 앱이 깨진다.
5. 레인이 나뉘면 순서가 중요하다. 클라이언트가 먼저 나가면 모든 아카이브가 403이 된다. 규칙이 먼저 나가면 무해하다. 규칙과 클라이언트를 서로 다른 레인에 두더라도 배포 순서를 규칙 먼저로 고정한다.
6. 이 선행 결함은 #126에서 고쳤다. `TodoRepository.fetchMembers`는 이제 `revision`을 매핑한다 (`decodeMember`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryMapping+Feature.swift:90`). `restoreMember`는 store가 가진 Member의 revision을 `expectedMemberRevision`으로 보낸다 (`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift`의 `FamilyDataStore.restoreMember`). 아카이브와 복원 뒤에 store는 서버에서 Member를 다시 읽는다. 다시 읽기에 실패하면 다음 복원 전에 서버에서 먼저 읽고, 그 읽기도 실패하면 복원을 보내지 않는다. 서버는 기대값 또는 기대값+1만 받아들인다 (`functions/src/members.js`의 `restoreMember` stale gate). 이번 이동은 이 계약을 바꾸지 않는다. 아카이브 트랜잭션이 문서에서 현재 revision을 직접 읽기 때문이다.
7. Todo 캐스케이스 지연은 그대로다. callable을 쓰든 클라이언트가 쓰든 트리거가 비동기로 처리한다. 아카이브 직후의 Todo 상태는 지금과 같은 트리거 지연을 갖는다.
8. 롤백은 쉽다. 규칙 새 분기는 추가적이라 남겨도 무해하다. 저장소 메서드를 callable 구현으로 되돌리면 이전 동작으로 복귀한다.

## 6. 규칙으로 표현할 수 없어 callable로 남는 것

- `lookupFamilyInvite`: 모든 가족을 가로지르는 토큰 조회와 사용자별 쿼터.
- `createFamilyInvite`: 전역 short code 유일성과 전역 색인 쓰기.
- `acceptJoinFamily`: membership 쓰기 경로가 invite id를 알 수 없어 일회용 초대 게이트를 증명할 수 없다.
- `restoreMember`: Todo 복원을 담는 chunked lifecycle operation과 그 재개 가능성.

## 부록: 확인한 파일

- `functions/src/invites.js`
- `functions/src/members.js`
- `functions/src/index-invites.js`
- `functions/src/index-members.js`
- `functions/src/index-notifications.js`
- `functions/src/adapter-core.js`
- `functions/src/member-cascade.js`
- `parentodo-ios/firestore.rules`
- `parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift`
- `parentodo-ios/Parentodo/Sources/Repositories/FamilyMembership.swift`
- `parentodo-ios/Parentodo/Sources/Repositories/FamilyInvite.swift`
- `parentodo-ios/Parentodo/Sources/Repositories/FamilyDeletionLifecycle.swift`
- `parentodo-ios/Parentodo/Sources/Repositories/FamilyCreation.swift`
- `parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift`
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift`
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Listeners.swift`
- `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift`
- `parentodo-ios/Parentodo/Sources/ViewModels/OnboardingFlowViewModel.swift`
- `parentodo-ios/Parentodo/Sources/ViewModels/SettingViewModel.swift`
- `parentodo-ios/ParentodoTests/Integration/FamilyRepositoryIntegrationTests.swift`
- `scripts/verify/rules-test-families.js`
- `scripts/verify/rules-test-invites.js`
- `scripts/verify/rules-test-harness.js`
