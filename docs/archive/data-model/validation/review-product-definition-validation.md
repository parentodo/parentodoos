> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# ParenTodo 제품 정의 & 데이터 모델 검증

> 목표: ParenTodo의 제품 정의 → 필수 기능 → 사용자 조작 시나리오 → 엣지 케이스를 리스트업하고, 현재 데이터 구조(data-model-decisions.md)가 이 모든 것을 만족하는지 검토

---

## 1. ParenTodo 제품 정의

### 핵심 문제 정의

부모들이 육아 할 일을 놓친다:
- **첫째 때**: 예방접종, 출생신고 등 기본 할 일 놓침 (3-6개월 후 "어? 이거 언제까지였지?")
- **학령기**: 학교 행사(소풍, 운동회, 방학 날짜) 놓침
- **둘째+ 복수 자녀**: 각 자녀별 일정 다름 + 겹침 → 메모 찾기도 어려움

### ParenTodo의 해법

1. **의도(ScheduleRule)와 결과(ResolvedWindow) 분리**
   - 의도: "아이 입학 후 2년 7개월에 운동회" (JSON, 불변)
   - 결과: "2029년 10월 1-31일" (자동 계산, anchor 변경 시 재계산)
   - 예: 입학일이 바뀌면 → 규칙은 그대로, 모든 일정 자동 재계산

2. **기준일(Anchor) 기반 유동성**
   - 아이별 anchor: 생년월일, 출산예정일, 입학일
   - 각 Guide는 anchor로부터의 상대 거리로 정의
   - 기준일 변경 → 전체 일정 cascade 재계산 가능

3. **Fuzzy date 지원**
   - "10월"(전체 월), "10월 2주차", "10월 1-31일" → 구간(window)으로 표현
   - 기존 달력 앱은 불가능 ("10월 어딘가" 표현 불가)

4. **다국가·다문화 지원**
   - Region(지역): 국가/주(州)별 학사일정, 공휴일 결정
   - Locale(언어): 표시 언어만 결정
   - 달력 체계: Gregorian, Chinese(음력), Islamic, Japanese, Hebrew, Persian, Buddhist

5. **단일 기준일 하나로 복수 자녀 일정 동기화**
   - 첫째 입학일 변경 → 둘째 일정도 자동 재계산
   - 출산예정일 변경 → 전체 임신 준비 일정 자동 조정

---

## 2. 필수 기능 (Must-Have)

### 2.1 Anchor 관리
- [ ] Member별 anchor 정의 (birthDate, dueDate, schoolEntryDate)
- [ ] Anchor 수정 시 모든 Todo의 ResolvedWindow 자동 재계산
- [ ] Anchor가 null인 Member(태아) 상태 처리

### 2.2 Guide 구독 (Subscription)
- [ ] Guide 검색 및 구독
- [ ] 구독 시 Template의 모든 Item → Todo 생성 (bulk create)
- [ ] 구독 해제 시 pending Todo 자동 archive (사용자 명시 안 함)
- [ ] 재구독: 기존 pending을 복원("이어서") vs 새로 생성("처음부터") 선택

### 2.3 Todo 조작
- [ ] 생성, 읽기, 업데이트, 삭제(soft: archive, hard: permanent)
- [ ] Status: pending → done → 복원(undo)
- [ ] Status: pending → skipped (예: 이미 완료한 것을 시스템에 반영)
- [ ] Status: any → archived (사용자 보관)
- [ ] Archive 해제: pending 또는 원래 상태로 복원

### 2.4 Todo 스케줄 조정
- [ ] User adjustment: todo를 며칠 앞/뒤로 밀기 (user_delta_days)
- [ ] Shift intent: none(기본) / relativeOffset(상대 오프셋 고정) / pinned(절대 날짜 고정)
- [ ] Chain shift: 앞 todo 조정 → 뒤의 dependent todo 자동 연쇄 이동
- [ ] Min-interval validation: 예방접종 같은 최소 간격 규칙 위반 감지 + 경고/차단

