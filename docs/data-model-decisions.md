# Parentodo 데이터 모델 의사결정 로그

> 작성일: 2026-04-22
> 범위: 2026-04-19 ~ 2026-04-22 세션 논의 전체
> 용도: 동료 리뷰 / Phase 1 데이터 모델 확정을 위한 합의 기록

---

## 0. 배경

커스텀 Todo 기능 추가 논의에서 출발하여, 가이드와 Todo가 어떻게 스케줄을 가지고 사용자 편집·가족 동기화·삭제·멤버십을 처리하는지를 데이터 모델 레벨에서 합의한 기록이다.

UI 정책은 대부분 미결로 남겼고 (**"UI 관련 문제는 나중에 다루자. 지금은 데이터 정책을 우선적으로 정하고 싶어."**), Phase 1에서 서버/클라이언트 공통으로 지켜야 할 **데이터 계약**에 집중했다.

---

## 1. 용어 정리 (Ubiquitous Language 준수)

CLAUDE.md의 도메인 용어를 엄격하게 유지한다.

| 용어 | 의미 |
|------|------|
| **Guide** | 육아 일정 가이드 (번들 JSON으로 배포되는 ScheduleRule 모음). 요구하는 anchor 종류를 선언 |
| **Todo** | 사용자에게 할당된 개별 할 일 (Guide 구독으로 생성 또는 수동 생성) |
| **Member** | 가족 구성원. `role = parent / child / extended` 3종 |
| **MemberRole** | `parent`(Auth 보유), `child`(기본 anchor 보유), `extended`(할아버지/할머니 등 자유 라벨) |
| **Anchor** | 스케줄 계산 기준점. Member 소유 `(AnchorKind, Date)` 쌍 |
| **AnchorKind** | anchor 종류 enum (Phase 1은 `.birthDate`만 실사용, 스키마는 확장 가능) |
| **AnchorRef** | 구독·Todo가 참조하는 anchor 좌표 `{ownerMemberId, kind}` |
| **Subject** | Todo가 "누구에 대한 일인가" (라벨/분류). Anchor와는 별개 개념 |
| **SubjectKind** | `member / family / undetermined` 3종 enum |
| **GuideSubscription** | `(Guide × Member)` 쌍 단위. 동일 Guide에 N명 아이 선택 = N개 subscription |
| **baseline** | `shiftIntent` 적용 *이전*의 window (anchor + rule/anchorOffset 결과) |
| **ShiftIntent** | 사용자가 Todo 날짜에 개입한 의도를 표현하는 enum |
| **chain** | 같은 Guide 내 chronologically 이후 Todo들에 변화를 전파하는 동작 |

> **금지 용어**: `template`, `todoSet`, `set`, "담당자(assignee)" 개념 (Phase 1에서 제거됨)

---

## 2. 주요 결정 사항 (확정된 결정만)

각 항목 구조: **결정 / 근거 / 대안과 기각 이유 / 데이터 모델**.

### 2.1. ShiftIntent 편집 모델 (항목 A~D)

#### 결정

```swift
enum ShiftIntent {
    case none
    case relativeOffset(DateComponents)
    case pinned(start: Date, end: Date, precision: Precision)
}

struct Todo {
    var scheduleRule: ScheduleRule?       // Guide 정의 Todo (Guide 버전 업그레이드 시 in-place 갱신 — §2.6)
    var anchorOffset: DateComponents?     // Guide 내부 커스텀 Todo
    var shiftIntent: ShiftIntent = .none  // 사용자 편집 의도
    // (followAnchor 제거 — C)
    // (userDeltaDays 제거 — D)
}

struct ScheduleRule {
    // ... 기존 필드 유지
    let minIntervalFromPrevious: DateComponents?  // B: 의료 간격 검증용
}
```

Resolve 로직:

```swift
func resolveWindow(_ todo: Todo, anchor: Date) -> Window {
    let baseline: Window
    switch (todo.scheduleRule, todo.anchorOffset) {
    case (let rule?, _):      baseline = resolve(anchor, rule)
    case (nil, let offset?):  baseline = Window(start: anchor + offset, span: defaultSpan)
    case (nil, nil):          baseline = nil  // pinned 필수
    }
    switch todo.shiftIntent {
    case .none:                      return baseline!
    case .relativeOffset(let Δ):     return baseline!.shifted(by: Δ)
    case .pinned(let s, let e, _):   return Window(s, e)
    }
}
```

#### Client Invariants (UI가 반드시 보장)

다음 조합은 절대 저장되지 않도록 UI 레이어가 차단한다:

- `(scheduleRule=nil, anchorOffset=nil, shiftIntent=.none)`
- `(scheduleRule=nil, anchorOffset=nil, shiftIntent=.relativeOffset)`

달성 방법:

1. **신규 Todo 생성 시**: Guide 구독 / anchorOffset+anchorRef / `.pinned(date)` 셋 중 하나를 반드시 선택하게 UI가 강제. "날짜 미정" 저장 금지.
2. **`shiftIntent` 리셋 액션**: `scheduleRule`·`anchorOffset`이 모두 nil인 수동 Todo에 대해서는 노출하지 않음 (리셋할 baseline이 없음). 대신 "날짜 재지정" 액션 제공.
3. **Guide 버전 마이그레이션 로직**: 규칙 삭제로 `scheduleRule`을 nil로 전환해야 하는 경우, 해당 Todo를 `.archived`로 처리 (`scheduleRule=nil` 상태로 남기지 않음).

이 불변식이 깨지면 `resolveWindow`가 크래시. Phase 1 출시 시점(iOS 단독, import/서드파티 연동 없음)에서는 UI 검증만으로 충분하지만, **Phase 2에서 플랫폼 확장·import·서드파티 연동이 추가되면 Firestore Rules + Swift-level validator로 이중화 필요** (§4.2 참조).

#### Shift 연산자 시맨틱

§2.1 결정부와 §2.3 chain 전파가 쓰는 두 연산을 고정한다. 정의 없이 구현하면 *월말 드리프트 / DST·타임존 / 달력 locale* 3가지 버그 경로가 열림.

**(1) `DateComponents + DateComponents` = per-field 합산**

```swift
// 같은 필드는 합산, 다른 필드는 공존, 둘 다 nil이면 nil 유지.
extension DateComponents {
    static func + (lhs: DateComponents, rhs: DateComponents) -> DateComponents {
        var r = DateComponents()
        r.year       = safeSum(lhs.year,       rhs.year)
        r.month      = safeSum(lhs.month,      rhs.month)
        r.weekOfYear = safeSum(lhs.weekOfYear, rhs.weekOfYear)
        r.day        = safeSum(lhs.day,        rhs.day)
        return r
    }
    private static func safeSum(_ a: Int?, _ b: Int?) -> Int? {
        switch (a, b) {
        case (nil, nil):       return nil
        case (let x?, nil):    return x
        case (nil, let y?):    return y
        case (let x?, let y?): return x + y
        }
    }
}
```

적용 시점: 합산된 DateComponents를 **단일 `Calendar.date(byAdding:to:)` 호출**로 Date에 적용. 반복 적용 금지 — `.pinned`/`.relativeOffset` 누적이 드리프트 없이 동작하는 근거.

**검증 예시**:

| 시작 Date | 연산 | 결과 | 의도 |
|-----------|------|------|------|
| 1/31 | `{m:1} + {m:1} = {m:2}` → Calendar 1회 | **3/31** | "두 달 뒤" ✓ |
| 1/15 | `{m:1} + {d:3} = {m:1, d:3}` → Calendar 1회 | **2/18** | "한 달 + 3일" ✓ |
| 1/15 | `{m:1} + {m:-1} = {m:0}` → Calendar 1회 | **1/15** | 상쇄 ✓ |

반례(금지): `Jan 31 + {m:1} → Feb 28` 적용 후 다시 `+ {m:1} → Mar 28` 식의 반복 적용. Jan 31 직접 + `{m:2}` = Mar 31과 달라 **드리프트 발생**. §2.1-A의 "드리프트 없음" 주장은 위 per-field 합산 + 단일 Calendar 적용 전제에서만 성립.

**(2) 허용 필드 제약**

Shift 연산(`anchorOffset`, `ShiftIntent.relativeOffset`, `ScheduleRule.minIntervalFromPrevious`)의 `DateComponents`는 **날짜 단위만** 허용:

- 허용: `year`, `month`, `weekOfYear`, `day`
- 금지: `hour`, `minute`, `second`, `nanosecond`

