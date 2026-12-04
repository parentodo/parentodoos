> 보관됨 (2026-11-22): 일정 규칙 카탈로그와 [[figma-sync/decisions/D-22-remove-activity-tab]](Activity 제거)로 대체. 현재 기준: [[policies/domain/schedule-shift-rules]]

> **문서 분류: 구현 계획**
> **상태**: Phase 1 통합 테스트 실행 계획
> 아래 시나리오와 체크 표시는 검증 목표다. 구현 완료나 실행 통과의 증거가 아니다. 각 시나리오의 구현 경로와 실행 결과는 별도 확인이 필요하다. [이전 원문](../../../2026-11-02/plans/testing/review-integration-test-scenarios.md)을 보존한다.

# ParenTodo Integration Test Scenarios

> Phase 1 구현 검증용 Integration Test 시나리오
> 작성일: 2026-04-25
> 범위: 10개 고빈도 + 5개 저빈도 크리티컬 패턴

---

## 고빈도 패턴 (일일 사용)

### H1. 매일 아침 Todo List 확인

**초기 상태**:
- Member: 아이 (birthDate = 2026-01-15)
- Guide: "영아 검진" 구독 (pending todo 3개)
  - T1: 1개월 검진 (window: 2026-02-15)
  - T2: 2개월 검진 (window: 2026-03-15)
  - T3: 3개월 검진 (window: 2026-04-15)

**테스트 흐름**:
1. Home 열기 (today = 2026-04-20)
2. pending todo 필터 → T1, T2, T3 all overdue 표시
3. Member 필터 → 아이로만 표시

**검증 포인트**:
- ✅ ResolvedWindow 계산 정확 (anchor + distance + shift_intent)
- ✅ status = pending만 표시
- ✅ Member 필터링

---

### H2. Todo 완료 표시

**초기 상태**: H1과 동일

**테스트 흐름**:
1. T1 탭 → 실제 수행일을 선택하거나 생략하고 status: pending → done
2. 로컬 상태와 Firestore Todo 문서 확인
3. Home 다시 열기 → T1 사라짐 (pending 아님)

**검증 포인트**:
- ✅ status transition (pending → done)
- ✅ Activity 미기록 (2026-11-06 Activity 제거, D-22)
- ✅ completed_at timestamp
- ✅ occurred_on civil date 저장 및 done → pending Undo 시 초기화

---

### H3. 일정 미루기 (개별 + Chain)

**초기 상태**: H1과 동일

**테스트 흐름**:

#### 3a. 개별 shift (T1만)
1. T1 drag → 2026-04-20으로 이동
2. Dialog: "이 항목만 변경" 선택
3. Dialog: "날짜 연동 지속" 선택 (pinning 아님)
4. Firestore: T1.shift_intent = .relativeOffset(+40days)

#### 3b. Chain shift (T1 + T2)
1. T1 drag → 2026-05-01로 이동
2. Dialog: "이후 항목도 함께 이동" 선택
3. Local compute: T1, T2 offset 계산
4. `commitChainShift` callable의 서버 `runTransaction`으로 원자적 업데이트 (로컬 XCTest/failure-injection 경로만 Firestore transaction fallback)

**검증 포인트**:
- ✅ shift_intent enum 변경 (none → relativeOffset)
- ✅ Dialog flow (범위 + 연동 방식 선택)
- ✅ Chain shift: T2도 자동 이동 (시간 간격 유지)
- ✅ 기존 pinned intent는 이동된 pinned로 유지되고 상대 offset은 누적됨
- ✅ Activity 미기록 (2026-11-06 Activity 제거, D-22)

---

### H4. 예정된 일정 확인 (3개월 뒤)

**초기 상태**:
- 오늘: 2026-01-15
- Guide "영아 검진" 구독 (3개월 뒤 todo 자동 생성)
- schedule_rule: distance = +3M

**테스트 흐름**:
1. 시간 경과 → 2026-04-15 (3개월 뒤)
2. App 재개
3. Home: pending todo "3개월 검진" 표시
4. Todo 탭: window 확인 (2026-04-15 ~ 2026-04-30)

