# unsubscribeGuide 콜러블 이동: 적대적 검증 (2026-11-13)

> 대상: `docs/research/2026-11-13-callable-move-todos.md`의 `unsubscribeGuide` 절 (MOVE 판정과 "finalizer 가드가 superseded를 대체한다"는 근거)
> 기준: 워크트리 `attacktodos`, dev/build `61157cd`에서 분기
> 환경: Firestore 8120 / Auth 9139 (에뮬레이터 오프셋 40), 프로젝트 `parentodo-4e4c6`
> probes: `.probe-unsubscribe/` (gitignore, 커밋하지 않음). 함수 코드는 워크트리의 `functions/src`를 그대로 require했고, `firebase-admin`만 primary checkout의 `functions/node_modules`를 `NODE_PATH`로 읽었다.
> throughput checkpoint: n/a, read-only investigation.

## 판정

**REFUTE MOVE.**

가장 강한 증거: 클라이언트 쓰기로 해지한 뒤 파이널라이저가 진행하면, 비활성 구독의 Todo 501개 중 398개가 v2로 커밋된 뒤에야 가드가 `guide_upgrade_superseded`를 던진다. 서버 경로의 superseded 쓰기는 같은 `lifecycleOperations` 문서를 잠그므로 이 순서가 만들어지지 않는다.

## Finding 1. 파이널라이저 가드는 페이지 단위라서 superseded 표시를 대체하지 못한다

### 명령

```bash
cd /Volumes/Build/Worktrees/attacktodos
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-race.js
```

프로브는 Guide 항목 501개짜리 업그레이드를 시작하고, 파이널라이저의 첫 페이지 직전에 (`anchorHooks.guideFinalizerPage`, cursor 0) 다른 Firestore 클라이언트로 해지를 주입한다. old는 `unsubscribeGuide` 서버 함수, new는 설계의 8필드 클라이언트 트랜잭션이다.

### 출력

```json
{
  "old": {
    "innerError": "10 ABORTED: Transaction lock timeout.",
    "error": null,
    "operation": [{ "state": "completed", "cursor": 502, "finalize_cursor": 398 }],
    "subscription": { "active": true, "guide_version": 2, "pending_generation": null, "unsubscribed_at": null },
    "todoCount": 501, "finalisedTodos": 501, "pendingTodos": 0
  },
  "new": {
    "innerError": null,
    "error": "guide_upgrade_superseded",
    "operation": [{ "state": "finalizing", "cursor": 502, "finalize_cursor": 398 }],
    "subscription": { "active": false, "guide_version": 1, "pending_generation": null, "unsubscribed_at": "2026-11-13T11:02:03.616Z" },
    "todoCount": 501, "finalisedTodos": 398, "pendingTodos": 103, "hiddenTodos": 103
  }
}
```

### 왜 주장이 깨지는가

가드는 `finalize` 페이지 안에서 `subscription:` 엔트리를 만났을 때만 던진다 (`functions/src/guide-upgrade-apply.js:254-280`). 엔트리는 정렬되어 있고 `subscription:`은 `guide-...__child__item-...` Todo ID보다 뒤에 온다. 그래서 첫 페이지(398개)는 Todo만 담고 커밋되며, 두 번째 페이지에서야 가드가 던진다. 그 결과 비활성 구독의 Todo 398개가 새 버전 페이로드로 확정되고, 103개는 hidden 상태로 남는다.

> 갱신(2026-11-26): 위 문단은 2026-11-13 기록이라 그대로 둔다. 가드 코드는 지금도 있다(`functions/src/guide-upgrade-apply.js:276-280`. 이 문서가 인용한 315-341에서 옮겨졌다). 다만 `86ae5057`(2026-11-25, owner 결정 F10 = A)부터 `applyCriticalGuideUpgrade`는 staging 전에 해지된 구독(`active: false` 또는 `unsubscribed_at`이 있음)을 뺀다(`guide-upgrade-apply.js:57-60`). 그래서 해지된 구독의 Todo가 일부만 새 버전으로 확정되는 398/103 결과는 더는 나오지 않는다. 이 문서의 프로브는 업그레이드 도중 클라이언트 쓰기로 해지를 주입했다. 그 클라이언트 경로는 채택되지 않았고, Rules는 지금도 클라이언트의 구독 update를 재구독으로만 허용한다(`parentodo-ios/firestore.rules:1497`). 업그레이드 도중의 해지는 위 문단 그대로 서버 경로에서 직렬화된다. 이 갱신은 코드를 읽고 쓴 것이며 프로브를 다시 돌리지 않았다. 규칙: SR-026.

서버 경로는 해지 트랜잭션이 같은 `lifecycleOperations` 문서를 읽고 쓴다 (`functions/src/subscriptions.js:71-98`). 파이널라이저 트랜잭션도 그 문서를 읽으므로 둘은 직렬화된다. 프로브에서 해지 트랜잭션이 `ABORTED`로 막힌 것이 그 증거다. 클라이언트 경로는 구독 문서만 쓰므로 그 직렬화 지점이 사라지고, 파이널라이저가 이미 지나간 페이지를 되돌리지 않는다.