이유: Phase 1은 day-precision 스케줄링. 시간 이하 단위 허용 시 DST 경계·타임존·윤초 버그가 엔진으로 유입. Validator 단계에서 금지 단위 사용 시 거부 + Firestore Rules 동일 제약 (§4.2).

**(3) Calendar / TimeZone 정책**

- **Calendar**: 항상 `.gregorian`. 사용자 device가 이슬람력/불기/일본 연호여도 내부 계산은 그레고리안 고정 (의학·공공 기준과 정합, QA 환경과 실사용자 환경 차이 차단).
- **TimeZone**: Phase 1은 device TimeZone 사용. 가족 구성원이 다른 TZ에 있는 케이스는 Phase 2에서 `Family.timeZone` 도입 검토.

#### sortOrder 시맨틱

**스코프**: 동일 `subscriptionId` 내 상대 순서. 구독 간·family 전체 비교에는 사용 안 함. Mixed view(홈/캘린더/Rescheduling)는 window(날짜) 기준으로 별도 정렬.

**값 형식 & 초기화**:

- `Int`, 기본 간격 1000 (Rule들은 1000/2000/3000…).
- Rule 기반 Todo: Guide bundle의 publication array index × 1000 (예: index 0 → 1000).
- 사용자 커스텀 편입 Todo: 인접 이웃의 midpoint (예: 1000과 2000 사이 → 1500).
- Manual Todo (`subscriptionId == nil`): sortOrder 미사용 (표시는 window/createdAt, §4.1).

**변경 가능 여부**:

- Rule 기반 Todo: **immutable**. UI reorder 어포던스 미노출. M2 의료 안전 invariant 자동 보호.
- 사용자 커스텀 Todo: **mutable**. 같은 subscription 내에서 드래그 reorder 자유.

**sortOrder ⊥ window (두 축은 독립)**:

sortOrder = 표시/sequence 순서. window = scheduleSource로 독립 계산된 실제 일정. 엇갈려도 데이터 유효. 뷰마다 사용 축이 다름 — 구독 상세 리스트는 sortOrder, 홈·월간 캘린더·Rescheduling 패널은 chronological, Activity feed는 createdAt DESC (§2.4).

**Todo 간 날짜 간격 유지**:

Phase 1은 Todo-to-Todo 직접 앵커 미지원 (`anchorRef`는 Member+AnchorKind만 참조). 같은 구독의 anchor-relative Todo끼리는 공통 anchor 덕분에 offset 기반으로 간격 자연 유지. 개별 `shiftIntent` 이동 시에는 chain shift(§2.3 Option ③)으로 동반 이동해야 간격 보존.

**Guide 버전 업그레이드 시** (§2.6 마이그레이션과 연결):

- Rule 기반 Todo: v2 publication order로 sortOrder **재스탬프** (`newIndex × 1000`).
- 사용자 커스텀 Todo: sortOrder **보존**. 재스탬프 후 Rule 순서가 달라져 커스텀이 odd position에 놓일 수 있으나, 사용자가 상황 보고 수동 재배치.

**Gap 소진 (드물게 발생)**:

인접 Todo 사이의 정수 간격이 소진되면(예: 1000과 1001 사이에 새 삽입) silent rebalance 수행 — 해당 subscription 의 모든 Todo sortOrder를 1000 간격으로 재할당. 실무에선 같은 위치 100+회 연속 삽입 같은 경우에만.

#### 근거

핵심 불변: **소스(rule/anchorOffset) + 의도(shiftIntent) = 결과(window)**. 편집 의도는 soft delete 없이 `.none`으로 리셋 가능 (단, rule/anchorOffset이 있을 때만 — 위 Client Invariants 참조).

- **A. relativeOffset = DateComponents** — 사용자가 "한 달 밀기"를 반복하면 `Int(days)` 기반은 "1/31 + 1month + 1month ≠ 1/31 + 56days" 식으로 누적 드리프트. DateComponents는 Apple Calendar로 자연스러운 월/주 산술 유지.
- **B. minIntervalFromPrevious 독립 저장** — 예방접종 간격(DTaP 4주, Hep B 4/8주 등) 같은 의료 안전 조건을 명시적으로 rule에 표기. `chainParent` 참조는 도입하지 않음.
- **C. followAnchor 제거** — `followAnchor=false`와 `.pinned`가 같은 상태를 두 번 저장하던 중복. `.pinned` 하나로 "anchor 무시" 의미 단독 담당.
- **D. userDeltaDays 제거** — `userDeltaDays: Int`는 `.relativeOffset({day: n})`의 부분집합. 표현력 손실 없이 흡수되어 단일 진입점 유지.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| A. `relativeOffset(days: Int)` | 월/주 누적 연산에서 드리프트. 사용자가 "한 달 밀기"를 여러 번 누르면 Int 합산과 실제 달력 산술이 달라짐 |
| A. `pinned(start, end)` + 별도 `precision` 필드 | 사용자가 "precision만 따로 바꾸는" 구체 시나리오가 없음 (window와 precision은 자연히 함께 움직임). 원자 튜플로 원본성 보존 |
| B. `chainParent: TodoID?` 도입 | 체인 참조 관리 복잡도 증가. 사용자 재정렬/삭제 시 참조 무결성 유지 비용이 큼. 의료 간격은 rule 필드 validation만으로 충분 |
| C. followAnchor 유지 (invariant로 보정) | 중복 필드 ≠ 명시성. 두 개 상태를 유지하면 일관성 버그 위험만 증가 |
| D. userDeltaDays 공존 | 두 곳에서 offset 관리 → 동기화 버그 위험. 출시 전이라 호환성 부담 없음 |

#### 중간 논의에서 나온 버려진 아이디어

- **원터치 프리셋 (오늘/내일/이번주/다음주/다음달)**: 탭 시점에 절대 날짜로 resolve하여 `.pinned`로 저장. 데이터 모델에는 프리셋 자체를 저장하지 않음. UI 계층에서 resolve → shiftIntent 작성. (UI 결정으로 미뤄짐)

---

### 2.2. 재계산 대상 범위 (#2)

#### 결정

**🅒 중간 정책**: anchor 정정/Guide 업데이트로 재계산 시,

> `status ∈ {done, skipped, deleted, archived}` 또는 `shiftIntent = .pinned`면 건드리지 않는다. 그 외는 baseline 재계산, shiftIntent는 유지.

한 줄 규칙: **pinned와 종료 상태는 불변, 나머지는 baseline만 갱신.**

#### 근거

- `.pinned`는 "절대 움직이지 마"라는 사용자 명시 의도. anchor 변경도 무시해야 일관.
- `.relativeOffset`은 "baseline 대비 Δ" 의도. baseline이 바뀌어도 Δ는 유지하고 따라감.
- done/skipped/deleted/archived는 과거 기록 → 불변.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 🅐 완전 보수적 (`.pinned`도 offset만 유지) | 실질적으로 🅒와 동일 |
| 🅑 공격적 (shiftIntent 리셋하고 재계산) | 사용자가 애써 넣은 `.relativeOffset`/`.pinned` 의도가 사라짐 |

---

### 2.3. 과거 window 처리 + 3-pattern + chain (#4)

#### 결정

과거로 밀려난 Todo는 **Rescheduling 패널**로 라우팅:

- 쿼리: `status = .pending AND windowEnd < today`
- 필요 인덱스: `(status ASC, windowEnd ASC)` on `todos`

모든 재조정/편집은 **3-pattern 다이얼로그**로 분기:

| # | 선택지 | 데이터 결과 |
|---|-------|------------|
| ① | 이것만 밀기, 연동 유지 (soloRelative) | `.relativeOffset(Δ)` — 기존 pinned 버리고 상대로 전환 |
| ② | 이것만 밀고 핀 (soloPinned) | `.pinned(start+Δ, end+Δ, precision)` |
| ③ | 이후 일정도 같이 밀기 (withChain) | 해당 Todo: ① 또는 ② 중 하나 + 이후 Todo도 전파 |

chain 전파 규칙:

```swift
func shiftChain(_ todo: inout Todo, by delta: DateComponents) {
    switch todo.shiftIntent {
    case .none:
        todo.shiftIntent = .relativeOffset(delta)
    case .relativeOffset(let existing):
        todo.shiftIntent = .relativeOffset(existing + delta)
    case .pinned(let s, let e, let p):
        todo.shiftIntent = .pinned(s + delta, e + delta, p)
    }
}
```

chain 대상 판정: **`resolvedWindow.start > edited.resolvedWindow.start` (chronologically 이후)**. `sortOrder`가 아님.

