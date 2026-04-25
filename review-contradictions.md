# data-model-decisions.md 검토: 모순점 및 불명확한 부분

## 📊 진행 현황

| 심각도 | 완료 | 총계 | 상태 |
|--------|------|------|------|
| 🔴 Critical | 1/1 | 1 | ✅ 완료 |
| 🟠 High | 4/4 | 4 | ✅ 완료 |
| 🟡 Medium | 1/5 | 5 | 🔄 진행 중 |

**해결된 Issue**: #1, #2, #3, #4, #5, #6, #7, #8, #9, #10 (총 10개 — 완료!)  
**남은 Issue**: 없음 ✅

---

## ✅ 해결된 모순

### 1. **Guide 버전 마이그레이션 시 규칙 삭제 처리의 충돌** — RESOLVED

**위치**: 2.6 "Guide 구독 (Subscription) — Lifecycle과 Archive", X2, Acceptance

**문제 (이전)**:
- **2.6 결정 테이블**에서: "Guide 제거 시 Todo 처리 = pending archive, done/skipped 유지"
- **X2 결정**: "규칙 삭제 시 schedule_rule 스냅샷 보존, system archive 트리거하지 않음"
- 같은 상황에서 "archive하라" vs "archive하지 마라"로 상충

**근본 원인**:
- "Guide 제거"와 "규칙 삭제"를 구별하지 않음
- 2.6은 Guide 구독 종료(unsubscribe) 시나리오, X2는 v2 rule 마이그레이션(스냅샷 보존) 시나리오

**해결**:
- **Archive = 유저 직접 입력만** 원칙 유지
- **Guide 구독 종료** (사용자가 "이 가이드 그만 사용" 클릭) → pending Todo들 자동 archived (시스템 cascade 아님, 구독 종료의 자연스러운 결과)
- **v2 규칙 삭제** (마이그레이션) → schedule_rule 스냅샷 보존, archive 트리거 X (X2 정책)
- **구독 재개** → unsubscribed_at = nil로 복구 (pending/done/skipped 모두 유지)

**관련 개정**:
- 2.6 섹션 "Guide 구독 (Subscription) — Lifecycle과 Archive"로 재구성
- 4가지 구독 상태(①활성 ②종료 ③종료후 ④재구독) 명시
- 각 상태별 pending/done/skipped Todo 동작 명확화

---

### 2. **Archive 정책: "System cascade 금지" vs "유저 의도" 재정의** — CLARIFIED

**위치**: 2.5 제약 (개정), 2.6 결정, X1, X2

**이전 문제**:
- **2.5 제약**: "Archive = 유저 직접 입력만. 시스템 cascade 금지"
- **2.6 (새)**: 구독 종료 시 pending Todo **자동 archived**
- **X1**: Member archive 다이얼로그 "예, 같이" → **연쇄 archive**
- **X2**: 규칙 삭제 → **cascade 금지**
- 불명확: 어느 cascade가 "유저 직접"이고 어느 cascade가 위반인가?

**해결**:
- **"Archive = 유저 직접"의 진정한 의미**: 유저가 **아카이브 의도를 직접 표명**한 경우에만 archive
- "System cascade 금지" = 유저 모르게 자동으로 cascade하는 것 금지 (유저 인식 없음)

**세 가지 허용되는 아카이브 경로** (2.5 개정):
1. **경로 A (직접)**: 유저가 Todo 개별 보관 → cascade 없음
2. **경로 B (Member 다이얼로그)**: 유저가 Member archive → 다이얼로그로 "Todo도 함께?" 동의 → cascade OK (유저가 명시적 동의)
3. **경로 C (구독 종료)**: 유저가 Guide unsubscribe → pending Todo들 자동 정리 → cascade OK (구독 해제의 필연적 결과, 유저 인식함)

**금지되는 cascade**:
- ❌ X2: 규칙 삭제 시 자동 archive (→ 스냅샷 보존으로 대체)
- ❌ Guide 버전 업그레이드 시 자동 archive

**재정의**:
- "아카이브 의도" = (1) 유저가 archive 결정 직접, 또는 (2) 다이얼로그/해제 액션의 필연적 결과
- 모든 경로에서 다이얼로그/피드백으로 유저에게 결과 알림 (surprise 없음)

