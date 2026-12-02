# Todo·Guide 콜러블 이동 설계 (2026-11-13)

> 기준 커밋: `61157cd` (dev/build에서 분기한 `archtodos` 워크트리)
> 전제: 순수 리팩터링. 기능, UI, 데이터 형태를 바꾸지 않는다. 이 문서는 설계이며 프로덕션 코드를 바꾸지 않는다.
> throughput checkpoint: n/a, read-only design.

## 결론 요약

| 콜러블 | 판정 | 한 문장 이유 |
|---|---|---|
| `createCustomTodos` | MOVE | 제목·대상·창을 쓰는 일반 기능이고, iOS는 이미 `drainCustomTodoCreate`로 같은 문서를 Rules 아래 로컬 트랜잭션으로 쓴다. |
| `transitionTodoStatus` | MOVE | 필드 6개짜리 일반 상태 전환이고, iOS는 이미 `clientLifecycleMutation`으로 로컬 트랜잭션을 쓴다. |
| `unsubscribeGuide` | MOVE | 일반 구독 해지이며 로컬 쓰기로 같은 필드 집합을 만들 수 있다. Rules 분기 1개와 업그레이드 파이널라이저 가드에 의존한다. |
| `upgradeGuide` | KEEP | 최상위 `guides/{guideId}` 읽기와 `lifecycleOperations` 쓰기가 필요하고, Guide 항목과 아이 anchor로 Todo를 만드는 서버 소유 계산이다. |
| `resolveCustomTodoWindow` | KEEP | 해석 결과를 `customTodoReceipts`에 서버만 쓸 수 있게 남기고, 그 영수증이 Todo 생성 Rules의 유일한 창 증명이다. |
| `commitChainShift` | KEEP | 체인 범위를 쿼리·정렬로 고르고 여러 Todo를 원자적으로 갱신하는 서버 소유 계산이며, 시프트 무결성은 앱의 핵심 가치다. |
| `lifecycle` (index-shared) | KEEP, 인프라 | 독립 콜러블이 아니라 `archiveTodo`·`restoreTodo`·`hardDeleteExpiredTodo`의 공통 래퍼다. |

앱의 가치를 지키는 것은 `upgradeGuide`, `resolveCustomTodoWindow`, `commitChainShift` 셋이다. Guide 내용과 승인 버전, 퍼지 날짜 해석, 체인 시프트 범위 계산은 클라이언트가 위조하면 제품의 약속이 깨진다. 특히 시프트 무결성은 owner가 앱의 대표 강점으로 부르는 부분이므로 서버에 남긴다.

## 1. 콜러블별 판정 근거

### createCustomTodos: MOVE

- 서버 구현은 `functions/src/custom-todos.js:102`의 `createCustomTodos`다. 제목, 대상 Member, 핀 고정 창, 정렬 순서, 상태를 쓰는 일반 기능이다.
- iOS는 이미 서버 콜러블을 부르지 않는다. `TodoLifecycleAPIMethods.swift`의 `.customTodoCreate` 분기는 `invalidRequest("Custom Todo creation uses the Firestore transaction drain.")`를 던진다.
- 실제 쓰기는 `TodoRepositoryCustomTodoCreation.swift:10` → `TodoMutationQueueRepository.swift:137` `drainOperations` → `TodoRepositoryOperationTransactions.swift:11` `drainCustomTodoCreate` → 로컬 `runTransaction`이다.
- Rules도 이미 클라이언트 생성을 허용한다. `firestore.rules:715` `validCustomTodoCreate`가 영수증과 정규 Todo ID를 요구한다.
- 남은 서버 콜러블은 functions 통합 테스트만 호출한다. 앱 버전 하한이 지나면 삭제 대상이다.

### transitionTodoStatus: MOVE

- 서버 구현은 기준 커밋 `61157cd`의 `functions/src/todo-lifecycle.js` 28번 줄 `transitionTodoStatus`다(4526b3b4가 이 콜러블을 지웠다). `pending ↔ done`만 허용하고 6개 필드를 쓴다.
- iOS는 이미 로컬 트랜잭션을 쓴다. `TodoRepositoryClientLifecycle.swift:23` `clientLifecycleMutation`이 `.statusTransition`을 처리하고 `transitionFields`가 서버와 같은 필드를 만든다.
- `functions/src/index-todos.js:140`의 콜러블은 앱에서 호출되지 않는다. `TodoLifecycleAPIMethods.swift`도 이 경로를 거부한다.

