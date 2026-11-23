> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# 데이터 모델 v2 구현 버그 검토 보고서

> 검토일: 2026-07-10
> 기준 문서: [`data-model-decisions.integration-test-v2.md`](../../superseded/2026-11-22/policies/domain/data-model-decisions.integration-test-v2.md)
> 최상위 시나리오 기준: [`review-integration-test-scenarios.md`](../../superseded/2026-11-22/plans/testing/review-integration-test-scenarios.md)
> 판정: **BLOCK — Phase 1 구현 완료로 보기 어려움**

> **상태 갱신 (2026-08-10): 과거 검토 스냅샷.** 위 `BLOCK` 판정과 아래의 min-interval hard block, 별도 batch write, 선택적 precondition을 전제로 한 세부 findings는 2026-08-06 Round 5 통합 이전 코드 기준이다. 현재 계약은 [`data-model-round5-review-summary.md`](../../superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md), [`firestore-data-model-contract.md`](../../../policies/domain/firestore-data-model-contract.md), [`data-model-decisions.integration-test-v2.md`](../../superseded/2026-11-22/policies/domain/data-model-decisions.integration-test-v2.md)의 Round 5 보정을 따른다. 이 보고서는 당시 근거를 보존하는 역사 기록이며, 현재 결함 판정이나 배포 차단 근거로 단독 사용하지 않는다.

## 1. 검토 방법

다음 네 영역을 병렬로 독립 검토한 뒤, 코드 실행 흐름과 순수 정책 함수 재현으로 교차 검증했다.

1. iOS 도메인 모델과 Firestore 매핑
2. iOS lifecycle, Undo, offline, Guide 구독 흐름
3. Firestore Rules와 Cloud Functions
4. Integration Test와 index coverage

문서의 Implementation Acceptance Checklist에 표시된 `[x]`는 증거로 간주하지 않고 실제 구현을 다시 확인했다. 제품 코드는 수정하지 않았다.

## 2. 요약

| 심각도 | 건수 | 핵심 영역 |
|---|---:|---|
| CRITICAL | 1 | `commitChainShift` Admin write가 임의 필드와 누락 precondition을 허용 |
| HIGH | 15 | transaction 원자성, offline 입력 유실, Activity 무결성, anchor 재계산, Guide/Member cascade |
| MEDIUM | 5 | Activity 분류/조회, Home filter, version rollback, batch 한도 |
| **합계** | **21** | |

가장 먼저 막아야 하는 문제는 다음 다섯 가지다.

1. `commitChainShift` callable이 Firestore Rules를 우회해 caller가 보낸 임의 필드를 저장한다.
2. chain precondition 확인과 write가 하나의 transaction이 아니어서 동시 변경을 덮어쓴다.
3. offline Todo 완료가 durable queue에 남지 않고 transaction 실패 후 즉시 롤백된다.
4. client hard delete가 Todo만 지워 관련 Activity를 영구 고아로 남긴다.
5. `ShiftIntent.pinned`가 civil-date String이 아니라 Timestamp로 저장된다.

## 3. 확인된 버그

### DMV2-001. Chain shift callable이 임의 필드 write와 precondition 생략을 허용한다

- **심각도:** CRITICAL
- **계약:** v2 §2.5–2.6은 chain 전체 min-interval hard block, 모든 대상의 `updated_at` precondition, all-or-nothing 실패를 요구한다.
- **근거:**
  - `functions/src/lifecycle.js:339-370`은 `expected_updated_at`이 있을 때만 검사하고 `update.fields`를 whitelist 없이 결과에 합친다.
  - `functions/src/firestore-adapter.js:304-329`은 이 결과를 Admin SDK batch로 기록하므로 Firestore Rules가 적용되지 않는다.
  - `functions/index.js:111-130`은 인증/가족 actor만 확인하고 update field 및 완전한 chain scope를 검증하지 않는다.