`minIntervalFromPrevious` 검증 — **"Previous" 정의** (의료 안전 invariant):

- **범위**: 동일 `subscriptionId` 내로 한정. 다른 Guide·다른 자녀 구독·수동 Todo(`subscriptionId == nil`)는 제외.
- **후보**: `scheduleRule != nil`인 **Rule 기반 Todo만**. 사용자가 같은 Guide 안에 편입한 커스텀 Todo(`scheduleRule == nil, anchorOffset != nil` 혹은 `.pinned` 기반)는 sequence에 표시되지만 min-interval 계산에서는 **제외**.
  - *이유*: 사용자 커스텀 삽입이 의료 안전 invariant를 의도 없이 풀어버리는 우회로가 되면 안 됨. 예방접종 사이 4주 제약은 Rule 대 Rule 간 관계이며, 사이에 "상담" 같은 커스텀을 끼워도 제약은 여전히 DTaP 1차 ↔ 2차에 적용.
- **순서**: Guide의 배포 시점에 정의된 순서 (`sortOrder` 기반). 정확한 필드 시맨틱과 사용자 reorder 허용 여부는 §4.1 UI 정책 트랙에서 확정 예정.
- **첫 Todo** (앞에 Rule 기반 Todo가 없음): 검증 자동 통과.

> 주의: 이 "previous"는 min-interval 전용이며, 위 chain 대상 판정(chronologically 이후)과 **다른 의미**이다. chain은 사용자 편집 전파, min-interval은 Rule 간 의료 안전으로 **판정 기준이 서로 다름**.

**위반 시**: hard block. "이전 접종 후 최소 N주 필요" 메시지와 함께 가능한 최소 날짜 제안.

#### Chain shift 중 done Todo 처리 (M8)

Chain 전파 경로에 `.done` 상태 Todo가 끼어있는 경우:

1. **전파 계속**: done Todo는 건너뛰고 sortOrder상 다음 pending Todo까지 전파 계속 (§2.2 immutable 원칙 유지).
2. **"Previous" 후보 포함**: M2 규칙 그대로 — status 구분 없음. Done Todo도 후속 pending의 "previous" 후보.
3. **Min-interval 검증 활성 범위**: Shift로 영향받은 Todo 중 **pending 상태인 것만** 자신의 `minIntervalFromPrevious` 재검증. Done Todo 본인의 min-interval은 **retroactive 재검증하지 않음** (완료된 과거 사실은 재확인 의미 없음).
4. **위반 시 처리**:
   - Pending Todo의 본인 제약 위반이면 → **hard block** + 가능한 최대 shift 범위 제안.
   - Done Todo의 retroactive 제약만 관련되는 경우 → **허용** (예: pending A가 done B 뒤로 이동하는 경우, B 관점의 min-interval은 재검증 안 함).

#### Done → Pending revert 처리 (M8 보강)

사용자가 완료 표시를 취소하는 경우:

- **필드 정리**: `status: .done → .pending`, `completedBy: nil`, `completedAt: nil`.
- **window/shiftIntent 보존**: 현재 window, shiftIntent, sortOrder 등 다른 상태는 **그대로 유지**. Revert는 "완료 취소"이지 "재스케줄"이 아님.
- **Min-interval 재검증 + 위반 처리** (하이브리드 B+C):
  - Revert 후 본인(B)의 min-interval이 위반 상태이면(예: done인 동안 이전 Todo가 shift되어 B가 뒤로 밀린 A와 충돌) → **확인 dialog**: "[A]가 [B]보다 뒤에 있어 N주 간격 제약 위반 — 계속하시겠어요?"
  - 사용자가 확인 → revert 완료. 단 B를 **"간격 위반" UI 배지로 표시**해 사용자가 A 또는 B를 조정해 해소하도록 유도 (hard block 없음).
  - 사용자가 취소 → revert 철회.
- **Activity Log**: `.todoUncompleted` action으로 기록 (§2.4 action enum).

#### 근거

- 재조정은 "지금 이 시점에 하겠다"는 사용자 의식적 결정 → `.pinned`가 정확한 의도 모델링.
- pinned 데이터는 *실제 날짜*를 고정. "다음주" 라벨은 `(today, windowStart)` 계산식 → 시간 흐르면 자연히 "이번주"로 전환됨 (UI 레이어).
- chain 대상을 `sortOrder` 대신 *chronologically 이후*로 둔 이유: 사용자가 2→1→3 순서로 Todo를 배치할 경우에도 의도에 맞게 동작.
- 의료 간격은 hard block. 경고만 띄우고 저장 허용하면 실질적 안전 장치가 되지 못함.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 프리셋 탭을 `.relativeOffset`로 저장 | 이미 과거가 된 baseline 기준으로 +N일을 저장하는 것은 의미 불명확. `.pinned`가 명확 |
| chain 자동 전파 (🅒 하이브리드 초안) | 사용자 반례: Guide에 Todo 3개가 있고 `2=이번주, 1=재조정중, 3=다음달`인 상태에서 1을 다음주로 바꾸면 3까지 자동으로 미는 건 의도와 다름. 따라서 **3-pattern 다이얼로그**로 사용자에게 선택 위임 |
| chain 대상 = `sortOrder > edited.sortOrder` | 위 반례에서 sortOrder 순서와 chronological 순서가 달라 오동작 |
| minInterval 위반 = warning만 | 의료 안전 관점에서 부적합 |

#### 버려진 아이디어 / 중간 논의

- **🅐 완전 독립 (Todo만 움직이고 뒤 Todo 그대로)**: 의료 간격(minIntervalFromPrevious) 위반 위험 지적으로 보강됨.
- **🅒 자동 cascade hybrid**: 사용자 반례 (`1=다음주, 2=이번주, 3=다음달`에서 1만 움직여야 하는 케이스)로 철회. 사용자 선택(3-pattern)으로 대체.
- **auto-reschedule / auto-complete / confirm dialog**: 과거 window 처리 대안으로 검토했으나 모두 기각:
  - auto-reschedule: #2의 "사용자 의도 존중" 원칙 위배
  - auto-complete: 예방접종처럼 "안 하면 위험한 항목"을 숨김 처리하면 치명적
  - confirm dialog: anchor 정정 1회가 대량 확인창 지옥으로 이어짐

---

### 2.4. 가족 동기화 (#7)

#### 결정

| 논점 | 결정 |
|------|------|
| 동시 편집 충돌 | 🅐 **LWW** (Firestore 기본) + Activity Log로 히스토리 공유 |
| chain 편집 | 🅑 **Firestore Batch/Transaction** (all-or-nothing) |
| 오프라인 reconciliation | LWW 수용 (A의 변경이 B를 덮음 허용) |

#### 데이터 모델

```swift
struct Todo {
    // ... 기존 필드
    var updatedAt: Timestamp
    var updatedBy: String       // memberId
    var completedBy: String?    // 누가 완료했는지
    var completedAt: Timestamp?
    // version 필드는 추가 안 함 (LWW 결정)
}
```

Activity Log 구조:

```
family/{familyId}/activities/{activityId}
  - actorMemberId: String
  - action: enum
      .todoCreated / .todoCompleted / .todoUncompleted / .todoSkipped
    / .todoReschedule / .todoChainShift / .todoPinned
  - targetTodoIds: [String]        // chain 시 여러 개
  - beforeSnapshot: [TodoSnapshot] // action 직전 상태 (§ TodoSnapshot 참조)
  - afterSnapshot: [TodoSnapshot]  // action 직후 상태. .todoCreated는 before=[] afterOnly
  - createdAt: Timestamp
```

TodoSnapshot 스키마 (M4):

```swift
struct TodoSnapshot: Codable {
    // 식별 + UI 피드 표시용
    let todoId: String
    let title: String                 // 피드 메시지에 노출

    // 핵심 state
    let status: Status
    let windowStart: String           // YYYY-MM-DD
    let windowEnd: String
    let precision: Precision
    let shiftIntent: ShiftIntent      // chain/shift 이유 재구성

    // Subject (Member hard delete 후에도 의미 보존)
    let subjectKind: SubjectKind
    let subjectMemberId: String?

    // Guide 컨텍스트
    let guideId: String?
    let guideVersion: Int?
    let subscriptionId: String?

    // 완료 정보 (.todoCompleted / .todoUncompleted 액션 재구성)
    let completedBy: String?
    let completedAt: Timestamp?
}
```

포함·제외 원칙:

- **포함**: 피드 표시, dangling-ref 회피, chain/shift 이유 재구성에 필요한 최소 집합.
- **제외**: `anchorRef`/`anchorOffset`/`scheduleRule` (대부분 변하지 않음, 변경은 `shiftIntent`로 간접 반영), `sortOrder` (Activity 차원에서 노출 대상 아님), `updatedBy`/`updatedAt` (Activity Log 자체의 `actorMemberId`/`createdAt`과 중복).

용량 견적: 1 snapshot ≈ 300~500 bytes. Chain 50 Todo × before/after × 400B ≈ 40KB (Firestore 1MB 한도 대비 충분).

chain 편집 구현:

```swift
func applyChainShift(edits: [TodoEdit], actor: Member) async throws {
    let batch = firestore.batch()
    for edit in edits {
        batch.updateData([...], forDocument: edit.todoRef)
    }
    // 같은 batch에 Activity 1건만 추가 → 알림 1회로 수렴
    batch.setData(activityData, forDocument: activityRef)
    try await batch.commit()
}
```

#### Transaction 시맨틱 (M9)

Chain 편집은 Firestore `runTransaction`으로 구현 — **OCC(optimistic concurrency)** 기반 자동 retry (Firestore 기본 최대 5회):

1. **Retry 트리거**: transaction 내에서 read한 문서가 commit 전에 타인이 수정했으면 commit 실패 → 자동 재시도.
2. **재적용 정책**: retry 시 최신 state를 re-read하고 §2.3의 `shiftChain` 로직을 **그 위에 재적용**. Chain 작성자의 의도(delta)는 항상 보존되며, 그 사이 들어온 solo 편집은 shiftChain switch의 해당 case로 "변형된 채로" 함께 반영됨.
   - 예: B가 mid-transaction에 T2를 `.pinned(5/10)`으로 만든 뒤 A의 `+1주` chain이 retry되면, A는 `.pinned(5/10) + 1주 = .pinned(5/17)`로 재적용.
3. **Retry 5회 초과**: "동기화 실패, 다시 시도해 주세요" 에러 표시 + 변경 전부 롤백 (원자성 유지).
4. **Activity Log 일관성**: Activity 문서는 transaction 내부에서 최종 commit 결과와 함께 atomic 기록됨. Retry 중간 시도는 로그에 **남지 않음** — 한 번의 chain 액션 = 한 개의 Activity 엔트리.

이는 §2.4 초반 LWW 원칙과 정합 — 가족 구성원 간 한쪽 편집이 다른 쪽을 "변형된 형태로 덮을 수 있음"을 chain에도 일관적으로 적용. 재확인 다이얼로그를 도입하지 않은 이유는 동기 대기 UX 저해와 단일 편집 LWW와의 일관성 위배.

Firestore 최종 구조:

```
family/{familyId}/
  ├── todos/{todoId}           # LWW, 최신 상태만
  ├── activities/{activityId}  # append-only
  ├── members/{memberId}
  └── guideSubscriptions/{subscriptionId}   # 2.6 참조
```

필요 인덱스:

- `todos`: `(status, windowEnd)` — Rescheduling 패널용
- `activities`: `(createdAt DESC)` — 피드용

#### 근거

- 가족 멤버 간 동시 편집은 드문 시나리오. Phase 1에서 optimistic concurrency까지 도입하면 과설계.
- Activity Log는 snapshot을 내부에 보유하므로 Todo 문서의 최신 상태와 무관하게 히스토리 보존 가능. dangling reference 문제를 구조적으로 회피.
- chain은 부분 성공 시 각 일정의 간격이 흐트러지고 알림도 과다 발송. 트랜잭션으로 묶어 일관성 + 알림 1회.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 🅑 Optimistic concurrency (version 필드) | 신뢰성↑지만 UX 마찰 큼. Phase 1 수요 대비 과도 |
| 🅒 Field-level merge | 같은 필드 동시 편집은 여전히 LWW, 이득 적음 |
| chain = 개별 update | 부분 실패 시 간격 깨짐 + 알림 과다 |

---

### 2.5. Member 삭제 정책 (나)

#### 결정

| 영역 | 정책 |
|------|------|
| Child 삭제 | Soft delete + cascade soft (Todo `archived`) |
| Parent 본인 탈퇴 | Soft delete |
| Parent 추방 | Soft delete + `removedBy` + Activity Log |
| 마지막 Parent 탈퇴 | 가족 30일 유예 삭제 + **가족 이름 직접 타이핑 확인** |
| Auth 계정 삭제 (onDelete) | 조건부 cascade (마지막 Parent면 가족 30일 유예, 아니면 Member만 soft delete) |
| Archived 보관기간 | 30일 후 hard delete (Cloud Function) |
| 영구 삭제 UX | 전체/복수/Guide 단위 선택 + 규모별 차등 확인 + Undo |
| Archived Todo 보호 | Member archived 동안 개별 영구삭제 불가 (Member 먼저 복구 or 영구삭제) |
| Activity Log | 유지 (snapshot으로 자체 완결) |
| Export | Phase 1 포함, 가족 삭제 전 필수 안내 |

#### 데이터 모델

```swift
struct Family {
    var deletedAt: Timestamp?
    var scheduledHardDeleteAt: Timestamp?  // deletedAt + 30일
}

struct Member {
    var archivedAt: Timestamp?
    var archivedBy: String?
    var deletionReason: DeletionReason?
    var scheduledHardDeleteAt: Timestamp?
}

enum DeletionReason {
    case selfLeft        // 본인 탈퇴
    case removedByOther  // 타인에 의한 추방
    case accountDeleted  // Auth 계정 삭제 (GDPR)
}

enum Status {
    case pending     // 활성 (UI에 표시)
    case done        // 완료 (종료 기록, 불변)
    case skipped     // 건너뜀 (종료 기록, 불변)
    case archived    // 치워둠, 복원 가능 (soft delete). 트리거: 사용자 직접 삭제, Member cascade, Guide 규칙 삭제 등
    case deleted     // 영구삭제 확정 (pre-purge). Cloud Function hard delete 대기
}
```

#### Status 전이 (M3)

```
pending ─┬─(완료)──▶ done     ┐ 종료 기록
         ├─(건너뜀)──▶ skipped ┘ (불변)
         │
         └─(삭제 트리거)──▶ archived ──(영구삭제 확정 or 30일 경과)──▶ deleted ──(Undo 경과)──▶ hard delete
                                 ↑                                          ↑
                           (복원 선택)                                (Undo 토스트 내 취소)
                                 │                                          │
                                 └─── pending/done/skipped ◀────────────────┘
```

**트리거 상세**:

| From | To | 트리거 | 주체 |
|------|-----|--------|------|
| pending | done | 완료 표시 | 사용자 |
| pending | skipped | 건너뜀 표시 | 사용자 |
| done | pending | 완료 취소 (revert, §2.3) | 사용자 |
| pending / done / skipped | archived | 개별 Todo 삭제 | 사용자 |
| pending / done / skipped | archived | Member archive cascade | 시스템 (§2.5) |
| pending | archived | Guide 버전 마이그레이션 규칙 삭제 | 시스템 (§2.1 Client Invariants) |
| archived | pending / done / skipped | 복원 (원 상태 복구) | 사용자 |
| archived | deleted | **영구삭제 확정** (§2.5 영구 삭제 UX) | 사용자 |
| archived | deleted | **Archived 30일 경과 자동 전이** | Cloud Function |
| deleted | archived | Undo 토스트(5-10초) 내 취소 | 사용자 |
| deleted | (문서 완전 삭제) | Undo 기간 경과 후 purge | Cloud Function |

**복원 시 원 상태 판정**: archived 진입 직전 status가 `pending`이면 pending으로, `done`/`skipped`면 해당 상태로 복구. 구체 구현(보조 필드 `previousStatus` vs Activity Log 참조)은 §4.4 코드 정리 범위.

**필드 요건 (Todo에 추가 필요)**:
- `archivedAt: Timestamp?` — archived 진입 시각 (30일 만료 기준)
- `pendingPurgeAt: Timestamp?` — deleted 진입 시각 (Undo window 기준; §2.5에 이미 언급됨)
- `archiveReason` / `deletionReason` 구분: 현 `DeletionReason` enum은 Member용. Todo 용 트리거 구분이 필요하면 별도 enum. (§4.4 코드 정리 범위)

대량 영구 삭제 확인 단계:

| 규모 | 확인 |
|------|------|
| 1~5개 | 확인 다이얼로그 1회 |
| 6~20개 | 확인 + 목록 표시 |
| 20개 초과 or Guide 단위 | 확인 + 3초 대기 타이머 |
| 전체 선택 | "영구삭제" 텍스트 직접 입력 |