**관련 개정**: 2.5 "Archive 제약" 섹션 → "Archive 제약 — '유저 의도' 원칙" 테이블 추가

---

## 🟠 주요 불명확 부분

### 3. **Archived Todo Restore 시 Baseline 재계산 로직** — CLARIFIED

**위치**: 2.2 M3 Acceptance (개정)

**이전 문제**:
- "baseline 재계산" vs "shift_intent 보존"이 불명확
- `.relativeOffset(Δ)`인 경우 Δ는 정확히 어떻게 재적용되는가?
- `.pinned`는 baseline과 무관한데 왜 "baseline 재계산 안 함"이라고 명시?

**해결 — 타입별 구체 표 추가** (2.2 M3):

| Shift Intent | 보관 당시 | Restore 후 |
|-------------|---------|----------|
| `.none` | Baseline: 2020-01-01 | Baseline: 2020-02-01 (anchor 최신값) |
| `.relativeOffset(+3M)` | Baseline: 2020-01-01 + 3M = 2020-04-01 | Baseline: 2020-02-01 + 3M = 2020-05-01 |
| `.pinned(2024-06-15)` | 절대 날짜: 2024-06-15 | 2024-06-15 (anchor 무관) |

**동작 원리**:
- **`.relativeOffset` 복원**: Offset 값(+3M)은 변하지 않음 (유저 의도 보존), baseline은 현재 anchor 기반 재계산
  - 의미: "예방접종 1차 후 3개월"은 유지되지만, 1차 날짜가 미뤄지면 2차도 함께 미뤄짐
- **`.pinned` 복원**: 절대 날짜 그대로 복원 (baseline 계산 불필요)

**관련 개정**: 2.2 M3 "구체 시나리오" 테이블 + "주의: `.relativeOffset` 복원의 동작" 섹션 추가

---

### 4. **Done → Pending Revert와 Min-interval Validation** — CLARIFIED

**위치**: 2.3 M8 (개정)

**이전 문제**:
- **Chain shift**: Pending Todo 위반 → hard block
- **Done → Pending revert**: 같은 상황에서도 → 확인 dialog + 배지
- 불명확: 왜 다른 정책인가?

**해결 — 정책 구분 명시** (2.3 M8):

| 시나리오 | 동작 | 이유 |
|---------|------|------|
| **Chain shift** (todo 위치를 의도적으로 이동) | Pending 위반 → **hard block** | 유저가 **의도적으로** todo를 밀고 있음 → 의료 안전 위반은 명시적 차단 |
| **Done → Pending revert** (완료 취소) | 위반 → **확인 dialog + 배지** | 유저가 **위치 이동이 아닌 완료 취소**를 시도 → 위반은 과거 shift의 **부수 효과**. Revert 자체는 합리적 → 배지로 인식시키고 나중에 조정하도록 유도 |

**구체 상황**:
- A (DTaP 1차): 2024-01-01 → 2024-02-01로 shift됨 (B가 done이던 동안)
- B (DTaP 2차): 2024-03-01 (4주 규칙: 2024-02-29 이후여야 함)
- 결과: A와 B가 4주 규칙 위반
- B의 완료 취소 → 유저는 "이 완료를 언두하겠다" 의도, 위반은 그 과정의 부수 효과

**관련 개정**: 2.3 M8 "Min-interval 재검증" 섹션에 두 경로의 차이점 명시

---

### 5. **Offline Undo 경로 2의 Optimistic Update 전략** — CLARIFIED

**위치**: 2.5 R2-M2 (개정)

**이전 혼동**:
- "LWW (Last-Write-Wins)"를 "server의 최후 write가 승리"로 해석
- 그런데 경로 2에서는 "client 최후 write" (local cache에만 반영)
- 이게 LWW인가, 아니면 optimistic update인가?

**해결 — 용어와 전략 명확화** (2.5 R2-M2 개정):

**Phase 1 전략**: **Optimistic Update + Eventual Consistency**
- "LWW" 표현: client의 최후 write를 local cache에 **우선 반영** (낙관적)
- **경로 2 발생**: 드문 시나리오 (10초 window, 동시 hard delete 경합 거의 없음)
  - User: "복원" 클릭 → intentional undo 요청
  - Client: local cache에 복원 상태 반영, UI "복원되었습니다" 표시
  - Server: 이미 hard delete 완료 (update 실패 404)
  
