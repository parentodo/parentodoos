> **문서 분류: 원본 결정 로그 (호환 유지)** — 검증 스크립트와 과거 논의를 위해 루트 경로를 유지한다. 현재 구현 계약은 소스 코드·테스트와 `policies/domain/`의 현재 정책 문서를 우선한다. 일정·이동 규칙의 현재 기준은 [[policies/domain/schedule-shift-rules]]다.

# Parentodo 데이터 모델 의사결정 로그

> 작성일: 2026-04-22
> 범위: 2026-04-19 ~ 2026-04-22 세션 논의 전체
> 용도: 동료 리뷰 / Phase 1 데이터 모델 확정을 위한 합의 기록

---

## 0-bis. 문서 권위 계층 (Authority Hierarchy)

이 문서는 Phase 1 데이터 모델 논의를 기록한 **원본 결정 로그**다. 현재 구현 계약은 소스 코드·테스트와 `policies/domain/`의 현재 정책 문서를 우선한다. 다음 인접 문서는 이 문서의 결정에 따라 **superseded** 됨:

| 인접 문서 | 상태 | 조치 |
|-----------|------|------|
| [`parentodo-master-document.md`](archive/data-model/legacy/parentodo-master-document.md) | SUPERSEDED | 헤더에 배너 (용어·스키마 drift 큼) |
| [`seed-firestore-data-model.yaml`](archive/data-model/legacy/seed-firestore-data-model.yaml) | SUPERSEDED | 헤더에 배너 (구 스키마) |
| [`guide-authoring.md`](policies/domain/guide-authoring.md) | 부분 일치 | Phase 1 구현 시점에 `min_interval_from_previous` 등 신규 필드 반영 |
| `architecture/Todo.md` / `Guide.md` / `FamilyMember.md` | 구현 이후 동기화 | 실제 코드 리라이트 시 함께 업데이트 |

**현재 구현자는 코드·테스트와 `policies/domain/`의 최신 계약을 기준으로 Swift 타입·Firestore Rules·인덱스를 확인한다.** 이 로그의 구 vocabulary는 사용 금지; 대응표 참조(§0-bis 대체된 용어·필드 대응표).

### 대체된 용어·필드 대응표

| 구 vocabulary | 현 vocabulary | 위치 |
|--------------|--------------|------|
| `todoSet` / `set_id` | `GuideSubscription` / `subscription_id` | §2.6 |
| `assignedMemberId` | `subject_member_id` + `subject_kind` | §2.7 |
| `userDeltaDays: Int` | `ShiftIntent.relativeOffset(DateComponents)` | §2.1 |
| `status: open` | `status: pending` | §2.5 |
| `status: deleted` (영구삭제 pre-purge) | `status: archived` (soft delete, 30일 후 자동 hard delete) | §2.5 |
| `followAnchor: Bool` | 제거됨 (`.pinned`로 흡수) | §2.1 |
| `guide_item_id` (레거시 단일 필드) | `source_guide_id` + `source_guide_item_id` (Round 5) | §2.6 |

### Firestore 경로 규약

- 루트 컬렉션: `family/{familyId}/...` **singular** (프로덕션 실제 경로)
- 서브컬렉션: `todos`, `activities`, `members`, `guideSubscriptions`
- `seed-firestore-data-model.yaml`의 `families/` 플러럴은 drift이며 상기 배너로 supersede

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
| **AnchorRef** | 구독·Todo가 참조하는 anchor 좌표 `{owner_member_id, kind}` |
| **Subject** | Todo가 "누구에 대한 일인가" (라벨/분류). Anchor와는 별개 개념 |
| **SubjectKind** | `member / family / undetermined` 3종 enum |
| **GuideSubscription** | `(Guide × Member)` 쌍 단위. 동일 Guide에 N명 아이 선택 = N개 subscription |
| **baseline** | `shift_intent` 적용 *이전*의 window (anchor + rule/anchor_offset 결과) |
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
    case pinned(start: String, end: String, precision: Precision)  // civil date string (YYYY-MM-DD), NOT Date
}

**타입 명시**: `pinned`의 `start`/`end`는 **Swift 런타임 타입도 `String` (civil date "YYYY-MM-DD")**. Date 타입 아님. Firestore 와이어 포맷도 동일 String (§5.1). TZ 이동 시 밀림 방지 (D2).

struct Todo {
    var schedule_rule: ScheduleRule?       // Guide 정의 Todo (Guide 버전 업그레이드 시 in-place 갱신 — §2.6)
    var anchor_offset: DateComponents?     // Guide 내부 커스텀 Todo
    var shift_intent: ShiftIntent = .none  // 사용자 편집 의도
    // (followAnchor 제거 — C)
    // (userDeltaDays 제거 — D)
}

struct ScheduleRule {
    // ... 기존 필드 유지
    let min_interval_from_previous: DateComponents?  // B: 의료 간격 검증용
}
```

Resolve 로직 (Round 5: total function — 크래시 경로 제거):

```swift
func resolveWindow(_ todo: Todo, anchor: Date) -> Window {
    let baseline: Window?
    switch (todo.schedule_rule, todo.anchor_offset) {
    case (let rule?, _):      baseline = resolve(anchor, rule)
    case (nil, let offset?):  baseline = Window(start: anchor + offset, span: defaultSpan)
    case (nil, nil):          baseline = nil  // pinned 필수 (불변식 — 위반 시 아래 폴백)
    }
    switch todo.shift_intent {
    case .none:
        return baseline ?? cachedWindow(todo)
    case .relativeOffset(let Δ):
        return (baseline ?? cachedWindow(todo)).shifted(by: Δ)
    case .pinned(let s, let e, _):
        return Window(s, e)
    }
}