**검증 포인트**:
- ✅ Schedule rule 스냅샷 유효성
- ✅ ResolvedWindow 계산 정확
- ✅ precision enum (exact date vs week vs month)

---

### H5. 가족 공유 (부부 동기화)

**초기 상태**:
- Family: 엄마 + 아빠 + 아이
- Guide "영아 검진" 구독 (pending T1)

**테스트 흐름**:
1. 엄마 device: T1 완료 (status: done)
2. 아빠 device: Listener가 활성일 때 T1 상태 변경을 감지하는지 확인한다. 1초 이내는 측정할 목표이며 보장이나 실행 결과가 아니다.
3. 아빠 Home: T1 사라짐 (pending 아님)

**검증 포인트**:
- ✅ Real-time Firestore listener
- ✅ LWW conflict 해결 (나중 write 우선)
- ✅ Activity log: 누가 완료했나? (created_by 필드)

---

### H6. Archive/Restore (완료된 일정 정리 & 실수 복원)

**초기 상태**: H2 이후 (T1 done)

**테스트 흐름**:

#### 6a. 10초 내 undo
1. T2 완료 (pending → done)
2. UI: "10초 안에 취소" 토스트
3. 5초 후: undo 클릭
4. T2: pending 상태 복구

#### 6b. Archive (30일 경계)
1. T1 (done) → archive (pending_purge_at = now + 30d)
2. 30일 경과
3. Cloud Function 실행: hard delete 완료
4. Home: T1 완전히 사라짐

**검증 포인트**:
- ✅ 10초 window (pending_purge_at = null 재설정)
- ✅ 30일 타이머 (pending_purge_at = now + 30d)
- ✅ Activity: previous_status로 복원 데이터 독립성
- ✅ Hard delete: referential integrity (todo + activity 동시)

---

### H7. Guide 구독/해지

**초기 상태**: "영아 검진" 구독 (T1, T2, T3 pending)

**테스트 흐름**:

#### 7a. 구독 해지
1. Guide detail → "구독 해지" 탭
2. subscription.unsubscribed_at = now
3. pending todo (T1, T2, T3): 유지 (cascade archive X)

#### 7b. 재구독 "이어서"
1. "구독 재개" 탭
2. subscription.unsubscribed_at = nil (복구)
3. 기존 T1, T2, T3 유지
4. 새로운 missing todo 생성 (해지 기간의 gap)

**검증 포인트**:
- ✅ subscription_id = ${guide_id}__${member_id} deterministic
- ✅ unsubscribed_at null/timestamp toggle
- ✅ Resubscribe batch create (중복 방지)

---

### H8. 한 달/분기별 회고 (Activity 조회)

**초기 상태**: 4월에 여러 todo 완료

**테스트 흐움**:
1. "활동" 탭 → 기간 필터 (2026-04-01 ~ 2026-04-30)
2. `.todoDone` activity 목록 표시
3. 각 활동별: todo 메타 + guide 정보

**검증 포인트**:
- ✅ Activity collection query (created_at range)
- ✅ Firestore index (created_at DESC)
- ✅ todo reference resolve

---

### H9. 다중 자녀 관리

**초기 상태**:
- Member 1: 첫째 (birthDate = 2022-03-15)
- Member 2: 둘째 (birthDate = 2024-01-10)
- Guide 1: "초등 입학 준비" (anchor = schoolEntryDate, member 1만)
- Guide 2: "유치원 준비" (anchor = schoolEntryDate, member 2만)

**테스트 흐름**:
1. Home: 둘째로 필터 → Guide 2의 todo만
2. 첫째로 변경 → Guide 1의 todo로 전환
3. 첫째 schoolEntryDate 수정 (2025-03-01 → 2025-04-01)
4. Cloud Function trigger: 첫째의 pending todo 재계산