- **재현:** active Parent가 `expected_updated_at`을 생략하고 `fields: {status: "done", subject_member_id: "other"}`를 보내면 planner가 성공을 반환하고 해당 필드를 write 대상으로 만든다.
- **영향:** lifecycle, min interval, subject, purge invariant를 privileged server 경계에서 우회할 수 있다.
- **수정 방향:** 모든 update에 expected timestamp를 필수화하고 shift 허용 필드만 whitelist/타입 검증한다. 서버가 subscription의 전체 chain과 인접 Todo를 직접 조회해야 한다.

### DMV2-002. Chain shift precondition 확인과 write 사이에 TOCTOU race가 있다

- **심각도:** HIGH
- **계약:** v2 §2.6 및 C5는 대상 하나라도 `updated_at` mismatch이면 전체 transaction 실패와 `.chainShiftConflict` 기록을 요구한다.
- **근거:** `functions/src/firestore-adapter.js:304-329`은 `db.getAll()` → planner 비교 → 별도 `db.batch().commit()` 순서다.
- **재현:** Client A의 `getAll` 직후 Client B가 T2를 수정하면, A의 batch가 B 변경을 덮어쓰고 `.todoShifted` 성공 Activity를 남길 수 있다.
- **영향:** 동시 편집 유실과 거짓 성공 기록.
- **수정 방향:** Admin `runTransaction` 안에서 대상 전체 read, timestamp 비교, min-interval 검증, Todo/Activity write를 수행한다.

### DMV2-003. Firestore 직접 write로 min interval을 우회할 수 있다

- **심각도:** HIGH
- **계약:** v2 §2.5와 C1은 client, Cloud Function, Rules 경계에서 min interval hard block을 요구한다.
- **근거:**
  - `parentodo-ios/firestore.rules:186-200`은 변경되는 Todo 자체에 `min_interval_from_previous`가 있을 때만 schedule field 변경을 막는다.
  - `parentodo-ios/firestore.rules:540-548`은 그 외 직접 Todo update를 허용한다.
- **재현:** T2에 7일 최소 간격이 있고 T1에는 해당 필드가 없을 때, T1을 T2 하루 전으로 직접 이동하면 T1 기준 검사만 수행되어 write가 허용된다.
- **영향:** callable과 Activity를 우회해 의료 간격 위반 데이터가 저장된다.
- **수정 방향:** window/schedule/chain 필드 변경을 trusted server boundary 전용으로 제한한다.

### DMV2-004. Offline Todo 완료가 durable queue에 남지 않고 즉시 롤백된다

- **심각도:** HIGH
- **계약:** v2 §2.7과 H10은 optimistic 완료, 순서 보존 queue, online 복구 후 2–5초 내 sync를 요구한다.
- **근거:**
  - `parentodo-ios/Parentodo/Sources/Models/FamilyDataStore.swift:391-443`은 optimistic 변경 후 persistence 오류가 나면 상태와 완료 필드를 원복한다.
  - `parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift:270-305`와 `TodoRepositoryTransactionBlocksRepository.swift:5-38`은 완료를 Firestore transaction으로 저장한다. Firestore transaction은 offline에서 queue되지 않고 실패한다.
  - `FirestoreSyncRecoveryPolicy.swift`의 `enableNetwork()` 재호출은 이미 실패해 폐기된 operation을 복구하지 못한다.
- **재현:** offline 상태에서 pending Todo를 완료하면 잠시 done으로 보인 후 pending으로 되돌아가며, 재접속 후에도 완료와 `.todoDone` Activity가 sync되지 않는다.
- **영향:** H10 핵심 사용자 입력 유실. offline Undo도 취소할 원 operation이 없다.
- **수정 방향:** SQLite-backed operation log에 완료/Undo를 먼저 기록하고 online replay한다. offline 오류에서는 optimistic 상태를 롤백하지 않는다.

### DMV2-005. 완료 직후 Undo가 독립 transaction 경쟁으로 유실될 수 있다

