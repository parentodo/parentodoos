# 기존 Guide 업그레이드 파이프라인 현황

> 작성일: 2026-11-14
> 티켓: parentodo/parentodoos#87 (맵 #79 "Parentodo Admin: 콘텐츠 운영")
> 기준: `dev/build` `651e1924`
> 전제: 이 문서는 코드·테스트·문서를 읽은 조사 결과이며 동작 계약이 아니다. 인용은 `파일:줄` 형식이고 경로는 저장소 루트 기준이다. 실제 dev/prod Firestore의 데이터는 조회하지 않았다.

## 질문

서버와 앱에 이미 있는 Guide 버전·업그레이드 장치는 무엇을 하고 있는가. 결정 티켓 "Guide 버전과 상태 흐름"(#81)과 "Todo 마이그레이션 정책"(#83)이 현실에서 출발하도록, 구현된 동작과 비어 있는 부분을 나눠 정리한다.

## 결론 요약

- 업그레이드 엔진은 **서버에 하나** 있다. `applyCriticalGuideUpgrade`(`functions/src/guide-upgrade-apply.js:27`)가 유일한 실행 경로다. 이 엔진을 부르는 입구는 둘이다.
  - 루트 `guides/{guideId}` 문서 update 트리거(`onGuideUpdatedParentodo{Dev,Prod}`). `update_policy == "critical"`이면서 버전이 오를 때만 실행된다.
  - 사용자가 승인하는 `upgradeGuide` callable
- 엔진의 Todo 처리는 다음과 같다.
  - 대상은 `pending`이면서 `pinned`가 아닌 Todo뿐이다. 이 Todo의 제목·일정 규칙·정렬·창을 새 버전으로 덮어쓴다.
  - 새 항목은 결정적 ID로 새 Todo를 만든다.
  - 사라진 항목의 pending Todo는 **시스템이 archive**한다.
  - done·skipped·archived·pinned Todo는 건드리지 않는다.
- 버전·해시는 **구독 단위**(`family/{id}/guideSubscriptions/{guideId}__{memberId}`)에 저장된다. 앱이 보여 주는 "가족별 Guide 기록"(`GuideRecord`)은 이 구독들을 앱에서 묶은 투영이다. `family/{id}/guides` 하위 컬렉션은 초기 앱이 쓰던 흔적이다. 지금은 아무도 쓰지 않는다.
- **루트 `guides`를 쓰는 프로덕션 경로는 없다.** 스크립트도 seed도 없다. 테스트 fixture만 쓴다. 앱은 여전히 번들 JSON을 읽고, 구독을 만들 때 `guide_version: 1`을 하드코딩한다.
- 정책 문서와 코드가 어긋난다.
  - 사라진 항목: 문서(`docs/data-model-decisions.md`)는 "system archive 금지, 스냅샷 보존"이고, 코드는 archive한다.
  - flexible 경로: 문서는 클라이언트 transaction이고, 코드는 서버 callable이다.
- 원격 배포(#84)와 바로 충돌하는 지점이 있다.
  - 트리거는 버전을 `active_version`이 아니라 `version`/`guide_version`에서 읽는다.
  - 항목은 `versions/{n}`이 아니라 루트 문서의 `items`에서 읽는다. 본문을 `versions/{n}`으로 옮기면 지금 엔진은 모든 pending Todo를 "사라진 항목"으로 보고 archive한다. 코드에서 추론한 결과이고, 테스트로는 확인하지 않았다.

## 이미 정해진 것 (구현된 동작과 근거)

### 1. 저장 위치와 필드

| 위치 | 필드 | 근거 |
|------|------|------|
| 루트 `guides/{guideId}` | `active_version`(없으면 `version`, `guide_version`), `active_hash`(없으면 `hash`, `guide_hash`), `update_policy`, `items` | `functions/src/subscriptions.js:19-23`, `functions/src/guide-upgrade-trigger.js:11-13`, `functions/src/guide-upgrade-apply.js:76-100` |
| `family/{id}/guideSubscriptions/{guideId}__{memberId}` | `guide_version`, `guide_hash`, `active_generation{operation_id,version,hash}`, `pending_generation`, `pending_upgrade_to`, `pending_upgrade_hash`, `active`, `unsubscribed_at` | 쓰기는 `functions/src/guide-upgrade-apply.js:175-179`, `:302-311`. ID 규칙은 `functions/src/subscriptions.js:9-14` |
| `family/{id}/todos/{subscriptionId}__{itemId}` | `guide_version`, `guide_hash`(업데이트된 Todo만), `source_guide_item_id`, `schedule_rule`, `pending_generation`, `generation_operation_id` | `functions/src/lifecycle.js:142-150`, `functions/src/guide-upgrade-apply.js:316-324`, `functions/src/subscriptions.js:15-18` |
| `family/{id}/lifecycleOperations/{opId}` | `guide_id`, `to_version`, `subscription_ids`, `target_hashes`, 상태(`running`/`finalizing`/`completed`/`superseded`/`failedPermanent`) | `functions/src/guide-upgrade-apply.js:220-240`, `functions/src/lifecycle-operations-store.js:116-149` |

- 클라이언트 Rules
  - 구독 생성 시 `pending_upgrade_to == null`과 `guide_version > 0`을 강제한다(`parentodo-ios/firestore.rules:517-548`).
  - 재구독 때는 `active`, `unsubscribed_at`, `updated_at`만 바꿀 수 있다(`parentodo-ios/firestore.rules:550-562`).
  - `guide_hash`, `active_generation`, `pending_generation`은 클라이언트가 쓸 수 있는 필드 목록에 없다. 서버(Admin SDK)만 쓴다.
- 인덱스: `guideSubscriptions(guide_id, guide_version)`이 collection-group과 collection 범위에 모두 있다(`firestore.indexes.json:44-50`, `:87-93`).

### 2. 업그레이드 입구 두 개

**(a) 자동 트리거, critical**
- `onDocumentUpdated("guides/{guideId}")`가 named DB `parentodo-dev`와 `parentodo-prod`에 등록돼 있다(`functions/src/index-shared.js:13`, `functions/src/index-notifications.js:136-143`).
- 핸들러는 `after.update_policy !== "critical"`이거나 버전이 오르지 않았으면 skip한다(`functions/src/guide-upgrade-trigger.js:11-16`).
- 대상은 collection-group 쿼리 `guide_id == X && guide_version < toVersion`으로 모은 **모든 가족의 구독**이다(`functions/src/guide-upgrade-apply.js:29-35`). 가족별로 순차 실행한다(`:49`).
- 문서 **생성**에는 반응하지 않는다(onDocumentUpdated). 에뮬레이터용 Guide 트리거는 등록돼 있지 않다. 에뮬레이터 트리거는 Member만 있다(`functions/src/index-notifications.js:124-134`).

**(b) 사용자 승인, callable `upgradeGuide`**
- 서버 쪽: `functions/src/index-todos.js:116-168` → `functions/src/guide-upgrade.js:29-128`
- 검사 항목
  - 부모 권한
  - 대상이 child Member인지(`:51`)
  - 구독이 존재하는지
  - `toVersion == approvedGuideVersion(root).version`이고 hash가 있는지(`:56-57`)
  - `expectedSubscriptionUpdatedAt` OCC(`:58-101`)
  - 완료 영수증 replay(`:80-96`)
- 검사를 통과하면 같은 `applyCriticalGuideUpgrade`를 가족·Member 범위로 호출한다(`:120-127`). **`update_policy`는 보지 않는다.**
- iOS 쪽 흐름
  1. 설정 화면의 "업그레이드" 버튼(`parentodo-ios/Parentodo/Sources/Views/Setting/SettingView+Sections.swift:28-29`)
  2. `FamilyDataStore.approveGuideUpgrade`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift:17-28`). `guide.pendingUpgradeTo`가 없으면 `guideUpgradeUnavailable`를 던진다.
  3. `TodoRepository.approveGuideUpgrade`(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuideLifecycle.swift:61-103`). 구독마다 `guideUpgrade` 오퍼레이션을 큐에 넣고 replay한다. 실패는 구독별로 모은다. stale 오류가 나면 다시 읽어 `guideVersion == toVersion && pendingUpgradeTo == nil`을 확인한다(`:89-99`, `:147-186`).
  4. Lifecycle API `upgradeGuide`(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIMethods.swift:46-51`)
- 오퍼레이션 Rules는 `to_version > guide_version`을 강제한다(`parentodo-ios/firestore.rules:870-887`).

### 3. 실행 모델 (스테이징 → 청크 → 파이널라이즈)

1. 계획: `planCriticalGuideUpgrade`(`functions/src/lifecycle.js:85-171`)가 구독과 대상 Todo마다 `pending_generation{status:"hidden", payload}`를 만든다.
2. 청크 적용: `claimLifecycleOperationChunk`가 대상을 하나씩 스테이징한다(`functions/src/guide-upgrade-apply.js:242-265`). 이때 구독에 `pending_upgrade_to`/`pending_upgrade_hash`가 **잠깐** 기록된다(`:175-179`, `:247`).
3. 파이널라이즈: 페이지 단위 transaction으로 처리한다(`:267-340`).
   - 구독에 `guide_version`, `guide_hash`, `active_generation`을 확정하고 pending 필드를 지운다(`:302-311`).
   - Todo에 payload를 반영한다(`:316-324`).
   - 사라진 항목은 archive한다(`:325-336`).
- 멱등성 키: 오퍼레이션 ID는 `(type, familyId, guideId, toVersion, publicationHash, payloadHash)`로 결정적으로 만든다(`:72-88`).
- 재실행: 같은 버전을 다시 실행하면 `guide_version < toVersion` 필터에 걸려 대상이 없다. 그래서 no-op이다.

### 4. 기존 Todo 처리 (상황별)

| 상황 | 동작 | 근거 | 테스트 |
|------|------|------|--------|
| pending, 비-pinned, 항목 유지 | `title`, `task_type`, `schedule_rule`, `sort_order`, 창, `guide_version`, `guide_hash`를 새 버전 값으로 덮어씀 | `functions/src/lifecycle.js:81-83`, `:142-150` | `functions/test/lifecycle.test.js:391-449`. iOS `TodoRepositoryGuideUpgradeIntegrationTests.swift:16-117` |
| 일정 규칙 변경 | 새 `schedule_rule`과 Member 기준일로 창을 다시 계산함. 사용자가 준 `relativeOffset` 이동은 유지됨 | `functions/src/lifecycle.js:34-39`, `:136-141` | 창 재계산 assert는 있음(`lifecycle.test.js:447-448`, iOS `:96-98`). relativeOffset 보존 테스트는 없음 |
| 제목만 변경 | 항목 단위 diff가 없음. 제목만 바뀌어도 대상 Todo 전체가 같은 payload 덮어쓰기를 거침 | `functions/src/lifecycle.js:142-150` | 제목 갱신만 확인함(`dmv2-emulator.integration.test.js:851-863`) |
| 사용자가 제목을 고친 pending Todo | Rules는 Guide Todo의 `title`·`memo` 수정을 허용함(`parentodo-ios/firestore.rules:683`). 업그레이드는 `title`을 Guide 값으로 **덮어씀**. 사용자 수정 여부는 검사하지 않음. `memo`는 건드리지 않음 | `functions/src/lifecycle.js:143` | 없음 |
| pinned(사용자가 날짜 고정) | 대상에서 제외함. 제목·규칙·`guide_version` 모두 이전 값 유지 | `functions/src/lifecycle.js:82` | iOS `TodoRepositoryGuideUpgradeIntegrationTests.swift:111-116` |
| done / skipped | 대상에서 제외함. `guide_version`이 그대로라서 한 구독 안에 버전이 섞임 | `functions/src/lifecycle.js:82` | iOS `:104-110` |
| 새 항목 추가 | 결정적 ID `{subscriptionId}__{itemId}`로 pending Todo를 생성함. 창은 오프셋 0으로 계산하고 날짜 필터는 없음. `guide_hash`는 기록하지 않음 | `functions/src/guide-upgrade-apply.js:133-173`, `functions/src/subscriptions.js:24-47` | `dmv2-emulator.integration.test.js:507-617`(중간 삽입 X) |
| 항목 삭제, pending Todo | **시스템이 archive**함(`archived_by:"system"`, `subscription_id:null`) | `functions/src/lifecycle.js:111-133`, `functions/src/guide-upgrade-apply.js:325-336` | `dmv2-emulator.integration.test.js:590-602` |
| 항목 삭제, done/skipped/pinned | 변경 없음 | `functions/src/lifecycle.js:109` | 없음 |
| 삭제했던 항목이 다시 추가됨 | 같은 ID 문서를 `set merge`로 pending 상태로 되살림(archive 필드 null) | `functions/src/guide-upgrade-apply.js:137-171` | `dmv2-emulator.integration.test.js:604-616` |
| 업그레이드 도중 구독 해지 | 해지가 진행 중 오퍼레이션을 `superseded`로 끝냄. 파이널라이저는 `guide_upgrade_superseded`를 던짐 | `functions/src/subscriptions.js:76-97`, `functions/src/guide-upgrade-apply.js:296-301` | `dmv2-emulator.integration.test.js:723-864` |

### 5. 앱이 업그레이드를 보여 주는 방식

- 앱은 구독을 `guide_id`로 묶어 `GuideRecord`를 만든다(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift:29-44`, `:154-184`).
  - `guideVersion`은 구독 버전 중 최댓값이다.
  - `pendingUpgradeTo`는 구독들의 값이 하나로 같을 때만 채운다(`:169-181`).
  - `guide_hash`는 iOS 코드 어디에서도 읽지 않는다(`parentodo-ios/Parentodo/Sources` grep 결과 0건).
- 설정 행은 `pendingUpgradeTo`가 있으면 "upgrade vN available"을 표시한다(`parentodo-ios/Parentodo/Sources/ViewModels/SettingViewModel+GuidePresentation.swift:28`, `:43-51`).
- 홈 화면은 Todo의 `guideVersion`이 올라가면 "Guide Update" 알림을 띄운다(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift:148-158`).
- 제목 표시는 `TodoTitleResolver`가 맡는다. 저장된 제목이 **번들** Guide 항목의 `title`과 같을 때만 현지화 제목을 쓴다(`parentodo-ios/Parentodo/Sources/Models/TodoTitleResolver.swift:11-25`).

### 6. `family/{id}/guides` 하위 컬렉션

- Rules: 가족 구성원만 읽을 수 있고 쓰기는 모두 금지다(`parentodo-ios/firestore.rules:1408-1411`).
- 쓰는 코드는 functions, iOS, scripts 어디에도 없다. iOS `fetchGuides`는 `guideSubscriptions`만 읽는다(`TodoRepositoryGuides.swift:30`).
- 남아 있는 참조는 가족 hard delete 대상 목록뿐이다(`functions/src/lifecycle-retention.js:7-16`).
- 출처: 초기 앱(`e5437071`, 2026-04-04, "Guide system with template save flow")이 `familyRef.collection("guides").document()`로 Guide 인스턴스를 저장했다. 이후 데이터 모델 v2(`b87fb383`, 2026-05-30)에서 `guideSubscriptions`로 대체됐다. 구독의 `guide_document_id` 필드도 같은 시절의 흔적이다. Rules는 이 필드가 `guide_id`와 같을 것을 요구한다(`parentodo-ios/firestore.rules:539`).

### 7. 루트 `guides`를 쓰는 주체

- 프로덕션 코드·스크립트·seed 중 쓰는 곳은 없다.
  - `scripts/dev/seed-emulator-data.js:25-35`는 번들 JSON을 읽어 `guideSubscriptions`와 `todos`만 쓴다(`:179-200`, `guide_version: 1`).
  - 서버는 읽기만 한다(`functions/src/guide-upgrade.js:39`).
- 테스트 fixture만 쓴다.
  - functions: `functions/test/dmv2-emulator.integration.test.js:98-101`, `:689-695`, `:770-776`
  - iOS: `parentodo-ios/ParentodoTests/Integration/GuideUpgradeFixtureSupport.swift:93-99`, `:126-136`. REST PATCH로 생성하므로 update 트리거는 돌지 않는다.
- 옛 결정 로그는 "admin 수동 배포, 누구나 읽기"를 상정했다(`docs/data-model-decisions.md:3965-3983`). 지금 Rules에는 루트 `guides` match가 없다. 그래서 클라이언트는 읽을 수 없다(#84 확인 사항).
- 앱의 Guide 원천은 여전히 번들이다. `Guide` 모델에는 버전 필드가 없다(`parentodo-ios/Parentodo/Sources/Models/KoreanTemplates.swift:15-24`). 번들 JSON에도 `version`이나 `update_policy`가 없다(`parentodo-ios/Parentodo/Resources/guides/*.json` grep 결과 0건). 구독과 Todo는 `guideVersion: 1`로 하드코딩해 만든다(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift:212`, `:234`).

## 비어 있는 것 (공백·미정의 동작)

1. **flexible 업그레이드를 알리는 생산자가 없다.**
   - 설정의 "업그레이드" 버튼은 구독의 `pending_upgrade_to`가 있어야 보인다.
   - 이 필드에 null이 아닌 값을 쓰는 곳은 critical 엔진의 스테이징 단계뿐이다(`functions/src/guide-upgrade-apply.js:177`). 그 값도 파이널라이즈에서 지워진다(`:308`).
   - 클라이언트 Rules는 이 필드를 쓰지 못하게 한다.
   - iOS 테스트도 이 값을 fixture로 직접 넣는다(`TodoRepositoryGuideUpgradeIntegrationTests.swift:42-45`, `TodoRepositoryGuideUpgradeFailureIntegrationTests.swift:120`).
   - 결과: critical이 아닌 새 버전이 나와도 사용자에게 제안되지 않는다. 버튼이 실제로 보이는 경우는 critical 업그레이드가 중간에 멈춰 스테이징 값이 남았을 때뿐이다.
2. **버전·해시 필드 이름을 경로마다 다르게 읽는다.**

   | 경로 | 버전 | 해시 |
   |------|------|------|
   | 트리거 | `version \|\| guide_version`. `active_version`은 안 읽음 (`guide-upgrade-trigger.js:11-12`) | 엔진에 위임 |
   | callable 승인 검사 | `active_version ?? version ?? guide_version` (`subscriptions.js:20`) | `active_hash ?? hash ?? guide_hash` (`:22`) |
   | callable 멱등 단축 | — | `active_hash \|\| hash \|\| guide_hash` (`guide-upgrade.js:109`) |
   | 엔진(구독·Todo에 기록) | 인자 `toVersion` | `hash \|\| guide_hash \|\| digest(items)`. `active_hash`는 안 읽음 (`guide-upgrade-apply.js:76-100`) |

   테스트는 늘 `hash`와 `active_hash`를 같은 값으로 넣는다. 트리거 테스트는 `version`/`guide_version`만 쓴다(`dmv2-emulator.integration.test.js:651-667`). 그래서 이 불일치는 테스트에 드러나지 않는다. #84 결정처럼 `active_version`만 올리면 트리거는 skip된다.
3. **Guide 본문 위치가 #84 결정과 다르다.**
   - 엔진은 루트 문서의 `items`를 읽는다(`guide-upgrade-apply.js:138`, `lifecycle.js:70-79`). `items`가 없으면 `[]`가 된다.
   - 본문을 `versions/{n}`으로 옮기고 엔진을 고치지 않으면 어떻게 되는지 추론했다. 모든 pending·비-pinned Todo가 "사라진 항목"이 되어 archive된다(`lifecycle.js:110-133`). 테스트는 없다.
4. **사라진 항목 처리가 정책 문서와 반대다.**
   - 결정 로그는 "규칙 삭제 시 system archive 금지, `schedule_rule` 스냅샷 보존, '최신 버전에서 제외' 배지, 승인 다이얼로그에 '삭제된 항목 N개' 고지"를 정했다(`docs/data-model-decisions.md:155`, `:766-768`, `:1965-1984`).
   - 코드는 archive하고 `subscription_id`를 지운다. 테스트도 이 동작을 기대값으로 고정했다(`dmv2-emulator.integration.test.js:597-602`).
   - 배지와 고지 UI는 없다.
5. **flexible 경로의 구현 방식이 문서와 다르다.**
   - 문서는 "Cloud Function 개입 없이 클라이언트 단일 transaction"이라고 정했다(`docs/data-model-decisions.md:1567`, `:2069-2070`).
   - 코드는 서버 callable이 critical과 같은 엔진을 돌린다.
   - `update_policy` 값도 정해지지 않았다. 의미가 있는 값은 `"critical"` 하나뿐이다. 문서는 `critical | flexible`이고(`:2050`), 테스트는 `"normal"`을 쓴다(`dmv2-emulator.integration.test.js:100`, `:651`). 값 검증은 어디에도 없다.
6. **사용자 수정을 표시하는 필드가 없다.** 제목을 고친 Guide Todo도 업그레이드 때 덮어쓴다. "사용자가 고친 필드는 지킨다" 같은 규칙과 그 규칙을 판정할 필드(`user_edited` 등)가 없다.
7. **항목 단위 변경 분류가 없다.** 제목만 바뀐 경우, 규칙이 바뀐 경우, 추가·삭제를 구분하지 않는다. 버전 전체를 덮어쓰는 방식이다. 승인 다이얼로그에 보여 줄 변경 요약도 만들 수 없다.
8. **버전이 섞인 구독을 어떻게 보여 줄지 정해지지 않았다.** 업그레이드 뒤 한 구독 안에 v1(done·pinned)과 v2 Todo가 섞인다. 화면에서 이를 어떻게 다룰지 정의가 없다. 특히 pinned Todo는 제목도 바뀌지 않는다.
9. **멈춘 업그레이드를 자동으로 재개하는 장치가 없다.**
   - 자동 재개 스케줄러는 anchor 재계산용뿐이다(`functions/src/index-notifications.js:67-71`).
   - 트리거가 실패하거나 중간에 멈추면 `retryable: true` 결과만 남는다(`guide-upgrade-apply.js:341-342`). 다시 실행할 주체가 없다.
   - 사용자가 버튼을 눌러야만 재개된다.
10. **해지된 구독이 critical 실행을 막을 수 있다(코드 추론, 테스트 없음).**
    - 대상 쿼리에는 active 필터가 없다(`guide-upgrade-apply.js:29-35`).
    - 그래서 해지된 구독도 스테이징되고, 파이널라이저가 `guide_upgrade_superseded`를 던진다(`:296-301`).
    - 이 예외는 가족 루프 밖으로 나간다. 같은 가족의 나머지 구독과 이후 가족의 처리가 멈출 수 있다.
    - 문서는 "해지된 구독은 마이그레이션 대상 아님"이라고 정했다(`docs/data-model-decisions.md:1553`).
11. **보관·영구 삭제된 Todo가 되살아날 수 있다(코드 추론).**
    - 새 항목 판정은 "같은 구독에 그 `source_guide_item_id`를 가진 Todo 문서가 있는가"로 한다(`guide-upgrade-apply.js:65-71`, `:137-139`).
    - 30일 보관 뒤 영구 삭제(`functions/src/lifecycle-retention.js:69-72`)나 사용자 영구 삭제로 문서가 사라지면, 다음 업그레이드에서 같은 ID의 pending Todo가 새로 생긴다.
    - 시스템 archive로 `subscription_id`가 null이 된 Todo도 같은 경로로 되살아난다. 이 경우는 테스트가 의도한 동작이다.
12. **Activity·감사 기록이 없다.** 문서는 `.guideUpgradeApplied` Activity를 요구한다(`docs/data-model-decisions.md:2071`). 코드에는 없다. 테스트는 activities가 비어 있음을 assert한다(`dmv2-emulator.integration.test.js:845`). 누가 언제 어떤 버전을 게시했는지도 루트 `guides`에 기록되지 않는다.
13. **원천이 둘로 갈라지면 제목 현지화가 깨진다.** 서버가 v2 제목으로 Todo를 덮어써도 앱 번들의 항목 `title`은 v1 그대로다. 그러면 `TodoTitleResolver`는 일치 판정에 실패한다. 결과적으로 현지화가 빠진 원문 `title`이 보인다(`TodoTitleResolver.swift:15-25`). 업그레이드 payload에는 `localized_title`이 없다(`lifecycle.js:142-150`).
14. **새 항목의 생성 범위가 정해지지 않았다.** 결정 로그의 "Guide 추가 시 today 이후만"(`docs/data-model-decisions.md:1294`)은 업그레이드로 생기는 Todo에 적용되지 않는다. 엔진은 날짜 필터 없이 모두 만든다(`guide-upgrade-apply.js:138-172`). 앱의 최초 구독도 필터 없이 모든 항목을 만든다(`TodoRepositoryGuides.swift:209`).
15. **확인하지 못한 것**
    - dev/prod 루트 `guides`에 실제 문서가 있는지
    - 운영 중인 구독의 `guide_version` 분포(모두 1일 것으로 추정)
    - `update_policy`를 실제로 쓴 이력

## #81 "Guide 버전과 상태 흐름"에 주는 함의

- 버전은 정수이고 단조 증가한다. 비교는 `guide_version < toVersion`이다. 이 전제는 엔진·Rules·인덱스에 모두 박혀 있다. 그대로 두는 편이 비용이 가장 적다.
- "승인된 활성 버전"을 나타낼 필드 이름을 **하나로 정하고** 서버 세 경로(트리거·callable·엔진)를 같이 고쳐야 한다. #84가 정한 `active_version`/`active_hash`를 쓰려면 트리거와 엔진부터 고친다.
- 본문을 불변 `versions/{n}`에 두려면 엔진이 `versions/{active_version}`에서 `items`를 읽게 바꿔야 한다. 이 변경 전에 루트 `items`를 비우면 대량 archive가 일어난다(비어 있는 것 3).
- 상태 흐름(초안 → 검수 → 승인 → 게시)에서 어떤 쓰기가 트리거를 일으키는지 정해야 한다.
  - 지금 트리거는 루트 문서의 **update**와 `update_policy`를 본다.
  - 게시 = 루트 문서의 `active_version` 증가로 정의하면, 초안·검수 단계 쓰기는 `versions/{n}`이나 별도 컬렉션에 둬야 한다. 그래야 트리거가 잘못 발화하지 않는다.
  - 최초 게시는 문서 **생성**이라 트리거가 돌지 않는다. 일회성 이관 때 이 점을 활용할 수 있다.
- `update_policy`는 Guide 단위인지 버전 단위인지 정해야 한다. 같은 Guide라도 오탈자 수정과 접종 일정 변경은 다르다. 허용 값(`critical`/`flexible` 등)도 정해야 한다.
- flexible 버전을 "제안 가능" 상태로 만드는 생산자를 상태 흐름 안에 넣어야 한다(비어 있는 것 1). 후보는 둘이다.
  - 게시할 때 서버가 해당 구독들에 `pending_upgrade_to`를 기록한다.
  - 앱이 루트 `guides`의 `active_version`과 구독의 `guide_version`을 비교한다.
- 일회성 이관은 시작 버전 하나를 기준으로 한다. 지금 번들 20개의 내용과 hash가 `version = 1`이다. 기존 구독은 모두 `guide_version: 1`이다.

## #83 "Todo 마이그레이션 정책"에 주는 함의

- 매칭 키는 이미 정해져 있다. Todo ID는 `{subscriptionId}__{source_guide_item_id}`이다. 그래서 Guide 작성자는 **버전이 바뀌어도 항목 `id`를 바꾸지 않아야** 한다. Admin 검수가 이 규칙을 강제해야 한다. id를 바꾸면 엔진은 "삭제 + 추가"로 처리한다. 결과는 기존 Todo archive와 새 Todo 생성이다.
- 대상 필터는 정해져 있다(`pending` && 비-pinned). 결정해야 할 것은 다음과 같다.
  - 사라진 항목: 코드는 archive, 문서는 스냅샷 보존. 둘 중 하나로 정하고 코드와 테스트를 맞춘다.
  - 사용자가 고친 제목: 덮어쓸지 지킬지. 지킨다면 수정 여부를 표시할 필드가 필요하다.
  - pinned Todo: 제목·문구 변경만이라도 반영할지.
  - 새 항목: 과거 날짜 항목도 만들지(today 이후만 만들지).
  - 영구 삭제된 Todo: 되살아나지 않게 막을지.
- critical과 flexible의 차이를 "누가 언제 실행하는가"로만 둘지 정해야 한다. 지금 두 경로는 Todo 처리 규칙이 완전히 같다. "Todo 처리 규칙도 다르다"로 할지는 아직 정해지지 않았다.
- 승인 다이얼로그에 변경 요약(추가 N, 삭제 N, 일정 변경 N)을 보여 주려면 버전 사이의 항목 단위 diff를 계산할 곳이 필요하다. 후보는 Admin 게시 시점과 서버 둘이다.
- 실행 신뢰성 요구가 있다. 여러 가족을 순차로 도는 단일 트리거에는 자동 재개, 해지 구독 처리, 감사 기록이 없다. Admin에서 "마이그레이션 실행"을 승인 단계로 둔다면(#85 결론), 진행 상태와 실패 가족 목록을 남길 곳이 필요하다.

## 테스트 범위 요약

| 동작 | functions | iOS |
|------|-----------|-----|
| 계획 단계 staging과 창 재계산 | `functions/test/lifecycle.test.js:391-449` | — |
| 중간 삽입, replay no-op, 삭제 시 archive, 재추가 시 부활 | `functions/test/dmv2-emulator.integration.test.js:507-617` | — |
| 트리거: non-critical, 같은 버전, 버전 감소는 skip. 한 번만 적용 | `:619-677` | — |
| callable 영수증 replay와 OCC | `:679-721` | — |
| 파이널라이저 크래시 후 재개, 해지 시 superseded | `:723-864` | — |
| callable 연결 확인 | `functions/test/callable-wiring.test.js:28` | — |
| 승인 → 구독 확정, done·pinned 보존, 창 이동 | — | `parentodo-ios/ParentodoTests/Integration/TodoRepositoryGuideUpgradeIntegrationTests.swift:16-117` |
| 승인 후 v2 투영 | — | 같은 파일 `:119` |
| 부분 실패, stale 재조회, 큐 재시도 | — | `TodoRepositoryGuideUpgradeFailureIntegrationTests.swift:16`, `:39`, `:98` |
| 사용자 제목 수정 보존, relativeOffset 보존, 해지 구독 포함 critical, `active_version`만 있는 루트 문서, `versions/{n}` 본문 | 없음 | 없음 |

`docs/policies/domain/data-model-decisions.integration-test-v2.md:14`는 "Guide 업그레이드는 검증하지 않았다"고 적고 있다. 위 테스트들이 생긴 뒤로 이 문장은 부분적으로 낡았다.

## 출처

- 서버: `functions/src/guide-upgrade.js`, `functions/src/guide-upgrade-apply.js`, `functions/src/guide-upgrade-trigger.js`, `functions/src/index-notifications.js`, `functions/src/index-todos.js`, `functions/src/lifecycle.js`, `functions/src/subscriptions.js`, `functions/src/lifecycle-operations-store.js`, `functions/src/lifecycle-retention.js`, `functions/src/index-shared.js`
- Rules·인덱스: `parentodo-ios/firestore.rules`, `firestore.indexes.json`
- iOS: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift`, `TodoRepositoryGuideLifecycle.swift`, `TodoRecords.swift`, `TodoLifecycleAPIMethods.swift`, `Store/FamilyDataStoreLifecycleGuideMember.swift`, `Store/FamilyDataStore+Presentation.swift`, `ViewModels/SettingViewModel+GuidePresentation.swift`, `Models/TodoTitleResolver.swift`, `Models/KoreanTemplates.swift`
- 스크립트: `scripts/dev/seed-emulator-data.js`
- 문서: `docs/data-model-decisions.md` §2.6, §2.8 X2, §2.8.2, Rules §5. `docs/policies/domain/firestore-data-model-contract.md:12`, `:60`, `:64`. `GLOSSARY.md`
- 관련 리서치: #84 `docs/research/remote-guide-delivery.md`(브랜치 `research/remote-guide-delivery`), #85 `docs/research/mcp-admin-auth.md`(브랜치 `research/mcp-admin-auth`)