/// 불변식 위반 문서(레거시 데이터, LWW 병합 잔재, 마이그레이션 중간 상태)를 만나도
/// 크래시하지 않고 마지막으로 캐시된 결과를 반환한다. 진입 시 진단 로그 필수.
func cachedWindow(_ todo: Todo) -> Window {
    // window_start / window_end 는 §5 스냅샷의 non-optional 캐시 필드 — 항상 존재
    return Window(todo.window_start, todo.window_end)
}
```

**`occurred_on` 비입력 불변식 (Round 5)**: 실제 수행일 기록 필드 `occurred_on: String?`("YYYY-MM-DD", 기록 전용 — §2.3)은 `resolveWindow`의 입력이 **절대 아니다**. baseline은 언제나 `resolve(anchor, rule)` 또는 `anchor + anchor_offset`만으로 결정되며, 어떤 Todo의 `occurred_on`도 자신 또는 다른 Todo의 baseline·window 계산에 배선하지 않는다(간격 위반 표시는 read-time 파생 배지로만 — §2.3). *근거*: `occurred_on`을 baseline에 배선하면 "이전 Todo의 실제 수행일 → 다음 Todo의 일정"이라는 Todo 간 실행 의존성이 생겨, Appendix A.5가 참조 무결성 비용·유연성 저하로 기각한 chain 의존성(chainParent)이 데이터 흐름 형태로 부활한다.

#### Client Invariants (UI가 반드시 보장)

다음 조합은 절대 저장되지 않도록 UI 레이어가 차단한다:

**스케줄 소스 불변식**:
- `(schedule_rule=nil, anchor_offset=nil, shift_intent=.none)` — 스케줄 소스 없음
- `(schedule_rule=nil, anchor_offset=nil, shift_intent=.relativeOffset)` — baseline 없이 offset 불가
- `(schedule_rule != nil, anchor_ref == nil)` — rule 쓰려면 anchor 참조 필수
- `(anchor_offset != nil, anchor_ref == nil)` — offset 쓰려면 anchor 참조 필수

**Subject 불변식** (§2.7):
- `(subject_kind == .member, subject_member_id == nil)` — member subject는 memberId 필수
- `(subject_kind != .member, subject_member_id != nil)` — family/undetermined는 memberId 금지

달성 방법:

1. **신규 Todo 생성 시**: Guide 구독 / anchor_offset+anchor_ref / `.pinned(date)` 셋 중 하나를 반드시 선택하게 UI가 강제. "날짜 미정" 저장 금지. Subject 선택 시 kind=member면 memberId 자동 매칭, family/undetermined면 memberId 자동 nil.
2. **`shift_intent` 리셋 액션**: `schedule_rule`·`anchor_offset`이 모두 nil인 수동 Todo에 대해서는 노출하지 않음 (리셋할 baseline이 없음). 대신 "날짜 재지정" 액션 제공.
3. **Guide 버전 마이그레이션 시 규칙 삭제**: Todo의 `schedule_rule` 필드를 **v1 스냅샷으로 보존** (nil 전환 아님). Todo는 자기 schedule_rule로 자립적 resolve 가능. v2 업그레이드 승인 다이얼로그(§2.6)에 "삭제된 항목 N개 — 기존 Todo 유지" 고지. 개별 Todo에 "가이드 최신 버전에서 제외" 시각 배지 (§4.1). 유저가 원하면 수동 archive 가능. **system cascade 금지** (archive = 유저 직접 입력 원칙, §2.5).

(Round 5) 이 불변식이 깨져도 `resolveWindow`는 크래시하지 않는다 — 위 total function이 캐시된 `window_start`/`window_end`로 폴백한다. 서버 경계에서는 Firestore Rules가 스케줄 소스 일관성(`schedule_rule == null && anchor_offset == null`이면 `shift_intent.kind == pinned`)을 이미 강제한다([[policies/domain/firestore-data-model-contract]] "Rules가 강제하는 항목" #4 — 종전의 "Phase 2 이중화 필요"는 이미 이행됨). 그럼에도 클라이언트 폴백이 필요한 이유: ① Rules 배포 이전에 쓰인 레거시 문서 잔존 가능, ② 오프라인 낙관적 캐시 — Rules 거부는 재접속 후에야 도착하므로 로컬 캐시에 위반 상태가 일시 존재 가능 (§3.2 Offline Sync Queue, LWW), ③ 마이그레이션 중간 상태 (§2.6 마이그레이션 원자성 — flexible 경로 transaction 실패·재시도 사이). 폴백 경로 진입 시 진단 로그를 남기고, 같은 문서에서 반복 발생하면 데이터 복구 트랙(§4.2)으로 승격한다. UI 레이어 차단(위 달성 방법 1~3)은 그대로 1차 방어선.

#### Shift 연산자 시맨틱
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-002, SR-014, SR-040, SR-041, SR-042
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

Shift 연산(`anchor_offset`, `ShiftIntent.relativeOffset`, `ScheduleRule.min_interval_from_previous`)의 `DateComponents`는 **날짜 단위만** 허용:

- 허용: `year`, `month`, `weekOfYear`, `day`
- 금지: `hour`, `minute`, `second`, `nanosecond`

이유: Phase 1은 day-precision 스케줄링. 시간 이하 단위 허용 시 DST 경계·타임존·윤초 버그가 엔진으로 유입. Validator 단계에서 금지 단위 사용 시 거부 + Firestore Rules 동일 제약 (§4.2).

**(3) Calendar / TimeZone 정책 (Round 5 개정)**

- **Calendar — 파생 접근자로 지명 (Round 5)**: shift 산술·`resolveWindow`가 쓰는 달력은 저장 필드가 아니라 Todo별 파생 접근자로 정한다.

  ```swift
  // shift 산술의 달력 지명 규칙 (파생 접근자, Firestore 저장 안 함)
  func calendar(for todo: Todo) -> Calendar {
      Calendar(identifier: todo.schedule_rule?.calendar ?? .gregorian)
  }
  ```

  - `schedule_rule`이 있는 Todo: **`schedule_rule.calendar`** (Guide 번들이 선언한 연산 축).
  - `schedule_rule == nil`인 Todo (수동 Todo, `anchor_offset`-only): **`.gregorian`** 고정.
  - **device 달력 차단**: `Calendar.current`는 스케줄 산술에 절대 유입 금지. 사용자 device가 이슬람력/불기/일본 연호여도 동일 (의학·공공 기준과 정합, QA 환경과 실사용자 환경 차이 차단). `anchor_offset`/`ShiftIntent.relativeOffset`의 DateComponents에 `calendar`/`timeZone` 내장도 금지 — `DateComponentsWrapper`가 year/month/weekOfYear/day만 허용하므로 와이어 포맷 레벨에서 원천 차단 (§5.1 C2).
- **Phase 1 제약**: Guide 번들 validator가 `schedule_rule.calendar == .gregorian`만 허용 (구현: `TodoCreateMutationValidator` — "Guide Todo schedule calendar must be Gregorian."). 따라서 Phase 1 실동작은 종전 "항상 `.gregorian`"과 동일. 파생 접근자로 적어 두는 이유: Phase 2에서 `.chinese`(추석/설날 — master-document 음력 요구) 등 비그레고리안 Guide 도입 시 validator 허용 목록만 넓히면 되고, 산술 엔진·`ScheduleRule.calendar` 필드·와이어 포맷은 무변경 (§5 Precision 주석의 "음력 n주" Phase 2 후보와 정합).
- 종전 "항상 `.gregorian`" 고정 표현은 Appendix A.14로 이동.
- **TimeZone**: Phase 1은 device TimeZone 사용. 가족 구성원이 다른 TZ에 있는 케이스는 Phase 2에서 `Family.timeZone` 도입 검토.

#### sort_order 시맨틱

**스코프**: 동일 `subscription_id` 내 상대 순서. 구독 간·family 전체 비교에는 사용 안 함. Mixed view(홈/캘린더/Rescheduling)는 window(날짜) 기준으로 별도 정렬.

**값 형식 & 초기화**:

- `Int`, 기본 간격 1000 (Rule들은 1000/2000/3000…).
- Rule 기반 Todo: Guide bundle의 publication array index × 1000 (예: index 0 → 1000).
- 사용자 커스텀 편입 Todo: 인접 이웃의 midpoint (예: 1000과 2000 사이 → 1500).
- Manual Todo (`subscription_id == nil`): sort_order 미사용 (표시는 window/created_at, §4.1).

**변경 가능 여부**:

- Rule 기반 Todo: **immutable**. UI reorder 어포던스 미노출. M2 의료 안전 invariant 자동 보호.
- 사용자 커스텀 Todo: **mutable**. 같은 subscription 내에서 드래그 reorder 자유.

**sort_order ⊥ window (두 축은 독립)**:

sort_order = 표시/sequence 순서. window = scheduleSource로 독립 계산된 실제 일정. 엇갈려도 데이터 유효. 뷰마다 사용 축이 다름 — 구독 상세 리스트는 sort_order, 홈·월간 캘린더·Rescheduling 패널은 chronological, Activity feed는 created_at DESC (§2.4).

**Todo 간 날짜 간격 유지**:

Phase 1은 Todo-to-Todo 직접 앵커 미지원 (`anchor_ref`는 Member+AnchorKind만 참조). 같은 구독의 anchor-relative Todo끼리는 공통 anchor 덕분에 offset 기반으로 간격 자연 유지. 개별 `shift_intent` 이동 시에는 chain shift(§2.3 Option ③)으로 동반 이동해야 간격 보존.

**Guide 버전 업그레이드 시** (§2.6 마이그레이션과 연결):

- Rule 기반 Todo: v2 publication order로 sort_order **재스탬프** (`newIndex × 1000`). 단, 각 Todo가 v2의 어느 규칙에 대응하는지는 array index가 아니라 **`source_guide_item_id` join key 매칭**으로 판정한다 (§2.6 Guide rule join key, Round 5). v2가 규칙을 중간 삽입해도 index 밀림으로 기존 Todo가 엉뚱한 규칙과 매칭되지 않는다.
- 사용자 커스텀 Todo: sort_order **보존**. 재스탬프 후 Rule 순서가 달라져 커스텀이 odd position에 놓일 수 있으나, 사용자가 상황 보고 수동 재배치.

**Gap 소진 (드물게 발생)**:

인접 Todo 사이의 정수 간격이 소진되면(예: 1000과 1001 사이에 새 삽입) silent rebalance 수행 — 해당 subscription 의 모든 Todo sort_order를 1000 간격으로 재할당. 실무에선 같은 위치 100+회 연속 삽입 같은 경우에만.

#### 근거

핵심 불변: **소스(rule/anchor_offset) + 의도(shift_intent) = 결과(window)**. 편집 의도는 soft delete 없이 `.none`으로 리셋 가능 (단, rule/anchor_offset이 있을 때만 — 위 Client Invariants 참조).

- **A. relativeOffset = DateComponents** — 사용자가 "한 달 밀기"를 반복하면 `Int(days)` 기반은 "1/31 + 1month + 1month ≠ 1/31 + 56days" 식으로 누적 드리프트. DateComponents는 Apple Calendar로 자연스러운 월/주 산술 유지.
- **B. min_interval_from_previous 독립 저장** — 예방접종 간격(DTaP 4주, Hep B 4/8주 등) 같은 의료 안전 조건을 명시적으로 rule에 표기. `chainParent` 참조는 도입하지 않음.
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

- **원터치 프리셋 (오늘/내일/이번주/다음주/다음달)**: 탭 시점에 절대 날짜로 resolve하여 `.pinned`로 저장. 데이터 모델에는 프리셋 자체를 저장하지 않음. UI 계층에서 resolve → shift_intent 작성. (UI 결정으로 미뤄짐)

#### Acceptance (§2.1)

- `DateComponents + DateComponents` 연산이 per-field 합산 + 단일 Calendar 적용으로 드리프트 없음 — fixture: Jan 31 + {m:1}+{m:1} = **Mar 31** ✓ (반례: 반복 적용 시 Mar 28)
- Firestore round-trip: `.pinned` / `.relativeOffset` / `.none` 3 case 모두 §5.1 wire format 준수 (snapshot test)
- `encodeIfPresent` 사용 시 nil DateComponents 필드가 JSON key에 존재하지 않음 (snapshot test)
- Client Invariant 6종 (스케줄 소스 4 + Subject 2) 중 하나라도 위반하면 UI 레이어가 저장 차단
- ShiftIntent 허용 필드 검증: `hour`/`minute`/`second`/`nanosecond` 포함 시 UI 차단 + Rules 거부

---

### 2.2. 재계산 대상 범위 [Policy #2]
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-024
#### 결정

**🅒 중간 정책**: anchor 정정/Guide 업데이트로 재계산 시,

> `status ∈ {done, skipped, archived}` 또는 `shift_intent = .pinned`면 건드리지 않는다. 그 외는 baseline 재계산, shift_intent는 유지.

한 줄 규칙: **pinned와 종료 상태는 불변, 나머지는 baseline만 갱신.**

#### 근거

- `.pinned`는 "절대 움직이지 마"라는 사용자 명시 의도. anchor 변경도 무시해야 일관.
- `.relativeOffset`은 "baseline 대비 Δ" 의도. baseline이 바뀌어도 Δ는 유지하고 따라감.
- done/skipped/archived는 과거 기록 → 불변.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 🅐 완전 보수적 (`.pinned`도 offset만 유지) | 실질적으로 🅒와 동일 |
| 🅑 공격적 (shift_intent 리셋하고 재계산) | 사용자가 애써 넣은 `.relativeOffset`/`.pinned` 의도가 사라짐 |

#### Acceptance (§2.2)

- `status ∈ {done, skipped, archived}` Todo는 anchor 변경 **보관 중** 재계산 대상 아님 (노터치)
- `shift_intent == .pinned` Todo는 anchor 변경에도 window 불변
- `shift_intent == .relativeOffset(Δ)` Todo는 anchor 변경 시 baseline 갱신 후 Δ 재적용
- 5 × 3 (Status × ShiftIntent) 매트릭스 통합 테스트 통과

#### Acceptance (M3 — Archived Todo Restore 시 Baseline 재계산)

- **Archived 상태 보관 중**: anchor 변경 → baseline 미갱신 (보기만 가능, 변경 불가)
- **Restore 시** (archived → pending/done/skipped): 현재 anchor 기반으로 **baseline 재계산** (shift_intent는 보존). `archived_at` 필드는 nil로 리셋. *(결정 2026-11-22, Q-07 세부: 다시 계산은 pending으로 돌아가는 복원에서만 한다. done 복원은 window를 그대로 둔다. 다시 계산한 window가 이미 끝났어도 그대로 복원한다. 현재 기준은 [[policies/domain/schedule-shift-rules]] SR-095, 코드 미반영.)*

**구체 시나리오 (Shift Intent 타입별)**:

| Shift Intent | 보관 당시 | Restore 후 |
|-------------|---------|----------|
| `.none` | Baseline: 2020-01-01 | Baseline: 2020-02-01 (anchor 변경에 따라 갱신) |
| `.relativeOffset(+3M)` | Baseline: 2020-01-01 + 3M = 2020-04-01 | Baseline: 2020-02-01 + 3M = 2020-05-01 (Δ는 보존, baseline은 최신 anchor 기반 재계산) |
| `.pinned(2024-06-15)` | 절대 날짜: 2024-06-15 (baseline 무관) | 2024-06-15 (anchor 변경 무관, 절대 날짜 고정) |

**주의: `.relativeOffset` 복원의 동작**:
- Offset 값(+3M)은 **변하지 않음** — 유저 의도 보존
- Baseline은 **현재 anchor 기반 재계산** — 가족 구성원 나이 변화(Child 생일) 같은 시간 경과 반영
- 결과: 예방접종 첫 시간이 미뤄졌다면, "1차 후 3개월" 규칙은 여전히 따름. 다만 첫 시간이 바뀌므로 결과 날짜도 변함.

- **Activity Log**: `.todoRestored` 기록 (baseline 변경 여부는 히스토리에 암묵적)
- **Offline Undo 3-path**: R2-M2 Acceptance 참조 (경로 1/2/3: server성공/hard-delete완료/network error)

#### 재계산 가시화 — Rescheduling 패널 라우팅 (Round 5)

**문제**: §2.2는 anchor 정정/Guide 업데이트 시 무엇을 재계산할지만 정하고, 재계산 결과를 사용자가 어떻게 인지하는지는 정하지 않았다. A.8이 확인 다이얼로그를 기각했으므로(anchor 정정 1회 = 대량 확인창) 재계산은 현재 무통보 silent write다. 아무도 안 보는 배지는 안전장치가 아니다 — 예방접종 window가 조용히 이동하면 부모는 놓친다.

**결정**: anchor 재계산(§2.8.1 Cloud Function `onMemberUpdated` 경로 포함)의 영향 Todo는 **Rescheduling 패널로 라우팅**한다. 2단 구조:

1. **과거로 밀린 Todo** (재계산 후 `window_end < today`): §2.3 기존 쿼리 `status == "pending" && window_end < todayString`가 읽기 시점에 자동 포착. 추가 필드·추가 write 없음.
2. **미래에서 미래로 이동한 Todo**: 재계산 실행 주체인 Cloud Function이 Activity `.memberAnchorRecalculated` **1건**을 기록 — `target_todo_ids`(실제 window가 변경된 Todo만) + `before_snapshot`/`after_snapshot`. Rescheduling 패널의 "최근 자동 변경" 섹션이 이 Activity를 읽어 변경분을 노출하고, 항목 선택 시 §2.3 3-pattern 다이얼로그로 진입해 유지/조정을 선택한다. (섹션 레이아웃·표시 상세는 §4.1 UI 트랙 소관)

**근거**: A.8에서 확인 다이얼로그가 기각됐으므로 라우팅이 유일하게 남은 가시화 경로. Rescheduling 패널은 이미 "사용자 개입이 필요한 Todo의 수집처"(§2.3) — 새 표면 없이 재사용. 재계산이 Cloud Function 단일 지점에서 실행되므로 Activity 1건을 batch에 원자적으로 포함 가능 (`.guideMigrationApplied` + `target_todo_ids` 선례, §2.8.5). 인덱스 추가 불필요: 경로 1은 기존 `(status, window_end)` 복합 인덱스(§5.2), 경로 2는 Activity `created_at DESC` 자동 인덱스.

**대안과 기각 이유**:

| 대안 | 기각 이유 |
|------|---------|
| 확인 다이얼로그 (write 전 승인) | A.8 재확인 — anchor 정정 1회가 대량 확인창으로 이어짐 |
| Todo 문서에 `needs_review` 플래그 저장 | 영향 Todo 수만큼 추가 write + 해제 write 필요. LWW 병합에서 플래그 유실 가능. append-only Activity 1건이 더 저렴하고 유실 없음 |
| silent 유지 + 시각 배지만 | 아무도 안 보는 배지는 안전장치가 아님. 의료 일정의 무통보 이동은 #2 "사용자 의도 존중" 위배 |
| Push 알림 | 알림 정책은 §4.1 소관. 데이터 모델 레벨에서는 라우팅 소스(Activity)만 확정 |

**Acceptance (§2.2 재계산 가시화 — Round 5)**:

- anchor 재계산으로 `window_end < today`가 된 pending Todo가 추가 write 없이 Rescheduling 패널 쿼리에 포착됨
- Cloud Function 재계산 1회 실행 시 `.memberAnchorRecalculated` Activity 정확히 1건 (`target_todo_ids`에는 실제 window가 변경된 Todo만 — `.pinned`·종료 상태는 §2.2 결정대로 미포함)
- window 변화가 없는 재계산은 Activity 미기록 (no-op)
- "최근 자동 변경" 항목 선택 → §2.3 3-pattern 다이얼로그 연결 (레이아웃 상세는 §4.1)

---

### 2.3. 과거 window 처리 + 3-pattern + chain [Policy #4 & #9]
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-050~SR-053, SR-060~SR-066, SR-080
#### 결정

과거로 밀려난 Todo는 **Rescheduling 패널**로 라우팅:

- 쿼리: `status = .pending AND window_end < today`
- 필요 인덱스: `(status ASC, window_end ASC)` on `todos`

모든 재조정/편집은 **3-pattern 다이얼로그**로 분기:

| # | 선택지 | 데이터 결과 |
|---|-------|------------|
| ① | 이것만 밀기, 연동 유지 (soloRelative) | `.relativeOffset(Δ)` — 기존 pinned 버리고 상대로 전환 |
| ② | 이것만 밀고 핀 (soloPinned) | `.pinned(start+Δ, end+Δ, precision)` |
| ③ | 이후 일정도 같이 밀기 (withChain) | 해당 Todo **본인 포함** chain 전체에 아래 `shiftChain` 전파 규칙을 동일 적용 (Round 5 — 본인 intent 규칙 유도, 별도 선택 단계 없음) |

chain 전파 규칙:

```swift
func shiftChain(_ todo: inout Todo, by delta: DateComponents) {
    switch todo.shift_intent {
    case .none:
        todo.shift_intent = .relativeOffset(delta)
    case .relativeOffset(let existing):
        todo.shift_intent = .relativeOffset(existing + delta)
    case .pinned(let s, let e, let p):
        todo.shift_intent = .pinned(s + delta, e + delta, p)
    }
}
```

chain 대상 판정: **`resolvedWindow.start > edited.resolvedWindow.start` (chronologically 이후)**. `sort_order`가 아님.

**정렬 tie-break (후속 결정)**: 동일 `window_start`(같은 기간) 안에서는 `sort_order ASC`로 정렬하고, `sort_order`가 없으면 마지막(`Int.max`)에 둔다. `sort_order`까지 같으면 `todo_id` ASC로 총 순서를 보장한다. `created_at`은 chain 범위 판정의 tiebreak로 사용하지 않는다. 클라이언트 `ScheduleShiftService.windowStartThenSortOrder`와 `commitChainShift` callable이 같은 순서를 사용한다.

#### 패턴 ③ 본인 intent 확정 (Round 5)

**결정**: withChain에서 편집 대상 Todo **본인**의 `shift_intent`는 별도 선택지가 아니라, 위 `shiftChain` 전파 규칙을 본인에게도 동일하게 적용해 **결정론적으로 유도**한다:

- `.none` → `.relativeOffset(Δ)` — 재조정 대상의 지배적 케이스. ①(soloRelative)과 동일 시맨틱
- `.relativeOffset(existing)` → `.relativeOffset(existing + Δ)` — 기존 상대 의도 누적
- `.pinned(s, e, p)` → `.pinned(s+Δ, e+Δ, p)` — 기존 핀 의도 유지, 날짜만 이동

종전 표기 "해당 Todo: ① 또는 ② 중 하나"는 두 번째 선택 단계를 암시하는 미확정 표기였으며(결정이 아니었으므로 Appendix 이동 없이 본 절에서 확정), 구현은 이미 이 규칙을 따른다: `ScheduleShiftService.shiftWithChain`은 본인을 chain 집합에 포함시켜 `shiftChainIntent`를 동일 적용하고, `applyShiftWithChain(todoId:offset:)`에는 intent 파라미터 자체가 없다.

**근거**: chain 이동은 "일정 전체를 함께 민다"는 상대 의도(A.3) — `.none` 본인이 `.relativeOffset(Δ)`을 받는 것은 ① 확정과 동치. 기존 `.pinned` 본인을 무조건 상대로 전환하면 사용자가 명시한 "이 날짜 고정" 의도가 소리 없이 파괴됨 — intent 종류 보존이 사용자 의도 존중 원칙(§2.2)과 일치. 규칙 유도이므로 UI 구성과 무관하게 데이터 결과가 유일하게 결정됨.

**대안과 기각 이유 (Round 5)**:

| 대안 | 기각 이유 |
|------|---------|
| 본인 intent를 무조건 ①(.relativeOffset)로 강제 | 기존 `.pinned` 본인의 고정 의도를 소리 없이 파괴. `shiftChainIntent`의 pinned 보존 구현과 충돌 |
| ③ 선택 후 ①/② 2단계 재선택 다이얼로그 | 재조정 빈도 대비 과도한 마찰. `applyShiftWithChain`에 intent 파라미터가 없어 코드 확장 필요 |
| 2지선다(①/②) × "이후 일정도 같이 밀기" 체크박스 재구성 | ②+체크박스(본인 pinned + chain 전파)는 현 구현이 표현 불가한 새 조합. UI 재구성 문제로 §4.1 위임 |

`min_interval_from_previous` 검증 — **"Previous" 정의** (의료 안전 invariant):

- **범위**: 동일 `subscription_id` 내로 한정. 다른 Guide·다른 자녀 구독·수동 Todo(`subscription_id == nil`)는 제외.
- **후보**: `schedule_rule != nil`인 **Rule 기반 Todo만**. 사용자가 같은 Guide 안에 편입한 커스텀 Todo(`schedule_rule == nil, anchor_offset != nil` 혹은 `.pinned` 기반)는 sequence에 표시되지만 min-interval 계산에서는 **제외**.
  - *이유*: 사용자 커스텀 삽입이 의료 안전 invariant를 의도 없이 풀어버리는 우회로가 되면 안 됨. 예방접종 사이 4주 제약은 Rule 대 Rule 간 관계이며, 사이에 "상담" 같은 커스텀을 끼워도 제약은 여전히 DTaP 1차 ↔ 2차에 적용.
- **상태 필터 (Round 5)**: previous 후보는 `status ∈ {pending, done}`인 Rule 기반 Todo로 한정. **`.skipped` Todo는 previous 후보에서 제외.**
  - *이유*: skipped는 "하지 않았다"는 비발생 선언. 발생하지 않은 사건의 계획상 날짜를 기준으로 "그로부터 N주"를 계산하는 것은 정의 불가 — phantom 날짜 기준 간격 판정은 의료적으로 무의미하고 오판을 유발함. (3자 독립 리뷰 동일 지적 수렴)
  - **탐색 방식**: 커스텀 Todo 제외와 동일 — skipped Todo는 sequence에 표시되지만 min-interval 계산에서 건너뛰고, `sort_order`상 더 앞선 `{pending, done}` Rule 기반 Todo를 previous로 사용.
  - **앞선 후보가 전부 skipped인 경우**: previous가 비므로 검증 결과는 **unknown** (3-state — 아래 "Min-interval 검증 모델 (Round 5)" 참조. read-time 파생 값, Firestore 저장 금지). "첫 Todo"와 구분: 첫 Todo는 제약이 참조할 대상이 저작 시점부터 없는 경우, skipped로 빈 경우는 기준 사건이 있어야 했으나 발생하지 않은 경우 — 둘 다 통과로 간주하지 않음.
  - `.archived`도 후보에서 제외: `pending_purge_at` 경과 시 purge되어 어차피 부재하게 되므로, purge 타이밍에 따라 판정이 흔들리지 않도록 처음부터 제외. 복원 시 `previous_status`로 돌아오면 그 상태 기준으로 재판정.
  - *한계 (기록)*: 중간 도스가 skipped여서 더 앞선 도스가 previous가 되면, 적용되는 `min_interval_from_previous` 값은 원래 직전 도스 기준으로 저작된 값이므로 실제 필요 간격보다 느슨할 수 있음(under-strict). 간격 표시는 참고 정보이며 의료 판단을 대체하지 않음.
- **순서** (M1): Guide의 배포 시점에 정의된 순서 (`sort_order` 기반). **Phase 1에서는 Rule 기반 Todo의 sort_order는 immutable** (read-only, UI에 reorder 어포던스 없음). 사용자 커스텀 편입 Todo만 같은 subscription 내에서 드래그 reorder 가능. 재정렬 후 min_interval 검증은 **최종 sort_order 기반** (마지막 상태 사용, 중간 상태 무관).
  - **정렬 결정성** (Round 5): "previous" 판정의 정렬 키는 `(sort_order ASC, todo_id ASC)` **복합 정렬**로 total order를 보장한다. midpoint 삽입·silent rebalance(Gap 소진)·LWW 병합이 겹치면 동일 `sort_order`가 일시적으로 공존할 수 있는데, 판정이 tie에서 비결정적이면 같은 데이터에서 기기·렌더마다 "previous"가 달라져 min-interval 파생 판정(배지)이 깜빡인다. `todo_id`(Firestore 문서 ID) 사전순 ASC를 최종 tiebreaker로 명시.
  - *Phase 2에서는 옵션*: Rule Todo도 reorder 허용할지, Rules 제약 자동 재평가할지 별도 결정 예정. Phase 1은 "Rule Todo immutable"로 의료 안전 invariant 고정.
- **첫 Todo / predecessor 부재** (Round 5 개정): "검증 자동 통과"가 아니라 검증 결과 **`unknown`** — 아래 "Min-interval 검증 모델 (Round 5)"의 3-state 참조. 대다수 사용자는 접종 시퀀스 **중간에 앱을 설치**하므로(이전 차수는 앱 밖에서 이미 접종) unknown을 통과로 접으면 바로 그 대다수에게 안전 신호가 조용히 꺼진다. 종전 "자동 통과" 결정은 Appendix A.12로 이동.

> 주의: 이 "previous"는 min-interval 전용이며, 위 chain 대상 판정(chronologically 이후)과 **다른 의미**이다. chain은 사용자 편집 전파, min-interval은 Rule 간 의료 안전으로 **판정 기준이 서로 다름**.

**위반 시** (Round 5 개정): write 거부 없음 — 아래 "Min-interval 검증 모델 (Round 5)" 참조. 위반은 read-time 파생 배지로 표시하고 §4.1 affordance(확인 dialog, 피커의 가능한 최소 날짜 제안)로 안내한다. (기존 hard block 결정은 Appendix A.12로 이동)

#### Min-interval 검증 모델 (Round 5)

##### 결정 요약

| 논점 | 결정 |
|------|------|
| `Todo.occurred_on: String?` 신설 | "YYYY-MM-DD" civil date. **실제 접종/수행일 기록 전용** — baseline `resolve(anchor, rule)`에 절대 입력되지 않음 (§2.1 비입력 불변식) |
| 검증 기준값 | `effective_date(t) = t.occurred_on ?? t.window_start` — read-time 파생, Firestore 저장 금지 |
| 검증 술어 | 인접 Rule Todo pair `(P, S)` 위에서 정의되는 read-time 파생 술어 (write-time 트리거 검사 아님) |
| 검증 결과 | 3-state: `satisfied` / `violated` / `unknown` |
| 데이터 계약 enforcement | **0** — Rules·Cloud Functions·클라이언트 어디에서도 min-interval 위반을 이유로 write를 거부하지 않음 (계획/기록 × 간격미달/역전 4칸 전부) |
| 위반 표시 | read-time 파생 배지. 결과를 **Firestore에 저장하지 않음** |
| UI affordance | §4.1 소관 — 위반 예상 시 확인 dialog(기록 역전 포함), 피커 "가능한 최소 날짜" 제안. affordance는 안내이지 차단이 아님 |

##### occurred_on (기록 전용 필드)

- 완료 플로우에서 선택 입력 (기본값 = 오늘). 기록하지 않으면 nil. `completed_at`은 "완료 버튼을 누른 시각"(Timestamp)일 뿐이다 — 부모가 기록을 미루면 실제 수행일은 다른 어떤 필드에서도 복원할 수 없으므로 별도 필드로 기록한다.
- **기록 전용 invariant**: `occurred_on`은 `window_start`/`window_end`/`shift_intent` 어느 것에도 영향을 주지 않는다. 기록 행위가 스케줄을 움직이면 안 된다 (§2.1 비입력 불변식, Appendix A.5 chain 의존성 기각과 정합).

##### effective_date (비교 기준값)

```
effective_date(t) = t.occurred_on ?? t.window_start   // 둘 다 "YYYY-MM-DD" civil date
```

- pending(계획)은 항상 `window_start`, done(기록)은 실제 수행일 입력 시 `occurred_on`. 계획↔계획·계획↔기록·기록↔기록 비교가 모두 동일한 식으로 닫힌다.
- **`completed_at`은 사용하지 않는다**: 완료 입력 시각(Timestamp instant, §5.1) ≠ 실제 수행일이고, Timestamp→로컬 날짜 변환은 TZ 이동 시 하루 밀림(D2 위반). civil date 문자열끼리 비교한다.
- **연산 규약**: civil date 문자열은 zero-padded이므로 선후(역전) 판정은 문자열 비교로 충분. 간격(≥ N주) 계산은 gregorian Calendar 연산 (§2.1 Shift 연산자 시맨틱과 동일 축).
- **파생값이다**: Firestore에 저장하지 않는다 — 파생값을 저장하면 LWW 병합에서 원본(`occurred_on`/`window_start`)과 불일치하는 stale 복사본이 생긴다. read-time 재계산은 항상 원본과 일치.

##### pair 술어 (3-state)

- **정의역**: 위 M1/M2 규칙 그대로 — 동일 `subscription_id`, Rule 기반(`schedule_rule != nil`), `status ∈ {pending, done}`(상태 필터, Round 5), 최종 `(sort_order ASC, todo_id ASC)` 순서에서 인접한 pair `(P, S)` 중 `S.schedule_rule.min_interval_from_previous != nil`인 것만 평가.
- `satisfied` — `effective_date(S) − effective_date(P) ≥ min_interval_from_previous`
- `violated` — 간격 미달 **또는 순서 역전** (`effective_date(S) < effective_date(P)`)
- `unknown` — `effective_date(P)` 산출 불가 (predecessor 부재, 앞선 후보 전부 skipped, purge 등). **통과로 간주하지 않으며** violated로도 오표시하지 않는다 — "간격 확인 불가" 배지로 표시하고 이전 접종 기록 입력을 유도하는 온보딩 훅으로 기능 (§4.1).
- **평가 시점 = read-time**: 어떤 write 경로(본인 shift, predecessor의 solo shift, chain shift, revert, LWW 병합, 오프라인 큐 반영, Guide 업그레이드)로 pair의 어느 쪽이 변하든 다음 read에서 동일 술어가 재평가되어 `S`에 배지가 표시된다 — "트리거를 누가 당겼는가" 개념 자체가 소멸.

##### enforcement = 0 + 배지 저장 금지

- **구현 이행 사항 (기존 게이트 해제)**: 클라이언트 `ScheduleShiftService`의 `ScheduleIntervalValidator.validate` throw 차단 제거 → 배지/affordance용 파생 계산으로 전환. Cloud Functions `commitChainShift`의 `validateMinIntervalChain` 위반 시 `reason: "min_interval"` 거부 제거 — 단 `stale_updated_at` precondition 거부는 유지 (의료 정책 게이트가 아니라 동시성 계약). Firestore Rules는 변경 없음 (원래 min-interval 실제 날짜 비교를 하지 않음 — `firestore-data-model-contract.md`).
- **저장 금지 (명시 조항)**: `has_interval_violation`, `interval_violation`, `violation_state` 류의 파생 판정 필드를 Todo 문서(및 다른 어떤 컬렉션)에도 쓰는 것을 금지한다. §5의 `window_start`/`window_end`는 "캐시된 결과"로 저장되지만 이는 Rescheduling 쿼리·인덱스(`status ASC, window_end ASC`)가 요구하는 **쿼리 필요 예외**다. 간격 위반 여부는 어떤 쿼리/인덱스에도 쓰이지 않으므로 이 전례를 근거로 저장해서는 안 된다.

##### 근거

- **게이트는 위반 상태 생성을 완결하게 막지 못함**: 클라이언트 게이트는 전체 시퀀스 컨텍스트를 갖지만 오프라인 stale 데이터 기준이고, 서버 게이트(`commitChainShift`)는 해당 operation의 chain scope만 검증 — solo shift로 predecessor만 뒤로 밀면 scope에 successor가 없어 위반을 못 본다. 두 부모가 각자 오프라인에서 P·S를 편집해 병합되는 경로도 동일 (§2.4-bis LWW; §3.2 `local_seq_num`+`device_id` FIFO는 **같은 기기 내** 순서만 보장).
- **내구 큐에서 게이트 거부는 정직한 기록 파괴**: shift·status 변경은 `family/{familyId}/operations` 내구 큐로 서버 직렬화된다(§3.2, 계약 문서). 오프라인 접수된 "의사가 실제로 이 날짜에 접종함" 기록이 온라인 복귀 시 거부되면 rejected operation으로 남아 이미 일어난 의료 사실이 유실된다. 게이트가 실제로 막는 유일한 대상은 의사 판단대로 수행하고 정직하게 기록하려는 부모 → 역효과.
- **트리거 검사의 구조적 사각지대**: 종전 M8 모델("영향받은 Todo 본인만 재검증")은 predecessor solo shift 시 successor 위반을 아무도 검사하지 않음 — DTaP 1차를 soloPinned로 2차 뒤로 밀면 순서 역전이 무검증 통과. pair 위 read-time 술어는 트리거 열거 누락이 구조적으로 불가능하고, 병합·scope 밖 편집으로 생긴 위반까지 전부 표시 — 게이트보다 안전 커버리지가 넓다.
- 의료적 판단 기준은 "실제 맞은 날"이지 "버튼을 누른 시각"이 아니다. 발생일 없이 `completed_at`으로 간격을 재면 검증 자체가 허구가 된다.

##### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| write-time hard block 유지 (Round 4까지의 결정) | 병합·scope 밖 경로를 못 막으면서 정직한 기록만 차단 (Appendix A.12) |
| 트리거 확장 (이동 Todo의 successor도 write-time 검사) | 트리거 열거는 언제나 불완전 (revert·LWW 병합·큐 반영·Guide 업그레이드마다 추가 필요). 병합 위반은 여전히 못 잡음 |
| 서버(CF) 게이트를 subscription 전체 scope로 확장 | 기술적으로 가능하나 오프라인 큐 거부 = 이미 일어난 의료 사실의 기록 유실. 차단해도 현실은 바뀌지 않음 |
| `completed_at`을 발생일로 재사용 | 버튼 시각 ≠ 실제 수행일. 늦게 기록하면 틀린 날짜로 검증 + TZ 하루 밀림(D2 위반) |
| `occurred_on`을 baseline에 입력해 후속 window 재계산 | "소스 + 의도 = 결과" 불변 파괴(§2.1). A.5 기각 chain 의존성 부활. 기록이 스케줄을 움직이면 정직한 기록 회피 유발 |
| 위반 결과/`effective_date`를 Firestore 필드로 저장 | pair 반대쪽 변경·오프라인 병합 시 stale 값이 LWW로 굳음. read-time 계산은 이웃 비교 1회로 비용 무시 가능 |
| minInterval 위반 = 일회성 warning | 일회성 경고는 휘발됨 — 위반이 해소될 때까지 지속 표시되는 배지로 대체 |

##### Acceptance (Round 5)

- `Todo.occurred_on` 인코드/디코드: "YYYY-MM-DD" 문자열, nil이면 null 저장 또는 key 생략 모두 허용 (§5.1)
- `occurred_on` 유무·값과 무관하게 `resolve(anchor, rule)` 결과가 동일 (기록 전용 invariant 스냅샷 테스트)
- `effective_date` 파생 유닛 테스트: occurred_on 최우선 / 부재 시 window_start
- pair 술어: P만 solo shift로 이동해도 다음 read에서 S에 `violated` 배지 — DTaP 1차를 2차 뒤로 미는 순서 역전 시나리오가 read에서 감지됨
- 위반이어도 write 성공 (계획/기록 × 간격미달/역전 4칸 전부): 커밋 성공 + read-time 배지. 배지 상태는 Firestore에 저장되지 않으며 위반 해소(previous 이동) 후 별도 쓰기 없이 소멸
- predecessor `effective_date` 부재 시 술어 = `unknown` (satisfied/violated 어느 쪽으로도 오판 없음)
- `commitChainShift`는 `stale_updated_at` precondition 충돌만 거부하고 `min_interval` 사유 거부를 반환하지 않음

#### Chain shift 중 done Todo 처리 (M8)

Chain 전파 경로에 `.done` 상태 Todo가 끼어있는 경우:

1. **전파 계속**: done Todo는 건너뛰고 **chronologically 이후인 다음 pending Todo**까지 전파 계속 (§2.2 immutable 원칙 유지).
   - 주의: 이는 line 349의 "chain 대상 판정 = window 기준"을 따름. `sort_order` 순서와 다를 수 있음 (사용자가 2→1→3 순서로 배치한 경우 등). 따라서 done Todo를 "sort_order 기반"으로 건너뛰는 게 아니라, **chronologically 이후인 pending**을 찾아 계속 전파.
2. **"Previous" 후보 포함 (Round 5 개정)**: M2 상태 필터 적용 — Done Todo는 후속 pending의 "previous" 후보 (완료 = 실제 발생한 사건). **Skipped Todo는 후보에서 제외** (비발생 사건 기준 간격은 정의 불가 — M2 상태 필터 참조). 종전 초안의 "status 구분 없음"은 Appendix A.12로 이동.
3. **Min-interval 검증 활성 범위**: Shift로 영향받은 Todo 중 **pending 상태인 것만** 자신의 `min_interval_from_previous` 재검증. Done Todo 본인의 min-interval은 **retroactive 재검증하지 않음** (완료된 과거 사실은 재확인 의미 없음).
4. **위반 시 처리** (Round 5 개정):
   - Pending Todo의 본인 제약 위반이면 → **저장 허용 + "간격 위반" read-time 파생 배지** + §4.1 affordance(확인 dialog, 가능한 최대 shift 범위 제안). write 거부 없음 (기존 hard block은 Appendix A.12).
   - Done Todo의 retroactive 제약만 관련되는 경우 → **허용, 배지 없음** (예: pending A가 done B 뒤로 이동하는 경우, B 관점의 min-interval은 재검증 안 함).

> **(Round 5 대체)** 위 항목 3~4의 "영향받은 Todo 본인만 재검증 + hard block" 트리거 모델은 pair 기반 read-time 파생 술어로 대체되었다 (§2.3 "Min-interval 검증 모델 (Round 5)"). shift 커밋은 차단되지 않으며, 어떤 write 경로로 pair의 어느 쪽이 변하든 다음 read에서 술어가 재평가되어 배지로 드러난다. 원래 모델은 Appendix A.12 참조.

#### Done → Pending revert 처리 (M8 보강)

사용자가 완료 표시를 취소하는 경우:

- **필드 정리**: `status: .done → .pending`, `completed_by: nil`, `completed_at: nil`, `occurred_on: nil` (Round 5).
  - *`occurred_on`도 함께 지우는 이유* (Round 5): `occurred_on`(실제 수행일, "YYYY-MM-DD" — §2.3 "Min-interval 검증 모델 (Round 5)"로 신설된 기록 전용 필드, baseline 계산에 미입력)을 남겨두면 revert 후 문서가 "아직 안 했다"(`status == .pending`)와 "그날 했다"(`occurred_on != nil`)를 동시에 주장하는 모순 상태가 됨. Revert는 "완료했다는 사실 자체"의 취소이므로 완료 부속 기록 3종(`completed_by`/`completed_at`/`occurred_on`)을 한 세트로 정리한다. 이후 다시 완료하면 그 시점에 새로 입력.
  - *병합 경로 주의* (Round 5): write 게이트가 없으므로(enforcement = 0) 두 부모의 오프라인 편집이 LWW로 병합되면 `status == .pending && occurred_on != nil` 상태가 일시적으로 생길 수 있음. 이 상태는 **거부하지 않고** read-time에서 처리한다 — `status != .done`이면 `occurred_on`을 무시(UI 미표시, min-interval 파생 배지 계산에도 미입력). 다음 정상 write(완료 또는 revert)가 자연 치유.
- **window/shift_intent 보존**: 현재 window, shift_intent, sort_order 등 다른 상태는 **그대로 유지**. Revert는 "완료 취소"이지 "재스케줄"이 아님. *(결정 2026-11-22로 바뀌었다: 되돌린 Todo는 anchor가 바뀌었으면 현재 anchor와 사용자 offset으로 다시 계산하고(SR-098), done이던 동안 놓친 연쇄 이동을 받는다(SR-106). 현재 기준은 [[policies/domain/schedule-shift-rules]], 코드 미반영.)*
- **Min-interval 재검증 + 위반 처리** (하이브리드 B+C):
  - Revert 후 본인(B)의 min-interval이 위반 상태이면(예: done인 동안 이전 Todo가 shift되어 B가 뒤로 밀린 A와 충돌) → **확인 dialog**: "[A]가 [B]보다 뒤에 있어 N주 간격 제약 위반 — 계속하시겠어요?" *(결정 2026-11-22, Q-12 문구: dialog는 "B는 A보다 최소 N 뒤여야 한다", 배지 이름은 "Interval conflict"로 바뀌었다. 현재 기준은 [[policies/domain/schedule-shift-rules]] SR-097, 코드 미반영.)*
  - **확인 dialog + 배지를 사용하는 이유** (Round 5 — chain shift와 동일한 enforcement 모델로 통일):
    - Chain shift: 유저가 **의도적으로** todo를 밀고 있음 → 확인 dialog로 위반을 명시적으로 인지시키되 write는 거부하지 않음 (§2.3 "Min-interval 검증 모델 (Round 5)")
    - Revert: 유저가 **완료 취소**를 하고 있음 (위치 이동 아님) → 위반은 과거 shift의 **부수 효과**. Revert 자체는 합리적 (완료 취소는 문제없음). 유저가 인식하도록 배지로 표시하고 나중에 A/B를 조정하도록 유도.
    - (Round 4까지는 chain shift = hard block, revert = dialog의 이원 정책이었음 — Appendix A.12)
  - 사용자가 확인 → revert 완료. 단 B를 **"간격 위반" UI 배지로 표시**해 사용자가 A 또는 B를 조정해 해소하도록 유도.
  - 사용자가 취소 → revert 철회.
- **Activity Log**: `.todoUncompleted` action으로 기록 (§2.4 action enum).

#### 근거

- 재조정은 "지금 이 시점에 하겠다"는 사용자 의식적 결정 → `.pinned`가 정확한 의도 모델링.
- pinned 데이터는 *실제 날짜*를 고정. "다음주" 라벨은 `(today, window_start)` 계산식 → 시간 흐르면 자연히 "이번주"로 전환됨 (UI 레이어).
- chain 대상을 `sort_order` 대신 *chronologically 이후*로 둔 이유: 사용자가 2→1→3 순서로 Todo를 배치할 경우에도 의도에 맞게 동작.
- 의료 간격 위반은 read-time 파생 배지 + §4.1 affordance로 표시 (Round 5). write 게이트는 병합·scope 밖 편집으로 생기는 위반을 완결하게 못 막고 실제로 차단되는 것은 정직한 기록뿐이므로, 지속 표시되는 배지가 더 넓은 안전 커버리지를 제공함 (§2.3 "Min-interval 검증 모델 (Round 5)", 기존 결정은 Appendix A.12).

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 프리셋 탭을 `.relativeOffset`로 저장 | 이미 과거가 된 baseline 기준으로 +N일을 저장하는 것은 의미 불명확. `.pinned`가 명확 |
| chain 자동 전파 (🅒 하이브리드 초안) | 사용자 반례: Guide에 Todo 3개가 있고 `2=이번주, 1=재조정중, 3=다음달`인 상태에서 1을 다음주로 바꾸면 3까지 자동으로 미는 건 의도와 다름. 따라서 **3-pattern 다이얼로그**로 사용자에게 선택 위임 |
| chain 대상 = `sort_order > edited.sort_order` | 위 반례에서 sort_order 순서와 chronological 순서가 달라 오동작 |
| minInterval 위반 = warning만 (일회성 경고 후 방치) | 일회성 경고는 휘발됨. Round 5에서 **지속 표시되는 read-time 파생 배지 + 확인 dialog**로 대체 — write는 허용하되 위반이 해소될 때까지 계속 표시 (§2.3 "Min-interval 검증 모델 (Round 5)") |

#### 버려진 아이디어 / 중간 논의

- **🅐 완전 독립 (Todo만 움직이고 뒤 Todo 그대로)**: 의료 간격(min_interval_from_previous) 위반 위험 지적으로 보강됨.
- **🅒 자동 cascade hybrid**: 사용자 반례 (`1=다음주, 2=이번주, 3=다음달`에서 1만 움직여야 하는 케이스)로 철회. 사용자 선택(3-pattern)으로 대체.
- **auto-reschedule / auto-complete / confirm dialog**: 과거 window 처리 대안으로 검토했으나 모두 기각:
  - auto-reschedule: #2의 "사용자 의도 존중" 원칙 위배
  - auto-complete: 예방접종처럼 "안 하면 위험한 항목"을 숨김 처리하면 치명적
  - confirm dialog: anchor 정정 1회가 대량 확인창 지옥으로 이어짐

#### Acceptance (§2.3)

- Rescheduling 쿼리 `where status == "pending" && window_end < todayString` 이 string 비교로 동작 (`today = Date().civilDateString`)
- 3-pattern 다이얼로그 각 옵션(①soloRelative, ②soloPinned, ③withChain)이 shift_intent 상태를 올바르게 전이
- (Round 5) ③withChain에서 본인 Todo의 shift_intent가 chain 규칙으로 유도됨: `.none → .relativeOffset(Δ)`, `.relativeOffset(existing) → .relativeOffset(existing+Δ)`, `.pinned(s,e,p) → .pinned(s+Δ,e+Δ,p)` — 본인만의 별도 intent 선택 단계 없음 (`ScheduleShiftService.shiftWithChain`이 본인 포함 동일 규칙 적용)
- chain 대상 판정 = `window_start > edited.window_start` (cached string 비교). 동일 window_start 타이 시 sort_order ASC, sort_order까지 동일하면 `todo_id` ASC tiebreaker (Round 5: 복합 정렬로 결정성 보장 — 클라이언트와 `commitChainShift` callable이 동일 순서 사용)
- (Round 5) `min_interval_from_previous` 위반 시에도 write 성공 (클라이언트/CF/Rules 어디서도 거부 없음, 계획/기록 × 간격미달/역전 4칸 전부) + read-time pair 술어가 `violated` 배지 표시 + §4.1 affordance가 가능한 최소 날짜 제안 — P만 solo shift로 이동해도 다음 read에서 S에 배지 (§2.3 "Min-interval 검증 모델")
- (Round 5) 배지 3-state `satisfied`/`violated`/`unknown` — read-time 파생, Firestore 문서에 `has_interval_violation` 등 파생 판정 필드가 존재하지 않음. 위반 해소(previous Todo 이동) 후 별도 쓰기 없이 배지가 사라짐
- (Round 5) min-interval "previous" 후보 = 동일 subscription 내 `status ∈ {pending, done}` Rule 기반 Todo만. `.skipped`/`.archived`는 제외하고 `(sort_order, todo_id)`상 더 앞선 후보로 탐색 계속. 전부 제외되어 previous가 비면 검증 결과 `unknown` (통과로 간주하지 않음)
- (Round 5) `commitChainShift`는 `stale_updated_at` precondition 충돌만 거부하고 `min_interval` 사유 거부를 반환하지 않음
- Chain 경로에 `.done` Todo 존재 시 건너뛰고 다음 pending에 전파 계속 (§2.3 M8)
- done → pending revert 시 본인 min-interval 위반이면 확인 다이얼로그 + "간격 위반" 배지, 사용자 취소 시 revert 철회
- (Round 5) done → pending revert 시 `completed_by`/`completed_at`과 함께 `occurred_on`도 nil로 정리 — revert 직후 문서에 `status == "pending" && occurred_on != nil` 모순이 남지 않음
- (Round 5) LWW 병합으로 생긴 `status != "done" && occurred_on != nil` 문서는 write 거부 없이 read-time에서 `occurred_on` 무시 (UI 미표시 + 파생 배지 계산 미입력)

#### Acceptance (M1 — "Previous" 정의 안정화)

- **Rule 기반 Todo의 sort_order immutable**: Phase 1에서는 UI에 reorder 어포던스 없음 (read-only)
- **커스텀 Todo의 sort_order mutable**: 같은 subscription 내 드래그 reorder 가능
- **min_interval 검증 시점**: sort_order 최종 상태 기반 (마지막 sort_order로 판정, 중간 변화 무관)
- **재정렬 후 min_interval**: 새로운 sort_order에서 "previous" 후보를 다시 판정하여 검증 재수행
- **"previous" 판정 결정성** (Round 5): 정렬 키 = `(sort_order ASC, todo_id ASC)` 복합 정렬. 동일 sort_order tie에서도 같은 입력이면 항상 같은 "previous"가 나와야 함 (파생 배지 깜빡임 방지)
- **Phase 2 defer**: Rule Todo reorder 허용 여부 / 자동 min_interval 재평가 여부는 향후 결정 명시

---

### 2.4. 가족 동기화 [Policy #7]

#### 결정

| 논점 | 결정 |
|------|------|
| 동시 편집 충돌 | 🅐 **LWW** (Firestore 기본) + Activity Log로 히스토리 공유 |
| chain 편집 | 🅑 **(Round 5)** `commitChainShift` Cloud Functions callable 내부의 **서버 측 `runTransaction`** (all-or-nothing). 구 "Batch/Transaction" 병기는 해소 → §2.7-bis M9, Appendix A.13 |
| 오프라인 reconciliation | LWW 수용 (A의 변경이 B를 덮음 허용) |

#### 데이터 모델

```swift
struct Todo {
    // ... 기존 필드
    var updated_at: Timestamp
    var updated_by: String       // memberId
    var completed_by: String?    // 누가 완료했는지
    var completed_at: Timestamp?
    // version 필드는 추가 안 함 (LWW 결정)
}
```

**Activity Log와 Transaction 시맨틱의 자세한 정의, 불변식, JSON 예시는 §2.7-bis (Policy #5) 참조.**

---

### 2.4-bis. LWW Conflict Resolution + Confirmation Dialog (Phase 1 CRITICAL Gap E7)

#### 결정 (Gap E7 해결)

LWW (Last-Write-Wins)로 동시 충돌을 결정론적으로 해결하되, **사용자에게 충돌 상황을 알리고 Confirmation Dialog를 통해 즉시 결정 수집**.

| 논점 | 결정 |
|------|------|
| 충돌 감지 | 서버에서 timestamp 기반 LWW 판정 (§2.4 기존) |
| 충돌 시 사용자 알림 | ✅ 필수: "다른 디바이스 편집이 우선됨" + 사용자 선택 다이얼로그 |
| 사용자 결정 수집 | ✅ Confirmation Dialog: [내 버전 복구] 또는 [다른 디바이스 버전 유지] |
| Activity Log | ✅ 새 필드 추가: `conflict_resolved_by`, `conflict_resolution_choice` |

#### 데이터 모델 확장

```swift
struct Todo {
    // ... 기존 필드
    // NEW for E7:
    var conflict_marker: ConflictMarker?     // 임시 UI 힌트 (Firestore 저장 안 함)
}

enum ConflictMarker {
    case lwwConflict(loserValue: String, winnerValue: String, loserUpdatedAt: Timestamp, winnerUpdatedAt: Timestamp)
}