**Ground Truth**:
- Server의 hard delete 상태가 **최종 진실** (server wins eventually)
- UI는 **낙관적** (사용자 의도 먼저 반영)
- 새로고침 시: server 동기화 후 실제 hard delete 상태 보임 (user expectation: 드물고 undo window 지남)

**예**:
- 10초 이내 undo 시도 → 경로 1 (success) 또는 경로 2 (server already deleted) 모두 낙관적 UI
- 10초 후 sync → server 상태 (hard delete) 최종 반영

---

### 6. **Subscription Deterministic ID와 Member Deletion의 연관성** — RESOLVED

**위치**: 2.5 결정 테이블 (line 616 개정)

**문제 (이전)**:
- `subscription_id = "${guide_id}__${member_id}"` (결정적 ID)
- Member가 archived 또는 hard delete되면 subscription 상태 불명확

**해결 — Subscription 생명주기 정책 명시**:

**정책**:
- **Member soft delete (archived)**: `member_id` 유지 → subscription 유지 (unsubscribed_at 그대로)
  - 근거: Member 복구 시 subscription도 복구 가능해야 함 (일관성)
  - 새 Todo 생성: 불가능 (Member archived이므로 자동으로 비활성)

- **Member hard delete**: subscription soft delete (`unsubscribed_at = now`)
  - 근거: Member document 삭제되므로 orphan subscription 정리 필요
  - Cleanup scope: Member hard delete Cloud Function에 포함 (§2.5 Acceptance, line 830)

**결론**:
- subscription_id는 변하지 않음 (deterministic ID 유지)
- Member 생명주기 변화 → subscription unsubscribed_at만 관리
- orphan reference 회피: Member hard delete 시 subscription document soft delete로 처리

---

### 7. **Activity Log TodoSnapshot의 Reference 모델** — CLARIFIED

**위치**: 2.4 TodoSnapshot (개정)

**이전 혼동**:
- "Activity Log는 dangling-ref를 회피한다"
- 그런데 `subject_member_id`는 Member hard delete 후에도 보존
- 이게 dangling-ref 회피인가?

**해결 — Reference 모델 재정의** (2.4 개정):

Activity Log snapshot은 **append-only, 자체 완결된 역사 기록**:
- `subject_member_id` = Member 문서로의 **live reference가 아님** → denormalized 값 ("그 당시 누였는가")
- Member hard delete 후 snapshot의 ID 보존 = 정상 (Activity는 역사, 현재 Member 상태는 무관)

**Real dangling-ref 회피** (실제로 회피하는 것):
- ❌ Snapshot이 Todo 최신 상태를 참조 → 만약 Todo hard delete되면 깨짐
- ✅ Snapshot이 자체 state 완전 포함 → Todo hard delete 후에도 "action 당시의 상태"는 intact

**예시**:
- Todo A (예방접종 1차)가 hard delete됨
- Activity Log의 snapshot에는 "A (status=done, window=...)의 상태 포함
- Todo 문서 A는 없어도, Activity snapshot의 과거 기록은 완전함
- → "2024년에 예방접종 1차를 완료했다"는 팩트가 영구 보존

---

### 8. **M5 previous_status와 Activity Log TTL의 독립성 해석** — RESOLVED

**위치**: 2.5 M5 (line 728 개정)

**문제 (이전)**:
- Activity Log TTL 도입 후에도 previous_status로 복원 가능한지 불명확
- Phase 1과 Phase 2의 복원 메커니즘 구분 필요

**해결 — TTL 정책과 previous_status 역할 명확화**:

**Core Insight**: Archived Todo는 30일 후 자동 hard delete되므로, TTL을 30일 이상 유지하면 충분

**정책**:
- **Phase 1 (TTL 없음)**: Activity Log로 모든 히스토리 유지 가능. previous_status는 예비용 필드.
- **Phase 2 (TTL 도입)**: Activity Log TTL >= 30일로 설정 (Todo hard delete 전까지 히스토리 유지)
  - 30일 내: Activity Log 또는 previous_status로 복원 가능
  - 30일 후: Todo document hard delete되므로 복원 불가능 (어차피 늦음)

