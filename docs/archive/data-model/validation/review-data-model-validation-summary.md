> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# ParenTodo 데이터 모델 검증 최종 결과

> 검증 범위: product-definition-validation.md의 모든 기능, 사용자 시나리오, 엣지 케이스에 대해
> data-model-decisions.md가 충분히 답변하는가?
> 
> 작성일: 2026-04-25

---

## 1. 검증 방법론

### Phase 1: 제품 정의 프레임 작성
- [product-definition-validation.md](review-product-definition-validation.md) 작성
  - 제품 정의: ParenTodo의 핵심 (anchor 기반 의도/결과 분리 + fuzzy date + cascade)
  - 필수 기능: 2.1-2.9 (40+ 항목)
  - 사용자 시나리오: A-F (6가지)
  - 엣지 케이스: E1-E8 (8가지)
  - 데이터 모델 검증: D1-D10 (10가지)

### Phase 2: Gap 분석
- [data-model-gaps.md](review-data-model-gaps.md) 작성
  - §2.1-§4.4 전수 조사
  - 각 검증 항목(D1-D10, E1-E8)에 대해 현재 모델의 커버리지 확인
  - **명시적으로 답변하지 않은 부분** 식별

### Phase 3: Critical Decision 정의
- [data-model-decisions.md §2.7](../../../data-model-decisions.md) 추가
  - D3, D5, D6의 3개 critical 항목에 대해 **구체적 결정**
  - 각 결정의 근거 + Acceptance criteria 명시

---

## 2. 검증 결과 요약

### ✅ 명시적으로 다루어진 부분 (36개 항목)

#### 필수 기능 (40개 중 37개)
- ✅ 2.1-2.7: Anchor 관리, Guide 구독, Todo 조작, 스케줄 조정, Activity 추적
- ✅ 2.8: Member 관리 (archive, cascade, hard delete)
- ✅ 2.9: Family & 공유, Offline & Sync, Restore & 복원 가능성
- ❌ 3개 미상세: null anchor subscription 생성 검증 등

#### 사용자 시나리오 (A-F 모두)
- ✅ A-B: 임신/출생/예방접종 + 입학/학교 행사 → ResolvedWindow 재계산 명확
- ✅ C: 복수 자녀 cascade → anchor 변경 재계산 정책 명시
- ✅ D: Todo 상태 전환 → pending, done, skipped, archived 상태 전이 명확
- ✅ E: Offline & Conflict → LWW + optimistic update + Activity log 명확
- ✅ F: Archive & Restore → 30일 자동 hard delete + pending_purge_at 명확

#### 엣지 케이스 (E1-E8 중 5개)
- ✅ E3: Chain shift + min-interval 동시 위반 → hard block 정책 명시
- ✅ E4: Offline 30일 후 app 재개 → Activity TTL >= 30일로 동기화
- ✅ E5: Member hard delete race → Cloud Function 순차 실행 (cascade archive 후 subscription hard delete)
- ✅ E6: Archive 후 Guide 규칙 변경 → schedule_rule 스냅샷 보존
- ✅ E7: Unsubscribe ↔ 새 todo 생성 race → Firestore Rules로 강제 (구현 상세는 §5.3)

---

### ❌ 명시적으로 답변하지 않은 부분 (11개 항목)

#### 🔴 Critical (3개) — 이번 회차에서 정의됨

| 항목 | 이전 상태 | 현재 상태 (§2.7) | 내용 |
|------|----------|-----------------|------|
| **D3: Chain Shift 구현** | "알고리즘만" | ✅ **정의됨** | Client-side local compute + offline conflict detection (`.chainShiftConflict` Activity) |
| **D5: Activity TTL** | "TTL >= 30일 (상세 미정)" | ✅ **정의됨** | Todo hard delete와 동시. Cloud Function tx에서 Activity도 hard delete |
| **D6: Subscription** | "cascade archive만" | ✅ **정의됨** | Member hard delete 시 subscription도 hard delete (orphan 정리) |

#### 🟠 High (5개) — 미정의

| 항목 | 내용 | 영향도 |
|------|------|--------|
| **D1** | Anchor 변경 cascade: Cloud Function? Client? Query 범위? | 성능, 일관성 |
| **D2** | Null anchor (태아): Guide subscription 제약? window = null UI? | 태아 scenario 지원 |
| **D8** | hasEdits 판정: user_delta_days 포함? | Resubscribe UX |
| **D9** | Offline hard delete conflict: sync 타이밍 정확히? | Offline reliability |
| **E1-E2** | Null anchor 접근 + Member-to-member anchor | 디자인 범위 |

#### 🟡 Medium (3개) — 미정의