### unsubscribeGuide: MOVE

- 서버 구현은 `functions/src/subscriptions.js:49`이다. 구독 문서 8개 필드를 갱신하고, 대기 중인 `lifecycleOperations` 문서가 있으면 `superseded`로 바꾼다.
- 교차 문서 쓰기 1개를 제외하면 나머지는 한 문서의 필드 갱신이므로 Rules로 표현할 수 있다.
- 앱은 `FamilyDataStoreLifecycleGuideMember.swift:6` → `TodoRepositoryGuideLifecycle.swift:13` → 구독별 `enqueueAndReplay`로 이미 의도를 로컬 큐에 남긴다. 지금은 drain이 콜러블을 호출한다.
- 업그레이드 파이널라이저는 이미 비활성 구독을 거부한다. `guide-upgrade-apply.js`의 finalize 단계에서 `subscription.active === false || subscription.unsubscribed_at != null`이면 `guide_upgrade_superseded`를 던진다. 그래서 `superseded` 표시를 클라이언트가 못 해도 데이터 결과는 같다.

### upgradeGuide: KEEP

세 가지가 클라이언트로 옮길 수 없다.

1. 최상위 `guides/{guideId}` 문서를 읽어 승인 버전과 해시를 검증한다 (`functions/src/guide-upgrade.js:37`, `approvedGuideVersion`). Rules에는 최상위 `guides` 규칙이 없고 family 하위 `guides`만 읽을 수 있다 (`firestore.rules:1499`). catch-all 규칙이 나머지를 거부한다.
2. `lifecycleOperations`를 만들고 청크로 갱신한다 (`guide-upgrade-apply.js`, `createLifecycleOperation`). Rules는 이 컬렉션을 `write: if false`로 막는다 (`firestore.rules`의 `match /lifecycleOperations/{operationId}` 블록).
3. Guide 항목, 아이 anchor, 발행 해시로 Todo 페이로드를 계산하고 `pending_generation`을 쓴다. `validGuideTodoCreate`도 `validTodoDetailsUpdate`도 `pending_generation`을 허용하지 않는다.

### resolveCustomTodoWindow: KEEP

- 서버는 같은 트랜잭션에서 권한을 확인하고 `family/{familyId}/customTodoReceipts/{todoId}`를 쓴다 (`functions/src/custom-todos.js:89`).
- Rules는 `customTodoReceipts`를 `write: if false`로 막고 (`firestore.rules:1526-1528`), Todo 생성은 영수증의 창 값과 Todo의 창 값이 정확히 같을 때만 허용한다 (`validCustomTodoCreate`).
- 영수증 쓰기를 열면 클라이언트가 스스로 창을 인증할 수 있다. 퍼지 날짜 해석이 제품 가치이므로 서버에 남긴다.

### commitChainShift: KEEP

- 서버는 `subscription_id`로 대기 중 Todo를 쿼리하고, 정렬한 뒤, 대상과 모드에 따라 시프트 범위를 고른다 (`functions/src/chain-shift.js:114`, `selectShiftScope`, `planChainShiftCommit`).
- Firestore Rules는 쿼리도 정렬도 못 한다. 개별 문서 `get`만 가능하므로 체인 범위를 재구성할 수 없다.
- 여러 Todo를 한 트랜잭션에서 개정(revision) 검사와 함께 갱신한다. 이 원자성과 범위 계산이 시프트 무결성의 본체다.

### lifecycle (index-shared): KEEP, 인프라

- `functions/src/index-shared.js:51`의 `lifecycleHandler(operation)`은 콜러블 이름이 없는 팩토리다. `archiveTodo`, `restoreTodo`, `hardDeleteExpiredTodo`를 감싸 인증, 입력 검증, 오류 매핑을 공유한다.
- 감싸는 작업의 판정은 따로다. `archiveTodo`와 `restoreTodo`는 이미 클라이언트 쓰기이므로 콜러블 export는 죽은 경로다. `hardDeleteExpiredTodo`는 30일 보관 정책과 `operationReceipts` 멱등 영수증, `todos` 삭제 금지에 의존하므로 KEEP이다.
- 따라서 래퍼 자체는 옮기지 않는다. `hardDeleteExpiredTodo`가 남는 한 유지하고, 나중에 그 작업까지 정리되면 함께 지운다.

