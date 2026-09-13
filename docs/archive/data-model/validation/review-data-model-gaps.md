> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# data-model-decisions.md 검증 갭 분석

> data-model-decisions.md의 product-definition-validation.md 검증 항목에 대한 커버리지 분석
> 날짜: 2026-04-25

---

## 명시적으로 답변하지 않은 부분 (Gap)

### D1: Anchor 변경 시 Cascade 재계산

**현재 상태**:
- ✅ "pending pending todo도 anchor 변경 재계산 대상" (§2.2)
- ✅ ".pinned는 anchor 변경 무시" (§2.2 중간 정책)
- ✅ "done/skipped/archived는 anchor 변경 중 재계산 대상 아님" (§2.2)

**명시적으로 답변 안 한 부분**:
- ❌ **Cascade 구현**: Cloud Function? Client-side? Firestore transaction?
- ❌ **Query 범위**: family 전체? 또는 subscription 단위?
- ❌ **Pending archive 상태의 재계산**: pending_purge_at이 set된 todo는 어떻게?
- ❌ **타이밍**: anchor 변경 후 **즉시** 재계산? 아니면 next read?

**위험도**: 🟠 **High** — 구현 방식에 따라 성능/일관성 큰 차이

---

### D2: Null Anchor (태아) 처리

**현재 상태**:
- ✅ "Client Invariant: schedule_rule==null && anchor_offset==null일 때 shift_intent.kind == 'pinned' 강제" (§2.1)
- ✅ "shift_intent가 'none'인 수동 Todo에는 baseline 없음" (§2.1)

**명시적으로 답변 안 한 부분**:
- ❌ **Guide 구독 시 검증**: anchor == null인 아이에 대해 Guide 구독 가능?
  - "임신 준비" Guide (anchor = dueDate) → 태아 Member 선택 시?
  - "신생아 예방접종" Guide (anchor = birthDate) → 태아 Member 선택 시?
- ❌ **Window 계산**: anchor가 null이면 ResolvedWindow도 null? 아니면 "????"?
- ❌ **UI 표시**: "아직 정해지지 않음" vs "계산 불가" vs 숨김?
- ❌ **Subscription 생성 조건**: 반드시 anchor != null에서만 가능?

**위험도**: 🟠 **High** — 태아/신생아 scenario에 필수

---

### D3: Chain Shift 구현 방식

**현재 상태**:
- ✅ "Chain shift 대상 판정: resolvedWindow.start > edited.resolvedWindow.start (chronologically 이후)" (§2.3 M8)
- ✅ "같은 subscription 내 offset 기반 간격 자연 유지" (§2.3)

**명시적으로 답변 안 한 부분**:
- ❌ **구현 책임**: Cloud Function? Client-side sync? Firestore transaction?
- ❌ **Atomicity**: Chain shift 전체가 하나의 transaction? 아니면 eventual consistency?
- ❌ **Circular shift**: A → B → C chain에서 A 이동 → B 따라감 → C는? (transitively 계산?)
- ❌ **성능**: 100개 todo chain에서 첫 번째 이동 시 99개 update?
- ❌ **Conflict**: 동시에 B도 이동 중일 때?

**위험도**: 🔴 **Critical** — 데이터 일관성/성능의 핵심

---

### D4: Min-interval Validation 정책

**현재 상태**:
- ✅ "min_interval_from_previous: DateComponents?" 필드 정의 (§2.1)
- ✅ "Chain shift는 hard block (불가능)" (§2.3 M8)
- ✅ "Done → Pending revert는 dialog + badge (경고만)" (§2.3 M8)

**명시적으로 답변 안 한 부분**:
- ❌ **새로운 shift 시도**: user가 todo를 min-interval 위반하게 이동 시도?
  - Chain shift도 hard block인가?
  - 아니면 경고만?
- ❌ **Min-interval 검증 시점**: UI에서 drag 중? 아니면 commit 시?
- ❌ **이미 위반된 상태**: 예방접종 A→B가 이미 4주 미만인데, A를 더 미는 경우?
- ❌ **자동 조정**: 자동으로 B를 뒤로 미는가? 아니면 불가능?

**위험도**: 🟡 **Medium** — medical safety는 중요하지만 정책 자체는 명확

---

### D5: Activity Log TTL과 Hard Delete 동기화