**검증 포인트**:
- ✅ Member 별 anchor 분리 (첫째 ≠ 둘째)
- ✅ Cascade 범위 (첫째만 영향, 둘째 X)
- ✅ anchor 변경 trigger

---

### H10. Offline 사용 (병원 대기)

**초기 상태**: WiFi off 상태에서 app 사용

**테스트 흐름**:
1. Offline: T1 완료 (local cache only)
2. UI: "10초 안에 취소" 토스트
3. WiFi를 켜고 동기화 결과를 관찰한다. 2~5초는 측정 목표이며 보장된 시간은 아니다.
4. Sync start: T1.status = done upload
5. Activity log: `.todoDone` 기록

**검증 포인트**:
- ✅ Local cache (SQLite)
- ✅ Optimistic update (즉시 UI 갱신)
- 목표: 복구 후 동기화 지연을 측정한다. 2~5초 충족 여부는 미검증이다.
- ✅ Firestore sync queue

---

## 저빈도 크리티컬 패턴

### C1. 의료 간격 상태 파생 (Min-interval read-time)

**초기 상태**:
- Guide: "신생아 예방접종"
  - T1: BCG (birthDate + 0d)
  - T2: 간염A (birthDate + 28d, min_interval = 28d)

**테스트 흐름**:
1. T2를 25일로 이동하고 저장
2. 저장은 성공하고, 다음 read에서 T2에 `violated` 배지 표시
3. T1의 실제 수행일을 `occurred_on`으로 기록하면 배지는 실제 수행일 기준으로 다시 계산
4. predecessor가 없거나 유효한 civil date를 계산할 수 없으면 `unknown` 배지 표시

**검증 포인트**:
- ✅ Client: 동일 구독의 Rule Todo pair를 `(sort_order, todo_id)`로 정렬해 `satisfied`/`violated`/`unknown` 파생
- ✅ Client: `occurred_on`은 read-time 비교에만 사용하고 window/shift_intent를 변경하지 않음
- ✅ Cloud Function: `commitChainShift`는 `stale_updated_at` 충돌만 거부하고 min-interval 위반은 저장 허용
- ✅ Firestore Rules: DateComponents/civil-date 형식과 필드 계약을 검증하며 min-interval 결과를 저장하지 않음

---

### C2. Member.birthDate 설정 (Anchor 재계산 Trigger)

**초기 상태**:
- Member: 태아 (dueDate = 2026-05-01, birthDate = null)
- Guide: "신생아 예방접종" 구독 (pending T1, window = null)

**테스트 흐름**:
1. birthDate = 2026-04-28 설정
2. Cloud Function trigger: cascade recalculate
3. T1.resolved_window = calculated (null → valid date)

**검증 포인트**:
- ✅ Cloud Function onUpdate trigger
- ✅ NULL anchor → valid anchor transition
- ✅ ResolvedWindow 자동 계산

---

### C3. Member 삭제 시 Cascade

**초기 상태**:
- Family: 아이 3명
- 아이 3: "초등 입학 준비" guide 구독 (pending 5개)

**테스트 흐름**:
1. Member 3 hard delete (deletion_reason = "archived")
2. Cloud Function cascade:
   - pending 5개 → archived (pending_purge_at = now + 30d)
   - subscription hard delete
3. 30일 경과 → hard delete 완료

**검증 포인트**:
- ✅ Cloud Function tx atomicity (todo cascade + subscription delete)
- ✅ subscription orphan cleanup
- ✅ Activity + todo 함께 hard delete (30일 후)

---

### C4. Guide 업그레이드 (Critical Guide)

**초기 상태**:
- Guide "신생아 예방접종" v1 (간격 4주)
- User subscription v1 (pending T1, T2)

**테스트 흐름**:
1. Guide v2 배포 (간격 3주로 변경)
2. Cloud Function trigger (update_policy = "critical")
3. T1, T2의 schedule_rule update (v1 → v2)
4. ResolvedWindow 재계산
5. UI 알림: "새로운 정보 적용됨"