- **심각도:** HIGH
- **계약:** v2 §2.1은 완료 후 10초 내 done → pending Undo와 completion metadata 제거를 요구한다.
- **근거:**
  - `HomeView.swift:294-328`은 완료 직후 Undo에서 두 번째 `toggleTodo`를 호출한다.
  - `FamilyDataStore.swift:404-443`은 각 호출 시점의 local status로 별도 transaction을 시작한다.
  - `TodoRepositoryTransactionBlocksRepository.swift:13-32`은 서버에서 읽은 `before.status`가 요청의 expected status와 같은지 확인하지 않는다.
- **재현:** 지연 네트워크에서 완료 직후 Undo를 누르면 Undo transaction이 먼저 반영되고 완료 transaction이 나중에 성공해 최종 상태가 done이 될 수 있다.
- **영향:** 필수 Undo UX가 비결정적이며 Activity 순서도 실제 사용자 의도와 어긋난다.
- **수정 방향:** Todo별 mutation을 직렬화하고 expected status/revision을 transaction에서 검증한다. durable queue에서는 done 뒤 undone 보상 operation으로 순서를 보존한다.

### DMV2-006. `ShiftIntent.pinned` wire 형식이 civil-date 계약과 다르다

- **심각도:** HIGH
- **계약:** v2 §2.5는 `.pinned(start: String, end: String, precision:)`을 사용한다. 원본 canonical wire 계약은 `start`/`end`를 `YYYY-MM-DD` String으로 정의한다.
- **근거:**
  - `DataModelPolicy.swift:37-80`은 pinned 값을 `Date`로 모델링한다.
  - `TodoRepositoryMappingRepository.swift:53-89,146-182`은 `window_start`/`window_end` Firestore Timestamp로 저장하고 읽는다.
  - `parentodo-ios/firestore.rules:137-146`은 pinned 날짜가 non-null인지 만 확인해 Timestamp를 허용한다.
- **재현:** v2 문서 형식 `{kind:"pinned", start:"2026-05-10", end:"2026-05-10"}`을 현재 mapper가 읽으면 shift intent가 nil이 된다. 현재 앱의 Timestamp 값은 시간대 변경 시 civil date 의미가 밀릴 수 있다.
- **영향:** 고정 날짜 의도 decode 실패 또는 시간대 이동으로 일정 변형.
- **수정 방향:** Swift runtime과 wire 모두 civil-date String으로 통일하고 기존 Timestamp 자료를 명시적으로 migration한다.

### DMV2-007. Anchor 재계산 query가 anchor owner가 아니라 Subject로 대상을 자른다

- **심각도:** HIGH
- **계약:** v2 §2.4는 `anchor_ref.owner_member_id == changed_member_id`인 pending Todo 전체를 재계산하도록 한다.
- **근거:**
  - `functions/src/firestore-adapter.js:30-35,238-249`은 먼저 `subject_member_id == memberId`로 query한다.
  - planner `functions/src/lifecycle.js:276-296`은 그 이후에야 `anchor_ref.member_id`를 올바르게 검사한다.
- **재현:** `subject_kind="family"`, `subject_member_id=null`, `anchor_ref.member_id="childA"`인 pending Todo에서 childA birthDate를 변경하면 query에 포함되지 않아 window가 갱신되지 않는다.
- **영향:** 가족 공통 또는 cross-subject Todo가 stale schedule로 남는다.
- **수정 방향:** canonical anchor owner를 query 가능한 필드로 저장하거나 전체 candidate를 읽은 뒤 anchor owner로 필터링한다.

### DMV2-008. 서버 재계산이 `anchor_offset`과 day 이외 DateComponents를 버린다

- **심각도:** HIGH
- **계약:** v2 §2.5는 `anchor + schedule_rule + anchor_offset + shift_intent` 순서의 계산을 요구한다.
- **근거:**
  - `functions/src/lifecycle.js:270-296`의 `relativeOffsetDays`는 `.day`만 읽고 `anchor_offset`은 사용하지 않는다.
  - 같은 축약 계산을 Guide upgrade에서도 `functions/src/lifecycle.js:402-427`이 사용한다.