주의: 프로브의 `ABORTED`는 파이널라이저 트랜잭션 안에서 다른 클라이언트로 해지를 주입해 만든 경합이다. 운영에서는 해지 트랜잭션이 재시도해서 finalizer 다음 트랜잭션 전에 커밋하면 superseded로 멈추고, 후에 커밋하면 업그레이드가 끝난 뒤 해지가 적용된다. 어느 쪽이든 "해지가 커밋된 뒤에 finalizer 페이지가 커밋된다"는 상태는 서버 경로에서 만들어지지 않는다. new 경로는 만들어진다.

## Finding 2. `expectedSubscriptionUpdatedAt` OCC 가드가 사라진다

### 명령

```bash
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-guard.js
```

같은 구독의 `updated_at`을 T2로 바꾼 뒤(재구독/다른 쓰기), 큐에 남아 있던 T0 기대값으로 해지를 적용한다. server는 실제 함수, client는 설계가 적은 "현재 revision을 읽어 1 증가" 트랜잭션이다.

### 출력

```json
"staleServer": { "error": "stale_subscription_updated_at", "active": true,  "unsubscribed_at": null, "revision": 2 },
"staleClient": { "error": null, "active": false, "unsubscribed_at": "2026-11-13T11:00:57.067Z", "revision": 3 },
"doubleServer": { "results": ["stale_subscription_updated_at", "ok"], "revision": 2 },
"doubleClient": { "results": ["ok", "ok"], "revision": 3 }
```

### 왜 주장이 깨지는가

앱은 operation 페이로드에 `expectedSubscriptionUpdatedAt: subscription.revisionDate`를 이미 넣는다 (`TodoRepositoryGuideLifecycle.swift:40`, `revisionDate`는 `updated_at`, `TodoRepositoryGuides.swift`의 `revisionDate`). 서버는 이 값이 현재 `updated_at`과 다르면 `stale_subscription_updated_at`으로 거부한다 (`functions/src/subscriptions.js:61-67`). 설계의 클라이언트 필드 목록에는 이 비교가 없고, 제안 Rules도 operation 문서를 읽지 않으므로 표현할 수 없다.

결과적으로 큐에 남은 오래된 의도가 재구독 이후에 재생되면 재구독을 조용히 되돌린다. 두 drain이 동시에 재생되면 둘 다 성공해 `revision`이 3이 된다. 설계가 스스로 추가한 핀("`revision == oldRevision + 1`")은 이 재생에서 실패한다.

수정은 작다. 트랜잭션 안에서 `current.updated_at`과 페이로드의 `expectedSubscriptionUpdatedAt`을 비교해 `stale`로 매핑하고, 이미 `active == false`면 성공으로 ack하면 된다. 서버 동작과 같아진다.

## Finding 3. operation 종료 상태 차이는 "상태만"이 아니다

```json
"OLD_OP": [{ "state": "superseded", "terminal_reason": "subscription_unsubscribed", "cursor": 4, "targetCount": 4 }],
"NEW_OP": [{ "state": "finalizing", "cursor": 4, "targetCount": 4 }]
```

해지 직후 서버 경로의 operation은 종료 상태이고 클라이언트 경로는 `finalizing`이다. 설계는 이것을 "종료 상태만 다르다"고 적었다. 그러나 이후 `claimLifecycleOperationChunk`는 `superseded`를 특별 취급하지 않으므로(`functions/src/lifecycle-operations-store.js:60-109`) 재호출 한 번에 superseded가 `finalizing`으로 되살아난다. 실제로 양쪽 모두 재호출에서 `guide_upgrade_superseded`를 던지고 `finalizing`으로 끝났다 (`probe-guard.js`의 `oldResumeError`/`newResumeError`). 즉 "종료 상태"는 한 번의 재시도로 사라진다. Finding 1과 합치면, 종료 상태 차이는 데이터 차이의 부수 증상이지 안전한 대체물이 아니다.

## 실패한 공격

### 필드 패리티: 같다

old와 new 해지 후 구독 문서의 키 집합이 정확히 같고, 값도 타임스탬프를 뺀 나머지가 같다.

```text
OLDKEYS active,anchor_ref,created_at,guide_hash,guide_id,guide_version,id,pending_generation,pending_upgrade_hash,pending_upgrade_to,revision,subject_kind,subject_member_id,subscribed_at,unsubscribed_at,unsubscribed_by,updated_at
NEWKEYS active,anchor_ref,created_at,guide_hash,guide_id,guide_version,id,pending_generation,pending_upgrade_hash,pending_upgrade_to,revision,subject_kind,subject_member_id,subscribed_at,unsubscribed_at,unsubscribed_by,updated_at
DIFF unsubscribed_at old= "2026-11-13T12:00:30.000Z" new= "2026-11-13T11:01:11.634Z"
DIFF updated_at      old= "2026-11-13T12:00:30.000Z" new= "2026-11-13T11:01:11.634Z"
```

