> **문서 분류: 보관** — 현재 정책·구현 계획의 기준으로 사용하지 않는다. 필요한 경우 현재 코드와 `docs/policies/`를 다시 확인한다.

# ParenTodo 마스터 문서

> **SUPERSEDED (2026-04-23)** — Phase 1 데이터 모델의 canonical 소스는 [`data-model-decisions.md`](../../../data-model-decisions.md) 이다. 이 문서의 ER 다이어그램·vocabulary (`todoSet`, `set_id`, `assigned_member_id`, `user_delta_days`, `open|done|deleted`, `families/` 플러럴) 는 **사용 금지**. Phase 1 구현 기준은 `data-model-decisions.md §5 스냅샷` + `§5.1 와이어 포맷` + `§5.2 인덱스`. 이 문서는 역사적 맥락 보존 및 설계 원칙(§설계 원칙, §부모는 잊어버린다 등 서술 파트)만 참조용으로 유지.

> Seed: [`docs/archive/data-model/legacy/seed-firestore-data-model.yaml`](seed-firestore-data-model.yaml) 기반
> 최종 업데이트: 2026-04-05

---

## 부모는 잊어버린다

아이가 태어나면 할 일이 쏟아진다. 예방접종, 출생신고, 육아수당 신청 — 처음엔 긴장해서 다 챙기지만, 3개월이 지나면 잊기 시작한다. 6개월이 지나면 "이거 언제까지였지?" 하고 뒤늦게 찾아보게 된다.

학교에 들어가면 더 복잡해진다. 개학일, 소풍, 학부모 상담, 운동회, 학예회, 방학 — 학교에서 종이 한 장 보내주면 그게 전부다. 냉장고에 붙여두고 까먹는다.

**둘째가 생기면 진짜 무너진다.** 첫째 때 겪었던 일정이 둘째에게도 오는데, 시기가 다르다. 첫째의 초등학교 행사와 둘째의 예방접종이 같은 주에 겹친다. 메모장에 적어두지만 그 메모장을 찾지 못한다.

### 이 문제가 어려운 진짜 이유

"달력 앱에 직접 넣으면 되지 않나요?"

안 됩니다. 이유가 있습니다:

1. **날짜가 "대략"이다** — "운동회는 10월"이라고 하면, 정확히 몇 일인지 모른다. 학교마다 다르고, 매년 다르다. 기존 달력 앱은 "10월 15일 오후 2시"같은 정확한 시각만 다룬다. "10월 어딘가"를 표현할 수 없다.

2. **기준일이 바뀌면 전부 틀어진다** — 출산예정일이 2주 당겨지면, 출산 준비물 일정이 전부 2주씩 당겨져야 한다. 아이의 입학 연도가 달라지면 6년치 학교 행사 일정이 전부 재계산되어야 한다. 기존 달력에서는 하나하나 수동으로 옮겨야 한다.

3. **나라마다, 지역마다 다르다** — 한국의 초등학교 3학년은 3월에 개학하고 운동회가 10월에 있다. 미국 캘리포니아는 8월에 개학하고 운동회 대신 Field Day가 5월에 있다. 독일 바이에른은 여름방학이 8월이지만, 베를린은 7월이다. 같은 나라 안에서도 주(州)별로 최대 5~6주까지 차이난다.

4. **음력, 이슬람력, 페르시아력** — 추석은 매년 다른 양력 날짜에 온다. 라마단도 마찬가지다. 이란에서는 학교 일정 자체가 페르시아력으로 운영된다. 전 세계 부모를 지원하려면, 그레고리력만으로는 부족하다.

### ParenTodo의 해법

우리는 **"의도"와 "결과"를 분리**했다.

"출산 9주 전에 아기옷을 사라"는 의도(ScheduleRule)다. 출산예정일이 7월 15일이면 5월 13일이 결과(ResolvedWindow)다. 예정일이 7월 1일로 바뀌면? 규칙은 그대로, 결과만 4월 29일로 자동 재계산된다.

"운동회는 10월 어딘가"도 의도다. 정확한 날짜를 모르니까 **구간(window)**으로 표현한다. 10월 1일~31일. 앱은 이 구간의 시작에 "이번 달에 해야 해요"라고 알려주고, 끝에 가까워지면 "마감 임박"으로 에스컬레이션한다.

이 시스템 위에 **지역(Region)**과 **언어(Locale)**를 분리했다. 미국 캘리포니아에 사는 한국인 부모에게는 캘리포니아의 학사일정을, 한국어로 보여준다. 지역이 "무엇을" 결정하고, 언어가 "어떻게" 결정한다.

### 설계 원칙

1. **authored intent와 resolved result 분리** — 템플릿이 의미한 것(ScheduleRule)과 계산 결과(ResolvedWindow)를 분리
2. **Apple Foundation Calendar 활용** — DateComponents + Calendar로 fuzzy date, 비그레고리안, 윤년/짧은달 자동 처리
3. **Fuzzy date는 구간(window)** — exact date = start==end인 window의 특수 케이스
4. **ScheduleRule은 immutable** — 유저 조정은 `user_delta_days`로만
5. **놓치지 않음 보장** — precision별 단계적 attention (단일 notify_at 아님)
6. **Region ≠ Locale** — 지역이 행사를 결정하고, 언어는 표시만 결정
7. **하이브리드 배포** — 오프라인 보장(번들) + 즉시 업데이트(서버)

---

## 이하 구현 상세

---

## ER 다이어그램