- **재현:** `{kind:"relativeOffset", offset:{month:1}}`인 Todo의 anchor를 2026-02-01로 변경하면 결과가 2026-03-01이 아니라 2026-02-01로 저장된다.
- **영향:** anchor 변경/Guide upgrade 후 일정이 수주 또는 수개월 틀어진다.
- **수정 방향:** iOS `ScheduleResolver`와 동일한 Gregorian DateComponents 연산으로 전체 component와 anchor offset을 적용한다.

### DMV2-009. 서버 min interval 계산이 month/year를 고정 일수로 근사한다

- **심각도:** HIGH
- **계약:** v2 §2.5의 interval은 DateComponents이며 Calendar 연산을 전제로 한다.
- **근거:** `functions/src/lifecycle.js:299-336`은 month=30일, year=365일로 환산한다.
- **재현:** 2026-01-31 다음 Todo가 2026-02-28이고 최소 간격이 `{month:1}`이면 Calendar 기준 유효하지만 서버는 28일 < 30일로 위반 처리한다.
- **영향:** 유효한 의료 일정 차단 또는 반대 방향의 잘못된 허용.
- **수정 방향:** civil date에 DateComponents를 실제 달력 단위로 더해 최소 허용일을 계산한다.

### DMV2-010. Archive/Restore 및 직접 lifecycle write가 필수 Activity를 만들지 않는다

- **심각도:** HIGH
- **계약:** v2 §2.2는 `.todoArchived`/`.todoRestored`와 before/after snapshot을 canonical Activity로 정의한다. H6은 Todo/Activity 무결성을 요구한다.
- **근거:**
  - `TodoRepositoryLifecycleRepository.swift:101-122`은 Todo update만 하고 Activity를 생성하지 않는다.
  - `parentodo-ios/firestore.rules:264-297,540-548`은 client가 Activity 없이 lifecycle 상태를 직접 변경하는 것도 허용한다.
- **재현:** Todo를 archive 후 restore하거나 Rules를 통해 pending → done만 직접 write하면 상태는 바뀌지만 대응 Activity가 없다.
- **영향:** 회고/감사 로그 누락과 복원 근거 상실.
- **수정 방향:** lifecycle transition을 Todo+Activity를 같은 transaction으로 기록하는 trusted boundary로 이동한다.

### DMV2-011. Client hard delete가 관련 Activity를 영구 고아로 남긴다

- **심각도:** HIGH
- **계약:** v2 §2.1, §2.8 및 H6/C3은 Todo hard delete 시 관련 Activity를 함께 삭제하도록 한다.
- **근거:**
  - `TodoRepositoryLifecycleRepository.swift:42-49,72-98`은 Todo 문서 하나만 삭제한다.
  - `parentodo-ios/firestore.rules:548`은 만료 Todo client delete를 허용하지만 `:564-567`은 client Activity delete를 금지한다.
  - 서버 purge는 Todo가 존재하는 query에서만 Activity를 찾아 정리한다.
- **재현:** Activity가 있는 archived Todo의 purge 시각이 지난 후 앱에서 영구 삭제하면 Todo만 사라지고 Activity는 남는다.
- **영향:** 서버 purge 대상에서도 사라져 dangling `target_todo_ids`가 영구 잔존한다.
- **수정 방향:** client 직접 delete를 제거하고 Todo+Activity를 함께 지우는 callable/scheduled server 경계로 통합한다.

### DMV2-012. 동시 resubscribe가 gap Todo를 중복 생성한다

- **심각도:** HIGH
- **계약:** v2 §2.3은 deterministic subscription ID와 missing Todo idempotency를 요구한다.
- **근거:**
  - `TodoRepository.swift:102-110,136-152,195-203`은 transaction 밖에서 기존 source item을 읽고 나중에 batch commit한다.
  - `TodoRepositoryGuideLifecycleRepository.swift:287-340`은 새 Todo에 random document ID를 사용한다.