**결론**:
- previous_status 필드는 Phase 1에서 필요 없음 (Activity Log 충분)
- Phase 2에서는 Activity Log TTL 설정으로 해결 (previous_status는 추가 확인용, 필드 유지 후 재검토)
- Activity Log TTL 정책: **최소 30일 이상 유지** (§4.4 추가 명시)

---

### 9. **Resubscribe hasEdits 판정과 Activity Log** — RESOLVED

**위치**: 2.6 (line 843-847), Acceptance (line 1039-1040 Round 2 개정)

**문제 (이전)**:
- Activity 기록이 "reset 경로"에서 정확히 무엇인지 불명확
- Reset 경로에서 새로 생성된 Todo도 activity에 기록되는지 불명확

**해결**:
- **Reset 경로**: `.subscriptionSubscribed` 1건 + 신규 생성 Todo들 각각의 `.todoCreated` 기록 (§2.4 Action 카탈로그, Option A). 개별 Todo별로 분리하여 생성 이력 추적 가능.
- **Resume 경로**: `.subscriptionSubscribed` 1건만 기록. 복원된 Todo들은 action 분리 없음 (archived 상태 역전이므로 history 상 "일어나지 않은 일"로 취급).

**관련 개정**: 2.6 Acceptance (line 1039-1040)에 reset/resume 경로 활동 로깅 명확화

---

### 10. **Member archive cascade 다이얼로그와 deletion_reason** — RESOLVED

**위치**: X1 (line 1296-1310 Round 2 개정)

**문제 (이전)**:
- Member archive 다이얼로그에서 "예, 같이" 선택 시 `deletion_reason` 설정이 불명확

**해결**:
- **Archive** (다이얼로그 "예, 같이"): `Member.archived_at = now`, `Member.deletion_reason = null` (아직 hard delete 아님 — 임시 숨김 상태)
- **Hard Delete** (30일 후 자동 또는 "영구삭제" 수동): `Member.deletion_reason ∈ {selfLeft, removedByOther, accountDeleted}` 중 하나로 세팅
- Archive는 "유저가 언제든 복원 가능한 상태"이므로 deletion_reason을 설정하지 않음. Hard delete 시점에만 삭제 사유 확정.

**관련 개정**: 
- X1.1 섹션 (line 1296-1310): deletion_reason 정책 명시
- Member 하드 삭제 Cloud Function (Acceptance, line 823-857): deletion_reason 값 설정 및 활용 규칙 명확화

---

## 📋 요약: 순위별 처리 권장

### 우선 순위 1 (Critical - 즉시 명확화)
1. **#1 Guide 마이그레이션 archive 모순** → 2.6 테이블 vs X2 정책 통일
2. **#2 System cascade 절대 원칙 vs 예외** → "Archive = 유저 직접" 범위 재정의

### 우선 순위 2 (High - 구현 전 명확화)
3. **#3 Restore baseline 재계산 구체 예시** → .relativeOffset/.pinned 각 케이스
4. **#4 Done → Pending 정책 일관성** → 왜 hard block vs dialog인가
5. **#7 Activity TodoSnapshot의 Member reference** → Dangling ref 위험 재검토

### 우선 순위 3 (Medium - 명확성 개선)
6. **#5 Offline Undo LWW 해석** → Optimistic vs LWW 용어 정확화
7. **#6 Subscription ID와 Member deletion** → Lifecycle 명시
8. **#8 M5 previous_status와 TTL** → Activity Log 없이 복원 가능 원리
9. **#9 Resubscribe activity 기록** → Reset 경로의 activity 정확히 무엇인가
10. **#10 Member cascade와 Subject type** → 왜 subject=member만 cascade하는가

---

## 📝 작업 방향

- [ ] #1, #2 모순 먼저 통합 정책으로 작성 (별도 섹션 또는 기존 섹션 수정)
- [ ] #3, #4 구체 예시 추가 (코드 스니펫 + 시나리오)
- [ ] #5 용어 정확화 (LWW vs Optimistic의 경계)
- [ ] 나머지: 각 섹션 acceptance criteria에 구체화