struct Activity {
    // ... 기존 필드
    // NEW for E7:
    var conflict_resolved_by: String?        // "lww-device-{device_id}" — 충돌 승자 device
    var conflict_resolution_choice: String?  // "restore_loser" 또는 "keep_winner" — 사용자의 최종 선택
    var before_snapshot: [TodoSnapshot]      // 패배 버전 (loser)
    var after_snapshot: [TodoSnapshot]       // 충돌 시점의 승리 버전
}
```

#### Policy Rules (§2.4-bis)

1. **충돌 감지 & 기록** (Server):
   - 두 디바이스가 동시(또는 거의 동시)에 같은 Todo를 편집 → LWW로 `updated_at` 큰 쪽 승리
   - Activity Log에 `.lwwConflictDetected` 기록: `before_snapshot=[loser]`, `after_snapshot=[winner]`, `conflict_resolved_by="lww-device-{device_id}"`
   - Sync 응답에 conflict marker 포함 (winner 값 및 loser 값 모두 전달)

2. **Confirmation Dialog** (Client):
   - Sync 응답에서 conflict marker 수신 → 즉시 다이얼로그 표시 (시간 제한 없음)
   - 다이얼로그 UI: "다른 디바이스 편집이 우선되었습니다. 내 버전을 복구하시겠어요?"
   - 두 가지 선택지:
     - **[내 버전 복구]** → `updated_at = now` 설정 후 재 sync (Device A의 값이 새 winner) → Activity에 `conflict_resolution_choice = "restore_loser"` 기록
     - **[다른 디바이스 버전 유지]** → 아무 조치 없음, 현재 상태 유지 → Activity에 `conflict_resolution_choice = "keep_winner"` 기록
   - 다이얼로그를 닫거나 navigate하면 자동으로 "keep_winner" 선택으로 처리

3. **Temporal Correctness**:
   - LWW는 서버 timestamp 기반 → client 클록 스큐 영향 없음 (§2.4 ServerTimestamp)
   - 사용자가 [내 버전 복구] 선택 후 재 sync: 새 `updated_at > winner의 updated_at` → 결정론적 재승리
   - Activity Log: 양쪽 선택 모두 기록 (감시/audit trail 목적)

#### Acceptance (§2.4-bis — E7 Gap 해결)

- Device A `.done` 편집, Device B 동시 reschedule → LWW 승자 Activity Log에 `conflict_resolved_by` 기록 ✅
- Device A가 Sync 응답에서 conflict marker 수신 → 2초 내 다이얼로그 표시 ✅
- 사용자 [내 버전 복구] 클릭 → Device A 값이 새 winner, Activity `conflict_resolution_choice = "restore_loser"` 기록 ✅
- 사용자 [다른 디바이스 버전 유지] 클릭 → 현재 상태 유지, Activity `conflict_resolution_choice = "keep_winner"` 기록 ✅
- 다이얼로그 닫기 (진출) → 자동으로 `conflict_resolution_choice = "keep_winner"` 처리 ✅
- Snapshot test: `conflict_resolved_by` + `conflict_resolution_choice` 필드 값 확인 ✅
- Integration test: E7-001 2-device conflict + Confirmation Dialog (Step 6) ✅

---

### 2.5. Member 삭제 정책 [Policy #3 & #6]

#### 결정

| 영역 | 정책 |
|------|------|
| Child 삭제 | Soft delete + cascade soft (Todo `archived`) |
| Parent 본인 탈퇴 | Soft delete |
| Parent 추방 | Soft delete + `removedBy` + Activity Log |
| 마지막 Parent 탈퇴 | 가족 30일 유예 삭제 + **가족 이름 직접 타이핑 확인** |
| Auth 계정 삭제 (onDelete) | 조건부 cascade (마지막 Parent면 가족 30일 유예, 아니면 Member만 soft delete) |
| **Subscription 생명주기** | **Soft delete (archived) → subscription 유지; Hard delete → subscription soft delete** |
| Archived 보관기간 | 30일 후 hard delete (Cloud Function) |
| 영구 삭제 UX | 전체/복수/Guide 단위 선택 + 규모별 차등 확인 + Undo |
| Archived Todo 보호 | Member archived 동안 개별 영구삭제 불가 (Member 먼저 복구 or 영구삭제) |
| Activity Log | 유지 (snapshot으로 자체 완결) |
| Export | Phase 1 포함, 가족 삭제 전 필수 안내 |

> **Parent subject Todo cascade 명시 (Round 5)**: Parent도 Member이므로 `subject_kind == .member && subject_member_id == 해당 Parent`인 Todo(예: 산모 산후검진)는 Child/Extended와 동일한 role 무관 일반 Member 경로를 탄다.
> - **Soft delete (본인 탈퇴·추방)**: §X1 다이얼로그 cascade 경로 동일 적용 — "이 멤버의 Todo N개도 같이 archive 할까요?" 1회 승인으로 batch archive. "멤버만" 선택 시 Todo는 orphan subject로 유지 (§2.5 Acceptance "Member cascade 정책"과 동일).
> - **Auth 계정 삭제 (Case B)**: 기존 명시대로 "해당 Member의 Todo들 batch archive (Member archive 경로 적용)".
> - **Hard delete (30일 만료)**: Member Hard Delete cascade의 `subject_member_id == member.id` 필터는 role 무관 — Parent subject Todo도 동일하게 hard delete.
>
> 위 표의 "Parent 본인 탈퇴 | Soft delete" 행이 Child 행과 달리 cascade를 언급하지 않아 미정의로 읽히던 것을 해소하는 명시이며, 기존 결정을 뒤집는 것이 아니라 일반 Member 경로의 적용을 확인한 것이다.

#### 데이터 모델

```swift
struct Family {
    var deleted_at: Timestamp?
    var scheduled_hard_delete_at: Timestamp?  // deleted_at + 30일
}

struct Member {
    var archived_at: Timestamp?
    var archived_by: String?
    var deletion_reason: DeletionReason?
    var scheduled_hard_delete_at: Timestamp?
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
    case archived    // 치워둠 (soft delete, 30일 후 자동 완전 삭제)
}
```

> **Round 2 변경**: 기존 5-state (`…archived, deleted`)에서 **`deleted` 제거**. Status는 4개로 축소. `archived` 상태는 30일 자동 hard delete 대기 (10초 undo 미제공, confirmation dialog로 1회 확인). `deleted` 참조 코드는 §4.4에서 일괄 정리.

#### Archive 제약 (Round 2 추가) — "유저 의도" 원칙

**원칙**: Archive는 **유저가 아카이브 의도를 직접 표명한 경우에만 일어난다.** System이 유저 인식 없이 자동 cascade하는 것은 금지.

**세 가지 아카이브 경로**:

| 경로 | 트리거 | 유저 의도 | Cascade 여부 | 예시 |
|------|--------|---------|------------|------|
| **경로 A: 직접 아카이브** | 유저가 Todo 개별 체크 → "보관" 클릭 | "이 할 일을 보관하겠다" (명시) | 없음 | Todo 1개 보관 |
| **경로 B: Member 아카이브 + 다이얼로그** | 유저가 Member archive 시도 → 다이얼로그 "이 멤버의 Todo N개도 같이?" | "이 멤버를 아카이브하겠다. 그 멤버의 일정들도." (명시) | **있음** — 다이얼로그로 명시적 동의 | Member 삭제 시 관련 Todo들 함께 보관 |
| **경로 C: 구독 종료 + 자동 정리** | 유저가 Guide unsubscribe 클릭 | "이 가이드를 그만 사용하겠다" (구독 해제로 명시, pending은 자동 정리) | **있음** — 구독 종료의 자연스러운 결과 | 아기 예방접종 가이드 해지 → pending 일정들은 자동 보관 |

**금지되는 cascade**: 유저 모르게 system이 자동으로 archive하는 경로.
- ❌ 규칙 삭제 시 자동 archive (X2 — 스냅샷 보존으로 대체)
- ❌ Guide 버전 업그레이드 시 이전 버전 규칙 기반 Todo 자동 archive

**해석**:
- "아카이브 의도" = 유저가 archive 결정을 직접 했거나, 다이얼로그/해제 액션의 필연적 결과
- 경로 A: 유저가 "이 Todo를 보관하겠다"고 직접 선택
- 경로 B: 유저가 "이 Member를 아카이브하겠다"고 선택 → 다이얼로그에서 "Todo도 함께" 동의
- 경로 C: 유저가 "이 가이드 그만 쓰겠다"고 선택 → pending Todo들이 진행 불가 → 자동 정리 (유저 인식함)
- 경로 B, C는 다이얼로그/피드백으로 유저에게 결과를 알림 (surprise 없음)

**Hard delete 경로** (M2): 유저 "삭제" 클릭 → Confirmation dialog "정말 삭제하시겠습니까? (되돌릴 수 없습니다)" → "예" → 즉시 hard delete (Undo 없음).

#### Status 전이 (M2)

```
pending ─┬─(완료)──▶ done     ┐ 종료 기록
         ├─(건너뜀)──▶ skipped ┘ (불변)
         │
         └─(유저 archive / Member cascade)──▶ archived
                                                 │
                                                 │ (archived_at + 30일 경과)
                                                 ▼
                                             [hard delete]
                                             (Cloud Function)

archived ──(유저 복원)──▶ pending / done / skipped (원 상태)
```

**트리거 상세**:

| From | To | 트리거 | 주체 |
|------|-----|--------|------|
| pending | done | 완료 표시 | 사용자 |
| pending | skipped | 건너뜀 표시 | 사용자 |
| done | pending | 완료 취소 (revert, §2.3 M8) | 사용자 |
| pending / done / skipped | archived | 개별 Todo archive ("보관" 클릭) | **사용자 직접** |
| pending / done / skipped | archived | Member archive 다이얼로그 "예, 같이" 승인 | **사용자 (다이얼로그 확인)** |
| pending / done / skipped | **hard delete** | 유저 "삭제" 클릭 + Confirmation dialog "정말 삭제?" → "예" | **사용자 직접** (즉시 hard delete) |
| archived | pending / done / skipped | 복원 (원 상태 복구) | 사용자 |
| archived | **hard delete** | archived_at + 30일 < now (자동 완전 삭제) | Cloud Function |

> **제거된 전이 (Round 2)**:
> - ~~`pending → archived via Guide 버전 마이그레이션 규칙 삭제 (시스템)`~~ — 새 제약 하에서 불가. 규칙 삭제 시 `schedule_rule` 스냅샷 보존 (§2.1 Client Invariants #3, §X2).
> - ~~`archived → deleted`, `deleted → archived`, `deleted → (문서 완전 삭제)`~~ — `deleted` 상태 제거됨.
> - ~~10초 Undo 윈도우~~ — Round 3에서 Confirmation dialog로 대체. Hard delete는 유저 1회 확인 후 즉시 실행.

**복원 시 원 상태 판정**: Activity Log의 `before_snapshot`에서 archived 진입 직전 status를 기록. 복원 시 해당 status로 복구. `archived_at = nil` 리셋.

**필드 요건 (Todo에 추가)**:
- `archived_at: Timestamp?` — archived 진입 시각 (30일 만료 기준). **반드시 Firestore `serverTimestamp()` 기록**. 불변식: `status == .archived` ⇔ `archived_at != nil`.

#### Cloud Function 의사코드: Todo Hard Delete (자동 30일 삭제)

```typescript
// === Scheduled Cloud Function: 1분 폴링으로 archived Todo 자동 정리 ===
// 작동: 1분마다 모든 archived Todo 중 archived_at + 30일 초과 문서 hard delete

async function archiveCleanupScheduled(req, res) {
  const thirtyDaysAgo = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000);
  
  // archived 상태이며 archived_at <= 30일 경과 Todo 조회
  const query = db.collectionGroup('todos')
    .where('status', '==', 'archived')
    .where('archived_at', '<=', thirtyDaysAgo);
  
  const snapshot = await query.get();
  
  if (snapshot.empty) {
    res.status(200).send('No expired archived todos found');
    return;
  }
  
  // Batch delete (최대 500개 단위, 필요시 반복)
  const batch = db.batch();
  let count = 0;
  
  snapshot.docs.forEach(doc => {
    if (count >= 500) {
      return;
    }
    batch.delete(doc.ref);
    count++;
  });
  
  await batch.commit();
  
  // Activity Log 기록: hard delete 사유 = 'auto_purge'
  // (구현: §2.4 Action 카탈로그 참조)
  
  res.status(200).send(`Hard deleted ${count} archived todos`);
}

async function logActivityHardDelete(reason, todoId) {
  // Activity Log 기록: '.todoHardDeleted'
  // reason = 'auto_purge' (Phase 1에는 user_confirmed 경로 없음)
}
```

**배포 정책**:
- Trigger: Scheduled Cloud Function (Google Cloud Scheduler로 1분 주기 호출)
- Runtime: Node.js 20+, Firestore SDK v9+
- Timeout: 60초 (안전 마진: collectionGroup 쿼리 + batch delete + Activity 로깅)
- Memory: 256MB
- Batch size: 최대 500개 Todo (한 번의 scheduled run)

**Hard Delete 사용자 확인 흐름** (Confirmation dialog):

| 삭제 규모 | UX |
|-----------|-----|
| 1~5개 | Confirmation dialog: "이 {n}개 할 일이 삭제됩니다. 이 작업은 취소할 수 없습니다." (Cancel / Delete) |
| 6~20개 | Confirmation dialog + 삭제 목록 표시 (스크롤 가능) |
| 20개 초과 or Guide 단위 | Confirmation dialog + "'{guideName}' 의 {n}개 할 일이 모두 삭제됩니다." |

Confirmation dialog 확인 후 **즉시 hard delete** (Undo window 없음). Activity Log 기록: `reason = 'user_confirmed'`.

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

#### Acceptance (§2.5 — Archive 및 Hard Delete)

- **Archive (soft delete)**: 유저 또는 Member cascade에 의해 `status: .archived`, `archived_at: serverTimestamp()` 설정 → 보관 상태 진입. 30일 후 자동 완전 삭제 예정.
- **Hard Delete 경로 1 (즉시 - 유저 확인)**: 유저 "삭제" 클릭 → Confirmation dialog ("이 {n}개 할 일이 삭제됩니다. 이 작업은 취소할 수 없습니다.") → 유저 "Delete" 확인 → 즉시 hard delete (Undo 없음) + Activity `.todoHardDeleted` 기록 (`reason: 'user_confirmed'`)
- **Hard Delete 경로 2 (자동 - 30일 만료)**: Scheduled Cloud Function 1분 폴링 → `archived && archived_at + 30d < now` 매칭 → hard delete + Activity `.todoHardDeleted` 기록 (`reason: 'auto_purge'`)
- **Member cascade 정책**:
  - Archive: "예, 같이" 승인 → `subject_member_id == 해당 멤버` Todo들 batch archive + Activity `.memberArchived` + `target_todo_ids` 포함
  - "멤버만" 승인 → 멤버만 archived, Todo는 pending/done/skipped 유지 (orphan subject)
- **Status enum**: 4-state (`pending/done/skipped/archived`) — 코드에서 `.deleted` 참조 없음
- **불변식**: `status == .archived` ⇔ `archived_at != nil`

#### Member Restore (M6: 30일 복구 유예 메커니즘)

**M6 갭 해결**: Member soft-delete 후 복구 기능 명시화

**복구 가능 조건**:
- `Member.archived_at != nil` (soft delete 상태)
- `Member.scheduled_hard_delete_at > now` (hard delete 예정 시간 전)
- 재조건: `archived_at + 30일 < now`이면 복구 불가 (자동 hard delete 예정)

**복구 프로세스**:

1. **UI 다이얼로그 (복구 결정)**:
   - Dialog: "'{memberName}'을(를) 복구하시겠어요?"
   - SubText: "이 멤버의 보관된 {N}개 할 일을 어떻게 처리할까요?"
   - 선택지:
     - **[복원]**: 보관된 할 일들을 원래 상태로 복구
     - **[유지]**: 보관 상태로 유지 (나중에 개별 복구 가능)
     - **[취소]**: 복구 안 함

2. **데이터 변경** (transaction):
   ```
   Member document:
     - archived_at = FieldValue.delete()          // 보관 해제
     - scheduled_hard_delete_at = FieldValue.delete()
     - deletion_reason = FieldValue.delete()      // (E5 관련 필드)
     
   [복원 경로만]:
     - archived Todos: 
       - status → Activity.before_snapshot의 원 상태 복구
       - archived_at = FieldValue.delete()
   ```

3. **Activity 기록**:
   - Action: `.memberRestored`
   - target_member_id: 복구된 멤버 ID
   - target_todo_ids: [복원된 todo ids] (복원 선택 시만)
   - before_snapshot: 멤버의 archived 상태, todos의 archived 상태
   - after_snapshot: 멤버의 활성화 상태, todos의 복구된 상태

4. **복구 불가 상황**:
   - `scheduled_hard_delete_at <= now`: Cloud Function이 이미 hard delete 진행 중 → "복구 불가" 토스트
   - Member 문서가 삭제됨: hard delete 완료 → 복구 불가능

#### Acceptance (M6 — Member Restore)

- Member archived_at != nil && scheduled_hard_delete_at > now인 경우 UI에서 [복구] 버튼 활성화
- [복원] 선택 시 archived Todos 모두 원 상태로 복구 (Activity.before_snapshot 기준)
- [유지] 선택 시 Member만 복구, Todos는 보관 상태 유지
- 복구 후 Member.archived_at == nil 확인
- 복구된 Todos의 status는 Activity.before_snapshot 값으로 매칭 (동일 todo_id)
- Activity `.memberRestored` 기록 (before/after snapshot 포함)
- Hard delete 예정 시간(scheduled_hard_delete_at) 지났으면 복구 차단 (비가역적)

#### Acceptance (M6+Cascade — Member Restore + Guide Subscription Resumption)

**[복원] 선택 시 GuideSubscription 재개 옵션** (Pattern Combination M6+Cascade):

- 복구 다이얼로그 추가 항목: "☐ 이전 Guide 구독도 재개하시겠어요?"
- 체크박스 설명: 멤버가 보관 전 구독 중이던 Guide들을 다시 활성화 (unsubscribed_at = null)
- 멤버 복구 transaction 중:
  - **[복원] + 체크함**: 
    - Member archived_at 제거
    - Archived Todos 원 상태로 복구
    - GuideSubscription batch unsubscribe-at = null (멤버가 구독 중이던 guide 재개)
    - Activity `.memberRestored` + `.subscriptionResumed` 연쇄 기록
  - **[복원] + 체크 안 함**: 
    - Member archived_at 제거
    - Archived Todos 원 상태로 복구
    - GuideSubscription 유지 (기존 unsubscribed 상태)
  - **[유지]**: GuideSubscription 변경 없음 (멤버 active 상태지만 subscription은 paused)
- Activity Log:
  - `.memberRestored` (todos 복구 기록)
  - `.guideSubscriptionsResumed` (subscription batch reactivation, subscription_ids 목록 포함) — 체크 시만
- 재개된 Subscription의 pending todos 재생성 필요 없음 (member archive 기간 중 이미 cascade-skipped 상태)

---

#### Acceptance (R2-M2 — Hard Delete 동안 오프라인 상태 처리)

Confirmation dialog 후 hard delete 요청은 **네트워크 연결 필요** (오프라인에서는 dialog 제출 불가). 다음 시나리오는 hard delete 제출 후 응답 대기 중 네트워크 끊김:

**Test Cases (Network Failure Scenarios — R2-M2)**:
  1. **경로 1: Hard Delete 성공** — 네트워크 정상 상태에서 hard delete 완료
     - Setup: Todo archived, `archived_at + 5일` 상태 (네트워크 연결)
     - Action: Confirmation dialog 제출 → Server hard delete 처리
     - Expected: Firestore delete 성공, UI에서 Todo 즉시 제거, Activity `.todoHardDeleted` 기록
  
  2. **경로 2: Hard Delete 중 네트워크 끊김** — Confirmation 후 hard delete 요청 진행 중 끊김
     - Setup: Confirmation dialog 제출 직후 네트워크 끊김
     - Action: Offline 상태 진입 → local mutation `status: .pending` 롤백 또는 optimistic state 유지
     - Expected: 토스트 "네트워크 연결 확인 후 다시 시도해주세요" + 재시도 버튼 제공
  
  3. **경로 3: 부분 삭제 (경합)** — Hard delete와 동시에 다른 기기에서 Todo 수정
     - Setup: Hard delete 요청 진행 중 다른 기기에서 `status: pending`으로 변경
     - Expected: 선착순 처리 (마지막 write wins). 만약 hard delete가 먼저 실행되면 다른 기기 update는 404 실패.
  
  4. **경로 4: Network Timeout** — Hard delete 요청에 응답 없음
     - Setup: Firestore delete 요청이 30초 이상 응답 없음
     - Action: App 재시도 정책 (exponential backoff, max 3회)
     - Expected: 재시도 후에도 실패 → 토스트 "네트워크 연결 확인 후 다시 시도해주세요" + 수동 재시도 권고
  
  5. **경로 5: 아카이브에서 복구 가능** — Hard delete 후 실수 복구
     - Expected: Hard delete는 영구적 (Undo 없음). 단, Archive 기간 내 다른 Todo는 보관 상태에서 복구 가능 (실수 방지)
  
  6. **Invariant: Idempotent Delete** — 중복 hard delete 요청
     - Setup: 같은 Todo에 대해 hard delete 요청 2회 (네트워크 재시도 또는 중복 클릭)
     - Expected: 첫 번째 delete 성공 → 두 번째 요청 404 (Not Found) → 앱이 오류로 처리하지 않음 (이미 삭제된 상태는 성공으로 간주)

#### Acceptance (Member Hard Delete — Cloud Function Policy)

**Member Archive 자동 hard delete** (30일 유예):
- `Member.archived_at != nil && Member.deletion_reason == null && archived_at + 30d < now` 매칭 → Scheduled Cloud Function 폴링(1분 간격) 실행
- Hard delete 시 `Member.deletion_reason = selfLeft` (기본값, GDPR 추적성) 또는 archive 시점 사유 명시 (removedByOther / accountDeleted)
- **Cleanup scope**:
  1. 해당 Member의 모든 Todo (`subject_member_id == member.id`)를 hard delete (§2.5 Todo purge와 동일 규칙)
  2. 해당 Member의 GuideSubscription 모두 soft delete (unsubscribed_at = now, 기록 유지)
  3. 해당 Member가 생성한 Activity Log entries 모두 hard delete (문서 제거)
  4. 해당 Member의 orphaned subscription references 정리 (FamilyDataStore.member_subscriptions, FamilyMember에서 subscription_id 참조 제거)
  5. Member document 완전 제거

**Auth onDelete 트리거 — 조건부 cascade**:
- Auth 사용자가 계정 삭제 → Cloud Function `auth_onDelete(uid: string)` 트리거
- **Case A: 단독 Parent (last-parent check)**
  - 해당 uid의 Member.role == parent && 가족 내 다른 parent 없음
  - 결정: 가족 전체 30일 유예 hard delete (§2.5 마지막 Parent 탈퇴 규칙)
  - `Family.deleted_at = now`, `Family.scheduled_hard_delete_at = now + 30d`
  - 30일 후 자동 정리: 가족 문서 제거 + 모든 하위 member/subscription/todo/activity hard delete
- **Case B: 다중 Parent (non-last-parent)**
  - 결정: 해당 Member만 soft delete (가족 유지)
  - `Member.archived_at = now`, `Member.deletion_reason = accountDeleted`, `Member.scheduled_hard_delete_at = now + 30d`
  - 해당 Member의 Todo들 batch archive (Member archive 경로 적용)
  - 남은 Parent들에게 알림 "OOO님 계정이 삭제되어 보관되었습니다"

**Cloud Function 실행 순서**:
1. Member document 참조 제거 (subscription_id refs)
2. GuideSubscription batch soft delete (unsubscribed_at = now)
3. Todo hard delete (subject_member_id 필터)
4. Activity Log hard delete (actor_member_id 필터)
5. Member document 제거

**Idempotency** (재실행 안전성):
- 여러 번 실행해도 멱등 (document 이미 없으면 skip)
- 부분 실패 시 Retry 정책: exponential backoff, max 5회, 최종 실패는 로깅 후 30일 뒤 재시도

#### Cloud Function 의사코드: Member Hard Delete Cascade

```typescript
// === Cloud Function: onMemberHardDelete ===
// Trigger 1: 30일 자동 hard delete (Scheduled Function — 1분 폴링)
async function scheduledMemberHardDelete() {
  const now = Date.now();
  const db = getFirestore();
  
  // 조건: Member.archived_at + 30일 초과 && deletion_reason == null
  const expiredMembers = await db.collectionGroup('members')
    .where('archived_at', '<', new Date(now - 30 * 24 * 60 * 60 * 1000))
    .where('deletion_reason', '==', null)
    .get();
  
  for (const memberDoc of expiredMembers.docs) {
    await hardDeleteMemberCascade(memberDoc.ref.parent.parent.id, memberDoc.id);
  }
}

// Trigger 2: Auth onDelete (사용자 계정 삭제)
async function onAuthUserDelete(user) {
  const db = getFirestore();
  
  // Step 1: Auth UID로 Member 찾기
  const memberDocs = await db.collectionGroup('members')
    .where('auth_uid', '==', user.uid)
    .get();
  
  for (const memberDoc of memberDocs.docs) {
    const familyId = memberDoc.ref.parent.parent.id;
    const member = memberDoc.data();
    
    // Step 2: Last Parent 여부 확인
    const parentCount = await db.collection('family').doc(familyId)
      .collection('members')
      .where('role', '==', 'parent')
      .where('archived_at', '==', null)
      .count()
      .get();
    
    if (parentCount.data().count === 1) {
      // Case A: 단독 Parent → 가족 30일 유예
      await db.collection('family').doc(familyId).update({
        deleted_at: admin.firestore.FieldValue.serverTimestamp(),
        scheduled_hard_delete_at: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000)
      });
    } else {
      // Case B: 다중 Parent → Member만 soft delete
      member.deletion_reason = 'accountDeleted';
      await hardDeleteMemberCascade(familyId, memberDoc.id);
    }
  }
}

async function hardDeleteMemberCascade(familyId, memberId) {
  const db = getFirestore();
  const batch = db.batch();
  
  const memberRef = db.collection('family').doc(familyId)
    .collection('members').doc(memberId);
  const memberData = (await memberRef.get()).data();
  
  try {
    // Step 1: subscription_id references 제거 (FamilyDataStore)
    const subscriptionRefs = await db.collection('family').doc(familyId)
      .collection('guideSubscriptions')
      .where('member_id', '==', memberId)
      .get();
    
    for (const subDoc of subscriptionRefs.docs) {
      batch.update(subDoc.ref, {
        unsubscribed_at: admin.firestore.FieldValue.serverTimestamp()
      });
    }
    
    // Step 2: Todo hard delete (subject_member_id == memberId)
    const todos = await db.collection('family').doc(familyId)
      .collection('todos')
      .where('subject_member_id', '==', memberId)
      .get();
    
    for (const todoDoc of todos.docs) {
      batch.delete(todoDoc.ref);
    }
    
    // Step 3: Activity Log hard delete (actor_member_id || target_member_id)
    const activities = await db.collection('family').doc(familyId)
      .collection('activities')
      .where('actor_member_id', '==', memberId)
      .get();
    
    for (const activityDoc of activities.docs) {
      batch.delete(activityDoc.ref);
    }
    
    // Step 4: Member document 제거
    batch.delete(memberRef);
    
    // Step 5: Batch 커밋
    await batch.commit();
    
    // Step 6: Activity Log 기록 — Member hard delete 완료
    await logActivityMemberHardDeleted(familyId, memberId, memberData.deletion_reason);
    
  } catch (error) {
    console.error(`Member hard delete failed: ${familyId}/${memberId}`, error);
    
    // Retry 정책: exponential backoff, max 5회
    const retryCount = (await memberRef.get()).data()?.hard_delete_retry_count || 0;
    if (retryCount < 5) {
      const delay = Math.pow(2, retryCount) * 1000; // 1s, 2s, 4s, 8s, 16s
      setTimeout(() => hardDeleteMemberCascade(familyId, memberId), delay);
      
      await memberRef.update({
        hard_delete_retry_count: retryCount + 1,
        hard_delete_last_error: error.message
      });
    } else {
      // 최종 실패: 로깅 후 30일 뒤 재시도
      console.error(`Max retries exceeded for ${familyId}/${memberId}`);
      await memberRef.update({
        hard_delete_failed_at: admin.firestore.FieldValue.serverTimestamp()
      });
    }
  }
}

async function logActivityMemberHardDeleted(familyId, memberId, deletionReason) {
  // Activity Log 기록: '.memberHardDeleted'
  // (구현: §2.4 Action 카탈로그 참조, deletion_reason 포함)
}
```

**배포 정책**:
- Trigger 1 (Scheduled): Cloud Scheduler 1분 간격 + Cloud Function 호출
- Trigger 2 (onAuthDelete): Realtime Database 또는 custom claim 기반 onDelete
- Timeout: 120초 (대량 Todo/Activity 삭제 가능성)
- Memory: 512MB
- Concurrency: 50 (Member 삭제 동시성)

---

### 2.5-bis. Archive Expiry Notification + Medical Record Exemption (Phase 1 CRITICAL Gap E9)

#### 결정 (Gap E9 해결)

자동 purge(30일 후)는 조용하게 진행되지 않음. **Day 27에 사전 알림 제공** + **의료 기록은 영구 보관**.

| 논점 | 결정 |
|------|------|
| 만료 전 알림 | ✅ Day 27: "3일 뒤 삭제됨" 알림 + [보관 연장] [지금 삭제] |
| Countdown UI | ✅ 보관함 목록: "3일 뒤 삭제", "27일 뒤 삭제" 색상 구분 |
| 의료 기록 예외 | ✅ `is_medical_record = true` → auto-purge 제외, 영구 보관 |

#### 데이터 모델 확장 (Phase 2 — Archive Expiry Management)

**⚠️ Phase 2 미래 기능. Phase 1은 30일 자동 hard delete 고정 (연장 불가).**

```swift
struct Todo {
    // ... 기존 필드 (status, archived_at)
    // NEW for Phase 2:
    var is_medical_record: Bool = false      // Vaccine, medical visit 등
    var purge_warning_sent_at: Timestamp?    // Day 27 알림 발송 추적
    var purge_extension_count: Int = 0       // 보관 연장 횟수 추적 (Phase 2)
}

struct Activity {
    // NEW for Phase 2:
    var action: enum {
        // ... 기존
        case todoPurgeWarningNotified        // Day 27 알림 발송
        case todoExpiryExtended              // [보관 연장] 클릭 → archived_at 갱신 또는 한 번만 연장 allowed
    }
}
```

#### Policy Rules (§2.5-bis — Phase 2)

1. **Day 27 Pre-Purge 알림** (Phase 1에서도 구현 가능):
   - `archived_at + 27일` 도래 시 Cloud Function 트리거
   - `purge_warning_sent_at = nil`인 경우만 알림 발송 (중복 방지)
   - Activity 기록: `.todoPurgeWarningNotified`
   - UI: "이 항목이 3일 뒤 삭제됩니다."

2. **Countdown UI ⏸️ (Phase 2)**:
   - `archived_at`로부터 경과일 계산: `remaining_days = 30 - (today - archived_at)`
   - 색상 코딩:
     - Green: 8~30일
     - Yellow: 3~7일
     - Red: 1~2일, 그리고 "내일 삭제됨"

3. **의료 기록 예외** (Phase 2):
   - `is_medical_record = true` → **영구 archive** (hard delete 안 함)
   - UI 배지: "🏥 의료 기록 (영구 보관)"
   - Vaccine/Medical Visit 같은 Guide에서 생성된 Todo는 자동 `is_medical_record = true`

4. **[보관 연장] 동작** (Phase 2):
   - 사용자 클릭 → `archived_at` 갱신 (또는 횟수 제한 with `purge_extension_count`)
   - Activity: `.todoExpiryExtended` 기록
   - UI: "30일 더 보관됩니다"

#### Acceptance (§2.5-bis — E9 Gap 해결)

**Phase 1**:
- ✅ Archive 생성 시: `status = .archived`, `archived_at = serverTimestamp()` 설정
- ✅ Day 27 도달 시: Cloud Function 트리거 → 알림 발송 (선택사항)
- ✅ 보관함 UI: 남은 일수 표시 ("3일", "10일") — 색상 구분 없음
- ✅ Day 30 auto-purge: Scheduled Cloud Function hard delete, Activity `.todoHardDeleted` 기록
- ⏸️ Countdown UI 색상 코딩 (Green/Yellow/Red): **Phase 2에서 구현**
- ⏸️ [보관 연장]: **Phase 2에서 구현** (Phase 1은 연장 불가)
- ⏸️ Medical record 예외: **Phase 2에서 구현** (Phase 1은 모든 archive 30일 hard delete)

**Phase 2 로드맵**:
- `is_medical_record` 필드 추가 + 영구 archive 예외 처리
- `purge_extension_count` 추가 + [보관 연장] UI/Logic
- `purge_warning_sent_at` 추가 + 중복 알림 방지

---

### 2.6. Guide 구독 (Subscription) — Lifecycle과 Archive [Policy #2 & #10]

#### 핵심 개념

**Guide = Todo 집합 (구독 단위).**
- 유저가 "이 가이드를 사용하겠다" → subscription 생성 + Todo 생성
- 유저가 "이 가이드를 그만 사용하겠다" → subscription 해지 + pending Todo 아카이브
- **아카이브는 항상 유저 조작의 결과**: "구독 버튼 클릭" → pending 일정들이 자동으로 진행 불가 상태

#### 결정

| 논점 | 결정 |
|------|------|
| Guide 추가 시 Todo 생성 범위 | 🅑 **today 이후만** |
| **구독 종료 시 진행 중(pending) 일정** | **🅐 archived (구독 해제의 결과)** |
| **구독 종료 시 완료 기록(done/skipped)** | **유지 (독립적 기록)** |
| Guide 버전 업데이트 | 🅑 사용자 알림 + 명시적 승인 (**done/archived 제외**) |
| 나이 기반 자동 편입 | 🅑 **추천 알림** (자동 편입 아님) |
| 최초 Child 등록 UI | 나이대 기반 추천 Guide 사전 선택 + "나중에 추가할 수 있습니다" 안내 |
| `guide_version` 스냅샷 Todo 필드 추가 | ✅ |

버전 마이그레이션 대상 필터:

```swift
$0.subscription_id == subscription.subscription_id
  && $0.status == .pending
  && $0.shift_intent != .pinned
  && subscription.unsubscribed_at == nil   // 해지된 구독은 마이그레이션 대상 아님 (Round 2)