영구삭제 직후 5~10초 Undo 토스트 (`pendingPurgeAt` 세팅, 토스트 기간 지나야 실제 delete).

Archived Member 복구 시 관련 archived Todo 처리는 **사용자에게 묻기** (복원 / 영구삭제 / 유지).
이름 충돌은 허용 (archived는 검색 대상 제외).

#### 근거 (특히 Auth onDelete 조건부 cascade)

- 단독 부모 가족에서 Auth 계정 삭제 = 사용자가 "모두 삭제" 의도.
- **다중 부모 가족**에서는 A가 Apple 계정을 iOS 설정에서 직접 삭제했을 때, B가 아무 경고 없이 모든 육아 기록을 잃을 수 있음. 따라서 마지막 Parent가 아니면 해당 Member만 soft delete + 남은 Parent에게 알림.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| Child Hard delete (즉시) | 예방접종·발달 이력은 의료적으로 재현 불가능. 실수 복구 불가 |
| 마지막 Parent 탈퇴 = 차단 | 사용자 자유 제한 + 가족 완전 청산 경로 부재. 30일 유예로 실수/의도 모두 포괄 |
| Auth onDelete = 무조건 "모두 삭제" | 다중 부모 가족에서 남은 부모에게 통보 없이 데이터 소실 |
| Activity Log purge | "누가 언제 뭘 했나" 히스토리 소실 |

#### 버려진 아이디어 / 중간 논의

- **Member hard delete 즉시 옵션**: Phase 2로 미룸 (Phase 1은 soft only).
- **Undo 윈도우 Phase 2 연기**: 결국 Phase 1 포함으로 변경됨.
- 초안의 "🅒 Archive (명시적 보관) — 삭제 개념 회피": soft delete와 UX만 다른 사실상 동일 구조라 통합됨.

---

### 2.6. Guide membership (가)

#### 결정

| 논점 | 결정 |
|------|------|
| Guide 추가 시 Todo 생성 범위 | 🅑 **today 이후만** |
| Guide 제거 시 Todo 처리 | 🅐 pending archive, done/skipped **유지** |
| Guide 버전 업데이트 | 🅑 사용자 알림 + 명시적 승인 (**done/archived 제외**) |
| 나이 기반 자동 편입 | 🅑 **추천 알림** (자동 편입 아님) |
| 최초 Child 등록 UI | 나이대 기반 추천 Guide 사전 선택 + "나중에 추가할 수 있습니다" 안내 |
| `guideVersion` 스냅샷 Todo 필드 추가 | ✅ |

버전 마이그레이션 대상 필터:

```swift
$0.subscriptionId == subscription.subscriptionId
  && $0.status == .pending
  && $0.shiftIntent != .pinned
// 주의: guideId가 아니라 subscriptionId로 필터링 — 같은 Guide에
// 자녀 2명의 별개 subscription이 있을 때 한쪽만 업그레이드 가능해야 함.
```

#### 데이터 모델

**이전 제안**: `Child.subscribedGuides: [ChildGuideSubscription]` (Child에 중첩) → Parent Guide나 가족 공동 Guide를 담을 곳 없음 → **기각**.

**구독 단위 = `(Guide × Member)` 쌍.** 동일 Guide에 아이 두 명을 할당하면 **subscription 2개**가 만들어지고, 10개 Todo 정의의 Guide라면 총 20개의 Todo가 생성된다. 해지·버전 업그레이드·마이그레이션은 모두 **subscription 단위**로 일어난다.

**최종 구조** (2.7과 함께 Family 레벨로 승격):

```
family/{familyId}/guideSubscriptions/{subscriptionId}
  - guideId: String
  - anchorRef: {                 // 스케줄 계산 기준
      ownerMemberId: String      // Phase 1: Child memberId
      kind: AnchorKind           // Phase 1: .birthDate
    }
  - subjectKind: SubjectKind     // UI 라벨용. Phase 1 제약: 항상 .member
                                 // Phase 2: .family(가족 공용 Guide), .undetermined(미정 북마크) 확장 가능
  - subjectMemberId: String?     // subjectKind == .member일 때만 non-nil
                                 // Phase 1: anchorRef.ownerMemberId와 자동 동기 → non-nil
  - guideVersion: Int            // 구독 당시 버전 (스냅샷)
  - subscribedAt: Timestamp
  - unsubscribedAt: Timestamp?   // 해지는 해당 subscription만 archive
  - pendingUpgradeTo: Int?       // 버전 업그레이드도 subscription 단위로 승인
  - subscribedBy: String         // 어느 Parent가 구독했는지
```

구독으로 생성되는 Todo는 `subscriptionId`·`guideId`·`guideVersion`·`anchorRef`를 스냅샷으로 가진다. 마이그레이션·앵커 변경 재계산·해지 시 archive 대상 필터가 모두 subscription 기반으로 정확히 작동한다.

#### 근거

- "추가 시점 이후만 생성"이 가장 단순 + Rescheduling 패널 폭발 방지.
- 자동 마이그레이션은 사용자 모르게 Todo 변경 → 투명성 원칙 위배.
- 나이 기반 자동 편입은 사용자 의도 침범. 추천 알림으로 충분.
- `guideVersion` 스냅샷은 마이그레이션 시 "이 Todo는 어느 버전 규칙으로 만들어졌는가"를 판단하는 유일한 확증.
- `(Guide × Member)` 쌍을 단위로 삼으면, 형제 중 한 명의 Guide만 해지/업그레이드하거나 앵커(생일)를 한쪽만 고쳐도 다른 쪽에 영향이 없다. "한 아이의 가이드 = 한 구독" 직관과도 일치.
- `anchorRef`를 별도 필드로 두면 Phase 2에서 `dueDate` / `schoolEntryDate` / `weddingDate` 등 다른 AnchorKind의 Guide를 추가할 때 스키마 변경 없이 수용된다.
- `subjectKind` + `subjectMemberId` 2필드 구조는 Todo(§2.7)·GuideSubscription·§5 스냅샷에서 동일. Phase 1은 `.member`만 실사용하지만, Phase 2에 "가족 공용 Guide"(.family)나 "미정 북마크"(.undetermined)가 추가되어도 스키마 변경 없이 수용. 초기 단일 필드 + 센티넬 문자열 안은 §3.7에 기각 기록.

---

### 2.7. 다중 멤버 지원 (다)

#### 결정 (Phase 1)

> **전제: 가족을 생성한 사용자와 초대받은 사용자는 모두 관리자.** 가이드 추가/제거/완료 설정을 모두 수행 가능.

이 전제가 `assignee`/`watcher`/`visibleTo` 개념을 모두 불필요하게 만든다:

| 개념 | 처리 |
|------|------|
| `assigneeMemberId` | **제거** — 누구나 완료 가능 |
| `watcherMemberIds` | **제거** — 모두가 관리자이므로 모두 참관 |
| `visibleToMemberIds` | **제거** — 가족 내 모든 Todo가 모든 Parent에게 노출 |
| subject (누구에 대한 일인가) | **유지** — `SubjectKind` + `subjectMemberId` 두 필드로 표현 |

Firestore 쿼리 (subcollection 스키마 기준):

```
Before (가상의 flat 스키마):
  collection("todos").where("assignee", "==", me)
    OR where("watchers", array-contains, me)
    OR where("subject", "==", me)

After (현 subcollection 스키마):
  collection("family/{myFamilyId}/todos")   // 컬렉션 경로 자체가 가족 범위 → 별도 WHERE 불필요
```

현 스키마는 Todo 문서가 이미 `family/{familyId}/` 하위 컬렉션에 배치되므로, 추가 WHERE 절 없이 해당 컬렉션을 읽는 것만으로 "내 가족의 모든 Todo" 조회가 완성된다. 권한 분기는 Firestore Rules의 소속 검증(§4.2)이 담당.

공동 작업 (양쪽 부모가 각자 서명 등) = **Phase 1에서 Todo 2개 생성** (수동 워크어라운드). Phase 2에서 multi-assign 검토.

알림: 모든 Parent에게 발송. mute/개인 설정은 Phase 2.

Child/Extended Member는 관리자 개념 없음 (Auth 계정 없는 "대상자"). 관리자 = `role == .parent`인 Member만.

#### Member 모델 확장 (커스텀 라벨 지원)

Phase 1에서 할아버지·할머니처럼 Parent도 Child도 아닌 가족 라벨이 필요하다는 요구가 있었다. Member의 `role`을 3종 enum으로 확장한다:

```swift
enum MemberRole: String, Codable {
    case parent      // Auth 보유. 관리자.
    case child       // 기본 anchor(birthDate) 보유. Phase 1 가이드의 표준 앵커 소유자.
    case extended    // 커스텀 라벨(할아버지/할머니/반려동물/친구 등). Auth 없음, anchor 선택.
}

struct Member {
    let memberId: String
    let familyId: String
    var name: String                  // 사용자가 붙이는 라벨. 자유 입력.
    var role: MemberRole
    var authUid: String?              // role == .parent만 non-nil
    var anchors: [MemberAnchor]       // role == .child는 birthDate 필수. 그 외는 optional.

    // 삭제/archive (2.5)
    var archivedAt: Timestamp?
    var archivedBy: String?
    var deletionReason: DeletionReason?
    var scheduledHardDeleteAt: Timestamp?
}
```

Extended Member의 삭제/archive 정책은 **Child와 동일**: soft delete + 관련 Todo는 `archived` 상태로 전이, 30일 후 hard delete.

#### Anchor 모델 (AnchorKind / MemberAnchor / AnchorRef)

Phase 1은 `birthDate` 하나만 사용하지만, 출산 예정일 기반 가이드·학령 가이드·결혼 준비 가이드 등 **다른 종류의 앵커를 가진 Guide**가 Phase 2에 추가될 가능성이 있다. 확장 가능한 3-계층 모델을 채택한다:

```swift
enum AnchorKind: String, Codable {
    case birthDate        // Phase 1 유일 실사용
    case dueDate          // Phase 2 예: 출산 예정일 가이드
    case schoolEntryDate  // Phase 2 예: 학령 가이드
    case weddingDate      // Phase 2 예: 결혼 준비 가이드
}

struct MemberAnchor: Codable {       // Member가 소유
    let kind: AnchorKind
    let date: Date
}

struct AnchorRef: Codable {          // GuideSubscription / Todo가 참조
    let ownerMemberId: String
    let kind: AnchorKind
}
```

`Member.anchors: [MemberAnchor]`는 해당 멤버가 "가질 수 있는" 기준일들을 담고, `AnchorRef`는 "누구의 어떤 기준일을 쓸 것인가"의 좌표다. 앵커 날짜가 정정되면 모든 참조 subscription/Todo가 baseline 재계산 대상이 된다 (2.2 규칙: `.pinned` / 종료 상태 제외).

Phase 1 UI는 가이드 추가 시 **아이 선택 = `{ownerMemberId: 선택한 child, kind: .birthDate}` 자동 설정**이므로 사용자는 "앵커"라는 개념을 인지할 필요가 없다. Phase 2에서 Guide가 요구하는 `AnchorKind`가 다양해지면 그 Guide의 선택 UI만 바꾸면 된다.

#### Subject 모델 (SubjectKind + subjectMemberId)

Subject는 **UI 라벨/분류**이며 Anchor와 완전히 분리된다. 세 가지 의미상 구분되는 상태가 있다:

```swift
enum SubjectKind: String, Codable {
    case member          // 특정 Member (Parent/Child/Extended 모두)
    case family          // 가족 전체 (명시적으로 "가족 공통"으로 지정)
    case undetermined    // 미정 (아직 라벨을 정하지 않음)
}

// Todo / GuideSubscription 공통 저장 형태
//   subjectKind: SubjectKind
//   subjectMemberId: String?   // subjectKind == .member일 때만 non-nil
```

`family`와 `undetermined`는 모두 `subjectMemberId == nil`이지만 **의미가 다르다**:
- `.family` = 사용자가 "이건 가족 공통 일정"이라고 적극적으로 선택한 상태.
- `.undetermined` = "누구 일인지 아직 안 정했음." 추후 라벨링 독려 대상.

#### Phase 1 Subject 선택 UI

Todo/Guide 생성 시 subject 선택 패널:

```
[첫째]  [둘째]  [아빠]  [엄마]  [할아버지]*  [할머니]*   ← 가족 멤버 (동적 목록)
[가족 전체]                                            ← SubjectKind.family
[미정]                                                 ← SubjectKind.undetermined
[+ 라벨 추가]                                          ← 새 Extended Member 생성
                                                       (* 는 사용자가 추가한 Extended 예시)
```

`[+ 라벨 추가]`는 이름을 자유 입력받아 `role = .extended`인 Member를 생성하고 그대로 subject로 선택한다. 이후 목록에 계속 노출된다.

Guide 구독의 경우 Phase 1은 앵커 제공자만 Guide를 구독할 수 있다. 즉 `subjectKind = .member` 이면서 `subjectMemberId`는 앵커 소유 멤버(Phase 1: Child)에 자동 매칭된다.

#### Todo 최종 모델

```swift
struct Todo {
    let todoId: String
    let familyId: String

    // Subject (누구에 대한 일인가)
    var subjectKind: SubjectKind
    var subjectMemberId: String?     // subjectKind == .member일 때만 non-nil

    // Guide 구독 연결
    let subscriptionId: String?      // Guide 구독으로 생성된 Todo. 구독 자체는 불변
    let guideId: String?             // Guide 자체는 불변 (버전만 바뀜)
    var guideVersion: Int?           // var: 마이그레이션 승인 시 갱신 (§2.6)
    var sortOrder: Int
    var status: Status               // pending/done/skipped/deleted/archived

    // 스케줄 소스
    var scheduleRule: ScheduleRule?  // var: 버전 마이그레이션 시 in-place 갱신 (§2.2/§2.6)
    var anchorOffset: DateComponents?
    var anchorRef: AnchorRef?        // scheduleRule/anchorOffset이 쓰일 때 필수

    // 편집 의도
    var shiftIntent: ShiftIntent = .none

    // 캐시된 결과
    var windowStart: String
    var windowEnd: String
    var precision: Precision

    // 메타데이터
    var updatedAt: Timestamp
    var updatedBy: String
    var completedBy: String?
    var completedAt: Timestamp?
}
```

`scheduleRule` 적용 조건 = **유효한 `anchorRef`가 있을 때**. (subject가 Child인지는 판정 기준이 아님. 앵커 유무가 본질.) 수동 Todo에 subject만 지정하는 것은 항상 가능 — subject와 스케줄 소스는 독립이다.

#### subject ≠ anchor (별개 개념)

| 개념 | 용도 | 결정 방식 |
|------|------|----------|
| `subjectKind` + `subjectMemberId` | "누구에 대한 일인가" — UI 라벨/분류 | 사용자 직접 선택 |
| `anchorRef` | 스케줄 rule 계산 기준일 좌표 | Guide 구독 시 앵커 소유 Member·AnchorKind로 자동 도출 |

예시:

| Todo | subjectKind | subjectMemberId | anchorRef | 관계 |
|------|-------------|-----------------|-----------|------|
| 첫째 DTaP 1차 | `.member` | child_1 | `{child_1, .birthDate}` | subject와 앵커 소유자가 자연히 일치 |
| 둘째 DTaP 1차 | `.member` | child_2 | `{child_2, .birthDate}` | 같은 Guide를 둘째도 구독 → 별개 subscription |
| parent_A 산후 검진 | `.member` | parent_A | nil | 수동 Todo (rule 없음, `.pinned`만) |
| 출생신고 서류 | `.family` | nil | nil | 가족 공통 라벨 |
| 라벨 미정 Todo | `.undetermined` | nil | nil | 나중에 라벨링 유도 |
| 할아버지 생신 | `.member` | extended_g1 | nil | Extended Member subject. Phase 1은 rule 없음 |

Phase 1 제약: Guide 구독의 `anchorRef.kind == .birthDate` (즉 Child 소유만 실사용). `.dueDate` 등은 스키마만 열어두고 실제 Guide는 Phase 2에 공개. Extended Member의 anchor 활용도 Phase 2.

#### 근거