**현재 상태**:
- ✅ "Activity Log TTL >= 30일" (§2.5 M5)
- ✅ "Member hard delete 시 Activity entries hard delete" (§4.4)
- ✅ "Todo hard delete 후 previous_status 필드 역할" (§2.5 M5)

**명시적으로 답변 안 한 부분**:
- ❌ **Hard delete 시 Activity**: Todo hard delete 후 Activity Log도 같이 hard delete?
  - 예: "2026-02-01에 todo hard delete됨" Activity는 30일 후 또 hard delete?
  - 아니면 별도 TTL?
- ❌ **조회 일관성**: Activity Log TTL 만료 직후에도 activity_ref로 조회 가능?
- ❌ **Compliance**: GDPR 잊혀질 권리와 Activity 보관의 상충? (Activity도 hard delete 대상?)

**위험도**: 🟡 **Medium** — Phase 2 문제이지만 Phase 1 설계에 영향

---

### D6: Member Hard Delete 시 Cascade

**현재 상태**:
- ✅ "deletion_reason non-null 설정 시 cascade archive pending todos" (§4.4)
- ✅ "subscription orphan 방지" (§4.4)

**명시적으로 답변 안 한 부분**:
- ❌ **subscription soft delete**: Member hard delete 후 subscription.unsubscribed_at = now?
- ❌ **30일 자동 trigger**: Member archived_at + 30일 후 자동으로 deletion_reason 설정?
  - 누가? Cloud Function? 수동?
- ❌ **타이밍**: Member hard delete와 pending todo cascade의 atomicity?
- ❌ **Pending archive 상태**: pending_purge_at은 어떻게? (nil로 유지?)

**위험도**: 🟠 **High** — 30일 자동 hard delete가 Phase 1 결정

---

### D7: Subscription ID 결정성

**현재 상태**:
- ✅ "subscription_id = ${guide_id}__${member_id} (deterministic)" (§0-bis)

**명시적으로 답변 안 한 부분**:
- ❌ **Member hard delete 후**: subscription.unsubscribed_at = now? 아니면 soft delete?
- ❌ **Resubscribe**: 같은 ID로 unsubscribed_at = nil 복원?
- ❌ **Member 복구 불가**: Member hard delete는 영구이므로 subscription도 orphan?
- ❌ **new subscription**: 나중에 새 아이 추가 → 새 subscription_id?

**위험도**: 🟡 **Medium** — 정책은 명확하나 lifecycle 과정이 불명

---

### D8: Reset vs Resume 판정 (hasEdits)

**현재 상태**:
- ✅ "hasEdits = (shift_intent != .none || anchor_offset != nil)" (§2.6)

**명시적으로 답변 안 한 부분**:
- ❌ **user_delta_days 포함**: 
  - 사용자가 shift_intent=.none, anchor_offset=nil인데
  - 하지만 개별 todo를 이미 며칠씩 밀어놨다면?
  - hasEdits 판정에 user_delta_days != 0도 확인?
- ❌ **정확한 데이터**: data-model에서 user_delta_days가 제거되었는데, 뭐로 대체? (shift_intent에 포함?)
- ❌ **예시**: shift_intent=none, anchor_offset=nil인데, 개별 todo들은 pending 상태를 유지한 경우?

**위험도**: 🟠 **High** — 재구독 UX의 핵심인데 판정 기준이 불명확

---

### D9: Offline Hard Delete Conflict (LWW)

**현재 상태**:
- ✅ "LWW 수용" (§2.5 R2-M2)
- ✅ "낙관적 update" (§2.5 R2-M2)

**명시적으로 답변 안 한 부분**:
- ❌ **동기화 타이밍**: offline 중 hard delete 후, app 재개 시 **몇 초 후** sync?
- ❌ **UI 상태**: local cache에 복원 상태가 있는데, 새로고침 전까지?
- ❌ **Activity 일관성**: local에는 "todo restored" activity 있는데, server hard delete 상태와 sync 후?
- ❌ **Undo window**: 10초 안에 undo 시도했는데 offline? (local으로만 저장?)

**위험도**: 🟠 **High** — offline reliability의 핵심

---

### D10: Schedule Rule 스냅샷 & 버전 관리