### 2.5 Activity 추적 (Historical Record)
- [ ] 모든 상태 변경 기록 (status: done, skipped, archived, restored)
- [ ] 모든 schedule 변경 기록 (user_delta_days, shift_intent 변경)
- [ ] Offline 환경에서도 기록 (optimistic update + eventual consistency)
- [ ] TTL: archived todo 30일 후 자동 hard delete (hard delete 시 Activity도 TTL 적용)

### 2.6 Member 관리
- [ ] Member 추가 (아이, 부모, 확대 가족)
- [ ] Member archive (soft delete: 30일 후 hard delete)
- [ ] Member archive 시 cascade: 해당 Member를 anchor로 하는 Todo 자동 archive
- [ ] Member hard delete 시 cascade: pending Todo 자동 archive (subscription orphan 방지)

### 2.7 Family & 공유
- [ ] Family 생성 (첫 가입)
- [ ] Family 초대 (invite code 또는 deep link)
- [ ] 가족 구성원 간 데이터 공유 (같은 family_id 아래 모든 Todo/Member 보임)

### 2.8 Offline & Sync
- [ ] Offline에서 Todo 조작 (status, schedule, archive)
- [ ] 네트워크 복구 시 변경사항 자동 sync
- [ ] Conflict: 오프라인 중 서버가 hard delete → local undo 시도 시 404
  - 낙관적 UI: "복원되었습니다" 먼저 표시
  - 실제: hard delete 우선 (LWW)
  - 새로고침 시: 서버 상태 최종 반영

### 2.9 Restore & 복원 가능성
- [ ] Archive 해제 (unarchive)
- [ ] Archived pending을 원래 status로 복원 (previous_status 사용)
- [ ] Baseline 재계산 (restore 당시 anchor 기반)
  - `.none`: baseline 재계산 (anchor 최신값 사용)
  - `.relativeOffset(+3M)`: offset 보존, baseline만 재계산
  - `.pinned(2024-06-15)`: 절대 날짜 유지, anchor 무관

---

## 3. 예상 사용자 조작 시나리오

### 시나리오 A: 새 부모 (First-Time)

```
1. 앱 가입 → 가족 생성 → Member 등록(태아)
   - Member: 역할=부모, birthDate=self (Auth로부터)
   - Member: 역할=아이, birthDate=null (태아 상태)

2. Guide 검색 "한국 임신 준비"
   - Guide 구독 → 50개 Todo 자동 생성 (e.g. "임신 9주 전 아기옷 사기")
   - Todo들의 anchor = dueDate (출산예정일)
   
3. 아이 출생
   - Member birthDate = 실제 생년월일로 업데이트
   - 모든 Todo의 ResolvedWindow 자동 재계산
   - "아기옷 사기" todo: 예상 구간 → 과거로 이동 (이미 지남)

4. 아이 성장 → 예방접종 Guide 구독
   - Guide 구독 → 백신별 Todo (DTaP 1차, 2차, 3차, 부스터 등)
   - 각 Todo: anchor = birthDate, 상대 거리 (생후 2개월, 생후 4개월 등)
```

### 시나리오 B: 입학 준비 & 학교 행사

```
1. 아이 입학일 설정
   - Member: anchor_ref = schoolEntryDate = 2027-03-01 (한국 초등)
   
2. Guide "한국 초등 3학년 행사" 구독
   - "운동회" = distance(year=2, month=7) → 2029년 10월 1-31일
   - "학예회" = distance(year=2, month=11) → 2029년 2월 1-28일
   - 각 Todo: anchor = schoolEntryDate

3. 학교 통지 "올해 운동회는 10월 15일"
   - 사용자 조정: todo window_end = 2029-10-15 + 1일 (마감일)
   - user_delta_days += 조정 후 저장 (불변 규칙 + delta만 기록)

4. 입학 일정 변경 (예: 특수학급 입학 1주일 늦춤)
   - Member: schoolEntryDate = 2027-03-08로 변경
   - 모든 school_entry_date anchor Todo 자동 재계산
   - "운동회" window = 2029년 10월 8-31일로 자동 이동
```