// 주의: guide_id가 아니라 subscription_id로 필터링 — 같은 Guide에
// 자녀 2명의 별개 subscription이 있을 때 한쪽만 업그레이드 가능해야 함.
```

#### Guide rule join key — `source_guide_id` + `source_guide_item_id` (Round 5)

**문제**: 위 필터는 "어느 Todo가 마이그레이션 대상인가"만 정하고, "각 Todo가 v2의 어느 규칙에 대응하는가"는 정하지 않았다. §2.1 sort_order 시맨틱의 publication array index로 암묵 매칭하면, v2가 규칙을 **중간 삽입**할 때 index가 한 칸씩 밀려 기존 Todo의 `schedule_rule`이 엉뚱한 규칙으로 덮어써진다 (의료 Guide에서는 접종 간격 오염 위험).

**결정**: Guide 규칙 대응은 index가 아니라 **명시적 join key**로 한다. 구현(firestore.rules·Cloud Functions·iOS Repository)이 이미 강제 중인 스키마를 canonical로 승격:

- `source_guide_id: String` — Todo를 생성한 Guide ID. Rules가 `guide_id`와 동일함을 강제.
- `source_guide_item_id: String` — Guide bundle 내 규칙 항목의 고유 `id` (Guide 저자가 부여, 버전 간 불변).
- Rule 기반 Todo document ID = **deterministic `${subscription_id}__${source_guide_item_id}`** (Rules가 강제).

**마이그레이션 매칭 규칙**:

1. v1→v2 업그레이드 시 각 대상 Todo는 `source_guide_item_id`로 v2 items에서 대응 규칙을 조회한다 (index 미사용).
2. 대응 규칙 존재 → `schedule_rule`/`sort_order` 갱신 (§2.1 재스탬프도 이 매칭 결과 기준).
3. 대응 규칙 부재(v2에서 삭제) → §2.8 X2대로 v1 `schedule_rule` 스냅샷 보존 + "가이드 최신 버전에서 제외" 배지. 삭제 판정 자체가 이 join key 부재로 이뤄진다.
4. v2 중간 삽입 규칙 → `${subscription_id}__${item.id}`로 신규 Todo 생성 (deterministic ID 덕분에 재실행해도 중복 생성 없음). 기존 Todo 매칭에 영향 없음.

**레거시 필드와의 관계**: 구 단일 필드 `guide_item_id`는 **복원하지 않는다**. Rules·클라이언트 검증의 "레거시 `guide_item_id` 쓰기 거부" 계약(`firestore-data-model-contract.md`)은 그대로 유지하며, 새 2필드는 이 거부와 충돌하지 않는다.

**대안과 기각 이유**:

| 대안 | 기각 이유 |
|------|---------|
| `guideItemId`(`guide_item_id`) 단일 필드 복원 | Rules와 클라이언트 검증이 레거시 `guide_item_id` 쓰기를 이미 거부 — 계약 파기 없이 복원 불가. 구현도 이미 새 이름 2필드로 완성됨 |
| publication array index 매칭 유지 | v2 중간 삽입 시 index 밀림 → 기존 Todo가 엉뚱한 규칙으로 덮어써짐 (§2.3 M2 의료 안전 invariant 위반) |
| `sort_order` 값 매칭 | 커스텀 Todo midpoint 삽입·gap 소진 rebalance(§2.1)로 값이 변할 수 있어 안정적 키가 아님 |

**Acceptance (§2.6 join key)**:

- Rule 기반 Todo 생성 시 `source_guide_id == guide_id`, `todo_id == "${subscription_id}__${source_guide_item_id}"` (Rules 강제)
- v2 중간 삽입 fixture: 규칙 [A, B, C] → [A, X, B, C] 업그레이드 후 B/C Todo의 `schedule_rule`이 B/C 규칙 유지 (X로 오염 없음), X는 신규 Todo로 생성
- v2 삭제 fixture: 규칙 [A, B] → [A] 업그레이드 후 B Todo는 v1 `schedule_rule` 스냅샷 보존 + 제외 처리 (§X2)
- 레거시 `guide_item_id` 필드 쓰기는 계속 거부

#### 데이터 모델

**이전 제안**: `Child.subscribedGuides: [ChildGuideSubscription]` (Child에 중첩) → Parent Guide나 가족 공동 Guide를 담을 곳 없음 → **기각**.

**구독 단위 = `(Guide × Member)` 쌍.** 동일 Guide에 아이 두 명을 할당하면 **subscription 2개**가 만들어지고, 10개 Todo 정의의 Guide라면 총 20개의 Todo가 생성된다. 해지·버전 업그레이드·마이그레이션은 모두 **subscription 단위**로 일어난다.

**최종 구조** (2.7과 함께 Family 레벨로 승격):

```
family/{familyId}/guideSubscriptions/{subscription_id}
  - guide_id: String
  - anchor_ref: {                 // 스케줄 계산 기준
      owner_member_id: String      // Phase 1: Child memberId
      kind: AnchorKind           // Phase 1: .birthDate
    }
  - subject_kind: SubjectKind     // UI 라벨용. Phase 1 제약: 항상 .member
                                 // Phase 2: .family(가족 공용 Guide), .undetermined(미정 북마크) 확장 가능
  - subject_member_id: String?     // subject_kind == .member일 때만 non-nil
                                 // Phase 1: anchor_ref.owner_member_id와 자동 동기 → non-nil
  - guide_version: Int            // 구독 당시 버전 (스냅샷)
  - subscribed_at: Timestamp
  - unsubscribed_at: Timestamp?   // 해지는 해당 subscription만 archive
  - pending_upgrade_to: Int?       // 버전 업그레이드도 subscription 단위로 승인
  - subscribed_by: String         // 어느 Parent가 구독했는지
```

구독으로 생성되는 Todo는 `subscription_id`·`guide_id`·`guide_version`·`anchor_ref`를 스냅샷으로 가진다. 마이그레이션·앵커 변경 재계산·해지 시 archive 대상 필터가 모두 subscription 기반으로 정확히 작동한다.

`subscription_id` 생성 규칙 (Round 2): **deterministic `${guide_id}__${member_id}`**. 재구독 시 같은 문서 재사용으로 done/skipped Todo의 참조 무결성 자연 유지. (§D3)

**Firestore Document ID 제약 검증**:
- **정규식**: `^[a-z0-9_]+__[A-Za-z0-9_-]{1,50}$` (guide_id 부분: 소문자+숫자+언더스코어, memberId 부분: 영문+숫자+언더스코어+하이픈, 총 길이 ≤ 500바이트). Phase 1에서는 guide_id가 내부 통제(kr_dtap, kr_grade3_math 등)이고 memberId는 Firestore autoId(20자)이므로 충돌 없음. Phase 2에서 사용자 커스텀 guide_id 또는 memberId 형식 변경 시 위 정규식 강제 필수.
- **Firestore Rules 검증 예시**:
  ```javascript
  match /family/{fid}/guideSubscriptions/{sid} {
    allow create: if sid.matches('^[a-z0-9_]+__[A-Za-z0-9_-]{1,50}$')
      && sid == request.resource.data.guide_id + '__' + request.resource.data.anchor_ref.owner_member_id;
    allow update: if resource.data.guide_id == request.resource.data.guide_id
      && resource.data.anchor_ref.owner_member_id == request.resource.data.anchor_ref.owner_member_id
      && resource.data.anchor_ref.kind == request.resource.data.anchor_ref.kind;
    allow delete: never;  // subscription은 hard delete 불가, archive만 가능
  }
  ```
- **재구독 규약** (C3): 재구독 경로에서는 `set()`이 아닌 **`update()` 전용**. 기존 subscription 문서의 `subscribed_at`, `guide_version` 등 원본 값이 overwrite되는 버그 방지. Rules에 명시 필수.
  - **`unsubscribed_at` 해지 해제**: **`FieldValue.delete()` 사용** (nil이 아님). 이유: nil과 delete()는 Firestore에서 다르게 처리됨 → nil은 필드 유지(쿼리 필터링 시 혼란), delete()는 필드 제거(선택적 필드 명확성).
  - **`pending_upgrade_to` 정리**: 재구독 시 유저가 구글 업그레이드 승인을 다시 선택해야 하므로, **`pending_upgrade_to: FieldValue.delete()`로 리셋** (기존 upgrade 의도 폐기). 해지 직후 새로운 version 판정 기반으로 재제안 가능.
  - **`subscribed_at` 유지**: 최초 구독 타임스탠프는 변경하지 않음 (구독 이력 추적용).
  - **Firestore Rules**: `allow update: if resource.data.guide_id == request.resource.data.guide_id ...` 로 guide_id/anchor_ref 불변 강제 + `unsubscribed_at` 필드만 업데이트 허용.

#### Guide 구독 Lifecycle

```
① 구독 활성 (subscribed_at != nil, unsubscribed_at == nil)
   ├─ pending Todo: 사용자가 수동으로 조작 (shift, complete, skip, 개별 archive)
   ├─ done/skipped: 기록으로 유지
   └─ 개별 Todo archive: 유저 직접 조작만

② 구독 종료 (unsubscribed_at = timestamp 설정) ← 유저가 "이 가이드 그만 사용" 클릭
   결과:
   ├─ pending Todo들 모두 archived
   │  (왜?: 구독이 종료되었으므로 더 이상 진행할 수 없음 = 아카이브의 "원인"이 아니라 "결과")
   └─ done/skipped: 유지 (이미 끝난 일이므로 구독과 무관)

③ 구독 종료 후 상태 (unsubscribed_at != nil)
   - subscription은 **읽기 전용 역사 기록**. `pending_upgrade_to` 세팅 금지, 마이그레이션 대상 아님
   - done/skipped Todo들의 `subscription_id` 참조: 유효 유지
   - `guide_version`: 해지 시점 값 보존

④ 재구독 (unsubscribed_at = nil로 복구) ← 유저가 "다시 사용" 클릭
   결과:
   ├─ archived pending Todo들 복원 (원 status로)
   └─ subscription 재활성화
```

**"Archive = 유저 직접 입력만" 원칙 유지:**
- 유저가 구독 해제 버튼 클릭 ← 직접 조작
- pending Todo들이 자동으로 archived ← 구독 해제의 자연스러운 결과 (시스템 cascade 아님)
- 비유: 도서를 반납하면 (유저 조작), "현재 읽고 있던 책" (Todo)은 더 이상 읽을 수 없게 됨 (자동 결과)

#### 재구독 정책 (Round 2)

해지 상태 subscription을 다시 활성화하는 두 경로. 유저의 편집 이력 존재 여부로 자동 분기: *(결정 2026-11-22: 다시 구독할 때 고른 anchor가 저장된 구독 anchor와 다르면 거부하고 알린다. 현재 기준은 [[policies/domain/schedule-shift-rules]] SR-110, 코드 미반영.)*

```swift
func resubscribe(subscription: GuideSubscription) async throws {
    // TRANSACTION START: fetch 부터 restore/create까지 한 트랜잭션으로 묶기.
    // (다른 기기가 archived Todo를 복원/purge하면 race 방지)
    
    // Step 1: 상태 수집 (트랜잭션 내 read)
    let archivedPending = try await fetchArchivedPending(subscription_id: subscription.id)
    let doneTodos = try await fetchDoneTodos(subscription_id: subscription.id)
    
    // Step 2: hasEdits vs hasHistory 분리 판정
    let hasEdits = archivedPending.contains { 
        $0.shift_intent != .none || $0.anchor_offset != nil 
    }
    let hasHistory = !doneTodos.isEmpty  // 완료 기록 존재

    if !hasEdits && !hasHistory {
        // 완전 fresh: 조용한 복원 (C3: 해지 해제 + pending_upgrade_to 정리)
        try await db.transaction { tx in
            // unsubscribed_at: FieldValue.delete() (nil이 아님 — 필드 자체 제거)
            // pending_upgrade_to: FieldValue.delete() (기존 upgrade 의도 폐기)
            tx.updateData([
                "unsubscribed_at": FieldValue.delete(),
                "pending_upgrade_to": FieldValue.delete()
            ], forDocument: subscription.ref)
            for todo in archivedPending {
                tx.updateData(["status": restoreStatus(todo)], forDocument: todo.ref)
            }
        }
        // Activity: .subscriptionSubscribed (target_todo_ids: 복원 대상)
    } else if hasEdits || hasHistory {
        // 다이얼로그: "이어서 하기" vs "처음부터"
        let choice = await showResubscribeDialog(
            completedCount: doneTodos.count,
            editedCount: archivedPending.filter { /* hasEdits 조건 */ }.count
        )
        
        try await db.transaction { tx in
            switch choice {
            case .resume:
                // 모든 archived pending을 원 상태로 복원. shift_intent/anchor_offset 보존.
                // subscription: unsubscribed_at/pending_upgrade_to 정리 (C3)
                tx.updateData([
                    "unsubscribed_at": FieldValue.delete(),
                    "pending_upgrade_to": FieldValue.delete()
                ], forDocument: subscription.ref)
                for todo in archivedPending {
                    let originalStatus = restoreStatus(todo)
                    tx.updateData(
                        ["status": originalStatus, "archived_at": FieldValue.delete()],
                        forDocument: todo.ref
                    )
                }
            case .reset:
                // archived pending 그대로 유지. 새 fresh Todo만 today 이후로 생성.
                let freshTodos = generateTodos(from: subscription, startingFrom: Date())
                for freshTodo in freshTodos {
                    tx.setData(freshTodo.encodable, forDocument: freshTodo.docRef)
                }
            }
            
            // 공통: subscription 재활성화 (C3: FieldValue.delete() 일관성)
            tx.updateData([
                "unsubscribed_at": FieldValue.delete(),
                "pending_upgrade_to": FieldValue.delete()
            ], forDocument: subscription.ref)
        }
        
        // Activity: .subscriptionSubscribed + reset 경로인 경우 .todoCreated 묶음
    }
}
```

UI 목업 (최종 디자인은 §4.1):

```
┌──────────────────────────────────────┐
│ 이 Guide를 다시 사용하시겠어요?        │
│                                      │
│ 이전 기록:                            │
│ • N개 항목 완료                       │
│ • M개 항목 수정/재조정해 둠            │
│                                      │
│ [이어서 하기]  [처음부터]             │
└──────────────────────────────────────┘
```

**"이어서 하기"**: archived pending을 원 status로 복원. shift_intent·anchor_offset 등 모든 편집 보존. `window_end < today`는 Rescheduling 패널로 자동 라우팅.
**"처음부터"**: archived pending 그대로 보존 (30일 내 개별 복원 가능). 새 Todo는 today 이후로 신규 생성.

두 경로 공통:
- 마지막에 `subscription.unsubscribed_at = nil` 복구
- `guide_version` 해지 시점 값 유지 — v2가 먼저 나와 있으면 재구독 직후 기존 업그레이드 승인 다이얼로그 재노출 (§2.6 Guide 버전 업데이트)
- Activity 로그는 묶음 1건(`.subscriptionSubscribed`) + target_todo_ids 리스트로 기록. 복원 대상 하나하나를 별개 `.todoRestored`로 분리하지 않음.

#### 근거

**핵심: "Archive = 유저 직접"과 "구독 종료 시 pending archive"의 일관성**
- 유저가 "이 가이드를 그만 사용하겠다" 클릭 = 직접 조작
- 그 결과로 pending Todo들이 archived = 자연스러운 결과 (시스템 cascade 아님)
- 비유: "쓰레기통에 버렸다(유저 조작)" → "쓰레기들도 함께 버려짐(자동 결과)"

**구독 종료 vs v2 규칙 삭제의 구분** (§2.8 X2와 연결):
- **구독 종료**: subscription을 inactive 상태로 변경 (유저가 이 가이드를 더 이상 사용 안 함)
  - 결과: pending Todo들 archived
- **규칙 삭제**: guide의 내용만 변경 (subscription은 여전히 활성)
  - 결과: schedule_rule 스냅샷 보존, pending Todo들은 아카이브하지 않음 (§2.8 X2)

**기타 근거**:
- "추가 시점 이후만 생성"이 가장 단순 + Rescheduling 패널 폭발 방지.
- 자동 마이그레이션은 사용자 모르게 Todo 변경 → 투명성 원칙 위배.
- 나이 기반 자동 편입은 사용자 의도 침범. 추천 알림으로 충분.
- `guide_version` 스냅샷은 마이그레이션 시 "이 Todo는 어느 버전 규칙으로 만들어졌는가"를 판단하는 유일한 확증.
- `(Guide × Member)` 쌍을 단위로 삼으면, 형제 중 한 명의 Guide만 해지/업그레이드하거나 앵커(생일)를 한쪽만 고쳐도 다른 쪽에 영향이 없다. "한 아이의 가이드 = 한 구독" 직관과도 일치.
- `anchor_ref`를 별도 필드로 두면 Phase 2에서 `dueDate` / `schoolEntryDate` / `weddingDate` 등 다른 AnchorKind의 Guide를 추가할 때 스키마 변경 없이 수용된다.
- `subject_kind` + `subject_member_id` 2필드 구조는 Todo(§2.7)·GuideSubscription·§5 스냅샷에서 동일. Phase 1은 `.member`만 실사용하지만, Phase 2에 "가족 공용 Guide"(.family)나 "미정 북마크"(.undetermined)가 추가되어도 스키마 변경 없이 수용. 초기 단일 필드 + 센티넬 문자열 안은 §3.7에 기각 기록.

#### Acceptance (§2.6)

- 구독 생성 시 `subscription_id == "${guide_id}__${member_id}"` 형태. 같은 (guide, member) 조합 재구독 시 동일 ID 재사용
- 해지 → `unsubscribed_at = timestamp` 토글, document 유지. pending Todo archive (done/skipped 유지)
- 재구독 `hasEdits == false` → 다이얼로그 없이 silent restore (archived pending → 원 status)
- 재구독 `hasEdits == true` → 다이얼로그 노출. "이어서 하기" → 모든 편집(shift_intent, anchor_offset) 보존 복원. "처음부터" → archived 유지 + 새 Todo today 이후 생성
- 재구독 후 `subscription.unsubscribed_at == nil` 확인
- 마이그레이션 필터가 `unsubscribed_at != nil` subscription 제외 (해지 상태 subscription에는 v2 업그레이드 적용 안 됨)
- v2 규칙 삭제는 Todo archive 트리거하지 않음 — `schedule_rule` 스냅샷 보존 확인 (§2.1 #3, §X2)
- Guide v2 승인 다이얼로그에 "삭제된 N개 — 기존 Todo 유지" 섹션 노출
- Activity: 재구독은 `.subscriptionSubscribed` 1건 (개별 `.todoRestored` 분리 안 됨)
  - **Reset 경로**: `.subscriptionSubscribed` 1건 + 신규 생성 Todo들 각각의 `.todoCreated` 기록 (§2.4 Action 카탈로그, Option A). 개별 Todo별로 분리하여 생성 이력 추적 가능.
  - **Resume 경로**: `.subscriptionSubscribed` 1건만 기록. 복원된 Todo들은 action 분리 없음 (archived 상태 역전이므로 history 상 "일어나지 않은 일"로 취급).

#### 마이그레이션 원자성 (Round 5)

**결정**: 버전 마이그레이션은 실행 경로별로 원자성 보장 주체를 고정한다. 부분 커밋 금지.

| 경로 | 실행 주체 | 원자성 수단 |
|------|----------|------------|
| Critical guide (`update_policy == "critical"`, §2.8.2) | Cloud Function `onGuideUpdated*` (서버) | 서버 batch — 구독 `guide_version` 갱신 + 대상 Todo window 재계산을 한 batch로 커밋 ([[policies/domain/firestore-data-model-contract]] Cloud Functions lifecycle 자동화) |
| Flexible guide 승인 마이그레이션 (§2.8.2) | 클라이언트 (승인 다이얼로그 이후) | **Firestore transaction 필수** — `subscription.guide_version` 갱신 + `pending_upgrade_to` 정리 + 대상 Todo들의 `schedule_rule` in-place 갱신·window 재계산·`sort_order` 재스탬프(§2.1)를 단일 transaction으로 커밋 |
| Anchor migration (§2.8.5) | 승인 후 클라이언트 transaction (기존 결정 유지) | transaction에서 todos batch update + Activity 기록 + `guide_version` 갱신 |

**근거**: 부분 커밋이 나면 "subscription은 v2인데 Todo 절반은 v1 rule"인 중간 상태가 생기고, §2.6 마이그레이션 대상 필터는 subscription 단위이므로 이 상태를 다시 잡아내지 못한다 (subscription이 이미 v2 → 재시도 대상에서 빠짐). Critical 경로는 계약상 이미 서버 batch로 원자적 — 여기서는 참조만 고정. Flexible 경로는 Cloud Function 개입이 없으므로(§2.8.2 Acceptance) 클라이언트 transaction이 유일한 원자성 수단. Phase 1 규모(Guide당 Todo 수십 개)에서 transaction 500 write 한도는 문제되지 않음.

**대안과 기각 이유**:

| 대안 | 기각 이유 |
|------|---------|
| Flexible 마이그레이션도 CF callable로 승격 (`commitChainShift` 방식) | 서버 왕복 필수화로 오프라인 승인 불가 + Phase 1 규모에서 과잉. transaction 한도 초과가 현실화되면 operations 내구 큐(`family/{familyId}/operations/{operationId}`, 계약 문서) 기반 서버 실행으로 승격 재검토 |
| 순차 개별 write + 실패 시 보상(compensation) | 보상 로직 자체가 실패할 수 있고, 중간 상태가 다른 기기에 관측됨 (LWW 병합 오염) |

**Acceptance (마이그레이션 원자성)**:

- Flexible 승인 마이그레이션이 단일 transaction으로 커밋됨 — 실패 시 subscription/Todo 어느 쪽도 변경되지 않음 (integration test)
- transaction 실패(충돌·오프라인) 시 `pending_upgrade_to` 유지 → 유저 재시도 가능 (§2.8.5 [취소]와 동일 경로)
- Critical 경로: 클라이언트는 쓰기에 관여하지 않음 — CF 서버 batch 커밋만 존재 확인

#### Acceptance (C3 — 재구독 필드 의미론)

- **`unsubscribed_at` 해제**: `FieldValue.delete()` 사용 (nil이 아님) — 필드 자체 제거로 선택적 필드 명확성
- **`pending_upgrade_to` 정리**: 재구독 시 `FieldValue.delete()` 호출 — 기존 upgrade 의도 폐기, 새로운 version 판정 가능
- **`subscribed_at` 유지**: 재구독해도 최초 구독 timestamp 변경 없음 (구독 이력 추적)
- **Transaction 범위**: 해지 해제 + 다이얼로그 분기 + Todo 복원/생성을 단일 transaction으로 묶음 (race 방지)
- **Firestore Rules**: `allow update:` 규칙 적용, guide_id/anchor_ref 불변 강제 + unsubscribed_at/pending_upgrade_to 필드만 업데이트 허용
- **hasEdits 판정**: `shift_intent != .none || anchor_offset != nil` 조건으로 정확히 구현 (코드 단위 test)

---

### 2.7. 다중 멤버 지원 (Member roles)

#### 결정 (Phase 1)

> **전제: 가족을 생성한 사용자와 초대받은 사용자는 모두 관리자.** 가이드 추가/제거/완료 설정을 모두 수행 가능.

이 전제가 `assignee`/`watcher`/`visibleTo` 개념을 모두 불필요하게 만든다:

| 개념 | 처리 |
|------|------|
| `assigneeMemberId` | **제거** — 누구나 완료 가능 |
| `watcherMemberIds` | **제거** — 모두가 관리자이므로 모두 참관 |
| `visibleToMemberIds` | **제거** — 가족 내 모든 Todo가 모든 Parent에게 노출 |
| subject (누구에 대한 일인가) | **유지** — `SubjectKind` + `subject_member_id` 두 필드로 표현 |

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
    let member_id: String
    let family_id: String
    var name: String                  // 사용자가 붙이는 라벨. 자유 입력.
    var role: MemberRole
    var auth_uid: String?              // role == .parent만 non-nil
    var anchors: [MemberAnchor]       // role == .child는 birthDate 필수. 그 외는 optional.

    // 삭제/archive (2.5)
    var archived_at: Timestamp?
    var archived_by: String?
    var deletion_reason: DeletionReason?
    var scheduled_hard_delete_at: Timestamp?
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
    let owner_member_id: String
    let kind: AnchorKind
}
```

`Member.anchors: [MemberAnchor]`는 해당 멤버가 "가질 수 있는" 기준일들을 담고, `AnchorRef`는 "누구의 어떤 기준일을 쓸 것인가"의 좌표다. 앵커 날짜가 정정되면 모든 참조 subscription/Todo가 baseline 재계산 대상이 된다 (2.2 규칙: `.pinned` / 종료 상태 제외).

Phase 1 UI는 가이드 추가 시 **아이 선택 = `{owner_member_id: 선택한 child, kind: .birthDate}` 자동 설정**이므로 사용자는 "앵커"라는 개념을 인지할 필요가 없다. Phase 2에서 Guide가 요구하는 `AnchorKind`가 다양해지면 그 Guide의 선택 UI만 바꾸면 된다.

#### Subject 모델 (SubjectKind + subject_member_id)

Subject는 **UI 라벨/분류**이며 Anchor와 완전히 분리된다. 세 가지 의미상 구분되는 상태가 있다:

```swift
enum SubjectKind: String, Codable {
    case member          // 특정 Member (Parent/Child/Extended 모두)
    case family          // 가족 전체 (명시적으로 "가족 공통"으로 지정)
    case undetermined    // 미정 (아직 라벨을 정하지 않음)
}

// Todo / GuideSubscription 공통 저장 형태
//   subject_kind: SubjectKind
//   subject_member_id: String?   // subject_kind == .member일 때만 non-nil
```

`family`와 `undetermined`는 모두 `subject_member_id == nil`이지만 **의미가 다르다**:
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

Guide 구독의 경우 Phase 1은 앵커 제공자만 Guide를 구독할 수 있다. 즉 `subject_kind = .member` 이면서 `subject_member_id`는 앵커 소유 멤버(Phase 1: Child)에 자동 매칭된다.

#### Todo 최종 모델

```swift
struct Todo {
    let todo_id: String
    let family_id: String

    // Subject (누구에 대한 일인가)
    var subject_kind: SubjectKind
    var subject_member_id: String?     // subject_kind == .member일 때만 non-nil

    // Guide 구독 연결
    let subscription_id: String?      // Guide 구독으로 생성된 Todo. 구독 자체는 불변
    let guide_id: String?             // Guide 자체는 불변 (버전만 바뀜)
    let source_guide_id: String?      // Rule 기반 Todo 필수. Rules가 guide_id와 동일 강제 (Round 5)
    let source_guide_item_id: String? // Guide bundle 규칙 항목의 고유 id — 마이그레이션 join key (§2.6, Round 5)
    var guide_version: Int?           // var: 마이그레이션 승인 시 갱신 (§2.6)
    var sort_order: Int
    var status: Status               // 4-state: pending/done/skipped/archived (Round 2)

    // 스케줄 소스
    var schedule_rule: ScheduleRule?  // var: 버전 마이그레이션 시 in-place 갱신 (§2.2/§2.6)
    var anchor_offset: DateComponents?
    var anchor_ref: AnchorRef?        // schedule_rule/anchor_offset이 쓰일 때 필수

    // 편집 의도
    var shift_intent: ShiftIntent = .none

    // 캐시된 결과 — window 필드 한정 예외 (Rescheduling 쿼리·인덱스 필요).
    // min-interval 위반 여부 등 파생 판정값은 저장 금지 (§2.3 Round 5).
    var window_start: String
    var window_end: String
    var precision: Precision

    // 메타데이터
    var updated_at: Timestamp
    var updated_by: String
    var completed_by: String?
    var completed_at: Timestamp?      // 완료 버튼을 누른 시각 (instant) — 실제 수행일 아님
    var occurred_on: String?          // "YYYY-MM-DD" 실제 수행일. 기록 전용, baseline 비입력 (§2.3 Round 5). revert 시 nil 정리
}
```

`schedule_rule` 적용 조건 = **유효한 `anchor_ref`가 있을 때**. (subject가 Child인지는 판정 기준이 아님. 앵커 유무가 본질.) 수동 Todo에 subject만 지정하는 것은 항상 가능 — subject와 스케줄 소스는 독립이다.

#### subject ≠ anchor (별개 개념)

| 개념 | 용도 | 결정 방식 |
|------|------|----------|
| `subject_kind` + `subject_member_id` | "누구에 대한 일인가" — UI 라벨/분류 | 사용자 직접 선택 |
| `anchor_ref` | 스케줄 rule 계산 기준일 좌표 | Guide 구독 시 앵커 소유 Member·AnchorKind로 자동 도출 |

예시:

| Todo | subject_kind | subject_member_id | anchor_ref | 관계 |
|------|-------------|-----------------|-----------|------|
| 첫째 DTaP 1차 | `.member` | child_1 | `{child_1, .birthDate}` | subject와 앵커 소유자가 자연히 일치 |
| 둘째 DTaP 1차 | `.member` | child_2 | `{child_2, .birthDate}` | 같은 Guide를 둘째도 구독 → 별개 subscription |
| parent_A 산후 검진 | `.member` | parent_A | nil | 수동 Todo (rule 없음, `.pinned`만) |
| 출생신고 서류 | `.family` | nil | nil | 가족 공통 라벨 |
| 라벨 미정 Todo | `.undetermined` | nil | nil | 나중에 라벨링 유도 |
| 할아버지 생신 | `.member` | extended_g1 | nil | Extended Member subject. Phase 1은 rule 없음 |

Phase 1 제약: Guide 구독의 `anchor_ref.kind == .birthDate` (즉 Child 소유만 실사용). `.dueDate` 등은 스키마만 열어두고 실제 Guide는 Phase 2에 공개. Extended Member의 anchor 활용도 Phase 2.

#### 근거

