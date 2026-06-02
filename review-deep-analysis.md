# data-model-decisions.md 깊은 검토: §2.1~§2.8

> 작성: 2026-04-25
> 범위: §2.1 ShiftIntent ~ §2.8 Round 2 추가 제약
> 목표: 모순(contradictions), 불명확(ambiguities), 구현 불가능(implementation blockers), 경계 케이스(edge cases) 발굴

---

## 📋 검토 항목별 정리

### §2.1 ShiftIntent 편집 모델

**핵심 정책**: `ShiftIntent = none | relativeOffset | pinned`

**불명확점**:

1. **§2.1 Client Invariants 해석 — (schedule_rule/anchor_offset 없을 때 shift_intent 제약)**
   - 규칙 섹션:
     ```
     - (schedule_rule=nil, anchor_offset=nil, shift_intent=.none) — 스케줄 소스 없음 ✅
     - (schedule_rule=nil, anchor_offset=nil, shift_intent=.relativeOffset) — baseline 없이 offset 불가 ✅
     ```
   - 문제: `.pinned`는 mention이 없음!
   - **질문**: `(schedule_rule=nil, anchor_offset=nil, shift_intent=.pinned("2025-06-15", ...))` 조합이 **허용되는가**?
     - 문서 다른 곳에서 ".pinned는 baseline 무관"이라고 했는데...
     - 하지만 Client Invariants에는 이 조합이 나열되지 않음
   - **영향**: resolveWindow의 logic (line 107-119)을 보면 `.pinned`는 baseline 무시하고 직접 반환
     - 따라서 `baseline == nil`이어도 `.pinned`는 동작
     - 그렇다면 Client Invariants는 **incomplete**? 아니면 암묵적으로 허용?

2. **Pinned 타입: String vs Date vs Both**
   - 결정 섹션 (line 82-88):
     ```
     pinned(start: String, end: String, precision: Precision)  // civil date string
     **타입 명시**: Swift 런타임도 String (YYYY-MM-DD)
     ```
   - **문제**: 왜 String인가? (사유: TZ 이동 시 밀림 방지)
   - 하지만 §5.1 와이어 포맷은 아직 미확인 → snapshot test Acceptance를 통과해야 함
   - **경계 케이스**: 
     - 로컬 타임존이 "Asia/Seoul"에서 "America/NewYork"으로 변경
     - String "2025-06-15"는 불변인가? → Yes, 명시됨
     - 그런데 Civil date + local TZ의 의미가 명확한가?
       - "2025-06-15 00:00:00 America/NewYork"를 나중에 Asia/Seoul TZ에서 읽으면?
       - resolveWindow가 어떤 TZ 기준으로 계산하는가? (§2.1 Calendar/TimeZone 정책에서 "device TimeZone 사용"이라 했으나, String 날짜는 TZ 무관)
       - **결론**: String 고정이므로 TZ 이동은 실제로는 window 계산 시점의 device TZ만 영향 (String 자체는 변하지 않음) ✅

3. **sort_order와 chronological 순서의 독립성**
   - §2.1 sort_order 시맨틱 (line 214-216):
     ```
     sort_order = 표시/sequence 순서. window = 실제 일정.
     엇갈려도 데이터 유효.
     ```
   - **문제**: "엇갈려도 유효"는 데이터 일관성 측면이지, **UI/logic 측면에서 문제 없는가**?
     - 예: 뷰별로 정렬 축이 다름 (구독 상세: sort_order, 홈: window 기준)
     - 만약 sort_order와 window 순서가 반대라면?
       - 구독 상세에서 "1, 2, 3"이지만 홈에서는 "3, 2, 1"?
       - UI 혼란 없나? ← **UI 정책 트랙에서 다루기로 함 (§4.1)**
   - **경계 케이스**: 사용자가 Todo 1을 shift해서 chronologically 3 위치로 이동
     - sort_order는 유지 (1000)
     - window는 변경
     - Chain shift 대상 판정은 chronological (`window_start > edited.window_start`) 사용 ✅
     - 이 경우 sort_order 기반 "이전" 판정과 다를 수 있음 → chain 로직과 무관하므로 OK

---

### §2.2 재계산 대상 범위

**핵심 정책**: `status ∈ {done, skipped, archived}` 또는 `shift_intent = .pinned`이면 건드리지 않음