- **재현:** 두 기기에서 같은 Guide/Member를 동시에 resubscribe하면 둘 다 동일 item을 missing으로 보고 서로 다른 Todo를 생성한다.
- **영향:** Todo, reminder, 완료, Activity 중복.
- **수정 방향:** idempotency tuple 기반 deterministic Todo ID 또는 transaction 안의 key reservation을 사용한다.

### DMV2-013. Resubscribe가 승인된 Guide version을 1로 되돌린다

- **심각도:** MEDIUM
- **계약:** v2 §2.3은 같은 subscription 문서를 active로 복구하고 기존 Todo를 유지하면서 missing Todo만 추가하도록 한다.
- **근거:**
  - `TodoRepository.swift:176-192`는 resubscribe 때 `guide_version: 1`을 쓴다.
  - `TodoRepositoryGuideLifecycleRepository.swift:366-403`도 gap Todo version을 1로 고정한다.
- **재현:** Guide v2 승인 → unsubscribe → resubscribe 순서로 실행하면 기존 Todo는 v2인데 subscription과 새 gap Todo는 v1이 된다.
- **영향:** 한 구독 안에 version이 섞이고 다음 upgrade 판단이 깨진다.
- **수정 방향:** 기존 subscription version과 publication payload를 보존한다.

### DMV2-014. Critical Guide upgrade가 done/skipped 이력까지 변경한다

- **심각도:** HIGH
- **계약:** v2 §2.9와 C4는 기존 **pending** Todo의 schedule/window 갱신을 요구한다.
- **근거:** `functions/src/lifecycle.js:1-2,384-427`은 pending, done, skipped를 모두 upgrade 대상으로 본다.
- **재현:** 같은 subscription에 done과 pending Todo를 둔 뒤 critical version을 올리면 둘 다 title/schedule/window/version이 변경된다.
- **영향:** 완료/건너뜀 당시 일정이 소급 변경되어 회고 이력이 훼손된다.
- **수정 방향:** server upgrade 대상을 `status == "pending"`으로 제한한다.

### DMV2-015. Metadata-only/불완전 Guide payload가 version만 올리고 migration을 영구 누락한다

- **심각도:** HIGH
- **계약:** v2 §2.9는 critical version 증가 시 pending Todo update, window 재계산, Activity가 함께 적용되어야 한다.
- **근거:**
  - `functions/src/lifecycle.js:388-448`은 item/rule이 없으면 Todo를 skip하지만 subscription version update는 생성한다.
  - `functions/src/firestore-adapter.js:333-391`은 이 partial plan을 commit한다.
  - 이후 같은 version update는 `functions/index.js:90-95`에서 skip된다.
- **재현:** `version=2`, `update_policy=critical` metadata만 올리거나 item 하나를 누락하면 subscription은 v2가 되지만 해당 Todo/Activity는 갱신되지 않는다.
- **영향:** 부분 migration이 성공으로 고정되어 자동 재시도가 불가능하다.
- **수정 방향:** 전체 Guide payload를 server에서 로드하고 모든 대상 mapping/anchor를 사전 검증한 뒤 원자적으로 version을 전진시킨다.

### DMV2-016. Member cascade가 done/skipped Todo도 archive하고 완료 이력을 지운다

- **심각도:** HIGH
- **계약:** C3는 삭제 대상 Member의 **pending** Todo만 archive하도록 한다.
- **근거:**
  - `functions/src/lifecycle.js:1-2,123-149`은 pending, done, skipped를 모두 archive한다.
  - `archiveFields`는 `completed_at`과 `completed_by`를 null로 만든다.
  - `functions/test/lifecycle.test.js:44-63`은 done Todo archive를 올바른 기대값으로 고정하고 있다.
- **재현:** 완료 Todo가 있는 Member를 삭제하면 해당 Todo가 archived로 바뀌고 completion provenance가 사라진다.
- **영향:** 가족 회고/완료 기록 손실.
- **수정 방향:** C3 cascade는 pending만 archive하고 done/skipped 처리 정책은 별도 결정으로 분리한다.