여덟 필드를 모두 만들 수 있고, `unsubscribed_at`과 `updated_at`은 양쪽 모두 같은 값이다. `serverTimestamp` 정렬을 읽는 소비자는 찾지 못했다. iOS는 `unsubscribed_at`을 역직렬화와 null 검사에만 쓴다 (`TodoRepositoryGuides.swift:80`, `TodoRepositoryGuidesOperation+Feature.swift:201`). 필드 패리티 공격은 실패다.

### Rules 표현력: 보안 구멍은 없다

설계의 `validGuideUnsubscribe`를 `parentodo-ios/firestore.rules` 사본에 그대로 넣고 에뮬레이터로 실행했다.

```bash
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-rules.js
```

```text
allowExact              200
denyExtraField          403   (guide_version 함께 쓰기)
denyOtherMember         403   (unsubscribed_by를 다른 Member로)
denyRevisionJump        403   (revision 4)
denyCrossFamily         403   (다른 family의 구독)
denyActiveOnly          403   (active만 쓰기)
denyFixedTimes          403   (request.time이 아닌 고정 시각)
denyRevisionNotPlusOne  403
denyNoAuth              400   invalid jwt
allowStaleTimes         200   (기대 updated_at과 무관하게 통과)
```

허용 목록 밖 필드, 다른 가족 구독, `active`만 바꾸기, revision 점프는 모두 막힌다. 대신 `allowStaleTimes`가 200인 것이 Finding 2의 Rules 층 증거다. Rules는 operation 페이로드의 기대 시각을 볼 수 없으므로 이 가드는 클라이언트 트랜잭션에 넣어야 한다.

### 큐: 쓰기 유실과 거짓 성공은 막힌다, 중복 적용은 막히지 않는다

`drainResolvedServerOperation`은 쓰기 후 별도 트랜잭션으로 operation을 `acknowledged`로 바꾼다 (`TodoMutationQueueRepository.swift:261-291`). 쓰기가 커밋되고 ack가 실패하면 operation은 queued로 남아 재생되므로 유실은 없다. Rules가 거부하면 트랜잭션이 실패하므로 문서가 그대로인데 성공으로 보고하지도 않는다. 그러나 재생은 중복 적용된다(`doubleClient`: revision 3). "두 번 적용될 수 없다"는 설계 문구는 이 경로에서 거짓이다. 이 중복은 Finding 2의 OCC 누락으로 인한 것이다.

## 설계가 근거 없이 가정한 것

1. "finalizer가 비활성 구독을 거부하므로 데이터 결과가 같다"를 실행으로 확인하지 않았다. 가드가 페이지 단위라는 점, 페이지 앞부분이 이미 커밋된다는 점을 다루지 않았다.
2. 해지에는 OCC가 필요 없다고 가정했다. 위험 목록 1번은 상태 전환의 stale만 다루고, `unsubscribeGuide`의 `expectedSubscriptionUpdatedAt`은 다루지 않는다.
3. 로컬 쓰기가 한 번만 적용된다고 가정했다. 기존 drain은 커밋 후 ack 실패 시 재생하는 구조다.
4. `superseded`를 읽는 소비자가 없다는 것을 확인하지 않았다. 코드에는 없지만(`functions/src`, iOS 모두 검색 결과 없음) 기존 통합 테스트가 `state == "superseded"`를 계약으로 단언한다 (`functions/test/dmv2-emulator.integration.test.js`, "guide upgrade resumes after a crash between finalizer pages").

## 결론

**REFUTE MOVE.** `unsubscribeGuide`는 8필드 쓰기 자체는 클라이언트로 옮길 수 있고 Rules도 그 필드 집합을 정확히 강제한다. 그러나 서버 경로의 두 가지 직렬화·OCC 장치가 빠진다.

1. `lifecycleOperations`에 대한 superseded 쓰기는 진행 중인 파이널라이저와의 충돌 지점이다. 이걸 빼면 파이널라이저가 비활성 구독의 Todo 398개를 먼저 커밋한다.
2. `expectedSubscriptionUpdatedAt` 비교는 오래된 큐 의도가 재구독을 되돌리는 것을 막는다. 이걸 빼면 `stale`이 성공이 된다.

이동을 유지하려면 두 장치를 클라이언트 경로에 먼저 넣고, 500개 이상 엔트리의 파이널라이저 경합과 stale 재생을 핀으로 고정해야 한다. 그 전에는 MOVE 판정을 철회해야 한다.

## 재현

```bash
cd /Volumes/Build/Worktrees/attacktodos
# .probe-unsubscribe/firebase.json: firestore 8120, auth 9139, rules .probe-unsubscribe/firestore.rules
firebase emulators:start --config .probe-unsubscribe/firebase.json --project parentodo-4e4c6 --only auth,firestore
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-guard.js
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-race.js
NODE_PATH=/Users/jpark/parentodoos/functions/node_modules node .probe-unsubscribe/probe-rules.js
```

프로브 파일은 커밋하지 않았다. `.probe-unsubscribe/`는 `.git/info/exclude`로 제외했고, 출력 JSON은 로컬에 남아 있다. 실행하지 않은 검사: iOS 통합 테스트(새 클라이언트 분기가 아직 없음), Functions 에뮬레이터 콜러블 경로(probe는 함수 본체를 직접 호출).