```mermaid
erDiagram
    users ||..o| family : "family_id"
    users ||..o| members : "member_id"
    family ||--o{ members : "subcollection"
    family ||--o{ invites : "subcollection"
    family ||--o{ todoSets : "subcollection (planned)"
    family ||--o{ todos : "subcollection (planned)"
    todoSets ||--o{ todos : "set_id"

    users {
      string uid "Firebase Auth UID = doc ID"
      string email
      string family_id
      string member_id "연결된 members doc ID"
      string attConsentStatus "authorized|denied|notDetermined"
      string locale "en_US|ko_KR|ja_JP"
      boolean onboarded
      int first_weekday "1=일요일, 2=월요일. null=로케일 기본값 (planned)"
      string lastLoginCity
      string lastLoginCountry
      datetime lastLoginDate
      datetime signUpDate
      datetime created_at
      datetime updated_at
    }

    family {
      string family_id "doc ID"
      string created_by "uid"
      string[] user_ids
      datetime created_at
      datetime updated_at
    }

    members {
      string member_id "doc ID"
      string name
      string gender
      string role "parent|child"
      datetime birth_date "null=태아, 출생 후 실제 생일로 업데이트"
      boolean is_born "false=태아, true=출생아 (planned)"
      string user_id "null=아이, parent만 uid 있음"
      string avatar_url "planned"
      int sort_order "planned"
      int school_entry_year_override "null=자동계산, 값=부모 수동 지정 (planned)"
      datetime created_at
      datetime updated_at
    }

    invites {
      string invite_id "doc ID"
      string family_id
      string created_by "uid"
      string short_code "6자리 숫자"
      string token "doc ID와 동일"
      boolean used
      string used_by "uid"
      datetime expires_at
      datetime created_at
      datetime updated_at
    }

    todoSets {
      string set_id "doc ID (planned)"
      string template_set_id "앱 번들 식별자"
      string anchor_type "birth_date|due_date|school_entry_date"
      string[] assigned_member_ids
      datetime created_at
      datetime updated_at
    }

    todos {
      string todo_id "doc ID (planned)"
      string set_id "null=커스텀"
      string template_item_id "null=커스텀"
      string title "커스텀만"
      string assigned_member_id
      object schedule_rule "{calendar, distance, target, windowDuration} immutable, 커스텀은 null"
      int user_delta_days "유저 수동 조정 일수. 초기값 0"
      int sort_order "window_start 기준 정렬 순서. 이동 시 재계산"
      string window_start "civil date string YYYY-MM-DD"
      string window_end "civil date string YYYY-MM-DD"
      string precision "day|week|period|month|year"
      timestamp due_at "진짜 마감일. precision=day일 때만 값, fuzzy면 null"
      timestamp notify_at "planned"
      string memo
      object reminder "notify_at, timezone (planned)"
      string status "open|done|deleted"
      datetime completed_at
      datetime deleted_at
      datetime created_at
      datetime updated_at
    }
```

---

## 핵심 타입 정의

### ScheduleRule — 템플릿 규칙 (immutable, DateComponents 기반)

