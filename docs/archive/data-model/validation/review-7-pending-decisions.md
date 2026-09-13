> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# 7개 High/Medium Priority 결정 항목

> data-model-decisions.md에서 아직 명시적으로 결정하지 않은 항목들
> 
> Phase 1 구현 전에 최소한 5개(High)는 결정 필요

---

## 🟠 High Priority (5개) — Phase 1 구현 **전에** 결정 필수

### D1: Anchor 변경 시 Cascade 재계산

**현재 모델**:
- ✅ pending todo는 재계산 대상
- ✅ `.pinned`는 무시
- ✅ done/skipped/archived는 제외

**결정 필요 항목**:

| 항목 | 현황 | 영향도 |
|------|------|--------|
| **구현 책임** | Cloud Function? Client-side? | 성능, 신뢰성 |
| **Query 범위** | family 전체? subscription 단위? | 성능 |
| **pending_purge_at 상태** | 재계산 대상? | 일관성 |
| **타이밍** | 즉시? next read? | UX, 성능 |

**영향받는 코드**:
- Family anchor 변경 시 (Parent 수동 정정)
- Child anchor 생성 (출생 후 birthDate 등록)
- School entry date 변경 (전학 등)

**권고 결정**:
```
옵션 A: Cloud Function (아래 처리, 원자성 보장)
  - Member anchor 변경 감지
  - Query: family/[familyId]/todos where anchor_ref.kind == [changed_kind]
  - Update: ResolvedWindow 재계산 (batch)
  - 비용: Cloud Function 비용 + Query 비용

옵션 B: Client-side (next read 시)
  - Member anchor 읽기 시 client가 자신의 todo 재계산
  - 장점: Cloud 비용 절감, offline OK
  - 단점: 타이밍 불명 (다른 client는 stale)
  
옵션 C: Hybrid (client read + server TTL cache)
  - Client: todo cache 만료 시 재계산
  - Server: anchor 변경 시 TTL 캐시만 무효화
```

---

### D2: Null Anchor (태아) 처리

**현재 모델**:
- ✅ `schedule_rule==null && anchor_offset==null` 시 `shift_intent == .pinned` 강제
- ❌ **Guide 구독 시 제약 없음**

**결정 필요 항목**:

| 항목 | 현황 | 영향도 |
|------|------|--------|
| **Guide 구독 조건** | anchor != null 강제? | 태아 scenario |
| **Window 계산** | null → "????" UI? | 표시 |
| **UI 상태** | "아직 정해지지 않음" 텍스트? | UX |
| **Subscription 생성** | pending? skipped? | 데이터 일관성 |

**구체 케이스**:

```
1. "임신 준비" Guide (anchor = dueDate)
   - Member = 태아 (birthDate = null, dueDate = 2026-08-15)
   - Guide 구독 → subscription 생성? 아니면 차단?

2. "신생아 예방접종" Guide (anchor = birthDate)
   - Member = 태아 (birthDate = null)
   - Guide 구독 시도 → 생성 차단? 아니면 pending 상태?

3. 아이 출생 후 (birthDate 설정)
   - 태아 상태의 "신생아 예방접종" subscription 활성화?
   - 아니면 새로 구독?
```

**권고 결정**:
```
옵션 A: 구독 제약 (anchor != null 필수)
  - Guide 구독 시: anchor kind 확인 → null이면 차단
  - 메시지: "아이가 태어난 후 등록 가능합니다"
  - 장점: 일관성, 명확성
  - 단점: UX 복잡 ("태아인데 임신 준비 안 보여요?")

옵션 B: 구독 허용 (window = null 상태)
  - subscription 생성 → window = null (또는 TBD 마크)
  - anchor 설정 후 자동 활성화
  - 장점: 사전 구독, smooth transition
  - 단점: null window 처리 (UI 표시?)

옵션 C: 조건부 (guide-specific)
  - "출산 준비" → dueDate 있으면 구독 OK
  - "신생아 예방접종" → birthDate 있으면 구독 OK
```

---

### D8: Reset vs Resume 판정 (hasEdits)

**현재 모델**:
```swift
hasEdits = (shift_intent != .none || anchor_offset != nil)
```

**결정 필요 항목**:

| 항목 | 현황 | 영향도 |
|------|------|--------|
| **user_delta_days 포함** | shift_intent에 흡수? | Resubscribe UX |
| **개별 todo 조정** | hasEdits 판정에 영향? | 데이터 모델 |
| **대체 필드** | user_delta_days 어디로? | Schema |