- "모두 관리자" 전제가 권한 모델 자체를 단순화. 복잡한 쿼리/Rule 분기가 모두 소멸.
- subject는 Todo 분류/필터용 라벨. 권한과 분리되므로 명시적 3-kind enum이 자연스럽다 (`.member / .family / .undetermined`).
- "가족 전체"와 "미정"은 체감 의미가 다르다. 둘 다 `subject_member_id == nil`로 몰면 나중에 "라벨 붙이도록 유도" 같은 UX를 만들 수 없다 → `SubjectKind`로 분리.
- Member에 `role = .extended`를 도입하면 할아버지·할머니·반려동물·친구 같은 자유 라벨을 "가상 엔티티"가 아닌 **일관된 Member 모델**로 다룰 수 있다. 삭제/archive 정책도 Child와 같은 파이프라인을 재사용.
- `AnchorKind` enum + `MemberAnchor`/`AnchorRef` 3-계층은 Phase 2 Guide 확장에 필요한 최소 구조. 당장 Phase 1에서는 `.birthDate` 하나만 쓰이지만, Phase 2 추가 시 스키마 변경 없음.
- `schedule_rule` 유효 조건을 "subject가 Child"가 아닌 **"유효한 anchor_ref가 있음"** 으로 재정의하면 타입 커플링이 사라진다. Extended Member가 앵커를 갖게 되는 Phase 2 시나리오도 자연스럽게 수용.

#### 대안과 기각 이유

| 대안 | 기각 이유 |
|------|---------|
| 🅑 다중 할당 + 개인별 완료 추적 (`assignedMemberIds: [String]` + `completed_by: [String: Timestamp]`) | Phase 1 수요 대비 복잡. Rule/쿼리/UI 전부 영향 |
| 🅒 Primary + Watchers 초안 | "모두 관리자" 전제로 불필요해짐 |
| `visibleToMemberIds` denormalization | "모두 관리자"로 쿼리 단순화되어 불필요 |
| `subject_member_id: String?` 단일 필드 | "가족 전체"와 "미정"이 같은 nil로 표현되어 의미 충돌 → `SubjectKind` 분리 |
| `subject_member_id` + "family"/"undetermined" 센티넬 문자열 | 매직 스트링 회피 — 명시적 enum 선호 |
| "가족 전체" 가상 Member 등록 | 실제 사람 아닌 entity를 Member로 다루면 어색 |
| Child `subscribedGuides` 중첩 | Parent/가족 Guide 담을 곳 없음 → Family 레벨로 승격 |
| Anchor = Child.birthDate 직접 참조 (AnchorRef 없음) | Phase 2 Guide가 다른 AnchorKind를 요구하면 스키마 전면 수정 필요 |
| Role enum 없이 `Member.isChild: Bool` | Extended 추가 시 bool 조합이 늘어남. enum이 확장성·명시성 모두 유리 |
| `role = .extended`를 `.other`로 명명 | "other"는 의미 없는 라벨. "extended"는 "확장된 가족 구성원"으로 의도 명시 |

#### Acceptance (§2.7)

- Guide 구독 시 anchor_ref = `{owner_member_id: 선택한 Child, kind: .birthDate}` 자동 설정 (Phase 1)
- Todo 저장 시 Subject 불변식 2종 통과 (`kind == .member ⇔ subject_member_id != nil`)
- Role enum 3종(parent/child/extended) 각각에 대해 anchor·subject·삭제 정책이 §2.5/§2.7 표에 따라 동작
- `role == .parent` ⇔ `auth_uid != nil` (다른 role은 auth_uid nil)
- subject_kind == .family / .undetermined 인 Todo는 subject_member_id == nil 유지
- Extended Member subject Todo의 archive 정책은 Child와 동일 (§2.5 다이얼로그 cascade 경로)
- Parent subject Todo의 archive/hard delete 정책도 Child와 동일 — role 무관 일반 Member 경로 (Round 5, §2.5 "Parent subject Todo cascade 명시" 참조)

---

### 2.7-bis. Activity Log — 히스토리 기록 & Snapshot [Policy #5]

#### 결정

모든 Todo/Member/Subscription 변경을 **append-only Activity Log**로 기록. 각 활동은 변경 전후 상태의 TodoSnapshot 포함.

#### Activity Log 구조 & Action 카탈로그

18가지 action: `.todoCreated`, `.todoCompleted`, `.todoUncompleted`, `.todoSkipped`, `.todoShiftedSolo`, `.todoShiftedChain`, `.todoPinned`, `.todoArchived`, `.todoRestored`, `.todoHardDeleted`, `.memberArchived`, `.memberDeleted`, `.memberRestored`, `.subscriptionSubscribed`, `.subscriptionUnsubscribed`, `.guideMigrationApplied`, `.chainShiftConflict`, `.memberAnchorRecalculated` (Round 5 — §2.2 재계산 가시화)

각 Activity 문서:
- `actor_member_id`: String
- `actor_name`: String — 기록 시점 Member 이름 스냅샷 (Round 5)
- `action`: enum
- `target_todo_ids`: [String]
- `target_member_id`: String? (cascade 대상)
- `target_member_name`: String? — `target_member_id`의 기록 시점 이름 스냅샷 (Round 5)
- `target_subscription_id`: String?
- `before_snapshot`: [TodoSnapshot]
- `after_snapshot`: [TodoSnapshot]
- `created_at`: Timestamp

#### 이름 스냅샷 — actor_name / target_member_name / subject_name (Round 5)

**결정**: Activity와 TodoSnapshot의 모든 Member 참조에 **기록 시점 이름 스냅샷**을 함께 저장한다. 쓰기 시점에 작성 주체(클라이언트, 또는 `commitChainShift` 실패 기록 등 서버 작성 Activity의 경우 Cloud Function)가 Member 문서의 `name` 현재값을 denormalize한다.

**문제**: Member hard delete는 Member 문서를 완전 제거한다 (§2.5 cleanup scope 5). 남은 Activity — 다른 구성원이 actor인 기록, `.memberArchived`의 target 참조, TodoSnapshot의 `subject_member_id`/`completed_by` — 는 raw member ID만 보유하므로 피드가 "알 수 없음님이 완료"로 표시된다. §2.5 표의 "Activity Log 유지 (snapshot으로 자체 완결)"는 이름 없이는 성립하지 않는다.

**근거**: 포함 원칙("denormalized '당시의 값' 보존")의 자연 확장 — ID뿐 아니라 표시명도 "당시의 값"으로 보존해야 스냅샷이 자체 완결된다. 개명·라벨 수정 후에도 과거 기록은 당시 이름으로 표시되는 것이 히스토리로서 정확하다. Rules 하위 호환: activities는 create-only이고 hasOnly가 아닌 hasAll 최소 요건만 검증하므로 필드 추가가 기존 계약을 깨지 않는다 — §5.3의 hasAll에 `actor_member_id`/`actor_name`을 추가한다 (Round 5).

**대안과 기각 이유**:

| 대안 | 기각 이유 |
|------|---------|
| read-time에 Member 문서 join으로 이름 해석 | hard delete 후 원리적으로 해석 불가 — 이 문제의 원인 그 자체 |
| Member 문서를 tombstone으로 남겨 이름만 보존 | "Member document 완전 제거" (§2.5 cleanup scope) 및 accountDeleted(GDPR) 삭제 요건과 충돌 |
| Member hard delete 시 남은 Activity의 이름 필드 일괄 익명화 | append-only 원칙 훼손 + 가족 공유 히스토리 소실 — §2.5 "Activity Log purge" 기각 사유와 동일. 단 accountDeleted(GDPR) 한정 익명화는 Phase 2 재검토 후보 |

**마이그레이션**: 미출시 상태이므로 기존 데이터 마이그레이션 불요. seed 스크립트와 Swift `Activity`/`TodoSnapshot` Codable에 필드 추가만 필요.

#### TodoSnapshot 스키마 (M4)

```swift
struct TodoSnapshot: Codable {
    let todo_id: String
    let title: String
    let status: Status
    let window_start: String
    let window_end: String
    let precision: Precision
    let shift_intent: ShiftIntent
    let subject_kind: SubjectKind
    let subject_member_id: String?
    let subject_name: String?            // 기록 시점 이름 스냅샷 (Round 5). subject_kind == .member일 때 non-nil
    let guide_id: String?
    let guide_version: Int?
    let subscription_id: String?
    let completed_by: String?
    let completed_by_name: String?       // 기록 시점 이름 스냅샷 (Round 5)
    let completed_at: Timestamp?
    let occurred_on: String?             // "YYYY-MM-DD" 실제 수행일. 기록 전용 (Round 5, §2.3)
}
```

포함 원칙: 피드 표시, 계약 보존, chain/shift 이유 재구성에 필요한 최소 집합. `subject_member_id`는 live reference가 아니라 denormalized "당시의 값" 보존. `subject_name`/`completed_by_name`도 동일 원칙 — Member hard delete 후에도 피드가 이름을 표시할 수 있도록 기록 시점 이름을 보존한다 (Round 5, 위 "이름 스냅샷" 결정 참조).

**`occurred_on` 포함 (Round 5)**:

- **결정**: §2.3 "Min-interval 검증 모델 (Round 5)"에서 신설한 Todo의 기록 전용 필드 `occurred_on`(실제 수행일, "YYYY-MM-DD")을 TodoSnapshot에도 포함한다. 스냅샷 기록 시점에 Todo에 값이 없으면 nil.
- **근거**: §2.5는 "예방접종·발달 이력은 의료적으로 재현 불가능"을 근거로 Child hard delete를 기각했고, Activity Log를 보존 이력으로 삼았다. 그런데 `completed_at`은 체크박스를 누른 시각일 뿐 실제 수행일이 아니다 — 실제 수행일이라는 유일한 사실값을 스냅샷이 누락하면 이력 보존 결정과 모순된다. 특히 Phase 1은 medical record 예외 없이 모든 archived Todo를 30일 후 hard delete하고(§2.5-bis), purge 시 해당 Todo를 참조하는 Activity도 함께 삭제되므로(계약 문서 purgeExpiredArchivedTodos), done 기록의 `.todoCompleted` Activity 스냅샷이 사실상 유일한 내구 이력이다.
- **enforcement**: 없음. `occurred_on`은 baseline에 절대 입력되지 않는 기록 전용 값이며(§2.3 Round 5), Activity Rules는 hasAll 최소 요건만 검증하므로 optional 필드 추가에 Rules 변경 불요.
- **대안과 기각 이유**: (a) TodoSnapshot 미포함 — Todo purge 후 실제 수행일 영구 소실, hard delete 기각 근거와 모순. (b) `completed_at` 대용 — 기록 시각 ≠ 실제 수행일(소급 기록 흔함).

#### Chain 편집 & Transaction 시맨틱 (M9) — (Round 5) 개정

**(Round 5) 결정**: Chain 편집의 원자성 경계는 클라이언트 write가 아니라 **서버**다. 클라이언트는 local compute 결과(§2.7 Round 3 결정 1)를 `commitChainShift` Cloud Functions callable로 전달하고, callable이 **서버 측 Firestore `runTransaction`** 안에서 대상 판정·precondition 검증·todo 쓰기·Activity 기록을 모두 수행한다 (`functions/src/firestore-adapter.js`, firestore-data-model-contract.md).

- **Precondition (OCC)**: 클라이언트가 `expected_updated_at_by_todo_id`를 전달하고, 서버가 트랜잭션 내 현재 `updated_at`과 비교. 불일치 시 **자동 retry 없이 즉시 실패** — `.chainShiftConflict` Activity 1건 기록 + 전체 롤백. 재시도 여부는 사용자 판단(§2.7 Round 3 UI 정책).
- **멱등성**: 호출마다 `operation_id` 필수. Activity 문서 ID가 `operation_id`에서 결정론적으로 파생되므로, 동일 `operation_id` 재호출은 새 write 없이 기존 영수증(receipt)을 replay 응답으로 반환.
- **Activity 기록 (이중 기술 해소)**: 성공 시 `.todoShifted` **1건** + `target_todo_ids`에 N개 포함 + `before_snapshot`/`after_snapshot` 배열. "각 todo별" 분리 기록 방식은 채택하지 않음. 기록은 todo 쓰기와 같은 트랜잭션에서 atomic.
- **근거**: 순수 클라이언트 write는 LWW+오프라인 환경에서 chain 전체의 all-or-nothing을 보장할 수 없고, Rules는 transaction precondition을 표현할 수 없음(계약 문서 "Rules가 하지 않는 항목"). 서버 callable이 유일하게 원자성+precondition+멱등성을 동시에 만족.
- 기존 "runTransaction + OCC 자동 retry (최대 5회)" 표기는 폐기 → Appendix A.13.

#### Firestore 최종 구조

```
family/{familyId}/
  ├── todos/{todoId}           # LWW, 최신 상태만
  ├── activities/{activityId}  # append-only (Policy #5)
  ├── members/{memberId}
  └── guideSubscriptions/{subscription_id}
```

#### Acceptance (Policy #5)

- 동시 편집 → LWW로 뒤 write 승리. Activity Log에 2개 엔트리 모두 기록
- Chain transaction 성공 시 Activity 1건 + `target_todo_ids`에 N개 포함
- **(Round 5)** Chain shift는 `commitChainShift` callable의 서버 트랜잭션으로 실행. `updated_at` precondition 불일치 시 retry 없이 즉시 `.chainShiftConflict` 1건 기록 + 전체 롤백 (원자성 유지)
- **(Round 5)** 동일 `operation_id` 재호출 → 기존 Activity 영수증 replay (중복 write 없음)
- **(Round 5)** Todo에 `occurred_on`이 설정된 상태의 스냅샷 → `TodoSnapshot.occurred_on`에 동일 값 보존. nil이면 nil로 round-trip

---

### 2.8. Round 2 추가 제약 (Archive 트리거)

Round 2에서 도입된 "archive = 유저 직접 입력만" 제약과 그로부터 파생된 두 건의 정책 결정. X1/X2는 본 문서 곳곳에서 상호 참조된다.

#### X1. Member archive cascade = 다이얼로그 승인

**제약**: Todo를 archive 하려면 유저 직접 입력만으로 가능. System cascade 금지.

**문제**: Member(특히 Child) archive 시 관련 Todo 수십 건을 일일이 수동 archive 요구는 감정적 부담 큼 (유산/이혼 등 슬픈 맥락).

**결정**: Member archive 시 **다이얼로그 1회 승인**을 "직접 입력 한 번"으로 해석하여 연쇄 archive 허용.

**거동**:
1. 유저가 Member archive 시도
2. 시스템이 `subject_member_id == 해당 멤버 && status ∈ {pending, done, skipped}` Todo 개수 집계
3. 다이얼로그: `"[멤버명]을 archive 합니다. 이 멤버의 Todo N개도 같이 archive 할까요? [예, 같이] [멤버만]"`
   - **UI 미정 사항** (§4.1): 다이얼로그에 Todo 개수만 표시할지, 목록까지 표시할지는 UI 정책 트랙에서 결정 예정. 개발자는 일단 개수 집계 + batch write만 구현 (구체 UI는 Design에서 제공).
4. 선택대로 batch write — Member `archived_at` + (선택 시) Todos `archived_at` 동시 세팅
5. Activity Log: `.memberArchived` 1건 + `target_todo_ids`에 연쇄 대상 포함 (chain shift 로깅 패턴 재사용, §2.4 Action 카탈로그)

**원칙 유지 해석**: 다이얼로그 "예, 같이" 탭 = 유저의 **단 한 번의 직접 의도 표명**. 따라서 "archive = 유저 직접" 원칙과 모순 없음.

#### X1.1. deletion_reason 정책 — Archive vs Hard Delete 구분

**정의**:
- **Archive** (다이얼로그 "예, 같이" 또는 단계적 보관):
  - `Member.archived_at = now`
  - `Member.deletion_reason = null` (아직 hard delete 아님 — 임시 숨김 상태)
  - Todos도 함께 `archived_at = now` (deletion_reason 변경 없음, archived 상태만 표시)
  - 30일 후 자동 hard delete 또는 유저 수동 선택으로 진행 가능

- **Hard Delete** (30일 후 자동 또는 "영구삭제" 수동 선택):
  - `Member.deletion_reason ∈ {selfLeft, removedByOther, accountDeleted}` 중 하나로 세팅
  - Cloud Function: 관련 Todo / Activity Log 하드 삭제 또는 익명화 처리 (§2.8 Cloud Functions)
  - 일반 고아 subscription reference는 30일 후 자동 정리 (orphaned subscription cleanup)

**근거**: Archive는 "유저가 언제든 복원 가능한 상태"이므로 deletion_reason을 설정하지 않음. Hard delete 시점에만 삭제 사유를 확정하여 compliance 추적성 유지.

#### X2. Guide 버전 마이그레이션 — 규칙 삭제 시 schedule_rule 스냅샷 보존

**제약**: Archive = 유저 직접. System trigger 금지 (X1과 동일 원칙).