**명확성 확인**:
- M3 Acceptance (line 294-313): archived todo restore 시 baseline 재계산
  - ✅ 구체 표 추가됨 (이미 해결된 #3)
  - 각 ShiftIntent 타입별로 복원 동작 명시

**불명확점**:
1. **Archive → Restore 시 shift_intent 정책**
   - §2.2 M3 (line 307-310):
     ```
     ".relativeOffset 복원의 동작":
     - Offset 값(+3M)은 변하지 않음 (유저 의도 보존)
     - Baseline은 현재 anchor 기반 재계산
     ```
   - **문제**: ".none"인 경우는 어떻게 처리?
     - Acceptance (line 289-291): status 변경만 있고 shift_intent는 미언급
     - 예: archived pending Todo with shift_intent=.none + anchor 변경 후 복원
       - baseline은 **새로운 anchor 기반으로 재계산** ✓ (line 303 표에서 확인)
     - 이건 타당함 (anchor 기반 todo니까 anchor 변경 후 baseline 갱신)

---

### §2.3 과거 window 처리 + 3-pattern + chain

**핵심 정책**: Rescheduling 패널로 라우팅 + 3-pattern 다이얼로그

**명확성 확인**:
- ✅ 3-pattern 정의 명시 (①soloRelative, ②soloPinned, ③withChain)
- ✅ Chain 대상 판정: chronologically 이후 (sort_order 아님)
- ✅ Min-interval 검증: "previous" 정의 명시 (M1, line 351-360)
  - Rule 기반 Todo만 제외하는 이유 명시
  - 첫 Todo 예외 처리

**불명확점 — CRITICAL**:

1. **Chain 전파 중 pending → done → pending revert의 min-interval 검증**
   - §2.3 M8 (line 364-373): Chain shift 중 done Todo 처리
     ```
     1. 전파 계속: done Todo는 건너뛰고 다음 pending까지 전파
     2. Done Todo도 "previous" 후보 포함
     3. Pending 상태인 것만 본인 min-interval 재검증
     4. Done Todo의 retroactive 재검증은 안 함
     ```
   - **장면**: A(1차, done), B(2차, pending), 둘 다 DTaP 4주 규칙
     - User shift B를 3주 뒤로 이동 + chain shift
     - A는 done이므로 건너뜀
     - B의 min-interval 검증: A(done) ↔ B(pending) = 3주 → **위반!**
     - Hard block 된다 (M8 line 372)
   - **문제**: Done→Pending revert와의 일관성
     - Revert (M8 line 375-387): 다이얼로그 + 배지 ("hard block 아님")
     - Chain shift: hard block
     - **왜 다른가?** (설명은 있음: line 383-385)
     - "Chain shift = 유저가 의도적으로 todo를 밀고 있음 → 의료 안전 위반은 명시적 차단"
     - "Revert = 위치 이동이 아닌 완료 취소 → 위반은 부수 효과"
     - **해석 타당성**: ✅ 이미 #4에서 해결됨

2. **Min-interval 검증의 "previous" 순서 기준**
   - M1 (line 356):
     ```
     **순서** (M1): Guide의 배포 시점에 정의된 순서 (sort_order 기반). 
     Phase 1에서는 Rule 기반 Todo의 sort_order는 immutable.
     ```
   - **문제**: sort_order가 immutable인데, 재조정 후 min_interval 검증을 **최종 sort_order 기반**으로 한다고 함
     - Phase 1 제약: Rule Todo는 UI reorder 안 함 → sort_order 변하지 않음
     - 따라서 "최종 sort_order" = "원래 sort_order" ✓
   - **Phase 2 예상**: "Rule Todo도 reorder 허용"하면?
     - min_interval 검증이 재평가되어야 하는데, 문서에서 "Phase 2로 미룬 항목"으로 표시 (line 431)
     - OK

3. **Chain shift 중 .done 상태 todo의 "다음 pending 찾기"**
   - M8 (line 368): "done Todo는 건너뛰고 sort_order상 다음 pending Todo까지 전파 계속"
   - **문제**: "sort_order상 다음"이면, 실제로는 chronologically 이후가 아닐 수도 있음?
     - 예: Todo 1(done, window=2024-06-01), Todo 2(pending, window=2024-05-01, sort_order 높음)
     - Chain 대상은 "chronologically 이후" 판정인데, "sort_order 다음"은 다를 수 있음
   - **확인**: line 349에서 "chain 대상 판정 = chronologically 이후" → sort_order와 무관
   - **따라서 M8 line 368의 표현 재확인 필요**: "sort_order상 다음"이 아니라 **"chronologically 이후인 다음 pending"** 이어야 함
   - **현재 문서 상태**: **명확하지 않음** ← NEW ISSUE #11

---

### §2.4 가족 동기화

**핵심 정책**: LWW + Activity Log

**명확성 확인**:
- ✅ Action 카탈로그 구조 명시
- ✅ TodoSnapshot 모델 (§2.4에 명시된 필드만, anchor_ref/anchor_offset/schedule_rule 제외)
  - 이미 #7에서 해결됨 (dangling-ref 우려는 unfounded)

**불명확점**:

1. **Activity Log에서 TodoSnapshot vs Todo reference**
   - §2.4 (line 466):
     ```
     before_snapshot: [TodoSnapshot]  // action 직전 상태
     after_snapshot: [TodoSnapshot]   // action 직후 상태. .todoCreated는 before=[]
     ```
   - **문제**: `.todoCreated` action에서 before_snapshot은 공집합?
     - 맞음 (명시됨, line 467)
   - **문제**: 과거 Activity snapshot을 읽을 때, 참조된 Todo가 hard delete되면?
     - snapshot이 자체 완결되므로 OK (이미 #7 해결됨)
   - 하지만 **snapshot의 필드 정의가 완전한가?**
     - line 600: "TodoSnapshot은 shift_intent 포함하되, anchor_ref/anchor_offset/schedule_rule 제외"
     - **확인**: shift_intent를 저장하면, .relativeOffset이나 .pinned 데이터도 보존?
     - Yes (shift_intent는 union enum이므로)
   - ✅ OK

2. **Activity Log의 "target_todo_ids"와 Chain shift**
   - §2.4 (line 463):
     ```
     target_todo_ids: [String]  // chain 시 여러 개, Member cascade 시 여러 개
     ```
   - **문제**: 수백 개 Todo를 chain shift할 때, target_todo_ids가 배열로 저장?
     - Firestore 배열 크기 제한 없음 (문서 크기 제한 1MB)
     - Phase 1은 동일 구독 내 10~50개 정도 예상 → OK
   - ✅ OK

---

### §2.5 Member 삭제 정책

**핵심 정책**: Soft delete + 30일 후 hard delete + 10초 Undo window

**명확성 확인**:
- ✅ Status 전이 다이어그램 명시 (line 680-701)
- ✅ Archive 경로 A/B/C 재정의 (line 653-674)
  - 이미 #2에서 해결됨
- ✅ M2 오프라인 Undo 3경로 (line 731-740)
  - 이미 #5에서 해결됨
- ✅ M5 previous_status 필드 (line 722-727)
  - 이미 #8에서 **부분 해결**

**불명확점 — MEDIUM**:

1. **M5 previous_status의 Activity Log TTL 독립성 재검토**
   - §2.5 M5 (line 722):
     ```
     Activity Log TTL(Phase 2)에 무관하게 복원 가능성을 보장
     ```
   - **재검토 필요**: 이 문장이 정확한가?
     - Phase 1에는 Activity Log TTL이 없음 (Phase 2 도입 예정)
     - `previous_status` 필드는 Todo 문서에 있음
     - 따라서 **Activity Log 없이도** `previous_status` 값만으로 restore 가능
   - **논리**:
     - User: Todo archive → previous_status = "pending" 기록 (Todo 필드)
     - Activity Log: .todoArchived 기록 (TTL은 Phase 2)
     - Phase 2에서 Activity TTL 적용되어도 → Todo.previous_status는 유지
     - Restore: Todo.status = previous_status 복원 가능 ✓
   - **하지만 Cloud Function은 어떻게?** (line 715-716)
     ```
     archived (pending_purge_at=now) → hard delete pending_purge_at + 10s
     archived (pending_purge_at=nil) → hard delete archived_at + 30일
     ```
   - Cloud Function이 **어디서 trigger되는가?**
     - Firestore document write 이벤트? → Cloud Functions for Firebase
     - Scheduled? → Cloud Scheduler
   - **문제**: Cloud Function이 delete 판정을 언제 하는가? **Activity Log를 읽나?**
     - 아니다. Todo 문서 자체의 필드(`archived_at`, `pending_purge_at`)만 읽음
     - Activity Log와 무관 ✓
   - ✅ OK (이미 해결)

2. **M5 previous_status 불변식과 상태 전이**
   - Acceptance (line 784):
     ```
     불변식: status == .archived ⇔ archived_at != nil ⇔ previous_status != nil
     ```
   - **검증**:
     - Archive 진입: `status = .archived, archived_at = now, previous_status = pending/done/skipped`
     - Restore: `status = previous_status, archived_at = nil, previous_status = nil` 동시 리셋
   - **문제**: 만약 복원 도중 네트워크 실패하면?
     - Client: `status = pending, archived_at = nil, previous_status = nil` 로컬 업데이트
     - Server: update 실패 (404 또는 timeout)
     - **결과**: 로컬만 restore, Server는 여전히 archived
     - 새로고침 시: Server 반영 (여전히 archived)
     - **UI 상태**: Optimistic → 나중에 재동기화 (불변식 깨짐 순간 발생)
   - **Acceptance에 테스트 케이스 추가 필요** ← NEW ISSUE #12

---

### §2.6 Guide 구독 (Subscription) — Lifecycle과 Archive

**핵심 정책**: `subscription_id = "${guide_id}__${member_id}"` (deterministic)

**명확성 확인**:
- ✅ Subscription Lifecycle 명시 (4가지 상태)
  - ① 활성, ② 종료, ③ 종료 후, ④ 재구독
- ✅ 재구독 정책 (C3, line 906-1003)
  - hasEdits 판정 + 다이얼로그 분기
  - Transaction 범위 명시
- ✅ §2.6과 §2.1 Client Invariants 연결 (규칙 삭제 정책)

**불명확점 — HIGH (부분적으로 #6, #9와 겹침)**:

1. **subscription_id deterministic 규칙과 Member deletion의 관계**
   - **문제**: subscription_id = "${guide_id}__${member_id}"
     - Member soft delete → member_id는 그대로인가?
     - Member hard delete → subscription_id에 embedded된 member_id는 orphan?
   - **확인**: §2.5 (line 630-635):
     ```swift
     struct Member {
         var archived_at: Timestamp?
         var deletion_reason: DeletionReason?
         var scheduled_hard_delete_at: Timestamp?
     }
     ```
   - member_id 필드 자체는 변하지 않음 (문서 hard delete 전까지)
   - Hard delete 시: 문서 자체가 삭제 → subscription document의 `anchor_ref.owner_member_id` 참조가 orphan
   - **Firestore Rules에서 보호되나?** (line 865-867):
     ```javascript
     allow update: if resource.data.guide_id == request.resource.data.guide_id
       && resource.data.anchor_ref.owner_member_id == request.resource.data.anchor_ref.owner_member_id
     ```
   - **문제**: 이 규칙은 "업데이트 시 member_id 변경 금지" ← 맞음
   - 하지만 member 문서가 hard delete되면? 
     - subscription 문서에 `anchor_ref = {owner_member_id: "deleted_member_id", ...}`가 남음
     - **Query**: fetchArchivedPending(subscription_id)는 작동 (subscription 문서 자체만 읽음)
     - **하지만**: resolveWindow에서 anchor 값을 fetch할 때는?
       - `Member[anchor_ref.owner_member_id]` 조회 → 404?
     - **Acceptance 테스트 필요**: "Member hard delete 직후 subscription 기반 Todo 재계산" ← NEW ISSUE #13

2. **재구독 경로 2 (reset)에서의 activity 기록**
   - §2.6 (line 978):
     ```
     Activity: .subscriptionSubscribed + reset 경로인 경우 .todoCreated 묶음
     ```
   - **문제**: reset 경로에서 새로 생성된 Todo도 activity에 기록?
     - 문서 설명은 애매함 ("reset 경로인 경우 .todoCreated 묶음")
     - **구체화 필요**: 
       - `.subscriptionSubscribed` 1건 (target_subscription_id = subscription.id)
       - + `.todoCreated` N건? (각 새로 생성된 Todo? 아니면 요약 1건?)
   - **Acceptance** (line 1037):
     ```
     Activity: 재구독은 .subscriptionSubscribed 1건 
     (개별 .todoRestored 분리 안 됨)
     ```
   - **이것은 resume 경로를 설명**. **reset 경로는?** ← NEW ISSUE #9 (이미 언급됨)

3. **Unsubscribed subscription의 upgrade 정책**
   - 마이그레이션 필터 (line 820-825):
     ```swift
     subscription.unsubscribed_at == nil   // 해지된 구독은 마이그레이션 대상 아님
     ```
   - **이유**: 논리적 타당 (해지 구독은 비활성, 버전 업그레이드 무의미)
   - **하지만 User Expectation**:
     - "이 가이드를 다시 쓰기로 결정했어! 최신 버전으로!"
     - Resubscribe 직후 "버전 업그레이드 대기 중" 다이얼로그 나타남 (line 1002)
     - **이건 타당**: 재구독 후 현재 버전 확인 → v2 > subscription.guide_version → upgrade 제안
   - ✅ OK

---

### §2.7 다중 멤버 지원

**핵심 정책**: "모두 관리자" 전제 + Subject ≠ Anchor

**명확성 확인**:
- ✅ SubjectKind 3종 (member / family / undetermined)
- ✅ Subject ≠ Anchor 표 (line 1220-1235)
- ✅ Phase 1 제약 명시 (guide anchor_ref.kind == .birthDate)

**불명확점**:

1. **Extended Member와 archive/delete 정책의 일관성**
   - §2.7 (line 1112-1113):
     ```
     Extended Member의 삭제/archive 정책은 Child와 동일: 
     soft delete + 관련 Todo는 archived 상태로 전이, 30일 후 hard delete.
     ```
   - **문제**: §X1 (Member archive cascade)에서:
     ```
     subject_member_id == 해당 멤버인 Todo들을 cascade archive
     ```
   - **그런데 Extended Member archive 시 cascade되나?**
     - 문서에서 명시 안 됨 (Child 대상으로만 "다이얼로그" 언급)
     - Extended Member도 "Member"이므로 같은 로직이어야 함
   - **확인**: X1 (line 1287-1291):
     ```
     2. 시스템이 subject_member_id == 해당 멤버 && status ∈ {pending, done, skipped} 
        Todo 개수 집계
     3. 다이얼로그
     ```
   - **"해당 멤버"는 role 구분 없음** → Extended Member도 포함 ✓
   - ✅ OK

2. **subject_kind == .family / .undetermined 인 Todo와 Member archive 다이얼로그**
   - X1 (line 1288):
     ```
     subject_member_id == 해당 멤버인 Todo들을 cascade archive
     ```
   - **문제**: subject_kind == .family인 Todo는 `subject_member_id == nil`
     - 따라서 "subject_member_id == member.id" 조건에 매칭되지 않음
     - Member A archive 시 subject_kind == .family Todo는 cascade 안 됨
   - **이건 의도적인가?**
     - member A archive = "A를 아카이브한다"
     - 가족 공통 todo는 "A"와 무관하므로 cascade 안 하는 것이 맞음 ✓
   - ✅ OK (의도적이고 타당)

3. **deletion_reason 설정 시점과 값**
   - §2.5 (line 637-641):
     ```swift
     enum DeletionReason {
         case selfLeft        // 본인 탈퇴
         case removedByOther  // 타인에 의한 추방
         case accountDeleted  // Auth 계정 삭제 (GDPR)
     }
     ```
   - **문제**: Member archive 다이얼로그 (§X1)에서 "예, 같이" 승인 시
     - Member의 `deletion_reason`은 뭘로 설정되나?
     - `.selfLeft`? `.removedByOther`? 아니면 **null**?
   - **문서에서 명시 없음** ← NEW ISSUE #10-3 (이미 언급)

---

### §2.8 Round 2 추가 제약

**핵심 정책**: X1 (Member cascade) + X2 (Rule snapshot 보존)

**명확성 확인**:
- ✅ X1과 X2의 "Archive = 유저 직접" 원칙 일관성

**불명확점**:
- 없음 (X1/X2는 이미 상세히 기술됨)

---

## 🔴 새로운 이슈 상세 분석 (NEW)

### #11: Chain shift 중 done Todo 건너뛰기의 "다음" 정의 — HIGH

**위치**: §2.3 M8:368

**문제**:
```
1. done Todo는 건너뛰고 sort_order상 다음 pending Todo까지 전파 계속
```

vs

```
(line 349, 419) chain 대상 판정 = chronologically 이후 (sort_order 아님)
```

**구체 장면**:
- Todo 1: pending, window=2024-06-01, sort_order=1000
- Todo 2: done, window=2024-06-05, sort_order=2000
- Todo 3: pending, window=2024-05-01, sort_order=3000

Chain shift 대상을 "chronologically 이후" 로직에 따르면:
- Todo 1 (2024-06-01)을 2024-06-10으로 shift
- Todo 2는 done이므로 건너뜀
- 다음 pending은? **chronologically 이후는 없음** (Todo 3 = 2024-05-01 < 2024-06-01)
- 따라서 chain 전파 멈춤

반대로 "sort_order상 다음"이면:
- sort_order 1000 > 2000인 Todo 3
- Todo 3이 shift 대상

**해결**: 문서에서 명확히:
- M8 line 368: "sort_order상 다음"이 아니라 "**chronologically 이후인 다음 pending**"
- OR: done Todo를 건너뛰지만, **chronological 순서 유지**

**Acceptance 테스트 추가**:
```
Todo 1(pending, 2024-06-01, sort_order=1000),
Todo 2(done, 2024-06-05, sort_order=2000),
Todo 3(pending, 2024-05-15, sort_order=3000)

Shift Todo 1 → 2024-06-20 with chain
→ 예상: Todo 3도 shift (chronologically 이후이므로)
```

---

### #12: Restore 중 네트워크 실패 시 불변식 깨짐 — MEDIUM

**위치**: §2.5 M5, Acceptance

**문제**:
```swift
// Client optimistic:
todo.status = .pending
todo.archived_at = nil
todo.pending_purge_at = nil
todo.previous_status = nil  // 로컬 업데이트

// Server update 실패 (404)

// 결과: 불변식 깨짐?
```

불변식 (line 784):
```
status == .archived ⇔ archived_at != nil ⇔ previous_status != nil
```

**분석**:
- Client: status = pending (unarchived) ✓
- Server: 실제로는 여전히 archived
- **불변식 검증**: status == .archived? No. archived_at == nil? Yes. previous_status == nil? Yes.
  - 로컬만 보면 불변식 OK
  - 하지만 Server와 불일치

**영향**:
- 새로고침 시: Server 동기화 → archived 상태 복귀
- **Optimistic update 철학**: Client 최후 write 우선 → 동기화 시 서버 반영
- **UI**: "복원되었습니다" → 새로고침 후 다시 archived 표시
- **사용자 경험**: UX noise 발생

**해결 방법**:
1. **낙관적 업데이트 허용** (현재 정책) + **동기화 재시도 로직**
   - 실패 시 토스트: "복원되었습니다" (낙관적)
   - Background sync 5초 후 재시도
   - 실패 시 토스트 업데이트: "복원 실패. 네트워크를 확인하세요"
   
2. **Acceptance test 추가**:
   ```
   - 경로 2A: Server hard delete 완료 + 네트워크 timeout
     → 로컬: pending, 서버: hard delete
     → 새로고침: 404 또는 missing
     → UI: "복원된 상태 표시 유지" + "동기화 재시도 토스트"
   - 경로 2B: 같은 상황에서 명시적 새로고침
     → API 호출 → 404/missing → todo 문서 제거
   ```

---

### #13: Member hard delete 후 subscription anchor_ref orphan — MEDIUM

**위치**: §2.6 (subscription_id deterministic) + §2.5 (Member hard delete)

**문제**:
```
subscription_id = "${guide_id}__${member_id}"  (deterministic, immutable)

Member hard delete → member_id 자체는 변하지 않음 (문서만 삭제)
→ subscription.anchor_ref.owner_member_id = "deleted_member_id"
```

**영향 범위**:
1. **Firestore Rules** (line 865-867):
   ```javascript
   allow update: if resource.data.anchor_ref.owner_member_id == request.resource.data.anchor_ref.owner_member_id
   ```
   - 이것은 "업데이트 시 멤버 ID 불변" 강제 (orphan 참조 생성 방지)
   - ✓ OK

2. **resolveWindow 로직**:
   ```swift
   func resolveWindow(_ todo: Todo) -> Window {
       let anchor = fetchAnchor(todo.anchor_ref.owner_member_id)  // 404!
       // ...
   }
   ```
   - Member 문서 hard delete → fetchAnchor는 404 반환
   - **crash 위험** ← NEW ISSUE

3. **Resubscribe 시**:
   ```swift
   let archivedPending = try await fetchArchivedPending(subscription_id)
   // 이것은 subscription 문서만 읽으므로 OK
   // 하지만 복원 후 window 재계산 시 anchor fetch → 404
   ```

**해결 방안**:

1. **Member hard delete 전에 cleanup**:
   - subscription 컬렉션 스캔: `anchor_ref.owner_member_id == member_id`
   - 이미 done/skipped인 todo는 무시
   - archived pending todo는 유지 (historical reference)
   - **pending todo는 자동 archive** (member 삭제의 필연적 결과)

2. **resolveWindow에 fallback**:
   ```swift
   func resolveWindow(_ todo: Todo) -> Window? {
       guard let anchorRef = todo.anchor_ref else { return nil }
       guard let anchor = fetchAnchor(anchorRef) else {
           // Member hard delete된 상황
           // 옵션 1: pinned 강제 (window 보존)
           // 옵션 2: UI에서 "앵커 멤버 삭제됨" 배지 표시
           return nil  // fallback
       }
       return calculateWindow(anchor, anchorRef, todo)
   }
   ```

3. **Cloud Function (Member hard delete)** 추가:
   ```
   Trigger: Member hard delete
   1. pending todos with anchor_ref.owner_member_id = member_id
      → status = .archived, archived_at = now
   2. done/skipped todos
      → 그대로 유지 (historical record)
   3. Activity Log: .memberDeleted (cascade archive 기록)
   ```

4. **Acceptance test**:
   ```
   - Member A hard delete
   - A subject pending todo들 → archived (cascade)
   - A anchor_ref pending todo들 → archived (cascade)
   - 새로고침 후 resolveWindow → null 또는 pinned fallback
   ```

---

### #6 Deep Dive: Subscription ID와 Member deletion (기존 미해결)

**문서 언급**: line 159-180 (review-contradictions.md)

**상태**: 부분 해결 (#13으로 전환)

---

### #8 Deep Dive: M5 previous_status와 Activity Log TTL (기존 미해결)

**문서 언급**: line 210-237 (review-contradictions.md)

**확인 결과**: ✅ 이미 해결됨 (이전 세션에서)

**근거**:
- Activity Log TTL(Phase 2)와 무관하게 복원 가능 ← Todo.previous_status 필드로 보장
- Cloud Function은 Todo 문서의 필드만 읽음 (Activity와 무관)
- Acceptance (line 784): 불변식 명시됨

---

### #9 Deep Dive: Resubscribe reset 경로 activity 기록 (기존 미해결)

**문서 언급**: line 239-262 (review-contradictions.md)

**문제**:
```
Activity: .subscriptionSubscribed + reset 경로인 경우 .todoCreated 묶음
(line 978)
```

vs

```
Activity: 재구독은 .subscriptionSubscribed 1건 (개별 .todoRestored 분리 안 됨)
(line 1037, Acceptance)
```

**분석**:
- Line 1037은 **resume 경로만** 설명
- Reset 경로는? 새로운 Todo 생성 (line 965)
  - 생성된 Todo들도 Activity에 `.todoCreated`로 기록되는가?

**정책 명확화 필요**:
```
Resume 경로:
- Activity: .subscriptionSubscribed 1건 (target_todo_ids = restored todo IDs)

Reset 경로:
- Activity: .subscriptionSubscribed 1건
- + (옵션 1) .todoCreated N건 (각각)
- + (옵션 2) 요약 1건 (target_count = N개)
```

**권장**: **옵션 1** (각각 기록)
- 이유: 과거 기록 추적성 (각 todo의 생성/편집/완료 타임라인 재구성 가능)

---

### #10 Deep Dive: Member archive cascade와 Subject mismatch (기존 미해결)

**문서 언급**: line 266-289 (review-contradictions.md)

**문제 1 — Subject member_id 불일치** ✅ (타당함)
```
Member A archive → subject_member_id == A인 todo만 cascade
→ Member B subject todo는 cascade 안 함 (의도적, 타당)
```

**문제 2 — Subject family/undetermined** ✅ (타당함)
```
Member archive 시 cascade 필터: subject_member_id == member_id
→ subject_kind == .family (subject_member_id == nil) → 매칭 안 됨
→ 가족 공통 todo는 cascade 안 함 (의도적, 타당)
```

**문제 3 — deletion_reason 미명시** 🔴 (NEW)
```
Member archive 다이얼로그 "예, 같이" 승인 시
Member.deletion_reason은 뭘로 설정?
```

**현재 문서**: 명시 없음

**영향**:
- `deletion_reason` enum (line 637-641):
  ```
  case selfLeft       // 본인 탈퇴
  case removedByOther // 타인에 의한 추방
  case accountDeleted // Auth 계정 삭제
  ```
- Member archive ≠ 위 3가지 (deletion_reason은 **삭제 사유**, archive는 **임시 숨김**)

**명확화 필요**:
```
Member soft delete (archived) vs hard delete (deleted):
- Archived: deletion_reason = null (아직 완전 삭제 아님)
- Hard delete: deletion_reason = selfLeft/removedByOther/accountDeleted
```

**또는**: 
```
Archive 다이얼로그 "예, 같이" → Member.archived_at 세팅
Hard delete 경로에서만 deletion_reason 기록
```

---

## 🔴 새로운 이슈 (NEW)

| # | 제목 | 심각도 | 위치 | 상태 |
|---|------|--------|------|------|
| 11 | Chain shift 중 done Todo 건너뛰기의 "다음" 정의 | HIGH | 2.3 M8:368 | 명확화 필요 |
| 12 | Restore 중 네트워크 실패 시 불변식 깨짐 | MEDIUM | 2.5 M5 | Acceptance test 추가 |
| 13 | Member hard delete 후 subscription anchor_ref orphan | MEDIUM | 2.6 + 2.5 | Cloud Function + Cleanup |

---

## 📊 현황 정리

### ✅ 해결됨 (총 7개)
1. #1 Guide 마이그레이션 archive 모순
2. #2 Archive 경로 A/B/C 재정의
3. #3 Archived Todo Restore baseline 재계산
4. #4 Done→Pending revert와 Chain shift 정책 차이
5. #5 Offline Undo 낙관적 업데이트
6. #7 Activity TodoSnapshot 완결성
7. #8 M5 previous_status와 TTL 독립성

### 🟡 진행 중 (총 4개)
6. Subscription ID와 Member deletion (재확인 필요)
8. M5 previous_status와 Activity Log TTL (복원 트리거 재검증)
9. Resubscribe reset 경로 activity 기록 (불명확)
10. Member archive cascade와 Subject mismatch (deletion_reason 미명시)

### 🆕 새로 발견 (총 3개)
11. Chain shift 중 done Todo 건너뛰기
12. Restore 실패 시 불변식
13. Member hard delete 후 subscription orphan

---

---

## 📊 최종 정리: 해결 경로별 우선순위

### Tier 1: 즉시 문서 개정 (문서 명확화)
| # | 제목 | 조치 | 영향도 |
|---|------|------|--------|
| 11 | Chain shift done Todo 건너뛰기 정의 | §2.3 M8 line 368 개정: "sort_order상 다음" → "chronologically 이후 pending" | HIGH |
| 10-3 | deletion_reason 명시 | §X1 다이얼로그 섹션 추가: archived vs hard delete 시점 명확화 | MEDIUM |
| 9 | Reset 경로 activity 기록 | §2.6 Acceptance 추가: reset 경로는 `.todoCreated` N건 기록 | MEDIUM |

### Tier 2: Acceptance test 추가 (테스트 추가)
| # | 제목 | 조치 | 파일 위치 |
|---|------|------|----------|
| 12 | Restore 네트워크 실패 | 3개 경로 각각 테스트: success / 404 / timeout | §2.5 Acceptance (R2-M2) |
| 13 | Member hard delete orphan | 1) Cascade archive 테스트 2) resolveWindow fallback | §2.5 / §2.6 Acceptance |

### Tier 3: 구현 레벨 정책 추가 (§4.4 Code 정리)
| # | 제목 | 조치 | 관련 섹션 |
|---|------|------|----------|
| 13 | Member hard delete cleanup | Cloud Function 추가: pending todo auto-archive | §2.5 / Cloud Function |
| 12 | Restore retry 로직 | Background sync 5초 후 재시도 + 토스트 업데이트 | §2.5 Offline Undo |

---

## ✅ 최종 현황

### 완전 해결 (Tier 1 문서화)
- #1, #2, #3, #4, #5, #7 (6개)
- #8, #6 (2개, 부분적으로 확인)

### 개정 필요 (Tier 1 + Tier 2)
- #11: 문서 명확화 (1-2줄)
- #10-3: deletion_reason 명시 (섹션 추가)
- #9: reset 경로 activity (Acceptance 추가)
- #12: Restore 실패 테스트 (Acceptance 추가)
- #13: Member hard delete 정책 (Cloud Function + Cleanup)

### 후속 세션 (Tier 3 구현)
- §4.2 Firestore Rules (deletion_reason enum, subscription ID 규칙)
- §4.4 Cloud Function (Member hard delete trigger)
- §4.4 Code cleanup (Status.deleted 제거, previous_status 필드 추가)

---

## 📝 권장 문서 개정안

### 추가 1: §2.3 M8 line 368 개정

**현재**:
```
1. **전파 계속**: done Todo는 건너뛰고 sort_order상 다음 pending Todo까지 전파 계속
```

**개정안**:
```
1. **전파 계속**: done Todo는 건너뛰고 **chronologically 이후인 다음 pending Todo**까지 전파 계속.
   (주의: sort_order가 아니라 window 기준이므로, sort_order 순서와 다를 수 있음 — line 349 "chain 대상 판정" 참조)
```

---

### 추가 2: §X1 Member archive cascade 다이얼로그 확장

**현재**:
```
5. Activity Log: `.memberArchived` 1건 + `target_todo_ids`에 연쇄 대상 포함
```

**추가 섹션 (다이얼로그 직후)**:
```
**Member deletion_reason 정책**:
- Archive (다이얼로그 "예, 같이"): Member.archived_at = now, deletion_reason = **null** (아직 hard delete 아님)
- Hard delete (30일 후 또는 수동 "영구삭제"): Member.deletion_reason = selfLeft / removedByOther / accountDeleted

즉, deletion_reason은 **hard delete 시점**에만 세팅되며, archive 단계에서는 null 유지.
```

---

### 추가 3: §2.6 Acceptance (C3) 확장 - reset 경로

**현재**:
```
- Activity: 재구독은 `.subscriptionSubscribed` 1건 (개별 `.todoRestored` 분리 안 됨)
```

**개정안**:
```
- **Resume 경로**: Activity `.subscriptionSubscribed` 1건 (target_subscription_id, target_todo_ids = restored)
- **Reset 경로**: Activity `.subscriptionSubscribed` 1건 + 새로운 Todo들은 `.todoCreated` N건 기록
  (생성 타임라인 재구성 가능하도록 각각 기록, summary 아님)
```

---

### 추가 4: §2.5 M5 - Restore 네트워크 실패 케이스

**Acceptance (R2-M2) 확장**:
```
#### 경로 2B: Server hard delete 완료 후 Restore 재시도

- 상황: User는 10초 Undo 토스트 중 "복원" 클릭 → local cache 업데이트
  하지만 네트워크 지연으로 server hard delete 이미 완료됨
- Server의 update call → 404 (missing) 또는 FAILED_PRECONDITION
- **Client 처리**:
  1. Optimistic: local state (status=pending) 유지, UI "복원되었습니다"
  2. Background sync: 5초 후 재시도 (fetch todo → 404)
  3. 재시도 실패 시: 토스트 업데이트 "복원 실패. 네트워크를 확인하세요"
  4. 사용자 명시적 새로고침 → Todo 문서 제거 상태 확인 (hard delete 확인)
- **불변식**: local만 보면 유지 (status=pending, archived_at=nil, previous_status=nil)
  server와 불일치하지만, 낙관적 업데이트 전략이므로 정상
- **Acceptance test**: update failure 처리, toast 업데이트 검증
```

---

### 추가 5: §2.5 + §2.6 - Member hard delete cleanup

**§2.5 새 섹션 추가** (Member hard delete trigger):
```
#### Member Hard Delete Cloud Function Trigger

Member 문서가 hard delete될 때:

1. **Subscription 스캔**: anchor_ref.owner_member_id == member_id인 모든 subscription
2. **Pending Todo 자동 archive** (Member 삭제의 필연적 결과):
   - subscription_id == subscription.id && status == .pending && anchor_ref.owner_member_id == member_id
   - → status = .archived, archived_at = now, previous_status = pending
3. **Done/Skipped Todo 유지** (historical record):
   - 완료된 일정은 member 삭제와 무관하게 보존 (과거 기록)
4. **Activity Log**: .memberDeleted 1건 + target_todo_ids (cascade archive 대상)

**Firestore Security Rules 추가** (§4.2):
```javascript
match /family/{fid}/subscriptions/{sid} {
  // anchor_ref.owner_member_id가 존재하는 member인지 검증 (Phase 2)
  // Phase 1: 제약 없음 (orphan reference 허용, Cloud Function cleanup)
}
```

---

## 🎯 다음 세션 체크리스트

- [ ] #11 문서 개정 (1-2줄, §2.3 M8)
- [ ] #10-3 deletion_reason 명시 (§X1 확장)
- [ ] #9 reset 경로 activity (§2.6 Acceptance 확장)
- [ ] #12 Restore 실패 케이스 (§2.5 Acceptance 추가)
- [ ] #13 Member hard delete Cloud Function (§2.5/§4.2 추가)
- [ ] review-contradictions.md 업데이트 (상태 마킹)
- [ ] 문서 §4.4 "코드 정리" 섹션과 정렬