- "모두 관리자" 전제가 권한 모델 자체를 단순화. 복잡한 쿼리/Rule 분기가 모두 소멸.
- subject는 Todo 분류/필터용 라벨. 권한과 분리되므로 명시적 3-kind enum이 자연스럽다 (`.member / .family / .undetermined`).
- "가족 전체"와 "미정"은 체감 의미가 다르다. 둘 다 `subjectMemberId == nil`로 몰면 나중에 "라벨 붙이도록 유도" 같은 UX를 만들 수 없다 → `SubjectKind`로 분리.
- Member에 `role = .extended`를 도입하면 할아버지·할머니·반려동물·친구 같은 자유 라벨을 "가상 엔티티"가 아닌 **일관된 Member 모델**로 다룰 수 있다. 삭제/archive 정책도 Child와 같은 파이프라인을 재사용.
- `AnchorKind` enum + `MemberAnchor`/`AnchorRef` 3-계층은 Phase 2 Guide 확장에 필요한 최소 구조. 당장 Phase 1에서는 `.birthDate` 하나만 쓰이지만, Phase 2 추가 시 스키마 변경 없음.
- `scheduleRule` 유효 조건을 "subject가 Child"가 아닌 **"유효한 anchorRef가 있음"** 으로 재정의하면 타입 커플링이 사라진다. Extended Member가 앵커를 갖게 되는 Phase 2 시나리오도 자연스럽게 수용.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 🅑 다중 할당 + 개인별 완료 추적 (`assignedMemberIds: [String]` + `completedBy: [String: Timestamp]`) | Phase 1 수요 대비 복잡. Rule/쿼리/UI 전부 영향 |
| 🅒 Primary + Watchers 초안 | "모두 관리자" 전제로 불필요해짐 |
| `visibleToMemberIds` denormalization | "모두 관리자"로 쿼리 단순화되어 불필요 |
| `subjectMemberId: String?` 단일 필드 | "가족 전체"와 "미정"이 같은 nil로 표현되어 의미 충돌 → `SubjectKind` 분리 |
| `subjectMemberId` + "family"/"undetermined" 센티넬 문자열 | 매직 스트링 회피 — 명시적 enum 선호 |
| "가족 전체" 가상 Member 등록 | 실제 사람 아닌 entity를 Member로 다루면 어색 |
| Child `subscribedGuides` 중첩 | Parent/가족 Guide 담을 곳 없음 → Family 레벨로 승격 |
| Anchor = Child.birthDate 직접 참조 (AnchorRef 없음) | Phase 2 Guide가 다른 AnchorKind를 요구하면 스키마 전면 수정 필요 |
| Role enum 없이 `Member.isChild: Bool` | Extended 추가 시 bool 조합이 늘어남. enum이 확장성·명시성 모두 유리 |
| `role = .extended`를 `.other`로 명명 | "other"는 의미 없는 라벨. "extended"는 "확장된 가족 구성원"으로 의도 명시 |

---

## 3. 버려진 아이디어 / 중간 논의 (전체 아카이브)

결정과 분리하여 사고 흐름을 보존한다.

### 3.1. 커스텀 Todo UX 초안 (B + D 조합)

커스텀 Todo 추가 화면의 "Guide 선택 → None일 때만 Member 노출" 솔루션에 대한 에지 케이스 분석에서 시작됨.

- **A. 진입 분기**: +버튼 → 가이드 항목 / 자유 할 일 시트. 탭 1회 추가 부담.
- **B. Member 항상 표시 + Guide 선택 시 잠금**: "이 가이드는 ◯◯의 일정입니다" lock 아이콘. 컨텍스트 가시성 유지.
- **C. Member 우선**: Member → Guide 순. 모든 케이스에 멤버 선택 강제.
- **D. 컨텍스트 prefill**: 필터/카테고리 뷰에서 +면 컨텍스트 prefill.

**B+D 권장** 상태에서 사용자가 **"Guide member = anchor 참조"** 프레이밍을 제공 → 16개 에지 케이스 중 대부분이 새 프레이밍으로 자연 소멸. UI 구현은 보류 (데이터 정책 우선).

### 3.2. Guide member immutable 논의

"Guide member 변경 → 커스텀 Todo 이동"을 원천 차단하려는 시도:

- **옵션 1. 완전 immutable**: 재생성 강제 (데이터 파괴적)
- **옵션 2. 완료 전까지만 변경 가능**: 실수 교정 여지 + 통계 오염 방지
- **옵션 3. 24시간 쿨다운**: "3일 후 깨달음" 케이스 대응 불가
- **옵션 4. 잠금 + 명시적 해제**: UX 깊이로 실수 방지

→ **"Guide member = anchor source"** 프레이밍으로 논의 자체가 재정의됨. 텍스트 오염/통계 왜곡/알림 재등록이 모두 **담당자 필드(assignee) ≠ anchor member** 분리로 자연 소멸. 최종적으로 scheduleRule + subject + anchor 삼분법으로 해결 (2.1, 2.7).

### 3.3. 사용자 의도 분류: 상대 vs 절대

사용자가 Todo를 수동으로 밀었을 때 그 의도가 상대적인가 절대적인가에 대한 논의:

- shiftWithChain → 상대 의도 (체인 동반)
- shiftSolo → 둘 다 가능 (relativeOffset or pinned)

이 구분이 2.3의 3-pattern 프레임워크로 구체화됨.

### 3.4. chain 전파 범위

초기안들:

- 🅐 완전 독립 (뒤 Todo 불변)
- 🅑 자동 chain shift (shiftWithChain 재도입)
- 🅒 하이브리드 (shiftIntent=.none인 것만 자동)

사용자 반례로 🅒 기각 → **3-pattern 다이얼로그로 사용자에게 선택 위임**으로 착지.

### 3.5. chainParent 필드 도입 검토

예방접종 간격 보장을 위해 `chainParent: TodoID?` 명시 참조를 둘지 논의. 참조 무결성 비용 + 유연성 저하로 기각 → `ScheduleRule.minIntervalFromPrevious: DateComponents?` 독립 저장 + 재조정 시점 validation으로 해결.

### 3.6. pinned 구조 선택

- 🅐 `.pinned(start, end, precision)` 원자 튜플
- 🅑 `.pinned(start, end)` + 별도 `Todo.precision`

"precision만 따로 바꾸는" 구체 시나리오 부재로 🅐 확정.

### 3.7. Member 관련 초안 (기각)

- Child `subscribedGuides` 중첩 → Family 레벨 컬렉션으로 승격 (2.6)
- `subjectMemberId` "family"/"undetermined" 센티넬 문자열 → `SubjectKind` enum + nullable `subjectMemberId` 2필드 구조로 변경 (2.7)
- 단일 `subjectMemberId: String?` (nil = 가족 전체) → "가족 전체"와 "미정"이 같은 nil로 표현되어 의미 충돌 → `SubjectKind`로 분리 (2.7)
- "가족 전체" 가상 Member 등록 → 부자연스러워 기각
- `Member.isChild: Bool` 플래그 → Extended 추가 필요로 `MemberRole` 3-enum으로 확장 (2.7)
- Anchor = `Child.birthDate` 직접 런타임 참조 (별도 필드 없음) → Phase 2 다른 AnchorKind 대응 위해 `AnchorKind` + `MemberAnchor` + `AnchorRef` 3-계층으로 재설계 (2.7)
- assignee/watcher/visibleTo → "모두 관리자" 전제로 전체 제거 (2.7)

### 3.8. 과거 window 처리 대안

- 🅑 자동 오늘로 이동 (auto-reschedule) → 사용자 의도 존중 원칙 위배
- 🅒 자동 완료 (`.autoCompleted`) → 의료적으로 위험 (예방접종 놓침을 "완료"로 기록)
- 🅓 확인 다이얼로그 → anchor 정정 1회가 대량 확인창으로 이어짐
- 🅐 **그대로 두고 Rescheduling 패널로 라우팅** (확정, 2.3)

### 3.9. 가족 동시 편집 검토

- 🅑 Optimistic Concurrency (version 필드) → UX 마찰 큼, Phase 1 과설계
- 🅒 Field-level merge → 이득 제한적
- 🅐 LWW + Activity Log (확정, 2.4)

### 3.10. Guide 제거 시 Todo 처리 초안

- 🅐 pending만 archive, done 유지 (확정)
- 🅑 전체 archive (done 포함) → 과한 삭제
- 🅒 각 Todo 개별 처리 → 사용자 부담
- 🅓 확인 다이얼로그 → Phase 2

### 3.11. UI 표시 방안 (전부 보류)

- 3지선다 다이얼로그 vs 2단계 플로우
- Pinned 시각 표시 아이콘
- 재편집 시 초기값 표시 방식
- 프리셋 탭(오늘/내일/이번주 등) 원터치 구현
- 사용자 피드백 UX (silent / toast / summary / diff) — #6 보류

---

## 4. 미결 사항 (다음 세션)

### 4.1. UI 정책 트랙 (#6 및 관련)

- 3-pattern 다이얼로그의 UI 구현 (3지선다 vs 2단계)
- Pinned 시각 표시
- 프리셋 탭 (오늘/내일/이번주/다음주/다음달) 원터치 UX
- 사용자 피드백 UX (silent / toast / summary / diff)
- Rescheduling 패널 레이아웃
- 대량 영구삭제 UI (규모별 확인 단계)
- Export 기능 (PDF/JSON)