## 2. MOVE 대상의 클라이언트 쓰기 경로

### 공통 관찰 지점

UI는 새 읽기를 추가하지 않는다.

- Todo 목록: `FamilyDataStore.startTodosListener`가 `TodoRepository.listenToTodos`를 구독한다 (`FamilyDataStore+Listeners.swift:52`, `TodoRepositoryTodoFetching.swift:37`). 이 리스너는 `family/{familyId}/todos`와 `family/{familyId}/guideSubscriptions` 두 컬렉션을 함께 본다.
- 구독 해지 상태: 같은 리스너의 `subscriptionListener`가 `guideSubscriptions` 스냅샷에서 `active == false`인 구독을 모아 Todo를 숨긴다 (`TodoRepositoryTodoFetching.swift`의 `inactiveSubscriptionID`).
- 큐 상태: `startMutationOperationsListener`가 `family/{familyId}/operations`를 구독해 대기·거부 상태를 UI에 전달한다 (`FamilyDataStore+Listeners.swift:75`).

### createCustomTodos

- Store: `FamilyDataStore.createCustomTodos(request:)` (`FamilyDataStoreCustomTodoCreation.swift:104`).
- Repository: `TodoRepository.createCustomTodos(familyId:request:)` (`TodoRepositoryCustomTodoCreation.swift:10`).
- 큐: `family/{familyId}/operations/{operationId}` 문서를 `enqueue`하고 `drainOperations`를 깨운다. operation 타입은 `customTodoCreate`다.
- 실행: `drainCustomTodoCreate`가 (a) 유효한 `customTodoReceipts/{todoId}`가 있으면 그 창을 재사용하고, (b) 없으면 `resolveCustomTodoWindow` 콜러블로 창을 받는다.
- 쓰기: `db.runTransaction`으로 `family/{familyId}/todos/{custom-<40 hex>}`를 만들고, 같은 트랜잭션에서 operation 문서를 `acknowledged`로 바꾼다. batch가 아니라 transaction인 이유는 operation 문서 읽기와 중복 Todo 확인이 필요해서다.
- 필드: `CustomTodoDocumentPlan.values` (`CustomTodoDocument.swift:21`)가 서버 객체와 같은 집합을 쓴다. `title`, `subject_kind`, `subject_member_id`, Guide 7필드 null, `shift_intent` pinned, `window_start`, `window_end`, `precision`, `due_at`, `status`, 수명 필드 null, `sort_order`, `created_at`, `updated_at`, `updated_by`.
- 얻는 것: 생성 시트가 탭 즉시 닫히고, 로컬 캐시에 먼저 보이며, 오프라인에서도 큐에 남는다. 단, 영수증이 없으면 창 해석 콜러블 1회는 남는다. 이 부분은 MOVE로 없어지지 않는다.

### transitionTodoStatus

- Store: `FamilyDataStore`의 토글 경로 (`FamilyDataStore+TodoToggle.swift:134`).
- Repository: `TodoRepository.toggleTodoStatus` (`TodoRepository.swift`).
- 큐: operation 타입 `statusTransition`을 `enqueue`하고 drain한다.
- 실행: `drainResolvedServerOperation`이 `clientLifecycleMutation`을 먼저 호출한다 (`TodoMutationQueueRepository.swift:266`).
- 쓰기: `db.runTransaction`으로 `family/{familyId}/todos/{todoId}`를 갱신한다 (`TodoRepositoryClientLifecycle.swift`의 `makeClientLifecycleTransactionBlock`).
- 필드: `status`, `completed_at`, `completed_by`, `occurred_on`, `updated_at`, `updated_by`.
- 얻는 것: 콜러블 왕복과 토큰 교환이 사라진다. 오프라인 큐와 거부 상태 표시는 기존 경로를 그대로 쓴다.

### unsubscribeGuide