### 시나리오 C: 복수 자녀 (Cascading 리스케줄)

```
1. 첫째(2020년생): 한국 초등 2023년 3월 입학
   - Guide 구독: 초등 행사, 학원 일정 등
   
2. 둘째(2023년생): 한국 초등 2030년 3월 입학
   - 별도 Guide 구독: 같은 행사 반복

3. 아버지 출장으로 첫째 입학일을 2023-03-15로 변경
   - 첫째 schoolEntryDate anchor 변경 → 첫째 모든 todo 재계산 (OK)
   - 둘째는 영향 없음 (자신의 anchor 사용)
   
4. 선택: 둘째도 함께 미루기 (예: 한국 전학)
   - 둘째 schoolEntryDate = 2030-03-15로 명시 조정
   - 둘째 모든 todo 자동 재계산 (독립적)
```

### 시나리오 D: Todo 상태 전환 & Undo

```
1. "DTaP 1차 예방접종" todo 생성 (status = pending)
   - window = 2023-01-01 ~ 2023-01-31 (생후 2개월)
   
2. 실제 접종은 3주 늦음
   - 사용자: todo를 3주 뒤로 밀기 (drag, user_delta_days += 21)
   - shift_intent = none (상대 offset 없음)
   - window 재계산 = 2023-01-22 ~ 2023-02-21

3. 실제 접종 완료
   - status: pending → done (completed_at = now)
   - Activity: .todoDone + TodoSnapshot(당시 상태) 기록
   
4. 의료 기록 확인: 접종 날짜 잘못됨
   - status: done → pending (undo)
   - previous_status 복원, Activity: .todoPendingRestored 기록
   
5. 30일 후 자동 hard delete 전에 다시 완료
   - status: done
```

### 시나리오 E: Offline & Conflict

```
1. 앱을 오픈한 상태에서 비행기 탑승 (네트워크 끊김)
   
2. 비행기 안에서:
   - "DTaP 1차" todo: pending → done (local cache에만 반영)
   - Activity: .todoDone 기록 (local)
   - UI: "접종 완료!" 표시

3. 착륙 후 WiFi 연결
   - Firestore sync 시작
   - 경로 1: 성공 → cloud에도 done 반영 (OK)
   - 경로 2: todo가 이미 hard delete됨 → update 404
     - Client는 낙관적 update 우선 유지 (UI 일관성)
     - 새로고침 시: 서버 상태(hard delete) 최종 동기화
     - 사용자: "어? 아까 분명 완료했는데" → 앱 알림: "서버에서 영구 삭제됨"
```

### 시나리오 F: Archive & Restore

```
1. "유모차 선택 가이드 읽기" todo (guide item, custom)
   - 이미 읽었지만 guide는 아직 활성
   - status: pending → archived (사용자가 "보관" 클릭)
   - archived_at = now, previous_status = pending

2. 2주 후: "아 맞다, 유모차 가격 비교 안 했네"
   - status: archived → pending (restore)
   - previous_status = pending으로 복원
   - Activity: .todoRestored + TodoSnapshot 기록

3. 30일 경과
   - Cloud Function: pending archive todo의 pending_purge_at 확인
   - pending_purge_at == nil && archived_at + 30d < now
   - → hard delete 실행

4. Archive 삭제 (명시적 "이거 더 이상 안 보고 싶어")
   - pending_purge_at = now (10초 countdown)
   - UI: "10초 안에 취소하면 복원" 가능
   - 10초 후 자동 hard delete OR 사용자 "확인" 클릭 후 hard delete
```

---

## 4. 엣지 케이스 (Edge Cases)

### E1: Anchor가 null인 상태에서 todo 접근