### DMV2-017. Member cascade가 삭제한 Subscription을 archived Todo가 계속 참조한다

- **심각도:** HIGH
- **계약:** v2 §2.8은 subscription hard delete 후 orphan Todo/Activity 참조가 남지 않아야 한다.
- **근거:**
  - `functions/src/lifecycle.js:123-149`의 Todo archive fields는 `subscription_id`를 제거하지 않는다.
  - `functions/src/firestore-adapter.js:252-270`은 같은 batch에서 subscription을 삭제한다.
- **재현:** subscription S를 참조하는 pending Todo가 있는 Member를 삭제하면 S는 사라지지만 archived Todo는 30일 동안 S를 계속 참조한다.
- **영향:** 구독 기반 조회/복원과 감사 해석이 깨진다.
- **수정 방향:** live FK와 historical snapshot을 분리하고 cascade에서 live reference를 정리하거나 tombstone 모델을 사용한다.

### DMV2-018. Pinned 일정 이동이 비표준 `.todoPinned` Activity로 저장되어 회고에서 누락된다

- **심각도:** MEDIUM
- **계약:** v2 §2.2와 §2.5는 개별/chain shift 성공 action을 모두 `.todoShifted`로 규정한다.
- **근거:**
  - `DataModelPolicy.swift:270-387`은 비표준 `.todoPinned`를 wire action으로 제공한다.
  - `TodoRepositoryActivityRepository.swift:116-136`은 pinned shift를 `.todoPinned`로 선택한다.
  - `ActivityFeedView.swift:37-46`의 Shifted filter는 `.todoShifted`만 표시한다.
- **재현:** pinned 날짜 이동 후 Shifted Activity filter를 선택하면 해당 기록이 나오지 않는다.
- **영향:** 정상 일정 변경 기록 누락.
- **수정 방향:** pinned 여부는 snapshot에 두고 action은 항상 `.todoShifted`로 저장한다.

### DMV2-019. Home Member filter가 `anchor_ref` fallback을 무시한다

- **심각도:** MEDIUM
- **계약:** v2 §2.5는 `subject_member_id` 또는 `anchor_ref.owner_member_id`로 Member Todo를 필터링한다.
- **근거:** `FamilyDataStore.swift:582-591`은 `todo.subjectMemberId`만 검사한다.
- **재현:** Subject가 Family이고 childA anchor를 쓰는 Todo에서 childA filter를 선택하면 Todo가 사라진다.
- **영향:** 유효한 Member 관련 Todo가 Home에서 누락된다.
- **수정 방향:** subject member가 없거나 별도일 때 anchor owner를 함께 판정한다.

### DMV2-020. Activity canonical 필드가 모델/Rules round-trip에서 유실된다

- **심각도:** MEDIUM
- **계약:** v2 §2.2는 `family_id`, `target_member_id`, `target_subscription_id`, `previous_status`를 canonical Activity fields로 정의한다.
- **근거:**
  - `DataModelPolicy.swift:392-400`의 `TodoActivity`는 해당 필드를 표현하지 못한다.
  - `TodoRepositoryActivityRepository.swift:181-197`은 `previous_status`도 읽지 않는다.
  - `parentodo-ios/firestore.rules:346-368`은 canonical target/family fields를 허용하지 않는다.
- **재현:** 완료 Activity raw document의 `previous_status="pending"`은 repository model로 읽는 순간 유실된다. subscription/member target은 새 write 자체가 Rules에서 거부된다.
- **영향:** 복원/감사 및 target별 Activity 조회가 불완전하다.
- **수정 방향:** Activity 모델, writer, reader, Rules를 canonical field 집합으로 동시에 맞춘다.

### DMV2-021. 대규모 Member cascade/Guide upgrade가 Firestore 500-write 한도를 넘는다

- **심각도:** MEDIUM
- **계약:** v2 C3/C4는 lifecycle 대상 수와 관계없이 cascade/upgrade 완료를 요구한다.
- **근거:**
  - `functions/src/firestore-adapter.js:252-270`은 Member Todo update, subscription delete, Activity를 한 batch에 넣는다.
  - `functions/src/firestore-adapter.js:375-386`은 family별 Guide migration 전체를 한 batch에 넣는다.