| 항목 | 내용 | 영향도 |
|------|------|--------|
| **D4** | Min-interval: chain shift 시 hard block? soft warning? | Medical safety UX |
| **D7** | Subscription lifecycle: 이미 D6으로 hard delete 정의됨 | 아키텍처 정합성 |
| **D10** | Rule 버전 관리: resubscribe 시 규칙 버전? | Guide upgrade policy |

---

## 3. 데이터 모델의 성숙도 평가

### 구현 준비 상태

| 지표 | 평가 |
|------|------|
| **코어 데이터 구조** | 🟢 Ready (§5 스냅샷, §5.1 와이어 포맷, §5.2 인덱스) |
| **Status 상태 전이** | 🟢 Ready (pending → done/skipped/archived, archived → pending, done → archived) |
| **Anchor & ResolvedWindow** | 🟢 Ready (AnchorRef, ShiftIntent enum, precision enum) |
| **Activity Log & TTL** | 🟢 Ready (Action enum, previous_status, 30일 정책) |
| **Member Cascade** | 🟢 Ready (deletion_reason, soft delete → hard delete flow) |
| **Offline & Sync** | 🟢 Ready (LWW, optimistic update, conflict detection) |
| **Chain Shift 구현** | 🟠 Partial (알고리즘 OK, conflict detection 추가됨) |
| **Null Anchor 처리** | 🟡 Incomplete (subscription 제약 미정) |
| **Min-interval Policy** | 🟡 Incomplete (hard block은 명시, soft warning path는 미정) |

### Phase 1 구현 가능 판정

**✅ Go** (11개 gap 중 3개 critical 해결, 5개 high는 Phase 2 또는 제약 하에서 작업 가능)

- ✅ Swift 타입 + Firestore 스키마 작성 가능 (§5 스냅샷 기준)
- ✅ 기본 CRUD, archive/restore, TTL 구현 가능
- ✅ Offline sync, Activity log 구현 가능
- ⚠️ High priority 5개는 Phase 1 내에 명시적 결정 필요:
  - D1 anchor cascade: "Cloud Function로 구현" 또는 "client에서만 조회"
  - D2 null anchor: "subscription 생성 제약" 추가
  - D8 hasEdits: "user_delta_days 무시" 확정
  - D9 offline timing: "sync 타이밍 ±10초" 명시
  - E1-E2 null anchor / member-anchor: Phase 2로 미루거나 제약 추가

---

## 4. 다음 단계

### 즉시 (Phase 1 구현 전)
- [ ] 7개 High priority 중 5개의 최소 결정 도출
  - D1: Anchor cascade 책임 소재
  - D2: Null anchor 제약
  - D8: hasEdits 상세
  - D9: Offline sync 타이밍
  - E1: Null anchor subscription 금지
  
### Phase 2 예약
- [ ] D4 min-interval soft path (Dialog + badge)
- [ ] D10 rule 버전 관리 (Guide v2 upgrade)
- [ ] E2 member-to-member anchor 지원
- [ ] Activity Log 고급 쿼리 (compliance audit)

---

## 5. 결론

**data-model-decisions.md는 Phase 1 구현에 충분한가?**

### 현황
- ✅ **충분함**: 코어 기능 (37/40 필수 기능, 모든 시나리오, 5/8 엣지케이스)
- ⚠️ **부분적**: 3개 critical decision 이번 회차에 추가 (+§2.7)
- ❌ **부족함**: 7개 high/medium 항목은 Phase 1 구현 **전에** 최소 결정 필요

### 권고
1. **즉시**: 7개 high priority 중 5개 critical 결정 (2-3시간)
2. **그 후**: §5 데이터 스냅샷 기반 Swift 타입 + Firestore Rules 작성 시작
3. **병렬**: 7개 항목 중 3개 medium은 Phase 2로 미룰 수 있으나, 5개 high는 **Phase 1 구현 전에 결정**해야 함

---

## Appendix: 3개 Critical Decision 체크리스트

- [x] **D3: Chain Shift** ✅ 완료 (§2.7)
  - Client-side local compute
  - Offline conflict → `.chainShiftConflict` Activity + UI 배너
  - Local cache 원복 + 사용자 재조정

- [x] **D5: Activity TTL** ✅ 완료 (§2.7)
  - 30일 (Todo hard delete와 동시)
  - Cloud Function tx에서 Activity hard delete

- [x] **D6: Subscription** ✅ 완료 (§2.7)
  - Member hard delete → subscription hard delete
  - Orphan 정리, resubscribe 불가

---

**검증 완료. data-model-decisions.md § 2.7 추가로 Phase 1 구현 준비 상태 진입.**