**문제**: Guide v2에서 특정 규칙 삭제 시 기존 Todo를 어떻게 처리할 것인가. Round 1은 "해당 Todo를 archived로" 였으나 (§2.1 Client Invariants #3 구안) — system cascade이므로 새 제약과 충돌.

**결정**: **Todo의 `schedule_rule` 필드를 v1 스냅샷으로 보존**. System archive 트리거하지 않음. "규칙이 v2에서 삭제되었는가" 판정은 `source_guide_item_id` join key로 한다 — v2 items에 해당 id가 없으면 삭제로 간주 (§2.6 Guide rule join key, Round 5).

**거동**:
1. Guide v2 승인 다이얼로그(§2.6 Guide 버전 업데이트)에 섹션 추가: `"삭제된 항목 N개 — 기존 Todo 유지"`
2. 해당 Todo들은 `schedule_rule` v1 스냅샷 그대로 유지 → `resolveWindow` 자립적 작동
3. 개별 Todo에 **"가이드 최신 버전에서 제외" 시각 배지** 노출 (구체 디자인은 §4.1)
4. 유저가 원하면 수동 archive 가능 (§2.5 개별 archive 경로)

**예외 케이스 처리**:
- Todo가 `.pinned` 상태 + 규칙 삭제 → 스냅샷 보존으로 통일 처리. pinned 날짜 그대로 작동.
- `done`/`skipped` Todo + 규칙 삭제 → 과거 기록이므로 변경 없음. schedule_rule 스냅샷 그대로.
- 유저가 `.pinned` → `.none` 리셋 시도 → 경고 없이 baseline resolve (v1 schedule_rule 사용). 규칙이 v2에서 "이제 권장 안 됨"이더라도 과거 의도 반영.

**근거**: "규칙 저자의 컨텐츠 업데이트" 와 "유저의 Todo 소유권" 은 별개. 유저가 이미 받아들인 Todo를 system이 무단 archive 하는 것은 부적절. 시각 배지로 고지하면 유저가 판단.

---

## 2.8. Critical Clarifications — 저빈도 크리티컬 패턴 (Round 4)

Phase 1 구현 전 **마지막 검토 라운드**. 5개 항목은 빈도는 낮지만 실패 시 의료 오류·데이터 손실·가족 신뢰 문제 초래.

---

### 2.8.1. Member.birthDate 설정 시 Anchor 재계산 Trigger
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-024
#### 문제

아이가 태어나면 `birthDate` 설정. 이 시점에 기존 pending todo (null anchor 상태)들이 window를 계산할 수 있게 되어야 함.

```
Timeline:
- 예정일 2026-05-01: dueDate 설정 → subscription "신생아 예방접종" 구독
  → todo window = null (anchor 부재)
- 출생 2026-04-28: birthDate 설정
  → 기존 pending todo들 window 재계산 필요
```

#### 결정

**Member.birthDate update → Cloud Function trigger (D1의 cascade 로직 재사용)**:

1. Client: `Member.birthDate` update (또는 dueDate → birthDate 마이그레이션)
2. Cloud Function trigger (Firestore `onDocumentUpdate`):
   - Query: `family/[familyId]/todos where anchor_ref.owner_member_id == [member_id] && status == "pending" && shift_intent == ".none"`
   - ResolvedWindow 재계산
   - `resolved_window` 필드 update (또는 UI에서 계산)

#### Acceptance

- Cloud Function (또는 SDK): `Member` field update hook
- 대상: null anchor → valid anchor 전환하는 모든 Member field (birthDate, schoolEntryDate 등)
- Test: birthDate 설정 후 1초 내 pending todo의 window 반영 확인
- (Round 5) 재계산으로 window가 변경된 경우 `.memberAnchorRecalculated` Activity 1건 기록 (`target_todo_ids` + before/after snapshot) — §2.2 "재계산 가시화" 참조
- (Round 5) 재계산 후 `window_end < today`가 된 pending Todo가 Rescheduling 패널 쿼리에 포착됨 (통합 테스트)

---

### 2.8.2. Guide 업그레이드 Trigger (Critical vs Flexible)

#### 문제

Guide v2 배포 시 기존 pending todo들의 schedule_rule을 v2로 업데이트할지 v1 유지할지 명확하지 않음. **의료/행정 guide는 즉시 반영, 일반 guide는 사용자 선택**.

```
시나리오: "신생아 예방접종" v1 → v2 (간격 4주 → 3주)
- 기존 pending todo: v1 규칙 (4주)
- v2 배포됨
- 사용자의 pending todo: 자동 3주로? 유지 4주?
```

#### 결정

**Guide 메타데이터에 `update_policy` field 추가**:

```json
{
  "guide_id": "newborn_vaccination",
  "version": "2.0",
  "category": "medical",
  "update_policy": "critical"  // critical | flexible
}
```

**Critical guide** (의료/행정):
- v2 배포 → pending todo들의 `schedule_rule` 자동 update (v1 → v2)
- ResolvedWindow 자동 재계산
- UI 알림: "새로운 가이드 정보가 적용되었습니다"

**Flexible guide** (취미, 일반 육아):
- v2 배포 → Dialog: "새 버전을 적용할까요?"
  - "적용": schedule_rule 업데이트
  - "유지": v1 스냅샷 보존
- Resubscribe: 현재 version 기준

#### Acceptance

- Guide JSON `update_policy` 필드 명시
- Cloud Function (또는 Realtime Database trigger):
  - critical guide: `guide_version` update → pending todo batch update
  - flexible guide: UI에서만 선택지 제공 (Cloud Function 개입 X). "적용" 선택 시 클라이언트 **단일 transaction**으로 커밋 (§2.6 마이그레이션 원자성, Round 5)
- Activity 기록: `.guideUpgradeApplied` (critical) 또는 사용자 선택 (flexible)

---

### 2.8.3. Chain Shift 동시성 (Concurrent Write 중 LWW)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-046, SR-100
#### 문제

Client A가 chain shift 실행 중, Client B가 chain 대상 todo 직접 수정.

```
Timeline:
1. A: T1 이동 (chain: T1, T2, T3 함께)
   → Cloud Function 시작 (§2.7: T2, T3 재계산)
2. B: T2 직접 수정 (다른 offset)
   → Firestore write 완료
3. A의 Cloud Function: T2 update 시도
   → LWW: A vs B? Conflict?
```

#### 결정

**Cloud Function transaction atomicity + Firestore Rules precondition**:

```javascript
// Pseudo-code: Cloud Function batch update
db.runTransaction { tx in
    // 1. Read current state (timestamp 캡처)
    let currentT2 = try tx.getDocument(T2Ref)
    let currentT3 = try tx.getDocument(T3Ref)
    
    // 2. Precondition: T2/T3가 예상 상태인지 확인
    if currentT2.updated_at != expectedT2UpdateTime {
        // Conflict: B가 이미 수정함
        throw ConflictError("T2 modified by other client")
    }
    
    // 3. Update batch (atomically)
    try tx.updateDocument(T2Ref, data: computedT2)
    try tx.updateDocument(T3Ref, data: computedT3)
}
```

**실패 시 (409 Conflict)**:
- Client: local cache 원복 (§2.7의 `.chainShiftConflict` Activity)
- UI: "누군가 다른 기기에서 수정했어요" 배너
- 사용자: 다시 shift 시도 가능

#### Acceptance

- Cloud Function: `before` 상태 캡처 후 `updated_at` precondition 검증
- **(Round 5)** Firestore Rules는 transaction precondition을 표현할 수 없다 — precondition 검증은 `commitChainShift` callable(서버) 전담이며, Rules는 필드 계약만 검증한다 (§5.3 Rule 3, firestore-data-model-contract.md "Rules가 하지 않는 항목"과 일치). 기존 "`allow write if transaction with precondition`" 표기는 폐기 → Appendix A.13
- Test: Concurrent T1 shift + B의 T2 direct update → conflict detect

---

### 2.8.4. Resubscribe Flow (기존 subscription 복구)

#### 문제

Guide 구독 해지 후 재구독 시:
- 기존 subscription restore? 새로 생성? 
- 기존 pending todo는 어디로?

```
Timeline:
- 2026-03: subscription 생성 → pending T1, T2, T3
- 2026-04: 구독 해지 (unsubscribed_at = 2026-04-01)
- 2026-05: 재구독 "이어서"
  → T1, T2, T3 복원?
  → 새로운 T4, T5는?
```

#### 결정

**Subscription deterministic ID 재활용 + conditional restore**:

```
subscription_id = "${guide_id}__${member_id}"  (deterministic)

Resubscribe "이어서":
  1. Query: subscription_id로 기존 subscription 조회
  2. 있으면: unsubscribed_at = nil (복구)
     - 기존 pending todo 유지
     - 새 규칙 기준 missing todo 생성 (2026-04-01 ~ 2026-05-01 범위)
  3. 없으면: 새 subscription 생성
     - 새 규칙 기준 모든 todo 새로 생성

Resubscribe "처음부터":
  1. 새 subscription 생성 (또는 기존 unsubscribed_at 초기화 후 reset)
  2. 기존 pending todo: 명시적으로 archive? 또는 orphan 유지?
     → 정책: "orphan 유지, 사용자가 수동 archive" (system cascade 금지)
```

#### Acceptance

- `subscription.unsubscribed_at` field 명시
- Resubscribe dialog: "이어서 (기존 항목 유지)" vs "처음부터 (새로 시작)" 명시
- Cloud Function (또는 SDK):
  - "이어서" 선택 → unsubscribed_at = nil, 새 todo batch create
  - "처음부터" 선택 → reset (기존 pending은 orphan)
- Test: 두 경로 모두 todo 중복 없음 확인

---

### 2.8.5. Guide Metadata Versioning (Anchor Field 변경)

#### 문제

Guide v1: anchor = schoolEntryDate
Guide v2: anchor = schoolEnrollmentApplyDate (다른 필드)

기존 pending todo는 v1 anchor 참조. v2 배포 시 AnchorRef 필드 자체 변경 필요.

```
문제: 
- Todo.anchor_ref.kind = "schoolEntryDate" (v1)
- Guide v2: anchor = "schoolEnrollmentApplyDate"
- ResolvedWindow 계산 실패 (kind mismatch)
```

#### 결정

**Guide 메타데이터에 `anchor_migration` 필드 추가**:

```json
{
  "guide_id": "elementary_prep",
  "version": "1.0",
  "anchor_kind": "schoolEntryDate",
  "---": "v2로 업그레이드 시"
},
{
  "guide_id": "elementary_prep",
  "version": "2.0",
  "anchor_kind": "schoolEnrollmentApplyDate",
  "anchor_migration": {
    "from": "schoolEntryDate",
    "to": "schoolEnrollmentApplyDate",
    "offset_adjustment": { "day": 7 }  // 신청일 → 입학일 대체
  }
}
```

**업그레이드 시 처리 (W4: Anchor Migration 규칙 명시화)**:

1. **마이그레이션 대상 식별** (critical guide라 가정):
   - Query: `subscription.guide_id == 해당 guide && guide_version < 2.0 && status ∈ {pending, done, skipped}`
   - 예외: archived todos는 제외 (30일 후 자동 hard delete 예정이므로 마이그레이션 의미 없음)

2. **anchor_ref 변환** (E3: Baseline Recalc):
   - 기존: `AnchorRef{owner_member_id: ..., kind: .birthDate}`
   - 신규: `AnchorRef{owner_member_id: ..., kind: .schoolEntryDate}`
   - 매칭 규칙: Guide JSON의 `anchor_migration.from` ↔ `anchor_migration.to` 필드로 매핑

3. **window_start / window_end 재계산**:
   - 신규 anchor_ref 기준으로 ScheduleRule 재적용 (새 anchor kind의 baseline 계산)
   - offset_adjustment 적용: `anchor_migration.offset_adjustment`가 있으면 새 window에 반영
     - 예: `offset_adjustment = {day: 7}` → window_end에 +7일 추가
   - **최종 ResolvedWindow** = baseline + offset_adjustment (새 anchor 기준)

4. **anchor_offset (사용자 편집) 유지**:
   - 기존 todo의 `anchor_offset` (shift_intent와 별개)는 **그대로 유지** (사용자 재조정 이력 보존)
   - 신규 window는 "신규 anchor baseline + offset_adjustment + 기존 anchor_offset" 조합으로 계산

5. **마이그레이션 UI 플로우**:
   - Confirmation dialog: "'{guideName}' 가이드가 업데이트되어 {N}개 예정 항목의 날짜가 변경될 예정입니다. 진행하시겠어요? [승인] [취소]"
   - [승인]: transaction에서 todos batch update + Activity 기록 + guide_version 갱신
   - [취소]: guide_version 유지, pending_upgrade_to 리셋 (유저가 나중에 재시도 가능)

6. **Activity 기록**:
   - `.guideMigrationApplied` action (1건) + `target_todo_ids`에 마이그레이션 대상 리스트
   - before_snapshot: 기존 anchor_ref, window_start, window_end, guide_version
   - after_snapshot: 신규 anchor_ref, 재계산 window_start, window_end, 신규 guide_version

#### Acceptance

- Guide JSON에 `anchor_migration` 정책 선택 (있음/없음)
- Cloud Function: Guide v2 배포 trigger 시 `anchor_migration` 규칙 읽고 적용
- Activity 기록: `.guideAnchorMigrated` (old anchor_ref, new anchor_ref)
- Test: migration 후 ResolvedWindow 정확한지 확인

---

## 3.0. Cascade Resumability & Activity Log Tracing [Policy #1] (Phase 1 CRITICAL Gap E8)

### 문제

사용자가 가족 멤버를 soft-delete하면 Policy #1 (Archive Cascade)이 멤버의 모든 Todo를 bulk archive한다. 10/20 Todos를 archive한 후 네트워크가 끊어진다. 클라이언트가 재시도하지만 진행 상황을 추적하지 않으므로 10개 Todo는 archived, 10개는 pending 상태로 남는다. Activity Log도 불완전하다.

**GDPR 준수 위험**: "right to be forgotten" (E5 계정 삭제)은 **완전한 cascade**를 요구하며, 부분 실행은 compliance 위반이다.

### 결정

#### 강화 정책: Policy #1 (Archive Cascade) & Policy #6 (Member Lifecycle)

**새 데이터 모델 필드**:

```swift
struct Activity {
    // ... 기존 필드
    // NEW for E8 solution:
    var cascade_id: String?                  // UUID; cascade의 모든 operation을 그룹핑
    var cascade_operation_index: Int?        // 0-based; cascade 시퀀스 내 위치
    var cascade_status: CascadeStatus?       // pending / succeeded / failed_retriable / failed_permanent
}

enum CascadeStatus: String {
    case pending              // 대기 중, 아직 sync 안 됨
    case succeeded            // 서버 확인됨
    case failed_retriable      // 일시적 에러; 재시도 가능
    case failed_permanent      // 영구적 에러; 수동 개입 필요
}

// NEW: Cascade Resume Queue (local client-side, Firestore에 persist하지 않음)
struct CascadeTask {
    var cascade_id: String
    var operation_index: Int
    var action: CascadeAction               // archive, delete 등
    var target_ids: [String]                // 영향을 받는 Todo/Member ID들
    var status: CascadeStatus = .pending
    var retry_count: Int = 0
    var created_at: Date
}
```

**정책 규칙**:

1. **Cascade 식별 및 그룹핑**:
   - Cascade를 시작하는 모든 작업(Member soft-delete, unsubscribe)이 고유한 `cascade_id` (UUID)를 생성한다.
   - Cascade의 일부로 생성되는 모든 Activity 레코드는 같은 `cascade_id`를 공유한다.
   - 예: Member soft-delete cascade C1이 `cascade_id = "abc-123"`을 생성하면, 20개 Todo archive는 각각 `cascade_id = "abc-123"`로 태그된 20개의 Activity 레코드를 생성한다.

2. **복구 메커니즘 (Resumability)**:
   - 클라이언트가 로컬 **Cascade Resume Queue** (메모리 또는 SQLite, Firestore에 sync하지 않음)를 유지한다.
   - Cascade 시작 시: 모든 operation을 queue에 추가하고 status = `.pending`으로 설정.
   - 각 operation이 성공적으로 sync되면: Activity Log에서 status = `.succeeded`로 표시.
   - 네트워크 에러 발생 시:
     - Operation을 status = `.failed_retriable`로 표시.
     - Cascade queue를 일시 중지.
     - 네트워크 복구 시: 첫 번째 `.pending` 또는 `.failed_retriable` operation부터 queue를 재개.
     - **멱등성 보증**: 이미 성공한 operation을 재적용하는 것(Firestore Doc의 `updated_at` timestamp로 판정)은 LWW 하에서 안전 — Todo가 이미 archived되어 있으면 archive를 재적용해도 no-op이다.

3. **Cascade 구성 안전성** (O1-O15 Overlaps):
   - 여러 cascade가 충돌할 수 있을 때(예: Member soft-delete C1이 unsubscribe C3와 겹침), **Activity Log가 순서 보증을 제공**: Cascade는 `cascade_id` 생성 timestamp로 순서가 정해진다. 순서대로 replay하면 결정론적 결과를 보장한다.
   - **Active Member Guard** (O7, O10 overlap): Soft-delete된 멤버의 cascade가 active 멤버의 cascade와 겹치면, Activity Log sequencing + Firestore LWW는 한 cascade가 완전히 완료된 후에 다른 cascade가 시작하도록 보장한다.

4. **모니터링 & 알림**:
   - 클라이언트가 cascade 진행 상황을 로깅: "C1-Member-Delete: 10/20 operations synced".
   - Cascade status = `.failed_retriable`이 5분 이상 지속되면: **Debug 배너** ("Archiving in progress… stuck. Please check connection.")
   - Cascade가 최대 재시도(3회)에 도달하면: status = `.failed_permanent`로 표시, analytics에 escalate (data integrity incident).

#### 수용 기준

- ✅ Member soft-delete cascade가 Activity Log에서 고유한 `cascade_id` 생성
- ✅ 각 cascading Todo archive는 같은 `cascade_id` + sequential `cascade_operation_index`로 태그됨
- ✅ Cascade 중 네트워크 에러: Queue가 `.failed_retriable`로 표시되고 일시 중지됨
- ✅ 네트워크 복구: Resume queue가 첫 번째 pending operation부터 계속됨
- ✅ 이미 archived된 Todo 재적용 (멱등성): Firestore Batch가 기존 archive 상태를 감지하여 중복 레코드 없음
- ✅ Activity Log: Cascade_id로 태그된 N개 operation이 모두 succeeded 상태로 표시됨 (recovery 후)
- ✅ Integration test: Member soft-delete 중 시뮬레이션된 네트워크 drop (E8-001)
- ✅ Compliance test: 여러 네트워크 interruption이 있어도 계정 삭제(E5) cascade가 100% 완료됨

#### 패턴 조합 정책: Cascade 진행 중 Undo 차단 (E8 + D4)

**상황**: Member/Family delete cascade 진행 중(cascade_status ∈ {pending, failed_retriable})에 사용자가 [복구] 버튼을 누름

**정책**: Cascade 진행 중 Undo 불가
- cascade_status = pending 또는 failed_retriable이면 archive된 Todos의 [복구] 버튼 비활성화
- 또는 UI 메시지: "삭제가 진행 중입니다. 완료 후 개별 복구 가능합니다."
- Resume queue가 마지막 operation 완료(cascade_status = succeeded)한 후에야 Undo 허용
- **이유**: 부분 복구되면 cascade 재시작 시 데이터 불일치 (GDPR compliance 위반 risk)

**구현**: cascade_status 조회 → UI에서 [복구] 버튼 활성화 조건으로 검증

---

## 3.1. Account Deletion Cascade Completeness & GDPR Verification [Policy #1 & #6] (Phase 1 CRITICAL Gap E5)

### 문제

사용자가 계정 삭제를 요청한다. Policy #6 (Member Lifecycle)이 multi-member cascade C2 (모든 멤버의 데이터 hard-delete)를 트리거한다. Member A 삭제 후(20개 operation), 가족에도 Member B(15개 operation)가 있다. B 삭제가 5개 operation만 진행된 후 실패하면, 요청이 완료된 것처럼 보이지만 10개의 orphaned Todos/subscriptions이 남는다. 사용자 데이터가 완전히 삭제되지 않는다. GDPR "right to be forgotten" 위반.

### 결정

#### 강화 정책: Policy #6 (Member Lifecycle) + Cascade 완전성 검증

**새 데이터 모델 필드**:

```swift
struct FamilyMember {
    // ... 기존 필드
    // NEW for E5 solution:
    var deletion_requested_at: Timestamp?    // 삭제 초기화 표시 (아직 deleted 아님)
    var deletion_verified_at: Timestamp?     // 삭제 후 검증 완료
    var deletion_verification_hash: String?  // 삭제된 데이터 snapshot의 SHA-256 hash (audit용)
}

// Audit Log (Activity Log와 별개, compliance용):
struct DeletionAuditRecord {
    var deletion_request_id: String          // UUID; 전체 삭제 요청 추적
    var member_id: String
    var family_id: String
    var initiated_by: String                 // 삭제를 요청한 memberId
    var initiated_at: Timestamp
    var cascade_id: String                   // Activity Log cascade와 링크
    
    // 삭제 검증:
    var deletion_completed_at: Timestamp?
    var verification_results: VerificationResults
    var compliance_status: ComplianceStatus  // pending / verified / failed
}

enum VerificationResults {
    case complete(
        todos_deleted: Int,
        subscriptions_deleted: Int,
        members_deleted: Int,
        verification_hash: String
    )
    case incomplete(
        todos_deleted: Int,
        todos_remaining: Int,
        subscriptions_deleted: Int,
        subscriptions_remaining: Int
    )
    case error(message: String)
}

enum ComplianceStatus: String {
    case pending
    case verified         // ✅ GDPR 준수 삭제 확인됨
    case failed           // ❌ 불완전; 수동 개입 필요
}
```

**정책 규칙**:

1. **삭제 요청 초기화**:
   - 사용자가 계정 삭제를 요청 → 서버가 `compliance_status = .pending`인 DeletionAuditRecord를 생성.
   - Parent family Member에 `deletion_requested_at = now` 설정 (삭제 표시, 아직 hard delete는 하지 않음).
   - 확인 다이얼로그 표시: "모든 가족 데이터가 영구 삭제됩니다 (N Todos, M subscriptions). 이는 취소할 수 없습니다."

2. **Cascade 완전성 (Multi-Member C2)**:
   - 가족 삭제는 **모든 active 멤버**(삭제 요청자만 아님)를 터치한다.
   - Deletion cascade C2가 단일 `cascade_id`를 생성하며, operation은 순차적으로 진행:
     - Phase 1: 모든 멤버를 soft-delete (`status = archived`, `deletion_requested_at` 설정).
     - Phase 2: 모든 멤버의 모든 Todos 삭제.
     - Phase 3: 모든 멤버의 모든 GuideSubscriptions 삭제.
     - Phase 4: 모든 멤버 레코드 hard-delete.
   - **원자성 의미**: 모든 phase가 성공하거나 cascade가 rollback (Firestore Batch atomic semantics).
   - 네트워크 실패 시: Resume queue (§3.0 Cascade Resumability)가 completion까지 계속됨.

3. **삭제 후 검증** (Compliance 검증):
   - Cascade가 status = `.succeeded`로 완료된 후:
     - 서버가 검증 쿼리를 실행: 모든 삭제된 멤버의 remaining Todos/Subscriptions 개수 카운트.
     - Count == 0이면 → `compliance_status = .verified`, snapshot hash 기록.
     - Count > 0이면 → `compliance_status = .failed`, orphans 로그, operator에 escalate.
   - VerificationResults를 DeletionAuditRecord에 저장 (audit trail용, immutable).
   - `deletion_verified_at = now` 설정 (삭제가 legally complete된 timestamp).

4. **Cascade Resume 통합** (E8과 공유):
   - E5 cascade는 **E8과 동일한 resume queue mechanism** 사용 — 중복 구현 불필요.
   - DeletionAuditRecord는 Activity Log의 `cascade_id`를 통해 완전한 추적성 제공.
   - Resume queue가 cascade 중 네트워크 실패 처리 (A의 20개 operation sync, B의 15개 중 5개 후 실패 → resume은 operation 6부터 계속).

5. **삭제 검증 Hash**:
   - 삭제 시작 전: 모든 대상 데이터의 SHA-256 hash 계산:
     ```
     hash(sorted_todo_ids + sorted_subscription_ids + member_ids)
     ```
   - 삭제 후: 남은 데이터에서 같은 hash 재계산 (empty여야 하며, hash mismatch면 감지).
   - DeletionAuditRecord에 original hash 저장 (audit trail: 무엇을 대상으로 했는지 증명).

6. **Activity Log + Compliance Audit**:
   - Activity Log: `.memberHardDeleted` action이 cascade 형태로 정상 진행 (각 Todo 삭제에 대한 Activity 레코드), `cascade_id`로 태그됨.
   - Compliance Audit: Separate immutable DeletionAuditRecord (Activity Log 제외) — 법적 보관(7-10년).
   - 둘 다 `deletion_request_id` + `cascade_id`를 통해 완전한 추적성 제공.

#### 수용 기준

- ✅ Members A, B, C가 있는 가족 → deletion_request가 `compliance_status = .pending`인 DeletionAuditRecord 생성
- ✅ Cascade C2가 모든 멤버의 데이터를 원자적으로 삭제 (모든 phase 성공)
- ✅ Cascade 후 검증: A, B, C의 remaining Todos/Subscriptions 개수 = 0
- ✅ DeletionAuditRecord 업데이트: `compliance_status = .verified`, `deletion_verified_at = now`, `deletion_verification_hash` 값 채워짐
- ✅ Orphan 감지: 5/20 Todos 남음 → `compliance_status = .failed`, VerificationResults에 불완전한 개수 표시
- ✅ Activity Log: 모든 member + todo deletion action이 같은 `cascade_id` + sequential `cascade_operation_index`로 태그됨
- ✅ Audit Log: DeletionAuditRecord immutable, 10년간 보관 (Firestore Rules TTL과 별개)
- ✅ Hash 검증: Pre-deletion hash ≠ post-deletion hash가 데이터 실제 제거 증명
- ✅ Integration test: Mid-cascade 네트워크 실패가 있어도 multi-member 계정 삭제 (E5-001)
- ✅ Compliance audit: DeletionAuditRecord가 삭제 후 verified 상태 올바르게 표시

---

## 3.2. Offline Sync Queue with Operation Ordering [Policy #4] (Phase 1 HIGH Gap D4)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-100, SR-101, SR-102
### 문제

사용자가 offline 상태에서 Undo를 수행한다. 클라이언트가 timestamp를 비교하는 LWW를 사용하기 때문에, 클라이언트의 clock skew나 시간 역행으로 인해 Undo operation의 순서가 뒤바뀔 수 있다. 예: 사용자가 "편집 → Undo"를 수행했으나 network sync 시 "Undo → 편집" 순서로 적용되어 Undo가 무효화된다.

**근본 원인**: Policy #4 (Offline Sync)가 LWW (timestamp 기반)만 사용하며, 같은 device 내 operation sequence를 보존하지 않음.

### 결정

#### 강화 정책: Policy #4 (Offline Sync) + FIFO Queue

**새 데이터 모델 필드**:

```swift
struct TodoWriteOperation {
    // ... 기존 필드
    // NEW for D4 solution:
    var local_seq_num: Int              // Client-generated sequence number (monotonically increasing per device)
    var device_id: String               // Device identifier (e.g., UUID)
}

struct Activity {
    // ... 기존 필드
    var operation_sequence: Int?        // Server-assigned sequence for audit trail
    var device_id: String?              // Identifies which device sent the write
}
```

**정책 규칙**:

1. **FIFO Sync Queue (Client-side)**:
   - 모든 offline write가 로컬 queue에 추가될 때, `local_seq_num`을 monotonically 증가시키며 할당.
   - Example: Edit (seq=1), Undo (seq=2), Pin (seq=3) → 순서대로 queue 저장.
   - Network 복구 시: queue를 순서대로 sync.

2. **Server-side Operation Sequencing**:
   - 각 write 요청에 `local_seq_num` + `device_id` 포함.
   - Server: 같은 device_id에 대해 `local_seq_num` 오름차순으로 operation 적용.
   - Conflict 감지: 들어온 operation의 `local_seq_num < server가 마지막으로 본 seq_num`이면 out-of-order → Activity Log 기록 후 discard (이미 적용됨).

3. **Activity Log Recording**:
   - 각 operation 적용 시: `operation_sequence` = server-assigned sequence 기록.
   - `device_id` = write 출처 device 기록.
   - Offline undo race 감지 시: Activity action `.offlineSyncConflict` 생성.

4. **Idempotency & Fallback**:
   - Out-of-order operation detected → client re-sync (마지막 성공한 seq_num 이후부터).
   - Server log는 audit trail로 보존 (나중에 "뭐가 됐는데?" 추적 가능).

#### 수용 기준

- ✅ Offline 상태에서 Edit (seq=1) → Undo (seq=2) → Online sync
- ✅ Server: Edit, 그 다음 Undo 순서대로 적용 (LWW timestamp가 아닌 seq_num 기준)
- ✅ Clock skew 시나리오: Undo의 server timestamp가 Edit보다 이전이어도 seq_num 순서 보장
- ✅ Out-of-order operation 감지 시 Activity Log `.offlineSyncConflict` 기록
- ✅ Client re-sync: 마지막 성공한 seq_num 이후 operation부터 재시도
- ✅ Undo atomicity: sequence ordering으로 보장 (timestamp skew에 불변)
- ✅ Integration test: Offline undo race (D4-001)

---

### 3.2-bis. Offline Sync + Guide Migration Operation Ordering [Policy #4 + #8] (Pattern Combination W4+D5)

#### 문제

사용자가 offline 상태에서 todos를 편집한 후, 동시에 서버가 Guide를 업그레이드하여 anchor_migration이 필요해진다. 클라이언트가 온라인 복구 시, offline todos의 sync와 anchor_migration 중 어느 것이 먼저 적용되는지에 따라 todo의 예정 날짜가 달라질 수 있다.

**시나리오**:
- 사용자 offline 상태: Edit todo (anchor_ref 유지됨, local_seq_num=1)
- 서버: Guide v1→v2 업그레이드 (anchor_migration 필요)
- 온라인 복구: offline todos sync 먼저 할 것인가, anchor_migration 먼저 할 것인가?

**근본 원인**: Policy #4 (Offline Sync)와 Policy #8 (Guide Migration)의 실행 순서가 미명시되어 있음.

#### 결정

**정책 규칙: Offline Sync → Guide Migration 순서 보장**

1. **Client-side Sync 우선**:
   - 온라인 복구 시: 먼저 로컬 sync queue의 모든 operation을 `local_seq_num` 순서대로 적용.
   - 예: Edit (seq=1) → Undo (seq=2) → Pin (seq=3) 순서로 모두 서버 commit.
   - Activity Log: `.offlineSyncCompleted` action 기록 (cascade_id와 함께, 모든 operation 완료 표시).

2. **Sync 완료 후 Migration 적용**:
   - Server: Offline sync queue 모든 operation이 성공한 후, **별도 phase**에서 anchor_migration 판별.
   - Migration needed: `subscription.guide_version < latest_guide_version && pending_upgrade_to != nil` 감지.
   - 만약 sync 과정에서 todo status 변경이 있었으면 (예: pending→done), migration 대상 재필터링.
   - **원자성**: 최종 todo snapshot (sync 후 상태)에 migration 적용.

3. **Migration 적용 시 기준**:
   - Migration decision은 **sync 완료 후 현재 todo 상태**를 기준으로 판단.
   - 예: offline 중 "Edit, Undo, Pin"을 모두 적용한 후의 최종 상태로부터 migration 계산.
   - Anchor change: `AnchorRef{kind: schoolEntryDate}` → `AnchorRef{kind: schoolEnrollmentApplyDate}` 변경 (migration rule 기준).
   - Window recalculation: 신규 anchor 기준으로 ResolvedWindow 재계산.

4. **Activity Log 순서**:
   - Phase 1: `.offlineSyncCompleted` (모든 offline operation 끝)
   - Phase 2: `.guideMigrationApplied` (anchor_ref, window 변경 기록)
   - 둘 다 동일 family/subscription 기준으로 순차 Activity.

5. **Conflict Resolution**:
   - Migration 과정 중 새로운 sync 요청이 들어올 수 있음 → cascade_id + cascade_operation_index로 멱등성 보장.
   - Sync 도중 guide version 업그레이드 감지 시 → Activity `.guideVersionChanged` 기록하되, 이미 진행 중인 sync queue는 interruption 없이 완료.

#### 수용 기준

- ✅ Offline 상태: Edit (seq=1) → Guide v2 업그레이드 신호 수신 (not synced yet)
- ✅ 온라인 복구: Edit (seq=1) 먼저 적용, Activity `.offlineSyncCompleted` 기록
- ✅ Sync 완료 직후: anchor_migration 판별 (pending todo 여전히 있는가?)
- ✅ Migration 적용: 최종 todo 상태 기준으로 anchor_ref 변경 + window recalculate
- ✅ Activity Log: `.offlineSyncCompleted` → `.guideMigrationApplied` 순서 명확
- ✅ Cascade idempotency: sync + migration 중 네트워크 실패 후 재시도 시 중복 적용 방지
- ✅ Integration test: Offline sync + guide migration (W4+D5-001)

---

## 3.3. Guide Version Locking at Resubscribe [Policy #8 & #10] (Phase 1 HIGH Gap W4)

### 문제

사용자가 Guide 재구독 다이얼로그를 열어놓은 상태에서, 서버가 Guide를 v1→v2로 업데이트한다 (예: min-interval 규칙 변경). 사용자가 "Reset"을 클릭하면, 시스템이 최신 v2 규칙을 사용하여 todos를 생성한다. 하지만 사용자는 v1 규칙 정보를 바탕으로 결정했으므로 의료 안전 위험이 생긴다 (권장되는 최소 간격이 달라짐).

**근본 원인**: Policy #2 (Subscription), #8 (Baseline Recalc), #10 (Resubscribe)이 resubscribe flow 중 guide version을 잠그지 않음.

### 결정

#### 강화 정책: Policy #2, #8, #10 (Version Locking at Resubscribe)

**새 데이터 모델 필드**:

```swift
struct GuideSubscription {
    // ... 기존 필드
    // NEW for W4 solution:
    var resubscribe_locked_guide_version: Int?    // Version locked when resubscribe dialog opened
    var version_mismatch_detected_at: Timestamp?  // If guide was updated during dialog
    var version_applied_at: Timestamp?            // When C4/C5 cascade actually applied version
}

struct Activity {
    // ... 기존 필드
    var guide_version_used: Int?                  // Version applied (for audit)
    var guide_version_available: Int?             // Latest version at time of action
}
```

**정책 규칙**:

1. **Version Locking at Dialog Open**:
   - 사용자가 Guide 재구독 다이얼로그를 열 때: `resubscribe_locked_guide_version = 현재 guide version` 저장.
   - Reset/Resume 다이얼로그가 열려있는 동안 guide가 v2로 업데이트 → `version_mismatch_detected_at = now` 세팅 (숨겨진 상태).

2. **Version Mismatch Detection & UI**:
   - Reset/Resume 선택 직전: 
     - `latest_version > resubscribe_locked_guide_version` 확인.
     - True이면 → 사용자에게 UI 알림: **"가이드가 업데이트되었습니다. 변경사항 확인?"** 
     - Button options: `[확인하기]` (changelog 표시) or `[그대로 진행]` (locked version 사용).

3. **Changelog Display (Optional)**:
   - User가 `[확인하기]` 클릭 → Changelog 표시:
     ```
     v1: min_interval = 4주
     v2: min_interval = 3주 (변경사항)
     ```
   - Major version bump (의료 규칙 변경) 감지 시 경고 배지.

4. **Cascade with Locked Version**:
   - C4 (Reset cascade) / C5 (Resume cascade): `resubscribe_locked_guide_version` 사용하여 Todos 생성.
   - 최신 version 무시하고 locked version의 rules 적용.
   - Activity Log: `guide_version_used = locked_version`, `guide_version_available = latest_version` 기록.

5. **Medical Safety**:
   - Major version bump (min_interval/baseline 변경) detected → 자동 경고.
   - User의 선택을 존중 (locked version으로 진행하거나, changelog 보고 다시 결정).

#### 수용 기준

- ✅ 사용자가 재구독 다이얼로그 열기 → `resubscribe_locked_guide_version = 현재 version` 저장
- ✅ Dialog 열려있는 동안 guide v1→v2 업데이트
- ✅ Reset/Resume 선택 직전: Version mismatch 감지 → UI 알림 표시
- ✅ User `[확인하기]` → Changelog 표시 (v1→v2 변경사항)
- ✅ User `[그대로 진행]` → C4/C5 cascade가 locked v1 규칙 사용하여 Todos 생성
- ✅ Activity Log: `guide_version_used`, `guide_version_available` 모두 기록
- ✅ Medical rule 변경 감지: 경고 배지 표시
- ✅ Todos 생성 후 검증: 생성된 todos가 v1 rules 적용 확인
- ✅ Integration test: Version-aware resubscribe (W4-001)

---

## Appendix A. 버려진 아이디어 / 중간 논의 (전체 아카이브)

결정과 분리하여 사고 흐름을 보존한다.

### A.1. 커스텀 Todo UX 초안 (B + D 조합)

커스텀 Todo 추가 화면의 "Guide 선택 → None일 때만 Member 노출" 솔루션에 대한 에지 케이스 분석에서 시작됨.

- **A. 진입 분기**: +버튼 → 가이드 항목 / 자유 할 일 시트. 탭 1회 추가 부담.
- **B. Member 항상 표시 + Guide 선택 시 잠금**: "이 가이드는 ◯◯의 일정입니다" lock 아이콘. 컨텍스트 가시성 유지.
- **C. Member 우선**: Member → Guide 순. 모든 케이스에 멤버 선택 강제.
- **D. 컨텍스트 prefill**: 필터/카테고리 뷰에서 +면 컨텍스트 prefill.

**B+D 권장** 상태에서 사용자가 **"Guide member = anchor 참조"** 프레이밍을 제공 → 16개 에지 케이스 중 대부분이 새 프레이밍으로 자연 소멸. UI 구현은 보류 (데이터 정책 우선).

### A.2. Guide member immutable 논의

"Guide member 변경 → 커스텀 Todo 이동"을 원천 차단하려는 시도:

- **옵션 1. 완전 immutable**: 재생성 강제 (데이터 파괴적)
- **옵션 2. 완료 전까지만 변경 가능**: 실수 교정 여지 + 통계 오염 방지
- **옵션 3. 24시간 쿨다운**: "3일 후 깨달음" 케이스 대응 불가
- **옵션 4. 잠금 + 명시적 해제**: UX 깊이로 실수 방지

→ **"Guide member = anchor source"** 프레이밍으로 논의 자체가 재정의됨. 텍스트 오염/통계 왜곡/알림 재등록이 모두 **담당자 필드(assignee) ≠ anchor member** 분리로 자연 소멸. 최종적으로 schedule_rule + subject + anchor 삼분법으로 해결 (2.1, 2.7).

### A.3. 사용자 의도 분류: 상대 vs 절대

사용자가 Todo를 수동으로 밀었을 때 그 의도가 상대적인가 절대적인가에 대한 논의:

- shiftWithChain → 상대 의도 (체인 동반)
- shiftSolo → 둘 다 가능 (relativeOffset or pinned)

이 구분이 2.3의 3-pattern 프레임워크로 구체화됨.

### A.4. chain 전파 범위

초기안들:

- 🅐 완전 독립 (뒤 Todo 불변)
- 🅑 자동 chain shift (shiftWithChain 재도입)
- 🅒 하이브리드 (shift_intent=.none인 것만 자동)

사용자 반례로 🅒 기각 → **3-pattern 다이얼로그로 사용자에게 선택 위임**으로 착지.

### A.5. chainParent 필드 도입 검토

예방접종 간격 보장을 위해 `chainParent: TodoID?` 명시 참조를 둘지 논의. 참조 무결성 비용 + 유연성 저하로 기각 → `ScheduleRule.min_interval_from_previous: DateComponents?` 독립 저장 + 재조정 시점 validation으로 해결.

### A.6. pinned 구조 선택

- 🅐 `.pinned(start, end, precision)` 원자 튜플
- 🅑 `.pinned(start, end)` + 별도 `Todo.precision`

"precision만 따로 바꾸는" 구체 시나리오 부재로 🅐 확정.

### A.7. Member 관련 초안 (기각)

- Child `subscribedGuides` 중첩 → Family 레벨 컬렉션으로 승격 (2.6)
- `subject_member_id` "family"/"undetermined" 센티넬 문자열 → `SubjectKind` enum + nullable `subject_member_id` 2필드 구조로 변경 (2.7)
- 단일 `subject_member_id: String?` (nil = 가족 전체) → "가족 전체"와 "미정"이 같은 nil로 표현되어 의미 충돌 → `SubjectKind`로 분리 (2.7)
- "가족 전체" 가상 Member 등록 → 부자연스러워 기각
- `Member.isChild: Bool` 플래그 → Extended 추가 필요로 `MemberRole` 3-enum으로 확장 (2.7)
- Anchor = `Child.birthDate` 직접 런타임 참조 (별도 필드 없음) → Phase 2 다른 AnchorKind 대응 위해 `AnchorKind` + `MemberAnchor` + `AnchorRef` 3-계층으로 재설계 (2.7)
- assignee/watcher/visibleTo → "모두 관리자" 전제로 전체 제거 (2.7)

### A.8. 과거 window 처리 대안

- 🅑 자동 오늘로 이동 (auto-reschedule) → 사용자 의도 존중 원칙 위배
- 🅒 자동 완료 (`.autoCompleted`) → 의료적으로 위험 (예방접종 놓침을 "완료"로 기록)
- 🅓 확인 다이얼로그 → anchor 정정 1회가 대량 확인창으로 이어짐
- 🅐 **그대로 두고 Rescheduling 패널로 라우팅** (확정, 2.3)

### A.9. 가족 동시 편집 검토

- 🅑 Optimistic Concurrency (version 필드) → UX 마찰 큼, Phase 1 과설계
- 🅒 Field-level merge → 이득 제한적
- 🅐 LWW + Activity Log (확정, 2.4)

### A.10. Guide 제거 시 Todo 처리 초안

- 🅐 pending만 archive, done 유지 (확정)
- 🅑 전체 archive (done 포함) → 과한 삭제
- 🅒 각 Todo 개별 처리 → 사용자 부담
- 🅓 확인 다이얼로그 → Phase 2

### A.11. UI 표시 방안 (전부 보류)

- 3지선다 다이얼로그 vs 2단계 플로우
- Pinned 시각 표시 아이콘
- 재편집 시 초기값 표시 방식
- 프리셋 탭(오늘/내일/이번주 등) 원터치 구현
- 사용자 피드백 UX (silent / toast / summary / diff) — #6 보류. 단 anchor 재계산 가시화는 (Round 5) §2.2 "재계산 가시화" Rescheduling 라우팅으로 데이터 모델 레벨 확정 (패널 레이아웃·표시 방식은 여전히 §4.1)

### A.12. Min-interval write-time enforcement 계열 초안 결정 (Round 5에서 폐기)

§2.3 "Min-interval 검증 모델 (Round 5)"로 일괄 대체된 결정들:

1. **위반 시 hard block** — "위반 시 hard block + 가능한 최소 날짜 제안", M8 항목 3~4 "영향받은 Todo 본인(pending)만 재검증 + hard block + 가능한 최대 shift 범위 제안", "의료 간격은 hard block. 경고만 띄우고 저장 허용하면 실질적 안전 장치가 되지 못함", chain shift = hard block / revert = dialog 이원 정책. 구현도 이를 따랐다 (클라이언트 `ScheduleIntervalValidator.validate` throw, `commitChainShift`의 `reason: "min_interval"` 거부). **폐기 이유**: ① 트리거가 "이동한 Todo 본인"뿐이라 predecessor solo shift 시 successor 위반 무검증 (DTaP 1차를 2차 뒤로 밀면 순서 역전 통과), ② 클라이언트 게이트 = 오프라인 stale 데이터 기준, 서버 게이트 = 해당 operation chain scope 한정 → 어느 쪽도 완결 불가하며 두 부모의 오프라인 병합 경로(§2.4-bis, §3.2)는 원리적으로 우회, ③ 내구 큐(`operations`)에서 거부 = 이미 일어난 의료 사실의 기록이 rejected operation으로 유실 — 게이트가 실제로 막는 유일한 대상은 의사 판단대로 수행하고 정직하게 기록하려는 부모.
2. **§5.3 #2 Rules `canShiftWithMinInterval` Phase 2 이중화 계획** — 폐기. Rules는 구조 검증(`status == 'pending'`)만 유지하고, 간격 검증은 어떤 레이어의 write 게이트도 아님.
3. **min-interval "previous" 후보의 status 무구분** (M8 항목 2 초안 "M2 규칙 그대로 — status 구분 없음") — `.skipped`는 비발생 선언이므로 그 계획상 날짜를 간격 기준점으로 쓰는 것은 정의 불가 (phantom 날짜 기준 판정, 3자 독립 리뷰 동일 지적 수렴). M2 상태 필터(`status ∈ {pending, done}`) + skipped/archived 제외 + previous 부재 시 `unknown`으로 대체.
4. **첫 Todo min-interval 자동 통과** — 암묵 전제(앱의 첫 Rule Todo = 실제 접종 이력의 첫 차수)의 반례: 대다수 사용자는 시퀀스 중간에 앱 설치. 이전 차수는 앱 밖에서 접종되어 predecessor 데이터가 없고, 이때 자동 통과는 **거짓 안전 신호** → `unknown`("간격 확인 불가" 배지, 온보딩 훅)으로 대체.

### A.13. Chain shift 원자성 표기 정리 (Round 5)

- 🅐 클라이언트 직접 write + "Firestore Batch/Transaction (all-or-nothing)" 병기 (§2.4 구표기), "편집된 todo들을 하나의 transaction으로 업로드" (§2.7 Round 3 결정 1 구표기) → **기각**: 구현이 `commitChainShift` Cloud Functions callable(서버 측 `runTransaction` + `updated_at` precondition + `operation_id` 멱등 replay)로 확정되며 클라이언트 직접 write 경로 자체가 소멸 (firestore-data-model-contract.md, `functions/src/firestore-adapter.js`)
- 🅑 클라이언트 runTransaction + OCC 자동 retry 최대 5회 (§2.7-bis M9 구표기) → **기각**: 서버 callable은 precondition 불일치 시 retry 없이 즉시 `.chainShiftConflict`로 실패시키고, 재시도는 사용자 판단(§2.7 Round 3 UI 정책)에 위임
- 🅒 성공 시 Activity "각 todo별" 기록 (§2.7 Round 3 결정 1 경로 1 구표기) → **기각**: `.todoShifted` 1건 + `target_todo_ids` N개로 확정 (§2.7-bis Acceptance·구현 일치)
- 🅓 "Firestore Rules: `allow write if transaction with precondition`" (§2.8.3 구 Acceptance) → **기각**: Rules는 transaction precondition을 표현할 수 없음. precondition은 callable 전담, Rules는 필드 계약만 검증 (§5.3 Rule 3)

### A.14. Calendar "항상 .gregorian" 고정 표현 (Round 5에서 파생 접근자로 재정식화)

§2.1 (3)의 종전 표현: "**Calendar**: 항상 `.gregorian`. 사용자 device가 이슬람력/불기/일본 연호여도 내부 계산은 그레고리안 고정."

재정식화 이유: "항상 `.gregorian`"은 §5 스냅샷의 `ScheduleRule.calendar` 필드 존재, Precision 주석의 Phase 2 음력 후보("음력 n주"), master-document의 `.chinese`(추석/설날) 요구와 상충. Round 5에서 지명 규칙을 `calendar(t) = schedule_rule?.calendar ?? .gregorian` 파생 접근자로 재정식화 — Phase 1 실동작(validator가 `.gregorian`만 허용)은 동일하게 유지하고, device 달력 차단 원칙은 그대로 승계.

---

## 4. 미결 사항 (다음 세션)

### 4.1. UI 정책 트랙 (#6 및 관련)

- 3-pattern 다이얼로그의 UI 구현 (3지선다 vs 2단계 vs 2지선다×"이후 일정도 같이 밀기" 체크박스). (Round 5) 데이터 시맨틱은 §2.3 "패턴 ③ 본인 intent 확정"으로 고정 — 어떤 UI 구성을 택해도 ③의 본인 intent는 chain 규칙 유도값. ②+체크박스 조합(본인 pinned + chain 전파)을 노출하려면 `applyShiftWithChain`에 intent 파라미터 추가가 선행 조건
- Pinned 시각 표시
- 프리셋 탭 (오늘/내일/이번주/다음주/다음달) 원터치 UX
- 사용자 피드백 UX (silent / toast / summary / diff)
- Rescheduling 패널 레이아웃
- (Round 5) min-interval pair 술어 배지 노출 (violated/unknown 구분 표시) 및 해소 유도 UX — `unknown`은 "간격 확인 불가" 표시 + 이전 접종 기록 입력을 유도하는 온보딩 플로우 (§2.3 "Min-interval 검증 모델"). 기록 역전 시 확인 dialog 권장
- 대량 영구삭제 UI (규모별 확인 단계)
- Export 기능 (PDF/JSON)

### 4.2. Firestore Rules (#15)

Phase 1 데이터 모델 보안 정책. 모든 write/delete 작업에 대한 권한 검증, 불변식 enforcement, cascade 원자성을 보장.

#### 기본 원칙

- **Principal**: `request.auth.uid` (Firebase Auth 사용자)
- **Scope**: Family 단위 (모든 컬렉션이 `family/{familyId}` 하위)
- **Access Control**: Parent member 소속 검증 → 해당 family의 모든 리소스 접근 가능
- **Invariants**: Client 계약 (§2.1, §2.5)를 서버 수준에서 강제

#### Rule 1: Family 접근 제어 (기본)

```
match /family/{familyId} {
  // Read: 해당 family의 모든 members에 대한 read 허용
  allow read: if isParentInFamily(familyId, request.auth.uid);
  
  // Write: Parent member만 수정 가능
  allow update: if isParentInFamily(familyId, request.auth.uid)
    && !hasArchivedParent(familyId);  // Archived member는 데이터 수정 불가
}

match /family/{familyId}/members/{memberId} {
  allow read: if isParentInFamily(familyId, request.auth.uid);
  
  // Write: Parent only
  allow update: if isParentInFamily(familyId, request.auth.uid)
    && canModifyMember(memberId);  // Archived → active 전환 금지
  
  allow delete: if isParentInFamily(familyId, request.auth.uid);
}

match /family/{familyId}/todos/{todoId} {
  allow read: if isParentInFamily(familyId, request.auth.uid);
  
  // Create: Parent only
  allow create: if isParentInFamily(familyId, request.auth.uid)
    && validateTodoInvariants(request.resource.data);
  
  // Update: Parent + 불변식 검증
  allow update: if isParentInFamily(familyId, request.auth.uid)
    && validateTodoInvariants(request.resource.data)
    && !isArchivedTransitionForbidden(resource.data, request.resource.data);
  
  allow delete: if isParentInFamily(familyId, request.auth.uid);
}

match /family/{familyId}/guideSubscriptions/{subscriptionId} {
  allow read: if isParentInFamily(familyId, request.auth.uid);
  
  allow create: if isParentInFamily(familyId, request.auth.uid);
  allow update: if isParentInFamily(familyId, request.auth.uid);
  allow delete: if isParentInFamily(familyId, request.auth.uid);
}

match /family/{familyId}/activities/{activityId} {
  allow read: if isParentInFamily(familyId, request.auth.uid);
  allow create: if isParentInFamily(familyId, request.auth.uid);
  allow list: if isParentInFamily(familyId, request.auth.uid);
}

match /family/{familyId}/deletionAuditRecords/{recordId} {
  // GDPR compliance: only readable by Parent + immutable after creation
  allow read: if isParentInFamily(familyId, request.auth.uid);
  allow create: if isParentInFamily(familyId, request.auth.uid);
  allow delete: never;  // Immutable for audit
}
```

#### Helper Functions

```firestore
function isParentInFamily(familyId, uid) {
  return uid in get(/databases/$(database)/documents/family/$(familyId)).data.parents;
}

function hasArchivedParent(familyId) {
  let members = get(/databases/$(database)/documents/family/$(familyId)).data.members;
  return members[uid].archived_at != null;
}

function canModifyMember(memberId) {
  // archived → active 전환 금지 (soft delete는 단방향)
  return resource.data.archived_at == null 
    || request.resource.data.archived_at != null;  // archived 유지 또는 유지
}

function isArchivedTransitionForbidden(before, after) {
  // archived Todo는 status 변경 불가 (archive는 terminal state)
  return before.status == 'archived' 
    && after.status != 'archived'
    && !isHardDelete(before, after);  // hard delete 제외
}

function isHardDelete(before, after) {
  // Firestore에서 삭제는 `.exists() == false`로 감지
  return !exists(after);
}
```

#### Rule 2: Todo 스케줄 계약 불변식 (§2.1)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-070
**정책**: `schedule_rule == null && anchor_offset == null`이면, `shift_intent.kind == "pinned"` 강제.

```firestore
function validateTodoInvariants(todo) {
  // 불변식 1: 스케줄 소스 필수
  let hasScheduleRule = todo.schedule_rule != null;
  let hasAnchorOffset = todo.anchor_offset != null;
  let hasPinnedShift = todo.shift_intent.kind == 'pinned';
  
  let hasScheduleSource = hasScheduleRule || hasAnchorOffset || hasPinnedShift;
  if (!hasScheduleSource) return false;
  
  // 불변식 2: rule/offset 사용 시 anchor_ref 필수
  if ((hasScheduleRule || hasAnchorOffset) && todo.anchor_ref == null) {
    return false;
  }
  
  // 불변식 3: Subject kind=member이면 member_id 필수
  if (todo.subject_kind == 'member' && !('subject_member_id' in todo)) {
    return false;
  }
  
  // 불변식 4: Subject kind!=member이면 member_id 금지
  if (todo.subject_kind != 'member' && 'subject_member_id' in todo) {
    return false;
  }
  
  return true;
}
```

#### Rule 3: Shift 연산 필드 제약 (§2.1)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-040
**정책**: `DateComponents` 필드에서 날짜 단위만 허용. 시간/분/초 거부.

```firestore
function validateDateComponentsFields(dateComp) {
  // 허용 필드: year, month, weekOfYear, day
  // 거부 필드: hour, minute, second, nanosecond
  
  let forbiddenFields = ['hour', 'minute', 'second', 'nanosecond'];
  
  for (field in forbiddenFields) {
    if (field in dateComp && dateComp[field] != null) {
      return false;  // 금지 필드 감지 → write 거부
    }
  }
  
  return true;
}

// anchor_offset 검증
match /family/{familyId}/todos/{todoId} {
  allow create, update: if isParentInFamily(familyId, request.auth.uid)
    && (request.resource.data.anchor_offset == null 
        || validateDateComponentsFields(request.resource.data.anchor_offset));
}

// GuideSubscription.schedule_rule 내 min_interval_from_previous 검증
match /family/{familyId}/guideSubscriptions/{subId} {
  allow create, update: if isParentInFamily(familyId, request.auth.uid)
    && validateScheduleRuleComponents(request.resource.data.schedule_rule);
}

function validateScheduleRuleComponents(scheduleRule) {
  // schedule_rule 내 min_interval_from_previous 검증
  if ('min_interval_from_previous' in scheduleRule) {
    return validateDateComponentsFields(scheduleRule.min_interval_from_previous);
  }
  return true;
}
```

#### Rule 4: Cascade 멱등성 보증 (E8, E5)

**정책**: `cascade_id` + `cascade_operation_index`로 중복 감지. 이미 성공한 operation 재시도 시 no-op.

```firestore
function isIdempotentCascadeWrite(familyId, cascadeId, opIndex) {
  // Activity 컬렉션에서 동일한 (cascade_id, cascade_operation_index) 존재 여부 확인
  // 존재하면 이미 성공한 write → allow (멱등성)
  // 없으면 첫 시도 → allow
  
  let existingActivities = get(/databases/$(database)/documents/family/$(familyId))
    .data.activities
    .where(a, a.cascade_id == cascadeId && a.cascade_operation_index == opIndex);
  
  return existingActivities.size() == 0;  // True if not found (first write)
}

match /family/{familyId}/activities/{activityId} {
  allow create: if isParentInFamily(familyId, request.auth.uid)
    && (request.resource.data.cascade_id == null 
        || isIdempotentCascadeWrite(familyId, 
                                    request.resource.data.cascade_id,
                                    request.resource.data.cascade_operation_index));
}
```

**Firestore Index 요구사항** (이 rule을 지원하기 위해):
- `activities` collection: `(cascade_id, cascade_operation_index)` compound index

#### Rule 5: LWW Conflict 감지 (E7)

**정책**: 동시 write 발생 시, `updated_at` 기반 LWW 판정. 서버 timestamp와 비교하여 충돌 기록.

```firestore
match /family/{familyId}/todos/{todoId} {
  allow update: if isParentInFamily(familyId, request.auth.uid)
    && logLwwConflictIfApplicable(familyId, todoId, resource.data, request.resource.data);
}

function logLwwConflictIfApplicable(familyId, todoId, before, after) {
  // LWW: incoming.updated_at < existing.updated_at → conflict
  // Activity Log에 conflict 기록하고 allow
  // (실제 충돌 처리는 Cloud Function에서 수행, Rule은 감지만)
  
  if (before.updated_at > after.updated_at) {
    // Conflict detected: incoming is stale
    // Log to Activity: action='.lwwConflictDetected', before=[before], after=[after]
    return logConflictActivity(familyId, todoId, before, after);
  }
  
  return true;  // No conflict, write allowed
}
```

#### Rule 6: Archive Terminal State (§2.5)

**정책**: archived Todo/Member의 상태 전환은 금지. archived → pending/done/skipped는 `復원(restore)` 액션으로만 허용.

```firestore
function isArchivedTerminalViolation(before, after) {
  // before=archived이고, after가 다른 non-archived 상태 → 위반
  return before.status == 'archived' 
    && after.status != 'archived'
    && after.status != null;
}

match /family/{familyId}/todos/{todoId} {
  allow update: if isParentInFamily(familyId, request.auth.uid)
    && !isArchivedTerminalViolation(resource.data, request.resource.data);
}
```

#### 배포 체크리스트 (§4.2 적용 시)

- ✅ Rule 1-6 모두 배포
- ✅ Firestore Indexes 배포 (§4.4 index 정의)
- ✅ Activity Log 컬렉션에 `cascade_id`, `cascade_operation_index` 필드 추가
- ✅ Todo 생성 시 `updated_at = serverTimestamp()` 자동 설정
- ✅ Cloud Function (cascade resume, cascade idempotency 검증) 배포와 동시

### 4.3. Phase 2로 미룬 항목

- 진짜 multi-assign (공동 작업 "공동 완료")
- 개인별 알림 설정 (mute)
- `.dueDate` / `.schoolEntryDate` / `.weddingDate` 기반 Guide 공개 (스키마는 Phase 1에 이미 준비됨)
- Extended Member의 anchor 활용 (할아버지 기일 기반 리마인더 등)
- Parent 대상 schedule_rule 허용 (산후 회복 가이드 등)
- "언제부터" 선택식 Guide 추가 (🅒 옵션)

### 4.4. Phase 1 필수 준비 항목 (구현 계획서)

다음 항목들은 **문서상 완벽하게 정의됨**, 구현 시 참조 대상:

#### **M3 — Status enum 축소 (§2.5 "Status 전이")**
- 정의: `enum Status { pending, done, skipped, archived }` (4-state, `.deleted` 제거)
- Firestore 스키마: §5 Todo 구조체 정의됨
- 구현 가이드: 
  - `Status.deleted` 참조 52곳 제거 (코드베이스)
  - 대체 경로: `.archived` (soft delete, 30일 후 자동 hard delete)

**제거 대상 파일 & 줄번호 (52개 위치)**:

**생산 코드**:
1. `Parentodo/Sources/Models/FamilyDataStore.swift`:
   - L263: `filteredTodos(for: period).filter { $0.status != .deleted }.count`
   - L267: `filteredTodos(for: period).filter { $0.status == .deleted }.count`
   - L334: `todos[index].status = .deleted  // Optimistic UI update`
   - L447: `if todo.status == .deleted {`
   - L503: `let open = filteredTodos(for: period).filter { $0.status != .deleted }`
   - L518: `let openTodos = todos.filter { $0.status != .deleted }`

2. `Parentodo/Sources/Repositories/TodoRepository.swift`:
   - L267: `"status": TodoStatus.deleted.rawValue,`

**테스트 코드** (45곳):

3. `ParentodoTests/Integration/FamilyDataStoreIntegrationTests.swift`:
   - L141, L199

4. `ParentodoTests/Integration/FamilyDataStoreLoadTests.swift`:
   - L149, L154

5. `ParentodoTests/Integration/FamilyDataStoreShiftTests.swift`:
   - L82, L130, L131

6. `ParentodoTests/Integration/ScheduleShiftCrossScenarioTests.swift`:
   - L292, L308

7. `ParentodoTests/Integration/TodoRepositoryIntegrationTests.swift`:
   - L229

8. `ParentodoTests/RenderTests/HomeViewExtendedRenderTests.swift`:
   - L71

9. `ParentodoTests/ScheduleShiftChainInvariantTests.swift`:
   - L276, L294, L306, L336, L360, L446, L484, L644, L847, L851, L887, L952

10. `ParentodoTests/ScheduleShiftServiceTests.swift`:
    - L178, L603, L621, L681

11. `ParentodoTests/ScheduleShiftSoloInvariantTests.swift`:
    - L171, L172, L186, L201, L216, L255, L321, L359, L378, L467, L470, L515, L623, L624, L688

12. `ParentodoTests/ViewModelCoverageTests.swift`:
    - L100

**전략**: 
1. 모든 `.deleted` 참조를 `.archived` (soft delete)로 대체
2. 테스트 데이터 생성 시 `status: .archived` 형태로 변경
3. UI 카운트 메서드: `deletedCount` → `archivedTodoCount` 리네이밍
4. Filter 로직: `$0.status != .deleted` → `$0.status != .archived` (soft delete 제외)

#### **M5 — dueAt 필드 제거 (§2.5 orphan 정리)**
- 현황: Firestore에는 `due_at` 존재, 코드에는 `dueAt` 존재하지만 미사용 (orphan)
- 대상 파일: `ScheduleResolver`, `ScheduleShiftService`, `TodoRepository`, `FamilyDataStore`, `DateSelection`, `NewEditViewModel`
- 주의: 앱 미출시 상태 → 데이터 마이그레이션 불필요

#### **Firestore 인덱스 배포 (§5.2)**
정책:
- 인덱스: `(status, archived_at)` (archived Todo의 30일 만료 쿼리용)
- 배포: Scheduled Cloud Function 배포와 동시

#### **Scheduled Cloud Function 배포 (§2.5 "자동 30일 삭제")**
| Trigger | 조건 | Action |
|---------|------|--------|
| Hard delete (자동 purge) | `archived && archived_at + 30d < now` | 배치 hard delete + Activity `.todoHardDeleted` 기록 |

상세 구현: §2.5 의사코드 참조 (Scheduled Function 1분 폴링)

#### **Cloud Function: Member hard delete cascade (§2.5 + §2.7 D1)**
정책:
1. 30일 자동: Member.archived_at + 30d 초과 시 `deletion_reason` 설정
2. Cascade: Member hard delete 시 anchor_ref 참조 pending Todo들을 자동 archive
   - Query: `anchor_ref.owner_member_id == deleted_member_id && status == pending`
   - Action: batch update → `status: .archived`, `archived_at: serverTimestamp()` 기록
   - Activity Log: `.memberDeleted` 1건 기록 (cascade된 Todo 목록은 `target_todo_ids` 포함)

상세 구현: §2.5 의사코드 참조

#### **Firestore Wire Format (§5.1 "Codable 구현")**
정의: `ShiftIntent` / `DateComponents` / `WindowDuration` flat discriminator 구현
- 예시: ShiftIntent.relativeOffset → `{ "kind": "relativeOffset", "value": { "month": 1 } }`
- 구현 가이드: §5.1 L2649-2835 완벽 명시

#### **재구독 로직 (§2.6 "Member 추가 → Guide 재구독")**
정책: Member 추가 후 이전 Guide 구독 복원 시:
- `hasEdits` 판정: `shift_intent != .none || anchor_offset != nil` 여부 확인
- 다이얼로그: 편집 이력 있음 → "이어서" vs "처음부터" 선택
- Activity Log: `.subscriptionSubscribed` 1건 기록

상세: §2.6 L2458-2461 결정 참조

#### **Member archive 다이얼로그 (§2.5 "Member lifecycle")**
정책: Member soft delete (archive) 시:
1. 대상 Todo 집계: `subject_member_id == member.id && status ∈ {pending, done, skipped}`
2. 다이얼로그 노출: "X명의 할 일도 정리하시겠어요?" + 개수 표시
3. 배치 archive: "예, 같이" 선택 시 일괄 archive
4. Activity Log: `.memberArchived` 1건 + `target_todo_ids` 포함

#### **subscription_id deterministic (§2.6 "구독 무결성")**
정책: 구독 생성 시 ID 형식 강제
- 형식: `${guide_id}__${member_id}` (예: `guide123__member456`)
- 목적: 재구독 시 동일 subscription_id 재사용 (anchor_ref 무결성 보장)

#### **Firestore 인덱스 명시 (§2.5 + §4.4 배포 정책)**
정책: Phase 1 배포 시 다음 인덱스 필수 배포

```json
{
  "indexes": [
    {
      "collectionGroup": "todos",
      "queryScope": "Collection",
      "fields": [
        { "fieldPath": "status", "order": "ASCENDING" },
        { "fieldPath": "archived_at", "order": "ASCENDING" }
      ]
    },
    {
      "collectionGroup": "todos",
      "queryScope": "Collection",
      "fields": [
        { "fieldPath": "status", "order": "ASCENDING" },
        { "fieldPath": "window_end", "order": "ASCENDING" }
      ]
    },
    {
      "collectionGroup": "activities",
      "queryScope": "Collection",
      "fields": [
        { "fieldPath": "cascade_id", "order": "ASCENDING" },
        { "fieldPath": "cascade_operation_index", "order": "ASCENDING" }
      ]
    }
  ]
}
```

**배포 명령**:
```bash
firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6
# 또는 firebaserc 설정 후
firebase deploy --only firestore:parentodo-dev
```

**인덱스별 쓰임**:
- `(status, archived_at)`: 30일 자동 hard delete 조회 (Scheduled Function, archived_at + 30d < now)
- `(status, window_end)`: Rescheduling 패널 조회 (완료 대기 중인 Todo 필터링)
- `activities.created_at DESC`: Activity 피드 최신순 정렬. Firestore 자동 단일 필드 인덱스로 처리하며 복합 인덱스를 생성하지 않음

---

### 4.5. Phase 2 미루기

- **Activity Log TTL 정책**: 30일 자동 삭제 (§2.7 D2에서 정의했으나 Cloud Function 배포는 Phase 2)
- **Export 포맷** (PDF / JSON / 양쪽)
- **Cloud Function: Auth onDelete 트리거** (사용자 계정 삭제 시 cascade)

---

## 2.7. Chain Shift, Activity TTL, Subscription Lifecycle (Round 3 Critical Decisions)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-100
### 결정 1: Chain Shift 구현 — Client-side + Offline Conflict Detection

> **(Round 5) 부분 대체 고지**: 아래 2번 "Batch update to Firestore (transaction 단위)" — 클라이언트가 todo들을 직접 트랜잭션으로 업로드하는 실행 경로 — 는 `commitChainShift` Cloud Functions callable(서버 측 `runTransaction` + `updated_at` precondition + `operation_id` 멱등 replay)로 대체되었다 (§2.7-bis M9 Round 5 개정 참조). 1번 local compute(optimistic 반영)와 3번 offline conflict 시 `.chainShiftConflict` 기록·UI 처리 정책은 유지된다. 또한 성공 시 Activity는 **`.todoShifted` 1건 + `target_todo_ids` N개**로 기록한다 — 아래 경로 1의 "(각 todo별)" 표기는 §2.7-bis Acceptance와 상충하던 구버전 기술로, Round 5에서 1건 방식으로 확정 (Appendix A.13).

#### 결정

**Chain shift는 client-side에서 local compute** (optim istic update). 3-pattern 다이얼로그(soloRelative/soloPinned/withChain) 선택 후:

1. **Local compute** (UI 스레드):
   - 대상 todo와 이후 pending todo들 계산 (launchd 함께)
   - 각 todo의 `shift_intent` 업데이트
   - Local cache에 즉시 반영

2. **Batch update to Firestore** (transaction 단위):
   - 편집된 todo들을 하나의 transaction으로 업로드
   - Firestore Rules: todo 편집 권한 검증 (family 소유권만, min-interval 재검증 없음 — Round 5: min-interval은 어느 레이어에서도 write-time 검증 자체가 없으며 read-time pair 술어가 배지로 파생, §2.3 "Min-interval 검증 모델 (Round 5)")

3. **Offline 중 conflict detection**:
   - Offline: todo들의 shift_intent 변경을 local cache에만 반영
   - Online 복구 → Firestore sync:
     - **경로 1 (성공)**: transaction 전체 커밋. Activity `.todoShifted` 기록 (각 todo별).
     - **경로 2 (conflict)**: 
       - transaction 실패 (409 conflict 또는 precondition failed)
       - Client: local cache의 shift_intent 변경을 **롤백** (서버 상태로 복원)
       - **Activity Log에 conflict 기록**: `.chainShiftConflict` action (표준 Activity 구조, before/after 의미 재정의)
         ```swift
         Activity {
           action: .chainShiftConflict,
           target_todo_ids: [id1, id2, id3],  // 의도했던 chain 대상들
           before_snapshot: [server_current_state],  
           // ⚠️ before = "다른 기디/server-side cascade 적용된 현재 서버 상태"
           // (일반적인 action과는 다름: 사용자 변경 전 상태가 아니라, 
           //  conflict 발생 당시의 최신 서버 상태를 의미)
           
           after_snapshot: [user_intended_state],
           // ⚠️ after = "사용자가 local에서 의도한 상태 (실패한 시도)"
           // (일반적인 action과는 다름: 실제 반영된 상태가 아니라, 
           //  사용자가 transaction에서 보낸 shift_intent 값)
           
           // 사용자 관점: "내가 [after]로 바꾸려고 했는데, 
           //            서버는 [before]라고 했어요. 확인 후 다시 해주세요."
           
           created_at: serverTimestamp
         }
         ```
         **before/after 의미 정의** (§2.1 E번 항목 결정 문서화):
         - 일반적인 action (shift, archive, create): before = 변경 직전, after = 변경 직후 (서버 반영 완료)
         - `.chainShiftConflict` **예외**: before = 현재 **서버 상태**, after = 사용자 **의도한 상태** (실패)
         - 이유: conflict 발생 시 transaction이 rollback되었으므로, 사용자의 의도를 기록하지 않으면 나중에 "뭐가 됐는데?"를 확인 불가
       - **UI**: 
         - 로컬 변경 사항이 원복되었음을 사용자에게 알림 (배너 또는 토스트)
         - "누군가 다른 기기에서 이 일정을 조정했어요. 확인 후 다시 조정해주세요" 메시지
         - 해당 todo들의 배지: "다른 기기에서 수정됨" 표시

#### 근거

- **Client-side 선택 이유**: 
  - 3-pattern 다이얼로그는 현재 상태의 UI 계산이 필요 (server 왕복 비효율)
  - Chain 대상 판정은 deterministic (chronologically 이후)하므로 client에서 정확히 계산 가능
  - Offline 환경에서도 UI 반응성 보장
  
- **Conflict detection 필요 이유**:
  - Offline 중 다른 기기에서 같은 subscription의 todo를 수정할 수 있음
  - Server sync 후 local cache가 stale해질 수 있음
  - 사용자가 "내가 방금 shift했는데 왜 안 변했지?"라고 혼동하면 안 됨
  - Activity Log에 기록 → 나중에 "뭐가 됐는데?" 확인 가능

#### Acceptance (§2.3 보강)

- **Offline chain shift**:
  - offline 중 각 todo의 `shift_intent` 변경 → local cache only
  - Online 후 transaction batch update
  - **성공**: Activity `.todoShifted` (shift_intent 변경만 기록. Round 5 — min-interval은 write-time 검증 없음, read-time pair 술어(§2.3 "Min-interval 검증 모델")가 커밋 후 위반을 배지로 표시)
  - **실패 (409 Conflict)**: Activity `.chainShiftConflict` + UI 알림 + local cache 원복
  - **제약**: status == .archived인 Todo는 shift 불가 (read-only)
  
- **Test Cases**:
  1. Offline에서 A todo를 shift → B, C 자동 따라감 → Online 후 성공 반영
  2. Offline에서 A shift 중에 다른 기기에서 B 직접 수정 → Online 후 conflict detect → Activity log 기록 + UI 배너
  3. Offline 30분 중 Server가 해당 subscription의 anchor 변경됨 → Online 후 chain shift transaction 실패 → conflict 처리

---

### 결정 2: Activity Log TTL — 30일 (Todo hard delete와 동시)

#### 결정

**Activity Log는 Todo hard delete와 동시에 TTL 적용** (30일 ± 1일 자동):

```
Activity 생성 시: created_at = serverTimestamp()
TTL rule: created_at + 30일 지나면 자동 hard delete
```

**Todo hard delete 시점과 Activity 삭제 동시성**:

- Todo hard delete Cloud Function (§2.5 "자동 경로", archived_at + 30d < now):
  1. Todo document hard delete
  2. **같은 transaction에서** 관련 Activity documents도 hard delete
     - Query: `todo_id == [hard_deleted_todo_id]`인 모든 Activity
     - 또는 TTL 시스템이 자동으로 처리 (Firestore TTL은 collection-level)

**Activity TTL 위치**: 
- `family/{familyId}/activities` 컬렉션에 TTL 정책 설정
- Firestore Console: TTL field = `created_at`, 30일 자동 삭제

#### 근거

- **30일 선택**: Todo hard delete 기준과 동일화. Archive → hard delete 사이의 30일 내 Activity 조회 가능.
- **동시 삭제**: Activity만 남고 Todo가 없는 상태 방지 (referential integrity)
- **GDPR 준수**: 30일 내 Activity 조회 가능 → 사용자 데이터 열람권/삭제권 보장. 30일 후 자동 삭제 → "잊혀질 권리" 준수 (의료 기록 제외, Phase 2 검토 예정).

#### Acceptance (§4.4 보강)

- **Cloud Function (자동 hard delete 경로)**: `archived_at + 30d < now` 조건의 todo hard delete 시, **같은 tx에서** `todo_id` 기반 Activity 문서들도 hard delete.
  ```swift
  // Pseudo-code
  db.runTransaction { tx in
      let todo = try tx.getDocument(todoRef)
      if todo.archived_at + 30days < now {
          try tx.deleteDocument(todoRef)  // Todo hard delete
          
          // Activity hard delete
          let activities = try tx.getDocuments(
              db.collection("family/\(familyId)/activities")
                  .whereField("todo_id", isEqualTo: todoId)
          )
          for activity in activities {
              try tx.deleteDocument(activity.reference)
          }
      }
  }
  ```

- **TTL Fallback**: Cloud Function이 Activity를 놓친 경우, Firestore TTL이 30일 후 자동 정리.

---

### 결정 3: Subscription Lifecycle — Member Hard Delete 시 Hard Delete

#### 결정

**Member hard delete 시 subscription도 함께 hard delete** (anchor_ref 무결성):

```
Member hard delete → deletion_reason = {selfLeft, removedByOther, accountDeleted}
  ↓
Cascade archive pending todos (§4.4)
  ↓
subscription soft delete가 아니라 **hard delete**
  Query: subscription_id = "${guide_id}__${deleted_member_id}"
  Action: subscription document hard delete
```

**Resubscribe 불가능** (Member 자체가 hard delete되었으므로):
- subscription_id = "${guide_id}__${member_id}"는 deterministic
- 하지만 Member document 삭제 → orphan subscription 유지할 이유 없음

**다시 구독하려면**:
- 새 Member 추가 필요 (예: 아이 복구 불가, 새 자녀는 새 Member)
- 새 subscription_id 자동 생성 (deterministic)

#### 근거

- **Hard delete 선택**: 
  - subscription의 anchor_ref.owner_member_id = deleted_member_id → dangling reference
  - soft delete (unsubscribed_at = now)는 orphan data 누적 (cleanup 불명확)
  - 규칙 불변: subscription 존재 ⇔ anchor_ref.owner_member_id가 유효한 Member
  
- **Deterministic ID 보존**: subscription_id 형식은 유지하되, Member 삭제 → subscription 삭제로 identity 정리

#### Acceptance (§2.6 + §4.4 보강)

- **Member hard delete 시**:
  1. Cascade archive pending todos (이미 정의, §4.4 라인 1553)
  2. **subscription hard delete**: 
     ```
     Query: subscription.anchor_ref.owner_member_id == deleted_member_id
     Action: subscription document hard delete
     Activity: `.subscriptionDeleted` 1건 기록 (reason: "member_hard_deleted")
     ```

- **Resubscribe 불가능**: 
  - subscription이 hard delete되었으므로, unsubscribed_at 필드 조회 불가
  - Client: "이 가이드는 더 이상 구독할 수 없어요" 메시지 (Member 삭제됨 알림)

- **새 Member → 새 subscription**:
  - Member 추가 → Guide 구독 시 새 subscription_id = "${guide_id}__${new_member_id}" 자동 생성
  - 이전 구독 데이터 없음 (hard delete되었으므로)

---

## 요약: 3개 Critical Decision

| 결정 | 선택 | 구현 책임 | 핵심 메커니즘 |
|------|------|----------|-------------|
| **D3: Chain Shift** | Client-side | UI + Firestore transaction | Local compute → batch update → conflict detection → Activity log |
| **D5: Activity TTL** | 30일 (동시) | Cloud Function + Firestore TTL | Todo hard delete 시 Activity도 hard delete |
| **D6: Subscription** | Hard delete | Cloud Function | Member hard delete → subscription hard delete |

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
    let owner_member_id: String
    let kind: AnchorKind
}