- Store: `FamilyDataStore.unsubscribeGuide(_:)` (`FamilyDataStoreLifecycleGuideMember.swift:6`).
- Repository: `TodoRepository.unsubscribeGuide(familyId:guide:)` (`TodoRepositoryGuideLifecycle.swift:13`).
- 큐: 구독마다 operation 타입 `guideUnsubscribe`를 `enqueueAndReplay`한다. 구독 그룹 하나가 실패해도 나머지를 시도하고, 실패는 `GuideSubscriptionMutationFailure`로 모은다.
- 실행: drain에 `guideUnsubscribe` 클라이언트 분기를 추가한다. `clientLifecycleMutation`이 `nil`을 돌려주는 타입이므로, 같은 확장에 `clientGuideLifecycleMutation`을 두거나 `clientLifecycleMutation`이 구독 타입도 처리하게 넓힌다.
- 쓰기: `family/{familyId}/guideSubscriptions/{guideId}__{memberId}`에 `db.runTransaction`으로 쓴다. 트랜잭션 안에서 현재 `revision`을 읽어 1 증가시킨다.
- 필드: `active: false`, `unsubscribed_at`, `unsubscribed_by`, `pending_generation: null`, `pending_upgrade_to: null`, `pending_upgrade_hash: null`, `updated_at`, `revision`.
- 얻는 것: 구독 수만큼 콜러블을 부르던 왕복이 사라지고, 해지 후 Todo 숨김은 이미 구독 리스너가 처리한다.

## 3. Rules 변경

### todos/{todoId} (rules 1387-1402)

`transitionTodoStatus`와 `createCustomTodos` 모두 변경이 필요 없다.

- 상태 전환은 `validClientStatusTransition` (`firestore.rules:521`)이 이미 허용한다. 서버가 쓰는 6필드와 Rules의 diff 허용 목록이 정확히 같다. Rules는 `updated_at == request.time`, `completed_by == updated_by`, `activeParentMemberWriter`를 강제하고, 서버는 `assertTransactionAuthority`와 `actorMemberId`로 같은 조건을 강제한다. 제외할 필드는 없다.
- Custom Todo 생성은 `validCustomTodoCreate` (`firestore.rules:715`)가 이미 허용한다. ID 정규식, 영수증 일치, `sort_order == 9007199254740991`, Guide 7필드 null, `status == 'pending'`, `updated_by == currentUserMemberId()`를 강제한다.

권장 보강 1건. `validCustomTodoCreate`는 `isActiveParent(familyId)`만 보고 actor Member 문서의 역할과 `user_id`를 확인하지 않는다. 서버 `createCustomTodos`는 actor Member가 활성 부모인지 확인한다. 이동 전에 `activeParentMemberWriter(familyId, memberId)`를 조건에 추가하면 서버와 같은 권한 검사가 된다. 필드 집합은 바뀌지 않는다.

### guideSubscriptions/{subscriptionId} (rules 1403)

업데이트 허용 분기를 하나 추가한다.

```text
function validGuideUnsubscribe(familyId, subscriptionId) {
  let data = request.resource.data;
  let source = resource.data;
  return activeParentMemberWriter(familyId, data.unsubscribed_by)
    && subscriptionId == source.guide_id + '__' + source.subject_member_id
    && data.diff(source).affectedKeys().hasOnly([
      'active', 'unsubscribed_at', 'unsubscribed_by',
      'pending_generation', 'pending_upgrade_to', 'pending_upgrade_hash',
      'updated_at', 'revision'
    ])
    && data.active == false
    && data.unsubscribed_at == request.time
    && data.pending_generation == null
    && data.pending_upgrade_to == null
    && data.pending_upgrade_hash == null
    && data.revision is int
    && data.revision == source.get('revision', 0) + 1
    && data.updated_at == request.time;
}
```

`allow update`를 `validGuideSubscriptionResubscribe(familyId, subscriptionId) || validGuideUnsubscribe(familyId, subscriptionId)`로 넓힌다.

필드별 근거는 서버 코드와 1대1이다.

- `active: false`는 `subscriptions.js`의 같은 값이다. `TodoRepositoryTodoFetching`의 구독 리스너가 이 필드로 비활성 구독을 판정한다.
- `unsubscribed_at`은 서버의 `now`에 대응한다. Rules는 `request.time`으로 고정한다.
- `unsubscribed_by`는 서버의 `actorMemberId || "system"`에 대응한다. 앱 경로에는 항상 부모 Member가 있으므로 `activeParentMemberWriter`로 사람을 강제한다.
- `pending_generation`, `pending_upgrade_to`, `pending_upgrade_hash`의 null은 서버가 같은 트랜잭션에서 지우는 값이다.
- `revision`은 서버가 `Number(current.revision || 0) + 1`로 계산하는 유일한 숫자 필드다. Rules는 이전 문서를 읽을 수 있으므로 같은 계산을 표현할 수 있다.
- `updated_at`은 `request.time`이다.