> 참고: [DateComponents 공식 문서](https://developer.apple.com/documentation/foundation/datecomponents)
> 가이드 JSON 작성법: [`docs/policies/domain/guide-authoring.md`](../../../policies/domain/guide-authoring.md)

```swift
struct ScheduleRule: Codable, Equatable, Sendable {
    let calendar: Calendar.Identifier   // .gregorian, .chinese, .islamic 등
    let distance: DateComponents         // anchor에서 거리 (e.g., year: 8, month: -1)
    let target: DateComponents?         // 월 내 정렬 (e.g., day: 15, weekOfMonth: 2)
    let windowDuration: WindowDuration? // fuzzy 범위 (nil = exact day)
}

/// DateComponents 기반 구간 또는 월 분할(MonthPortion) 문자열.
/// JSON: `{ "day": 10 }`, `{ "month": 1 }`, `"early"`, `"mid"`, `"late"`
enum WindowDuration: Codable, Equatable, Sendable {
    case components(DateComponents)       // { "day": 10 }, { "month": 1 }
    case portion(MonthPortion)            // "early", "mid", "late"
}

/// 월 내 구간: early (1~10일), mid (11~20일), late (21~말일)
enum MonthPortion: String, Codable { case early, mid, late }
```

DateComponents의 nil 필드가 곧 fuzzy:

- `DateComponents(month: 10)` → "10월 어딘가"
- `DateComponents(month: 11, day: 15)` → "11월 15일 정확히"
- `DateComponents(month: 5, weekOfMonth: 2)` → "5월 2주차"

### Precision — windowDuration에서 유도

```swift
enum Precision: String, Codable, Sendable {
    case day          // windowDuration == nil → 정확한 날짜
    case week         // day == 7 또는 weekOfMonth/weekOfYear 키
    case period       // day > 0 (7 제외)
    case month        // month ≥ 1
    case monthPortion // WindowDuration.portion (early/mid/late)
    case year         // year ≥ 1
}
```

### ResolvedWindow — 계산 결과

```swift
struct ResolvedWindow {
    let windowStart: String      // civil date "YYYY-MM-DD" (timezone 무관)
    let windowEnd: String        // civil date "YYYY-MM-DD"
    let precision: Precision     // windowDuration에서 유도
    let dueAt: Date?             // precision == .day일 때만 absolute instant
}
```

### 날짜 저장 정책: civil date vs absolute instant

| 필드 | 의미 | 저장 형식 | 이유 |
| --- | --- | --- | --- |
| `window_start`, `window_end` | 사람이 인식하는 달력 날짜 | ISO string `"2029-11-15"` | timezone 이동 시 날짜 밀림 방지 |
| `due_at`, `notify_at` | 알림/마감의 절대 시각 | Firestore Timestamp (UTC) | 정확한 시각 필요 |
| `created_at`, `updated_at` | 시스템 타임스탬프 | Firestore Timestamp (UTC) | 표준 |

> Firestore 문자열 정렬은 zero-padded ISO date에서 시간순과 일치한다. 쿼리 정렬에 문제없음.

---

## 샘플 데이터

### 출산준비물 (`anchor_type: due_date`, `calendar: .gregorian`)

> 실제 JSON: [`guides/kr_birth_preparation.json`](../../../../parentodo-ios/Parentodo/Resources/guides/kr_birth_preparation.json)

| todo 이름 | distance | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| Prepare swaddles & diapers | `weekOfYear: -9` | nil | nil | day |
| Install car seat | `weekOfYear: -9` | nil | nil | day |
| Pack hospital bag | `weekOfYear: -6` | nil | nil | day |
| Prepare bottles & sterilizer | `weekOfYear: -6` | nil | nil | day |
| Postpartum pads & discharge outfit | `weekOfYear: -2` | nil | nil | day |
| Buy baby carrier | `weekOfYear: 3` | nil | nil | day |
| Buy stroller | `weekOfYear: 4` | nil | nil | day |
| Prepare baby food supplies | `weekOfYear: 17` | nil | nil | day |

### 아이 기념일 (`anchor_type: birth_date`, `calendar: .gregorian`)

> birth_date anchor: 아이마다 생일이 다르므로 month는 target에 유지 (절대 월).

| todo 이름 | distance | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| 七五三 (3세) | `year: 3` | `month:11, day:15` | nil | day |
| 七五三 (5세) | `year: 5` | `month:11, day:15` | nil | day |
| 七五三 (7세) | `year: 7` | `month:11, day:15` | nil | day |
| 초등학교 입학 | `year: 6` | `month:4, day:1` | nil | day |

### 초등3학년 행사 (`anchor_type: school_entry_date`, `calendar: .gregorian`)

> 실제 JSON: [`guides/kr_grade3_events.json`](../../../../parentodo-ios/Parentodo/Resources/guides/kr_grade3_events.json)
>
> school_entry_date anchor: 모든 아이의 entry_month 동일 → distance에 month 포함 (상대 거리).
> distance `year: 2` = 입학 후 2년 = 3학년. `month: N` = 입학월에서 N개월 후.
> 음수 distance 허용: `month: -1` = 입학 1개월 전 (준비 이벤트).

| todo 이름 | distance | target | windowDuration | precision |
| --- | --- | --- | --- | --- |
| 개학일 | `year: 2` | nil | `"early"` | monthPortion |
| 학부모 상담 | `year: 2, month: 1` | nil | `"mid"` | monthPortion |
| 봄 소풍 | `year: 2, month: 2` | `weekOfMonth:2` | `day: 7` | week |
| 수영 수업 | `year: 2, month: 3` | nil | `month: 1` | month |
| 여름방학 시작 | `year: 2, month: 4` | `day:20` | nil | day |
| 2학기 개학 | `year: 2, month: 6` | nil | `"early"` | monthPortion |
| 운동회 | `year: 2, month: 7` | nil | `month: 1` | month |
| 학예회 | `year: 2, month: 8` | nil | `"late"` | monthPortion |
| 겨울방학 | `year: 2, month: 9` | nil | `"late"` | monthPortion |
| 종업식 | `year: 2, month: 11` | nil | `"mid"` | monthPortion |

### 비그레고리안 예시

> 비그레고리안 캘린더 (chinese, islamic 등): month는 target에 유지 (해당 캘린더의 절대 월).

| todo 이름 | calendar | distance | target | windowDuration | precision |
| --- | --- | --- | --- | --- | --- |
| 추석 (음력 8/15) | `.chinese` | `year: 0` | `month:8, day:15` | nil | day |
| 설날 (음력 1/1) | `.chinese` | `year: 1` | `month:1, day:1` | `day: 3` | period |
| 라마단 시작 | `.islamic` | `year: 0` | `month:9, day:1` | `month: 1` | month |

> `Calendar(identifier: .chinese)` + `DateComponents(month:8, day:15)` → 매년 다른 그레고리안 날짜로 resolve.

---

## Q3 날짜 계산 로직 (Pseudocode)

### 0. Anchor resolver

```swift
func resolveAnchorDate(todoSet: TodoSet, member: Member) -> Date {
    switch todoSet.anchorType {
    case .birthDate:
        return member.birthDate

    case .dueDate:
        return member.birthDate   // 태아일 때 birthDate = 출산예정일

    case .schoolEntryDate:
        if let override = member.schoolEntryYearOverride {
            // 부모가 수동 지정한 입학 연도
            return DateComponents(year: override, month: 4, day: 1).date!
        } else {
            return resolveSchoolEntryDate(member.birthDate, locale: member.locale)
            // 로케일별 입학 커트오프 (일본: 4/1, 한국: 출생연도 기준)
        }
    }
}
```

### 1. resolve — 핵심 알고리즘

```swift
func resolve(anchor: Date, rule: ScheduleRule, deltaDays: Int = 0,
             firstWeekday: Int = 2) -> ResolvedWindow {
    var cal = Calendar(identifier: rule.calendar)
    cal.firstWeekday = firstWeekday  // 유저 설정: 1=일요일, 2=월요일

    // Step 1: distance 적용 — anchor에서 거리만큼 이동
    let base = cal.date(byAdding: rule.distance, to: anchor)!

    // Step 2: target 정렬 (있으면) — base - 1일에서 forward search
    let start: Date
    if let target = rule.target {
        // base - 1일에서 forward search → base 당일도 매칭 대상에 포함
        let dayBefore = cal.date(byAdding: .day, value: -1, to: base)!
        start = cal.nextDate(after: dayBefore, matching: target, matchingPolicy: .nextTime)!
    } else {
        start = base
    }

    // Step 3: window 계산 (portion 분기 포함)
    let windowStart: Date
    let end: Date
    if let wd = rule.windowDuration {
        switch wd {
        case .components(let dur):
            windowStart = start
            end = cal.date(byAdding: dur, to: start)!
        case .portion(let portion):
            // early: 1~10일, mid: 11~20일, late: 21~말일
            let (pStart, pEnd) = resolveMonthPortion(portion, baseDate: start, calendar: cal)
            windowStart = pStart
            end = pEnd
        }
    } else {
        windowStart = start
        end = start  // exact day: window_start == window_end
    }

    // Step 4: user_delta_days 적용
    let adjustedStart = cal.date(byAdding: .day, value: deltaDays, to: windowStart)!
    let adjustedEnd = cal.date(byAdding: .day, value: deltaDays, to: end)!

    // Step 5: precision 유도 — WindowDuration 타입에서 결정
    let precision = derivePrecision(windowDuration: rule.windowDuration)
    let dueAt = (precision == .day) ? adjustedStart : nil

    return ResolvedWindow(
        windowStart: adjustedStart.isoDateString,  // "YYYY-MM-DD"
        windowEnd: adjustedEnd.isoDateString,
        precision: precision,
        dueAt: dueAt
    )
}
```

> **Step 2 − forward search 기점**: `base - 1일`에서 시작하여 base 당일도 매칭 대상에 포함한다.
> 이전 코드는 `after: base`로 시작하여 base 당일이 target과 일치해도 다음 달로 넘어가는 버그가 있었다.
>
> **Step 3 − MonthPortion**: `"early"`, `"mid"`, `"late"` 문자열은 `WindowDuration.portion`으로 디코딩되어,
> start를 해당 월의 구간(1~10, 11~20, 21~말일)으로 재설정한다.
>
> **Year boundary**: `Calendar.nextDate(after:matching:matchingPolicy: .nextTime)`이 자동 처리.
> `base = 2029-04-01`, `target = month:2` → **2030-02-01** (다음 해 2월).
>
> **주 시작일**: `cal.firstWeekday` 설정으로 `weekOfMonth` 계산이 자동 반영.
> 같은 "5월 2주차"가 월요일 시작이면 5/5~5/11, 일요일 시작이면 5/4~5/10.
>
> **비그레고리안**: `Calendar(identifier: .chinese)` 사용 시 음력 → 양력 변환 자동.

---

### 2. 세트 → TODO 일괄 생성

```swift
func createTodosFromSet(templateSet: TemplateSet, member: Member, user: User) {
    let anchor = resolveAnchorDate(todoSet: templateSet, member: member)

    for item in templateSet.items.sorted(by: \.sortOrder) {
        let window = resolve(
            anchor: anchor,
            rule: item.scheduleRule,
            firstWeekday: user.firstWeekday ?? locale.firstWeekday
        )

        create Todo {
            setId:            todoSet.id
            templateItemId:   item.id
            assignedMemberId: member.id
            sortOrder:        item.sortOrder
            scheduleRule:     item.scheduleRule  // immutable
            userDeltaDays:    0
            windowStart:      window.windowStart
            windowEnd:        window.windowEnd
            precision:        window.precision
            dueAt:            window.dueAt
            status:           .open
        }
    }
}
```

---

### 3a. 연동 이동: `shiftWithChain(todo, deltaDays)`

```swift
func shiftWithChain(todo: Todo, deltaDays: Int) {
    let subsequent = todos
        .filter { $0.setId == todo.setId && $0.sortOrder >= todo.sortOrder }

    for t in subsequent {
        t.windowStart  = t.windowStart.addingDays(deltaDays)
        t.windowEnd    = t.windowEnd.addingDays(deltaDays)
        if t.dueAt != nil { t.dueAt! += deltaDays }
        t.userDeltaDays += deltaDays
    }
}
```

---

### 3b. 단독 이동 (순서 변경): `shiftSolo(todo, deltaDays)`

```swift
func shiftSolo(todo: Todo, newStartDate: String) {
    let anchor = resolveAnchorDate(todo)
    let original = resolve(anchor: anchor, rule: todo.scheduleRule, deltaDays: 0)

    todo.userDeltaDays = daysBetween(original.windowStart, newStartDate)
    let updated = resolve(anchor: anchor, rule: todo.scheduleRule, deltaDays: todo.userDeltaDays)

    todo.windowStart = updated.windowStart
    todo.windowEnd   = updated.windowEnd
    todo.dueAt       = updated.dueAt

    // 세트 내 모든 todo를 window_start 순으로 재정렬
    let allInSet = todos.filter { $0.setId == todo.setId }
        .sorted(by: \.windowStart)
    for (i, t) in allInSet.enumerated() {
        t.sortOrder = i + 1
    }
}
```

---

### 4. 기준일 변경 시 재계산

```swift
func recalculateOnAnchorChange(member: Member, newAnchor: Date, user: User) {
    let affected = todos.filter {
        $0.assignedMemberId == member.id && $0.status == .open
    }

    for todo in affected {
        // scheduleRule 불변, userDeltaDays 보존
        let updated = resolve(
            anchor: newAnchor,
            rule: todo.scheduleRule,
            deltaDays: todo.userDeltaDays,
            firstWeekday: user.firstWeekday ?? locale.firstWeekday
        )
        todo.windowStart = updated.windowStart
        todo.windowEnd   = updated.windowEnd
        todo.dueAt       = updated.dueAt
    }

    // sort_order 재정렬
    for set in affectedSets {
        resortByWindowStart(set)
    }
}
```

---

### 5. AttentionPolicy — "놓치지 않음" 보장

단일 `notify_at` 대신, precision별 단계적 surfacing.
정책은 precision에서 유도하므로 **todo별 저장 불필요**, 런타임 계산.

```swift
func attentionEvents(todo: Todo) -> [AttentionEvent] {
    let start = todo.windowStart
    let end   = todo.windowEnd
    let days  = daysBetween(start, end)

    if days == 0 {
        // exact day: 단일 알림
        return [.remind(at: start, priority: .high)]
    }

    // fuzzy: 단계적 escalation
    return [
        .preview(at: start.addingDays(-2),  priority: .low),    // "곧 해야 해요"
        .windowOpen(at: start,              priority: .medium),  // "이번 달/주에 해야 해요"
        .nudge(at: midpoint(start, end),    priority: .medium),  // 미완료 시 리마인더
        .closingSoon(at: end.addingDays(-2), priority: .high),   // "마감 임박"
        .overdue(at: end,                   priority: .urgent)   // "놓쳤어요"
    ]
}
```

| precision | window 예시 | preview | open | nudge | closing | overdue |
| --- | --- | --- | --- | --- | --- | --- |
| day | 11/15 ~ 11/15 | 11/13 | 11/15 | - | - | 11/16 |
| week | 5/5 ~ 5/11 | 5/3 | 5/5 | 5/8 | 5/9 | 5/12 |
| period | 3/1 ~ 3/10 | 2/27 | 3/1 | 3/5 | 3/8 | 3/11 |
| month | 10/1 ~ 10/31 | 9/29 | 10/1 | 10/16 | 10/29 | 11/1 |

---

### 6. UI에서 전후 간격 표시

```swift
// client-side 계산, Firestore에 저장하지 않음
let sorted = todos
    .filter { $0.status == .open }
    .sorted(by: \.windowStart)

for i in 1..<sorted.count {
    let gap = daysBetween(sorted[i-1].windowStart, sorted[i].windowStart)
    display(gap)  // "+2주", "+4일" etc
}
```

---

## 이전 결정 보존 사항

- `interval_from_prev`는 저장하지 않음 — client에서 `window_start` 정렬 후 계산
- `user_delta_days` 분리 원칙 유지 — scheduleRule은 immutable
- Firestore 정렬: `[window_start ASC, created_at ASC]` (동점 시 보조 키)
- `window_start`는 항상 non-null (완료 상태에서도 정렬 가능하도록)

## Q4 템플릿 배포 전략

### 결정: 하이브리드 (번들 내장 + 서버 패치)

> 결정일: 2026-04-04, 3자 AI 토론 (Claude/Codex/Gemini 만장일치) 반영

**원칙**: 오프라인에서 빈 화면은 절대 안 된다.

| 구분 | 역할 | 이유 |
| --- | --- | --- |
| 앱 번들 (canonical) | 기본 템플릿 내장, 오프라인 보장 | 부모 앱 특성상 네트워크 실패 = UX 붕괴 |
| 서버 (override) | 최신 버전 패치, 신규 region 추가 | 학사일정 오류 수정/지역 확장을 앱 심사 없이 대응 |

#### Region vs Locale 구분

```text
Region (지역) → 어떤 행사가 있는지 결정 (= 학교 시스템)
Locale (언어) → 그 행사를 어떻게 보여줄지 결정 (= UI 표시)
```

| 가족 | Region | Locale | 결과 |
| --- | --- | --- | --- |
| 한국 사는 한국인 | `kr` | `ko` | 한국 학사일정, 한국어 표시 |
| 미국 CA 사는 한국인 | `us-ca` | `ko` | 캘리포니아 학사일정, 한국어 표시 |
| 일본 사는 한국인 | `jp` | `ko` | 일본 학사일정, 한국어 표시 |
| 독일 바이에른 사는 터키인 | `de-by` | `tr` | 바이에른 학사일정, 터키어 표시 |

#### 업데이트 흐름

```text
1. 앱 시작 → 번들(또는 로컬 캐시) 즉시 로드 → 화면 표시
2. 백그라운드 → 서버 version 확인
3. 서버 version > 로컬 version → 다운로드 & 로컬 캐시 저장
4. 다음 실행 시 → 캐시 > 번들 우선 로드
```

> **서버 저장소**: v1은 Firestore (이미 사용 중, 운영 복잡도 최소화). 읽기 전용 트래픽이 늘면 CDN/정적 JSON으로 전환 검토.
>
> **유효성 검증**: 서버 배포 전 CI에서 ScheduleRule 유효성 검사 필수 — `DateComponents(month: 13)` 같은 잘못된 규칙 방지.

---

### Region 계층 구조 — 하위 지역 지원

> 조사일: 2026-04-04, 3개 리서치 에이전트 병렬 조사 결과 반영

**발견**: 주요 국가 중 상당수가 국가 단위(`us`, `in`) 하나로는 학사일정 템플릿을 제공할 수 없다.

| 국가 | sub-region 필요 | 근거 | region 코드 예시 |
| --- | --- | --- | --- |
| 한국 | 불필요 | 전국 통일 학사일정 | `kr` |
| 일본 | 불필요 | 전국 거의 동일 | `jp` |
| 중국 | 선택적 | 큰 틀은 동일, 세부 차이 | `cn` (v1 충분) |
| **미국** | **필수** | 학년 시작 최대 5주 차이, 봄방학 2~4월 분산, 주별 고유 공휴일 | `us-ca`, `us-ny` |
| **인도** | **필수** | 학년 시작 1~2개월 차이, 축제 휴일이 주별로 완전히 다름 | `in-north`, `in-ke` |
| **독일** | **필수** | 여름방학 주별 최대 6주 차이 (교통 분산 목적, 공식 발표) | `de-by`, `de-be` |
| **호주** | **필수** | 주별 독립 학기 일정 | `au-nsw`, `au-vic` |
| **캐나다** | **필수** | 주별 개학일/March Break 다름 | `ca-on`, `ca-qc` |
| 브라질 | 권장 | 카니발 등으로 유동적 | `br-sp` |
| 인도네시아 | 권장 | 종교 구성에 따라 방학 차이 | `id-jk` |

#### Region 코드 체계

```text
{country}               ← 국가 단위 (kr, jp, cn)
{country}-{subdivision} ← 국가-주/연방주 (us-ca, de-by, in-ke)
```

- 한국/일본처럼 subdivision 불필요한 나라는 `"kr"` 그대로 사용
- 미국/인도/독일은 subdivision 필수
- `country` 부분으로 필터링하면 해당 국가 전체 공통 템플릿도 매칭 가능

> **학부모 행사 (미국)**: Back-to-School Night, 학부모 면담 등은 1만 3천 학군이 각자 일정을 정해 템플릿화 불가.
> `windowDuration`을 넉넉하게 잡은 "시기 가이드"로만 제공하는 것이 현실적.
>
> **독일/호주**: 정부가 매년 공식 일정을 발표하므로 예측 가능. 서버 패치(하이브리드 전략)로 매년 JSON 업데이트.

#### 달력 체계별 국가 분류

> 조사일: 2026-04-04, 리서치 에이전트 조사 결과 반영

대부분의 국가가 학사/육아 일정에 그레고리력을 사용하지만, 일부 국가는 비그레고리력이 일상 주력이다.

| 국가 | 일상 달력 | 학교/육아 | Apple Calendar.Identifier | 등급 |
| --- | --- | --- | --- | --- |
| 한국, 일본, 미국, 독일 등 | 그레고리력 | 그레고리력 | `.gregorian` | 그레고리력 주력 |
| **이란** | Solar Hijri (Jalali) | **Shamsi** | `.persian` | **비그레고리력 주력** |
| **아프가니스탄** | Solar Hijri | **Shamsi** | `.persian` | **비그레고리력 주력** |
| **에티오피아** | 에티오피아력 (13개월) | **에티오피아력** | `.ethiopicAmeteMihret` | **비그레고리력 주력** |
| **네팔** | Bikram Sambat | **BS** | **미지원** | **비그레고리력 주력** |
| **사우디아라비아** | Umm Al-Qura (Hijri) | Hijri + Gregorian 병기 | `.islamicUmmAlQura` | 이중 체계 (Hijri 우선) |
| 태국 | 불기 (BE) | Gregorian + BE 연도 | `.buddhist` | 그레고리력 주력 (연도만) |
| 이스라엘 | 히브리력 | Gregorian | `.hebrew` | 그레고리력 주력 |
| 인도 | 사카력 (공식) | **Gregorian** | `.indian` (사실상 불필요) | 그레고리력 주력 |

> **인도**: 사카력(`.indian`)은 1957년 공식 채택되었으나 대중에게 수용되지 못함.
> 학교, 병원, 정부 앱(CoWIN, DigiLocker) 전부 그레고리력 사용.
> 축제(디왈리, 홀리)는 힌두 음양력으로 "결정"되지만 그레고리력 날짜로 "발표"됨.
>
> **네팔**: Bikram Sambat가 일상 주력이나 Apple Calendar.Identifier에 없음.
> 지원 시 커스텀 변환 로직 필요 — v1 타깃에서 제외, 수요 발생 시 검토.

##### ScheduleRule.calendar 필드에서 실제 필요한 달력

```text
v1 (한국/일본):
  .gregorian  — 학사일정, 육아 일정 전부
  .chinese    — 음력 축제 (추석, 설날)

글로벌 확장 시 추가:
  .islamic / .islamicUmmAlQura  — 사우디, 인도네시아 등 이슬람 축제
  .persian                      — 이란, 아프가니스탄 학사일정
  .ethiopicAmeteMihret          — 에티오피아 학사일정
  .buddhist                     — 태국 (연도 체계만 다름)

사실상 불필요:
  .indian     — 인도에서도 실생활에 안 쓰임
  .hebrew     — 이스라엘도 학사/육아는 그레고리력
```

#### Region 자동 감지 — GeoLite2 + Cloud Functions

유저 접속 시 자동으로 알 수 있는 정보(IP, 로케일, 타임존)만으로는 sub-region을 정확히 특정할 수 없다.
GeoLite2 City mmdb를 Cloud Functions에서 사용하여 IP → ISO 3166-2 subdivision 코드를 추출하고, 유저에게 확인받는 방식을 채택.

```text
[iOS 앱 첫 실행]
  ↓
디바이스 로케일 (ko_KR, en_US 등) → language 확정
  ↓
Cloud Functions: detectRegion 호출 (req.ip 자동 전달)
  ↓
GeoLite2 mmdb 조회 → { country: "IN", subdivision: "TN", city: "Chennai" }
  ↓
needs_subdivision("in") == true → region 후보 = "in-tn"
  ↓
권역 매핑: "TN" → "in-south-tn"
  ↓
온보딩 화면: "학교가 타밀나두에 있나요?" [예] [다른 지역 선택]
  ↓
유저 확인 → users.region = "in-south-tn" 저장
```

한국/일본은 sub-region 불필요 → **추가 질문 없이 바로 진행**:

```text
[iOS 앱 첫 실행]
  ↓
Cloud Functions → { country: "KR", subdivision: null }
  ↓
needs_subdivision("kr") == false → region = "kr" 확정, 질문 안 함
```

##### Cloud Functions: detectRegion

```typescript
import maxmind, { CityResponse } from 'maxmind';

const lookup = await maxmind.open<CityResponse>('GeoLite2-City.mmdb');

// sub-region이 필요한 국가 목록
const NEEDS_SUBDIVISION = new Set(['us', 'in', 'de', 'au', 'ca', 'br', 'id']);

// 인도: ISO 3166-2 주 코드 → 권역 코드 매핑 (주 단위 템플릿이 없는 경우)
const SUBDIVISION_TO_REGION: Record<string, Record<string, string>> = {
  in: {
    DL: 'in-north', UP: 'in-north', PB: 'in-north', HR: 'in-north',
    MH: 'in-west',  GJ: 'in-west',
    TN: 'in-south-tn',
    KL: 'in-south-ke',
    KA: 'in-south-ka',
    WB: 'in-east',  OR: 'in-east',
  },
};

export const detectRegion = functions.https.onCall((data, context) => {
  const ip = context.rawRequest.ip;
  const geo = lookup.get(ip);
  if (!geo?.country) return { region: null };

  const country = geo.country.iso_code!.toLowerCase();
  const subdiv = geo.subdivisions?.[0]?.iso_code?.toLowerCase();

  let region: string;
  if (NEEDS_SUBDIVISION.has(country) && subdiv) {
    // 권역 매핑이 있으면 사용, 없으면 country-subdivision 그대로
    const mapping = SUBDIVISION_TO_REGION[country];
    region = mapping?.[subdiv.toUpperCase()] ?? `${country}-${subdiv}`;
  } else {
    region = country;
  }

  return {
    region,
    country,
    subdivision: subdiv,
    subdivisionName: geo.subdivisions?.[0]?.names?.en,
    city: geo.city?.names?.en,
    needsConfirmation: NEEDS_SUBDIVISION.has(country),
  };
});
```

> **GeoLite2 운영**:
>
> - 무료 (MaxMind 계정 필요), 정확도: 국가 99.5%, 주/지역 ~80%
> - mmdb 파일 ~60MB — Cloud Functions 번들에 포함
> - 2주 1회 업데이트, CI에서 자동 다운로드 → 재배포
> - 80% 정확도로 "추천"하고 유저가 확인/수정 → 프라이버시 친화적 (GPS 권한 불필요)

##### users 컬렉션 변경

```text
users {
  ...기존 필드...
  string region "kr|us-ca|in-south-tn 등. 온보딩에서 확정, 설정에서 변경 가능"
}
```

> 기존 `lastLoginCity`/`lastLoginCountry`도 detectRegion 응답에서 함께 갱신 가능.

---

### 템플릿 세트 스키마 (앱 번들 / 서버 공통)

템플릿은 **제품이 큐레이션한 정책성 콘텐츠** — 유저 생성 데이터가 아님.

#### 파일 구조

```text
templates/
  sets/
    kr/                        # 국가 단위 (subdivision 불필요)
      birth_prep.json
      child_milestones.json
      grade3_events.json
    jp/
      birth_prep.json
      child_milestones.json
      grade3_events.json
    us/                        # 국가 공통 (출산준비물 등 주와 무관한 것)
      birth_prep.json
    us-ca/                     # 캘리포니아 특화
      grade3_events.json
    us-ny/                     # 뉴욕 특화
      grade3_events.json
    de-by/                     # 독일 바이에른
      grade3_events.json
    in-north/                  # 인도 북부 권역
      grade3_events.json
```

#### TemplateSet JSON 스키마

```json
{
  "set_id": "kr_grade3_events",
  "version": 1,
  "region": "kr",
  "anchor_type": "school_entry_date",
  "display": {
    "title": { "ko": "초등 3학년 행사", "en": "Grade 3 Events", "ja": "小3行事" },
    "description": { "ko": "3학년 주요 학사일정", "en": "Key events for 3rd graders" },
    "icon": "calendar.badge.clock"
  },
  "items": [
    {
      "item_id": "kr_g3_opening",
      "title": { "ko": "개학일", "en": "First Day of School", "ja": "始業式" },
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2 },
        "target": { "month": 3, "day": 1 },
        "window_duration": { "day": 10 }
      },
      "sort_order": 1
    },
    {
      "item_id": "kr_g3_school_play",
      "title": { "ko": "학예회", "en": "School Play", "ja": "学芸会" },
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2 },
        "target": { "month": 11, "day": 21 },
        "window_duration": { "day": 10 }
      },
      "sort_order": 8
    }
  ],
  "updated_at": "2026-04-04T00:00:00Z"
}
```

미국 캘리포니아 예시 — 같은 3학년이지만 시기와 행사가 다름:

```json
{
  "set_id": "us-ca_grade3_events",
  "version": 1,
  "region": "us-ca",
  "anchor_type": "school_entry_date",
  "display": {
    "title": { "en": "Grade 3 Events", "ko": "초등 3학년 행사 (캘리포니아)", "es": "Eventos de 3er Grado" },
    "description": { "en": "Key school events for California 3rd graders" },
    "icon": "calendar.badge.clock"
  },
  "items": [
    {
      "item_id": "us-ca_g3_back_to_school",
      "title": { "en": "Back to School Night", "ko": "학기초 학부모 설명회", "es": "Noche de Regreso a Clases" },
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2 },
        "target": { "month": 9, "day": 10 },
        "window_duration": { "day": 21 }
      },
      "sort_order": 1
    },
    {
      "item_id": "us-ca_g3_cesar_chavez",
      "title": { "en": "Cesar Chavez Day (No School)", "ko": "세자르 차베스의 날 (휴교)", "es": "Día de César Chávez" },
      "schedule_rule": {
        "calendar": "gregorian",
        "distance": { "year": 2 },
        "target": { "month": 3, "day": 31 },
        "window_duration": null
      },
      "sort_order": 5
    }
  ],
  "updated_at": "2026-04-04T00:00:00Z"
}
```

#### Swift 타입 정의

```swift
/// 앱 번들 / 서버에서 공통으로 사용하는 템플릿 세트
struct TemplateSet: Codable {
    let setId: String
    let version: Int
    let region: String                        // "kr", "us-ca", "de-by" (계층적)
    let anchorType: String                    // "birth_date", "due_date", "school_entry_date"
    let display: TemplateDisplay
    let items: [TemplateItem]
    let updatedAt: Date

    /// region에서 국가 코드 추출: "us-ca" → "us", "kr" → "kr"
    var country: String {
        String(region.prefix(while: { $0 != "-" }))
    }

    /// subdivision 추출: "us-ca" → "ca", "kr" → nil
    var subdivision: String? {
        guard let idx = region.firstIndex(of: "-") else { return nil }
        return String(region[region.index(after: idx)...])
    }
}

struct TemplateDisplay: Codable {
    let title: LocalizedText                  // {"ko": "...", "en": "...", "ja": "..."}
    let description: LocalizedText?
    let icon: String?                         // SF Symbol name
}

/// 다국어 텍스트: [locale_code: text]
typealias LocalizedText = [String: String]

struct TemplateItem: Codable {
    let itemId: String
    let title: LocalizedText
    let scheduleRule: ScheduleRule
    let sortOrder: Int
}

struct ScheduleRule: Codable {
    let calendar: String                      // "gregorian", "chinese", "islamic"
    let distance: [String: Int]               // {"year": 2, "month": 7}, {"weekOfYear": -9}
    let target: [String: Int]?                // {"day": 21}, {"weekOfMonth": 2}
    let windowDuration: WindowDuration?       // {"day": 10}, "early"/"mid"/"late", nil = exact day
}
// WindowDuration: [String: Int] (e.g. {"day": 10}) 또는 String ("early", "mid", "late")
```

> **`LocalizedText` 설계**: `[String: String]` 딕셔너리로 locale code → text 매핑.
> 앱에서 표시 시: `title[currentLocale] ?? title["en"] ?? title.values.first`로 fallback.
>
> **`ScheduleRule` JSON 표현**: Swift의 `DateComponents`는 Codable이지만, JSON에서 null 필드가 많아짐.
> `[String: Int]` 딕셔너리로 저장하면 사용하는 필드만 명시적으로 표현 가능 — sparse 특성에 적합.
> 앱 로드 시 `DateComponents`로 변환: `DateComponents(year: dict["year"], month: dict["month"], ...)`.
>
> **Region 계층 파싱**: `country` / `subdivision` computed property로 `"us-ca"` → `("us", "ca")` 분리.
> 국가 공통 템플릿(`us/birth_prep.json`)과 주 특화 템플릿(`us-ca/grade3_events.json`)을 합쳐서 표시.

#### Firestore 경로 (서버 패치용)

```text
/templateSets/{set_id}              ← TemplateSet 문서 (version, region, display, updated_at)
/templateSets/{set_id}/items/{id}   ← TemplateItem 서브컬렉션
```

또는 단일 문서로 items 배열 내장 (region당 수 KB이므로 1MB 제한 이내):

```text
/templateSets/{set_id}   ← items[] 포함한 전체 문서
```

#### 버전 비교 로직

```swift
/// region "us-ca" → 국가 공통("us") + 주 특화("us-ca") 템플릿을 합쳐서 반환
func loadTemplates(region: String) async -> [TemplateSet] {
    // 1. 로컬 캐시 또는 번들 로드 (즉시)
    let country = String(region.prefix(while: { $0 != "-" }))
    var local = loadLocalTemplates(region: country)        // 국가 공통
    if region != country {
        local += loadLocalTemplates(region: region)        // 주 특화 추가
    }

    // 2. 백그라운드에서 서버 확인
    Task {
        let regions = region == country ? [country] : [country, region]
        for r in regions {
            guard let remote = try? await fetchRemoteVersions(region: r) else { continue }
            for remoteSet in remote {
                if let localSet = local.first(where: { $0.setId == remoteSet.setId }),
                   remoteSet.version > localSet.version {
                    let updated = try? await fetchRemoteTemplateSet(setId: remoteSet.setId)
                    if let updated { cacheLocally(updated) }  // 다음 실행 시 반영
                }
            }
        }
    }

    return local
}
```

---

## 참고 자료

- [DateComponents](https://developer.apple.com/documentation/foundation/datecomponents) — Apple 공식 문서
- [Calendar.Identifier](https://developer.apple.com/documentation/foundation/calendar/identifier) — 지원 달력 목록
- [DateComponents.Specification](https://developer.apple.com/documentation/foundation/datecomponents/specification) — iOS 26 Foundation Models용
- [Foundation Models](https://developer.apple.com/documentation/FoundationModels) — iOS 26 on-device AI (NLP 파싱 후보)

## Related
- [[policies/domain/guide-authoring]]
- [[archive/data-model/legacy/seed-firestore-data-model]]
- [[policies/architecture/software-architecture]]