- **재현:** active Todo 499개 + subscription 1개 + Activity 1개인 Member cascade는 501 writes가 되어 commit이 계속 실패한다.
- **영향:** trigger retry로도 회복되지 않는 lifecycle 정체.
- **수정 방향:** idempotent progress marker/outbox와 bounded chunking을 사용한다.

## 4. 추가 contract drift

다음은 버그 가능성이 높지만 migration/권위 결정이 먼저 필요한 항목이다.

1. GuideSubscription 구현은 `started_at`, `anchor_ref.member_id`를 사용하지만 v2는 `subscribed_at`, `subscribed_by`, `anchor_ref.owner_member_id`를 기준으로 설명한다.
2. `TodoStatus`는 v2에 없는 legacy `open`, `deleted`를 계속 active/terminal 상태로 decode한다. `open`은 Home에서는 숨지만 일부 briefing/notification 경로에서는 active로 취급될 수 있다.
3. Cloud Function은 top-level `guides/{guideId}`를 감시하지만 Rules가 노출하는 Guide 경로는 `family/{familyId}/guides/{guideId}`다. 실제 Admin 배포 경로를 확정해야 한다.
4. 수동 Guide upgrade Activity는 실제 Parent actor 대신 `subscription.subjectMemberId`를 `created_by`로 기록한다.

## 5. 테스트가 현재 버그를 숨기는 지점

- production chain shift는 callable을 사용하지만 XCTest에서는 로컬 Firestore transaction 분기로 우회되어 callable 원자성을 검증하지 않는다.
- Member cascade unit test가 done Todo archive를 정답으로 고정해 C3의 pending-only 계약과 반대다.
- Guide upgrade test는 client `approveGuideUpgrade`를 직접 호출하므로 production critical Guide trigger를 통과하지 않는다.
- Guide upgrade test는 done/skipped exclusion, `updated_by`, 실제 actor를 검증하지 않는다.
- H8 Activity range + DESC query는 지정 integration suite에서 실제 feed API로 검증되지 않는다.
- pinned civil-date wire type, month/year min interval, non-day relative offset, concurrent resubscribe가 테스트되지 않는다.

## 6. 교차 검증 결과

`functions/src/lifecycle.js`의 순수 함수에 최소 재현값을 넣어 다음 결과를 직접 확인했다.

```text
arbitraryUpdateAccepted: true
arbitraryFieldsWritten: status=done, subject_member_id=other
monthIntervalViolation: 2026-01-31 → 2026-02-28, {month:1}을 28 < 30으로 거부
memberDeleteArchivedDone: done Todo를 archived로 변경하고 completed_at=null
recalculatedWindowWithMonthOffset: 기대 2026-03-01, 실제 2026-02-01
guideUpgradeUpdatedDoneIds: done-todo 포함
```

정적 코드 근거와 위 재현이 일치하므로 전체 판정은 **BLOCK**이다.

기존 Functions test suite도 실행했으며 12개가 모두 통과했다. 이는 구현이 계약을 만족한다는 뜻이 아니라, §5에 적은 누락 시나리오가 현재 테스트에 없거나 반대 기대값으로 고정되어 있음을 보여준다.

## 7. 권장 수정 순서

1. `commitChainShift`를 strict schema + Admin transaction으로 재작성하고 direct schedule writes를 Rules에서 차단한다.
2. offline operation log와 Todo별 ordered mutation queue를 구현한다.
3. hard delete/lifecycle를 Todo+Activity server transaction으로 통합한다.
4. civil-date `ShiftIntent` wire migration과 server Calendar parity를 완료한다.
5. anchor owner query, pending-only Guide/Member cascade, resubscribe idempotency를 수정한다.
6. production callable/trigger를 통과하는 emulator integration test로 위 버그들을 고정한다.