**현재 상태**:
- ✅ "schedule_rule v1 스냅샷 보존" (§2.1)
- ✅ "Guide v2 upgrade 시 규칙 삭제해도 todo는 유지" (§2.1 #3, §X2)

**명시적으로 답변 안 한 부분**:
- ❌ **Resubscribe 시**: 
  - "처음부터" 경로에서 새 todo 생성 → 새 규칙?
  - "이어서" 경로에서 기존 pending 복원 → 원래 규칙 유지?
- ❌ **Guide 버전 업그레이드**: 
  - subscription pending todo들은 자동 upgrade? 아니면 유지?
- ❌ **스냅샷 타이밍**: todo 생성 시점의 schedule_rule? 아니면 subscription 생성 시점?
- ❌ **Minor update**: 규칙 distance 변경 (+3M → +4M) → 기존 todo는?

**위험도**: 🟠 **High** — Guide 버전 관리 정책이 불명확

---

## 엣지 케이스 (E1-E8) — 명시적 처리 여부

### E1: Null Anchor에서 Todo 접근 ❌ 미명시

**문제**: 태아 아이 → Guide 구독 → window = null → UI 어떻게?

**관련 섹션**: §2.1 Client Invariants는 edit 제약만 다룸. subscription 생성 제약 없음.

---

### E2: Member-to-Member Anchor ❌ 미명시

**문제**: "형의 졸업식" todo (anchor = 형의 schoolEntryDate)

**현재 모델**: AnchorRef = {owner_member_id, kind}. 같은 member 내에서만.

**질문**: Phase 1에서 지원? 아니면 Phase 2 연기?

---

### E3: Chain Shift + Min-interval 동시 위반 ❌ 미명시

**문제**: A 이동 → B 자동 따라감 → C는 min-interval 위반 발생

**현재**: Chain은 "hard block"이지만, min-interval 위반은 "soft warning"

**동시 상황**: 불명확

---

### E4: Offline 30일 후 App 재개 ❌ 미명시

**문제**: offline 중 todo hard delete (30일 rule 적용), 나중에 app 재개

**현재**: Offline → online sync 메커니즘은 명시. 하지만 이미 hard delete된 경우는?

---

### E5: Member Hard Delete 중 새 Todo 생성 ❌ 미명시

**문제**: Race condition. Member hard delete Cloud Function 실행 중 다른 client의 new todo create

**현재**: 미언급

---

### E6: Archive 후 Guide 규칙 변경 ❌ 미명시

**문제**: Archive된 todo의 schedule_rule 스냅샷은 언제 취해지는가?

**현재**: "v1 스냅샷 보존"이지만, archive 전/후?

---

### E7: Subscription Unsubscribe 중 새 Todo 생성 ❌ 미명시

**문제**: unsubscribe transaction과 new create transaction의 race

**현재**: Firestore Rules로 강제? 미언급

---

### E8: Resubscribe hasEdits 판정 상세 ❌ 미명시

**문제**: shift_intent=.none이지만 user_delta_days != 0인 경우

**현재**: user_delta_days가 데이터 모델에서 제거됨. 뭐로 대체된 건가?

---

## 요약: Gap별 우선순위

| 항목 | 심각도 | 이유 |
|------|--------|------|
| **D3 Chain Shift 구현** | 🔴 Critical | 데이터 일관성/성능/atomicity의 핵심 |
| **D5 Activity TTL & Hard Delete** | 🔴 Critical | Phase 1 hard delete 정책과 직결 |
| **D6 Member Hard Delete Cascade** | 🟠 High | 30일 자동 trigger 구현 방식 불명 |
| **D1 Anchor Cascade 재계산** | 🟠 High | 성능/범위 정의 필수 |
| **D2 Null Anchor 처리** | 🟠 High | 태아 scenario 필수 |
| **D8 hasEdits 판정** | 🟠 High | Resubscribe UX 핵심 |
| **D9 Offline Conflict** | 🟠 High | Offline reliability |
| **D4 Min-interval Validation** | 🟡 Medium | Medical safety인데 정책 불명 |
| **D7 Subscription Lifecycle** | 🟡 Medium | Member hard delete ↔ subscription 관계 |
| **D10 Rule 버전 관리** | 🟡 Medium | Guide upgrade policy |
| **E1-E8 Enumerating Edge Cases** | 🟡 Medium | 각각 독립적 처리 필요 |

---

## 다음 단계

각 Gap별로:
1. data-model-decisions.md에서 **현재 기술 위치** 식별
2. 누락된 부분을 명시적으로 **결정 + Acceptance** 추가
3. 필요하면 **새 섹션** 추가 (예: §2.7 "Cascade Update Policy")