제외해야 하는 필드는 `guide_id`, `guide_document_id`, `subject_kind`, `subject_member_id`, `anchor_ref`, `guide_version`, `guide_hash`, `active_generation`, `subscribed_at`, `approved_at`이다. 서버 해지 경로는 이 필드를 쓰지 않으므로 diff 허용 목록에 넣지 않는다. `activeChildMember`도 조건에 넣지 않는다. 서버 `unsubscribeGuide`는 아이의 활성 상태를 확인하지 않으므로, 넣으면 아카이브된 아이의 구독을 해지하지 못하는 동작 차이가 생긴다.

표현할 수 없는 것 하나. 서버는 대기 중 `lifecycleOperations/{operationId}`를 `superseded`로 바꾼다. Rules는 이 컬렉션을 `write: if false`로 막고 있으며 열지 않는다. 대신 `applyCriticalGuideUpgrade`의 finalize 단계가 `active === false` 또는 `unsubscribed_at != null`을 보고 `guide_upgrade_superseded`를 던진다. 데이터 결과는 같고, operation의 종료 상태만 `superseded` 대신 기존 실패 경로를 탄다.

### customTodoReceipts/{receiptId} (rules 1434)

변경 없음. `allow write: if false`를 유지한다.

이유는 `validCustomTodoCreate`가 영수증을 창의 유일한 증명으로 쓰기 때문이다. 쓰기를 열면 클라이언트가 임의의 `window_start`, `window_end`, `precision`, `due_at`으로 영수증을 만들고 Rules 검사를 통과할 수 있다. `createCustomTodos`를 MOVE해도 이 컬렉션은 건드리지 않는다.

### operations/{operationId}

변경 없음. `guideUnsubscribe`와 `customTodoCreate` 페이로드는 이미 허용된다 (`firestore.rules:821-882` `validCustomTodoCreateOperationPayload`, `validGuideUnsubscribeOperationPayload`). 이동은 operation 타입을 새로 만들지 않는다.

## 4. 이동 전에 필요한 동작 핀

기존 핀은 그대로 쓴다.

| 파일 | 핀 | 문서가 달라지면 실패하는 단언 |
|---|---|---|
| `ParentodoTests/Integration/TodoRepositoryLifecycleClientTransactionTests.swift` | `transitionUsesClientTransaction` | `status == "done"`, `completed_by == "parent-1"`, `occurred_on == "2026-11-07"`, `completed_at is Timestamp`, `api.applyCount == 0` |
| 같은 파일 | `archiveUsesClientTransaction`, `restoreUsesClientTransaction` | `previous_status`, `archived_by`, `pending_purge_at`, `completion_provenance is NSNull` |
| `ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` | `usableReceiptSkipsTheResolver` | Todo의 `window_start`, `window_end`, `precision`, `shift_intent.start`, `shift_intent.end`, operation `state == acknowledged` |
| `ParentodoTests/CustomTodoDocumentReadBackTests.swift` | 문서 역직렬화 | `todo.sortOrder == 9007199254740991`, 창과 `shiftIntent` 일치 |
| `ParentodoTests/CustomTodoPayloadEquivalenceTests.swift` | ID·창 동등성 | 정규 `todoId` 3개와 창 값 |

새로 필요한 핀.

1. `ParentodoTests/Integration/TodoRepositoryGuideUnsubscribeClientTransactionTests.swift`
   - 해지 후 `family/{familyId}/guideSubscriptions/{guideId}__{memberId}`를 읽는다.
   - 단언: `active == false`, `unsubscribed_at is Timestamp`, `unsubscribed_by == "parent-1"`, `pending_generation is NSNull`, `pending_upgrade_to is NSNull`, `pending_upgrade_hash is NSNull`, `revision == oldRevision + 1`, `updated_at is Timestamp`, `guide_version` 불변, `api.unsubscribeCount == 0`.
   - 이 단언이 실패하면 결과 문서가 서버 문서와 다르다.
2. 같은 파일에 업그레이드 경쟁 핀.
   - `guideUpgrade`를 큐에 넣은 뒤 해지하고 drain을 돌린다.
   - 단언: 구독의 `guide_version`이 올라가지 않고, operation이 `acknowledged`가 아니며, Todo의 `pending_generation`이 남지 않는다.