```
문제:
- 태아 아이 (Member.birthDate = null)
- Guide "신생아 예방접종" 구독 → anchor = birthDate
- ResolvedWindow 계산 불가능 (null/infinity)

현재 처리:
- Guide 구독 시 anchor != null 체크 필수? 또는 skipped?
- Todo 생성 → window = null 상태로 저장?
- UI: 아이 출생 전까지 "아직 정해지지 않음" 표시?

질문: data-model에서 이 경우를 명확히 하는가?
```

### E2: 여러 자녀가 같은 anchor를 공유하는 경우

```
상황:
- 둘째가 첫째를 anchor로 삼는 경우 (예: "형의 졸업식")
- Member A (첫째) schoolEntryDate = 2027-03-01
- Member B (둘째) member_anchor = Member A's schoolEntryDate

현재 모델:
- subscription_id = "${guide_id}__${member_id}" → 각자 독립적
- 첫째 schoolEntryDate 변경 → 둘째의 "형의 졸업식" todo도 자동 재계산되나?

질문: data-model에서 member-to-member anchor 참조를 명시적으로 지원하는가?
      (현재는 explicit anchor_kind만 언급)
```

### E3: Chain shift와 Min-interval 동시 위반

```
상황:
- DTaP 1차 (A): 2023-02-01
- DTaP 2차 (B): 2023-04-01 (4주 규칙: 2023-03-01 이후여야 함)
- Min-interval: B >= A + 4주

사용자 조작:
- A를 2023-03-15로 밀기 (3주 연장)
- B는 2023-04-01 그대로

결과:
- B의 window_start = 2023-04-01
- 하지만 A + 4주 = 2023-04-12
- Min-interval 위반

동작:
- Chain shift: A 이동 → B 자동 따라가기?
- 아니면 hard block: "A를 밀면 B도 밀어야 함" 경고?
- 아니면 soft warning: "B가 규칙 위반. 나중에 조정하세요"?

현재 data-model:
- M8에서 "chain shift는 hard block, done→pending revert는 dialog+badge"
- 그런데 A가 이미 done인데 pending으로 revert하는 상황은?
```

### E4: Offline에서 30일 동안 app 미실행

```
상황:
- 2월 1일: todo archive (offline)
- app을 1개월간 실행 안 함
- 3월 1일: 네트워크 연결 후 app 재개

문제:
- Local cache: todo archived (archived_at = 2월 1일)
- Cloud: todo hard delete (30일 규칙으로 3월 1일에 삭제됨)
- Sync 시: "이 todo는 서버에 없어요" → local cache에서도 제거?

질문: data-model에서 이 conflict를 어떻게 처리하는가?
      (특히 Activity Log TTL과의 관계)
```

### E5: Member hard delete 중 새 Todo 생성 시도

```
상황:
- Member hard delete Cloud Function 실행 중
- 다른 client에서 동시에 같은 Member anchor의 새 Todo 생성 시도

결과:
- subscription anchor_ref.owner_member_id = deleted_member_id
- 하지만 Document은 hard delete 완료
- 새 Todo의 ResolvedWindow 계산 실패?

질문: data-model에서 이 race condition을 어떻게 방지하는가?
```

### E6: Archive 후 Guide 규칙 변경

```
상황:
- Guide "임신 준비": "임신 9주 전 아기옷 사기" (distance = -9주)
- 사용자: 이 todo archive
- 나중에 Guide author가 규칙 변경: -6주로 수정 (앱 업데이트)

문제:
- Archived todo: schedule_rule 스냅샷 보존 (이전 규칙 유지)
- 새 가입자: 새 규칙으로 생성

일관성:
- 같은 Guide인데 rule이 다른 todo들이 존재?
- Archive 해제 시: 원래 규칙으로 복원, 아니면 새 규칙 적용?

질문: data-model에서 이 규칙 버전 관리를 명시하는가?
```