struct Member {
    let member_id: String
    let family_id: String
    var name: String
    var role: MemberRole
    var auth_uid: String?              // role == .parent만 non-nil
    var anchors: [MemberAnchor]       // role == .child면 .birthDate 필수

    // 삭제/archive (2.5)
    var archived_at: Timestamp?
    var archived_by: String?
    var deletion_reason: DeletionReason?
    var scheduled_hard_delete_at: Timestamp?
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

/// 편집 의도. "소스(rule/anchor_offset) + 의도(shift_intent) = 결과(window)" 의 의도 부분.
/// Firestore 와이어 포맷: §5.1 Flat discriminator 참조.
/// Round 2: pinned start/end는 String "YYYY-MM-DD" (civil date).
enum ShiftIntent: Codable, Equatable {
    case none
    case relativeOffset(DateComponentsWrapper)
    case pinned(start: String, end: String, precision: Precision)
}

/// Round 2: 4-state (`pending`, `done`, `skipped`, `archived`). `deleted` 상태 제거.
/// archived는 soft delete — 30일 후 Cloud Function이 hard delete.
/// 전이 규칙: §2.5 "Status 전이" 참조.
enum Status: String, Codable {
    case pending, done, skipped, archived
}

/// Guide 번들 JSON의 schedule_rule 정의. Immutable (유저 편집은 shift_intent로만).
/// Round 2: 기존 round 1의 부분 스니펫을 완전 명시.
struct ScheduleRule: Codable, Equatable, Sendable {
    let calendar: Calendar.Identifier            // 연산 축. shift 산술은 calendar(t) = schedule_rule?.calendar ?? .gregorian (§2.1 (3), Round 5). Phase 1 validator는 .gregorian만 허용, device 달력 유입 금지
    let distance: DateComponents                 // anchor에서 거리 (e.g., year: 2, month: 7)
    let target: DateComponents?                  // 월 내 정렬 (e.g., day: 15, weekOfMonth: 2)
    let window_duration: WindowDuration?          // fuzzy 범위 (nil = exact day)
    let min_interval_from_previous: DateComponentsWrapper? // 의료 안전 invariant (§2.3 M2)
    // DateComponentsWrapper는 year/month/weekOfYear/day만 허용 (§5.1 C2).
}

/// DateComponents 기반 구간 또는 월 분할(MonthPortion).
/// JSON: `{ "day": 10 }` / `{ "month": 1 }` / `"early"` / `"mid"` / `"late"`
enum WindowDuration: Codable, Equatable, Sendable {
    case components(DateComponents)
    case portion(MonthPortion)
}

enum MonthPortion: String, Codable { case early, mid, late }

/// window_duration에서 유도되는 해상도. ShiftIntent.pinned에서도 사용.
enum Precision: String, Codable, Sendable {
    case day           // window_duration == nil
    case week          // window_duration.distance = {day: 7} — 정확히 7일. "주" 정밀도 (M4)
    case period        // window_duration.distance = {day: N} where N ≠ 7 — 커스텀 기간 (예: 10일)
    case month         // window_duration.distance = {month: ≥1} — 월 단위
    case month_portion  // window_duration.portion ∈ {early, mid, late} — 달 내 구간 (15일 기준 분기)
    case year          // window_duration.distance = {year: ≥1} — 연 단위
    