3. `CustomTodoDrainQueueProgressionTests.swift` 확장.
   - `createCustomTodos` 전체 경로를 실행하고 `api.createCustomTodosCount == 0`을 단언한다.
   - 문서 필드 맵 전체를 `CustomTodoDocumentPlan.values` 결과와 비교한다. `updated_by`, `sort_order`, Guide 7필드 null, 수명 필드 null이 하나라도 다르면 실패한다.
4. `scripts/verify/test-firestore-rules.js`에 Rules 핀 추가.
   - 허용: 활성 부모가 위 8필드만 써서 해지한다.
   - 거부: `guide_version`을 함께 쓰기, `unsubscribed_by`를 다른 Member로 쓰기, `revision`을 1보다 크게 증가시키기, 비활성 부모가 쓰기.

## 5. 서버 호출을 클라이언트 쓰기로 바꾸는 두 구조

### 후보 A. Store에서 직접 Rules 가드 트랜잭션

`FamilyDataStore` 메서드가 `TodoRepository` 메서드를 부르고, 그 메서드가 곧바로 `runTransaction`을 실행해 결과를 돌려준다. `TodoRepositoryClientLifecycle`의 현재 형태와 같다.

- 장점: 왕복이 가장 짧고, operation 문서가 없으며, 실패가 호출자에게 바로 온다.
- 단점: 오프라인 큐, 재시도, 거부 상태 리스너, 작업 이력이 없다. 세 이동 대상 모두 지금 그 의미를 UI에 약속하고 있다.

### 후보 B. Operation 큐 + drain

의도를 `family/{familyId}/operations/{operationId}`에 먼저 쓰고, drain이 클라이언트 트랜잭션을 실행한 뒤 operation을 `acknowledged`로 바꾼다. `TodoMutationQueueRepository`의 현재 형태와 같다.

- 장점: 오프라인, 재시도, 순서, 거부 표시, 기존 테스트 하네스를 그대로 쓴다. createCustomTodos와 transitionTodoStatus는 이미 이 구조다.
- 단점: 쓰기 1회와 ack 트랜잭션 1회가 더 든다. 실패가 비동기로 도착한다.

### 선택

셋 다 후보 B를 쓴다. 이유는 셋 다 이미 큐에 의도를 쓰고 있기 때문이다. 이동은 drain 안에서 콜러블 호출을 로컬 트랜잭션으로 바꾸는 일이지, 새 쓰기 경로를 만드는 일이 아니다. 후보 A는 토글처럼 동기 결과가 필요한 새 기능에는 맞지만, 지금 옮기는 경로에서는 오프라인·재시도 계약을 잃는다. 비용은 operation 문서 1회 쓰기와 ack 트랜잭션이고, 이는 이미 지불 중이다.

## 6. 위험과 순서

### 반드시 서버에 남는 것

- `upgradeGuide`: 최상위 Guide 읽기, 발행 해시 검증, `lifecycleOperations` 청크, `pending_generation` 쓰기.
- `resolveCustomTodoWindow`: 영수증 발급. Rules가 영수증 쓰기를 열면 창 인증이 무의미해진다.
- `commitChainShift`: 체인 범위 쿼리·정렬, 다중 문서 원자 갱신, 시프트 무결성.
- `hardDeleteExpiredTodo`: 파기 정책, 멱등 영수증, 삭제 금지 규칙.
- 서버 측 구조화 로그와 trace 상관관계. `logCallable`과 Cloud Functions 로그는 클라이언트 쓰기로 대체되지 않는다. 운영에서 호출 단위 추적이 필요하면 클라이언트 텔레메트리 이벤트를 따로 남기거나 콜러블을 유지해야 한다.

### 위험