### E7: Subscription unsubscribe 중 Todo 생성

```
상황:
- Guide unsubscribe 시작
- 다른 client에서 동일 guide의 새 todo 생성 시도

처리:
- unsubscribe transaction → pending todo들 archive
- 새 create transaction → subscription is not found or unsubscribed_at != null

질문: data-model에서 이 경합을 Firestore Rules로 명시하는가?
```

### E8: Resubscribe의 hasEdits 판정 실패

```
상황:
- Guide unsubscribe → pending todo 몇 개 archive
- User: shift_intent = relativeOffset(+3M), anchor_offset = 14days 모두 적용
- Resubscribe 시도

hasEdits 판정:
- shift_intent != .none? YES (+3M)
- anchor_offset != nil? YES (14days)
- → Dialog: "이어서 하기" vs "처음부터"

문제:
- 하지만 user_delta_days = 14일도 조정됨
- hasEdits 판정에 user_delta_days도 포함해야 하나?

현재 data-model:
- hasEdits = (shift_intent != .none || anchor_offset != nil)
- user_delta_days는 포함 안 함

질문: 이 판정 기준이 충분한가?
```

---

## 5. 데이터 모델 검증 체크리스트

### D1: Anchor 변경 시 Cascade 재계산

- [ ] data-model에서 anchor 변경의 scope을 명시하는가?
  - Query: 동일 family, 동일 anchor_type인 모든 subscription/todo
  - Update: ResolvedWindow 재계산
  - Firestore transaction? Cloud Function? Client?
  
### D2: Null anchor 처리

- [ ] Guide subscription 시 anchor != null 강제?
- [ ] Todo creation: window = null 허용?
- [ ] UI: "아직 정해지지 않음" 상태 표시?

### D3: Chain shift와 cascade update

- [ ] data-model에서 dependency chain을 어떻게 정의하는가?
- [ ] Todo A 이동 → Todo B 자동 따라가기의 구현 방식?
  - sort_order 기반? window chronological?
  - Cloud Function? Client-side?
  - Transaction atomicity?

### D4: Min-interval validation 위반 시 정책

- [ ] Hard block (불가능) vs Soft warning (경고만)?
- [ ] Chain shift vs Done→Pending revert 정책 차이 명시?
- [ ] Firestore Rules에서 강제?

### D5: Activity Log TTL과 Hard Delete 동기화

- [ ] Todo hard delete 후 Activity TTL은?
  - Activity에도 pending_purge_at 적용?
  - 또는 separate TTL?
  
### D6: Member hard delete 시 cascade

- [ ] Pending todo 자동 archive → pending_purge_at = nil?
- [ ] 30일 후 또 hard delete?

### D7: Subscription ID 결정성

- [ ] subscription_id = "${guide_id}__${member_id}"로 고정?
- [ ] Member hard delete 후 subscription soft delete?
- [ ] Resubscribe 시 같은 ID로 복원?

### D8: Reset vs Resume path 판정

- [ ] hasEdits = (shift_intent != .none || anchor_offset != nil)?
- [ ] user_delta_days도 포함해야 하나?
- [ ] Activity 기록: 각 path별 정확히 무엇을 기록?

### D9: Offline conflict 처리

- [ ] Hard delete 우선 (LWW)?
- [ ] Local cache 유지 후 새로고침 시 서버 동기화?
- [ ] Activity Log 일관성?

### D10: 규칙 버전 관리

- [ ] ScheduleRule 스냅샷: 언제 취한 버전?
- [ ] Guide v2 업그레이드: 기존 todo에 어떤 규칙 적용?
- [ ] Resubscribe: 원래 규칙 vs 새 규칙?

---

## 다음 단계

[ ] 각 엣지 케이스별로 data-model-decisions.md 확인
[ ] 현재 모델에서 명시되지 않은 부분 식별
[ ] 명확화 필요 부분 목록화
[ ] 필요하면 모델 개정