    // **Phase 1 제약 (M4)**: window_duration(Precision 결정용)에서 weekOfMonth/weekOfYear 미사용.
    // "주" 정밀도는 day: 7로만 표현. 단, anchor_offset / ShiftIntent.relativeOffset / min_interval은
    // weekOfYear 허용 (DateComponentsWrapper로 검증).
    // Phase 2 후보: "음력 n주" 등 복잡한 캘린더 지원 시 weekOfMonth 도입 검토.
}

struct Todo {
    let todo_id: String
    let family_id: String

    // Subject (누구에 대한 일인가)
    var subject_kind: SubjectKind
    var subject_member_id: String?      // subject_kind == .member일 때만 non-nil (§2.7 불변식)

    // Guide 구독 연결
    let subscription_id: String?       // deterministic ID "${guide_id}__${member_id}" (§2.6)
    let guide_id: String?
    let source_guide_id: String?       // Rule 기반 Todo 필수. Rules가 guide_id와 동일 강제 (Round 5)
    let source_guide_item_id: String?  // Guide bundle 규칙 항목 고유 id — 마이그레이션 join key (§2.6, Round 5)
    var guide_version: Int?            // 마이그레이션 시 갱신
    var sort_order: Int
    var status: Status                // 4-state (Round 2)

    // 스케줄 소스
    var schedule_rule: ScheduleRule?   // 마이그레이션 시 in-place 갱신. 규칙 삭제 시 v1 스냅샷 보존(§2.1 #3)
    var anchor_offset: DateComponentsWrapper? // year/month/weekOfYear/day만. DateComponentsWrapper로 검증 (C2)
    var anchor_ref: AnchorRef?         // schedule_rule/anchor_offset 있을 때 필수

    // 편집 의도
    var shift_intent: ShiftIntent = .none

    // 캐시된 결과 (모두 civil date 문자열, §5.1 참조)
    // 주의 (Round 5): "캐시된 결과" 저장은 window 필드 한정 예외 (쿼리·인덱스 필요).
    // has_interval_violation 등 min-interval 파생 판정 필드 추가 금지 — read-time 파생 배지로만 표시 (§2.3).
    var window_start: String           // "YYYY-MM-DD"
    var window_end: String             // "YYYY-MM-DD"
    var precision: Precision

    // Archive / Purge 상태 (§2.5 M3, Round 2)
    var archived_at: Timestamp?        // status == .archived ⇔ archived_at != nil. 30일 후 auto-purge 기준

    // 메타데이터
    var updated_at: Timestamp
    var updated_by: String
    var completed_by: String?          // memberId
    var completed_at: Timestamp?       // 완료 버튼을 누른 시각 (instant)

    // 실제 수행일 기록 (Round 5, §2.3)
    var occurred_on: String?           // "YYYY-MM-DD". 기록 전용 — resolve(anchor, rule)에 절대 미입력. revert 시 nil 정리 (§2.3 M8 보강)
}

/// (Round 5) min-interval 검증이 읽는 기준 날짜 — 파생값. Firestore 저장 금지.
/// occurred_on(기록 전용 civil date)이 있으면 실제 수행일, 없으면 계획된 window_start.
/// occurred_on은 resolve(anchor, rule) baseline 계산에 절대 입력되지 않는다 (§2.3 Round 5).
extension Todo {
    var effective_date: String { occurred_on ?? window_start }
}

// ───── Family / Subscription ─────────────────────────────────────────
struct Family {
    var deleted_at: Timestamp?
    var scheduled_hard_delete_at: Timestamp?
}

struct GuideSubscription {
    let subscription_id: String
    let guide_id: String
    let anchor_ref: AnchorRef          // Phase 1: { child, .birthDate }
    var subject_kind: SubjectKind      // Phase 1: .member
    var subject_member_id: String?      // Phase 1: anchor_ref.owner_member_id
    var guide_version: Int             // 버전 업그레이드 승인 시 in-place 갱신
    let subscribed_at: Timestamp
    var unsubscribed_at: Timestamp?
    var pending_upgrade_to: Int?
    let subscribed_by: String
}
```

Firestore:

```
family/{familyId}/
  ├── todos/{todoId}
  ├── activities/{activityId}
  ├── members/{memberId}          # role = parent / child / extended
  └── guideSubscriptions/{subscription_id}   # (Guide × Member) 쌍 단위
```

핵심 불변:
- **소스(rule/anchor_offset) + 의도(shift_intent) = 결과(window)**
- **schedule_rule 유효 조건 = 유효한 anchor_ref 보유**
- **subject ⊥ anchor** (별개 개념)
- **구독 단위 = (Guide × Member) 쌍** (N명 = N개 subscription)
- **subscription_id = deterministic `${guide_id}__${member_id}`** (재구독 참조 무결성, Round 2)
- **Rule 기반 Todo ID = deterministic `${subscription_id}__${source_guide_item_id}`** (마이그레이션 join key, Round 5)
- **Status 4-state**: `pending`, `done`, `skipped`, `archived` (`.deleted` 제거, Round 2)
- **Archive = 유저 직접 입력만** (system cascade 금지. Member archive 다이얼로그 승인이 유일 예외, §X1)
- **window 값은 civil date 문자열 "YYYY-MM-DD"** (ShiftIntent.pinned 포함. TZ 무관 저장 보장)
- **`occurred_on`(실제 수행일)은 기록 전용 — baseline 비입력** (`resolveWindow` 입력은 anchor·schedule_rule·anchor_offset·shift_intent뿐. 배선 시 Appendix A.5 기각 chain 의존성 부활 — §2.1/§2.3 Round 5)
- **min-interval 비교 기준 = `effective_date(t) = t.occurred_on ?? t.window_start`** (read-time 파생값, Firestore 저장 금지, Round 5)
- **간격 위반 배지 = read-time 파생** — `has_interval_violation` 류 파생 판정 필드 Firestore 저장 금지 (§2.3 Round 5)
- **resolveWindow는 total function** — 불변식 위반 문서는 캐시된 `window_start`/`window_end`로 폴백, 크래시 금지 (Round 5, §2.1)

---

## 5.1. Firestore 와이어 포맷 (Round 2)

Swift 타입을 Firestore JSON으로 저장할 때의 규약. Codable 기본 동작과 다른 부분만 명시.

### ShiftIntent — Flat discriminator

`kind` 필드로 variant 식별. payload 필드는 같은 레벨에 flat 배치 (nested payload 객체 생성 안 함).

```json
// .none
{ "kind": "none" }

// .relativeOffset(DateComponents({day: 7}))
{
  "kind": "relativeOffset",
  "components": { "day": 7 }
}

// .pinned(start: "2026-05-10", end: "2026-05-10", precision: .day)
{
  "kind": "pinned",
  "start": "2026-05-10",
  "end": "2026-05-10",
  "precision": "day"
}
```

**Firestore Rules 예시**:
```javascript
let si = request.resource.data.shift_intent;
si.kind == "pinned"
  && si.start is string
  && si.end is string
  && si.precision in ["day", "week", "period", "month", "month_portion", "year"]
```

### DateComponents — nil 필드 omit

nil 필드는 **JSON key 자체 생략** (null 저장 금지). 이유: §4.2 Rules 필드 whitelist 검증 `!("hour" in dc)` 이 omit 방식에서만 정상 작동 (null 저장 시 `"hour" in dc == true` → 정상 데이터 거부).

```json
// DateComponents(year: 2, month: 7) — 나머지 nil
{ "year": 2, "month": 7 }

// 금지: { "year": 2, "month": 7, "weekOfYear": null, "day": null }
```

Swift Codable 구현:
```swift
try container.encodeIfPresent(year, forKey: .year)
try container.encodeIfPresent(month, forKey: .month)
try container.encodeIfPresent(weekOfYear, forKey: .weekOfYear)
try container.encodeIfPresent(day, forKey: .day)
// encode(_:forKey:) (non-If)는 nil도 저장하므로 사용 금지.
```

### DateComponentsWrapper — 검증 타입 (C2)

**목적**: DateComponents 직렬화 시 항상 검증 불변식 보장. 허용 필드만 포함, 금지 필드(hour/minute/second/nanosecond) 차단.

```swift
/// Firestore 와이어 포맷용 DateComponents 래퍼.
/// - 허용 필드: year, month, weekOfYear, day
/// - 금지 필드: hour, minute, second, nanosecond (DST/TZ 버그 차단, §2.1)
/// - 직렬화: nil 필드는 JSON key 생략 (null 저장 금지, Firestore Rules 검증 용이)
struct DateComponentsWrapper: Codable {
    var year: Int?
    var month: Int?
    var weekOfYear: Int?
    var day: Int?
    
    enum CodingKeys: String, CodingKey {
        case year, month, weekOfYear, day
    }
    
    /// 유효한 DateComponentsWrapper 생성. 금지 필드 존재 시 fatalError.
    init(year: Int? = nil, month: Int? = nil, weekOfYear: Int? = nil, day: Int? = nil) {
        // Phase 1에서는 허용 필드만 설정 가능 (시간 이하 단위 금지)
        self.year = year
        self.month = month
        self.weekOfYear = weekOfYear
        self.day = day
    }
    
    /// Firestore에서 디코드.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.year = try container.decodeIfPresent(Int.self, forKey: .year)
        self.month = try container.decodeIfPresent(Int.self, forKey: .month)
        self.weekOfYear = try container.decodeIfPresent(Int.self, forKey: .weekOfYear)
        self.day = try container.decodeIfPresent(Int.self, forKey: .day)
        
        // 검증: 금지 필드 없음 확인 (Firestore Rules과 이중화)
        let decodedKeyStrings = Set(container.allKeys.map { $0.stringValue })
        let forbiddenKeys = Set(["hour", "minute", "second", "nanosecond"])
        let overlap = decodedKeyStrings.intersection(forbiddenKeys)
        if !overlap.isEmpty {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "DateComponents: forbidden fields \(overlap.joined(separator: ", ")) (Phase 1은 year/month/weekOfYear/day만 허용)"
            )
        }
    }
    
    /// Firestore에 인코드. nil 필드는 key 생략.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(year, forKey: .year)
        try container.encodeIfPresent(month, forKey: .month)
        try container.encodeIfPresent(weekOfYear, forKey: .weekOfYear)
        try container.encodeIfPresent(day, forKey: .day)
    }
    
    /// DateComponents로 변환 (사용 시점).
    func toDateComponents() -> DateComponents {
        var dc = DateComponents()
        dc.year = year
        dc.month = month
        dc.weekOfYear = weekOfYear
        dc.day = day
        return dc
    }
}
```

**용례**:
```json
// 유효: 1년 7개월 상대 이동
{ "year": 1, "month": 7 }

// 유효: 2주 상대 이동 (weekOfYear 기반)
{ "weekOfYear": 2 }

// 유효: 10일 상대 이동
{ "day": 10 }

// 금지 (Rules/Client 양쪽에서 거부):
{ "year": 1, "hour": 12 }   // hour 포함 → 디코드 실패
{ "day": 5, "minute": 30 }  // minute 포함 → 디코드 실패
```

**사용 위치**:
- `ShiftIntent.relativeOffset(DateComponentsWrapper)` — 사용자 상대 편집 의도
- `ScheduleRule.min_interval_from_previous: DateComponentsWrapper?` — 의료 안전 제약
- `Todo.anchor_offset: DateComponentsWrapper?` — 가이드 내 커스텀 오프셋

**Firestore Rules 검증** (Phase 2 이중화):
```javascript
// DateComponentsWrapper 유효성 = 허용 필드만 존재 + 금지 필드 없음
function isValidDateComponentsWrapper(dc) {
  return dc is map
    && !("hour" in dc) && !("minute" in dc) 
    && !("second" in dc) && !("nanosecond" in dc)
}
```

### 허용 DateComponents 필드 (Phase 1)

- **허용**: `year`, `month`, `weekOfYear`, `day`
- **금지**: `hour`, `minute`, `second`, `nanosecond` (§2.1 Shift 연산자 시맨틱 (2))
- Rules enforcement: `!("hour" in dc) && !("minute" in dc) && !("second" in dc) && !("nanosecond" in dc)`

### 날짜 필드 Firestore 타입

| 필드 | 타입 | 예시 | 이유 |
|------|------|------|------|
| `Todo.window_start`, `window_end` | `string` (civil date) | `"2026-05-10"` | 사람 인식 날짜. TZ 이동 시 밀림 방지 (D2) |
| `ShiftIntent.pinned.start/end` | `string` (civil date) | `"2026-05-10"` | window와 통일 (D2) |
| `TodoSnapshot.window_start/End` | `string` (civil date) | `"2026-05-10"` | 동상 |
| `Todo.occurred_on`, `TodoSnapshot.occurred_on` | `string` (civil date), nullable | `"2026-05-08"` | 실제 수행일 기록 (Round 5, §2.3). 사람 인식 날짜 — `completed_at`(버튼 시각)과 구분. nil이면 null 또는 key 생략 |
| `Todo.completed_at`, `updated_at`, `archived_at` | Firestore Timestamp | — | 진짜 instant (완료 시각, archive 입력 시각) |
| `GuideSubscription.subscribed_at`, `unsubscribed_at` | Firestore Timestamp | — | 구독 이벤트 시각 |
| `MemberAnchor.date` | Firestore Timestamp | — | 생일/예정일 (구현 시 UTC noon 정규화 권장) |
| `Family.deleted_at`, `scheduled_hard_delete_at` | Firestore Timestamp | — | 가족 삭제 유예 타이머 |

ISO 8601 `YYYY-MM-DD` 문자열은 zero-padded이므로 **문자열 정렬 = 시간 정렬** 성립. Rescheduling 쿼리 `where window_end < todayString` 에서 인덱스 정상 동작.

### Acceptance (C1 — Wire-format snake_case 표준화)

- Firestore 모든 필드명: snake_case (camelCase 금지)
  - 문서별 적용: Activity Log, Todo, GuideSubscription, Member, MemberAnchor, Family
  - 예: `createdAt` → `created_at`, `archivedAt` → `archived_at`, `target_todo_ids` → `target_todo_ids`
- Swift Codable 구현: 명시적 `CodingKeys` enum으로 Firestore wire-format 매핑
  - 예: `struct Todo { var createdAt: Date }` + `enum CodingKeys: String, CodingKey { case createdAt = "created_at" }`
- Snapshot test: 모든 타입의 encode/decode round-trip에서 JSON key가 snake_case 유지 확인
  - 테스트 범위: Activity Log, Todo, GuideSubscription, ScheduleRule, ShiftIntent, DateComponentsWrapper
  - enum raw value (ShiftIntent.none → "none") 및 Precision enum은 예외 (정의된 그대로 사용)
- Firestore Rules: field reference는 snake_case 사용 (예: `resource.data.created_at`, `request.resource.data.owner_member_id`)
- 검증: grep/regex로 Firestore 직렬화 코드에서 camelCase 키가 없음 확인

---

### Acceptance (C2 — DateComponentsWrapper)

- DateComponentsWrapper 직렬화: year/month/weekOfYear/day만 JSON key 존재 (nil 필드 생략)
- DateComponentsWrapper 역직렬화: hour/minute/second/nanosecond 발견 시 DecodingError throw
- DateComponentsWrapper 사용: ShiftIntent.relativeOffset / ScheduleRule.min_interval_from_previous / Todo.anchor_offset 3곳 명시
- Firestore Rules 검증: `!("hour" in dc) && !("minute" in dc) && !("second" in dc) && !("nanosecond" in dc)` 규칙 배포 예정 (Phase 2)
- Snapshot test: 유효/금지 케이스 각 3종 (JSON ↔ 구조체 round-trip 정합성)

---

## 5.2. Firestore 인덱스 (Round 2)

쿼리 패턴별 필수 복합 인덱스에 대한 **Round 2 결정 스냅샷**이다. 현재 배포 인덱스의 실제 목록은 [`firestore-data-model-contract.md`](firestore-data-model-contract.md) §Indexes와 루트 `firestore.indexes.json`을 기준으로 한다. 단일 필드 조건이나 단일 필드 정렬은 Firestore 자동 단일 필드 인덱스를 사용하며, 복합 인덱스가 필요하지 않다.

| 용도 | Collection | 필드 (순서대로) | 정렬 |
|------|-----------|----------------|------|
| Rescheduling 패널 | `family/{fid}/todos` | `status`, `window_end` | ASC, ASC |
| 구독별 마이그레이션 필터 | `family/{fid}/todos` | `subscription_id`, `status` | ASC, ASC |
| Subject별 필터 UI | `family/{fid}/todos` | `subject_member_id`, `status` | ASC, ASC |
| Member archive cascade 집계 | `family/{fid}/todos` | `subject_member_id`, `status` | ASC, ASC (위와 공용) |
| Active subscription 조회 | `family/{fid}/guideSubscriptions` | `unsubscribed_at`, `guide_id` | ASC, ASC |
| Scheduled Cloud Function — 30일 auto hard delete | `family/{fid}/todos` | `status`, `archived_at` | ASC, ASC |

### 인덱스 없이 가능한 쿼리 (Firestore 자동 단일 필드 인덱스)

- `family/{fid}/members` where `role == "parent"`
- `family/{fid}/guideSubscriptions/{subscription_id}` — 문서 직접 참조 (deterministic ID)
- `family/{fid}/todos` where `subscription_id == X` (단일 필드)

---

## 5.3. Firestore Rules 검증 (§2.8 Critical Clarifications 지원)

### 개요

§2.8의 5개 항목을 Firestore Rules에서 enforce하는 규칙. 각 항목별로 **data validation** 또는 **transaction precondition** 형태.

### Rule 항목

#### 1. Member birthDate Update (2.8.1 지원)

```javascript
// family/{familyId}/members/{memberId}
match /members/{memberId} {
  allow write: if
    // 기존 권한 (family 부모만)
    isParent() &&
    // birthDate 또는 dueDate 업데이트만 허용
    (request.resource.data.keys().hasOnly(['birthDate', 'dueDate', /* 다른 허용 필드 */])) &&
    // 과거 날짜 방지 (선택)
    (request.resource.data.birthDate == null || 
     request.resource.data.birthDate <= now);
}
```

**Cloud Function Trigger**: (Rules가 아닌 Cloud Function로 구현)
- `onCreate` / `onUpdate` of `members/{memberId}` where `birthDate != null && birthDate.changed()`
- Action: Query & recompute `todos` for this member

---

#### 2. Todo Edit — Min-interval 배지 파생, Rules enforcement 없음 (Round 5 개정)

(Round 4까지 이 절은 "Min-interval Hard Block"이었음 — 기각 이유는 Appendix A.12)

```javascript
// family/{familyId}/todos/{todoId}
match /todos/{todoId} {
  allow update: if
    isParent() &&
    canShiftByStatus(resource.data.status);  // 상태 게이트만: archived는 read-only (§2.7)
}

function canShiftByStatus(status) {
  // min-interval은 Rules에서 검증하지 않음 (Round 5: 데이터 계약 레벨 enforcement = 0).
  // 위반 표시는 클라이언트 read-time pair 술어 배지 (satisfied/violated/unknown) + §4.1 affordance.
  return status == 'pending';  // pending만 shift 가능
}
```

**Min-interval 처리 (Round 5)**: Rules·Cloud Functions·클라이언트 어디에서도 min-interval 위반을 이유로 write를 거부하지 않음. 클라이언트가 조회 시점에 subscription 전체 시퀀스로 pair 술어 배지를 계산하고(Firestore 저장 금지), `commitChainShift`는 `stale_updated_at` 동시성 precondition만 거부함. `canShiftWithMinInterval`의 Phase 2 확장(min-interval 규칙 로드 후 Rules 이중화) 계획은 폐기 (§2.3 "Min-interval 검증 모델 (Round 5)", Appendix A.12).

---

#### 3. Chain Shift Transaction Precondition (2.8.3 지원)

```javascript
// Cloud Function batch write precondition (SDK에서 구현)
// Rules로는 transaction precondition을 직접 검증할 수 없으므로,
// Cloud Function에서 beforeWrite 후 transaction 실행

// Pseudo-code (Cloud Function 수준)
async function chainShift(todoIds, computedStates) {
  return db.runTransaction(async tx => {
    // 1. Read current state
    const currentDocs = await Promise.all(
      todoIds.map(id => tx.get(db.collection('todos').doc(id)))
    );
    
    // 2. Precondition: updated_at 일치 검증
    const expectedUpdatedAt = { ... };  // 클라이언트에서 전송
    for (let i = 0; i < currentDocs.length; i++) {
      if (currentDocs[i].data().updated_at != expectedUpdatedAt[i]) {
        throw new Error('Conflict: todo modified by other client');
      }
    }
    
    // 3. Batch update
    for (let i = 0; i < todoIds.length; i++) {
      await tx.update(db.collection('todos').doc(todoIds[i]), computedStates[i]);
    }
  });
}
```

**Firestore Rules**: write는 허용하되, **precondition check는 Cloud Function 담당**

---

#### 4. Subscription Restore on Resubscribe (2.8.4 지원)

```javascript
// family/{familyId}/guideSubscriptions/{subscriptionId}
match /guideSubscriptions/{subscriptionId} {
  allow write: if
    isParent() &&
    // Resubscribe 시: unsubscribed_at = null로만 update 가능
    (
      request.resource.data.unsubscribed_at == null ||  // 신규 구독 또는 복구
      request.resource.data.unsubscribed_at == now      // 구독 해지만 허용
    ) &&
    // subscription_id = ${guide_id}__${member_id} 고정 (변경 금지)
    request.resource.data.subscription_id == resource.data.subscription_id;
}
```

**Cloud Function**: Resubscribe "이어서" 선택 시
- Query: `unsubscribed_at != null && guide_id == X && member_id == Y`
- Action: `unsubscribed_at = null` + batch create missing todos

---

#### 5. Guide Metadata Update (2.8.2, 2.8.5 지원)

```javascript
// guides collection (또는 Cloud Storage JSON)
// Rules로 검증 불가능 (외부 컨텐츠)

// 대신 Cloud Function이 Guide JSON 로드 시:
// - update_policy = "critical" → pending todo batch update 트리거
// - anchor_migration 규칙 읽기 → anchor_ref 마이그레이션
```

**Firestore Rules**: Guide metadata는 read-only (클라이언트 신뢰, 변경 금지)

```javascript
match /guides/{guideId} {
  allow read: if true;  // 누구나 읽기 가능 (public metadata)
  allow write: if false;  // 쓰기 금지 (admin 수동 배포)
}
```

---

#### 6. occurred_on 형식 검증 (Round 5, §2.3 지원)
현재 규칙: [[policies/domain/schedule-shift-rules]] SR-090, SR-093
`occurred_on`을 Todo 허용 필드에 추가한다. Rules는 **형식만** 검증하며 날짜 비교(간격 판정)는 하지 않는다 — "Rules는 `minIntervalFromPrevious` 실제 날짜 비교를 하지 않는다"는 기존 Rules/Swift 검증 분리 원칙 유지 (`firestore-data-model-contract.md`).

```javascript
// family/{familyId}/todos/{todoId} — occurred_on: 기록 전용 optional 필드
function isValidOccurredOn(data) {
  return !('occurred_on' in data)
    || data.occurred_on == null
    || (data.occurred_on is string
        && data.occurred_on.matches('^[0-9]{4}-[0-9]{2}-[0-9]{2}$'));
}
```

- **쓰기 게이트 없음**: `occurred_on` 값이 window·min-interval과 어떤 관계여도 write는 허용된다. 위반 판정은 read-time 파생 (§2.3 Round 5), Firestore에 저장하지 않는다.
- `status`와 독립: Rules는 형식만 본다. done이 아닌 Todo에 기록을 허용할지는 §4.1 UI 트랙 소관.
- 구현 시 `firestore.rules`의 Todo 필드 whitelist에 `occurred_on` 추가. `firestore-data-model-contract.md`의 todos 필드 목록 갱신은 Rules 배포와 함께 수행 (계약 문서는 배포된 구현 상태를 기술하므로 선반영 금지).

---

### Activity Log Append-only Enforcement

```javascript
// family/{familyId}/activities/{activityId}
match /activities/{activityId} {
  allow create: if
    isParent() &&
    request.resource.data.created_at == now &&
    // Round 5: 이름 스냅샷 필수 — actor 이름 없는 Activity는 Member hard delete 후 "알 수 없음" 표시를 유발
    request.resource.data.keys().hasAll(['action', 'created_at', 'actor_member_id', 'actor_name']);
  
  allow read: if isParent();
  allow update, delete: if false;  // Append-only: update/delete 금지
}
```

---

### Summary: Rules 배포 체크리스트

| 항목 | Rules | Cloud Function | 검증 |
|------|-------|----------------|------|
| 2.8.1 birthDate trigger | read-only | onChange trigger | birthDate == null → pending todo.window != null |
| 2.8.2 Guide upgrade | read-only | onWrite trigger + batch | activity `.guideUpgradeApplied` 확인 |
| 2.8.3 Chain shift | write허용 | precondition check | concurrent write 후 conflict 감지 |
| 2.8.4 Resubscribe | unsubscribed_at 제약 | batch create | 재구독 후 missing todo 없음 |
| 2.8.5 Anchor migration | read-only | onWrite trigger | todo.anchor_ref.kind 변경 기록 |
| Activity append-only | create-only | — | delete 불가능 확인 |
| §2.3 occurred_on (Round 5) | 형식 검증만 (YYYY-MM-DD string 또는 null), 날짜 비교 없음 | — | 잘못된 형식 거부 + 날짜 비교 없음 확인 |
| Round 5 간격 위반 배지 | 파생 필드(`has_interval_violation`/`interval_violation`/`violation_state`) 쓰기를 레거시 필드(`guide_item_id` 등) reject 목록에 추가 | — | 해당 필드 포함 쓰기가 Rules에서 거부됨 |

---

## 6. 참조

- 논의 원본: 2026-04-19 ~ 2026-04-22 세션 (주요 세션 ID: `5d4db234`). 2.7 다중 멤버 / Anchor / Subject 모델은 2026-04-22 후속 세션에서 확정.
- 관련 문서:
  - [`docs/archive/data-model/legacy/parentodo-master-document.md`](archive/data-model/legacy/parentodo-master-document.md)
  - [`docs/policies/architecture/software-architecture.md`](policies/architecture/software-architecture.md)
  - [`docs/policies/product/service-overview.md`](policies/product/service-overview.md)
  - [`docs/policies/operations/known-traps.md`](policies/operations/known-traps.md)