1. 상태 전환의 stale 검사가 사라진다. 서버는 `expectedUpdatedAt`이 현재 `updated_at`과 다르면 `stale_updated_at`으로 거부한다. 현재 클라이언트 경로는 문서를 읽고 상태만 확인하며 개정 비교를 하지 않는다. 두 기기가 동시에 토글하면 마지막 쓰기가 이긴다. 이동을 동작 보존으로 만들려면 operation의 `expectedUpdatedAt`을 트랜잭션 안에서 현재 값과 비교해 같은 오류로 거부해야 한다. 이 핀을 먼저 추가한다.
2. 해지의 교차 문서 부수 효과가 사라진다. `lifecycleOperations`의 `superseded` 표시와 `logCallable` 로그가 줄어든다. 데이터 결과는 finalizer 가드로 같지만, 감사 추적은 다르다.
3. `unsubscribed_by`의 `"system"` 폴백은 클라이언트로 옮길 수 없다. 앱 경로에는 항상 부모 Member가 있으므로 실사용 영향은 없지만, 서버 스크립트가 만든 구독을 해지하는 경로가 있다면 확인이 필요하다.
4. 콜러블 삭제는 앱 버전 하한 이후다. 구버전 앱이 여전히 `createCustomTodos`와 `transitionTodoStatus`를 호출한다. 함수는 먼저 남겨 두고, 클라이언트 배포가 하한을 넘긴 뒤 export와 서버 코드를 지운다. `functions/test/dmv2-emulator.integration.test.js`가 두 콜러블을 직접 호출하므로 그 테스트도 같은 시점에 정리한다.
5. Custom Todo 생성은 창 해석 콜러블을 계속 부른다. 영수증이 있으면 생략되지만, 새 생성은 서버 왕복이 1회 남는다. 이 이동으로 없어지는 것은 생성 콜러블의 두 번째 왕복이다.
6. Rules 배포 순서가 중요하다. `validGuideUnsubscribe`를 먼저 배포하고, 그 다음 클라이언트 해지 쓰기를 배포한다. 반대 순서면 클라이언트 쓰기가 `permission-denied`로 거부된다.

### 순서

1. Rules에 `validGuideUnsubscribe`를 추가하고, 필요하면 `validCustomTodoCreate`의 actor 검사를 보강한다. `scripts/verify/test-firestore-rules.js`를 통과시킨다.
2. 새 통합 핀 3종과 Rules 핀을 추가한다. emulator suite를 통과시킨다.
3. 클라이언트 drain에 `guideUnsubscribe` 로컬 트랜잭션을 추가한다. 콜러블 호출은 그대로 두어 롤백 경로를 남긴다.
4. 상태 전환 트랜잭션에 `expectedUpdatedAt` 비교를 추가하고, stale 거부 핀을 통과시킨다.
5. 한 릴리스 관찰 후 구버전 하한이 지나면 `createCustomTodos`와 `transitionTodoStatus` export, 서버 트랜잭션, iOS API 메서드, functions 통합 테스트를 함께 삭제한다.
6. `unsubscribeGuide` 콜러블은 마지막 클라이언트가 로컬 쓰기로 바뀐 뒤 삭제한다. `resolveCustomTodoWindow`, `upgradeGuide`, `commitChainShift`, `hardDeleteExpiredTodo`는 삭제하지 않는다.

## 부록: 근거 위치

- 서버: `functions/src/custom-todos.js`, `todo-lifecycle.js`, `subscriptions.js`, `guide-upgrade.js`, `guide-upgrade-apply.js`, `chain-shift.js`, `index-todos.js`, `index-shared.js`.
- Rules: `parentodo-ios/firestore.rules`의 `validClientStatusTransition` (491), `validGuideSubscription*` (543-562), `validCustomTodoCreate` (658), `validCustomTodoCreateOperationPayload` (805), `todos` match (1387-1402), `guideSubscriptions` match (1403-1406), `lifecycleOperations` (1421-1423), `customTodoReceipts` (1434-1436).
- 클라이언트: `TodoRepositoryCustomTodoCreation.swift`, `TodoRepositoryOperationTransactions.swift`, `TodoRepositoryClientLifecycle.swift`, `TodoRepositoryGuideLifecycle.swift`, `TodoMutationQueueRepository.swift`, `TodoRepositoryTodoFetching.swift`, `FamilyDataStore+Listeners.swift`, `FamilyDataStoreLifecycleGuideMember.swift`, `CustomTodoDocument.swift`.
- 핀: `ParentodoTests/Integration/TodoRepositoryLifecycleClientTransactionTests.swift`, `CustomTodoDrainQueueProgressionTests.swift`, `CustomTodoDocumentReadBackTests.swift`, `CustomTodoPayloadEquivalenceTests.swift`, `scripts/verify/test-firestore-rules.js`.