### 4.2. Firestore Rules (#15)

데이터 모델 확정 후 별도 세션.

- Parent member의 family 소속 검증
- `family.parents`에 포함된 `request.auth.uid`만 read/write 허용
- Archived Member/Todo의 status 전환 불가
- 소유권 기반 삭제 권한
- **Todo 계약 불변식 enforcement** (§2.1 Client Invariants): `scheduleRule==null && anchorOffset==null`일 때 `shiftIntent.kind == "pinned"` 강제. Phase 2 플랫폼 확장 전 반드시 배포.
- **Shift 연산 필드 제약** (§2.1 Shift 연산자 시맨틱 (2)): `anchorOffset`, `ShiftIntent.relativeOffset`, `ScheduleRule.minIntervalFromPrevious`의 `DateComponents`는 `year`/`month`/`weekOfYear`/`day`만 허용. `hour`/`minute`/`second`/`nanosecond` 포함 시 write 거부.

### 4.3. Phase 2로 미룬 항목

- 진짜 multi-assign (공동 작업 "공동 완료")
- 개인별 알림 설정 (mute)
- `.dueDate` / `.schoolEntryDate` / `.weddingDate` 기반 Guide 공개 (스키마는 Phase 1에 이미 준비됨)
- Extended Member의 anchor 활용 (할아버지 기일 기반 리마인더 등)
- Parent 대상 scheduleRule 허용 (산후 회복 가이드 등)
- "언제부터" 선택식 Guide 추가 (🅒 옵션)

### 4.4. 기타 확인 필요

- Activity Log TTL 정책 (Phase 2)
- Cloud Function: Auth onDelete 트리거 + 30일 후 hard delete purge
- Export 포맷 (PDF / JSON / 양쪽)
- Firestore index 실제 배포 순서
- **코드 정리 (M5 결정)**: `dueAt` 필드 및 관련 로직 제거 — 실제 notification scheduler(HardLegal=windowEnd, Briefing=windowStart, Daily=자체 로직)가 읽지 않는 orphan 필드 확인됨. 대상: `ScheduleResolver`, `ScheduleShiftService`, `TodoRepository`, `FamilyDataStore`, `DateSelection`, `NewEditViewModel`. Firestore `due_at` 필드는 앱 미출시 상태라 데이터 마이그레이션 불필요.
- **코드 정리 (M3 결정)**: Status enum 생명주기 재정렬 (archived = 보관 / deleted = purge 대기). 필요 작업:
  1. 현 `.deleted` 직접 세팅(개별 삭제 시 optimistic UI 포함) → `.archived`로 전환. 대상: `FamilyDataStore`(여러 위치), `TodoRepository`.
  2. `.deleted` 세팅은 "영구삭제 확정 경로" 또는 "Cloud Function의 30일 만료 전이"에서만 일어나도록 재배치.
  3. Todo에 `archivedAt: Timestamp?`, `pendingPurgeAt: Timestamp?` 필드 추가 (§2.5 전이 표의 필드 요건).
  4. 복원 시 원 상태 판정 메커니즘 결정 (`previousStatus` 보조 필드 vs Activity Log 참조).
  5. Cloud Function: (a) `.archived` + `archivedAt + 30일 < now` → `.deleted` 전이, (b) `.deleted` + `pendingPurgeAt + UndoWindow < now` → hard delete.

---

## 5. 한눈에 보는 최종 모델 스냅샷

```swift
// ───── Member / Anchor ────────────────────────────────────────────────
enum MemberRole: String, Codable {
    case parent        // Auth 보유. 관리자.
    case child         // 기본 anchor(birthDate) 보유.
    case extended      // 할아버지/할머니/반려동물 등 자유 라벨.
}

enum AnchorKind: String, Codable {
    case birthDate        // Phase 1 실사용
    case dueDate          // Phase 2 (스키마만 열어둠)
    case schoolEntryDate  // Phase 2
    case weddingDate      // Phase 2
}

struct MemberAnchor: Codable {
    let kind: AnchorKind
    let date: Date
}

struct AnchorRef: Codable {
    let ownerMemberId: String
    let kind: AnchorKind
}

struct Member {
    let memberId: String
    let familyId: String
    var name: String
    var role: MemberRole
    var authUid: String?              // role == .parent만 non-nil
    var anchors: [MemberAnchor]       // role == .child면 .birthDate 필수

    // 삭제/archive (2.5)
    var archivedAt: Timestamp?
    var archivedBy: String?
    var deletionReason: DeletionReason?
    var scheduledHardDeleteAt: Timestamp?
}

enum DeletionReason: String, Codable {
    case selfLeft, removedByOther, accountDeleted
}

// ───── Subject ────────────────────────────────────────────────────────
enum SubjectKind: String, Codable {
    case member          // 특정 Member
    case family          // 가족 전체 (명시적)
    case undetermined    // 미정 (라벨 미지정)
}

// ───── Schedule / Todo ────────────────────────────────────────────────
enum ShiftIntent {
    case none
    case relativeOffset(DateComponents)
    case pinned(start: Date, end: Date, precision: Precision)
}

enum Status: String, Codable {
    case pending, done, skipped, archived, deleted
    // pending = 활성 / done·skipped = 종료 기록(불변) /
    // archived = 치워둠, 복원 가능 / deleted = 영구삭제 확정, Cloud Function purge 대기.
    // 전이 규칙: §2.5 "Status 전이" 참조
}

struct ScheduleRule {
    // ... 기존 필드 (calendar, distance, target, windowDuration)
    let minIntervalFromPrevious: DateComponents?
}

struct Todo {
    let todoId: String
    let familyId: String

    // Subject (누구에 대한 일인가)
    var subjectKind: SubjectKind
    var subjectMemberId: String?      // subjectKind == .member일 때만 non-nil

    // Guide 구독 연결
    let subscriptionId: String?
    let guideId: String?
    var guideVersion: Int?            // 마이그레이션 시 갱신
    var sortOrder: Int
    var status: Status

    // 스케줄 소스
    var scheduleRule: ScheduleRule?   // 마이그레이션 시 in-place 갱신
    var anchorOffset: DateComponents?
    var anchorRef: AnchorRef?         // scheduleRule/anchorOffset 있을 때 필수

    // 편집 의도
    var shiftIntent: ShiftIntent = .none

    // 캐시된 결과
    var windowStart: String
    var windowEnd: String
    var precision: Precision

    // 메타데이터
    var updatedAt: Timestamp
    var updatedBy: String
    var completedBy: String?
    var completedAt: Timestamp?
}

// ───── Family / Subscription ─────────────────────────────────────────
struct Family {
    var deletedAt: Timestamp?
    var scheduledHardDeleteAt: Timestamp?
}

struct GuideSubscription {
    let subscriptionId: String
    let guideId: String
    let anchorRef: AnchorRef          // Phase 1: { child, .birthDate }
    var subjectKind: SubjectKind      // Phase 1: .member
    var subjectMemberId: String?      // Phase 1: anchorRef.ownerMemberId
    var guideVersion: Int             // 버전 업그레이드 승인 시 in-place 갱신
    let subscribedAt: Timestamp
    var unsubscribedAt: Timestamp?
    var pendingUpgradeTo: Int?
    let subscribedBy: String
}
```

Firestore:

```
family/{familyId}/
  ├── todos/{todoId}
  ├── activities/{activityId}
  ├── members/{memberId}          # role = parent / child / extended
  └── guideSubscriptions/{subscriptionId}   # (Guide × Member) 쌍 단위
```

핵심 불변:
- **소스(rule/anchorOffset) + 의도(shiftIntent) = 결과(window)**
- **scheduleRule 유효 조건 = 유효한 anchorRef 보유**
- **subject ⊥ anchor** (별개 개념)
- **구독 단위 = (Guide × Member) 쌍** (N명 = N개 subscription)

---

## 6. 참조

- 논의 원본: 2026-04-19 ~ 2026-04-22 세션 (주요 세션 ID: `5d4db234`). 2.7 다중 멤버 / Anchor / Subject 모델은 2026-04-22 후속 세션에서 확정.
- 관련 문서:
  - [`docs/parentodo-master-document.md`](parentodo-master-document.md)
  - [`docs/software-architecture.md`](software-architecture.md)
  - [`docs/service-overview.md`](service-overview.md)
  - [`docs/known-traps.md`](known-traps.md)