**검증 포인트**:
- ✅ Guide metadata: update_policy = "critical"
- ✅ Cloud Function: pending todo batch update
- ✅ Activity log: `.guideUpgradeApplied`

---

### C5. Chain Shift 동시성 (Concurrent Write Conflict)

**초기 상태**:
- Guide: "영아 검진" (T1, T2, T3)
- Offline 환경

**테스트 흐름**:

#### 5a. 성공 케이스 목표
1. Client A가 T1, T2, T3의 chain shift를 요청한다.
2. 서버의 `commitChainShift` transaction에서 사전조건과 원자적 갱신을 확인한다.
3. 활동 기록과 각 Todo의 결과를 확인한다.

#### 5b. 충돌 케이스 목표
1. Client A의 요청과 Client B의 T2 수정이 경합하도록 만든다.
2. 서버가 충돌을 어떻게 판정하는지와 모든 대상의 최종 상태를 확인한다.
3. 활동 기록과 Client A의 화면 및 캐시 결과를 확인한다.

서버 경로의 `functions/src/firestore-adapter.js`는 `commitChainShift`에서 `db.runTransaction`을 호출한다. 전체 호출 순서, 오프라인 동작, 충돌 UI와 활동 기록은 이 시나리오의 실행으로 별도 검증해야 한다. 클라이언트 batch가 먼저 적용된다고 가정하지 않는다.

**검증 포인트**:
- 목표: 서버 사전조건 및 충돌 판정 확인
- ✅ Transaction atomicity (all or nothing)
- ✅ Conflict detection + Activity 기록
- ✅ UI: "다른 기기에서 수정됨" 배너

---

## Test Case Summary

| # | 패턴 | 우선순위 | 예상 완료 |
|---|------|---------|---------|
| H1 | 매일 Todo 확인 | P0 | 1주차 |
| H2 | Todo 완료 | P0 | 1주차 |
| H3 | 일정 미루기 | P0 | 2주차 |
| H4 | 예정 일정 확인 | P0 | 1주차 |
| H5 | 가족 공유 | P0 | 2주차 |
| H6 | Archive/Restore | P0 | 2주차 |
| H7 | Guide 구독/해지 | P1 | 3주차 |
| H8 | 회고 조회 | P1 | 3주차 |
| H9 | 다중 자녀 | P1 | 3주차 |
| H10 | Offline | P1 | 3주차 |
| C1 | Min-interval read-time 상태 | P0 | 2주차 |
| C2 | birthDate Trigger | P0 | 2주차 |
| C3 | Member 삭제 Cascade | P0 | 2주차 |
| C4 | Guide 업그레이드 | P1 | 3주차 |
| C5 | Chain Shift 동시성 | P0 | 2주차 |

---

## 테스트 환경 설정

### Firebase Emulator
```bash
./scripts/local-dev.sh --emulators-only
# Firestore emulator + Auth emulator 시작
```

### Test Data Seed
```yaml
families:
  family1:
    members:
      - memberId: child1, role: child, birthDate: 2026-01-15
      - memberId: child2, role: child, birthDate: 2024-01-10
      - memberId: parent1, role: parent
    
    guides:
      - guideId: infant_checkup, version: 1.0, update_policy: critical
      - guideId: elementary_prep, version: 1.0
    
    subscriptions:
      - subscriptionId: infant_checkup__child1, status: active, pending_todo_count: 3
```

### Assertion Helpers
```swift
// ResolvedWindow 정확성
XCAssertEqual(todo.resolved_window.start, expectedDate, accuracy: 1.day)

// Activity log 완전성
XCAssertTrue(activities.contains { $0.action == ".todoDone" })

// Firestore consistency
XCAssertEqual(todo.status, "done")
XCAssertNotNil(todo.completed_at)
```

---

## 참고

- 각 테스트는 Firebase Emulator + iOS Simulator에서 실행
- Cloud Function은 emulator로 실행 (또는 skip)
- Activity log는 Firestore 직접 조회로 검증
- Offline 테스트는 airplane mode로 시뮬레이션