**구체 케이스**:

```
시나리오: Guide 구독 후 3개월, 각 todo를 며칠씩 밀어놨음

subscription: Guide1 × MemberA
- todo1: shift_intent = .none, anchor_offset = null → UI에서 3일 앞당김
- todo2: shift_intent = .none, anchor_offset = null → UI에서 5일 뒤로
- todo3: shift_intent = .relativeOffset(+2M) → anchor 기준 2개월 후 + 1주 조정

재구독 시도:
  현재 hasEdits 판정: shift_intent != .none || anchor_offset != nil
  → todo3만 hasEdits=true → "이어서"/"처음부터" 다이얼로그
  → todo1, todo2는 버려짐 (사용자 조정 손실)
  
문제: user_delta_days가 제거된 이후, todo1/2의 개별 조정을 어디서 보관?
```

**권고 결정**:
```
옵션 A: shift_intent에만 포함 (현재)
  - relativeOffset(DateComponents)에 모든 조정 포함
  - hasEdits 판정: shift_intent != .none || anchor_offset != nil
  - 장점: 깔끔, 명확
  - 단점: ui에서 "3일 앞당김"은 어디서 표현? (.relativeOffset(days: 3)?

옵션 B: shift_intent + baseline offset
  - shift_intent: 명시적 편집 의도 (pinned/relativeOffset)
  - baseline_offset: DateComponents (UI drag 결과)
  - hasEdits = shift_intent != .none || baseline_offset != 0
  - 장점: UI 편집과 의도 분리
  - 단점: schema 증가

옵션 C: Activity Log 의존
  - shift_intent만 저장
  - hasEdits 판정: Activity에 `.todoShifted` 있나?
  - 장점: 정확한 이력
  - 단점: offline 중 판정 불가
```

---

### D9: Offline Hard Delete Conflict — Sync 타이밍

**현재 모델**:
- ✅ LWW (Last-Write-Wins)
- ✅ 낙관적 update
- ❌ **Sync 타이밍 상세 미정**

**결정 필요 항목**:

| 항목 | 현황 | 영향도 |
|------|------|--------|
| **동기화 시점** | app 재개 즉시? 몇 초 delay? | UX 일관성 |
| **10s undo window 중 offline** | local에 어디 저장? | offline reliability |
| **Activity 충돌** | local activity vs server state | 데이터 일관성 |

**구체 케이스**:

```
시나리오: Offline 중 Undo 10s window

1. 비행기 안 (offline)
   - todo archive (pending_purge_at = now)
   - UI: "10초 안에 취소하면 복원" 토스트
   - 5초 후: undo 클릭 → pending_purge_at = nil (local cache)

2. 비행기 착륙 (2시간 후)
   - WiFi 연결
   - Server: 아직 10s window 내? (local time vs server time 차이)
   - Server: 이미 hard delete 완료? (10s + 1분 polling)
   
3. Sync 타이밍
   - A: 즉시 sync → server 상태 조회
   - B: 5초 delay → 로컬 캐시 우선 표시
   - C: 사용자 상호작용 시에만 sync
```

**권고 결정**:
```
옵션 A: 즉시 동기화 (App 초기화 시)
  - app launch 5초 후 Firestore sync
  - 낙관적 UI 우선, 동기화 후 conflict 감지
  - 장점: 신뢰성
  - 단점: UX "아까는 복원됐는데?" 혼동

옵션 B: Deferred (2-5s delay)
  - 로컬 상태 먼저 표시
  - background에서 천천히 동기화
  - 장점: 빠른 반응, UX smooth
  - 단점: stale 위험

옵션 C: Manual refresh
  - sync는 사용자가 요청할 때만
  - 또는 TODO 조작 시에만
  - 장점: 제어 가능
  - 단점: 사용자가 까먹을 수 있음
```

---

### D10: Schedule Rule 스냅샷 & 버전 관리

**현재 모델**:
- ✅ schedule_rule은 v1 스냅샷 보존
- ✅ Guide v2 업그레이드 시 규칙 삭제해도 todo 유지
- ❌ **Resubscribe/upgrade 경로별 동작 미정**

**결정 필요 항목**:

| 항목 | 현황 | 영향도 |
|------|------|--------|
| **Resubscribe "이어서"** | 원래 규칙 유지? 새 규칙? | Resubscribe UX |
| **Guide v2 upgrade** | pending todo 자동 upgrade? | 버전 호환성 |
| **스냅샷 타이밍** | todo 생성 시? subscription 생성 시? | Schema 정의 |
| **Minor rule update** | distance +3M → +4M 변경 → 기존 todo? | Update policy |

**구체 케이스**:

```
1. Guide "한국 초등 3학년" v1 (2024-04-20 배포)
   - Item: "운동회" = distance(year=2, month=7)
   
2. 사용자: 2024-04-21 구독
   - subscription_id = "guide_v1__member1"
   - todo: schedule_rule = {distance: (year=2, month=7)} (v1 스냅샷)

3. Guide v2 (2024-06-01 배포)
   - 규칙 변경: distance = (year=2, month=8) ← 1개월 뒤로
   - Item "체육제" 추가
   - 기존 "운동회" 삭제

4. 사용자: v2로 upgrade 선택 (또는 자동)
   - pending "운동회" todo: 어떤 규칙으로 재계산?
     A: v1 규칙 유지 (year=2, month=7 그대로)
     B: v2 규칙 적용 (year=2, month=8로 자동 이동)
     C: 사용자 선택 ("이전 규칙 유지" vs "새 규칙 적용")

5. Resubscribe "이어서" 경로
   - v1 pending todo들: v1 규칙 유지? v2 규칙?
```

**권고 결정**:
```
옵션 A: 스냅샷 영구 보존 (현재 기울어짐)
  - pending todo의 schedule_rule = v1 (고정)
  - Guide v2로 upgrade 후에도 v1 규칙 유지
  - Resubscribe: v1 규칙 유지 + v2 새 todo 추가
  - 장점: 기존 일정 변경 없음
  - 단점: "업그레이드" 의미 불명 (사실상 v1 유지)

옵션 B: 버전별 subscription (branch)
  - subscription_id 버전 분기: guide_v1, guide_v2
  - v1→v2 upgrade: 새 subscription 생성 (기존은 archived)
  - 장점: 명확한 버전 관리
  - 단점: 구독 관리 복잡

옵션 C: 선택적 upgrade (다이얼로그)
  - "새 버전 가이드 발견" → "지금 적용?" 다이얼로그
  - "네": pending todo들 v2 규칙으로 재계산
  - "아니오": v1 유지, 나중에 수동 upgrade
  - 장점: 사용자 제어
  - 단점: 다이얼로그 피로
```

---

## 🟡 Medium Priority (2개) — Phase 2 또는 제약 추가

### D4: Min-interval Validation — Hard Block vs Soft Warning

**현재 모델**:
- ✅ Chain shift: hard block (불가능)
- ✅ Done→Pending revert: dialog + badge (경고만)
- ❌ **새로운 shift 시도 시 정책 미정**

**정책 불명확 부분**:

| 시나리오 | 현황 | 정책 필요 |
|----------|------|----------|
| **A todo를 min-interval 위반하게 shift** | ? | Hard block? Dialog? |
| **B todo도 함께 이동 (chain)** | chain shift는 hard block | 명확 |
| **이미 위반된 상태에서 추가 shift** | ? | 자동 조정? 막힘? |

**권고**: Phase 2로 미루기. Phase 1은:
- Chain shift: hard block (명확)
- 개별 shift의 min-interval: soft warning (badge 표시)

---

### D7: Subscription Lifecycle (이미 D6으로 결정)

**이미 §2.7에서 정의됨**:
- Member hard delete → subscription hard delete (orphan 정리)
- Resubscribe 불가능

---

## 🎯 결론: Phase 1 전 결정 체크리스트

```
필수 (이번 회차 또는 다음 회차):
  [ ] D1: Anchor cascade 구현 책임 (Cloud Function vs Client)
  [ ] D2: Null anchor 구독 제약 (phase gate)
  [ ] D8: hasEdits 판정 기준 (shift_intent 외 무엇?)
  [ ] D9: Offline sync 타이밍 (즉시? 2-5s?)
  [ ] D10: Rule 버전 관리 (스냅샷 영구? 선택적?)

선택적 (Phase 2 미룰 수 있음):
  [ ] D4: Min-interval soft warning policy
  [ ] D7: ✅ 이미 정의 (subscription hard delete)
```

**예상 논의 시간**: 각 항목 1시간 × 5개 = 5시간
